import CryptoKit
import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 글머리표와 문단 번호를 앱의 편집 층(EditingSession)으로 확인한다.
// 문서를 주지 않으면 새 문서에서: 붙이기·떼기, 수준, 이어 세기와 새 번호, 모양 바꾸기, 키 동작, 자동 목록, 할 일, 표,
// 복사·붙이기, 저장했다 다시 열기.
// 문서를 주면 거기서 무작위로 목록 명령을 실행하며 글이 그대로인지, 되돌리면 원래 파일과 같은지, 저장해도 번호가 남는지 본다.
// 사용법: listprobe [문서] [무작위 횟수] [시드]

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

    func select(_ first: Int, _ last: Int) throws {
        _ = try state(at: body(last))
        let end = self.last.inputText.text.unicodeScalars.count
        try run(.select(TextSelection(anchor: body(first), focus: body(last, end))))
    }

    /// 본문 문단마다 수준만큼 들인 "번호 글".
    func view(in container: TextPosition = body(0)) throws -> [String] {
        var lines: [String] = []
        for index in UInt32(0)... {
            guard let state = try? state(at: container.at(index, 0)) else { break }
            let list = state.list
            let head = list.isInList ? String(repeating: "  ", count: list.level ?? 0) + (list.marker ?? list.bullet ?? "?") + " " : ""
            lines.append(head + last.inputText.text)
        }
        return lines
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

    var place: String {
        "문단\(paragraph)" + cellPath.map { " 표\($0.control) 셀\($0.cell) 문단\($0.paragraph)" }.joined()
    }
}

func body(_ paragraph: Int, _ offset: Int = 0) -> TextPosition {
    TextPosition(section: 0, paragraph: UInt32(paragraph), scalarOffset: UInt32(offset), cellPath: [])
}

func cell(_ cell: Int, _ paragraph: Int = 0) -> TextPosition {
    TextPosition(section: 0, paragraph: 0, scalarOffset: 0,
                 cellPath: [CellPathEntry(control: 2, cell: UInt32(cell), paragraph: UInt32(paragraph))])
}

func preset(_ first: String) -> [NumberLevel] { NumberPreset.all.first { $0.levels.marker(level: 0) == first }!.levels }
let standard = NumberPreset.standard.levels

/// 하고 되돌려 보고 다시 한다. 되돌린 문서는 원래 파일과 같아야 한다.
func step(_ desk: Desk, _ label: String, _ intent: EditIntent) throws {
    let (before, selection) = (try desk.fingerprint(), desk.last.selection!)
    try desk.run(.select(selection))
    try desk.run(intent)
    let after = try desk.fingerprint()
    guard before != after else { return check("\(label): 바뀌는 것이 있음", false) }
    try desk.undo()
    if try desk.fingerprint() != before { check("\(label): 되돌리면 원래대로", false) }
    if desk.last.selection != selection { check("\(label): 되돌리면 선택도 원래대로", false, "\(desk.last.selection!)") }
    try desk.run(.select(selection))
    try desk.run(intent)
    if try desk.fingerprint() != after { check("\(label): 다시 하면 같음", false) }
    try desk.run(.select(selection))
}

// MARK: - 새 문서

func basics() throws {
    print("— 붙이기와 떼기")
    let desk = try Desk(["가나다", "라마바", "", "사아자"])
    try desk.select(0, 3)
    try step(desk, "글머리표", .list(.bullet("■")))
    expect("고른 문단마다 글머리표 (빈 문단은 건너뜀)", try desk.view(), ["■ 가나다", "■ 라마바", "", "■ 사아자"])
    try desk.select(0, 3)
    expect("모두 글머리표가 아니면 종류를 모름", desk.last.formatState?.list.kind, nil)
    try desk.select(0, 1)
    expect("상태: 글머리표", desk.last.formatState?.list.bullet, "■")
    try step(desk, "번호로", .list(.number(standard)))
    expect("글머리표를 번호로", try desk.view(), ["1. 가나다", "2. 라마바", "", "■ 사아자"])
    _ = try desk.state(at: body(0))
    let same = try desk.fingerprint()
    try desk.run(.list(.number(standard)))
    let isIdle = desk.last.historyEntries == 0
    check("같은 번호를 또 매기면 그대로", try isIdle && same == desk.fingerprint())
    _ = try desk.state(at: body(0, 2))
    try step(desk, "떼기", .list(.clear))
    expect("하나만 떼면 뒤가 1번부터", try desk.view(), ["가나다", "1. 라마바", "", "■ 사아자"])
    // 커서는 번호 뒤에 선다.
    _ = try desk.state(at: body(0))
    let plain = desk.last.caret!
    _ = try desk.state(at: body(1))
    check("커서가 번호 뒤에 섬", desk.last.caret!.x > plain.x + 10, "\(plain.x) → \(desk.last.caret!.x)")
    try desk.undoAll()
}

