import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 표 칸 안 편집을 앱의 실제 엔진 코드(RhwpSession)로 확인한다.
// 사용법: cellprobe <문서> [찾을 글자]
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let data = try Data(contentsOf: url)
let needle = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "다"

var failures = 0
func check(_ label: String, _ ok: Bool) {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label)
}
func describe(_ p: TextPosition) -> String {
    let path = p.cellPath.map { "(\($0.control),\($0.cell),\($0.paragraph))" }.joined()
    return "s\(p.section) p\(p.paragraph) \(path) @\(p.scalarOffset)"
}

try EngineThread.shared.sync {
    let session = try RhwpEngine().openSession(data: data, password: nil)
    var rev = try session.info().revision
    func apply(_ outcome: EditOutcome) { rev = outcome.revision }

    let all = try session.searchAll(needle, caseSensitive: false)
    let cellHits = all.filter { !$0.inCell && !$0.position.cellPath.isEmpty }
    let nested = cellHits.filter { $0.position.cellPath.count > 1 }
    print("'\(needle)' 전체 \(all.count) / 표 칸 안(이동 가능) \(cellHits.count) / 중첩 표 \(nested.count) / 이동 불가 \(all.filter(\.inCell).count)")
    guard let hit = cellHits.first(where: { $0.position.cellPath.count == 1 }) else {
        print("바깥 표 칸 안 결과가 없음")
        session.close()
        return
    }
    var start = hit.position
    start.scalarOffset = 0
    print("시험할 칸:", describe(start))

    // 0) 칸을 누르면 칸 안 위치가 나온다
    if let caret = try session.caretRect(for: start) {
        let clicked = try session.hitTest(page: caret.page, x: caret.x + 1, y: caret.y + caret.height / 2)
        check("칸 누르기 → \(describe(clicked.position))", clicked.position.cellPath == start.cellPath)
    } else {
        check("칸 안 커서 위치 계산", false)
    }

    // 1) 칸 안에 커서 → 글자 넣기
    apply(try session.beginEdit(selection: .caret(at: start), revision: rev))
    let marker = "가나다라"
    apply(try session.replaceSelection(with: marker, revision: rev))
    let found = try session.searchAll(marker, caseSensitive: true)
    check("칸 안에 글자 넣기 → 찾기 \(found.count)개, 위치 \(found.first.map { describe($0.position) } ?? "-")",
          found.count == 1 && found.first?.position == start)

    // 2) 칸 안 서식: 넣은 글자 진하게, 문단 가운데 정렬
    var markerEnd = start
    markerEnd.scalarOffset += UInt32(marker.count)
    apply(try session.setSelection(TextSelection(anchor: start, focus: markerEnd), revision: rev))
    apply(try session.applyCharFormat(CharFormatChange(bold: true), revision: rev))
    var inside = start
    inside.scalarOffset += 1
    check("칸 안 글자 진하게 (bold=\(try session.formatState(at: inside).bold))",
          try session.formatState(at: inside).bold)
    apply(try session.applyParaFormat(ParaFormatChange(alignment: .center), revision: rev))
    let alignment = try session.formatState(at: inside).alignment
    check("칸 안 문단 가운데 정렬 (\(String(describing: alignment)))", alignment == .center)

    // 3) 복사: 글자 + HTML
    let clip = try session.copySelection(revision: rev)
    check("칸 안 복사 plain='\(clip.plain)' html=\(clip.html != nil)", clip.plain == marker && clip.html != nil)

    // 4) Enter → 칸 안에서 문단 나누기, Backspace → 다시 합치기
    var middle = start
    middle.scalarOffset += 2
    apply(try session.setSelection(.caret(at: middle), revision: rev))
    var result = try session.execute(.splitParagraph, preferredX: nil, revision: rev)
    apply(result.outcome)
    let afterSplit = result.outcome.selection.focus
    check("Enter → 칸 안 다음 문단 \(describe(afterSplit))",
          afterSplit.cellPath.count == 1 && afterSplit.leafParagraph == start.leafParagraph + 1
              && afterSplit.scalarOffset == 0)
    result = try session.execute(.deleteBackward, preferredX: nil, revision: rev)
    apply(result.outcome)
    check("Backspace → 다시 합침 \(describe(result.outcome.selection.focus))",
          result.outcome.selection.focus == middle)
    check("합친 뒤 찾기 결과 그대로", try session.searchAll(marker, caseSensitive: true).count == 1)

    // 5) 화살표: 칸 안에서 오른쪽으로 이동
    result = try session.execute(.moveRight(extend: false), preferredX: nil, revision: rev)
    apply(result.outcome)
    check("→ 키 (\(describe(result.outcome.selection.focus)))",
          result.outcome.selection.focus.scalarOffset == middle.scalarOffset + 1)

    // 6) 모두 선택 = 이 칸 전체
    result = try session.execute(.selectAll, preferredX: nil, revision: rev)
    apply(result.outcome)
    let whole = result.outcome.selection
    check("모두 선택 → 이 칸 (\(describe(whole.anchor)) ~ \(describe(whole.focus)))",
          whole.anchor.cellPath.count == 1 && whole.anchor.leafParagraph == 0 && whole.anchor.scalarOffset == 0
              && whole.focus.cellPath.first?.cell == start.cellPath.first?.cell)
    check("칸 선택 영역 \(try session.selectionRects(for: whole).count)개",
          !(try session.selectionRects(for: whole)).isEmpty)

    // 7) 한글 입력기 조합 (ㅎ → 하 → 한)
    apply(try session.setSelection(.caret(at: start), revision: rev))
    let begun = try session.beginComposition(revision: rev)
    apply(begun)
    if let id = begun.compositionId {
        for text in ["ㅎ", "하", "한"] {
            apply(try session.updateComposition(id: id, text: text, revision: rev))
        }
        apply(try session.commitComposition(id: id, revision: rev))
        check("칸 안 한글 조합 → '한\(marker)'", try session.searchAll("한" + marker, caseSensitive: true).count == 1)
    } else {
        check("조합 번호", false)
    }

    // 8) 붙이기: 여러 줄 글자, HTML
    apply(try session.pasteText("첫줄\n둘째줄", revision: rev))
    check("칸 안 여러 줄 붙이기", try session.searchAll("둘째줄", caseSensitive: true).first?.position.cellPath.count == 1)
    if let html = clip.html {
        apply(try session.pasteHtml(html, revision: rev))
        check("칸 안 HTML 붙이기 → '\(marker)' 2개", try session.searchAll(marker, caseSensitive: true).count == 2)
    }

    // 9) Tab → 다음 칸 처음 (마지막 칸이면 엔진이 거절하고, ⇧Tab 으로 앞 칸)
    var next = start
    next.cellPath[0].cell += 1
    next.cellPath[0].paragraph = 0
    next.scalarOffset = 0
    do {
        apply(try session.setSelection(.caret(at: next), revision: rev))
        check("다음 칸으로 이동 \(describe(next))", true)
    } catch {
        check("마지막 칸에서 다음 칸은 거절 (\(error.localizedDescription))", true)
        if next.cellPath[0].cell >= 2 {
            next.cellPath[0].cell -= 2
            apply(try session.setSelection(.caret(at: next), revision: rev))
            check("앞 칸으로 이동 \(describe(next))", true)
        }
    }

    // 10) 표 칸에 커서가 있을 때 HWP 저장 준비
    let save = try session.prepareSave(as: .hwp)
    check("칸 안 커서로 HWP 저장 준비 (\(save.data.count) 바이트)", save.data.count > 0)
    try session.cancelSave(save)

    // 11) 실행 취소를 끝까지 → 원래대로
    var undone = 0
    while try session.info().canUndo, undone < 40 {
        apply(try session.undo(revision: rev))
        undone += 1
    }
    check("실행 취소 \(undone)번 → '\(marker)' 없음", try session.searchAll(marker, caseSensitive: true).isEmpty)
    check("원래 '\(needle)' \(all.count)개 그대로", try session.searchAll(needle, caseSensitive: false).count == all.count)

    // 12) 중첩 표 칸
    if let deep = nested.first {
        var position = deep.position
        position.scalarOffset = 0
        apply(try session.setSelection(.caret(at: position), revision: rev))
        apply(try session.replaceSelection(with: "중첩칸", revision: rev))
        let hits = try session.searchAll("중첩칸", caseSensitive: true)
        check("중첩 표 칸에 글자 넣기 \(describe(position))", hits.count == 1 && hits.first?.position == position)
        apply(try session.undo(revision: rev))
    }
    session.close()
}
print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
