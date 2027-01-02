import CryptoKit
import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 스타일을 앱의 편집 층(EditingSession)으로 확인한다.
// 문서를 주지 않으면 새 문서에서: 추천 스타일, 붙이기와 따로 꾸민 글자, 고치기, 글자 스타일, 목록이 든 스타일, 지우기·옮기기,
// Return 뒤의 스타일, 표, 저장했다 다시 열기.
// 문서를 주면 거기서 무작위로 스타일 명령을 실행하며 글이 그대로인지, 되돌리면 원래 파일과 같은지, 저장해도 스타일이 남는지 본다.
// 사용법: styleprobe [문서] [무작위 횟수] [시드]

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label, ok ? "" : detail())
}

func expect<T: Equatable>(_ label: String, _ got: T, _ want: T) {
    check(label, got == want, "\n     기대 \(want)\n     실제 \(got)")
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
    private(set) var undoList: [Int] = []

    init(_ data: Data = Data()) throws {
        session = try EditingSession(engine: RhwpEngine(), data: data)
        last = try session.perform(.select(.caret(at: .documentStart)))
    }

    /// 줄마다 한 문단인 새 문서.
    convenience init(_ lines: [String]) throws {
        try self.init(Data())
        try run(.paste(lines.joined(separator: "\n")))
    }

    deinit { session.close() }

    func run(_ intent: EditIntent) throws {
        last = try session.perform(intent)
        if intent.isUndoable || last.undoName != nil, last.historyEntries > 0 { undoList.append(last.historyEntries) }
        if let auto = last.autoList { try run(.autoList(auto)) }
    }

    func undo() throws {
        guard let count = undoList.popLast() else { return }
        for _ in 0..<count { last = try session.perform(.undo) }
    }

    func undoAll() throws { while !undoList.isEmpty { try undo() } }

    /// 자판으로 치듯 한 글자씩. `⏎` 는 Return, `⇥` 는 Tab, `⇤` 는 ⇧Tab, `⌫` 는 지우기.
    func type(_ text: String) throws {
        for character in text {
            switch character {
            case "⏎": try run(.command(.splitParagraph))
            case "⇥": try run(.tab(forward: true))
            case "⇤": try run(.tab(forward: false))
            case "⌫": try run(.command(.deleteBackward))
            default: try run(.insert(String(character)))
            }
        }
    }

    func state(at position: TextPosition) throws -> FormatState {
        try run(.select(.caret(at: position)))
        return last.formatState ?? FormatState()
    }

    func select(_ first: UInt32, _ last: UInt32) throws {
        _ = try state(at: body(last))
        let end = self.last.inputText.text.unicodeScalars.count
        try run(.select(TextSelection(anchor: body(first), focus: body(last, end))))
    }

    /// 저장될 파일의 지문. 되돌린 문서가 정말 원래와 같은지 견준다.
    func fingerprint() throws -> String {
        let save = try session.prepareSave(as: .hwpx)
        try session.acknowledgeSave(save)
        return SHA256.hash(data: save.data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    func reopened(as format: DocumentFormat) throws -> Desk {
        let save = try session.prepareSave(as: format)
        try session.acknowledgeSave(save)
        return try Desk(save.data)
    }
}

extension TextPosition {
    func at(_ paragraph: UInt32, _ offset: Int) -> TextPosition {
        var position = self
        if cellPath.isEmpty { position.paragraph = paragraph } else { position.cellPath[cellPath.count - 1].paragraph = paragraph }
        position.scalarOffset = UInt32(offset)
        return position
    }
}

func body(_ paragraph: UInt32, _ offset: Int = 0) -> TextPosition {
    TextPosition(section: 0, paragraph: paragraph, scalarOffset: UInt32(offset), cellPath: [])
}

extension Desk {
    var sheet: StyleSheet { get throws { try session.styleSheet() } }

    func id(_ name: String) throws -> Int {
        guard let style = try sheet.styles.first(where: { $0.name == name }) else { throw Missing(name: name) }
        return style.id
    }

    func named(_ name: String) throws -> StyleInfo { try sheet.styles[id(name)] }

    /// 글 일부를 고른다.
    func pick(_ paragraph: UInt32, _ text: String) throws {
        let whole = try self.text(at: paragraph)
        let range = whole.range(of: text)!
        let start = whole[..<range.lowerBound].unicodeScalars.count, length = text.unicodeScalars.count
        try run(.select(TextSelection(anchor: body(paragraph, start), focus: body(paragraph, start + length))))
    }

    func text(at paragraph: UInt32) throws -> String {
        try run(.select(.caret(at: body(paragraph))))
        return last.inputText.text
    }

    /// 고른 글의 글자 모양.
    func look(_ paragraph: UInt32, _ text: String) throws -> CharFormat {
        try pick(paragraph, text)
        return last.formatState!.char
    }

    func style(at paragraph: UInt32) throws -> StyleState { try state(at: body(paragraph)).style }

    /// 추천 스타일을 이름으로 넣고 지금 문단에 붙인다.
    func add(preset name: String) throws {
        try run(.style(.add(StylePreset.all.first { $0.style.name == name }!.style)))
    }
}

struct Missing: Error { var name: String }

/// 크기·굵기·색만 적은 것.
func short(_ char: CharFormat) -> String {
    "\(NumberText.short(char.fontSize?.points ?? -1)) \(char.bold == true ? "굵게" : "보통") \(char.textColor?.uppercased() ?? "-")"
}

// MARK: - 새 문서

func presets() throws {
    print("— 추천 스타일과 Return")
    let desk = try Desk()
    let before = try desk.fingerprint()
    let base = try desk.sheet
    check("바탕글이 맨 앞", base.styles[0].name == "바탕글" && base.styles[0].uses == 1 && base.styles[0].next == 0, "\(base.styles[0])")
    expect("새 문서는 바탕글", try desk.style(at: 0).name, "바탕글")
    check("  바탕글 그대로", try !desk.style(at: 0).isChanged)
    expect("추천 스타일이 모두 없는 것", base.missingPresets.count, StylePreset.all.count)
    try desk.add(preset: "큰 제목")
    try desk.type("첫 제목")
    var state = try desk.style(at: 0)
    check("추천 스타일을 넣고 붙임", state.name == "큰 제목" && !state.isChanged && !state.hasEmphasis, "\(state)")
    expect("  글자 모양", short(try desk.look(0, "제목")), "16 굵게 #000000")
    let para = try desk.state(at: body(0)).para
    check("  문단 모양", para.spacingBefore?.points == 14 && para.spacingAfter?.points == 4 && para.keepWithNext == true, "\(para)")
    try desk.run(.command(.paragraphEnd(extend: false)))
    try desk.type("⏎본문이 이어진다")
    expect("제목 끝에서 Return 은 바탕글로", try desk.style(at: 1).name, "바탕글")
    expect("  글자도 바탕글", short(try desk.look(1, "본문")), "10 보통 #000000")
    try desk.run(.select(.caret(at: body(0, 2))))
    try desk.type("⏎")
    expect("제목 가운데서 Return 은 둘 다 제목", try (desk.style(at: 0).name, desk.style(at: 1).name) == ("큰 제목", "큰 제목"), true)
    try desk.undo()
    try desk.run(.command(.paragraphEnd(extend: false)))
    try desk.add(preset: "인용")
    try desk.run(.command(.paragraphEnd(extend: false)))
    try desk.type("⏎")
    state = try desk.style(at: 1)
    expect("인용은 Return 뒤에도 인용", state.name, "인용")
    expect("쓰는 문단 수", try (desk.named("큰 제목").uses, desk.named("인용").uses) == (0, 2), true)
    check("넣은 것은 추천에서 빠짐", try !desk.sheet.missingPresets.contains { ["큰 제목", "인용"].contains($0.style.name) })
    try desk.undoAll()
    expect("모두 되돌리면 처음 파일", try desk.fingerprint(), before)
}

func applying() throws {
    print("— 붙이기와 따로 꾸민 글자")
    let desk = try Desk(["가나다 라마바 사아자 차카타", "둘째 문단", "셋째 문단"])
    try desk.pick(0, "라마바"); try desk.run(.charFormat(CharFormat(bold: true)))
    try desk.pick(0, "사아자"); try desk.run(.charFormat(CharFormat(textColor: "#FF0000")))
    try desk.pick(0, "차카타"); try desk.run(.charFormat(CharFormat(fontSize: 20)))
    _ = try desk.state(at: body(0))
    try desk.add(preset: "부제목")
    expect("바탕은 스타일대로", short(try desk.look(0, "가나다")), "13 보통 #595959")
    expect("굵게 한 낱말은 굵은 채로", short(try desk.look(0, "라마바")), "13 굵게 #595959")
    expect("색을 준 낱말은 그 색으로", short(try desk.look(0, "사아자")), "13 보통 #FF0000")
    expect("크게 한 낱말은 그만큼 크게", short(try desk.look(0, "차카타")), "26 보통 #595959")
    let state = try desk.style(at: 0)
    check("따로 꾸민 글자가 있음", state.hasEmphasis && !state.isChanged, "\(state)")
    _ = try desk.state(at: body(0))
    let subtitle = try desk.id("부제목")
    try desk.run(.style(.apply(subtitle)))
    check("한 번 더 붙이면 안내와 단추", desk.last.notice?.choice?.action == .style(.apply(subtitle, overwrite: true)), "\(String(describing: desk.last.notice))")
    check("  바뀐 것은 없음", desk.last.historyEntries == 0)
    try desk.run(.style(.apply(subtitle, overwrite: true)))
    expect("모두 스타일대로", try ["라마바", "사아자", "차카타"].map { short(try desk.look(0, $0)) }, Array(repeating: "13 보통 #595959", count: 3))
    check("  따로 꾸민 것 없음", try !desk.style(at: 0).hasEmphasis)

    // 통째로 직접 꾸민 문단: 한컴은 모양을 그대로 두지만 여기서는 스타일 모양이 된다.
    _ = try desk.state(at: body(1))
    try desk.select(1, 1)
    try desk.run(.charFormat(CharFormat(bold: true, fontSize: 15)))
    try desk.run(.paraFormat(ParaFormat(alignment: .right, marginLeft: 30)))
    check("직접 꾸미면 스타일과 다름", try desk.style(at: 1).isChanged)
    try desk.run(.style(.apply(0)))
    expect("통째로 꾸민 문단도 스타일 모양으로", short(try desk.look(1, "둘째")), "10 보통 #000000")
    let para = try desk.state(at: body(1)).para
    check("  문단 모양도", para.alignment == .justify && para.marginLeft?.points == 0, "\(para)")
    try desk.select(0, 2)
    try desk.run(.style(.apply(try desk.id("개요 2"))))
    expect("여러 문단에 한 번에", try (0..<3).map { try desk.style(at: $0).name }, Array(repeating: "개요 2", count: 3))
    try desk.run(.select(TextSelection(anchor: body(0), focus: body(1, 0))))
    try desk.run(.style(.apply(0)))
    expect("다음 문단의 처음까지 고르면 앞 문단만", try (0..<3).map { try desk.style(at: $0).name }, ["바탕글", "개요 2", "개요 2"])
    try desk.select(0, 2)
    expect("섞여 있으면 이름이 없음", desk.last.formatState?.style.id, nil)
}

func editing() throws {
    print("— 고치기")
    let desk = try Desk(["제목 하나", "본문", "제목 둘 강조", "제목 셋"])
    _ = try desk.state(at: body(0)); try desk.add(preset: "큰 제목")
    let heading = try desk.id("큰 제목")
    for paragraph in [UInt32(2), 3] { _ = try desk.state(at: body(paragraph)); try desk.run(.style(.apply(heading))) }
    try desk.pick(2, "강조"); try desk.run(.charFormat(CharFormat(textColor: "#0000FF")))
    _ = try desk.state(at: body(3)); try desk.run(.paraFormat(ParaFormat(alignment: .right)))
    expect("쓰는 문단 수", try desk.named("큰 제목").uses, 3)
    let steps = desk.undoList.count
    try desk.run(.style(.modify(heading, char: CharFormat(fontSize: 18, textColor: "#1F4E79"), para: ParaFormat(alignment: .center))))
    expect("쓰는 곳이 모두 따라감", try [short(desk.look(0, "하나")), short(desk.look(2, "둘")), short(desk.look(3, "셋"))],
           Array(repeating: "18 굵게 #1F4E79", count: 3))
    expect("  직접 준 색은 남음", short(try desk.look(2, "강조")), "18 굵게 #0000FF")
    expect("  직접 준 정렬도 남음", try (0..<4).map { try desk.state(at: body($0)).para.alignment }, [.center, .justify, .center, .right])
    expect("  실행 취소 한 번", desk.undoList.count, steps + 1)
    try desk.undo()
    expect("  되돌림", short(try desk.look(0, "하나")), "16 굵게 #000000")
    expect("  스타일도 되돌림", short(try desk.named("큰 제목").char), "16 굵게 #000000")

    try desk.select(0, 0)
    try desk.run(.charFormat(CharFormat(italic: true, fontSize: 24)))
    _ = try desk.state(at: body(0))
    check("모양을 바꾼 문단", try desk.style(at: 0).isChanged)
    try desk.run(.style(.redefine(heading)))
    check("  안내", desk.last.notice?.text.contains("문단 3개") == true, "\(String(describing: desk.last.notice))")
    check("이 모양으로 스타일 바꾸기", try desk.look(2, "둘").italic == true && desk.look(3, "셋").fontSize?.points == 24)
    check("  이제 스타일과 같음", try !desk.style(at: 0).isChanged)
    expect("  본문은 그대로", short(try desk.look(1, "본문")), "10 보통 #000000")

    try desk.run(.style(.rename(heading, "장 제목")))
    expect("이름 바꾸기", try desk.sheet.styles[heading].name, "장 제목")
    expect("  영문 이름은 그대로", try desk.sheet.styles[heading].englishName, "Heading 1")
    check("같은 이름은 안 됨", (try? desk.run(.style(.rename(heading, "본문")))) == nil)
    check("바탕글 이름은 못 바꿈", (try? desk.run(.style(.rename(0, "내 글")))) == nil)
    check("빈 이름은 안 됨", (try? desk.run(.style(.rename(heading, "  ")))) == nil)
    try desk.run(.style(.setNext(heading, try desk.id("본문"))))
    try desk.run(.select(.caret(at: body(3, 4))))
    try desk.type("⏎")
    expect("Return 뒤의 스타일 정하기", try desk.style(at: 4).name, "본문")

    // 바탕글을 바꾸면 바탕글 모양 그대로인 곳이 모두 따라간다.
    try desk.run(.style(.modify(0, char: CharFormat(fontSize: 11))))
    expect("바탕글 고치기", short(try desk.look(1, "본문")), "11 보통 #000000")
    expect("  제목은 그대로", try desk.look(0, "하나").fontSize?.points, 24)
}

func characters() throws {
    print("— 글자 스타일")
    let desk = try Desk(["보통 글에서 중요한 낱말을 꾸민다", "둘째 문단의 중요한 곳"])
    try desk.pick(0, "중요한")
    try desk.add(preset: "강조")
    let emphasis = try desk.id("강조")
    expect("고른 글자만", try [short(desk.look(0, "중요한")), short(desk.look(0, "낱말"))], ["10 굵게 #C00000", "10 보통 #000000"])
    try desk.pick(0, "중요한")
    check("글자 스타일을 알아봄", desk.last.formatState?.style.charId == emphasis && desk.last.formatState?.style.name == "바탕글", "\(desk.last.formatState!.style)")
    try desk.run(.select(.caret(at: body(1, 9))))
    try desk.run(.style(.apply(emphasis)))
    expect("커서만 있으면 닿은 낱말에", try [short(desk.look(1, "중요한")), short(desk.look(1, "곳"))], ["10 굵게 #C00000", "10 보통 #000000"])
    expect("쓰는 곳", try desk.named("강조").uses, 2)
    _ = try desk.state(at: body(0))
    try desk.add(preset: "부제목")
    expect("문단 스타일을 바꿔도 글자 스타일은 남음", try [short(desk.look(0, "중요한")), short(desk.look(0, "낱말"))], ["10 굵게 #C00000", "13 보통 #595959"])
    try desk.run(.style(.apply(try desk.id("부제목"), overwrite: true)))
    expect("  모두 스타일대로 해도 남음", short(try desk.look(0, "중요한")), "10 굵게 #C00000")
    try desk.run(.style(.modify(emphasis, char: CharFormat(italic: true, textColor: "#008000"))))
    check("글자 스타일을 고치면 쓰는 곳이 모두 바뀜", try desk.look(0, "중요한").textColor == "#008000" && desk.look(1, "중요한").italic == true)
    expect("  여전히 그 스타일", try desk.named("강조").uses, 2)
    try desk.pick(0, "중요한")
    try desk.run(.style(.clearChar))
    expect("벗기면 둘레의 글처럼", short(try desk.look(0, "중요한")), "13 보통 #595959")
    try desk.run(.select(.caret(at: body(1, 0))))
    try desk.type("⏎")
    try desk.run(.select(.caret(at: body(1, 0))))
    try desk.run(.style(.apply(emphasis)))
    expect("빈 자리에서는 다음에 칠 글자에", desk.last.formatState?.style.charName, "강조")
    try desk.type("새로 친 글")
    expect("  친 글이 그 스타일", try desk.look(1, "새로 친 글").textColor, "#008000")
    try desk.pick(1, "새로 친 글")
    expect("  알아봄", desk.last.formatState?.style.charId, emphasis)
    try desk.run(.select(.caret(at: body(2, 1))))
    check("모양이 둘레와 같으면 못 만듦", (try? desk.run(.style(.add(NewStyle(name: "그냥", isCharStyle: true))))) == nil)
    try desk.pick(0, "낱말"); try desk.run(.charFormat(CharFormat(underlineType: .bottom)))
    try desk.run(.style(.add(NewStyle(name: "밑줄 친 말", isCharStyle: true))))
    check("고른 글자의 모양으로 만듦", try desk.named("밑줄 친 말").char.underline == true && desk.named("밑줄 친 말").uses == 1)
    try desk.run(.style(.delete(try desk.id("강조"))))
    expect("지워도 모양은 남음", try desk.look(1, "새로 친 글").textColor, "#008000")
    try desk.run(.style(.delete(try desk.id("밑줄 친 말"), replacement: 0)))
    check("벗기고 지우기", try desk.look(0, "낱말").underline == false)

    let blank = try Desk()
    let before = try blank.fingerprint()
    try blank.add(preset: "형광 표시")
    expect("빈 줄에서 추천 글자 스타일을 고르면 다음에 칠 글자에", blank.last.formatState?.style.charName, "형광 표시")
    try blank.type("중요")
    expect("  친 글이 그 스타일", try blank.look(0, "중요").shadeColor?.uppercased(), "#FFF2A8")
    try blank.undoAll()
    expect("  모두 되돌리면 처음 파일", try blank.fingerprint(), before)
}

func lists() throws {
    print("— 목록과 스타일")
    let desk = try Desk(["하나", "둘", "셋", "넷"])
    try desk.select(0, 1); try desk.run(.list(.number(NumberPreset.standard.levels)))
    _ = try desk.state(at: body(0)); try desk.add(preset: "큰 제목")
    expect("직접 매긴 번호는 남음", try desk.state(at: body(0)).list.marker, "1.")
    check("  스타일과 다르다고 하지 않음", try !desk.style(at: 0).isChanged)
    _ = try desk.state(at: body(2)); try desk.run(.list(.bullet("■"))); try desk.run(.charFormat(CharFormat(bold: true)))
    try desk.run(.style(.add(NewStyle(name: "네모 항목"))))
    expect("글머리표가 든 스타일", try desk.named("네모 항목").marker, "■")
    _ = try desk.state(at: body(3)); try desk.run(.style(.apply(try desk.id("네모 항목"))))
    expect("  붙이면 글머리표도", try desk.state(at: body(3)).list.bullet, "■")
    try desk.run(.style(.apply(0)))
    check("  바탕글로 돌리면 글머리표도 빠짐", try desk.state(at: body(3)).list.isInList == false)
    try desk.run(.style(.apply(try desk.id("개요 1"))))
    let outline = try desk.state(at: body(3)).list
    check("개요 스타일은 개요 번호", outline.kind == .outline && outline.marker != nil, "\(outline)")
    try desk.run(.style(.apply(0)))
    _ = try desk.state(at: body(0))
    check("바탕글에는 목록을 담지 않음", try {
        try desk.run(.style(.apply(0)))
        try desk.run(.list(.bullet("●")))
        return (try? desk.run(.style(.redefine(0)))) == nil
    }())
    try desk.run(.undo)
}

func removing() throws {
    print("— 지우기와 옮기기")
    let desk = try Desk(["하나", "둘", "셋"])
    for (paragraph, name) in [(UInt32(0), "큰 제목"), (1, "인용"), (2, "부제목")] {
        _ = try desk.state(at: body(paragraph)); try desk.add(preset: name)
    }
    let names = { try (0..<3).map { try desk.style(at: $0).name ?? "-" } }
    try desk.run(.style(.setNext(try desk.id("큰 제목"), try desk.id("부제목"))))
    try desk.run(.style(.move(try desk.id("부제목"), to: 1)))
    expect("맨 앞(바탕글 다음)으로", try desk.sheet.styles.prefix(3).map(\.name), ["바탕글", "부제목", "본문"])
    expect("  문단의 스타일은 그대로", try names(), ["큰 제목", "인용", "부제목"])
    expect("  다음 스타일도 따라감", try desk.sheet[desk.named("큰 제목").next]?.name, "부제목")
    try desk.run(.style(.move(1, to: 4)))
    expect("뒤로", try desk.id("부제목"), 4)
    expect("  문단의 스타일은 그대로", try names(), ["큰 제목", "인용", "부제목"])
    try desk.run(.style(.move(0, to: 3)))
    expect("바탕글은 안 움직임", try desk.sheet.styles[0].name, "바탕글")
    expect("  기록도 없음", desk.last.historyEntries, 0)
    try desk.run(.style(.delete(try desk.id("큰 제목"))))
    expect("지우면 바탕글이 되고 모양은 남음", try (desk.style(at: 0).name!, short(desk.look(0, "하나"))) == ("바탕글", "16 굵게 #000000"), true)
    try desk.undo()
    expect("  되돌림", try names(), ["큰 제목", "인용", "부제목"])
    try desk.run(.style(.delete(try desk.id("인용"), replacement: try desk.id("큰 제목"))))
    expect("다른 스타일로 바꾸고 지우기", try names(), ["큰 제목", "큰 제목", "부제목"])
    expect("  모양도", short(try desk.look(1, "둘")), "16 굵게 #000000")
    check("바탕글은 못 지움", (try? desk.run(.style(.delete(0)))) == nil)
}

func tables() throws {
    print("— 표와 저장")
    let desk = try Desk(["표 위"])
    try desk.run(.command(.paragraphEnd(extend: false)))
    try desk.run(.table(.insert(rows: 2, cols: 2, texts: [["가", "나"], ["다", "라"]])))
    try desk.run(.cellBlock(.extend)); try desk.run(.cellBlock(.extend))
    try desk.add(preset: "작은 글")
    let info = desk.last.table!.info
    func cell(_ index: Int) -> TextPosition {
        TextPosition(section: 0, paragraph: info.paragraph, scalarOffset: 0, cellPath: [CellPathEntry(control: info.control, cell: UInt32(index), paragraph: 0)])
    }
    expect("셀 블록에 붙이기", try (0..<4).map { try desk.state(at: cell($0)).style.name }, Array(repeating: "작은 글", count: 4))
    let small = try desk.id("작은 글")
    try desk.run(.style(.modify(small, char: CharFormat(fontSize: 7))))
    expect("셀 안도 따라감", try (0..<4).map { try desk.state(at: cell($0)).char.fontSize?.points }, [7, 7, 7, 7])
    try desk.run(.select(.caret(at: body(0, 1))))
    try desk.run(.style(.add(NewStyle(name: "내 강조", isCharStyle: true, char: CharFormat(bold: true, textColor: "#7030A0")))))
    let sheet = try desk.sheet
    for format in [DocumentFormat.hwp, .hwpx] {
        let again = try desk.reopened(as: format)
        let other = try again.sheet
        expect("\(format) 로 저장해도 목록이 같음", other.styles.map { "\($0.id) \($0.name) \($0.englishName) \($0.isCharStyle) \($0.next) \($0.uses)" },
               sheet.styles.map { "\($0.id) \($0.name) \($0.englishName) \($0.isCharStyle) \($0.next) \($0.uses)" })
        check("  모양도 같음", zip(other.styles, sheet.styles).allSatisfy { $0.char == $1.char && $0.para == $1.para },
              zip(other.styles, sheet.styles).filter { $0.char != $1.char || $0.para != $1.para }.map(\.0.name).joined(separator: ", "))
        expect("  셀의 스타일", try again.state(at: cell(2)).style.name, "작은 글")
    }
}

// MARK: - 문서에서 무작위로

func random(_ url: URL, steps: Int, seed: UInt64) throws {
    let data = try Data(contentsOf: url), name = url.lastPathComponent
    let desk = try Desk(data)
    let before = try desk.fingerprint()
    var random = Random(state: seed)
    // 커서를 둘 수 있는 본문 문단.
    var places: [(TextPosition, Int)] = []
    for section in UInt32(0)..<8 {
        for paragraph in UInt32(0)..<400 {
            let position = TextPosition(section: section, paragraph: paragraph, scalarOffset: 0, cellPath: [])
            guard (try? desk.run(.select(.caret(at: position)))) != nil else { break }
            places.append((position, desk.last.inputText.text.unicodeScalars.count))
        }
    }
    let texts = try places.map { place -> String in
        try desk.run(.select(.caret(at: place.0))); return desk.last.inputText.text
    }
    var tried: [String: Int] = [:], slowest = (0.0, "")
    for _ in 0..<steps {
        let sheet = try desk.sheet, count = sheet.styles.count
        let first = places.randomElement(using: &random)!
        let reach = places.filter { $0.0.section == first.0.section && $0.0.paragraph >= first.0.paragraph && $0.0.paragraph < first.0.paragraph + 4 }.last!
        let isCaret = Bool.random(using: &random)
        let from = first.0.at(first.0.paragraph, Int.random(in: 0...first.1, using: &random))
        let to = reach.0.at(reach.0.paragraph, Int.random(in: 0...reach.1, using: &random))
        guard (try? desk.run(.select(isCaret ? .caret(at: from) : TextSelection(anchor: from, focus: to)))) != nil else { continue }
        let id = Int.random(in: 0..<count, using: &random), other = Int.random(in: 0..<count, using: &random)
        let action: StyleAction
        switch Int.random(in: 0..<14, using: &random) {
        case 0...3: action = .apply(id, overwrite: Bool.random(using: &random))
        case 4: action = .clearChar
        case 5: action = .redefine(id)
        case 6, 7: action = .modify(id, char: CharFormat(fontSize: Length(Double(Int.random(in: 6...20, using: &random)))))
        case 8: action = .modify(id, para: ParaFormat(spacingBefore: Length(Double(Int.random(in: 0...12, using: &random)))))
        case 9: action = sheet.missingPresets.randomElement(using: &random).map { .add($0.style) } ?? .clearChar
        case 10: action = .delete(id, replacement: Bool.random(using: &random) ? other : nil)
        case 11: action = .move(id, to: other)
        case 12: action = .rename(id, "이름 \(Int.random(in: 0..<9999, using: &random))")
        default: action = .setNext(id, other)
        }
        let start = Date()
        let didRun = (try? desk.run(.style(action))) != nil
        let time = -start.timeIntervalSinceNow * 1000
        if time > slowest.0 { slowest = (time, action.name) }
        tried[action.name, default: 0] += didRun ? 1 : 0
        if Int.random(in: 0..<6, using: &random) == 0 { try desk.undo() }
    }
    let after = try places.map { place -> String in
        try desk.run(.select(.caret(at: place.0))); return desk.last.inputText.text
    }
    check("\(name): 글은 그대로", texts == after)
    let sheet = try desk.sheet
    let ids = sheet.styles.map { "\($0.name)|\($0.next)|\($0.uses)|\($0.char.json as NSDictionary)|\($0.para.json as NSDictionary)" }
    for format in [DocumentFormat.hwp, .hwpx] {
        let other = try desk.reopened(as: format).sheet
        let seen = other.styles.map { "\($0.name)|\($0.next)|\($0.uses)|\($0.char.json as NSDictionary)|\($0.para.json as NSDictionary)" }
        let wrong = zip(ids, seen).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
        check("\(name): \(format) 로 저장해도 같음", ids.count == seen.count && wrong.isEmpty,
              "\(ids.count) → \(seen.count), 다른 것 \(wrong.prefix(4).map { "\n   \(ids[$0])\n   \(seen[$0])" }.joined())")
    }
    try desk.undoAll()
    check("\(name): 되돌리면 처음 파일", try desk.fingerprint() == before)
    print("   실행:", tried.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "), String(format: "· 가장 오래 %.0f ms (%@)", slowest.0, slowest.1))
}

let arguments = CommandLine.arguments
try EngineThread.shared.sync {
    if arguments.count > 1 {
        try random(URL(fileURLWithPath: arguments[1]), steps: arguments.count > 2 ? Int(arguments[2])! : 60,
                   seed: arguments.count > 3 ? UInt64(arguments[3])! : 1)
    } else {
        for part in [presets, applying, editing, characters, lists, removing, tables] { try part() }
    }
}
print(failures == 0 ? "모두 통과" : "실패 \(failures)")
exit(failures == 0 ? 0 : 1)