func keys() throws {
    print("— 자판")
    let desk = try Desk()
    try desk.run(.list(.bullet("●")))
    try desk.type("첫째⏎둘째⏎")
    expect("Return 이면 이어짐", try desk.view(), ["● 첫째", "● 둘째", "● "])
    _ = try desk.state(at: body(2))
    try desk.type("⇥셋째⏎넷째⏎⇥다섯째⏎")
    expect("Tab 이면 한 수준 아래", try desk.view(), ["● 첫째", "● 둘째", "  ○ 셋째", "  ○ 넷째", "    ■ 다섯째", "    ■ "])
    _ = try desk.state(at: body(5))
    let deep = desk.last.caret!.x
    try desk.type("⏎")
    expect("빈 문단에서 Return 이면 한 수준 위", try desk.view().last, "  ○ ")
    _ = try desk.state(at: body(5))
    check("수준만큼 여백이 줄어듦", abs(deep - desk.last.caret!.x - 1000 / 75) < 0.6, "\(deep) → \(desk.last.caret!.x)")
    try desk.type("⏎")
    expect("한 번 더", try desk.view().last, "● ")
    _ = try desk.state(at: body(5))
    try desk.type("⏎")
    expect("1수준이면 목록이 끝남", try desk.view().last, "")
    expect("문단은 늘지 않음", try desk.view().count, 6)
    _ = try desk.state(at: body(5))
    try desk.type("끝")
    _ = try desk.state(at: body(4))
    try desk.type("⌫")
    expect("첫머리에서 ⌫ 이면 글머리표만 뗌", try desk.view()[4], "다섯째")
    _ = try desk.state(at: body(4))
    try desk.type("⌫")
    expect("한 번 더 누르면 앞 문단과 이어짐", try desk.view()[3], "  ○ 넷째다섯째")
    try desk.undo()
    expect("되돌리기는 따로따로", try desk.view()[4], "다섯째")
    try desk.undo()
    expect("글머리표까지 되돌림", try desk.view()[4], "    ■ 다섯째")
    _ = try desk.state(at: body(0, 1))
    try desk.type("⇥")
    expect("글 가운데에서 Tab 은 탭 문자", try desk.view()[0], "● 첫\t째")
    try desk.undo()
    _ = try desk.state(at: body(0))
    try desk.type("⇤")
    expect("1수준에서 ⇧Tab", desk.last.notice?.text, "가장 위 수준이에요")
    try desk.select(0, 1)
    try desk.type("⇥")
    expect("여러 문단을 골라 Tab", Array(try desk.view()[0...1]), ["  ○ 첫째", "  ○ 둘째"])
    try desk.select(5, 5)
    let text = try desk.view()[5]
    try desk.run(.select(TextSelection(anchor: body(4), focus: body(5, 1))))
    try desk.type("⇥")
    expect("목록이 아닌 문단은 여백만", try desk.view()[5], text)
    expect("여백 10pt", try desk.state(at: body(5)).para.marginLeft?.points, 10)
    try desk.undoAll()
    expect("모두 되돌림", try desk.view(), [""])
}

