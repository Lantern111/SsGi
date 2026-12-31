import AppKit
import SwiftUI

/// 스크롤 영역과 가로·세로 눈금자, 표 옆 도구 막대를 함께 놓는 틀.
final class CanvasContainerView: NSView {
    private let scrollView: NSScrollView
    private let pages: PagesView
    private let horizontalRuler: RulerView
    private let verticalRuler: RulerView
    private let tableToolbar: NSHostingView<TableToolbar>

    var showsRulers = false {
        didSet {
            horizontalRuler.isHidden = !showsRulers
            verticalRuler.isHidden = !showsRulers
            needsLayout = true
        }
    }

    init(scrollView: NSScrollView, pages: PagesView, editor: DocumentEditor) {
        self.scrollView = scrollView
        self.pages = pages
        tableToolbar = NSHostingView(rootView: TableToolbar(editor: editor))
        horizontalRuler = RulerView(axis: .horizontal, pages: pages)
        verticalRuler = RulerView(axis: .vertical, pages: pages)
        super.init(frame: .zero)
        horizontalRuler.isHidden = true
        verticalRuler.isHidden = true
        tableToolbar.isHidden = true
        addSubview(scrollView)
        addSubview(tableToolbar)
        addSubview(horizontalRuler)
        addSubview(verticalRuler)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let inset = showsRulers ? RulerView.thickness : 0
        // 가로 눈금자가 왼쪽 위 모서리까지 덮는다.
        horizontalRuler.frame = CGRect(x: 0, y: 0, width: bounds.width, height: inset)
        verticalRuler.frame = CGRect(x: 0, y: inset, width: inset, height: max(bounds.height - inset, 0))
        scrollView.frame = CGRect(x: inset, y: inset, width: max(bounds.width - inset, 0),
                                  height: max(bounds.height - inset, 0))
        rulersNeedDisplay()
        layoutTableToolbar()
    }

    /// 도구 막대를 표 옆 여백에 붙인다. 오른쪽에 자리가 없으면 왼쪽, 둘 다 없으면 창 오른쪽 끝이다.
    /// 표가 길면 화면에 보이는 부분을 따라온다.
    func layoutTableToolbar() {
        let viewport = scrollView.frame
        guard let anchor = pages.tableToolbarAnchor() else {
            tableToolbar.isHidden = true
            return
        }
        let table = convert(anchor, from: pages)
        guard table.intersects(viewport) else {
            tableToolbar.isHidden = true
            return
        }
        let size = tableToolbar.fittingSize
        let right = table.maxX + 4
        let left = table.minX - size.width - 4
        let x = if right + size.width <= viewport.maxX {
            right
        } else if left >= viewport.minX {
            left
        } else {
            viewport.maxX - size.width - 12
        }
        let y = min(max(table.minY - 6, viewport.minY), viewport.maxY - size.height)
        tableToolbar.frame = CGRect(origin: CGPoint(x: x, y: max(y, viewport.minY)), size: size)
        tableToolbar.isHidden = false
    }

    func rulersNeedDisplay() {
        guard showsRulers else { return }
        horizontalRuler.needsDisplay = true
        verticalRuler.needsDisplay = true
    }
}

/// 본문이 시작하는 곳을 0 으로 재는 mm 눈금자. 여백은 어둡게, 본문(단)은 밝게, 커서 자리는 강조색으로 보인다.
final class RulerView: NSView {
    enum Axis {
        case horizontal
        case vertical
    }

    static let thickness: CGFloat = 20
    static let pixelsPerMillimeter: CGFloat = 96 / 25.4

    /// 본문은 여백보다 밝게. 어두운 모드에서도 둘이 뚜렷이 갈리게 직접 정한다.
    private static let bodyColor = NSColor(name: nil) { appearance in
        appearance.isDark ? NSColor(white: 0.40, alpha: 1) : .white
    }
    private static let marginColor = NSColor(name: nil) { appearance in
        appearance.isDark ? NSColor(white: 0.22, alpha: 1) : NSColor(white: 0.80, alpha: 1)
    }

    private let axis: Axis
    private weak var pages: PagesView?

