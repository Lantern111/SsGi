import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 글자·문단 모양을 앱의 편집 층(EditingSession)으로 확인한다.
// 문서를 주지 않으면 새 문서에서: 항목마다 바꾸고 읽고 저장했다 다시 열기, 줄 다시 나누기, 커서에서 미리 바꾸기,
// 섞인 값, 조금씩 바꾸기, 이어서 바꾼 것을 한 번에 되돌리기.
// 문서를 주면 거기서 무작위로 바꾸면서 다른 글자와 다른 항목이 그대로인지, 저장해도 남는지 본다.
// 사용법: formatprobe [문서] [무작위 횟수] [시드]

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label, ok ? "" : detail())
}

struct Random: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// 앱의 실행 취소 목록까지 흉내 낸 편집기.
final class Desk {
    let session: EditingSession
    private(set) var last: EditSnapshot
    /// 한 항목이 되돌릴 엔진 기록 수.
    private(set) var undoList: [Int] = []

    init(_ data: Data = Data()) throws {
        session = try EditingSession(engine: RhwpEngine(), data: data)
        last = try session.perform(.select(.caret(at: .documentStart)))
    }

    func run(_ intent: EditIntent) throws {
        last = try session.perform(intent)
        if intent.isUndoable, last.historyEntries > 0 { undoList.append(last.historyEntries) }
    }

    func undo() throws {
        guard let count = undoList.popLast() else { return }
        for _ in 0..<count { last = try session.perform(.undo) }
    }

    func undoAll() throws { while !undoList.isEmpty { try undo() } }

    /// 문단의 글자 수(칸 수).
    func length(at position: TextPosition) throws -> Int {
        try run(.select(.caret(at: position.at(position.leafParagraph, 0))))
        return last.inputText.text.unicodeScalars.count
    }

    func state(of selection: TextSelection) throws -> FormatState {
        try run(.select(selection))
        return last.formatState ?? FormatState()
    }

    func select(_ range: Range<Int>, at position: TextPosition) throws {
        try run(.select(position.range(range)))
    }

    /// 저장해서 다시 연 문서.
    func reopened(as format: DocumentFormat) throws -> Desk {
        let save = try session.prepareSave(as: format)
        try session.acknowledgeSave(save)
        return try Desk(save.data)
    }

    /// 한글 입력기처럼 한 글자를 조합해서 넣는다.
    func compose(_ steps: String...) throws {
        for step in steps { try run(.mark(step)) }
        try run(.insert(steps.last!))
    }
}

extension TextPosition {
    /// 같은 본문이나 셀 안의 다른 자리.
    func at(_ paragraph: UInt32, _ offset: Int) -> TextPosition {
        var position = self
        if cellPath.isEmpty { position.paragraph = paragraph } else { position.cellPath[cellPath.count - 1].paragraph = paragraph }
        position.scalarOffset = UInt32(offset)
        return position
    }

    func range(_ range: Range<Int>) -> TextSelection {
        TextSelection(anchor: at(leafParagraph, range.lowerBound), focus: at(leafParagraph, range.upperBound))
    }

    var place: String {
        "문단\(paragraph)" + cellPath.map { " 표\($0.control) 셀\($0.cell) 문단\($0.paragraph)" }.joined() + " 칸\(scalarOffset)"
    }
}

func body(_ paragraph: Int, _ offset: Int = 0) -> TextPosition {
    TextPosition(section: 0, paragraph: UInt32(paragraph), scalarOffset: UInt32(offset), cellPath: [])
}

extension FormatValues {
    /// 이름이 같은 항목은 뒤의 값이 이긴다.
    func merged(with later: Self) -> Self {
        func fields(_ format: Self) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(format))) as? [String: Any] ?? [:]
        }
        let data = try! JSONSerialization.data(withJSONObject: fields(self).merging(fields(later)) { $1 })
        return try! JSONDecoder().decode(Self.self, from: data)
    }
}

/// 채운 항목을 이름=값으로.
func values(_ format: some FormatValues) -> [String: String] {
    guard let data = try? JSONEncoder().encode(format), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return [:] }
    return object.mapValues { "\($0)" }
}

func difference(_ expected: some FormatValues, _ actual: some FormatValues) -> String {
    let (old, new) = (values(expected), values(actual))
    return Set(old.keys).union(new.keys).sorted().filter { old[$0] != new[$0] }
        .map { "\($0): 기대 \(old[$0] ?? "여러 값") 실제 \(new[$0] ?? "여러 값")" }.joined(separator: ", ")
}

/// 바꾼 뒤에 보여야 할 모양. 함께 바뀌는 항목까지 넣는다.
func expected(_ before: CharFormat, _ change: CharFormat) -> CharFormat {
    var change = change
    if let name = change.fontName, change.latinFontName == nil { change.latinFontName = name }
    if change.superscript == true { change.subscript = false }
    if change.subscript == true { change.superscript = false }
    if change.emboss == true { change.engrave = false }
    if change.engrave == true { change.emboss = false }
    return before.merged(with: change)
}