func numbers() throws {
    print("— 번호 세기")
    let desk = try Desk(["가", "나", "다", "글", "라", "마", "글", "바"])
    try desk.select(0, 2)
    try desk.run(.list(.number(standard)))
    _ = try desk.state(at: body(4))
    try desk.run(.list(.number(standard)))
    expect("이어진 목록 뒤에 글이 있으면 새 목록", try desk.view(), ["1. 가", "2. 나", "3. 다", "글", "1. 라", "마", "글", "바"])
    _ = try desk.state(at: body(4))
    try desk.undo()
    _ = try desk.state(at: body(4))
    try desk.run(.list(.number(standard)))
    expect("새 목록이라고 알려 줌", desk.last.notice?.choice?.action, .list(.continuePrevious))
    expect("이어서 셀 때의 번호", desk.last.formatState?.list.continued, "4.")
    try step(desk, "앞 번호에 이어서", .list(.continuePrevious))
    expect("앞 목록에 이어짐", try desk.view()[4], "4. 라")
    _ = try desk.state(at: body(5))
    try desk.run(.list(.number(standard)))
    expect("바로 뒤는 이어서", try desk.view()[5], "5. 마")
    _ = try desk.state(at: body(4))
    try step(desk, "새 번호로 시작", .list(.restart(1)))
    expect("뒤 문단도 따라옴", try desk.view(), ["1. 가", "2. 나", "3. 다", "글", "1. 라", "2. 마", "글", "바"])
    _ = try desk.state(at: body(1))
    try step(desk, "7번부터", .list(.restart(7)))
    expect("가운데에서 7번부터", try desk.view(), ["1. 가", "7. 나", "8. 다", "글", "1. 라", "2. 마", "글", "바"])
    _ = try desk.state(at: body(0))
    try step(desk, "첫 문단을 9번부터", .list(.restart(9)))
    expect("첫 번호만 바꾸면 그 목록만", try desk.view()[0...2], ["9. 가", "7. 나", "8. 다"])

    // 제목처럼 띄엄띄엄 매기는 번호.
    let titles = try Desk(["개요", "글", "배경", "글", "글", "계획"])
    for index in [0, 2, 5] {
        _ = try titles.state(at: body(index))
        try titles.run(.list(.number(standard)))
    }
    expect("제목 번호는 이어서", try titles.view(), ["1. 개요", "글", "2. 배경", "글", "글", "3. 계획"])
    _ = try titles.state(at: body(5))
    expect("이어서 셌다고 알려 줄 상태", titles.last.formatState?.list.skipsText, true)
    try titles.run(.list(.restart(1)))
    expect("1번부터로 바꿈", try titles.view()[5], "1. 계획")

    // 수준과 번호.
    let deep = try Desk(["가", "나", "다", "라", "마", "바"])
    try deep.select(0, 5)
    try deep.run(.list(.number(standard)))
    try deep.select(1, 4)
    try step(deep, "수준 내리기", .list(.shiftLevel(1)))
    try deep.select(2, 3)
    try deep.run(.list(.shiftLevel(1)))
    expect("수준마다 따로 셈", try deep.view(), ["1. 가", "  가. 나", "    1) 다", "    2) 라", "  나. 마", "2. 바"])
    _ = try deep.state(at: body(3))
    try step(deep, "아래 수준에서 새로", .list(.restart(5)))
    expect("아래 수준만 새로 셈", try deep.view(), ["1. 가", "  가. 나", "    1) 다", "    5) 라", "  나. 마", "2. 바"])
    try deep.select(0, 5)
    try deep.run(.list(.number(NumberPreset.outline.levels)))
    expect("1.1. 모양", try deep.view(), ["1. 가", "  1.1. 나", "    1.1.1. 다", "    1.1.2. 라", "  1.2. 마", "2. 바"])
    _ = try deep.state(at: body(4))
    try step(deep, "1.2. 를 1.1. 로", .list(.restart(1)))
    expect("위 수준의 번호는 그대로", try deep.view(), ["1. 가", "  1.1. 나", "    1.1.1. 다", "    1.1.2. 라", "  1.1. 마", "2. 바"])
    _ = try deep.state(at: body(1))
    try deep.run(.list(.shiftLevel(-1)))
    try deep.run(.list(.shiftLevel(-1)))
    expect("1수준보다 위로는 안 감", deep.last.notice?.text, "가장 위 수준이에요")
}

