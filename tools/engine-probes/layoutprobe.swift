import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 조판 부호 지우기를 앱의 실제 엔진 코드(RhwpSession)로 확인한다.
// 사용법: layoutprobe <문서> [지울 갈래, 쉼표로]
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let data = try Data(contentsOf: url)

var failures = 0
func check(_ label: String, _ ok: Bool) {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label)
}

try EngineThread.shared.sync {
    let session = try RhwpEngine().openSession(data: data, password: nil)
    var rev = try session.info().revision
    func apply(_ outcome: EditOutcome) { rev = outcome.revision }

    let before = try session.layoutCodeSummary()
    print("조판 부호:", before.map { "\($0.label) \($0.count)" }.joined(separator: ", "))
    let pagesBefore = try session.info().pageCount
    let kinds = CommandLine.arguments.count > 2
        ? CommandLine.arguments[2].split(separator: ",").map(String.init)
        : before.map(\.kind).filter { !["table", "picture", "shape", "header", "footer"].contains($0) }
    guard !kinds.isEmpty else {
        print("지울 갈래가 없음")
        session.close()
        return
    }
    print("지울 갈래:", kinds)

    // 커서를 둘 수 있는 첫 본문 위치에서 편집을 시작한다.
    apply(try session.beginEdit(selection: .caret(at: .documentStart), revision: rev))
    let started = Date()
    apply(try session.deleteLayoutCodes(kinds, revision: rev))
    let ms = Int(Date().timeIntervalSince(started) * 1000)
    let after = try session.layoutCodeSummary()
    print("지운 뒤 (\(ms)ms):", after.map { "\($0.label) \($0.count)" }.joined(separator: ", "))
    check("고른 갈래가 모두 사라짐", after.allSatisfy { !kinds.contains($0.kind) })
    check("고르지 않은 갈래는 그대로",
          before.filter { !kinds.contains($0.kind) } == after.filter { !kinds.contains($0.kind) })
    print("쪽 수 \(pagesBefore) → \(try session.info().pageCount)")

    apply(try session.undo(revision: rev))
    check("실행 취소 한 번 → 원래대로", try session.layoutCodeSummary() == before)
    apply(try session.redo(revision: rev))
    check("다시 실행 → 다시 지워짐", try session.layoutCodeSummary() == after)
    apply(try session.undo(revision: rev))

    do {
        _ = try session.deleteLayoutCodes(["notAKind"], revision: rev)
        check("모르는 갈래는 거절", false)
    } catch {
        check("모르는 갈래는 거절 (\(error.localizedDescription))", true)
    }

    // 지운 문서를 저장했다가 다시 열 수 있는지
    apply(try session.deleteLayoutCodes(kinds, revision: rev))
    for format in [DocumentFormat.hwp, .hwpx] {
        let save = try session.prepareSave(as: format)
        let reopened = try RhwpEngine().openSession(data: save.data, password: nil)
        let summary = try reopened.layoutCodeSummary()
        check("\(format) 로 저장 → 다시 열기 (\(save.data.count) 바이트), 지운 갈래 없음",
              summary.allSatisfy { !kinds.contains($0.kind) })
        reopened.close()
        try session.cancelSave(save)
    }
    session.close()
}
print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
