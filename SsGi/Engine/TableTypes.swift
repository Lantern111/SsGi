import CoreGraphics
import Foundation

// 표 편집에 쓰는 값 타입. 용어는 한컴 한글을 따른다: 가로 한 줄은 '줄', 세로 한 줄은 '칸', 하나하나는 '셀'.

/// 셀 블록: 양 끝을 포함하는 (줄, 칸) 직사각형.
nonisolated struct CellBlock: Codable, Hashable, Sendable {
    var startRow: Int
    var startCol: Int
    var endRow: Int
    var endCol: Int

    var rowCount: Int { endRow - startRow + 1 }
    var colCount: Int { endCol - startCol + 1 }

    func contains(row: Int, col: Int) -> Bool {
        (startRow...endRow).contains(row) && (startCol...endCol).contains(col)
    }

    func intersects(_ other: CellBlock) -> Bool {
        startRow <= other.endRow && other.startRow <= endRow && startCol <= other.endCol && other.startCol <= endCol
    }

    func union(_ other: CellBlock) -> CellBlock {
        CellBlock(startRow: min(startRow, other.startRow), startCol: min(startCol, other.startCol),
                  endRow: max(endRow, other.endRow), endCol: max(endCol, other.endCol))
    }
}

/// 커서가 든 바깥 표의 구조와 커서가 든 셀의 속성.
nonisolated struct TableInfo: Decodable, Sendable, Equatable {
    struct Cell: Decodable, Sendable, Equatable {
        var row: Int
        var col: Int
        var rowSpan: Int
        var colSpan: Int

        var block: CellBlock {
            CellBlock(startRow: row, startCol: col, endRow: row + rowSpan - 1, endCol: col + colSpan - 1)
        }
    }

    var section: UInt32
    var paragraph: UInt32
    var control: UInt32
    var rowCount: Int
    var colCount: Int
    /// 칸 너비 (HWPUNIT, 1px = 75).
    var columnWidths: [Int]
    /// 모든 줄의 칸 경계가 같아서 칸 너비를 끌어 바꿀 수 있는지.
    var hasRegularColumns: Bool
    /// 셀 번호 순서의 배치.
    var cells: [Cell]
    /// 커서가 든 셀 번호.
    var cell: Int
    /// 0 위, 1 가운데, 2 아래.
    var verticalAlign: Int
    /// 셀 배경색 "#RRGGBB" (없으면 nil).
    var fillColor: String?
    var isHeader: Bool
    var hasFormula: Bool

    var caretCell: Cell { cells.indices.contains(cell) ? cells[cell] : Cell(row: 0, col: 0, rowSpan: 1, colSpan: 1) }

    var whole: CellBlock { CellBlock(startRow: 0, startCol: 0, endRow: rowCount - 1, endCol: colCount - 1) }

    /// 두 셀을 모서리로 하는 블록. 병합 셀이 걸치면 그 셀을 다 품을 때까지 넓힌다 (엔진과 같은 규칙).
    func block(from first: CellBlock, to second: CellBlock) -> CellBlock {
        var block = first.union(second)
        while true {
            let grown = cells.map(\.block).filter(block.intersects).reduce(block) { $0.union($1) }
            if grown == block { return block }
            block = grown
        }
    }

    /// 같은 표를 가리키는 위치인지 (중첩 표는 아니다).
    func holds(_ position: TextPosition) -> Bool {
        guard position.cellPath.count == 1, let leaf = position.cellPath.first else { return false }
        return position.section == section && position.paragraph == paragraph && leaf.control == control
    }
}

