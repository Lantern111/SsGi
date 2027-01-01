import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 실제 문서에 무작위로 편집을 돌려 숨은 버그를 찾는다. 편집마다 "이렇게 되어야 한다"는 글을 따로 계산해 견주고,
// 저장했다 다시 열고, 모두 되돌려 처음과 같은지 본다.
// 사용법: editprobe <문서> [편집 횟수] [시드]
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let steps = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 150
let seed = CommandLine.arguments.count > 3 ? UInt64(CommandLine.arguments[3])! : 1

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

/// 문단의 글. 글자처럼 흐르는 개체는 U+FFFC 한 글자다.
typealias Line = [Unicode.Scalar]
let object: Unicode.Scalar = "\u{FFFC}"

func show(_ line: Line) -> String {
    let text = String(String.UnicodeScalarView(line)).replacingOccurrences(of: "\u{FFFC}", with: "◆")
        .replacingOccurrences(of: "\n", with: "↵").replacingOccurrences(of: "\t", with: "⇥")
    return text.count > 60 ? "\(text.prefix(28))…\(text.suffix(28))(\(line.count))" : text
}

var failures: [String: Int] = [:]
var examples: [String: String] = [:]
func fail(_ kind: String, _ detail: @autoclosure () -> String) {
    failures[kind, default: 0] += 1
    if examples[kind] == nil { examples[kind] = detail() }
}

final class Desk {
    let session: any DocumentSession
    var revision: UInt64
    var undoable = 0

    init(_ data: Data) throws {
        session = try RhwpEngine().openSession(data: data, password: nil)
        revision = try session.info().revision
        take(try session.beginEdit(selection: .caret(at: .documentStart), revision: revision))
    }

    @discardableResult
    func take(_ outcome: EditOutcome) -> EditOutcome {
        revision = outcome.revision
        if outcome.historyChanged { undoable += 1 }
        return outcome
    }

    func select(_ selection: TextSelection) throws {
        revision = try session.setSelection(selection, revision: revision).revision
    }

    /// 그 자리에 커서를 두고, 문단의 글머리표나 번호를 읽는다.
    func list(at position: TextPosition) throws -> ListState {
        try select(.caret(at: position))
        return try session.formatState(block: nil, revision: revision).list
    }

    /// 문단의 글을 통째로 읽는다. 엔진은 커서 둘레 4096칸씩만 준다.
    func line(at position: TextPosition) throws -> Line {
        var position = position
        var line: Line = []
        position.scalarOffset = 0
        while true {
            try select(.caret(at: position))
            let window = try session.inputText(revision: revision)
            let start = Int(window.start?.scalarOffset ?? 0)
            let scalars = Array(window.text.unicodeScalars)
            line = Array(line.prefix(start)) + scalars
            if scalars.count < 4096 { return line }
            position.scalarOffset = UInt32(line.count)
        }
    }

    func lines(in container: TextPosition) -> [Line] {
        var result: [Line] = []
        while let line = try? line(at: container.at(result.count, 0)) { result.append(line) }
        return result
    }
}

extension TextPosition {
    /// 같은 본문이나 셀 안의 다른 자리.
    func at(_ paragraph: Int, _ offset: Int) -> TextPosition {
        var position = self
        if cellPath.isEmpty {
            position.paragraph = UInt32(paragraph)
        } else {
            position.cellPath[cellPath.count - 1].paragraph = UInt32(paragraph)
        }
        position.scalarOffset = UInt32(offset)
        return position
    }

    var place: String {
        "구역\(section) 문단\(paragraph)" + cellPath.map { " 표\($0.control) 셀\($0.cell) 문단\($0.paragraph)" }.joined()
            + " 칸\(scalarOffset)"
    }
}

/// 문서에서 커서를 둘 수 있는 곳들: 구역마다 본문 하나와 표 셀들.
func containers(_ desk: Desk) -> [TextPosition] {
    var result: [TextPosition] = []
    for section in UInt32(0)... {
        let body = TextPosition(section: section, paragraph: 0, scalarOffset: 0, cellPath: [])
        guard (try? desk.line(at: body)) != nil else { break }
        result.append(body)
        for paragraph in 0... {
            guard (try? desk.line(at: body.at(paragraph, 0))) != nil else { break }
            for control in UInt32(0)..<8 {
                var cell = body.at(paragraph, 0)
                cell.cellPath = [CellPathEntry(control: control, cell: 0, paragraph: 0)]
                while (try? desk.line(at: cell)) != nil {
                    result.append(cell)
                    cell.cellPath[0].cell += 1
                }
            }
        }
    }
    return result
}