let charChanges: [(String, CharFormat)] = [
    ("진하게", CharFormat(bold: true)), ("기울임", CharFormat(italic: true)),
    ("밑줄", CharFormat(underlineType: .bottom)), ("윗줄", CharFormat(underlineType: .top)),
    ("취소선", CharFormat(strikethrough: true)),
    ("위 첨자", CharFormat(superscript: true)), ("아래 첨자", CharFormat(subscript: true)),
    ("글꼴", CharFormat(fontName: "나눔명조")), ("영문 글꼴", CharFormat(latinFontName: "Helvetica")),
    ("한글·영문 글꼴", CharFormat(fontName: "궁서체", latinFontName: "Courier New")),
    ("크기 13.5", CharFormat(fontSize: 13.5)), ("크기 1", CharFormat(fontSize: 1)), ("크기 72", CharFormat(fontSize: 72)),
    ("글자 색", CharFormat(textColor: "#1f4e79")), ("형광펜", CharFormat(shadeColor: "#ffff00")),
    ("흰 형광펜", CharFormat(shadeColor: "#fefefe")),
    ("자간 50", CharFormat(spacing: 50)), ("자간 -50", CharFormat(spacing: -50)),
    ("장평 50", CharFormat(ratio: 50)), ("장평 200", CharFormat(ratio: 200)),
    ("상대 크기 10", CharFormat(relativeSize: 10)), ("상대 크기 250", CharFormat(relativeSize: 250)),
    ("글자 위치 100", CharFormat(charOffset: 100)), ("글자 위치 -100", CharFormat(charOffset: -100)),
    ("커닝", CharFormat(kerning: true)),
    ("그림자", CharFormat(shadowType: 1, shadowOffsetX: 10, shadowOffsetY: -10, shadowColor: "#b2b2b2")),
    ("이어진 그림자", CharFormat(shadowType: 2, shadowOffsetX: -100, shadowOffsetY: 100, shadowColor: "#ff0000")),
    ("양각", CharFormat(emboss: true)), ("음각", CharFormat(engrave: true)),
] + LineShape.allCases.map {
    ("밑줄 \($0.label)", CharFormat(underlineType: .bottom, underlineShape: $0.rawValue, underlineColor: "#00aa00"))
} + LineShape.allCases.map {
    ("취소선 \($0.label)", CharFormat(strikethrough: true, strikeShape: $0.rawValue, strikeColor: "#aa0000"))
} + OutlineShape.allCases.dropFirst().map { ("외곽선 \($0.label)", CharFormat(outlineType: $0.rawValue)) }
    + EmphasisDot.allCases.dropFirst().map { ("강조점 \($0.label)", CharFormat(emphasisDot: $0.rawValue)) }

let paraChanges: [(String, ParaFormat)] = ParagraphAlignment.allCases.map { ($0.label, ParaFormat(alignment: $0)) } + [
    ("왼쪽 여백", ParaFormat(marginLeft: 20)), ("오른쪽 여백", ParaFormat(marginRight: 15.5)),
    ("들여쓰기", ParaFormat(indent: 10)), ("내어쓰기", ParaFormat(indent: -22.5)),
    ("문단 위", ParaFormat(spacingBefore: 12)), ("문단 아래", ParaFormat(spacingAfter: 7.5)),
    ("줄 간격 200%", .lineSpacing(.percent, 200)), ("줄 간격 고정", .lineSpacing(.fixed, 24)),
    ("줄 간격 여백만", .lineSpacing(.spaceOnly, 6)), ("줄 간격 최소", .lineSpacing(.minimum, 18.5)),
    ("한글 어절", ParaFormat(koreanBreakUnit: 0)), ("한글 글자", ParaFormat(koreanBreakUnit: 1)),
    ("영문 단어", ParaFormat(englishBreakUnit: 0)), ("영문 하이픈", ParaFormat(englishBreakUnit: 1)),
    ("영문 글자", ParaFormat(englishBreakUnit: 2)),
    ("외톨이줄 보호", ParaFormat(widowOrphan: true)), ("다음 문단과 함께", ParaFormat(keepWithNext: true)),
    ("문단 보호", ParaFormat(keepLines: true)), ("한 줄로 입력", ParaFormat(singleLine: true)),
    ("한글·영어 간격", ParaFormat(autoSpaceKrEn: true)), ("한글·숫자 간격", ParaFormat(autoSpaceKrNum: true)),
    ("세로 정렬 위", ParaFormat(verticalAlign: 1)), ("세로 정렬 가운데", ParaFormat(verticalAlign: 2)),
    ("세로 정렬 아래", ParaFormat(verticalAlign: 3)), ("글꼴에 어울리는 줄 높이", ParaFormat(fontLineHeight: true)), ("앞에서 쪽 나눔", ParaFormat(pageBreakBefore: true)),
]

let sample = "모양 Shape 123 漢字 가나다라"

