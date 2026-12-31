import AppKit

/// 표의 줄·칸 경계선을 마우스로 끌어 크기를 바꾸는 동안의 상태. 좌표는 모두 쪽 안 px (1px = 75 HWPUNIT).
/// 커서가 든 표에서만 된다 (셀 자리를 그 표만 알고 있다).
struct TableBorderDrag {
    enum Line: Equatable {
        /// 이 칸의 오른쪽 경계
        case column(Int)
        /// 이 줄의 아래쪽 경계
        case row(Int)
    }

    private static let unitsPerPixel = 75.0
    /// 셀은 이보다 작아지지 않는다.
    private static let minimumSize = 12.0

    let line: Line
    let page: Int
    /// 처음 경계선 자리와 지금 끌고 있는 자리.
    let start: Double
    var current: Double
    /// 끌 수 있는 범위.
    let range: ClosedRange<Double>
    /// 안내선을 그을 범위 (표의 위아래 또는 좌우).
    let extent: ClosedRange<Double>
    /// 줄이면 지금 높이.
    let size: Double

    var isMoved: Bool { abs(current - start) >= 1 }

    /// 경계선 위나 바로 옆인지. 셀 오른쪽·아래쪽 변에서만 찾는다.
    static func hit(at point: CGPoint, page: Int, in table: TableState, tolerance: Double) -> TableBorderDrag? {
        let rects = table.rects.filter { $0.pageIndex == page }
        guard let bounds = rects.map(\.cgRect).enclosingRect else { return nil }

        if table.info.hasRegularColumns,
           let rect = rects.first(where: {
               abs($0.x + $0.w - point.x) <= tolerance && $0.y <= point.y && point.y <= $0.y + $0.h
           })
        {
            let column = rect.col + rect.colSpan - 1
            let right = rect.x + rect.w
            let widths = table.info.columnWidths.map { Double($0) / unitsPerPixel }
            guard widths.indices.contains(column) else { return nil }
            // 안쪽 경계는 옆 칸과 너비를 주고받고, 맨 오른쪽 경계는 표 너비를 바꾼다.
            let upper = widths.indices.contains(column + 1)
                ? right + max(widths[column + 1] - minimumSize, 0) : right + 2000
            return TableBorderDrag(line: .column(column), page: page, start: right, current: right,
                                   range: min(right - widths[column] + minimumSize, right)...upper,
                                   extent: bounds.minY...bounds.maxY, size: 0)
        }

        if let rect = rects.first(where: {
            $0.rowSpan == 1 && abs($0.y + $0.h - point.y) <= tolerance && $0.x <= point.x && point.x <= $0.x + $0.w
        }) {
            let bottom = rect.y + rect.h
            return TableBorderDrag(line: .row(rect.row), page: page, start: bottom, current: bottom,
                                   range: min(rect.y + minimumSize, bottom)...(bottom + 2000),
                                   extent: bounds.minX...bounds.maxX, size: rect.h)
        }
        return nil
    }

    mutating func move(to point: CGPoint) {
        let value = if case .column = line { Double(point.x) } else { Double(point.y) }
        current = min(max(value, range.lowerBound), range.upperBound)
    }

    /// 손을 뗐을 때 실행할 명령.
    func action(in table: TableState) -> TableAction? {
        guard isMoved else { return nil }
        let change = Int(((current - start) * Self.unitsPerPixel).rounded())
        switch line {
        case let .column(column):
            var widths = table.info.columnWidths
            guard widths.indices.contains(column) else { return nil }
            widths[column] += change
            if widths.indices.contains(column + 1) { widths[column + 1] -= change }
            return .columnWidths(widths)
        case let .row(row):
            return .rowHeight(row: row, height: Int((size * Self.unitsPerPixel).rounded()) + change)
        }
    }

    /// 안내선 (쪽 안 좌표).
    func guide(thickness: Double) -> CGRect {
        switch line {
        case .column:
            CGRect(x: current - thickness / 2, y: extent.lowerBound, width: thickness, height: extent.upperBound - extent.lowerBound)
        case .row:
            CGRect(x: extent.lowerBound, y: current - thickness / 2, width: extent.upperBound - extent.lowerBound, height: thickness)
        }
    }

    var cursor: NSCursor {
        if case .column = line { return .columnResize }
        return .rowResize
    }
}

extension Sequence<CGRect> {
    /// 모두를 감싸는 사각형. 비어 있으면 nil.
    var enclosingRect: CGRect? {
        reduce(nil) { $0?.union($1) ?? $1 }
    }
}
