import Foundation

// 서식 유지 복사 → 붙이기, 서식 없이 붙이기를 앱의 실제 엔진 코드(RhwpSession)로 확인한다.
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let data = try Data(contentsOf: url)
let word = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "밑줄 긋기는"

func check(_ label: String, _ ok: Bool) { print(ok ? "✅" : "❌", label) }

try EngineThread.shared.sync {
    let session = try RhwpEngine().openSession(data: data, password: nil)
    var rev = try session.info().revision
    let matches = try session.searchAll(word, caseSensitive: false)
    print("'\(word)' 찾음:", matches.count, "본문:", matches.filter { !$0.inCell }.count)
    guard let first = matches.first(where: { !$0.inCell }) else { print("본문 결과 없음"); return }

    var outcome = try session.beginEdit(selection: first.selection, revision: rev)
    rev = outcome.revision
    outcome = try session.applyCharFormat(CharFormat(bold: true, textColor: "#FF0000"), revision: rev)
    rev = outcome.revision
    print("원래 위치: 문단", first.position.paragraph, "오프셋", first.position.scalarOffset); print("서식 뒤 선택:", outcome.selection.anchor.scalarOffset, "→", outcome.selection.focus.scalarOffset)

    outcome = try session.setSelection(first.selection, revision: rev)
    rev = outcome.revision
    let clip = try session.copySelection(revision: rev)
    print("plain:", clip.plain)
    print("html:", (clip.html ?? "nil").prefix(900))

    // 1) 서식 유지 붙이기: 같은 문단의 10글자 뒤
    var target = first.position
    target.scalarOffset += UInt32(first.length + 10)
    outcome = try session.setSelection(.caret(at: target), revision: rev)
    rev = outcome.revision
    /// 붙인 글자들의 공통 모양.
    func shape(from start: TextPosition, length: Int) throws -> CharFormat {
        var end = start
        end.scalarOffset += UInt32(length)
        rev = try session.setSelection(TextSelection(anchor: start, focus: end), revision: rev).revision
        defer { rev = (try? session.setSelection(.caret(at: end), revision: rev).revision) ?? rev }
        return try session.formatState(block: nil, revision: rev).char
    }
    let before = try session.formatState(block: nil, revision: rev).char
    print("붙일 자리 원래 서식: bold=\(before.bold.map(String.init) ?? "섞임") color=\(before.textColor ?? "섞임")")
    if let html = clip.html {
        outcome = try session.pasteHtml(html, revision: rev)
        rev = outcome.revision
        print("붙인 뒤 커서:", outcome.selection.focus.paragraph, outcome.selection.focus.scalarOffset)
        let state = try shape(from: target, length: word.unicodeScalars.count)
        check("붙인 글자 진하게 (bold=\(state.bold.map(String.init) ?? "섞임"))", state.bold == true)
        check("붙인 글자 빨강 (color=\(state.textColor ?? "섞임"))", state.textColor?.uppercased() == "#FF0000")
        let after = try session.searchAll(word, caseSensitive: false)
        check("찾기 결과 \(matches.count) → \(after.count) (하나 늘어야 함)", after.count == matches.count + 1)
    } else {
        check("HTML 이 있어야 함", false)
    }

    // 2) 서식 없이 붙이기: 다시 10글자 뒤
    var plainTarget = outcome.selection.focus
    plainTarget.scalarOffset += 10
    outcome = try session.setSelection(.caret(at: plainTarget), revision: rev)
    rev = outcome.revision
    outcome = try session.pasteText(clip.plain, revision: rev)
    rev = outcome.revision
    let plainState = try shape(from: plainTarget, length: clip.plain.unicodeScalars.count)
    check("서식 없이 붙인 글자는 진하지 않음 (bold=\(plainState.bold.map(String.init) ?? "섞임"))", plainState.bold == false)

    // 3) 실행 취소 두 번이면 붙이기 둘 다 사라진다
    outcome = try session.undo(revision: rev); rev = outcome.revision
    outcome = try session.undo(revision: rev); rev = outcome.revision
    let undone = try session.searchAll(word, caseSensitive: false)
    check("실행 취소 두 번 뒤 찾기 결과 \(undone.count) (원래 \(matches.count))", undone.count == matches.count)
    session.close()
}