/// 문단마다 항목 하나씩 바꾸고, 저장했다 다시 열어서도 같은지 본다.
func everyProperty() throws {
    let desk = try Desk()
    let count = charChanges.count + paraChanges.count
    try desk.run(.paste(Array(repeating: sample, count: count + 1).joined(separator: "\n")))
    let length = sample.unicodeScalars.count
    let plain = try desk.state(of: body(count).range(0..<length))
    var states: [FormatState] = []
    var wrong: [String] = []
    for index in 0..<count {
        try desk.select(0..<length, at: body(index))
        var want = plain
        let name: String
        if index < charChanges.count {
            let change = charChanges[index]
            name = change.0
            want.char = expected(plain.char, change.1)
            try desk.run(.charFormat(change.1))
        } else {
            let change = paraChanges[index - charChanges.count]
            name = change.0
            want.para = plain.para.merged(with: change.1)
            try desk.run(.paraFormat(change.1))
        }
        var got = desk.last.formatState ?? FormatState()
        // 스타일에서 벗어났다는 표시는 styleprobe 가 본다.
        got.style = want.style
        if got != want { wrong.append("\(name): \(difference(want.char, got.char)) \(difference(want.para, got.para))") }
        states.append(want)
    }
    check("글자 모양 \(charChanges.count)가지와 문단 모양 \(paraChanges.count)가지: 바꾼 항목만 바뀜", wrong.isEmpty,
          "\n      " + wrong.joined(separator: "\n      "))
    let last = try desk.state(of: body(count).range(0..<length))
    check("고르지 않은 문단은 그대로", last == plain, difference(plain.char, last.char) + difference(plain.para, last.para))

    for format in [DocumentFormat.hwp, .hwpx] {
        let again = try desk.reopened(as: format)
        var wrong: [String] = []
        for index in 0..<count {
            var got = try again.state(of: body(index).range(0..<length))
            got.style = states[index].style
            guard got != states[index] else { continue }
            let name = index < charChanges.count ? charChanges[index].0 : paraChanges[index - charChanges.count].0
            wrong.append("\(name): \(difference(states[index].char, got.char)) \(difference(states[index].para, got.para))")
        }
        check("\(format.rawValue) 로 저장하고 다시 열어도 같음", wrong.isEmpty, "\n      " + wrong.joined(separator: "\n      "))
        again.session.close()
    }

    for _ in 0..<min(20, desk.undoList.count) { try desk.undo() }
    let undone = try desk.state(of: body(count - 1).range(0..<length))
    check("되돌리면 원래 모양", undone == plain, difference(plain.para, undone.para))
    desk.session.close()
}

let paragraph = String(repeating: "문단 모양과 글자 모양을 바꾸면 줄이 다시 나뉘어야 한다. The quick brown fox jumps over 1234567890 lazy dogs. ", count: 4)

/// 줄마다 고른 자리의 네모.
func lines(_ desk: Desk, at position: TextPosition, length: Int) throws -> [SelectionRect] {
    try desk.select(0..<length, at: position)
    return desk.last.selectionRects
}

/// `looseEnd` 면 마지막 줄의 폭은 보지 않는다. 엔진은 저장된 줄과 새로 짠 줄에서 첨자의 빈칸 폭을 다르게 잰다.
func isClose(_ first: [SelectionRect], _ second: [SelectionRect], looseEnd: Bool = false) -> Bool {
    first.count == second.count && zip(first, second).enumerated().allSatisfy { index, pair in
        let (one, other) = (pair.0.bounds, pair.1.bounds)
        let skipsWidth = looseEnd && index == first.count - 1
        return pair.0.page == pair.1.page && abs(one.x - other.x) < 0.6 && abs(one.y - other.y) < 0.6
            && (skipsWidth || abs(one.width - other.width) < 0.6) && abs(one.height - other.height) < 0.6
    }
}

func show(_ rects: [SelectionRect]) -> String {
    "\(rects.count)줄 " + rects.prefix(3).map { String(format: "(%.1f,%.1f %.1f×%.1f)", $0.bounds.x, $0.bounds.y, $0.bounds.width, $0.bounds.height) }.joined(separator: " ")
        + (rects.last.map { String(format: " … (%.1f,%.1f %.1f×%.1f)", $0.bounds.x, $0.bounds.y, $0.bounds.width, $0.bounds.height) } ?? "")
}