func shapes() throws {
    print("— 번호 모양")
    let desk = try Desk(["가", "나", "다", "라"])
    try desk.select(0, 3)
    try desk.run(.list(.number(standard)))
    _ = try desk.state(at: body(1))
    try desk.run(.list(.number(preset("①"))))
    expect("커서만 있으면 그 문단만", try desk.view(), ["1. 가", "① 나", "2. 다", "3. 라"])
    _ = try desk.state(at: body(1))
    try desk.undo()
    _ = try desk.state(at: body(1))
    try desk.run(.list(.number(preset("①"))))
    let choice = desk.last.notice?.choice
    expect("목록 전체를 바꾸는 단추", choice?.action, .list(.number(preset("①"), wholeList: true)))
    try desk.undo()
    try step(desk, "목록 전체", .list(.number(preset("①"), wholeList: true)))
    expect("목록 전체가 바뀜", try desk.view(), ["① 가", "② 나", "③ 다", "④ 라"])
    try desk.select(1, 2)
    try desk.run(.list(.shiftLevel(1)))
    _ = try desk.state(at: body(2))
    let levels = preset("(1)").shifted(to: 1, keeping: desk.last.formatState!.list.levels!)
    try desk.run(.list(.number(levels, wholeList: true)))
    expect("아래 수준에서 고르면 그 수준이 그 모양", try desk.view(), ["① 가", "  (1) 나", "  (2) 다", "② 라"])
    for item in NumberPreset.all {
        try desk.select(0, 3)
        try desk.run(.list(.number(item.levels)))
        let first = try desk.view()[0]
        check("견본 \(item.name)", first == item.levels.marker(level: 0) + " 가", first)
        if NumberPreset.matching(try desk.state(at: body(0)).list.levels) != item { check("견본을 알아봄 \(item.name)", false) }
    }
    // 글머리표와 번호의 꾸밈.
    try desk.select(0, 3)
    try desk.run(.list(.number(standard)))
    _ = try desk.state(at: body(3))
    let before = desk.last.caret!.x
    try step(desk, "간격", .list(.customize(ListStyle(distance: 200))))
    check("간격을 넓히면 글이 밀림", desk.last.caret!.x > before + 15, "\(before) → \(desk.last.caret!.x)")
    try step(desk, "색", .list(.customize(ListStyle(char: CharFormat(bold: true, textColor: "#ff0000")))))
    let list = try desk.state(at: body(0)).list
    check("같은 목록의 번호 모두", list.distance == 200 && list.char?.textColor == "#ff0000" && list.char?.bold == true, "\(list)")
    expect("크기는 본문을 따름", list.char?.fontSize, nil)
    _ = try desk.state(at: body(0))
    try step(desk, "번호 서식", .list(.customize(ListStyle(format: "<^1>", style: NumberStyle.jamo.rawValue))))
    expect("번호 서식", try desk.view(), ["<ㄱ> 가", "  가. 나", "  나. 다", "<ㄴ> 라"])
    try step(desk, "본문 모양 따르기", .list(.customize(ListStyle(followsText: true))))
    expect("본문을 따름", try desk.state(at: body(0)).list.followsText, true)
    try desk.select(0, 3)
    try desk.run(.list(.bullet("●")))
    try desk.select(0, 0)
    try step(desk, "글머리표 색", .list(.customize(ListStyle(char: CharFormat(textColor: "#0000ff")))))
    expect("같은 글머리표를 쓰는 이웃도", try desk.state(at: body(3)).list.char?.textColor, "#0000ff")
    _ = try desk.state(at: body(3))
    try desk.run(.list(.bullet("★")))
    expect("글자를 바꿔도 색은 남음", try desk.state(at: body(3)).list.char?.textColor, "#0000ff")
    // 이어서 끄는 막대는 실행 취소 하나.
    let entries = desk.undoList.count
    for distance in [60, 70, 80, 90] { try desk.run(.list(.customize(ListStyle(distance: distance)))) }
    expect("막대를 끌면 실행 취소 하나", desk.undoList.count, entries + 1)
}

func automatic() throws {
    print("— 자동 목록")
    let desk = try Desk()
    try desk.type("1. ")
    expect("\"1. \" 은 번호", try desk.view(), ["1. "])
    expect("알려 줌", desk.last.notice, nil)
    _ = try desk.state(at: body(0))
    try desk.undo()
    expect("되돌리면 친 글자", try desk.view(), ["1. "])
    expect("목록은 아님", try desk.state(at: body(0)).list.kind, ListState.Kind.none)
    try desk.undoAll()
    try desk.type("- 하나⏎둘⏎⏎1) 셋⏎넷⏎⏎가. 다섯⏎⏎* 여섯⏎⏎[] 일곱")
    expect("치는 대로 목록", try desk.view(), ["- 하나", "- 둘", "1) 셋", "2) 넷", "가. 다섯", "● 여섯", "☐ 일곱"])
    let more = try Desk(["가", "나"])
    try more.select(0, 1)
    try more.run(.list(.number(standard)))
    _ = try more.state(at: body(1, 1))
    try more.type("⏎⏎1. 새로")
    expect("바로 뒤에 \"1. \" 을 치면 1번부터", try more.view(), ["1. 가", "2. 나", "1. 새로"])
    let not = try Desk()
    try not.type("2027. 1. 1⏎3. 1운동⏎A. B⏎가 나")
    expect("날짜나 다른 글은 그대로", try not.view(), ["2027. 1. 1", "3. 1운동", "A. B", "가 나"])
    _ = try not.state(at: body(3, 1))
    try not.type(" ")
    expect("글 가운데의 빈칸", try not.view()[3], "가  나")
}

