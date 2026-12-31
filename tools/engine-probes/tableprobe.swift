import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
setvbuf(stdout, nil, _IONBF, 0)

// 표 만들기·편집을 앱의 편집 층(EditingSession)으로 확인한다: 넣기, 줄·칸 추가·지우기, 합치기·나누기, 배경·테두리,
// 셀 블록, 계산식, 저장했다 다시 열기. 사용법: tableprobe [문서 | -] [그림을 남길 폴더 | -] [표 개수, 0이면 목록만] [몇 번째 표부터]
// 문서를 주면 문서에 든 표마다 명령을 하나씩 실행하고 되돌려서 원래와 같은지 본다. 큰 문서는 표 개수를 줄여 나눠 돌린다.
let arguments = CommandLine.arguments
let documentURL = arguments.count > 1 && arguments[1] != "-" ? URL(fileURLWithPath: arguments[1]) : nil
let pictures = arguments.count > 2 && arguments[2] != "-" ? URL(fileURLWithPath: arguments[2], isDirectory: true) : nil
let tableLimit = arguments.count > 3 ? Int(arguments[3])! : 24
let firstTable = arguments.count > 4 ? Int(arguments[4])! : 0

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if !ok { failures += 1 }
    print(ok ? "✅" : "❌", label, ok ? "" : detail())
}

/// 엔진 스레드에서만 쓰는, 시험용 편집기.
final class Desk {
    let session: EditingSession
    private(set) var last: EditSnapshot!
    private(set) var steps = 0

    init(data: Data) throws {
        session = try EditingSession(engine: RhwpEngine(), data: data)
    }

    @discardableResult
    func run(_ intent: EditIntent) throws -> EditSnapshot {
        last = try session.perform(intent)
        steps += last.historyEntries
        return last
    }

    var table: TableState { last.table! }
    var info: TableInfo { table.info }

    /// 셀 (줄, 칸)의 처음에 커서를 둔다. 줄·칸은 0부터.
    func put(_ row: Int, _ col: Int) throws {
        let info = self.info
        let index = info.cells.firstIndex { $0.block.contains(row: row, col: col) }!
        try run(.select(.caret(at: TextPosition(
            section: info.section, paragraph: info.paragraph, scalarOffset: 0,
            cellPath: [CellPathEntry(control: info.control, cell: UInt32(index), paragraph: 0)]
        ))))
    }

    func type(_ row: Int, _ col: Int, _ text: String) throws {
        try put(row, col)
        try run(.insert(text))
    }

    /// 마우스로 끌어서 셀 블록을 고른다.
    func block(_ from: (Int, Int), _ to: (Int, Int)) throws {
        try put(from.0, from.1)
        let start = rect(from.0, from.1), end = rect(to.0, to.1)
        try run(.click(page: start.pageIndex, x: start.x + 6, y: start.cgRect.midY, extend: false))
        try run(.drag(page: end.pageIndex, x: end.cgRect.midX, y: end.cgRect.midY))
    }

    func rect(_ row: Int, _ col: Int) -> CellRect {
        table.rects.first { rect in
            (rect.row..<rect.row + rect.rowSpan).contains(row) && (rect.col..<rect.col + rect.colSpan).contains(col)
        }!
    }

    /// 표의 글 전체 (줄마다 배열). 병합 셀이 덮은 자리는 "·".
    func texts() throws -> [[String]] {
        try run(.cellBlock(.clear))
        try run(.cellBlock(.extend))
        try run(.cellBlock(.extend))
        let content = try run(.copy).clipboard!
        try run(.cellBlock(.clear))
        return TabularText.parse(content.plain) ?? content.plain.split(separator: "\n", omittingEmptySubsequences: false).map { [String($0)] }
    }

    func undo() throws {
        for _ in 0..<steps { try run(.undo) }
        steps = 0
    }