/// 글을 친 뒤에 모양을 바꾼 것과, 모양을 정해 놓고 글을 친 것이 같은 자리에 그려지는지 본다.
func layout() throws {
    let changes: [(String, CharFormat?, ParaFormat?)] = [
        ("크기 20", CharFormat(fontSize: 20), nil), ("크기 6", CharFormat(fontSize: 6), nil),
        ("글꼴", CharFormat(fontName: "나눔고딕"), nil), ("영문 글꼴", CharFormat(latinFontName: "Courier New"), nil),
        ("자간 50", CharFormat(spacing: 50), nil), ("자간 -30", CharFormat(spacing: -30), nil),
        ("장평 200", CharFormat(ratio: 200), nil), ("상대 크기 50", CharFormat(relativeSize: 50), nil),
        ("진하게", CharFormat(bold: true), nil), ("위 첨자", CharFormat(superscript: true), nil),
        ("왼쪽 여백", nil, ParaFormat(marginLeft: 60)), ("오른쪽 여백", nil, ParaFormat(marginRight: 60)),
        ("들여쓰기", nil, ParaFormat(indent: 40)), ("내어쓰기", nil, ParaFormat(indent: -40)),
        ("줄 간격 300%", nil, .lineSpacing(.percent, 300)), ("줄 간격 고정", nil, .lineSpacing(.fixed, 30)),
        ("한글 어절", nil, ParaFormat(koreanBreakUnit: 0)), ("영문 글자", nil, ParaFormat(englishBreakUnit: 2)),
        ("가운데", nil, ParaFormat(alignment: .center)), ("배분", nil, ParaFormat(alignment: .distribute)),
        ("문단 위·아래", nil, ParaFormat(spacingBefore: 30, spacingAfter: 30)), ("한 줄로", nil, ParaFormat(singleLine: true)),
    ]
    let length = paragraph.unicodeScalars.count
    for isCell in [false, true] {
        func open(typing: Bool) throws -> (Desk, TextPosition) {
            let desk = try Desk()
            if isCell { try desk.run(.table(.insert(rows: 2, cols: 2, texts: []))) }
            let start = desk.last.selection!.focus
            if typing { try desk.run(.insert(paragraph)) }
            return (desk, start)
        }
        let (plain, start) = try open(typing: true)
        let before = try lines(plain, at: start, length: length)
        var wrong: [String] = []
        var unsaved: [String] = []
        var still: [String] = []
        for (name, char, para) in changes {
            let (after, place) = try open(typing: true)
            try after.select(0..<length, at: place)
            if let char { try after.run(.charFormat(char)) }
            if let para { try after.run(.paraFormat(para)) }
            let changed = after.last.selectionRects

            let (first, _) = try open(typing: false)
            if let char { try first.run(.charFormat(char)) }
            if let para { try first.run(.paraFormat(para)) }
            try first.run(.insert(paragraph))
            let typed = try lines(first, at: place, length: length)
            if !isClose(changed, typed) { wrong.append("\(name): 바꾸기 \(show(changed)) / 먼저 정하기 \(show(typed))") }
            if isClose(changed, before) { still.append(name) }
            for format in [DocumentFormat.hwp, .hwpx] {
                let again = try after.reopened(as: format)
                let reread = try lines(again, at: place, length: length)
                if !isClose(changed, reread, looseEnd: true) { unsaved.append("\(name) \(format.rawValue): \(show(changed)) → \(show(reread))") }
                again.session.close()
            }
            after.session.close()
            first.session.close()
        }
        let label = isCell ? "셀" : "본문"
        check("\(label): 모양을 바꾸면 줄도 다시 나뉨 (\(changes.count)가지)", wrong.isEmpty, "\n      " + wrong.joined(separator: "\n      "))
        check("\(label): 저장했다 다시 열어도 같은 자리", unsaved.isEmpty, "\n      " + unsaved.joined(separator: "\n      "))
        print("   · 자리가 그대로인 항목: \(still.joined(separator: ", "))")
        plain.session.close()
    }
}

/// 영문을 글자 단위로 나누면 낱말 가운데서도 줄이 넘어가고, 하이픈 단위로는 원래 있던 하이픈에서 나누지 않는다 (한컴 뷰어 12.31 과 같음).
func latinBreaks() throws {
    let text = "internationalization of representations and characterization, responsibilities of telecommunication representatives, up-to-date counterrevolutionaries"
    let length = text.unicodeScalars.count
    for isCell in [false, true] {
        var counts: [Int: [Double]] = [:]
        for unit in 0...2 {
            let desk = try Desk()
            if isCell { try desk.run(.table(.insert(rows: 2, cols: 2, texts: []))) }
            let start = desk.last.selection!.focus
            try desk.run(.insert(text))
            try desk.select(0..<length, at: start)
            try desk.run(.paraFormat(ParaFormat(englishBreakUnit: unit)))
            // 줄마다 글자가 끝나는 자리: 커서가 다음 줄로 내려가는 곳.
            var starts: [Double] = [], y = -1.0
            for offset in 0..<length {
                try desk.run(.select(.caret(at: start.at(start.leafParagraph, offset))))
                guard let caret = desk.last.caret else { continue }
                if abs(caret.y - y) > 2 { starts.append(Double(offset)); y = caret.y }
            }
            counts[unit] = starts
            for format in [DocumentFormat.hwp, .hwpx] {
                let again = try desk.reopened(as: format)
                try desk.select(0..<length, at: start)
                let same = isClose(desk.last.selectionRects, try lines(again, at: start, length: length), looseEnd: true)
                if !same { check("\(isCell ? "셀" : "본문"): 영문 단위 \(unit) 를 \(format.rawValue) 로 저장해도 같은 줄", false, "\n      \(show(desk.last.selectionRects)) → \(show(again.last.selectionRects))") }
                again.session.close()
            }
            desk.session.close()
        }
        let letters = Array(text)
        func isInside(_ offset: Double) -> Bool { let i = Int(offset); return i > 0 && !letters[i].isWhitespace && !letters[i - 1].isWhitespace }
        check("\(isCell ? "셀" : "본문"): 영문을 낱말·하이픈·글자로 나누기", counts[0] == counts[1] && counts[2]!.contains(where: isInside)
              && !counts[0]!.contains(where: isInside), "\(counts)")
    }
}

