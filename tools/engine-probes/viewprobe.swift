import CoreGraphics
import Foundation
setvbuf(stdout, nil, _IONBF, 0)

// 보기 메뉴에 쓰는 엔진 요청(쪽 여백 정보, 조판 부호·문단 부호·투명 선)을 앱의 실제 엔진 코드로 확인한다.
// 사용법: viewprobe <문서> [쪽 번호(1부터)]
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let page = (CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 1) - 1

var failures = 0
func check(_ label: String, _ ok: Bool) {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label)
}
func pixels(_ image: CGImage) -> Data { image.dataProvider!.data! as Data }
func changed(_ a: Data, _ b: Data) -> Int { zip(a, b).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) } }

try EngineThread.shared.sync {
    let session = try RhwpEngine().openSession(data: data, password: nil)
    let revision = try session.info().revision
    let size = try session.pageSize(page)
    let metrics = try session.pageMetrics(page)
    print("쪽 \(Int(metrics.width))×\(Int(metrics.height)), 본문 x \(metrics.bodyLeft)~\(metrics.bodyRight), y \(metrics.bodyTop)~\(metrics.bodyBottom), 단 \(metrics.columns.map { "\(Int($0.x))+\(Int($0.width))" })")
    check("쪽 크기가 화면 크기와 같음", abs(metrics.width - size.width) < 1 && abs(metrics.height - size.height) < 1)
    check("본문이 쪽 안에 있음", metrics.bodyLeft >= 0 && metrics.bodyRight <= metrics.width
        && metrics.bodyTop >= 0 && metrics.bodyTop < metrics.bodyBottom && metrics.bodyBottom <= metrics.height)
    check("단이 본문 안에 있음", metrics.columns.allSatisfy {
        $0.x >= metrics.bodyLeft - 1 && $0.x + $0.width <= metrics.bodyRight + 1
    })

    // 단 가운데를 위에서 아래로 눌러 본문 글자의 커서가 여백 정보와 맞는지 본다.
    var inside = 0, outside = 0
    for column in metrics.columns {
        for y in stride(from: metrics.bodyTop + 4, to: metrics.bodyBottom, by: 60) {
            guard let hit = try? session.hitTest(page: page, x: column.x + column.width / 2, y: y),
                  hit.position.cellPath.isEmpty, let caret = hit.caret, caret.page == page else { continue }
            let ok = caret.x >= metrics.bodyLeft - 2 && caret.x <= metrics.bodyRight + 2
                && caret.y >= metrics.bodyTop - 2 && caret.y + caret.height <= metrics.bodyBottom + 4
            if ok { inside += 1 } else { outside += 1 }
        }
    }
    check("본문 커서 \(inside)개가 본문 영역 안, 밖 \(outside)개", outside == 0)

    let plain = pixels(try session.renderPage(page, scale: 1))
    for (label, marks) in [
        ("조판 부호", ScreenMarks(controlCodes: true)),
        ("문단 부호", ScreenMarks(paragraphMarks: true)),
        ("투명 선", ScreenMarks(transparentBorders: true)),
    ] {
        try session.setScreenMarks(marks)
        let marked = pixels(try session.renderPage(page, scale: 1))
        let difference = changed(plain, marked)
        if label == "투명 선" {
            print("ℹ️ \(label): 달라진 바이트 \(difference) (투명한 표 선이 없는 쪽이면 0)")
        } else {
            check("\(label) 켜면 화면이 달라짐 (\(difference) 바이트)", difference > 0)
        }
        try session.setScreenMarks(ScreenMarks())
        check("\(label) 끄면 원래 화면과 똑같음", pixels(try session.renderPage(page, scale: 1)) == plain)
    }
    // 표시는 화면에만 쓴다: 켜 둔 채로 저장해도 파일이 똑같아야 한다.
    for format in [DocumentFormat.hwp, .hwpx] {
        let before = try session.prepareSave(as: format)
        try session.cancelSave(before)
        try session.setScreenMarks(ScreenMarks(controlCodes: true, paragraphMarks: true, transparentBorders: true))
        let after = try session.prepareSave(as: format)
        try session.cancelSave(after)
        try session.setScreenMarks(ScreenMarks())
        check("표시를 켜고 저장해도 \(format) 파일이 같음 (\(before.data.count) 바이트)", before.data == after.data)
    }
    check("표시를 바꿔도 문서는 그대로 (리비전 \(revision))", try session.info().revision == revision && !(try session.info().isDirty))
    session.close()
}
print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
