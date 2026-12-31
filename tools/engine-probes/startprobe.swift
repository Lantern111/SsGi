import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 문서를 열고 아무 데도 누르지 않은 채 문서 전체 명령을 내려도 되는지 앱의 편집 층(EditingSession)으로 확인한다.
// 첫 줄에 표·그림이 글자처럼 든 문서에서 실패하던 문제의 회귀 시험. 사용법: startprobe <문서> [찾을 글자]
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let needle = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "사업"

var failures = 0
func check(_ label: String, _ ok: Bool) {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label)
}

try EngineThread.shared.sync {
    // 조판 부호 지우기부터 시작
    let first = try EditingSession(engine: RhwpEngine(), data: data)
    let before = try first.layoutCodeSummary()
    print("조판 부호:", before.map { "\($0.label) \($0.count)" }.joined(separator: ", "))
    if let kind = before.last?.kind {
        let snapshot = try first.perform(.deleteLayoutCodes([kind]))
        check("'\(kind)' 지우기, 커서 \(snapshot.selection?.focus.cellPath.isEmpty == true ? "본문" : "표 칸")",
              try first.layoutCodeSummary().allSatisfy { $0.kind != kind } && snapshot.selection != nil)
        _ = try first.perform(.undo)
        check("실행 취소 → 원래대로", try first.layoutCodeSummary() == before)
    }
    first.close()

    // 모두 바꾸기부터 시작
    let second = try EditingSession(engine: RhwpEngine(), data: data)
    let total = try second.find(needle, caseSensitive: false).total
    if total > 0 {
        _ = try second.perform(.replaceAll(text: needle, replacement: "☆★", caseSensitive: false))
        check("'\(needle)' \(total)개 모두 바꾸기", try second.find("☆★", caseSensitive: true).total == total)
        _ = try second.perform(.undo)
        check("실행 취소 → 다시 \(total)개", try second.find(needle, caseSensitive: false).total == total)
    } else {
        print("'\(needle)' 없음")
    }

    // 바로 글자 입력
    let third = try EditingSession(engine: RhwpEngine(), data: data)
    do {
        _ = try third.perform(.insert("첫입력"))
        check("누르지 않고 바로 입력", try third.find("첫입력", caseSensitive: true).total == 1)
    } catch let error as RhwpError where error.userNotice != nil {
        // 첫 줄에 떠 있는 표가 묶여 있으면 엔진이 그 줄 입력을 거절한다. 앱은 이유를 안내한다.
        print("ℹ️ 바로 입력은 안내로 끝남:", error.userNotice!)
    }
    third.close()
    second.close()
}
print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