/// 셀과 본문을 이런저런 방법으로 채운 뒤, 저장했다 다시 열어도 줄과 자리가 같은지 본다.
func refilled() throws {
    let two = paragraph + "\n" + paragraph
    let ways: [(String, (Desk) throws -> Void)] = [
        ("본문에 붙인 두 문단", { try $0.run(.paste(two)) }),
        ("셀에 붙인 두 문단", { try $0.run(.table(.insert(rows: 2, cols: 2, texts: []))); try $0.run(.paste(two)) }),
        ("글을 채워 만든 표", { try $0.run(.table(.insert(rows: 2, cols: 2, texts: [[paragraph, "짧은 글"], ["", paragraph]]))) }),
        ("셀을 나눈 뒤", { desk in
            try desk.run(.table(.insert(rows: 2, cols: 2, texts: [[paragraph, ""], ["", ""]])))
            try desk.run(.table(.splitCells(rows: 1, cols: 2)))
        }),
        ("칸을 지운 뒤", { desk in
            try desk.run(.table(.insert(rows: 2, cols: 3, texts: [["", paragraph, "가"], ["", "", ""]])))
            try desk.run(.table(.deleteColumns))
        }),
        ("서식째 복사해 붙인 셀", { desk in
            try desk.run(.insert(paragraph))
            try desk.select(0..<paragraph.unicodeScalars.count, at: body(0))
            try desk.run(.charFormat(CharFormat(fontSize: 14)))
            try desk.run(.copy)
            let content = desk.last.clipboard!
            try desk.run(.select(.caret(at: body(0, paragraph.unicodeScalars.count))))
            try desk.run(.table(.insert(rows: 2, cols: 2, texts: [])))
            try desk.run(.pasteFragment(id: content.fragment!, html: content.html ?? "", plain: content.plain))
        }),
        ("가운데 글자를 지운 셀", { desk in
            try desk.run(.table(.insert(rows: 2, cols: 2, texts: [[paragraph, ""], ["", ""]])))
            let start = desk.last.selection!.focus
            try desk.select(40..<60, at: start)
            try desk.run(.command(.deleteBackward))
        }),
    ]
    for (name, fill) in ways {
        let desk = try Desk()
        try fill(desk)
        var wrong: [String] = []
        for format in [DocumentFormat.hwp, .hwpx] {
            let again = try desk.reopened(as: format)
            for (place, length) in paragraphs(desk) where length > 0 {
                let old = try lines(desk, at: place, length: length)
                let new = try lines(again, at: place, length: length)
                if !isClose(old, new, looseEnd: true) { wrong.append("\(format.rawValue) \(place.place): \(show(old)) → \(show(new))") }
            }
            again.session.close()
        }
        check("\(name): 다시 열어도 같은 자리", wrong.isEmpty, "\n      " + wrong.joined(separator: "\n      "))
        desk.session.close()
    }
}