/// 쪽에 놓인 셀 하나의 자리.
nonisolated struct CellRect: Decodable, Sendable, Equatable {
    var cellIdx: Int
    var row: Int
    var col: Int
    var rowSpan: Int
    var colSpan: Int
    var pageIndex: Int
    var x: Double
    var y: Double
    var w: Double
    var h: Double

    var cgRect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

/// 커서가 표 안에 있을 때의 화면 상태.
nonisolated struct TableState: Sendable, Equatable {
    var info: TableInfo
    var rects: [CellRect]
    /// 여러 셀을 골랐으면 그 블록.
    var block: CellBlock?

    /// 명령이 적용될 셀들.
    var target: CellBlock { block ?? info.caretCell.block }
}

/// 복사할 셀 하나.
nonisolated struct CellText: Decodable, Sendable, Equatable {
    var text: String
    var rowSpan: Int
    var colSpan: Int
}

/// 테두리를 바꿀 자리.
nonisolated enum CellEdge: String, Sendable, CaseIterable {
    case top, bottom, left, right, insideHorizontal, insideVertical
}

/// 테두리 선. 번호는 한글 문서 형식의 값이다.
nonisolated struct TableBorderLine: Sendable, Equatable {
    enum Kind: Int, CaseIterable, Identifiable, Sendable {
        case none = 0
        case solid = 1
        case dash = 2
        case dot = 3
        case double = 8

        var id: Int { rawValue }

        var label: String {
            switch self {
            case .none: "없음"
            case .solid: "실선"
            case .dash: "파선"
            case .dot: "점선"
            case .double: "이중선"
            }
        }
    }

    /// 한글의 테두리 굵기 번호와 mm.
    static let widths: [(index: Int, millimeters: String)] = [
        (0, "0.1"), (1, "0.12"), (3, "0.2"), (4, "0.25"), (6, "0.4"), (7, "0.5"), (9, "0.7"), (10, "1.0"), (11, "1.5"),
    ]

    var kind: Kind = .solid
    /// `widths` 의 번호. 1 = 0.12mm (한글 기본값).
    var width = 1
    var color = "#000000"

    static let none = TableBorderLine(kind: .none, width: 0)
}

nonisolated enum TableAction: Sendable, Equatable {
    case insert(rows: Int, cols: Int, texts: [[String]])
    case insertRows(below: Bool, count: Int, enter: Bool)
    case insertColumns(right: Bool, count: Int)
    case deleteRows
    case deleteColumns
    case deleteTable
    case mergeCells
    case splitCells(rows: Int, cols: Int)
    case equalizeWidths
    case equalizeHeights
    /// 0 위, 1 가운데, 2 아래.
    case verticalAlign(Int)
    /// "#RRGGBB". nil 이면 배경을 지운다.
    case fill(String?)
    case header(Bool)
    case borders([CellEdge], TableBorderLine)
    case clearCells
    case fillCells([[String]])
    case formula(TableFormula)
    /// 식을 그대로 넣는다. 커서가 든 셀에만 쓴다.
    case formulaText(String)
    /// HWPUNIT
    case columnWidths([Int])
    /// HWPUNIT
    case rowHeight(row: Int, height: Int)

    /// 실행 취소 메뉴에 보일 이름.
    var name: String {
        switch self {
        case .insert: "표 넣기"
        case .insertRows: "줄 추가"
        case .insertColumns: "칸 추가"
        case .deleteRows: "줄 지우기"
        case .deleteColumns: "칸 지우기"
        case .deleteTable: "표 지우기"
        case .mergeCells: "셀 합치기"
        case .splitCells: "셀 나누기"
        case .equalizeWidths, .columnWidths: "칸 너비"
        case .equalizeHeights, .rowHeight: "줄 높이"
        case .verticalAlign: "셀 세로 정렬"
        case .fill: "셀 배경"
        case .header: "제목 셀"
        case .borders: "셀 테두리"
        case .clearCells: "셀 비우기"
        case .fillCells: "붙이기"
        case .formula, .formulaText: "계산식"
        }
    }

    /// 실행한 뒤에도 고른 셀 블록이 그대로인지 (줄·칸이 바뀌지 않는 명령).
    var keepsBlock: Bool {
        switch self {
        case .equalizeWidths, .equalizeHeights, .verticalAlign, .fill, .header, .borders, .clearCells,
             .columnWidths, .rowHeight: true
        default: false
        }
    }

    var json: [String: Any] {
        switch self {
        case let .insert(rows, cols, texts): ["kind": "insert", "rows": rows, "cols": cols, "texts": texts]
        case let .insertRows(below, count, enter):
            ["kind": "insertRows", "below": below, "count": count, "enter": enter]
        case let .insertColumns(right, count): ["kind": "insertColumns", "right": right, "count": count]
        case .deleteRows: ["kind": "deleteRows"]
        case .deleteColumns: ["kind": "deleteColumns"]
        case .deleteTable: ["kind": "deleteTable"]
        case .mergeCells: ["kind": "mergeCells"]
        case let .splitCells(rows, cols): ["kind": "splitCells", "rows": rows, "cols": cols]
        case .equalizeWidths: ["kind": "equalizeWidths"]
        case .equalizeHeights: ["kind": "equalizeHeights"]
        case let .verticalAlign(value): ["kind": "cellProperties", "props": ["verticalAlign": value]]
        case let .fill(color):
            ["kind": "cellProperties",
             "props": color.map { ["fillType": "solid", "fillColor": $0] } ?? ["fillType": "none"]]
        case let .header(isHeader): ["kind": "cellProperties", "props": ["isHeader": isHeader]]
        case let .borders(edges, line):
            ["kind": "borders", "edges": edges.map(\.rawValue),
             "line": ["lineType": line.kind.rawValue, "width": line.width, "color": line.color]]
        case .clearCells: ["kind": "clearCells"]
        case let .fillCells(texts): ["kind": "fillCells", "texts": texts]
        case let .formula(formula): Self.formulaText(formula.expression).json
        // %g, = 값 그대로, 세 자리마다 쉼표
        case let .formulaText(text): ["kind": "formula", "formula": text, "format": "%g,"]
        case let .columnWidths(widths): ["kind": "columnWidths", "widths": widths]
        case let .rowHeight(row, height): ["kind": "rowHeight", "row": row, "height": height]
        }
    }
}

/// 한컴 한글의 '쉬운 계산식'과 '블록 계산식'. 결과 셀에 식이 남아서, 값을 고치면 다시 계산된다.
nonisolated struct TableFormula: Hashable, Sendable, Identifiable {
    enum Function: String, CaseIterable, Sendable {
        case sum = "SUM"
        case average = "AVG"
        case product = "PRODUCT"

        var label: String {
            switch self {
            case .sum: "합계"
            case .average: "평균"
            case .product: "곱"
            }
        }
    }

    enum Direction: Sendable {
        /// 가로: 왼쪽 셀들로 계산
        case left
        /// 세로: 위쪽 셀들로 계산
        case above
    }

    /// 결과를 넣을 셀 하나.
    struct Placement: Equatable, Sendable {
        var row: Int
        var col: Int
        var expression: String
    }

    var function: Function
    var direction: Direction

    var id: Self { self }

    static let all = [Direction.left, .above].flatMap { direction in
        Function.allCases.map { TableFormula(function: $0, direction: direction) }
    }

    var label: String { (direction == .left ? "가로 " : "세로 ") + function.label }

    /// 커서가 든 셀에 넣을 식: 왼쪽(위쪽)의 셀을 모두 쓴다.
    var expression: String { "=\(function.rawValue)(\(direction == .left ? "LEFT" : "ABOVE"))" }

    /// 고른 셀들을 계산할 때: 세로면 칸마다 마지막 줄에, 가로면 줄마다 마지막 칸에 결과를 넣는다.
    /// 결과 줄(칸)만 골랐으면 셀마다 위쪽(왼쪽)을 모두 계산한다.
    func placements(in block: CellBlock) -> [Placement] {
        switch direction {
        case .above:
            (block.startCol...block.endCol).map { col in
                let name = Self.columnName(col)
                let range = "\(name)\(block.startRow + 1):\(name)\(block.endRow)"
                return Placement(row: block.endRow, col: col,
                                 expression: block.rowCount > 1 ? "=\(function.rawValue)(\(range))" : expression)
            }
        case .left:
            (block.startRow...block.endRow).map { row in
                let range = "\(Self.columnName(block.startCol))\(row + 1):\(Self.columnName(block.endCol - 1))\(row + 1)"
                return Placement(row: row, col: block.endCol,
                                 expression: block.colCount > 1 ? "=\(function.rawValue)(\(range))" : expression)
            }
        }
    }

    /// 0 → A, 25 → Z, 26 → AA
    static func columnName(_ index: Int) -> String {
        guard index >= 0 else { return "A" }
        var name = ""
        var rest = index + 1
        while rest > 0 {
            name = String(UnicodeScalar(UInt8(65 + (rest - 1) % 26))) + name
            rest = (rest - 1) / 26
        }
        return name
    }
}

/// 표 계산기에서 쓰는 탭 구분 글(TSV)과 셀 배열을 서로 바꾼다.
nonisolated enum TabularText {
    /// 붙일 내용이 표 모양이면 셀 배열. 표 계산기나 웹의 표를 복사하면 HTML 표의 줄 수와 글의 줄 수가 같다.
    /// HTML 표가 없는 탭 구분 글은 표 안에 붙일 때만 셀로 나눈다 (본문에 표를 멋대로 만들지 않게).
    static func cells(plain: String, html: String, isInTable: Bool) -> [[String]]? {
        let htmlRows = html.lowercased().components(separatedBy: "<tr").count - 1
        if htmlRows > 0, let rows = parse(plain, isFromHtmlTable: true), rows.count == htmlRows {
            // 셀 하나만 복사했으면 글자로 붙인다.
            return rows.count > 1 || rows[0].count > 1 ? rows : nil
        }
        return isInTable ? parse(plain) : nil
    }

    /// 줄마다 칸 수가 같은 표 모양이면 셀 배열로, 아니면 nil. 따옴표로 감싼 셀은 줄바꿈·탭을 품을 수 있다.
    /// HTML 표에서 온 글이면 한 칸짜리 표도 받고, 합친 셀 때문에 모자란 줄은 빈 셀로 채운다.
    static func parse(_ text: String, isFromHtmlTable: Bool = false) -> [[String]]? {
        guard text.contains("\t") || isFromHtmlTable else { return nil }
        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var isQuoted = false
        var isCellStart = true
        let characters = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if isQuoted {
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        cell.append("\"")
                        index += 1
                    } else {
                        isQuoted = false
                    }
                } else {
                    cell.append(character)
                }
            } else {
                switch character {
                case "\"" where isCellStart:
                    isQuoted = true
                    isCellStart = false
                case "\t":
                    row.append(cell)
                    cell = ""
                    isCellStart = true
                case "\n":
                    row.append(cell)
                    rows.append(row)
                    row = []
                    cell = ""
                    isCellStart = true
                default:
                    cell.append(character)
                    isCellStart = false
                }
            }
            index += 1
        }
        guard !isQuoted else { return nil }
        if !row.isEmpty || !cell.isEmpty { rows.append(row + [cell]) }
        guard let columns = rows.map(\.count).max() else { return nil }
        if isFromHtmlTable {
            rows = rows.map { $0 + Array(repeating: "", count: columns - $0.count) }
        } else if columns < 2 || rows.contains(where: { $0.count != columns }) {
            return nil
        }
        // 엔진이 줄바꿈 말고는 제어 문자를 못 넣는다.
        return rows.map { $0.map { cell in
            String(String.UnicodeScalarView(cell.unicodeScalars.filter {
                $0 == "\n" || $0.properties.generalCategory != .control
            }))
        } }
    }

    /// 셀 블록을 다른 앱에 붙일 수 있게 TSV 와 HTML 표로.
    static func clipboard(_ rows: [[CellText?]]) -> ClipboardContent {
        let plain = rows.map { row in
            row.map { cell in
                let text = cell?.text ?? ""
                guard text.contains(where: { "\t\n\"".contains($0) }) else { return text }
                return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: "\t")
        }.joined(separator: "\n")

        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\n", with: "<br>")
        }
        let body = rows.map { row in
            "<tr>" + row.compactMap { cell in
                cell.map { cell in
                    var attributes = ""
                    if cell.rowSpan > 1 { attributes += " rowspan=\"\(cell.rowSpan)\"" }
                    if cell.colSpan > 1 { attributes += " colspan=\"\(cell.colSpan)\"" }
                    return "<td\(attributes)>\(escape(cell.text))</td>"
                }
            }.joined() + "</tr>"
        }.joined()
        return ClipboardContent(plain: plain, html: "<html><body><table border=\"1\">\(body)</table></body></html>")
    }
}
