import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 문서 창의 페이지 영역. 확대·축소는 NSScrollView 배율로 처리한다.
struct DocumentCanvas: NSViewRepresentable {
    let editor: DocumentEditor

    func makeNSView(context: Context) -> CanvasContainerView {
        let scrollView = NSScrollView()
        scrollView.contentView = CenteringClipView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = PagesView.minZoom
        scrollView.maxMagnification = PagesView.maxZoom
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .underPageBackgroundColor

        let pages = PagesView(editor: editor)
        scrollView.documentView = pages
        pages.attach(to: scrollView)
        editor.canvas = pages

        let container = CanvasContainerView(scrollView: scrollView, pages: pages, editor: editor)
        container.showsRulers = editor.isRulerVisible
        pages.container = container
        return container
    }

    func updateNSView(_ nsView: CanvasContainerView, context: Context) {}
}

/// 문서가 창보다 좁을 때 가운데 놓는다.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        if let documentView, rect.width > documentView.frame.width {
            rect.origin.x = (documentView.frame.width - rect.width) / 2
        }
        return rect
    }
}

/// 페이지들을 쪽 모양에 맞춰 그리고, 마우스·키보드·한글 입력을 편집기로 넘긴다.
final class PagesView: NSView, NSTextInputClient {
    static let minZoom: CGFloat = 0.25
    static let maxZoom: CGFloat = 4

    private let editor: DocumentEditor
    weak var container: CanvasContainerView?
    private var pageFrames: [CGRect] = []
    private let pageGap: CGFloat = 20
    private let margin: CGFloat = 28

    private var zoomMode: ZoomMode = .custom
    private var isLiveMagnifying = false
    private var didSetInitialZoom = false

    private var caretVisible = true
    private var blinkTimer: Timer?
    /// 입력기가 보는 커서 둘레의 글. 편집이 끝날 때마다 편집기가 새로 넣어 준다.
    var inputText = InputText()
    /// 조합 중인 글자와 그 안의 커서. `markedStart` 는 `inputText` 안에서 조합을 시작한 자리다.
    private var markedText = ""
    private var markedStart = 0
    private var markedSelection = NSRange(location: 0, length: 0)