func toDo() throws {
    print("— 할 일")
    let desk = try Desk(["장보기", "빨래"])
    try desk.select(0, 1)
    try desk.run(.list(.bullet(BulletChoice.toDo)))
    _ = try desk.state(at: body(0))
    let caret = desk.last.caret!
    func click(_ dx: Double) throws { try desk.run(.click(page: 0, x: caret.x + dx, y: caret.y + caret.height / 2, extend: false)) }
    try click(-caret.height * 0.9)
    expect("네모를 누르면 체크", try desk.view(), ["☑ 장보기", "☐ 빨래"])
    try click(-caret.height * 0.9)
    expect("다시 누르면 풀림", try desk.view(), ["☐ 장보기", "☐ 빨래"])
    try click(6)
    expect("글을 누르면 그대로", try desk.view(), ["☐ 장보기", "☐ 빨래"])
    try click(-caret.height * 0.9)
    try desk.undo()
    expect("체크도 되돌림", try desk.view(), ["☐ 장보기", "☐ 빨래"])
    try desk.run(.select(.caret(at: body(0, 3))))
    try desk.run(.list(.check(true)))
    try desk.type("⏎청소")
    expect("새 할 일은 안 한 채로", try desk.view(), ["☑ 장보기", "☐ 청소", "☐ 빨래"])
    _ = try desk.state(at: body(1))
    try desk.type("⇥")
    expect("수준을 내려도 네모", try desk.view(), ["☑ 장보기", "  ☐ 청소", "☐ 빨래"])
}

func tables() throws {
    print("— 표")
    let desk = try Desk()
    try desk.run(.table(.insert(rows: 3, cols: 2, texts: [["a", "b"], ["c", "d"], ["e", "f"]])))
    let first = desk.last.selection!.focus
    func place(_ cell: Int) -> TextPosition {
        var position = first
        position.cellPath[0].cell = UInt32(cell)
        return position.at(0, 0)
    }
    _ = try desk.state(at: place(0))
    try step(desk, "셀 안 글머리표", .list(.bullet("•")))
    expect("셀 안에도 글머리표", try desk.view(in: place(0)), ["• a"])
    _ = try desk.state(at: place(0))
    try desk.type("⇥")
    expect("표에서는 Tab 이 셀을 옮김", desk.last.selection?.focus, place(1))
    // 첫 칸을 골라 번호를 매긴다.
    _ = try desk.state(at: place(0))
    try desk.run(.cellBlock(.extend))
    try desk.run(.command(.moveDown(extend: true)))
    try desk.run(.command(.moveDown(extend: true)))
    try desk.run(.list(.number(standard)))
    expect("고른 셀들에 이어서 번호", try [0, 2, 4].flatMap { try desk.view(in: place($0)) }, ["1. a", "2. c", "3. e"])
    expect("옆 칸은 그대로", try desk.view(in: place(1)), ["b"])
    _ = try desk.state(at: place(3))
    try desk.type("- ")
    expect("셀 안에서도 저절로 목록", try desk.view(in: place(3)), ["- d"])
    for format in [DocumentFormat.hwp, .hwpx] {
        let again = try desk.reopened(as: format)
        expect("\(format.rawValue): 셀의 번호", try [0, 2, 4].flatMap { try again.view(in: place($0)) }, ["1. a", "2. c", "3. e"])
    }

    // 첫 칸이 연번인 표: 줄을 넣고 지우면 번호가 따라온다.
    let serial = try Desk()
    try serial.run(.table(.insert(rows: 10, cols: 2, texts: (1...10).map { ["", "항목 \($0)"] })))
    _ = try serial.state(at: place(0))
    try serial.run(.cellBlock(.extend))
    for _ in 0..<9 { try serial.run(.command(.moveDown(extend: true))) }
    try serial.run(.list(.number(standard)))
    func serials(_ rows: Int) throws -> [String] { try (0..<rows).map { try serial.state(at: place($0 * 2)).list.marker ?? "-" } }
    let before = try serial.fingerprint()
    expect("연번 칸", try serials(10), (1...10).map { "\($0)." })
    _ = try serial.state(at: place(4))
    try serial.run(.table(.insertRows(below: false, count: 1, enter: false)))
    expect("줄을 넣으면 번호가 늘어남", try serials(11), (1...11).map { "\($0)." })
    expect("  옆 칸의 글은 그대로", try serial.view(in: place(2 * 3 + 1)), ["항목 3"])
    _ = try serial.state(at: place(0))
    try serial.run(.table(.deleteRows))
    expect("줄을 지우면 번호가 당겨짐", try serials(10), (1...10).map { "\($0)." })
    try serial.undo()
    try serial.undo()
    expect("  되돌리면 그대로", try serial.fingerprint(), before)
}

