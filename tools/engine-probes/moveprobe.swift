import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 실제 문서를 키보드로 훑어 커서가 갇히거나 엉뚱한 줄로 가는 곳을 찾는다: ↓ 로 끝까지, → 로 한 칸씩,
// 줄마다 Home·End, 커서가 보이는 자리를 눌렀을 때 같은 자리로 오는지.
// 사용법: moveprobe <문서> [최대 걸음 수]
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let limit = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 400

var problems: [String: Int] = [:]
var examples: [String: String] = [:]
func fail(_ kind: String, _ detail: @autoclosure () -> String) {
    problems[kind, default: 0] += 1
    if examples[kind, default: ""].split(separator: "\n").count < 3 { examples[kind, default: ""] += "\n      " + detail() }
}

extension TextPosition {
    var place: String {
        "구역\(section) 문단\(paragraph)" + cellPath.map { " 표\($0.control) 셀\($0.cell) 문단\($0.paragraph)" }.joined() + " 칸\(scalarOffset)"
    }
}

extension CaretRect {
    var place: String { "\(page + 1)쪽 (\(Int(x)), \(Int(y))) 높이 \(Int(height))" }
    func isOnLine(of other: CaretRect) -> Bool {
        page == other.page && min(y + height, other.y + other.height) - max(y, other.y) > min(height, other.height) * 0.4
    }
}

try EngineThread.shared.sync {
    let session = try RhwpEngine().openSession(data: try Data(contentsOf: url), password: nil)
    var outcome = try session.beginEdit(selection: .caret(at: .documentStart), revision: try session.info().revision)
    func caret() -> CaretRect? {
        do { return try session.caretRect(for: outcome.selection.focus, atLineEnd: outcome.atLineEnd) } catch {
            fail("커서 자리를 못 구함", "\(outcome.selection.focus.place) \(error)")
            return nil
        }
    }
    func run(_ command: EditCommand, _ x: Double? = nil) throws -> Double? {
        let result = try session.execute(command, preferredX: x, revision: outcome.revision)
        outcome = result.outcome
        return result.preferredX
    }
    let end = try session.execute(.documentEnd(extend: false), preferredX: nil, revision: outcome.revision).outcome.selection.focus

    // ↓ 로 훑으며 줄마다 Home·End 와 누르기를 확인한다.
    outcome = try session.setSelection(.caret(at: .documentStart), revision: outcome.revision)
    var x: Double?
    var lines = 0
    var visited: Set<String> = []
    while lines < limit {
        let here = outcome
        guard let current = caret() else { break }
        guard visited.insert("\(here.selection.focus.place) \(here.atLineEnd)").inserted else {
            if here.selection.focus != end { fail("↓ 가 제자리", "\(here.selection.focus.place) \(current.place)") }
            // 다음 문단으로 건너뛰어 이어서 본다.
            var next = here.selection.focus
            next.paragraph += 1; next.scalarOffset = 0; next.cellPath = []
            guard let moved = try? session.setSelection(.caret(at: next), revision: outcome.revision) else { break }
            outcome = moved
            x = nil
            lines += 1
            continue
        }
        _ = try run(.lineEnd(extend: false))
        if let edge = caret(), !edge.isOnLine(of: current) || edge.x < current.x - 1 {
            fail("End 가 다른 줄로 감", "\(here.selection.focus.place) \(current.place) → \(outcome.selection.focus.place) \(edge.place)")
        }
        let lineEnd = outcome.selection.focus
        _ = try run(.lineStart(extend: false))
        if let edge = caret(), !edge.isOnLine(of: current) || edge.x > current.x + 1 {
            fail("Home 이 다른 줄로 감", "\(here.selection.focus.place) \(current.place) → \(outcome.selection.focus.place) \(edge.place)")
        }
        // 줄 가운데 글자를 눌러 본다.
        var middle = outcome.selection.focus
        if middle.paragraph == lineEnd.paragraph, lineEnd.scalarOffset > middle.scalarOffset + 1 {
            middle.scalarOffset = (middle.scalarOffset + lineEnd.scalarOffset) / 2
            if let target = try? session.caretRect(for: middle) {
                do {
                    let hit = try session.hitTest(page: target.page, x: target.x + 0.5, y: target.y + target.height / 2)
                    if hit.position != middle, let landed = try session.caretRect(for: hit.position, atLineEnd: hit.atLineEnd),
                       !landed.isOnLine(of: target) || abs(landed.x - target.x) > 12
                    {
                        fail("누른 자리와 다른 곳으로 감", "\(middle.place) \(target.place) → \(hit.position.place) \(landed.place)")
                    }
                } catch { fail("글자를 눌렀는데 거절", "\(middle.place) \(target.place) \((error as? RhwpError)?.userNotice ?? "\(error)")") }
            }
        }
        outcome = try session.setSelection(here.selection, atLineEnd: here.atLineEnd, revision: outcome.revision)
        x = try run(.moveDown(extend: false), x)
        lines += 1
    }

    // → 로 한 칸씩.
    outcome = try session.setSelection(.caret(at: .documentStart), revision: outcome.revision)
    var steps = 0
    while steps < limit * 3 {
        let before = outcome.selection.focus
        if caret() == nil { break }
        _ = try run(.moveRight(extend: false))
        if outcome.selection.focus == before {
            _ = try run(.moveRight(extend: false))  // 누름틀 끝에서는 한 번 더 눌러야 나간다.
            if outcome.selection.focus == before {
                if before != end { fail("→ 가 제자리", before.place) }
                break
            }
        }
        steps += 1
    }
    let bad = problems.values.reduce(0, +)
    print("\(bad == 0 ? "✅" : "❌") \(url.lastPathComponent): ↓ \(lines)줄, → \(steps)칸, 문제 \(bad)")
    for (kind, count) in problems.sorted(by: { $0.value > $1.value }) { print("   ❌ \(kind) ×\(count)\(examples[kind] ?? "")") }
    exit(bad == 0 ? 0 : 1)
}