    init(axis: Axis, pages: PagesView) {
        self.axis = axis
        self.pages = pages
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.ruler)
        setAccessibilityLabel(axis == .horizontal ? "가로 눈금자" : "세로 눈금자")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        defer {
            NSColor.separatorColor.setFill()
            (axis == .horizontal
                ? CGRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1)
                : CGRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height)).fill()
        }
        guard let pages, let page = pages.rulerPage() else { return }

        let pageStart = position(axis == .horizontal ? page.frame.minX : page.frame.minY, in: pages)
        let pageEnd = position(axis == .horizontal ? page.frame.maxX : page.frame.maxY, in: pages)
        let pageLength = axis == .horizontal ? page.frame.width : page.frame.height
        guard pageLength > 0, pageEnd > pageStart else { return }
        let scale = (pageEnd - pageStart) / pageLength

        Self.marginColor.setFill()
        band(from: pageStart, to: pageEnd).fill()

        // 본문 영역. 여러 단이면 단마다 따로 밝게 보인다.
        Self.bodyColor.setFill()
        let bodies = bodyRanges(page.metrics)
        for body in bodies {
            band(from: pageStart + body.lowerBound * scale, to: pageStart + body.upperBound * scale).fill()
        }

        let caretOffset = page.caret.map {
            axis == .horizontal ? $0.midX - page.frame.minX : $0.minY - page.frame.minY
        }
        // 0 은 커서가 있는 단의 시작. 커서가 없으면 첫 단.
        let origin = bodies.last { body in caretOffset.map { body.lowerBound <= $0 + 1 } ?? false }?.lowerBound
            ?? bodies.first?.lowerBound ?? 0
        drawTicks(from: pageStart, to: pageEnd, origin: pageStart + origin * scale,
                  pointsPerMillimeter: Self.pixelsPerMillimeter * scale)

        if let caret = page.caret {
            NSColor.controlAccentColor.setFill()
            if axis == .horizontal {
                let x = position(caret.midX, in: pages)
                CGRect(x: x - 1, y: 0, width: 2, height: bounds.height).fill()
            } else {
                let top = position(caret.minY, in: pages)
                let bottom = position(caret.maxY, in: pages)
                CGRect(x: bounds.width - 4, y: top, width: 3, height: max(bottom - top, 2)).fill()
            }
        }
    }

    /// 문서 좌표를 눈금자 좌표로 (확대·스크롤이 반영된다).
    private func position(_ value: CGFloat, in pages: PagesView) -> CGFloat {
        axis == .horizontal
            ? convert(NSPoint(x: value, y: 0), from: pages).x
            : convert(NSPoint(x: 0, y: value), from: pages).y
    }

    private func band(from start: CGFloat, to end: CGFloat) -> CGRect {
        let inset: CGFloat = 3
        return axis == .horizontal
            ? CGRect(x: start, y: inset, width: end - start, height: bounds.height - inset * 2)
            : CGRect(x: inset, y: start, width: bounds.width - inset * 2, height: end - start)
    }

    /// 쪽 시작을 0 으로 한 본문 구간들.
    private func bodyRanges(_ metrics: PageMetrics?) -> [Range<CGFloat>] {
        guard let metrics else { return [] }
        switch axis {
        case .horizontal:
            let columns = metrics.columns.filter { $0.width > 0 }.map { CGFloat($0.x)..<CGFloat($0.x + $0.width) }
            if !columns.isEmpty { return columns }
            return metrics.bodyRight > metrics.bodyLeft ? [CGFloat(metrics.bodyLeft)..<CGFloat(metrics.bodyRight)] : []
        case .vertical:
            return metrics.bodyBottom > metrics.bodyTop ? [CGFloat(metrics.bodyTop)..<CGFloat(metrics.bodyBottom)] : []
        }
    }

    private func drawTicks(from start: CGFloat, to end: CGFloat, origin: CGFloat, pointsPerMillimeter: CGFloat) {
        // 눈금이 뭉개지지 않는 가장 촘촘한 간격을 고른다.
        let minor = [1, 5, 10].first { CGFloat($0) * pointsPerMillimeter >= 4 } ?? 50
        let label = [10, 20, 50, 100].first { CGFloat($0) * pointsPerMillimeter >= 26 } ?? 200
        let length = axis == .horizontal ? bounds.width : bounds.height
        let first = Int(((max(start, 0) - origin) / pointsPerMillimeter).rounded(.up))
        let last = Int(((min(end, length) - origin) / pointsPerMillimeter).rounded(.down))
        guard first <= last else { return }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .regular),
            .foregroundColor: NSColor.labelColor.withAlphaComponent(0.8),
        ]
        NSColor.secondaryLabelColor.setFill()
        for millimeter in first...last where millimeter.isMultiple(of: minor) {
            let at = origin + CGFloat(millimeter) * pointsPerMillimeter
            if millimeter.isMultiple(of: label) {
                let text = NSAttributedString(string: "\(abs(millimeter))", attributes: attributes)
                let size = text.size()
                text.draw(at: axis == .horizontal
                    ? NSPoint(x: at - size.width / 2, y: (bounds.height - size.height) / 2)
                    : NSPoint(x: (bounds.width - size.width) / 2, y: at - size.height / 2))
            } else {
                let tick: CGFloat = millimeter.isMultiple(of: 5) ? 6 : 3
                (axis == .horizontal
                    ? CGRect(x: at - 0.25, y: (bounds.height - tick) / 2, width: 0.5, height: tick)
                    : CGRect(x: (bounds.width - tick) / 2, y: at - 0.25, width: tick, height: 0.5)).fill()
            }
        }
    }
}

private extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}