func saving() throws {
    print("— 저장")
    let desk = try Desk((0..<14).map { "문단 \($0)" })
    try desk.select(0, 4)
    try desk.run(.list(.number(standard)))
    try desk.select(1, 3)
    try desk.run(.list(.shiftLevel(1)))
    _ = try desk.state(at: body(2))
    try desk.run(.list(.restart(4)))
    try desk.select(5, 7)
    try desk.run(.list(.bullet("□")))
    try desk.select(6, 7)
    try desk.run(.list(.shiftLevel(1)))
    _ = try desk.state(at: body(7))
    try desk.run(.list(.shiftLevel(1)))
    try desk.run(.list(.customize(ListStyle(distance: 120, align: 1, widthAdjust: 12, char: CharFormat(bold: true, textColor: "#00aa00")))))
    try desk.select(8, 9)
    try desk.run(.list(.number(preset("제1조"))))
    _ = try desk.state(at: body(9))
    try desk.run(.list(.shiftLevel(1)))
    try desk.select(10, 11)
    try desk.run(.list(.bullet(BulletChoice.toDo)))
    try desk.run(.select(.caret(at: body(11))))
    try desk.run(.list(.check(true)))
    _ = try desk.state(at: body(12))
    try desk.run(.list(.number(NumberPreset.outline.levels)))
    let want = [
        "1. 문단 0", "  가. 문단 1", "  라. 문단 2", "  마. 문단 3", "2. 문단 4", "□ 문단 5", "  ○ 문단 6", "    - 문단 7",
        "제1조 문단 8", "  ① 문단 9", "☐ 문단 10", "☑ 문단 11", "1. 문단 12", "문단 13",
    ]
    expect("한 문서에 여러 목록", try desk.view(), want)
    let states = try (0..<14).map { try desk.state(at: body($0)) }
    var fingerprints: [DocumentFormat: Desk] = [:]
    for format in [DocumentFormat.hwp, .hwpx] {
        let again = try desk.reopened(as: format)
        expect("\(format.rawValue): 다시 열어도 같음", try again.view(), want)
        let got = try (0..<14).map { try again.state(at: body($0)) }
        for (index, pair) in zip(states, got).enumerated() where pair.0.list != pair.1.list || pair.0.para.marginLeft != pair.1.para.marginLeft {
            check("\(format.rawValue): 문단 \(index) 의 상태", false, "\n     \(pair.0.list)\n     \(pair.1.list)")
        }
        fingerprints[format] = again
    }
    // 다시 연 문서에서도 이어서 고칠 수 있다.
    for (format, again) in fingerprints {
        _ = try again.state(at: body(4))
        try again.run(.list(.restart(1)))
        _ = try again.state(at: body(7))
        try again.run(.list(.shiftLevel(-1)))
        let view = try again.view()
        expect("\(format.rawValue): 다시 연 문서에서 고치기", [view[4], view[7]], ["1. 문단 4", "  ○ 문단 7"])
    }
}

func copying() throws {
    print("— 복사와 모양 복사")
    let desk = try Desk(["가", "나", "다", "라"])
    try desk.select(0, 2)
    try desk.run(.list(.number(standard)))
    try desk.select(0, 1)
    try desk.run(.copy)
    let content = desk.last.clipboard!
    try desk.run(.select(.caret(at: body(3, 1))))
    try desk.type("⏎")
    try desk.run(.pasteFragment(id: content.fragment!, html: content.html ?? "", plain: content.plain))
    expect("앱 안에서 붙이면 번호째", try desk.view(), ["1. 가", "2. 나", "3. 다", "라", "4. 가", "5. 나"])
    expect("글자로 붙일 때의 번호", content.plain, "1. 가\n2. 나")
    print("   HTML:", (content.html ?? "").prefix(600))
    // 모양 복사: 목록까지 따라간다.
    let style = try desk.state(at: body(1))
    try desk.run(.select(.caret(at: body(3))))
    try desk.run(.pasteShape(char: style.char, para: style.para))
    expect("모양을 붙이면 목록도", try desk.view()[3], "4. 라")
    let plain = try Desk(["보통", "글"])
    _ = try plain.state(at: body(1))
    try plain.run(.list(.bullet("●")))
    let normal = try plain.state(at: body(0))
    try plain.run(.select(.caret(at: body(1))))
    try plain.run(.pasteShape(char: normal.char, para: normal.para))
    expect("보통 문단의 모양을 붙이면 목록이 풀림", try plain.view(), ["보통", "글"])
    for html in ["<ul><li>하나</li><li>둘<ul><li>셋</li></ul></li></ul>", "<ol><li>하나</li><li>둘</li></ol>"] {
        let web = try Desk()
        try web.run(.pasteHtml(html: html, plain: "하나\n둘"))
        print("   웹의 목록:", try web.view())
    }
}