    init(editor: DocumentEditor) {
        self.editor = editor
        super.init(frame: .zero)
        layoutPages()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    private var magnification: CGFloat { enclosingScrollView?.magnification ?? 1 }

    /// 화면에 필요한 렌더링 배율. 너무 자주 다시 그리지 않게 0.25 단위로 끊는다.
    private var renderScale: CGFloat {
        let raw = magnification * (window?.backingScaleFactor ?? 2)
        return min(max((raw * 4).rounded() / 4, 0.5), 4)
    }

    // MARK: - 배치

    func attach(to scrollView: NSScrollView) {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(liveMagnifyWillStart),
                           name: NSScrollView.willStartLiveMagnifyNotification, object: scrollView)
        center.addObserver(self, selector: #selector(liveMagnifyDidEnd),
                           name: NSScrollView.didEndLiveMagnifyNotification, object: scrollView)
        scrollView.postsFrameChangedNotifications = true
        center.addObserver(self, selector: #selector(scrollViewFrameDidChange),
                           name: NSView.frameDidChangeNotification, object: scrollView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        center.addObserver(self, selector: #selector(clipViewBoundsDidChange),
                           name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    // MARK: - 쪽 위치

    @objc private func clipViewBoundsDidChange(_ note: Notification) {
        updateVisiblePage()
        rulersNeedDisplay()
        tableToolbarNeedsLayout()
    }

    /// 마지막으로 고른 쪽 (커서를 두었거나 찾아간 쪽). 나란히 보이는 쪽 가운데 어느 쪽인지 가를 때 쓴다.
    private var chosenPage = 0

    /// 화면 가운데에 걸친 쪽을 편집기에 알린다 (상태 표시줄 "3 / 20쪽").
    /// 여러 쪽을 나란히 볼 때 고른 쪽이 그 줄에 있으면 그 쪽, 아니면 줄의 첫 쪽이다.
    private func updateVisiblePage() {
        guard !pageFrames.isEmpty else { return }
        let middle = visibleRect.midY
        var index = pageFrames.firstIndex { $0.maxY + pageGap / 2 >= middle } ?? pageFrames.count - 1
        if pageFrames.indices.contains(chosenPage), pageFrames[chosenPage].minY == pageFrames[index].minY {
            index = chosenPage
        }
        if editor.visiblePage != index {
            editor.visiblePage = index
        }
    }

    func scrollToPage(_ index: Int) {
        guard pageFrames.indices.contains(index) else { return }
        chosenPage = index
        let frame = pageFrames[index]
        // 여러 쪽을 나란히 볼 때 확대해 두었으면 옆으로도 옮겨야 그 쪽이 보인다.
        let isShownSideways = visibleRect.minX <= frame.midX && frame.midX <= visibleRect.maxX
        let x = isShownSideways ? visibleRect.minX : max(frame.minX - margin, 0)
        scroll(NSPoint(x: x, y: max(frame.minY - pageGap / 2, 0)))
        updateVisiblePage()
    }

    func layoutPages() {
        let sizes = editor.pageSizes
        // 쪽이 한 장뿐이면 두 쪽·세 쪽이어도 빈 자리를 남기지 않는다.
        let columns = min(editor.pageArrangement.columns, max(sizes.count, 1))
        let cellWidth = sizes.map(\.width).max() ?? 600
        var y = margin
        pageFrames = []
        pageFrames.reserveCapacity(sizes.count)
        for rowStart in stride(from: 0, to: sizes.count, by: columns) {
            let row = sizes[rowStart..<min(rowStart + columns, sizes.count)]
            for (column, size) in row.enumerated() {
                let cellX = margin + CGFloat(column) * (cellWidth + pageGap)
                pageFrames.append(CGRect(
                    x: cellX + (cellWidth - size.width) / 2, y: y, width: size.width, height: size.height
                ))
            }
            y += (row.map(\.height).max() ?? 0) + pageGap
        }
        let width = CGFloat(columns) * cellWidth + CGFloat(columns - 1) * pageGap + margin * 2
        setFrameSize(NSSize(width: width, height: max(y - pageGap + margin, margin * 2)))
        needsDisplay = true
        rulersNeedDisplay()
    }

    /// 쪽 모양을 바꾸면 보던 쪽을 그대로 두고, 창보다 넓어지면 폭에 맞춘다.
    func pageArrangementDidChange() {
        let page = editor.visiblePage
        layoutPages()
        if zoomMode == .custom, let scrollView = enclosingScrollView,
           bounds.width * magnification > scrollView.contentSize.width
        {
            zoomMode = .fitWidth
        }
        refit()
        scrollToPage(page)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !didSetInitialZoom else { return }
        didSetInitialZoom = true
        DispatchQueue.main.async { [weak self] in
            self?.applyInitialZoom()
            self?.window?.makeFirstResponder(self)
        }
    }

    /// 처음 열 때: 페이지가 창보다 넓으면 폭에 맞추고, 아니면 100%.
    private func applyInitialZoom() {
        guard let scrollView = enclosingScrollView else { return }
        if bounds.width > scrollView.contentSize.width {
            fitWidth()
        } else {
            setZoom(1)
        }
        scroll(NSPoint(x: 0, y: 0))
    }

    // MARK: - 확대·축소

    func zoom(by factor: CGFloat) {
        setZoom(magnification * factor)
    }

    func setZoom(_ value: CGFloat, mode: ZoomMode = .custom) {
        guard let scrollView = enclosingScrollView else { return }
        zoomMode = mode
        let clamped = min(max(value, Self.minZoom), Self.maxZoom)
        let visible = visibleRect
        scrollView.setMagnification(clamped, centeredAt: NSPoint(x: visible.midX, y: visible.midY))
        zoomDidChange()
    }

    func fitWidth() {
        guard let scrollView = enclosingScrollView, bounds.width > 0 else { return }
        setZoom(scrollView.contentSize.width / bounds.width, mode: .fitWidth)
    }

    /// 지금 보는 줄의 쪽이 창에 다 들어오게 한다.
    func fitPage() {
        guard let scrollView = enclosingScrollView, bounds.width > 0,
              pageFrames.indices.contains(editor.visiblePage)
        else { return }
        let page = editor.visiblePage
        let top = pageFrames[page].minY
        let rowHeight = pageFrames.filter { $0.minY == top }.map(\.height).max() ?? pageFrames[page].height
        let size = scrollView.contentSize
        setZoom(min(size.width / bounds.width, size.height / (rowHeight + pageGap)), mode: .fitPage)
        scrollToPage(page)
    }

    /// 맞춤 상태면 지금 크기에 다시 맞춘다.
    private func refit() {
        switch zoomMode {
        case .custom: zoomDidChange()
        case .fitWidth: fitWidth()
        case .fitPage: fitPage()
        }
    }

    private func zoomDidChange() {
        editor.zoomPercent = Int((magnification * 100).rounded())
        editor.zoomMode = zoomMode
        needsDisplay = true
        rulersNeedDisplay()
        tableToolbarNeedsLayout()
    }

    @objc private func liveMagnifyWillStart(_ note: Notification) {
        isLiveMagnifying = true
        zoomMode = .custom
    }

    @objc private func liveMagnifyDidEnd(_ note: Notification) {
        isLiveMagnifying = false
        zoomDidChange()
    }

    @objc private func scrollViewFrameDidChange(_ note: Notification) {
        if zoomMode != .custom { refit() }
    }

    // MARK: - 눈금자

    func rulerVisibilityDidChange() {
        container?.showsRulers = editor.isRulerVisible
    }

    func rulersNeedDisplay() {
        container?.rulersNeedDisplay()
    }

    /// 눈금자가 재는 쪽: 커서가 화면에 보이면 커서가 있는 쪽, 아니면 지금 보는 쪽.
    func rulerPage() -> (frame: CGRect, metrics: PageMetrics?, caret: CGRect?)? {
        let caret = caretRectInView()
        var index = editor.visiblePage
        if let caret, caret.intersects(visibleRect), let page = editor.caret?.page { index = page }
        guard pageFrames.indices.contains(index) else { return nil }
        return (pageFrames[index], editor.pageMetrics(index), index == editor.caret?.page ? caret : nil)
    }

    // MARK: - 표

    /// 표 도구 막대를 붙일 기준: 커서가 있는 쪽에 놓인 표의 자리.
    func tableToolbarAnchor() -> CGRect? {
        guard editor.isTableToolbarVisible, let table = editor.table, let page = editor.caret?.page,
              pageFrames.indices.contains(page),
              let bounds = table.rects.filter({ $0.pageIndex == page }).map(\.cgRect).enclosingRect
        else { return nil }
        return bounds.offsetBy(dx: pageFrames[page].minX, dy: pageFrames[page].minY)
    }

    func tableToolbarNeedsLayout() {
        container?.layoutTableToolbar()
    }

    /// 경계선을 잡을 수 있는 거리 (화면에서 4pt).
    private var borderTolerance: Double { 4 / magnification }

    private func tableBorder(at point: CGPoint) -> TableBorderDrag? {
        guard let table = editor.table, let location = pageLocation(for: point),
              pageFrames[location.page].contains(point)
        else { return nil }
        return TableBorderDrag.hit(at: location.point, page: location.page, in: table, tolerance: borderTolerance)
    }

    /// 끌어서 고른 셀 블록: 셀을 옅게 칠하고 바깥을 강조색으로 두른다.
    private func drawCellBlock() {
        guard let table = editor.table, let block = table.block else { return }
        let chosen = table.rects.filter { block.contains(row: $0.row, col: $0.col) }
        for (page, rects) in Dictionary(grouping: chosen, by: \.pageIndex) where pageFrames.indices.contains(page) {
            let origin = pageFrames[page].origin
            let frames = rects.map { $0.cgRect.offsetBy(dx: origin.x, dy: origin.y) }
            Self.selectionColor.setFill()
            for frame in frames { frame.fill(using: .multiply) }
            guard let outline = frames.enclosingRect else { continue }
            NSColor.controlAccentColor.setStroke()
            let path = NSBezierPath(rect: outline)
            path.lineWidth = 2 / magnification
            path.stroke()
        }
    }

    private func drawBorderDrag() {
        guard let borderDrag, pageFrames.indices.contains(borderDrag.page) else { return }
        let origin = pageFrames[borderDrag.page].origin
        NSColor.controlAccentColor.setFill()
        borderDrag.guide(thickness: 2 / magnification).offsetBy(dx: origin.x, dy: origin.y).fill()
    }

    // MARK: - 편집기에서 오는 알림

    func pageDidRender(_ page: Int) {
        guard pageFrames.indices.contains(page) else { return }
        setNeedsDisplay(pageFrames[page])
    }

    func documentContentDidChange() {
        needsDisplay = true
    }

    func selectionDidChange(scrollToCaret: Bool) {
        if let page = editor.caret?.page {
            chosenPage = page
            updateVisiblePage()
        }
        restartBlink()
        needsDisplay = true
        if scrollToCaret, let rect = caretRectInView() {
            scrollToVisible(rect.insetBy(dx: -40, dy: -40))
        }
        inputContext?.invalidateCharacterCoordinates()
        rulersNeedDisplay()
        tableToolbarNeedsLayout()
    }

    // MARK: - 그리기

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = renderScale

        for (index, frame) in pageFrames.enumerated() where frame.intersects(dirtyRect) {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: 1), blur: 4,
                              color: NSColor.black.withAlphaComponent(0.3).cgColor)
            context.setFillColor(NSColor.white.cgColor)
            context.fill(frame)
            context.restoreGState()

            if let page = editor.cachedPage(index) {
                NSImage(cgImage: page.image, size: frame.size)
                    .draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1,
                          respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            }
            if editor.isGridVisible {
                drawGrid(on: frame, in: dirtyRect, context: context)
            }
            if !isLiveMagnifying {
                editor.ensureRender(page: index, scale: scale)
            }
        }

        drawFindHighlights()
        drawSelection()
        drawCellBlock()
        drawCaret()
        drawBorderDrag()
        evictFarPages()
    }

