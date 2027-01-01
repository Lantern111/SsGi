import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 실행 취소·다시 실행을 앱의 편집 층(EditingSession)으로 확인한다: 낱말 단위로 묶기, 깊이, 무작위로 섞어도 맞는지.
// 사용법: undoprobe [무작위 단계 수] [시드]
let steps = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1])! : 400
let seed = CommandLine.arguments.count > 2 ? UInt64(CommandLine.arguments[2])! : 1

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label, ok ? "" : detail())
}

/// 앱의 실행 취소 목록까지 흉내 낸 편집기. 목록 하나가 엔진 기록 몇 개인지 함께 센다.
final class Desk {
    let session: EditingSession
    private(set) var last: EditSnapshot
    /// 앱의 실행 취소·다시 실행 목록 (한 항목이 되돌릴 엔진 기록 수)
    private(set) var undoList: [Int] = []
    private(set) var redoList: [Int] = []

    init() throws {
        session = try EditingSession(engine: RhwpEngine(), data: Data())
        last = try session.perform(.insert("처음"))
        undoList = [last.historyEntries]
    }

    func run(_ intent: EditIntent) throws {
        last = try session.perform(intent)
        if intent.isUndoable, last.historyEntries > 0 {
            undoList.append(last.historyEntries)
            redoList = []
        }
    }

    /// 한글 입력기처럼 한 글자를 조합해서 넣는다.
    func compose(_ syllable: Character) throws {
        // ㅎ → 하 → 한 처럼 자모가 하나씩 붙는다.
        let pieces = Array(String(syllable).decomposedStringWithCanonicalMapping.unicodeScalars)
        for count in 1...pieces.count {
            try run(.mark(String(String.UnicodeScalarView(pieces.prefix(count))).precomposedStringWithCanonicalMapping))
        }
        try run(.insert(String(syllable)))
    }

    func type(_ text: String) throws {
        for character in text {
            if ("가"..."힣").contains(character) { try compose(character) } else { try run(.insert(String(character))) }
        }
    }

    func undo() throws {
        guard let count = undoList.popLast() else { return }
        for _ in 0..<count { last = try session.perform(.undo) }
        redoList.append(count)
    }

    func redo() throws {
        guard let count = redoList.popLast() else { return }
        for _ in 0..<count { last = try session.perform(.redo) }
        undoList.append(count)
    }

    /// 문서 내용 전체 (본문과 표 글, 글자 모양까지 담긴 저장본에서 비교할 부분).
    func content() throws -> String {
        let prepared = try session.prepareSave(as: .hwpx)
        try session.acknowledgeSave(prepared)
        let again = try EditingSession(engine: RhwpEngine(), data: prepared.data)
        defer { again.close() }
        let body = (try? again.perform(.command(.selectAll))).flatMap { _ in try? again.perform(.copy).clipboard?.html } ?? ""
        let texts = ["가", "나", "다", "처음", "낱말", "표"].map { word in
            "\(word)\((try? again.find(word, caseSensitive: true).total) ?? -1)"
        }.joined(separator: ",")
        let codes = try again.layoutCodeSummary().map { "\($0.kind)\($0.count)" }.joined(separator: ",")
        return "\(body)|\(texts)|\(codes)"
    }
}

func words() throws {
    print("— 낱말 단위")
    let desk = try Desk()
    try desk.type(" 안녕하세요 반갑습니다 hello")
    func text() throws -> String {
        _ = try desk.session.perform(.command(.selectAll))
        return try desk.session.perform(.copy).clipboard?.plain ?? ""
    }
    var line = try text()
    check("친 글", line == "처음 안녕하세요 반갑습니다 hello", line)
    var seen: [String] = []
    for _ in 0..<4 { try desk.undo(); seen.append(try text()) }
    check("⌘Z 네 번이면 낱말씩 사라짐", seen == ["처음 안녕하세요 반갑습니다 ", "처음 안녕하세요 ", "처음 ", ""], "\(seen)")
    for _ in 0..<4 { try desk.redo() }
    line = try text()
    check("다시 실행하면 모두 돌아옴", line == "처음 안녕하세요 반갑습니다 hello", line)

    try desk.run(.command(.lineEnd(extend: false)))
    for _ in 0..<5 { try desk.run(.command(.deleteBackward)) }
    line = try text()
    check("지우기 다섯 번", line == "처음 안녕하세요 반갑습니다 ", line)
    try desk.undo()
    line = try text()
    check("이어서 지운 것도 한 번에 돌아옴", line == "처음 안녕하세요 반갑습니다 hello", line)

    // 저장한 뒤 이어 친 글자는 새 단계여야 문서가 다시 '수정됨'이 된다.
    try desk.run(.command(.lineEnd(extend: false)))
    try desk.type("가")
    let prepared = try desk.session.prepareSave(as: .hwpx)
    try desk.session.acknowledgeSave(prepared)
    let before = desk.undoList.count
    try desk.type("나")
    check("저장한 뒤 친 글자는 새 단계", desk.undoList.count == before + 1)
    desk.session.close()
}