/// 커서만 있을 때 바꾸면 다음에 칠 글자에 들어간다.
func typing() throws {
    let desk = try Desk()
    try desk.run(.insert("앞글자뒤글자"))
    let edits = desk.undoList.count
    try desk.run(.select(.caret(at: body(0, 3))))
    let before = desk.last.formatState!.char
    try desk.run(.charFormat(CharFormat(bold: true)))
    try desk.run(.charFormat(CharFormat(fontSize: 20, textColor: "#ff0000")))
    let want = before.merged(with: CharFormat(bold: true, fontSize: 20, textColor: "#ff0000"))
    check("커서에서 바꾼 모양이 바로 보임", desk.last.formatState!.char == want, difference(want, desk.last.formatState!.char))
    check("글자를 치기 전에는 문서가 그대로", desk.undoList.count == edits && !desk.last.documentChanged)
    try desk.compose("ㅎ", "하", "한")
    let typed = try desk.state(of: body(0).range(3..<4)).char
    check("조합해서 친 글자에 들어감", typed == want, difference(want, typed))
    try desk.run(.select(.caret(at: body(0, 4))))
    try desk.run(.insert("글"))
    let next = try desk.state(of: body(0).range(3..<5)).char
    check("이어서 친 글자도 같은 모양", next == want, difference(want, next))
    let around = try (desk.state(of: body(0).range(0..<3)).char, desk.state(of: body(0).range(5..<8)).char)
    check("앞뒤 글자는 그대로", around.0 == before && around.1 == before)

    try desk.run(.select(.caret(at: body(0, 1))))
    try desk.run(.charFormat(CharFormat(italic: true)))
    try desk.run(.command(.moveRight(extend: false)))
    try desk.run(.command(.moveLeft(extend: false)))
    check("커서를 옮기면 잊음", desk.last.formatState!.char == before, difference(before, desk.last.formatState!.char))
    try desk.run(.insert("a"))
    check("옮긴 뒤 친 글자는 원래 모양", try desk.state(of: body(0).range(1..<2)).char == before)

    // 조합을 취소하면 정해 둔 모양은 남는다.
    try desk.run(.select(.caret(at: body(0, 1))))
    try desk.run(.charFormat(CharFormat(underlineType: .bottom)))
    try desk.run(.mark("ㄱ"))
    try desk.run(.mark(""))
    check("조합을 취소해도 정한 모양은 남음", desk.last.formatState!.char.underline == true)
    try desk.run(.insert("나"))
    check("취소한 뒤 친 글자", try desk.state(of: body(0).range(1..<2)).char.underline == true)

    // 이어서 바꾸기: 위 첨자 다음에 아래 첨자.
    try desk.run(.select(.caret(at: body(0, 0))))
    try desk.run(.charFormat(CharFormat(superscript: true)))
    try desk.run(.charFormat(CharFormat(subscript: true)))
    check("위 첨자 다음 아래 첨자", desk.last.formatState!.char.superscript == false && desk.last.formatState!.char.subscript == true)
    try desk.run(.charFormat(CharFormat(fontSizeDelta: 1)))
    try desk.run(.charFormat(CharFormat(fontSizeDelta: 1)))
    let grown = Length<FontScale>(before.fontSize!.points + 2)
    check("커서에서 크게 두 번", desk.last.formatState!.char.fontSize == grown, "\(String(describing: desk.last.formatState!.char.fontSize))")
    try desk.run(.insert("x"))
    let x = try desk.state(of: body(0).range(0..<1)).char
    check("친 글자에 그대로", x.subscript == true && x.superscript == false && x.fontSize == grown, difference(before, x))

    // 문단 모양을 바꾸거나 모양을 붙여도 커서는 그 자리라 정한 모양이 남는다.
    try desk.run(.select(.caret(at: body(0, 2))))
    try desk.run(.charFormat(CharFormat(italic: true)))
    try desk.run(.paraFormat(ParaFormat(alignment: .right)))
    check("가운데에 문단 모양을 바꿔도 남음", desk.last.formatState!.char.italic == true && desk.last.formatState!.para.alignment == .right)
    try desk.run(.pasteShape(char: CharFormat(strikethrough: true), para: ParaFormat(alignment: .left)))
    check("커서에서 모양 붙이기", desk.last.formatState!.char.strikethrough == true && desk.last.formatState!.para.alignment == .left)

    try desk.undoAll()
    // 빈 문단은 문단의 모양을 바꾼다. 새 문단으로 이어진다.
    try desk.run(.charFormat(CharFormat(bold: true, fontSize: 30)))
    let caret = desk.last.caret?.height ?? 0
    try desk.run(.command(.splitParagraph))
    try desk.run(.insert("다음"))
    let second = try desk.state(of: body(1).range(0..<2)).char
    check("빈 문단에서 정한 모양이 다음 문단까지", second.bold == true && second.fontSize == 30, difference(before, second))
    check("커서도 그 크기 (\(caret))", caret > 30)
    // 찾기나 저장이 끼어도 남는다.
    try desk.run(.select(.caret(at: body(1, 1))))
    try desk.run(.charFormat(CharFormat(italic: true)))
    _ = try desk.session.find("다음", caseSensitive: true)
    try desk.session.acknowledgeSave(desk.session.prepareSave(as: .hwpx))
    try desk.run(.insert("칸"))
    check("찾기·저장이 끼어도 남음", try desk.state(of: body(1).range(1..<2)).char.italic == true)
    // 조합 중에 저장하면 그때까지 친 글자를 확정했다가 다음 글자로 바꾼다.
    try desk.run(.select(.caret(at: body(1, 0))))
    try desk.run(.charFormat(CharFormat(strikethrough: true)))
    try desk.run(.mark("하"))
    try desk.session.acknowledgeSave(desk.session.prepareSave(as: .hwpx))
    try desk.run(.mark("한"))
    try desk.run(.insert("한"))
    let first = try desk.state(of: body(1).range(0..<1)).char
    check("조합 중에 저장해도 정한 모양", first.strikethrough == true && desk.last.inputText.text.hasPrefix("한다"), desk.last.inputText.text)
    desk.session.close()
}