/// 여러 줄짜리 문단: 둘째 줄이 번호 뒤에 맞고, 번호가 두 자리가 되면 줄을 다시 짠다.
func layout() throws {
    print("— 줄")
    let long = String(repeating: "여러 줄로 나뉘는 긴 문단을 번호와 함께 놓는다 ", count: 8)
    let desk = try Desk(Array(repeating: long, count: 3))
    func lines(_ index: Int) throws -> [PageBounds] {
        try desk.select(index, index)
        return desk.last.selectionRects.map(\.bounds)
    }
    let plain = try lines(0)
    let right = plain.map { $0.x + $0.width }.max()!
    try desk.select(0, 2)
    try desk.run(.list(.number(standard)))
    let numbered = try lines(2)
    check("둘째 줄이 첫 줄의 글에 맞음", abs(numbered[0].x - numbered[1].x) < 0.6, "\(numbered[0].x) \(numbered[1].x)")
    check("오른쪽 끝을 넘지 않음", numbered.allSatisfy { $0.x + $0.width < right + 1.5 }, "\(numbered.map { $0.x + $0.width }) / \(right)")
    _ = try desk.state(at: body(0))
    try desk.run(.list(.restart(98)))
    let wide = try lines(2)
    check("세 자리 번호는 글이 밀림", wide[0].x > numbered[0].x + 8, "\(numbered[0].x) → \(wide[0].x)")
    check("밀린 문단도 오른쪽 끝을 넘지 않음", wide.allSatisfy { $0.x + $0.width < right + 1.5 }, "\(wide.map { $0.x + $0.width }) / \(right)")
    // 손대지 않은 문단도 번호의 자릿수가 바뀌면 줄을 새로 짠다. 처음부터 그 번호로 만든 문단과 같아야 한다.
    func list(_ count: Int) throws -> Desk {
        let desk = try Desk(Array(repeating: long, count: count))
        try desk.select(0, count - 1)
        try desk.run(.list(.number(standard)))
        return desk
    }
    func shape(_ desk: Desk, _ index: Int) throws -> [String] {
        try desk.select(index, index)
        return desk.last.selectionRects.map { String(format: "%.1f+%.1f", $0.bounds.x, $0.bounds.width) }
    }
    let ten = try shape(try list(10), 9), nine = try shape(try list(9), 8)
    let growing = try list(9)
    /// 한 문단의 줄들이 기대와 같은지.
    func compare(_ label: String, _ index: Int, _ want: [String]) throws {
        let got = try shape(growing, index)
        check(label, got == want, "\(got)\n     \(want)")
    }
    check("10번은 9번보다 글이 밀림", ten != nine)
    _ = try growing.state(at: body(0, long.unicodeScalars.count))
    try growing.type("⏎")
    try growing.type("새 항목")
    try compare("항목을 끼워 넣어 9번이 10번이 되면 줄도 바뀜", 9, ten)
    _ = try growing.state(at: body(1))
    try growing.type("⌫⌫")
    try compare("  다시 9번이 되면 줄도 돌아옴", 8, nine)
    try growing.undo()
    try growing.undo()
    try growing.undo()
    try growing.run(.select(.caret(at: body(0))))
    try growing.run(.paste("붙인 글\n둘째"))
    try compare("  붙여서 10번이 되어도", 9, ten)
    try growing.run(.select(TextSelection(anchor: body(0), focus: body(1, 1))))
    for text in ["ㄱ", "가"] { try growing.run(.mark(text)) }
    try growing.run(.insert("가"))
    try compare("  여러 문단을 골라 조합해서 쳐도", 8, nine)
    for format in [DocumentFormat.hwp, .hwpx] {
        let again = try desk.reopened(as: format)
        try again.select(2, 2)
        let got = again.last.selectionRects.map(\.bounds)
        let same = got.count == wide.count && zip(got, wide).allSatisfy { abs($0.x - $1.x) < 1 && abs($0.y - $1.y) < 1 }
        check("\(format.rawValue): 다시 열어도 줄이 같음", same, "\(got)\n     \(wide)")
    }
}

// MARK: - 문서에서 무작위로