func depth() throws {
    print("— 깊이")
    let desk = try Desk()
    for index in 0..<47 {
        // 낱말로 묶이지 않게 매번 다른 편집
        try desk.run(.command(.splitParagraph))
        if index == 0 { continue }
    }
    var undone = 0
    while !desk.undoList.isEmpty {
        try desk.undo()
        if desk.last.notice != nil { break }
        undone += 1
    }
    check("48단계를 모두 되돌림", undone == 48, "\(undone)")
    try desk.undo()
    _ = try desk.session.perform(.undo)
    let end = try desk.session.perform(.undo)
    check("더 없으면 알려 줌", end.notice?.text == "더 되돌릴 수 없어요", end.notice?.text ?? "안내 없음")
    desk.session.close()
}

struct Random: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state ^ (state >> 29)
    }
}

/// 편집·취소·다시 실행을 마구 섞고, 되돌릴 때마다 그 단계의 저장본과 대조한다.
func fuzz() throws {
    print("— 무작위 \(steps)단계 (시드 \(seed))")
    var random = Random(state: seed)
    let desk = try Desk()
    // 단계마다 그때의 문서 내용. 앱의 실행 취소 목록과 나란히 쌓는다.
    var past: [String] = [""]
    var now = try desk.content()
    var future: [String] = []
    var undos = 0, redos = 0, edits = 0, mismatches = 0
    for step in 0..<steps {
        let roll = Int.random(in: 0..<100, using: &random)
        if roll < 30, desk.undoList.count > 1 {
            try desk.undo()
            undos += 1
            future.append(now)
            now = past.removeLast()
        } else if roll < 45, !desk.redoList.isEmpty {
            try desk.redo()
            redos += 1
            past.append(now)
            now = future.removeLast()
        } else {
            let count = desk.undoList.count
            do {
                switch Int.random(in: 0..<9, using: &random) {
                case 0, 1, 2: try desk.type(["가나 ", "다", "낱말", " "].randomElement(using: &random)!)
                case 3: try desk.run(.command(.splitParagraph))
                case 4: try desk.run(.command(.deleteBackward))
                case 5:
                    if desk.last.table == nil {
                        try desk.run(.table(.insert(rows: 2, cols: 2, texts: [["표", "가"]])))
                    } else {
                        try desk.run(.table([.insertRows(below: true, count: 1, enter: false), .fill("#FFF2CC"), .deleteRows].randomElement(using: &random)!))
                    }
                case 6: try desk.run(.paraFormat(ParaFormat(alignment: [.center, .left, .right].randomElement(using: &random)!)))
                case 7: try desk.run(.command([.moveLeft(extend: false), .moveUp(extend: false), .moveDown(extend: false)].randomElement(using: &random)!))
                default: try desk.run(.select(.caret(at: .documentStart)))
                }
            } catch let error as RhwpError where error.userNotice != nil {
                _ = try desk.session.resync()
            }
            edits += 1
            // 새 단계가 생긴 만큼만 앞 내용을 쌓는다 (이어 친 글자는 묶여서 안 늘 수 있다).
            let added = desk.undoList.count - count
            let after = try desk.content()
            if added > 0 {
                past.append(contentsOf: Array(repeating: now, count: 1))
                if added > 1 { past.append(contentsOf: Array(repeating: "?", count: added - 1)) }
                future = []
            }
            now = after
            continue
        }
        let actual = try desk.content()
        if now != "?", actual != now {
            mismatches += 1
            if mismatches <= 3 { print("  ❗️ \(step)단계에서 다름\n     기대 \(now.suffix(160))\n     실제 \(actual.suffix(160))") }
        }
        if now == "?" { now = actual }
    }
    check("편집 \(edits)번, 취소 \(undos)번, 다시 실행 \(redos)번 — 매번 그 단계의 내용과 같음", mismatches == 0, "다른 곳 \(mismatches)")
    desk.session.close()
}

do {
    try EngineThread.shared.sync {
        if seed == 1 {
            try words()
            try depth()
        }
        try fuzz()
    }
} catch {
    check("시험이 중간에 멈춤", false, "\(error)")
}
print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