try EngineThread.shared.sync {
    var random = Random(state: seed)
    let desk = try Desk(try Data(contentsOf: url))
    var places = containers(desk)
    let bodies = places.filter { $0.cellPath.isEmpty }
    // 본문을 넉넉히, 셀은 골고루 고른다.
    places.removeAll { $0.cellPath.isEmpty }
    places = Array(places.shuffled(using: &random).prefix(12))
    var models: [(place: TextPosition, lines: [Line])] = (bodies + places).map { ($0, desk.lines(in: $0)) }
    let originals = models.map(\.lines)
    let samples = ["가", "나라", " ", "A", "abc 12", "한글 English 섞어 쓰기", "\t", "1\t2", "\n", "가나\n다라", "🙂", "é"]

    var done: [String: Int] = [:]
    var refused: [String: Int] = [:]
    var silent: [String: Int] = [:]
    var slowest: (name: String, seconds: Double) = ("-", 0)
    var log: [String] = []

    func check(_ index: Int, near paragraph: Int, _ name: String) -> Bool {
        let model = models[index]
        for candidate in max(paragraph - 1, 0)...(paragraph + 2) {
            let actual = try? desk.line(at: model.place.at(candidate, 0))
            let expected = model.lines.indices.contains(candidate) ? model.lines[candidate] : nil
            if actual != expected {
                fail("\(name): 글이 다름", "\(model.place.at(candidate, 0).place)\n      기대 \(expected.map(show) ?? "없음")\n      실제 \(actual.map(show) ?? "없음")\n      직전 \(log.suffix(3).joined(separator: " → "))")
                return false
            }
        }
        return true
    }

    for step in 0..<steps {
        let index = Bool.random(using: &random) ? 0 : Int.random(in: models.indices, using: &random)
        let place = models[index].place
        let old = models[index].lines
        guard !old.isEmpty else { continue }
        // 개체가 든 문단을 자주 고른다.
        let special = old.indices.filter { old[$0].contains(object) }
        let paragraph = !special.isEmpty && Bool.random(using: &random)
            ? special.randomElement(using: &random)! : old.indices.randomElement(using: &random)!
        let line = old[paragraph]
        let slot = Int.random(in: 0...line.count, using: &random)
        let here = place.at(paragraph, slot)
        var lines = old
        var name = ""
        var expected: TextPosition?
        let started = Date()
        do {
            switch Int.random(in: 0..<14, using: &random) {
            case 0..<4:
                name = "넣기"
                let text = samples.randomElement(using: &random)!
                lines[paragraph].insert(contentsOf: text.unicodeScalars, at: slot)
                expected = place.at(paragraph, slot + text.unicodeScalars.count)
                try desk.select(.caret(at: here))
                desk.take(try desk.session.replaceSelection(with: text, revision: desk.revision))
            case 4, 5:
                name = "고른 글 바꾸기"
                let end = min(line.count, slot + Int.random(in: 0...12, using: &random))
                let text = Bool.random(using: &random) ? "" : samples.randomElement(using: &random)!
                lines[paragraph].replaceSubrange(slot..<end, with: text.unicodeScalars)
                expected = place.at(paragraph, slot + text.unicodeScalars.count)
                try desk.select(TextSelection(anchor: place.at(paragraph, end), focus: here))
                desk.take(try desk.session.replaceSelection(with: text, revision: desk.revision))
            case 6:
                name = "여러 문단 지우기"
                let last = min(old.count - 1, paragraph + Int.random(in: 1...3, using: &random))
                guard last > paragraph else { continue }
                let end = Int.random(in: 0...old[last].count, using: &random)
                let text = Bool.random(using: &random) ? "" : "바꿈"
                lines.replaceSubrange(paragraph...last, with: [Array(line[..<slot]) + Array(text.unicodeScalars) + Array(old[last][end...])])
                expected = place.at(paragraph, slot + text.unicodeScalars.count)
                try desk.select(TextSelection(anchor: here, focus: place.at(last, end)))
                desk.take(try desk.session.replaceSelection(with: text, revision: desk.revision))
            case 7:
                name = "문단 나누기"
                if line.isEmpty, try desk.list(at: here).isInList {
                    // 빈 목록 문단에서는 나누지 않고 목록에서 나온다.
                    expected = here
                } else {
                    lines.replaceSubrange(paragraph...paragraph, with: [Array(line[..<slot]), Array(line[slot...])])
                    expected = place.at(paragraph + 1, 0)
                }
                try desk.select(.caret(at: here))
                desk.take(try desk.session.execute(.splitParagraph, preferredX: nil, revision: desk.revision).outcome)
            case 8:
                name = "문단 합치기"
                guard paragraph > 0 else { continue }
                let start = place.at(paragraph, 0)
                if try desk.list(at: start).isInList {
                    // 첫 번째 ⌫ 은 글머리표나 번호만 뗀다.
                    desk.take(try desk.session.execute(.deleteBackward, preferredX: nil, revision: desk.revision).outcome)
                    if try desk.list(at: start).isInList || desk.line(at: start) != line { fail("글머리표가 안 떨어짐", start.place) }
                }
                try desk.select(.caret(at: start))
                let result = try desk.session.execute(.deleteBackward, preferredX: nil, revision: desk.revision)
                desk.take(result.outcome)
                if result.effect == .fieldRemoved {
                    expected = place.at(paragraph, 0)
                } else {
                    lines.replaceSubrange((paragraph - 1)...paragraph, with: [old[paragraph - 1] + line])
                    expected = place.at(paragraph - 1, old[paragraph - 1].count)
                }
            case 9:
                name = "백스페이스"
                guard slot > 0 else { continue }
                try desk.select(.caret(at: here))
                let result = try desk.session.execute(.deleteBackward, preferredX: nil, revision: desk.revision)
                desk.take(result.outcome)
                switch result.effect {
                case .objectSelected:
                    if line[slot - 1] != object { fail("백스페이스: 개체가 아닌데 골랐음", here.place) }
                    desk.take(try desk.session.execute(.deleteBackward, preferredX: nil, revision: desk.revision).outcome)
                    lines[paragraph].remove(at: slot - 1)
                    expected = place.at(paragraph, slot - 1)
                case .fieldRemoved:
                    expected = here
                case nil:
                    let removed = slot - Int(result.outcome.selection.focus.scalarOffset)
                    guard (1...slot).contains(removed) else {
                        fail("백스페이스: 커서가 이상함", "\(here.place) → \(result.outcome.selection.focus.place) \(show(line)) 바뀜 \(result.outcome.documentChanged)")
                        break
                    }
                    lines[paragraph].removeSubrange((slot - removed)..<slot)
                    expected = place.at(paragraph, slot - removed)
                }
            case 10:
                name = "조합 입력"
                try desk.select(.caret(at: here))
                var outcome = desk.take(try desk.session.beginComposition(revision: desk.revision))
                for text in ["ㅎ", "하", "한"] {
                    outcome = desk.take(try desk.session.updateComposition(id: outcome.compositionId!, text: text, revision: desk.revision))
                }
                desk.take(try desk.session.commitComposition(id: outcome.compositionId!, revision: desk.revision))
                lines[paragraph].insert("한", at: slot)
                expected = place.at(paragraph, slot + 1)
            case 11:
                name = "글자 여러 줄 붙이기"
                lines.replaceSubrange(paragraph...paragraph, with: [Array(line[..<slot]) + Array("붙임1".unicodeScalars), Array("\t둘".unicodeScalars), Array("셋".unicodeScalars) + Array(line[slot...])])
                expected = place.at(paragraph + 2, 1)
                try desk.select(.caret(at: here))
                desk.take(try desk.session.pasteText("붙임1\n\t둘\n셋", revision: desk.revision))
            default:
                name = "복사해서 붙이기"
                let last = min(old.count - 1, paragraph + Int.random(in: 0...2, using: &random))
                let end = last == paragraph ? Int.random(in: slot...line.count, using: &random) : Int.random(in: 0...old[last].count, using: &random)
                guard last > paragraph || end > slot else { continue }
                // 여러 문단을 복사하면 다른 앱을 위한 글에 글머리표와 번호가 따라간다.
                let markers = try (paragraph...last).map { index in
                    if last == paragraph || (index == paragraph && slot > 0) { return "" }
                    let list = try desk.list(at: place.at(index, 0))
                    return (list.marker ?? list.bullet).map { $0 + " " } ?? ""
                }
                try desk.select(TextSelection(anchor: here, focus: place.at(last, end)))
                let content = try desk.session.copySelection(revision: desk.revision)
                var copied = Array(old[paragraph...last])
                copied[copied.count - 1] = Array(copied[copied.count - 1][..<end])
                copied[0] = Array(copied[0][slot...])
                let plain = zip(markers, copied).map { $0 + String(String.UnicodeScalarView($1.filter { $0 != object })) }.joined(separator: "\n")
                if content.plain != plain { fail("복사: 글이 다름", "\(here.place)\n      기대 \(plain.debugDescription)\n      실제 \(content.plain.debugDescription)") }
                let target = old.indices.randomElement(using: &random)!
                let at = Int.random(in: 0...old[target].count, using: &random)
                var pasted = copied
                pasted[0] = Array(old[target][..<at]) + pasted[0]
                let focus = pasted[pasted.count - 1].count
                pasted[pasted.count - 1] += Array(old[target][at...])
                lines.replaceSubrange(target...target, with: pasted)
                expected = place.at(target + pasted.count - 1, focus)
                try desk.select(.caret(at: place.at(target, at)))
                desk.take(try desk.session.pasteFragment(content.fragment ?? 0, revision: desk.revision))
            }
        } catch let error as RhwpError {
            if case let .failed(_, message) = error {
                if let notice = error.userNotice { refused["\(name) — \(notice)", default: 0] += 1 } else {
                    silent["\(name) — \(message)", default: 0] += 1
                }
            }
            desk.revision = try desk.session.info().revision
            if !check(index, near: paragraph, "\(name) 거절 뒤") { models[index].lines = desk.lines(in: place) }
            continue
        }
        let seconds = -started.timeIntervalSinceNow
        if seconds > slowest.seconds { slowest = ("\(name) \(here.place)", seconds) }
        done[name, default: 0] += 1
        log.append("\(step):\(name) \(here.place)")
        models[index].lines = lines
        // 표가 든 본문 문단이 밀리거나 지워지면 그 안의 셀 자리가 달라진다.
        let focus = expected ?? here
        if index < bodies.count, lines.count != old.count || lines.joined().filter({ $0 == object }).count != old.joined().filter({ $0 == object }).count {
            models.removeSubrange(bodies.count...)
        }
        let selection = try desk.session.setSelection(.caret(at: focus), revision: desk.revision)
        if let expected, selection.selection.focus != expected { fail("\(name): 커서가 다름", expected.place) }
        do { _ = try desk.session.caretRect(for: focus) } catch {
            fail("커서 자리를 못 구함", "\(name) 뒤 \(focus.place) \(show(models[index].lines[min(Int(focus.leafParagraph), models[index].lines.count - 1)]))\n      \(error)")
        }
        if !check(index, near: Int(focus.leafParagraph), name) || !check(index, near: paragraph, name) {
            models[index].lines = desk.lines(in: place)
        }
        if step % 25 == 24 { _ = try desk.session.renderPage(0, scale: 0.5) }
    }

    // 편집하지 않은 곳까지 통째로.
    for index in models.indices {
        let actual = desk.lines(in: models[index].place)
        if actual != models[index].lines { fail("끝난 뒤 전체 글이 다름", "\(models[index].place.place): 문단 \(models[index].lines.count) ↔ \(actual.count)") }
    }
    for format in [DocumentFormat.hwp, .hwpx] {
        do {
            let save = try desk.session.prepareSave(as: format)
            try desk.session.cancelSave(save)
            let reopened = try Desk(save.data)
            for index in models.indices.prefix(bodies.count) {
                let actual = reopened.lines(in: models[index].place)
                let expected = models[index].lines
                if actual.count != expected.count {
                    fail("\(format.rawValue) 저장·다시 열기: 문단 수가 다름", "\(expected.count) ↔ \(actual.count)")
                } else if let bad = expected.indices.first(where: { actual[$0] != expected[$0] }) {
                    fail("\(format.rawValue) 저장·다시 열기: 글이 다름", "\(models[index].place.at(bad, 0).place)\n      기대 \(show(expected[bad]))\n      실제 \(show(actual[bad]))")
                }
            }
            reopened.session.close()
        } catch { fail("\(format.rawValue) 저장·다시 열기 실패", "\(error)") }
    }
    // 되돌릴 수 있는 만큼 되돌렸다가 다시 실행한다.
    let edited = desk.lines(in: models[0].place)
    var undone = 0
    while true {
        let outcome = try desk.session.undo(revision: desk.revision)
        desk.revision = outcome.revision
        guard outcome.historyChanged else { break }
        undone += 1
    }
    if undone == desk.undoable {
        for (index, place) in (bodies + places).enumerated() where desk.lines(in: place) != originals[index] {
            fail("모두 되돌려도 처음과 다름", place.place)
        }
    }
    for _ in 0..<undone { desk.revision = try desk.session.redo(revision: desk.revision).revision }
    if desk.lines(in: models[0].place) != edited { fail("모두 다시 실행해도 다름", models[0].place.place) }

    let total = done.values.reduce(0, +)
    let bad = failures.values.reduce(0, +)
    print("\(bad == 0 && silent.isEmpty ? "✅" : "❌") \(url.lastPathComponent) 시드 \(seed): 편집 \(total)번, 어긋남 \(bad), 안내 없는 거절 \(silent.values.reduce(0, +)), 안내한 거절 \(refused.values.reduce(0, +)), 되돌림 \(undone)/\(desk.undoable), 가장 느린 편집 \(String(format: "%.2f", slowest.seconds))초 (\(slowest.name))")
    for (kind, count) in failures.sorted(by: { $0.value > $1.value }) { print("   ❌ \(kind) ×\(count)\n      \(examples[kind] ?? "")") }
    for (kind, count) in silent.sorted(by: { $0.value > $1.value }) { print("   ⚠️ 안내 없음 ×\(count) \(kind)") }
    for (kind, count) in refused.sorted(by: { $0.value > $1.value }) { print("   · 거절 ×\(count) \(kind)") }
    exit(bad == 0 && silent.isEmpty ? 0 : 1)
}