func mixed() throws {
    let desk = try Desk()
    try desk.run(.insert("가나다라마바"))
    try desk.select(0..<2, at: body(0))
    try desk.run(.charFormat(CharFormat(bold: true, fontSize: 12)))
    try desk.select(2..<4, at: body(0))
    try desk.run(.charFormat(CharFormat(fontSize: 20)))
    var state = try desk.state(of: body(0).range(0..<4)).char
    check("섞인 값은 비움", state.bold == nil && state.fontSize == nil && state.italic == false, "\(values(state))")
    try desk.run(.charFormat(CharFormat(fontSizeDelta: 3)))
    check("한꺼번에 크게: 저마다 커짐", try desk.state(of: body(0).range(0..<2)).char.fontSize == 15
        && desk.state(of: body(0).range(2..<4)).char.fontSize == 23 && desk.state(of: body(0).range(4..<6)).char.fontSize == 10)
    try desk.select(0..<6, at: body(0))
    try desk.run(.charFormat(CharFormat(ratioDelta: -200)))
    check("장평은 50% 까지만", desk.last.formatState!.char.ratio == 50, "\(String(describing: desk.last.formatState!.char.ratio))")
    try desk.run(.charFormat(.plain))
    state = desk.last.formatState!.char
    check("꾸밈 모두 지우기: 크기는 그대로 섞임", state.bold == false && state.ratio == 100 && state.fontSize == nil)

    // 이어서 바꾸면 한 번에 되돌린다.
    let edits = desk.undoList.count
    for _ in 0..<5 { try desk.run(.charFormat(CharFormat(spacingDelta: 1))) }
    check("다섯 번 넓혀도 실행 취소 한 번", desk.undoList.count == edits + 1 && desk.last.formatState!.char.spacing == 5, "\(desk.undoList.count - edits)번")
    try desk.undo()
    check("되돌리면 처음 자간", desk.last.formatState!.char.spacing == 0)
    for _ in 0..<2 { try desk.run(.charFormat(CharFormat(bold: !(desk.last.formatState!.char.bold ?? false)))) }
    check("켜고 끄는 것은 따로 되돌림", desk.undoList.count == edits + 2)
    try desk.run(.charFormat(CharFormat(spacing: 1)))
    try desk.run(.charFormat(CharFormat(ratio: 90)))
    check("다른 항목은 따로 되돌림", desk.undoList.count == edits + 4)

    try desk.run(.charFormat(CharFormat(spacing: 3)))
    try desk.session.acknowledgeSave(desk.session.prepareSave(as: .hwpx))
    try desk.run(.charFormat(CharFormat(spacing: 4)))
    check("저장한 뒤에는 새로 묶음", desk.undoList.count == edits + 6)

    // 문단: 섞인 정렬, 줄 간격 조금씩.
    try desk.run(.select(.caret(at: body(0, 6))))
    try desk.run(.command(.splitParagraph))
    try desk.run(.insert("둘째"))
    try desk.run(.paraFormat(ParaFormat(alignment: .center)))
    try desk.run(.paraFormat(.lineSpacing(.fixed, 20)))
    let both = TextSelection(anchor: body(0, 1), focus: body(1, 1))
    var para = try desk.state(of: both).para
    check("문단도 섞인 값은 비움", para.alignment == nil && para.lineSpacing == nil && para.lineSpacingType == nil && para.marginLeft == 0)
    try desk.run(.paraFormat(ParaFormat(lineSpacingDelta: 10)))
    para = try desk.state(of: body(0).range(0..<1)).para
    let second = try desk.state(of: body(1).range(0..<1)).para
    check("줄 간격 넓게: % 인 문단만", para.lineSpacingPercent == 170 && second.lineSpacingValue == 20, "\(String(describing: para.lineSpacing)) \(String(describing: second.lineSpacing))")

    // 모양 복사: 섞인 항목은 붙이지 않는다.
    let copied = try desk.state(of: both)
    try desk.select(0..<2, at: body(1))
    try desk.run(.pasteShape(char: copied.char, para: copied.para))
    check("모양 붙이기: 공통인 항목만", try desk.state(of: body(1).range(0..<2)).para.alignment == .center)
    desk.session.close()
}

/// 문서에서 커서를 둘 수 있는 문단들: 본문, 표의 셀, 셀 안에 든 표의 셀.
func paragraphs(_ desk: Desk) -> [(place: TextPosition, length: Int)] {
    var result: [(TextPosition, Int)] = []
    /// `host` 문단에 든 표들의 셀 문단.
    func cells(in host: TextPosition, depth: Int) {
        for control in UInt32(0)..<(depth == 0 ? 6 : 1) {
            var cell = host
            cell.scalarOffset = 0
            cell.cellPath.append(CellPathEntry(control: control, cell: 0, paragraph: 0))
            while let length = try? desk.length(at: cell) {
                result.append((cell, length))
                if depth == 0 { cells(in: cell, depth: 1) }
                cell.cellPath[depth].paragraph += 1
                if (try? desk.length(at: cell)) == nil {
                    cell.cellPath[depth].cell += 1
                    cell.cellPath[depth].paragraph = 0
                }
            }
        }
    }
    for section in UInt32(0)... {
        var index: UInt32 = 0
        while true {
            let place = TextPosition(section: section, paragraph: index, scalarOffset: 0, cellPath: [])
            guard let length = try? desk.length(at: place) else { break }
            result.append((place, length))
            cells(in: place, depth: 0)
            index += 1
        }
        if index == 0 { break }
    }
    return result
}