func paragraphs(_ desk: Desk) -> [TextPosition] {
    var result: [TextPosition] = []
    func cells(in host: TextPosition, depth: Int) {
        for control in UInt32(0)..<(depth == 0 ? 6 : 1) {
            var cell = host
            cell.scalarOffset = 0
            cell.cellPath.append(CellPathEntry(control: control, cell: 0, paragraph: 0))
            while (try? desk.state(at: cell)) != nil {
                result.append(cell)
                if depth == 0 { cells(in: cell, depth: 1) }
                cell.cellPath[depth].paragraph += 1
                if (try? desk.state(at: cell)) == nil {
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
            guard (try? desk.state(at: place)) != nil else { break }
            result.append(place)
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
    var all = paragraphs(desk)
    let total = all.count
    if all.count > 400 { all = Array(all.shuffled(using: &random).prefix(400)) }
    var wrong: [String: (count: Int, example: String)] = [:]
    func fail(_ kind: String, _ detail: String) { wrong[kind] = (wrong[kind].map { $0.count + 1 } ?? 1, wrong[kind]?.example ?? detail) }
    func text(at place: TextPosition) throws -> String {
        _ = try desk.state(at: place)
        return desk.last.inputText.text
    }
    // 한 번 편집해서 줄 정보가 새로 저장되는 차이를 미리 치른다.
    let original = try desk.fingerprint()
    let texts = try all.map(text)
    var slowest = (0.0, "")
    var done = 0
    for _ in 0..<steps {
        guard let place = all.randomElement(using: &random) else { break }
        _ = try desk.state(at: place)
        let list = desk.last.formatState!.list
        // 이어진 몇 문단을 함께 고르기도 한다.
        var end = place.at(place.leafParagraph + UInt32.random(in: 0...3, using: &random), 0)
        if (try? desk.state(at: end)) == nil { end = place }
        var actions: [ListAction] = [
            .bullet(BulletChoice.all.randomElement(using: &random)!), .number(NumberPreset.all.randomElement(using: &random)!.levels),
            .shiftLevel(1), .shiftLevel(1), .shiftLevel(-1), .bullet(BulletChoice.toDo),
        ]
        if list.isInList {
            actions += [.clear, .check(true), .customize(ListStyle(distance: Int.random(in: 0...150, using: &random))),
                        .customize(ListStyle(char: CharFormat(textColor: "#123456")))]
        }
        if list.kind == .number { actions += [.restart(Int.random(in: 1...30, using: &random)), .number(standard, wholeList: true)] }
        if list.continued != nil { actions.append(.continuePrevious) }
        let action = actions.randomElement(using: &random)!
        try desk.run(.select(TextSelection(anchor: place, focus: end)))
        let started = Date()
        do { try desk.run(.list(action)) } catch {
            fail("실패", "\(place.place) \(action.json) \(error)")
            break
        }
        let time = -started.timeIntervalSinceNow
        if time > slowest.0 { slowest = (time, "\(action.name) \(place.place)") }
        if desk.last.documentChanged { done += 1 }
        if case .bullet(let character) = action, try desk.state(at: place).list.bullet != character, texts[all.firstIndex(of: place)!] != "" {
            fail("글머리표가 안 붙음", "\(place.place) \(character)")
        }
    }
    for (place, old) in zip(all, texts) where try text(at: place) != old { fail("글이 바뀜", place.place) }
    // 저장했다 다시 열어도 번호가 같은지.
    let states = try all.map { try desk.state(at: $0).list }
    for format in [DocumentFormat.hwp, .hwpx] {
        let again = try desk.reopened(as: format)
        for (place, want) in zip(all, states) {
            guard let got = try? again.state(at: place).list else {
                fail("\(format.rawValue): 그 자리가 없음", place.place)
                continue
            }
            if got != want { fail("\(format.rawValue): 저장하면 달라짐", "\(place.place)\n     \(want)\n     \(got)") }
        }
    }
    // 실행 취소는 엔진이 기억하는 만큼만 된다.
    let remembered = desk.undoList.reduce(0, +) <= 48
    try desk.undoAll()
    if remembered, desk.last.notice == nil, try desk.fingerprint() != original { fail("모두 되돌려도 파일이 다름", "") }
    let name = url.lastPathComponent
    let detail = "문단 \(total)개, \(done)/\(steps)번 바뀜 · 가장 느린 것 \(Int(slowest.0 * 1000))ms (\(slowest.1))"
    print(wrong.isEmpty ? "✅" : "❌", "\(name): \(detail)")
    if !wrong.isEmpty { failures += 1 }
    for (kind, value) in wrong.sorted(by: { $0.key < $1.key }) { print("   \(kind) \(value.count)번 — \(value.example)") }
}

let arguments = CommandLine.arguments
try EngineThread.shared.sync {
    if arguments.count > 1, arguments[1] != "-" {
        try random(URL(fileURLWithPath: arguments[1]), steps: arguments.count > 2 ? Int(arguments[2])! : 40,
                   seed: arguments.count > 3 ? UInt64(arguments[3])! : 1)
        return
    }
    for (name, test) in [("basics", basics), ("keys", keys), ("numbers", numbers), ("shapes", shapes), ("automatic", automatic),
                         ("toDo", toDo), ("tables", tables), ("saving", saving), ("copying", copying), ("layout", layout)] {
        do { try test() } catch { check("\(name) 이 끝까지 돌아감", false, "\(error)") }
    }
}
print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
exit(failures == 0 ? 0 : 1)