    func picture(_ name: String, page: Int = 0) throws {
        guard let pictures else { return }
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        let image = try session.render(page: page, scale: 1.5).image
        let url = pictures.appendingPathComponent("\(name).png")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    /// 그림에서 빨간 선이 어디 있는지 본다. 셀마다 네 변의 가운데를 살펴, 표의 바깥 변에만 있으면 "바깥 전부".
    func redLines() throws -> String {
        let scale = 3.0
        let image = try session.render(page: 0, scale: scale).image
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        func isRed(_ x: Double, _ y: Double) -> Bool {
            for dx in -4...4 {
                for dy in -4...4 {
                    let px = Int(x * scale) + dx, py = Int(y * scale) + dy
                    guard (0..<width).contains(px), (0..<height).contains(py) else { continue }
                    let at = (py * width + px) * 4
                    if pixels[at] > 150, pixels[at + 1] < 90, pixels[at + 2] < 90 { return true }
                }
            }
            return false
        }
        var wrong: [String] = []
        for cell in table.rects {
            let r = cell.cgRect
            for (name, x, y, isOuter) in [
                ("위", r.midX, r.minY, cell.row == 0), ("아래", r.midX, r.maxY, cell.row + cell.rowSpan == info.rowCount),
                ("왼쪽", r.minX, r.midY, cell.col == 0), ("오른쪽", r.maxX, r.midY, cell.col + cell.colSpan == info.colCount),
            ] where isRed(x, y) != isOuter {
                wrong.append("\(cell.row + 1)줄 \(cell.col + 1)칸 \(name) \(isOuter ? "없음" : "있음")")
            }
        }
        return wrong.isEmpty ? "바깥 전부" : wrong.joined(separator: ", ")
    }

    func saved(as format: DocumentFormat) throws -> Data {
        let prepared = try session.prepareSave(as: format)
        try session.acknowledgeSave(prepared)
        return prepared.data
    }
}

func milliseconds(_ work: () throws -> Void) rethrows -> Int {
    let start = DispatchTime.now().uptimeNanoseconds
    try work()
    return Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
}

func newDocument() throws {
    print("— 새 문서에 표 만들기")
    let desk = try Desk(data: Data())
    try desk.run(.insert("표 앞 글"))
    let before = desk.last.selection
    try desk.run(.table(.insert(rows: 3, cols: 4, texts: [])))
    check("3줄 4칸 표 넣기, 커서는 첫 셀", desk.info.rowCount == 3 && desk.info.colCount == 4 && desk.info.cell == 0,
          "\(desk.info.rowCount)×\(desk.info.colCount) 셀 \(desk.info.cell)")
    check("셀 자리 12개", desk.table.rects.count == 12, "\(desk.table.rects.count)")
    let widths = desk.table.rects.prefix(4).map { Int($0.w.rounded()) }
    check("칸 너비가 같고 본문 폭을 채움", Set(widths).count == 1 && widths.reduce(0, +) > 400, "\(widths)")
    try desk.run(.undo)
    check("실행 취소 한 번 → 표 없음", desk.last.table == nil && desk.last.selection == before,
          "\(String(describing: desk.last.selection))")
    try desk.run(.redo)
    try desk.run(.select(.caret(at: TextPosition(section: 0, paragraph: 1, scalarOffset: 0,
                                                 cellPath: [CellPathEntry(control: 0, cell: 0, paragraph: 0)]))))
    check("다시 실행 → 표", desk.last.table?.info.rowCount == 3)

    print("— 글 넣기와 Tab")
    for row in 0..<3 {
        for col in 0..<4 { try desk.type(row, col, "\(row + 1)\(["가", "나", "다", "라"][col])") }
    }
    let filled = try desk.texts()
    check("셀마다 글", filled == [["1가", "1나", "1다", "1라"], ["2가", "2나", "2다", "2라"], ["3가", "3나", "3다", "3라"]], "\(filled)")
    try desk.put(2, 3)
    var target = desk.last.selection!.focus
    target.cellPath[0].cell += 1
    try desk.run(.moveToCell(target))
    check("마지막 셀에서 Tab → 줄 추가, 새 줄 첫 셀, 안내", desk.info.rowCount == 4 && desk.info.caretCell.row == 3
          && desk.info.caretCell.col == 0 && desk.last.notice != nil, "\(desk.info.rowCount) \(desk.info.caretCell)")
    try desk.run(.undo)
    check("실행 취소 → 3줄", desk.info.rowCount == 3)

    print("— 줄·칸 추가")
    try desk.put(1, 1)
    try desk.run(.table(.insertRows(below: false, count: 1, enter: false)))
    check("위에 줄 추가, 커서는 '2나' 그대로", desk.info.rowCount == 4 && desk.info.caretCell.row == 2 && desk.info.caretCell.col == 1)
    try desk.run(.table(.insertRows(below: true, count: 2, enter: false)))
    check("아래에 줄 2개", desk.info.rowCount == 6 && desk.info.caretCell.row == 2)
    try desk.run(.table(.insertColumns(right: false, count: 1)))
    check("왼쪽에 칸", desk.info.colCount == 5 && desk.info.caretCell.col == 2)
    try desk.run(.table(.insertColumns(right: true, count: 1)))
    check("오른쪽에 칸", desk.info.colCount == 6 && desk.info.caretCell.col == 2)
    var grown = try desk.texts()
    check("글 자리", grown[0] == ["1가", "", "1나", "", "1다", "1라"] && grown[2][2] == "2나" && grown[5][5] == "3라"
          && grown[1].allSatisfy(\.isEmpty) && grown[3].allSatisfy(\.isEmpty), "\(grown)")
    try desk.put(0, 0)
    let right = desk.table.rects.map { $0.x + $0.w }.max()!
    let metrics = try desk.session.pageMetrics(0)
    check("본문 폭을 넘지 않음", right <= Double(metrics.bodyRight) + 1, "\(right) > \(metrics.bodyRight)")
    try desk.picture("1-줄칸추가")

    print("— 줄·칸 지우기")
    try desk.block((3, 1), (4, 1))
    check("끌어서 셀 블록 (4~5줄, 2칸)", desk.table.block == CellBlock(startRow: 3, startCol: 1, endRow: 4, endCol: 1),
          "\(String(describing: desk.table.block))")
    try desk.run(.table(.deleteRows))
    check("고른 두 줄 지우기", desk.info.rowCount == 4 && desk.table.block == nil)
    try desk.put(1, 0)
    try desk.run(.table(.deleteRows))
    try desk.put(0, 1)
    try desk.run(.table(.deleteColumns))
    try desk.put(0, 2)
    try desk.run(.table(.deleteColumns))
    grown = try desk.texts()
    check("처음 글로 돌아옴", grown == filled, "\(grown)")
    try desk.run(.cellBlock(.extend))
    try desk.run(.cellBlock(.extend))
    try desk.run(.table(.deleteRows))
    check("모든 줄 지우기 → 표가 없어짐", desk.last.table == nil && desk.last.selection?.focus.cellPath.isEmpty == true)
    try desk.run(.undo)
    try desk.run(.select(.caret(at: TextPosition(section: 0, paragraph: 1, scalarOffset: 0,
                                                 cellPath: [CellPathEntry(control: 0, cell: 0, paragraph: 0)]))))
    check("실행 취소 → 표가 돌아옴", desk.last.table?.info.cells.count == 12)

    print("— 합치기·나누기")
    try desk.block((0, 0), (1, 1))
    try desk.run(.table(.mergeCells))
    check("2×2 셀 합치기", desk.info.cells.count == 9 && desk.info.caretCell == TableInfo.Cell(row: 0, col: 0, rowSpan: 2, colSpan: 2),
          "\(desk.info.cells.count) \(desk.info.caretCell)")
    let merged = try desk.texts()
    check("합친 셀에 네 셀의 글", ["1가", "1나", "2가", "2나"].allSatisfy(merged[0][0].contains), merged[0][0])
    try desk.block((0, 0), (1, 2))
    check("합친 셀이 걸치면 블록이 넓어짐", desk.table.block == CellBlock(startRow: 0, startCol: 0, endRow: 1, endCol: 2))
    try desk.put(0, 0)
    try desk.run(.table(.splitCells(rows: 2, cols: 2)))
    check("합친 셀을 2×2로 나누기", desk.info.cells.count == 12, "\(desk.info.cells.count)")
    try desk.put(2, 3)
    try desk.run(.table(.splitCells(rows: 1, cols: 2)))
    check("한 셀을 2칸으로 나누기", desk.info.colCount == 5 && desk.info.cells.count == 13,
          "\(desk.info.colCount) \(desk.info.cells.count)")
    try desk.picture("2-나누기")
    for _ in 0..<3 { try desk.run(.undo) }
    let restored = try desk.texts()
    check("세 번 되돌리면 합치기 전", restored == filled && desk.info.cells.count == 12, "\(restored)")

    print("— 모양")
    try desk.block((0, 1), (0, 1))
    try desk.put(0, 1)
    try desk.run(.command(.selectAll))
    try desk.run(.command(.deleteBackward))
    try desk.block((0, 0), (0, 3))
    try desk.run(.table(.fill("#DCE6F2")))
    check("블록이 남음", desk.table.block == CellBlock(startRow: 0, startCol: 0, endRow: 0, endCol: 3))
    check("셀 배경", desk.info.fillColor?.uppercased() == "#DCE6F2", desk.info.fillColor ?? "없음")
    try desk.run(.table(.verticalAlign(1)))
    check("세로 가운데", desk.info.verticalAlign == 1)
    try desk.run(.charFormat(CharFormatChange(bold: true, textColor: "#1F4E79")))
    try desk.run(.paraFormat(ParaFormatChange(alignment: .center)))
    try desk.run(.cellBlock(.clear))
    var bold: [Bool] = []
    for col in 0..<4 {
        try desk.put(0, col)
        bold.append(desk.last.formatState?.bold == true && desk.last.formatState?.alignment == .center)
    }
    try desk.put(1, 0)
    check("블록의 셀 모두(빈 셀도) 진하게·가운데, 아래 줄은 그대로", bold == [true, true, true, true] && desk.last.formatState?.bold == false, "\(bold)")
    check("아래 줄은 배경 없음", desk.info.fillColor == nil, desk.info.fillColor ?? "")
    try desk.run(.cellBlock(.extend))
    try desk.run(.cellBlock(.extend))
    try desk.run(.table(.borders([.top, .bottom, .left, .right], TableBorderLine(kind: .solid, width: 7, color: "#C00000"))))
    try desk.run(.table(.borders([.insideHorizontal, .insideVertical], TableBorderLine(kind: .dot, width: 1, color: "#808080"))))
    try desk.picture("3-테두리배경")
    try desk.run(.table(.borders([.left, .right], .none)))
    try desk.picture("4-양옆없음")

    print("— 새 줄·칸의 모양")
    let style = try Desk(data: Data())
    /// 셀마다 배경: 노랑 Y, 회색 G, 없음 .
    func fills() throws -> [String] {
        let info = style.info
        return try (0..<info.rowCount).map { row in
            try (0..<info.colCount).map { col in
                try style.put(row, col)
                return ["#FFF2CC": "Y", "#D9D9D9": "G"][style.info.fillColor?.uppercased() ?? ""] ?? "."
            }.joined()
        }
    }
    func paint(_ from: (Int, Int), _ to: (Int, Int), _ color: String) throws {
        try style.block(from, to)
        try style.run(.table(.fill(color)))
    }
    try style.run(.table(.insert(rows: 4, cols: 3, texts: [])))
    try paint((0, 0), (0, 2), "#FFF2CC")
    try paint((3, 0), (3, 2), "#D9D9D9")
    var looks = try fills()
    check("제목 노랑, 합계 회색", looks == ["YYY", "...", "...", "GGG"], "\(looks)")
    for (label, row, below, expected) in [
        ("제목 아래", 0, true, ["YYY", "...", "...", "...", "GGG"]), ("합계 위", 3, false, ["YYY", "...", "...", "...", "GGG"]),
        ("마지막 자료 줄 아래", 2, true, ["YYY", "...", "...", "...", "GGG"]), ("합계 아래", 3, true, ["YYY", "...", "...", "GGG", "GGG"]),
        ("제목 위", 0, false, ["YYY", "YYY", "...", "...", "GGG"]),
    ] {
        try style.put(row, 0)
        try style.run(.table(.insertRows(below: below, count: 1, enter: false)))
        looks = try fills()
        check("\(label)에 추가한 줄의 모양", looks == expected, "\(looks)")
        try style.run(.undo)
    }
    try style.block((3, 0), (3, 1))
    try style.run(.table(.mergeCells))
    try style.block((3, 0), (3, 2))
    try style.run(.table(.fill(nil)))
    try style.put(3, 2)
    try style.run(.table(.insertRows(below: true, count: 2, enter: false)))
    looks = try fills()
    check("합친 셀 아래에 추가해도 제목 줄 배경을 가져오지 않음", looks == ["YYY", "...", "...", "...", "...", "..."], "\(looks)")
    style.session.close()

    // 바깥 선이 굵은 표의 모서리마다 셀을 합쳐도 바깥 선이 끊기지 않아야 한다 (그림으로 확인).
    let outline = try Desk(data: Data())
    try outline.run(.table(.insert(rows: 5, cols: 5, texts: [])))
    try outline.run(.cellBlock(.whole))
    try outline.run(.table(.borders([.insideHorizontal, .insideVertical], TableBorderLine(kind: .dot, width: 1, color: "#808080"))))
    try outline.run(.table(.borders([.top, .bottom, .left, .right], TableBorderLine(kind: .solid, width: 7, color: "#C00000"))))
    for (from, to) in [((0, 3), (1, 4)), ((3, 0), (4, 1)), ((3, 3), (4, 4)), ((2, 1), (2, 3))] {
        try outline.block(from, to)
        try outline.run(.table(.mergeCells))
        try outline.type(from.0, from.1, "합침")
    }
    check("모서리 셀 합치기", outline.info.cells.count == 25 - 3 * 3 - 2)
    try outline.picture("7-합쳐도 바깥 선")
    let corners = try outline.redLines()
    check("합쳐도 바깥 선이 끊기지 않고 안쪽에는 없음", corners == "바깥 전부", corners)
    outline.session.close()

    // 줄·칸을 어디에 추가해도 굵은 바깥 선은 바깥에만 있어야 한다.
    let framed = try Desk(data: Data())
    try framed.run(.table(.insert(rows: 3, cols: 3, texts: [])))
    try framed.run(.cellBlock(.whole))
    try framed.run(.table(.borders([.top, .bottom, .left, .right], TableBorderLine(kind: .solid, width: 7, color: "#C00000"))))
    try framed.put(2, 2)
    var next = framed.last.selection!.focus
    next.cellPath[0].cell += 1
    try framed.run(.moveToCell(next))
    for (label, row, col, action) in [
        ("마지막 셀 Tab", 0, 0, nil), ("맨 아래 두 줄", 3, 0, TableAction.insertRows(below: true, count: 2, enter: false)),
        ("맨 위", 0, 0, .insertRows(below: false, count: 1, enter: false)), ("맨 오른쪽", 0, 2, .insertColumns(right: true, count: 1)),
        ("맨 왼쪽", 0, 0, .insertColumns(right: false, count: 1)), ("가운데", 2, 2, .insertRows(below: true, count: 1, enter: false)),
        ("마지막 줄 위", 6, 1, .insertRows(below: false, count: 1, enter: false)),
    ] {
        if let action {
            try framed.put(row, col)
            try framed.run(.table(action))
        }
        let lines = try framed.redLines()
        check("\(label)에 추가해도 바깥 선은 바깥에만 (\(framed.info.rowCount)×\(framed.info.colCount))", lines == "바깥 전부", lines)
    }
    try framed.picture("8-추가해도 바깥 선")
    framed.session.close()

    print("— 크기")
    try desk.run(.cellBlock(.clear))
    let old = desk.info.columnWidths
    var wide = old
    wide[0] += 3000
    wide[1] -= 3000
    try desk.run(.table(.columnWidths(wide)))
    check("칸 너비 끌기", zip(desk.info.columnWidths, wide).allSatisfy { abs($0 - $1) <= 2 }, "\(desk.info.columnWidths) ≠ \(wide)")
    try desk.run(.table(.equalizeWidths))
    check("칸 너비를 같게", desk.info.columnWidths.max()! - desk.info.columnWidths.min()! <= 4, "\(desk.info.columnWidths)")
    try desk.put(1, 0)
    let height = desk.rect(1, 0).h
    try desk.run(.table(.rowHeight(row: 1, height: Int((height + 30) * 75))))
    check("줄 높이 +30px", abs(desk.rect(1, 0).h - height - 30) < 1.5, "\(height) → \(desk.rect(1, 0).h)")
    try desk.run(.table(.equalizeHeights))
    let heights = (0..<3).map { desk.rect($0, 0).h }
    check("줄 높이를 같게", heights.max()! - heights.min()! < 1.5, "\(heights)")

    print("— 비우기·복사·붙이기")
    try desk.block((1, 0), (2, 1))
    let copied = try desk.run(.copy).clipboard!
    check("셀 블록 복사 (탭 구분 글 + HTML 표)", copied.plain == "2가\t2나\n3가\t3나" && copied.html?.contains("<td>2가</td>") == true, copied.plain)
    try desk.run(.command(.deleteBackward))
    var cleared = try desk.texts()
    check("지우기 키 → 셀 내용만 비움", cleared[1][0].isEmpty && cleared[2][1].isEmpty && cleared[1][2] == "2다" && desk.info.cells.count == 12, "\(cleared)")
    try desk.put(2, 2)
    try desk.run(.table(.fillCells([["가1", "가2", "가3"], ["나1", "나2", "나3"]])))
    cleared = try desk.texts()
    check("표를 넘게 붙이면 줄·칸이 늘어남", desk.info.rowCount == 4 && desk.info.colCount == 5
          && cleared[2][2...] == ["가1", "가2", "가3"] && cleared[3][2...] == ["나1", "나2", "나3"], "\(cleared)")
    try desk.run(.undo)
    check("실행 취소 한 번 → 원래 크기", desk.info.rowCount == 3 && desk.info.colCount == 4)

    print("— 계산식")
    try desk.put(0, 0)
    try desk.run(.table(.insertRows(below: true, count: 3, enter: true)))
    for (offset, value) in ["1200", "300"].enumerated() { try desk.type(1 + offset, 1, value) }
    try desk.put(3, 1)
    do {
        try desk.run(.table(.formula(TableFormula(function: .sum, direction: .above))))
        var sums = try desk.texts()
        check("세로 합계 1,500", sums[3][1] == "1,500", sums[3][1])
        check("계산식 셀 표시", desk.info.hasFormula)
        try desk.put(2, 1)
        try desk.run(.command(.selectAll))
        try desk.run(.insert("800"))
        sums = try desk.texts()
        check("값을 고치면 다시 계산 → 2,000", sums[3][1] == "2,000", sums[3][1])
    } catch {
        check("계산식", false, "\(error)")
    }
    try desk.picture("5-계산식")

    let grid = try Desk(data: Data())
    try grid.run(.table(.insert(rows: 4, cols: 4, texts: [["10", "2", "3", ""], ["1234567", "20", "0.5", ""], ["5", "7", "8.25", ""], ["", "", "", ""]])))
    try grid.block((0, 0), (3, 2))
    let entries = try grid.run(.table(.formula(TableFormula(function: .sum, direction: .above)))).historyEntries
    var results = try grid.texts()
    check("블록 세로 합계는 칸마다 마지막 빈 줄에", results[3] == ["1,234,582", "29", "11.75", ""] && entries == 3, "\(results[3]) \(entries)")
    try grid.block((0, 0), (1, 3))
    try grid.run(.table(.formula(TableFormula(function: .average, direction: .left))))
    results = try grid.texts()
    check("블록 가로 평균은 줄마다 마지막 빈 칸에", results[0][3] == "5" && results[1][3].hasPrefix("411,529"), "\(results.map { $0[3] })")
    try grid.block((0, 0), (2, 1))
    do {
        try grid.run(.table(.formula(TableFormula(function: .sum, direction: .above))))
        check("마지막 셀에 숫자가 있으면 덮어쓰지 않음", false)
    } catch let notice as EditNotice {
        _ = try grid.session.resync()
        let same = try grid.texts()
        check("마지막 셀에 숫자가 있으면 덮어쓰지 않음 → \(notice.message)", same == results, "\(same)")
    }
    try grid.block((3, 0), (3, 2))
    try grid.run(.table(.formula(TableFormula(function: .product, direction: .above))))
    results = try grid.texts()
    check("결과 줄만 골라 곱으로 바꾸기", results[3][1] == "280" && results[3][2] == "12.375", "\(results[3])")
    check("칸 이름", [0, 25, 26, 27, 701, 702].map(TableFormula.columnName) == ["A", "Z", "AA", "AB", "ZZ", "AAA"])
    grid.session.close()

    print("— 저장했다 다시 열기")
    try desk.block((4, 0), (5, 0))
    try desk.run(.table(.mergeCells))
    try desk.put(0, 0)
    let expected = try desk.texts()
    let expectedCells = desk.info.cells
    let expectedFill = desk.info.fillColor
    for format in [DocumentFormat.hwp, .hwpx] {
        let data = try desk.saved(as: format)
        // 한컴 뷰어 같은 다른 프로그램으로도 열어 볼 수 있게 저장본을 남긴다.
        if let pictures { try data.write(to: pictures.appendingPathComponent("표.\(format)")) }
        let again = try Desk(data: data)
        try again.run(.select(.caret(at: TextPosition(section: 0, paragraph: 1, scalarOffset: 0,
                                                      cellPath: [CellPathEntry(control: 0, cell: 0, paragraph: 0)]))))
        let texts = try again.texts()
        check("\(format): 글·셀 배치·배경이 같음", texts == expected && again.info.cells == expectedCells
              && again.info.fillColor == expectedFill, "\(texts)\n\(expected)")
        try again.put(3, 1)
        check("\(format): 계산식이 남음", again.info.hasFormula)
        try again.put(1, 1)
        try again.run(.command(.selectAll))
        try again.run(.insert("1000"))
        let sum = try again.texts()[3][1]
        check("\(format): 다시 연 문서에서 값을 고쳐도 다시 계산 → 1,800", sum == "1,800", sum)
        try again.picture("6-다시연-\(format)")
        again.session.close()
    }

    print("— 문단 가운데에 표 넣기")
    let middle = try Desk(data: Data())
    try middle.run(.insert("앞글뒷글"))
    try middle.run(.select(.caret(at: TextPosition(section: 0, paragraph: 0, scalarOffset: 2, cellPath: []))))
    try middle.run(.table(.insert(rows: 2, cols: 2, texts: [["가", "나"], ["다", "라"]])))
    let filledTexts = try middle.texts()
    check("글을 채운 표", filledTexts == [["가", "나"], ["다", "라"]], "\(filledTexts)")
    let halves = try ["앞글", "뒷글"].map { try middle.session.find($0, caseSensitive: true).matches.first?.position.paragraph }
    check("앞글은 표 앞, 뒷글은 표 뒤", halves[0] == 0 && (halves[1] ?? 0) > middle.info.paragraph, "\(halves) 표 \(middle.info.paragraph)")
    try middle.run(.table(.deleteTable))
    try middle.run(.insert("|"))
    let typed = try middle.session.find("|", caseSensitive: true).total
    check("표를 지운 자리에 바로 글을 칠 수 있음", typed == 1)
    middle.session.close()

    print("— 붙이기")
    let paste = try Desk(data: Data())
    let sheet = "이름\t점수\r\n\"홍\n길동\"\t1,200\r\n김철수\t\"3\"\"4\"\r\n"
    let html = "<table><tr><td>이름</td></tr><tr><td></td></tr><TR><td></td></tr></table>"
    let cells = TabularText.cells(plain: sheet, html: html, isInTable: false)
    check("표 계산기 내용 읽기", cells == [["이름", "점수"], ["홍\n길동", "1,200"], ["김철수", "3\"4"]], "\(String(describing: cells))")
    check("HTML 표가 없는 탭 글은 본문에서 글로", TabularText.cells(plain: "a\tb", html: "", isInTable: false) == nil
          && TabularText.cells(plain: "a\tb", html: "", isInTable: true) == [["a", "b"]])
    check("셀 하나만 복사하면 글로", TabularText.cells(plain: "하나", html: "<table><tr><td>하나</td></tr></table>", isInTable: true) == nil)
    try paste.run(.pasteCells(cells!))
    let made = try paste.texts()
    check("본문에 붙이면 새 표", paste.info.rowCount == 3 && paste.info.colCount == 2 && made == cells!, "\(made)")
    try paste.put(2, 1)
    try paste.run(.pasteCells([["가", "나"], ["다", "라"]]))
    let pasted = try paste.texts()
    check("표 안에 붙이면 지금 셀부터", pasted.count == 4 && pasted[2] == ["김철수", "가", "나"] && pasted[3] == ["", "다", "라"], "\(pasted)")
    try paste.run(.undo)
    try paste.run(.undo)
    check("두 번 되돌리면 표 없음", paste.last.table == nil)
    paste.session.close()

    print("— 긴 글 붙이기")
    let long = try Desk(data: Data())
    let lines = (1...1500).map { "\($0)번째 줄 — 여러 줄을 한꺼번에 붙이는 시험이에요." }
    let time = try milliseconds { try long.run(.paste(lines.joined(separator: "\n"))) }
    let count = try long.session.find("번째 줄", caseSensitive: true).total
    check("1,500줄 붙이기 \(time)ms, \(long.last.pageCount)쪽", count == 1500 && time < 5000, "\(count)줄")
    try long.run(.command(.selectAll))
    let formatting = try milliseconds { try long.run(.charFormat(CharFormatChange(bold: true, fontSize: 12))) }
    check("모두 골라 글자 모양 바꾸기 \(formatting)ms", formatting < 5000 && long.last.formatState?.bold == true)
    let everything = try long.run(.copy).clipboard
    check("모두 복사", everything?.plain == lines.joined(separator: "\n"))
    long.session.close()

    print("— 거절하는 것")
    try desk.put(0, 0)
    for (label, action) in [
        ("셀 안에 표 넣기", TableAction.insert(rows: 2, cols: 2, texts: [])),
        ("셀 하나 합치기", .mergeCells),
        ("너무 큰 표", .insert(rows: 200, cols: 200, texts: [])),
        ("표 밖에서 줄 추가", .insertRows(below: true, count: 1, enter: false)),
    ] {
        if label.contains("너무") || label.contains("밖") {
            try desk.run(.select(.caret(at: .documentStart)))
        }
        do {
            try desk.run(.table(action))
            check(label, false, "거절하지 않음")
        } catch let error as RhwpError {
            check("\(label) → \(error.userNotice ?? "안내 없음")", error.userNotice != nil, "\(error)")
            _ = try desk.session.resync()
        }
    }
    desk.session.close()
}

/// 문서에 든 표마다 명령을 하나씩 실행하고 되돌린다.
func existingTables(_ url: URL) throws {
    print("— \(url.lastPathComponent)에 든 표")
    let data = try Data(contentsOf: url)
    let desk = try Desk(data: data)
    var positions: [TextPosition] = []
    // 문단마다 첫 셀에 커서를 둘 수 있는 표를 찾는다.
    sections: for section in UInt32(0)... {
        for paragraph in UInt32(0)... {
            let body = TextPosition(section: section, paragraph: paragraph, scalarOffset: 0, cellPath: [])
            var isMissing = false
            do { try desk.run(.select(.caret(at: body))) } catch let RhwpError.failed(_, message) {
                isMissing = message.contains("outside the document")
            }
            if isMissing {
                if paragraph == 0 { break sections }
                break
            }
            for control in UInt32(0)..<6 {
                var position = body
                position.cellPath = [CellPathEntry(control: control, cell: 0, paragraph: 0)]
                if (try? desk.run(.select(.caret(at: position))))?.table != nil { positions.append(position) }
            }
        }
    }
    print("  표 \(positions.count)개")
    var times: [String: (count: Int, total: Int, most: Int)] = [:]
    func timed(_ name: String, _ work: () throws -> Void) rethrows {
        let time = try milliseconds(work)
        let old = times[name] ?? (0, 0, 0)
        times[name] = (old.count + 1, old.total + time, max(old.most, time))
        if time > 1000 { print("  🐢 \(name) \(time)ms") }
    }
    var refused: [String: Int] = [:]
    var broken = 0
    var done = 0
    // 표가 많으면 앞뒤와 사이에서 골고루 고른다.
    if tableLimit == 0 {
        // 목록만: 번호, 문단, 크기, 셀 수, 커서를 두는 데 걸린 시간
        for (index, position) in positions.enumerated() {
            let time = try milliseconds { try desk.run(.select(.caret(at: position))) }
            print("  \(index)\t문단 \(position.paragraph)\t\(desk.info.rowCount)×\(desk.info.colCount)\t셀 \(desk.info.cells.count)\t\(time)ms")
        }
        return
    }
    let step = max(1, positions.count / tableLimit)
    let chosen = Array(stride(from: firstTable, to: positions.count, by: step).map { positions[$0] }.prefix(tableLimit))
    for position in chosen {
        try desk.run(.select(.caret(at: position)))
        guard desk.last.table != nil else { continue }
        let original = (desk.info, try desk.texts(), desk.last.pageCount)
        let whole = original.0.rowCount > 1 || original.0.colCount > 1
        print("  표: 문단 \(position.paragraph), \(original.0.rowCount)줄 × \(original.0.colCount)칸, 셀 \(original.0.cells.count)개")
        let actions: [(EditIntent, Bool)] = ([
            (.insertRows(below: true, count: 1, enter: false), false), (.insertRows(below: false, count: 1, enter: false), false),
            (.insertColumns(right: true, count: 1), false), (.insertColumns(right: false, count: 1), false),
            (.deleteRows, false), (.deleteColumns, false), (.deleteTable, false),
            (.splitCells(rows: 2, cols: 2), false), (.equalizeWidths, false), (.equalizeHeights, false),
            (.fill("#FFF2CC"), true), (.verticalAlign(2), true), (.clearCells, true),
            (.borders(CellEdge.allCases, TableBorderLine(kind: .solid, width: 4, color: "#0070C0")), true),
        ] as [(TableAction, Bool)] + (whole ? [(.mergeCells, true)] : [])).map { (EditIntent.table($0.0), $0.1) } + [
            (.charFormat(CharFormatChange(bold: true, fontSize: 9)), true),
            (.paraFormat(ParaFormatChange(alignment: .center)), true),
        ]
        for (intent, needsBlock) in actions {
            let name = intent.undoActionName
            try timed("커서 옮기기") { try desk.run(.select(.caret(at: position))) }
            if needsBlock {
                try desk.run(.cellBlock(.extend))
                try desk.run(.cellBlock(.extend))
            }
            do {
                var entries = 0
                try timed("명령 · \(name)") { entries = try desk.run(intent).historyEntries }
                try timed("실행 취소") { for _ in 0..<entries { try desk.run(.undo) } }
                if entries != 1 { broken += 1; print("  ❗️ \(name): 기록 \(entries)개") }
            } catch let error as RhwpError {
                refused["\(name): \(error.userNotice ?? "‼️ \(error)")", default: 0] += 1
                _ = try desk.session.resync()
            }
            try desk.run(.select(.caret(at: position)))
            let now = (desk.last.table?.info, try desk.texts(), desk.last.pageCount)
            if now.0 != original.0 || now.1 != original.1 || now.2 != original.2 {
                broken += 1
                print("  ❗️ \(name) 되돌린 뒤 달라짐: 문단 \(position.paragraph)")
            }
            done += 1
        }
    }
    check("표 \(chosen.count)개에 명령 \(done)번, 되돌리면 모두 원래대로", broken == 0, "달라진 것 \(broken)개")
    for (reason, count) in refused.sorted(by: { $0.key < $1.key }) { print("  거절 \(count)번 —", reason) }
    for (name, time) in times.sorted(by: { $0.value.most > $1.value.most }) {
        print("  ⏱ \(name): 평균 \(time.total / time.count)ms, 최대 \(time.most)ms")
    }
    check("안내 없는 실패 없음", !refused.keys.contains { $0.contains("‼️") })
    desk.session.close()
}

do {
    try EngineThread.shared.sync {
        if let documentURL { try existingTables(documentURL) } else { try newDocument() }
    }
} catch {
    check("시험이 중간에 멈춤", false, "\(error)")
}
print(failures == 0 ? "모두 통과" : "실패 \(failures)개")