func random(_ url: URL, steps: Int, seed: UInt64) throws {
    var random = Random(state: seed)
    let desk = try Desk(try Data(contentsOf: url))
    let all = paragraphs(desk)
    let filled = all.filter { $0.length > 0 }
    var wrong: [String: (count: Int, example: String)] = [:]
    func fail(_ kind: String, _ detail: String) { wrong[kind] = (wrong[kind].map { $0.count + 1 } ?? 1, wrong[kind]?.example ?? detail) }
    var slowest = 0.0
    var touched: [TextSelection] = []
    let anyChar = charChanges.map(\.1) + [CharFormat(bold: false), CharFormat(shadeColor: "none"), CharFormat(fontSize: 11), CharFormat(fontName: "맑은 고딕")]
    for _ in 0..<steps {
        // 표 안의 표는 드물어서 더 자주 고른다.
        let deep = filled.filter { $0.place.cellPath.count > 1 }
        guard let place = (Int.random(in: 0..<4, using: &random) == 0 ? deep.randomElement(using: &random) : nil)
            ?? filled.randomElement(using: &random) else { break }
        let from = Int.random(in: 0..<place.length, using: &random)
        let to = Int.random(in: (from + 1)...place.length, using: &random)
        let range = place.place.range(from..<to)
        let before = try desk.state(of: range)
        let text = desk.last.inputText.text
        // 수식·그림 자리에는 글자 모양이 없다.
        let isLetter = text.unicodeScalars.map { $0 != "\u{FFFC}" }
        guard isLetter.count == place.length, isLetter[from..<to].contains(true) else { continue }
        // 바로 앞과 뒤 글자.
        let neighbours = [from - 1, to].filter { isLetter.indices.contains($0) && isLetter[$0] }.map { place.place.range($0..<$0 + 1) }
        let around = try neighbours.map { try desk.state(of: $0) }
        try desk.run(.select(range))
        let started = Date()
        var want = before
        var name = ""
        do {
            if Bool.random(using: &random) {
                let change = anyChar.randomElement(using: &random)!
                name = "\(values(change))"
                want.char = expected(before.char, change)
                try desk.run(.charFormat(change))
            } else {
                let change = paraChanges.randomElement(using: &random)!.1
                name = "\(values(change))"
                want.para = before.para.merged(with: change)
                try desk.run(.paraFormat(change))
            }
        } catch {
            fail("바꾸기 실패", "\(range.anchor.place) \(name) \(error)")
            desk.session.close()
            break
        }
        slowest = max(slowest, -started.timeIntervalSinceNow)
        let got = desk.last.formatState ?? FormatState()
        if got.char != want.char { fail("글자 모양이 다름", "\(range.anchor.place)~\(to) \(name): \(difference(want.char, got.char))") }
        if got.para != want.para { fail("문단 모양이 다름", "\(range.anchor.place) \(name): \(difference(want.para, got.para))") }
        if desk.last.inputText.text != text { fail("글이 바뀜", "\(range.anchor.place) \(name)") }
        if desk.last.selection != range { fail("선택이 바뀜", "\(range.anchor.place) \(name)") }
        for (neighbour, old) in zip(neighbours, around) where try desk.state(of: neighbour).char != old.char {
            fail("옆 글자까지 바뀜", "\(range.anchor.place)~\(to) \(name)")
        }
        if Bool.random(using: &random) {
            try desk.undo()
            let undone = try desk.state(of: range)
            if undone != before { fail("되돌려도 다름", "\(range.anchor.place) \(name): \(difference(before.char, undone.char)) \(difference(before.para, undone.para))") }
        } else {
            touched.append(range)
        }
    }
    // 저장했다 다시 열어서: 바꾼 곳과 아무 데나.
    touched += (0..<30).compactMap { _ in filled.randomElement(using: &random).map { $0.place.range(0..<$0.length) } }
    let states = try touched.map { try desk.state(of: $0) }
    for format in [DocumentFormat.hwp, .hwpx] {
        let again = try desk.reopened(as: format)
        for (range, state) in zip(touched, states) {
            guard let got = try? again.state(of: range) else {
                fail("\(format.rawValue): 다시 연 문서에 그 자리가 없음", range.anchor.place)
                continue
            }
            if got != state {
                fail("\(format.rawValue): 저장하면 달라짐", "\(range.anchor.place): \(difference(state.char, got.char)) \(difference(state.para, got.para))")
            }
        }
        again.session.close()
    }
    let name = url.lastPathComponent
    let nested = all.filter { $0.place.cellPath.count > 1 }.count
    if wrong.isEmpty {
        print("✅ \(name): 문단 \(all.count)개(표 안의 표 \(nested)), \(steps)번 · 가장 느린 것 \(Int(slowest * 1000))ms")
    } else {
        failures += 1
        print("❌ \(name): 문단 \(all.count)개, \(steps)번 · 가장 느린 것 \(Int(slowest * 1000))ms")
        for (kind, value) in wrong.sorted(by: { $0.key < $1.key }) { print("   \(kind) \(value.count)번 — \(value.example)") }
    }
}

let arguments = CommandLine.arguments
try EngineThread.shared.sync {
    if arguments.count > 1, arguments[1] != "-" {
        try random(URL(fileURLWithPath: arguments[1]), steps: arguments.count > 2 ? Int(arguments[2])! : 60,
                   seed: arguments.count > 3 ? UInt64(arguments[3])! : 1)
        return
    }
    try everyProperty()
    try typing()
    try mixed()
    try latinBreaks()
    try refilled()
    try layout()
}
print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
exit(failures == 0 ? 0 : 1)