    /// 격자: 종이 왼쪽 위부터 5mm 간격.
    private func drawGrid(on frame: CGRect, in dirtyRect: CGRect, context: CGContext) {
        let area = frame.intersection(dirtyRect)
        guard !area.isEmpty else { return }
        let step = RulerView.pixelsPerMillimeter * 5
        context.saveGState()
        context.clip(to: area)
        context.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.22).cgColor)
        context.setLineWidth(0.5 / magnification)
        for column in stride(from: ((area.minX - frame.minX) / step).rounded(.down) * step, through: area.maxX - frame.minX, by: step) {
            context.move(to: CGPoint(x: frame.minX + column, y: area.minY))
            context.addLine(to: CGPoint(x: frame.minX + column, y: area.maxY))
        }
        for row in stride(from: ((area.minY - frame.minY) / step).rounded(.down) * step, through: area.maxY - frame.minY, by: step) {
            context.move(to: CGPoint(x: area.minX, y: frame.minY + row))
            context.addLine(to: CGPoint(x: area.maxX, y: frame.minY + row))
        }
        context.strokePath()
        context.restoreGState()
    }

    /// 찾기 결과: 모두 노랑, 지금 결과는 주황.
    private func drawFindHighlights() {
        guard editor.isFindBarVisible, !editor.findHighlights.isEmpty else { return }
        let current = editor.currentMatchIndex
        for (index, rects) in editor.findHighlights.enumerated() {
            let color = index == current
                ? NSColor.systemOrange.withAlphaComponent(0.55)
                : NSColor.systemYellow.withAlphaComponent(0.4)
            color.setFill()
            for rect in rects where pageFrames.indices.contains(rect.page) {
                let origin = pageFrames[rect.page].origin
                let frame = rect.bounds.cgRect.offsetBy(dx: origin.x, dy: origin.y)
                guard frame.intersects(visibleRect) else { continue }
                frame.insetBy(dx: -1, dy: -1).fill(using: .multiply)
            }
        }
    }

    /// 찾기 막대를 닫으면 문서로 초점을 돌린다.
    func focusDocument() {
        window?.makeFirstResponder(self)
    }

    /// 고른 글자·셀 위에 겹쳐 칠하는 색. 종이는 어두운 모드에서도 흰색이라 늘 밝은 모드의 색을 쓴다.
    private static var selectionColor: NSColor {
        var color = NSColor.selectedTextBackgroundColor
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            color = color.usingColorSpace(.sRGB) ?? color
        }
        return color.withAlphaComponent(0.45)
    }

    private func drawSelection() {
        Self.selectionColor.setFill()
        for rect in editor.selectionRects where pageFrames.indices.contains(rect.page) {
            let origin = pageFrames[rect.page].origin
            rect.bounds.cgRect.offsetBy(dx: origin.x, dy: origin.y).fill(using: .multiply)
        }
    }

    private func drawCaret() {
        guard caretVisible, window?.firstResponder === self, editor.selection?.isCollapsed ?? false,
              editor.table?.block == nil, let rect = caretRectInView()
        else { return }
        NSColor.black.setFill()
        rect.fill()
    }

    private func caretRectInView() -> CGRect? {
        guard let caret = editor.caret, pageFrames.indices.contains(caret.page) else { return nil }
        let origin = pageFrames[caret.page].origin
        let width = max(1.5 / magnification, 0.75)
        return CGRect(x: origin.x + caret.x - width / 2, y: origin.y + caret.y, width: width, height: caret.height)
    }

    private func evictFarPages() {
        let visible = visibleRect
        let indices = pageFrames.indices.filter { pageFrames[$0].intersects(visible) }
        guard let first = indices.first, let last = indices.last else { return }
        editor.evictRenders(keeping: max(0, first - 2)...(last + 2))
    }

    // MARK: - 마우스 모양

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self
        ))
    }

    override func mouseMoved(with event: NSEvent) { updateCursor(at: event.locationInWindow) }
    override func cursorUpdate(with event: NSEvent) { updateCursor(at: event.locationInWindow) }

    /// 표의 경계선 위에서는 크기 바꾸기, 쪽 위에서는 글자 넣기, 나머지는 화살표.
    private func updateCursor(at location: NSPoint) {
        let point = convert(location, from: nil)
        // 표 도구 막대처럼 위에 겹친 화면에서는 그쪽 모양을 따른다.
        let isCovered = window?.contentView.map { $0.hitTest($0.superview?.convert(location, from: nil) ?? location) !== self }
        if isCovered == true {
            NSCursor.arrow.set()
        } else if let border = tableBorder(at: point) {
            border.cursor.set()
        } else if pageFrames.contains(where: { $0.contains(point) }) {
            NSCursor.iBeam.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    // MARK: - 커서 깜빡임

    override func becomeFirstResponder() -> Bool {
        editor.openField.commit()
        restartBlink()
        return true
    }

    override func resignFirstResponder() -> Bool {
        blinkTimer?.invalidate()
        blinkTimer = nil
        needsDisplay = true
        return true
    }

    private func restartBlink() {
        caretVisible = true
        blinkTimer?.invalidate()
        let timer = Timer(timeInterval: 0.55, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.caretVisible.toggle()
                if let rect = self.caretRectInView() {
                    self.setNeedsDisplay(rect.insetBy(dx: -2, dy: -2))
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        blinkTimer = timer
    }

    // MARK: - 마우스

    private func pageLocation(for point: CGPoint) -> (page: Int, point: CGPoint)? {
        // 가장 가까운 쪽. 쪽을 나란히 놓아도 맞는다.
        func distance(_ frame: CGRect) -> CGFloat {
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            return dx * dx + dy * dy
        }
        guard let index = pageFrames.indices.min(by: { distance(pageFrames[$0]) < distance(pageFrames[$1]) })
        else { return nil }
        let frame = pageFrames[index]
        let x = min(max(point.x - frame.minX, 0), frame.width)
        let y = min(max(point.y - frame.minY, 0), frame.height)
        return (index, CGPoint(x: x, y: y))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        // 표의 경계선을 잡으면 크기 바꾸기.
        if !event.modifierFlags.contains(.shift), let border = tableBorder(at: point) {
            borderDrag = border
            return
        }
        // 쪽 위아래·쪽 사이 빈 곳을 누르면 아무것도 하지 않는다. 쪽 가장자리로 옮겨 계산하면
        // 머리말 영역을 누른 것이 되어 "고칠 수 없어요" 안내가 뜬다. 줄 왼쪽·오른쪽 빈 곳은 그대로 줄로 간다.
        guard pageFrames.contains(where: { $0.minY <= point.y && point.y <= $0.maxY }),
              let location = pageLocation(for: point)
        else { return }
        switch event.clickCount {
        case 2: editor.select(.word, page: location.page, at: location.point)
        case 3...: editor.select(.paragraph, page: location.page, at: location.point)
        default: editor.click(page: location.page, at: location.point, extend: event.modifierFlags.contains(.shift))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let page = borderDrag?.page, pageFrames.indices.contains(page) {
            let point = convert(event.locationInWindow, from: nil)
            borderDrag?.move(to: CGPoint(x: point.x - pageFrames[page].minX, y: point.y - pageFrames[page].minY))
            borderDrag?.cursor.set()
            needsDisplay = true
            return
        }
        autoscroll(with: event)
        guard let location = pageLocation(for: convert(event.locationInWindow, from: nil)) else { return }
        editor.drag(page: location.page, to: location.point)
        didDragSinceMouseDown = true
    }

    override func mouseUp(with event: NSEvent) {
        if let border = borderDrag {
            borderDrag = nil
            needsDisplay = true
            if let table = editor.table, let action = border.action(in: table) {
                editor.table(action)
            } else if !border.isMoved, let location = pageLocation(for: convert(event.locationInWindow, from: nil)) {
                // 끌지 않고 눌렀다 떼기만 했으면 보통 클릭으로 본다.
                editor.click(page: location.page, at: location.point, extend: false)
            }
            return
        }
        // 서식 붓: 드래그로 고른 글자에 복사한 모양을 칠한다.
        if didDragSinceMouseDown {
            editor.finishPaintingIfNeeded()
        }
        didDragSinceMouseDown = false
    }

    private var didDragSinceMouseDown = false
    private var borderDrag: TableBorderDrag?

    // MARK: - 오른쪽 클릭 메뉴

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        // 선택 영역 밖을 누르면 그 자리로 커서를 옮긴 뒤 메뉴를 연다 (TextEdit 과 같다).
        // 메뉴에 표 명령을 넣을지 알아야 하므로 커서가 옮겨질 때까지 기다린다.
        if !selectionContains(point), let location = pageLocation(for: point) {
            editor.clickAndWait(page: location.page, at: location.point)
        }
        return ContextMenuBuilder(editor: editor).menu()
    }

    private func selectionContains(_ point: CGPoint) -> Bool {
        func contains(_ rect: CGRect, on page: Int) -> Bool {
            guard pageFrames.indices.contains(page) else { return false }
            let origin = pageFrames[page].origin
            return rect.offsetBy(dx: origin.x, dy: origin.y).contains(point)
        }
        if let table = editor.table, let block = table.block {
            return table.rects.contains { block.contains(row: $0.row, col: $0.col) && contains($0.cgRect, on: $0.pageIndex) }
        }
        return editor.selectionRects.contains { contains($0.bounds.cgRect, on: $0.page) }
    }

    // MARK: - 키보드

    /// 지금 처리하는 키. 같은 명령이라도 ⇧ 를 눌렀는지에 따라 달라지는 키가 있다.
    private var keyEvent: NSEvent?

    override func keyDown(with event: NSEvent) {
        if performFunctionKey(event) || performOptionShortcut(event) { return }
        keyEvent = event
        defer { keyEvent = nil }
        if inputContext?.handleEvent(event) != true {
            interpretKeyEvents([event])
        }
    }

    /// macOS 의 기본 동작이 화면만 옮기는 키들. 한글처럼 커서를 옮긴다.
    private func performFunctionKey(_ event: NSEvent) -> Bool {
        let extend = event.modifierFlags.contains(.shift)
        let isWide = !event.modifierFlags.isDisjoint(with: [.command, .control])
        switch event.specialKey {
        case .f5: editor.extendCellBlock()
        case .home: editor.perform(isWide ? .documentStart(extend: extend) : .lineStart(extend: extend))
        case .end: editor.perform(isWide ? .documentEnd(extend: extend) : .lineEnd(extend: extend))
        case .pageUp: moveByScreen(down: false, extend: extend)
        case .pageDown: moveByScreen(down: true, extend: extend)
        default: return false
        }
        return true
    }

    /// ⌥ 로 누르는 메뉴 단축키. 한글 입력 상태에서는 ⌥L 의 글자가 "ㅣ" 로, 영문에서는 ⌥⇧E 의 글자가 "´" 로 와서
    /// 메뉴와 맞지 않는다. 누른 자판의 영문 글자로 바꿔 메뉴에서 다시 찾는다.
    private func performOptionShortcut(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.option, .command, .control]) == .option,
              let letter = Self.latinLetter(keyCode: event.keyCode),
              let shortcut = NSEvent.keyEvent(
                  with: .keyDown, location: event.locationInWindow, modifierFlags: event.modifierFlags,
                  timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                  characters: letter, charactersIgnoringModifiers: letter, isARepeat: event.isARepeat, keyCode: event.keyCode
              )
        else { return false }
        return NSApp.mainMenu?.performKeyEquivalent(with: shortcut) ?? false
    }

    /// 지금 쓰는 영문 자판에서 그 키가 내는 글자 (쿼티가 아니어도 맞게). 글자 키가 아니면 nil.
    private static func latinLetter(keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layout = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = layout.withUnsafeBytes {
            UCKeyTranslate(
                $0.baseAddress!.assumingMemoryBound(to: UCKeyboardLayout.self), keyCode, UInt16(kUCKeyActionDown), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, characters.count, &length, &characters
            )
        }
        let letter = String(utf16CodeUnits: characters, count: length)
        return status == noErr && letter.count == 1 && letter.allSatisfy({ $0.isASCII && $0.isLetter }) ? letter : nil
    }

    override func doCommand(by selector: Selector) {
        if let command = Self.commands[selector] {
            editor.perform(command)
            return
        }
        switch selector {
        case #selector(moveParagraphBackwardAndModifySelection(_:)):
            editor.perform(.moveLeft(extend: true))
            editor.perform(.paragraphStart(extend: true))
        case #selector(moveParagraphForwardAndModifySelection(_:)):
            editor.perform(.moveRight(extend: true))
            editor.perform(.paragraphEnd(extend: true))
        case #selector(pageUp(_:)), #selector(scrollPageUp(_:)): moveByScreen(down: false, extend: false)
        case #selector(pageDown(_:)), #selector(scrollPageDown(_:)): moveByScreen(down: true, extend: false)
        case #selector(pageUpAndModifySelection(_:)): moveByScreen(down: false, extend: true)
        case #selector(pageDownAndModifySelection(_:)): moveByScreen(down: true, extend: true)
        case #selector(insertNewline(_:)):
            // ⇧Return 은 문단을 나누지 않고 줄만 바꾼다.
            if keyEvent?.modifierFlags.contains(.shift) == true {
                editor.insertText("\n")
            } else {
                editor.perform(.splitParagraph)
            }
        case #selector(insertLineBreak(_:)): editor.insertText("\n")
        case #selector(insertTab(_:)): editor.tabKey(forward: true)
        case #selector(insertBacktab(_:)): editor.tabKey(forward: false)
        // ⌥Tab: 표 안에서도 탭 문자를 넣는다.
        case #selector(insertTabIgnoringFieldEditor(_:)): editor.insertText("\t")
        case #selector(cancelOperation(_:)): editor.cancelCellBlock()
        case #selector(centerSelectionInVisibleArea(_:)): centerCaret()
        default: break
        }
    }

    /// 편집 명령 하나로 옮겨지는 macOS 의 표준 키 동작.
    private static let commands: [Selector: EditCommand] = [
        #selector(moveLeft(_:)): .moveLeft(extend: false),
        #selector(moveBackward(_:)): .moveLeft(extend: false),
        #selector(moveRight(_:)): .moveRight(extend: false),
        #selector(moveForward(_:)): .moveRight(extend: false),
        #selector(moveUp(_:)): .moveUp(extend: false),
        #selector(moveDown(_:)): .moveDown(extend: false),
        #selector(moveLeftAndModifySelection(_:)): .moveLeft(extend: true),
        #selector(moveBackwardAndModifySelection(_:)): .moveLeft(extend: true),
        #selector(moveRightAndModifySelection(_:)): .moveRight(extend: true),
        #selector(moveForwardAndModifySelection(_:)): .moveRight(extend: true),
        #selector(moveUpAndModifySelection(_:)): .moveUp(extend: true),
        #selector(moveDownAndModifySelection(_:)): .moveDown(extend: true),
        #selector(moveWordLeft(_:)): .wordLeft(extend: false),
        #selector(moveWordBackward(_:)): .wordLeft(extend: false),
        #selector(moveWordRight(_:)): .wordRight(extend: false),
        #selector(moveWordForward(_:)): .wordRight(extend: false),
        #selector(moveWordLeftAndModifySelection(_:)): .wordLeft(extend: true),
        #selector(moveWordBackwardAndModifySelection(_:)): .wordLeft(extend: true),
        #selector(moveWordRightAndModifySelection(_:)): .wordRight(extend: true),
        #selector(moveWordForwardAndModifySelection(_:)): .wordRight(extend: true),
        #selector(moveToBeginningOfLine(_:)): .lineStart(extend: false),
        #selector(moveToLeftEndOfLine(_:)): .lineStart(extend: false),
        #selector(moveToEndOfLine(_:)): .lineEnd(extend: false),
        #selector(moveToRightEndOfLine(_:)): .lineEnd(extend: false),
        #selector(moveToBeginningOfLineAndModifySelection(_:)): .lineStart(extend: true),
        #selector(moveToLeftEndOfLineAndModifySelection(_:)): .lineStart(extend: true),
        #selector(moveToEndOfLineAndModifySelection(_:)): .lineEnd(extend: true),
        #selector(moveToRightEndOfLineAndModifySelection(_:)): .lineEnd(extend: true),
        #selector(moveToBeginningOfParagraph(_:)): .paragraphStart(extend: false),
        #selector(moveToEndOfParagraph(_:)): .paragraphEnd(extend: false),
        #selector(moveToBeginningOfParagraphAndModifySelection(_:)): .paragraphStart(extend: true),
        #selector(moveToEndOfParagraphAndModifySelection(_:)): .paragraphEnd(extend: true),
        #selector(moveToBeginningOfDocument(_:)): .documentStart(extend: false),
        #selector(scrollToBeginningOfDocument(_:)): .documentStart(extend: false),
        #selector(moveToEndOfDocument(_:)): .documentEnd(extend: false),
        #selector(scrollToEndOfDocument(_:)): .documentEnd(extend: false),
        #selector(moveToBeginningOfDocumentAndModifySelection(_:)): .documentStart(extend: true),
        #selector(moveToEndOfDocumentAndModifySelection(_:)): .documentEnd(extend: true),
        #selector(deleteBackward(_:)): .deleteBackward,
        #selector(deleteBackwardByDecomposingPreviousCharacter(_:)): .deleteBackward,
        #selector(deleteForward(_:)): .deleteForward,
        #selector(deleteWordBackward(_:)): .deleteWordBackward,
        #selector(deleteWordForward(_:)): .deleteWordForward,
        #selector(deleteToBeginningOfLine(_:)): .deleteToLineStart,
        #selector(deleteToBeginningOfParagraph(_:)): .deleteToLineStart,
        #selector(deleteToEndOfLine(_:)): .deleteToLineEnd,
        #selector(deleteToEndOfParagraph(_:)): .deleteToParagraphEnd,
        #selector(insertNewlineIgnoringFieldEditor(_:)): .splitParagraph,
        #selector(insertParagraphSeparator(_:)): .splitParagraph,
    ]

    /// 커서를 화면 하나만큼 위아래로 옮기고 화면도 함께 넘긴다.
    private func moveByScreen(down: Bool, extend: Bool) {
        let visible = visibleRect
        let distance = visible.height * (down ? 0.9 : -0.9)
        let caret = caretRectInView() ?? CGRect(x: visible.midX, y: visible.midY, width: 1, height: 0)
        scroll(NSPoint(x: visible.minX, y: min(max(visible.minY + distance, 0), max(bounds.height - visible.height, 0))))
        guard let location = pageLocation(for: CGPoint(x: caret.midX, y: caret.midY + distance)) else { return }
        // 여백이나 쪽 사이에 걸리면 가장 가까운 본문 줄로 간다. 머리말·꼬리말은 아직 커서를 둘 수 없다.
        var point = location.point
        let height = pageFrames[location.page].height
        let metrics = editor.pageMetrics(location.page)
        let top = (metrics?.bodyTop ?? height * 0.12) + 4
        let bottom = (metrics?.bodyBottom ?? height * 0.88) - 4
        point.y = min(max(point.y, top), max(bottom, top))
        editor.click(page: location.page, at: point, extend: extend)
    }

    private func centerCaret() {
        guard let caret = caretRectInView() else { return }
        let visible = visibleRect
        let y = min(max(caret.midY - visible.height / 2, 0), max(bounds.height - visible.height, 0))
        scroll(NSPoint(x: visible.minX, y: y))
    }

    @objc func copy(_ sender: Any?) { editor.copy() }
    @objc func cut(_ sender: Any?) { editor.cut() }
    @objc func paste(_ sender: Any?) { editor.paste() }
    @objc func pasteAsPlainText(_ sender: Any?) { editor.pastePlain() }
    override func selectAll(_ sender: Any?) { editor.perform(.selectAll) }

    // MARK: - NSTextInputClient (한글 입력기)

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        let isComposing = hasMarkedText()
        markedText = ""
        guard !text.isEmpty else { return }
        // 조합한 글자나 지금 선택이 아닌 곳을 바꾸라면(한자 변환, 악센트 고르기) 그 글자를 바꾼다.
        if !isComposing, replacementRange != inputText.selection,
           let target = inputText.documentSelection(replacementRange)
        {
            inputText.replace(replacementRange, with: text)
            editor.replaceText(in: target, with: text)
            return
        }
        inputText.replace(inputText.selection, with: text)
        editor.insertText(text)
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        if !hasMarkedText() { markedStart = inputText.selection.location }
        markedText = text
        markedSelection = selectedRange
        editor.setMarkedText(text)
    }

    func unmarkText() {
        markedText = ""
        editor.unmarkText()
    }

    /// 조합하던 글자를 확정하고 입력기에도 끝났다고 알린다 (다른 곳을 누르거나 메뉴 명령을 쓸 때).
    /// 알리지 않으면 입력기가 그 글자를 새 커서 자리에 한 번 더 넣는다.
    func finishComposition() {
        guard hasMarkedText() else { return }
        unmarkText()
        inputContext?.discardMarkedText()
    }

    func selectedRange() -> NSRange {
        guard hasMarkedText() else { return inputText.selection }
        return NSRange(location: markedStart + markedSelection.location, length: markedSelection.length)
    }

    func markedRange() -> NSRange {
        hasMarkedText() ? NSRange(location: markedStart, length: (markedText as NSString).length)
            : NSRange(location: NSNotFound, length: 0)
    }

    func hasMarkedText() -> Bool {
        !markedText.isEmpty
    }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        guard let (text, range) = inputText.substring(range) else { return nil }
        actualRange?.pointee = range
        return NSAttributedString(string: text)
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] {
        []
    }

    /// 입력기 후보 창을 커서 옆에 띄우기 위한 화면 좌표.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let window else { return .zero }
        let rect = caretRectInView() ?? CGRect(x: visibleRect.midX, y: visibleRect.midY, width: 1, height: 16)
        return window.convertToScreen(convert(rect, to: nil))
    }

    func characterIndex(for point: NSPoint) -> Int {
        0
    }
}
