import AppKit
import os
import Observation
import SwiftUI

/// 문서 창 하나의 편집기 상태 (메인 스레드).
///
/// 엔진 호출은 모두 `EngineThread` 로 보내고, 결과만 받아서 화면 상태를 고친다.
/// 엔진이 바쁜 동안 들어온 입력은 합쳐서(타자는 이어 붙이고, 한글 조합은 마지막 상태만) 한 번에 보낸다.
@Observable
final class DocumentEditor {
    private static let logger = Logger(subsystem: "com.lantern111.ssgi", category: "editor")
    enum Status: Equatable {
        case loading
        case ready
        case failed(String)
    }

    private(set) var status: Status = .loading
    private(set) var pageSizes: [CGSize] = []
    private(set) var revision: UInt64 = 0
    private(set) var selection: TextSelection?
    private(set) var caret: CaretRect?
    private(set) var selectionRects: [SelectionRect] = []
    private(set) var isComposing = false
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// 커서·선택 위치의 서식 (서식 도구 모음 표시용).
    private(set) var formatState: FormatState?
    /// 잠깐 보여줄 안내 (예: 글자를 먼저 선택하세요).
    private(set) var notice: EditorNotice?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    /// 문서 전체를 고치는 명령이 정말 끝났을 때 보여줄 안내. 실패하면 버린다.
    @ObservationIgnored private var noticeAfterEdit: String?

    /// 커서가 든 표: 셀 배치와 자리, 고른 셀 블록. 표 밖이거나 표 안의 표면 nil.
    private(set) var table: TableState?

    /// 글자나 셀 블록을 골랐는지 (복사·글자 모양을 쓸 수 있는지).
    var hasSelection: Bool { table?.block != nil || (selection.map { !$0.isCollapsed } ?? false) }

    // MARK: 찾기 상태

    var isFindBarVisible = false
    var isReplaceVisible = false
    var findText = "" {
        didSet { if findText != oldValue { scheduleSearch() } }
    }
    var replaceText = ""
    var findCaseSensitive = false {
        didSet { if findCaseSensitive != oldValue { scheduleSearch() } }
    }
    /// 찾기 칸에 초점을 다시 줄 때 올린다.
    private(set) var findFocusRequest = 0
    private(set) var findMatches: [SearchMatch] = []
    private(set) var findHighlights: [[SelectionRect]] = []
    /// 표·글상자 안을 포함한 전체 결과 수.
    private(set) var findTotal = 0
    private(set) var currentMatchIndex: Int?
    private(set) var isSearching = false
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var advanceAfterSearch = false
    /// 엔진이 편집을 처리하는 중 (느린 문서에서 툴바에 표시).
    private(set) var isBusy = false
    private(set) var isExporting = false

    // MARK: 보기 상태

    /// 화면이 알려 주는 현재 배율과 맞춤 상태 (툴바·상태 표시줄 표시용).
    var zoomPercent = 100
    var zoomMode: ZoomMode = .custom

    var zoomLabel: String {
        switch zoomMode {
        case .custom: "\(zoomPercent)%"
        case .fitWidth: "폭 맞춤"
        case .fitPage: "쪽 맞춤"
        }
    }

    /// 쪽 모양 (한 쪽·두 쪽·세 쪽).
    var pageArrangement: PageArrangement = .one {
        didSet { if pageArrangement != oldValue { canvas?.pageArrangementDidChange() } }
    }
    var isRulerVisible = ViewDefaults.ruler {
        didSet {
            ViewDefaults.ruler = isRulerVisible
            canvas?.rulerVisibilityDidChange()
        }
    }
    var isGridVisible = ViewDefaults.grid {
        didSet {
            ViewDefaults.grid = isGridVisible
            canvas?.needsDisplay = true
        }
    }
    /// 조판 부호·문단 부호·투명 선 표시.
    var screenMarks = ViewDefaults.marks {
        didSet {
            guard screenMarks != oldValue else { return }
            ViewDefaults.marks = screenMarks
            applyScreenMarks()
        }
    }

    var displayName = "문서"

    @ObservationIgnored weak var canvas: PagesView?
    @ObservationIgnored weak var undoManager: UndoManager?
    /// 복사·붙이기에 쓰는 클립보드. 시험에서만 다른 것으로 바꾼다.
    @ObservationIgnored var pasteboard = NSPasteboard.general

    @ObservationIgnored private var editing: EditingSession?
    @ObservationIgnored private var pending: [EditIntent] = []
    @ObservationIgnored private var isPumping = false
    @ObservationIgnored private var appliedSequence = 0

    @ObservationIgnored private var renderCache: [Int: RenderedPage] = [:]
    @ObservationIgnored private var rendersInFlight: Set<Int> = []
    @ObservationIgnored private var failedRenders: [Int: UInt64] = [:]
    /// 문서는 그대로인데 화면 표시만 바뀔 때 올린다. 렌더링이 최신인지 리비전과 함께 본다.
    @ObservationIgnored private var renderGeneration = 0
    @ObservationIgnored private var pageMetricsCache: [Int: PageMetrics] = [:]
    @ObservationIgnored private var pageMetricsInFlight: Set<Int> = []

    struct RenderedPage {
        let image: CGImage
        let scale: CGFloat
        let revision: UInt64
        let generation: Int
    }

    var isReady: Bool { status == .ready }

    // MARK: - 열기·닫기

    func open(data: Data) async {
        do {
            guard let engine = EngineRegistry.current else { throw EngineError.engineUnavailable }
            let marks = screenMarks
            let (editing, sizes) = try await EngineThread.shared.run {
                let session = try EditingSession(engine: engine, data: data)
                if marks != ScreenMarks() { _ = try? session.setScreenMarks(marks) }
                return (session, try session.pageSizes())
            }
            self.editing = editing
            revision = editing.revision
            pageSizes = sizes
            status = .ready
            loadStyles()
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func close() {
        guard let editing else { return }
        self.editing = nil
        EngineThread.shared.enqueue { editing.close() }
    }

    // MARK: - 렌더링

    func cachedPage(_ index: Int) -> RenderedPage? {
        renderCache[index]
    }

    /// 화면에 필요한 해상도의 최신 렌더링이 없으면 엔진에 요청한다.
    func ensureRender(page: Int, scale: CGFloat) {
        let generation = renderGeneration
        if let cached = renderCache[page], cached.revision == revision, cached.generation == generation,
           abs(cached.scale - scale) < 0.01
        {
            return
        }
        guard let editing, !rendersInFlight.contains(page), failedRenders[page] != revision else { return }
        rendersInFlight.insert(page)
        Task {
            defer { rendersInFlight.remove(page) }
            do {
                let result = try await EngineThread.shared.run { try editing.render(page: page, scale: scale) }
                renderCache[page] = RenderedPage(
                    image: result.image, scale: scale, revision: result.revision, generation: generation
                )
                canvas?.pageDidRender(page)
            } catch {
                failedRenders[page] = revision
            }
        }
    }

    /// 쪽 여백 정보. 아직 없으면 엔진에 요청하고, 오면 눈금자를 다시 그린다.
    func pageMetrics(_ page: Int) -> PageMetrics? {
        if let cached = pageMetricsCache[page] { return cached }
        guard let editing, pageSizes.indices.contains(page), !pageMetricsInFlight.contains(page) else { return nil }
        pageMetricsInFlight.insert(page)
        Task {
            defer { pageMetricsInFlight.remove(page) }
            if let metrics = try? await EngineThread.shared.run({ try editing.pageMetrics(page) }) {
                pageMetricsCache[page] = metrics
                canvas?.rulersNeedDisplay()
            }
        }
        return nil
    }

    private func applyScreenMarks() {
        guard let editing else { return }
        let marks = screenMarks
        Task {
            guard let snapshot = try? await EngineThread.shared.run({ try editing.setScreenMarks(marks) })
            else { return }
            // 엔진이 표시를 바꾼 뒤에 올려야, 그 전에 요청한 렌더링이 새 것으로 남지 않는다.
            renderGeneration += 1
            apply(snapshot, for: nil)
            canvas?.needsDisplay = true
        }
    }

    /// 화면에서 먼 페이지의 렌더링을 버려 메모리를 아낀다.
    func evictRenders(keeping range: ClosedRange<Int>) {
        for page in renderCache.keys where !range.contains(page) {
            renderCache[page] = nil
        }
    }

    // MARK: - 편집 의도

    func click(page: Int, at point: CGPoint, extend: Bool) {
        enqueue(.click(page: page, x: point.x, y: point.y, extend: extend))
    }

    /// 두 번 누르면 낱말, 세 번 누르면 문단을 고른다.
    func select(_ unit: SelectionUnit, page: Int, at point: CGPoint) {
        enqueue(.clickUnit(page: page, x: point.x, y: point.y, unit: unit))
    }

    /// 커서를 옮기고 상태가 반영될 때까지 기다린다 (오른쪽 클릭 메뉴를 만들기 직전).
    /// 앞선 편집이 아직 처리되는 중이면 순서를 지켜 뒤에 붙인다.
    func clickAndWait(page: Int, at point: CGPoint) {
        guard isReady, let editing, !isPumping, pending.isEmpty, !isComposing else {
            click(page: page, at: point, extend: false)
            return
        }
        let intent = EditIntent.click(page: page, x: point.x, y: point.y, extend: false)
        if let snapshot = try? EngineThread.shared.sync({ try editing.perform(intent) }) {
            apply(snapshot, for: intent)
        }
    }

    func drag(page: Int, to point: CGPoint) {
        enqueue(.drag(page: page, x: point.x, y: point.y))
    }

    func insertText(_ text: String) { enqueue(.insert(text)) }

    /// 이미 넣은 글자를 바꾼다 (입력기의 한자 변환, 길게 눌러 악센트 고르기).
    func replaceText(in range: TextSelection, with text: String) {
        enqueue(.select(range))
        enqueue(.insert(text))
    }

    func setMarkedText(_ text: String) { enqueue(.mark(text)) }
    func unmarkText() { enqueue(.unmark) }
    func perform(_ command: EditCommand) {
        if command == .deleteBackward, isAutoListFresh, pending.isEmpty, !isComposing {
            // 방금 저절로 목록이 되었으면 친 글자로 되돌린다.
            isAutoListFresh = false
            undoManager?.undo()
            return
        }
        enqueue(.command(command))
    }
    func copy() { enqueue(.copy) }
    func cut() { enqueue(.cut) }

    /// 붙이기: 이 앱에서 복사한 것이면 개체까지 그대로, 서식(HTML)이 있으면 서식을 살려서, 없으면 글자만 붙인다.
    func paste() {
        let plain = pasteboard.string(forType: .string) ?? ""
        let html = pasteboard.string(forType: .html) ?? ""
        if let fragment = CopiedFragment(pasteboard) {
            enqueue(.pasteFragment(id: fragment.id, html: html, plain: plain))
            return
        }
        let isNestedTable = selection?.focus.isInTable == true && table == nil
        if !isNestedTable, let rows = TabularText.cells(plain: plain, html: html, isInTable: table != nil) {
            enqueue(.pasteCells(rows))
        } else if !html.isEmpty {
            enqueue(.pasteHtml(html: html, plain: plain))
        } else if !plain.isEmpty {
            enqueue(.paste(plain))
        } else if pasteboard.canReadObject(forClasses: [NSImage.self]) {
            show(notice: "그림은 아직 붙일 수 없어요")
        }
    }

    /// 서식 없이 붙이기 (⌥⇧⌘V): 글자만 붙인다.
    func pastePlain() {
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return }
        enqueue(.paste(text))
    }

    var canPaste: Bool {
        CopiedFragment(pasteboard) != nil || pasteboard.availableType(from: [.string, .html]) != nil
    }

    // MARK: 모양 복사

    /// 복사해 둔 글자·문단 모양 (모양 복사 ⌥⌘C).
    private(set) var copiedShape: CopiedShape?
    /// 서식 붓: 켜 두면 다음에 드래그로 고른 글자에 모양을 칠한다.
    private(set) var isPaintingFormat = false

    struct CopiedShape: Equatable {
        var char: CharFormat
        var para: ParaFormat
    }

    func copyShape() {
        guard let state = formatState else {
            show(notice: "모양을 가져올 글자를 먼저 누르세요")
            return
        }
        copiedShape = CopiedShape(char: state.char, para: state.para)
        show(notice: "모양을 복사했어요", beep: false)
    }

    func pasteShape() {
        guard let style = copiedShape else {
            show(notice: "먼저 모양을 복사하세요 (⌥⌘C)")
            return
        }
        enqueue(.pasteShape(char: style.char, para: style.para))
    }

    /// 서식 붓 켜기·끄기. 켜면 지금 모양을 복사하고, 다음 드래그가 끝날 때 칠한다.
    func toggleFormatPainter() {
        if isPaintingFormat {
            isPaintingFormat = false
            return
        }
        copyShape()
        guard copiedShape != nil else { return }
        isPaintingFormat = true
        show(notice: "모양을 입힐 글자를 드래그하세요", beep: false)
    }

    /// 드래그가 끝났을 때 서식 붓이 켜져 있으면 칠하고 끈다.
    func finishPaintingIfNeeded() {
        guard isPaintingFormat else { return }
        isPaintingFormat = false
        pasteShape()
    }

    // MARK: 조판 부호 지우기

    var isLayoutCodesPresented = false
    /// 지금 문서 본문에 든 조판 부호 (갈래별 개수).
    private(set) var layoutCodeCounts: [LayoutCodeCount] = []
    private(set) var isLoadingLayoutCodes = false

    /// 조판 부호 지우기 창을 열고 문서에 든 조판 부호를 센다.
    func showLayoutCodes() {
        guard isReady, let editing else { return }
        layoutCodeCounts = []
        isLoadingLayoutCodes = true
        isLayoutCodesPresented = true
        Task {
            let counts = (try? await EngineThread.shared.run { try editing.layoutCodeSummary() }) ?? []
            layoutCodeCounts = counts
            isLoadingLayoutCodes = false
        }
    }

    func deleteLayoutCodes(_ kinds: Set<String>) {
        let total = layoutCodeCounts.filter { kinds.contains($0.kind) }.reduce(0) { $0 + $1.count }
        isLayoutCodesPresented = false
        guard total > 0 else { return }
        noticeAfterEdit = "조판 부호 \(total)개를 지웠어요"
        enqueue(.deleteLayoutCodes(kinds.sorted()))
    }

    // MARK: 표

    var isTablePickerPresented = false
    var isSplitCellsPresented = false
    /// 테두리 창에서 마지막으로 고른 선. 창을 닫았다 열어도 남는다.
    var borderLine = TableBorderLine()
    /// 표 안에 커서가 있을 때 옆에 뜨는 도구 막대.
    var isTableToolbarVisible = ViewDefaults.tableToolbar {
        didSet {
            ViewDefaults.tableToolbar = isTableToolbarVisible
            canvas?.tableToolbarNeedsLayout()
            if !isTableToolbarVisible { show(notice: "표 메뉴에서 다시 켤 수 있어요", beep: false) }
        }
    }

    func insertTable(rows: Int, cols: Int) {
        enqueue(.table(.insert(rows: rows, cols: cols, texts: [])))
        canvas?.focusDocument()
    }

    /// 표 명령을 실행한다. 대상은 고른 셀 블록, 없으면 커서가 든 셀이다.
    func table(_ action: TableAction) {
        enqueue(.table(action))
        canvas?.focusDocument()
    }

    /// 셀 블록 (F5): 커서가 든 셀을 고르고, 한 번 더 누르면 표 전체를 고른다.
    func extendCellBlock() { enqueue(.cellBlock(.extend)) }
    func selectWholeTable() { enqueue(.cellBlock(.whole)) }

    /// Esc: 고른 셀 블록을 푼다.
    func cancelCellBlock() {
        if table?.block != nil { enqueue(.cellBlock(.clear)) }
    }

    /// Tab: 표에서는 다음 셀(⇧Tab 은 앞 셀)로 가고, 목록의 첫머리에서는 수준을 바꾼다. 그 밖에는 탭 문자를 넣는다.
    func tabKey(forward: Bool) { enqueue(.tab(forward: forward)) }

    // MARK: 쪽 이동

    /// 화면 가운데에 보이는 쪽 (0부터).
    var visiblePage = 0
    var isGoToPagePresented = false

    func goToPage(_ number: Int) {
        guard !pageSizes.isEmpty else { return }
        let index = min(max(number - 1, 0), pageSizes.count - 1)
        canvas?.scrollToPage(index)
        canvas?.focusDocument()
    }

    private func enqueue(_ intent: EditIntent) {
        guard isReady else { return }
        isAutoListFresh = false
        // 안내에 붙은 단추는 방금 한 일에 대한 것이라, 다른 일을 시작하면 거둔다.
        if notice?.choice != nil { notice = nil }
        switch intent {
        case .insert, .mark, .unmark: break
        default: canvas?.finishComposition()
        }
        switch intent {
        case let .insert(text):
            // 확정된 글자가 오면 그 전의 조합 상태는 보낼 필요가 없다.
            while case .mark? = pending.last { pending.removeLast() }
            // 빈칸은 "1. " 이 목록이 되는 때라서 따로 보낸다.
            if case let .insert(previous)? = pending.last, text != " ", previous != " " {
                pending[pending.count - 1] = .insert(previous + text)
            } else {
                pending.append(intent)
            }
        case .mark:
            if case .mark? = pending.last {
                pending[pending.count - 1] = intent
            } else {
                pending.append(intent)
            }
        case .drag:
            if case .drag? = pending.last {
                pending[pending.count - 1] = intent
            } else {
                pending.append(intent)
            }
        case .table(.fill):
            // 색 고르기 창에서 끄는 동안 연달아 오는 색은 마지막 것만 쓴다.
            if case .table(.fill)? = pending.last {
                pending[pending.count - 1] = intent
            } else {
                pending.append(intent)
            }
        case let .charFormat(change):
            // 막대를 끌거나 색을 고를 때처럼 같은 항목이 연달아 오면 마지막 값만 보낸다.
            if case let .charFormat(previous)? = pending.last, previous.keys == change.keys, !change.isRelative {
                pending[pending.count - 1] = intent
            } else {
                pending.append(intent)
            }
        case let .paraFormat(change):
            if case let .paraFormat(previous)? = pending.last, previous.keys == change.keys, !change.isRelative {
                pending[pending.count - 1] = intent
            } else {
                pending.append(intent)
            }
        case let .list(change):
            if case let .list(previous)? = pending.last, !change.adjustedKeys.isEmpty,
               previous.adjustedKeys == change.adjustedKeys
            {
                pending[pending.count - 1] = intent
            } else {
                pending.append(intent)
            }
        case let .style(change):
            if case let .style(previous)? = pending.last, !change.adjustedKeys.isEmpty,
               previous.adjustedKeys == change.adjustedKeys
            {
                pending[pending.count - 1] = intent
            } else {
                pending.append(intent)
            }
        default:
            pending.append(intent)
        }
        pump()
    }

    /// 보낸 편집을 엔진이 모두 따라왔는지.
    var isSettled: Bool { pending.isEmpty && !isPumping }

    private func pump() {
        guard !isPumping, let editing else { return }
        isPumping = true
        Task {
            // 짧은 편집에는 진행 표시를 띄우지 않는다.
            let busyTimer = Task {
                try await Task.sleep(for: .milliseconds(250))
                isBusy = true
            }
            while !pending.isEmpty {
                let intent = pending.removeFirst()
                do {
                    let snapshot = try await EngineThread.shared.run { try editing.perform(intent) }
                    apply(snapshot, for: intent)
                    if let notice = snapshot.notice { show(notice: notice, beep: false) }
                    if intent.isDocumentWide, let message = noticeAfterEdit {
                        noticeAfterEdit = nil
                        show(notice: EditorNotice(message), beep: false)
                    }
                    if let auto = snapshot.autoList, isAutoListEnabled {
                        // 그 뒤에 친 글자가 벌써 기다리고 있어도 목록으로 바꾸는 것이 먼저다. 벌써 지우고 있으면 그만둔다.
                        if case .command(.deleteBackward)? = pending.first {} else { pending.insert(.autoList(auto), at: 0) }
                    }
                } catch {
                    if intent.isDocumentWide { noticeAfterEdit = nil }
                    await recover(editing, after: error, in: intent)
                }
            }
            busyTimer.cancel()
            isBusy = false
            isPumping = false
            openField.settle()
        }
    }

    /// 리비전이 어긋나는 등 편집이 실패하면 엔진 상태를 다시 읽어 맞춘다.
    /// 엔진이 아직 못 하는 편집이면 이유를 짧게 알려 준다.
    private func recover(_ editing: EditingSession, after error: Error, in intent: EditIntent? = nil) async {
        // 입력한 글자가 시스템 기록에 남지 않게 편집 종류 이름만 남긴다.
        let kind = intent.map { String(String(describing: $0).prefix { $0 != "(" }) } ?? "-"
        Self.logger.error("편집 실패 \(kind, privacy: .public): \(String(describing: error), privacy: .public)")
        if let notice = error as? EditNotice {
            show(notice: EditorNotice(notice.message))
        } else if let message = (error as? RhwpError)?.userNotice {
            show(notice: EditorNotice(message))
        } else {
            NSSound.beep()
        }
        if let snapshot = try? await EngineThread.shared.run({ try editing.resync() }) {
            apply(snapshot, for: nil)
        }
    }

    private func apply(_ snapshot: EditSnapshot, for intent: EditIntent?) {
        guard snapshot.sequence > appliedSequence else { return }
        appliedSequence = snapshot.sequence

        revision = snapshot.revision
        selection = snapshot.selection
        caret = snapshot.caret
        selectionRects = snapshot.selectionRects
        isComposing = snapshot.isComposing
        canUndo = snapshot.canUndo
        canRedo = snapshot.canRedo
        if let format = snapshot.formatState {
            formatState = format
        }
        if let table = formatState?.style.table, table != styleSheet?.table || snapshot.documentChanged && isShowingStyles {
            loadStyles()
        }
        if table != snapshot.table {
            table = snapshot.table
        }
        // 아직 처리하지 않은 입력이 있으면 입력기는 그것까지 넣은 글로 알고 있다.
        if pending.isEmpty { canvas?.inputText = snapshot.inputText }

        if let sizes = snapshot.pageSizes {
            pageSizes = sizes
            pageMetricsCache.removeAll()
            renderCache = renderCache.filter { $0.key < sizes.count }
            canvas?.layoutPages()
        }
        if snapshot.documentChanged {
            failedRenders.removeAll()
            canvas?.documentContentDidChange()
            if isFindBarVisible, !findText.isEmpty {
                scheduleSearch(delay: .milliseconds(50))
            }
        }
        if let intent, intent.isUndoable || snapshot.undoName != nil, snapshot.historyEntries > 0 {
            if case .autoList = intent { splitUndoGroup() }
            // ⌘Z 한 번이 이 편집으로 쌓인 엔진 기록을 모두 되돌린다 (모양 붙이기 = 글자 + 문단).
            registerUndo(actionName: snapshot.undoName ?? intent.undoActionName, steps: snapshot.historyEntries)
        }
        if case .autoList? = intent { isAutoListFresh = snapshot.historyEntries > 0 }
        if let content = snapshot.clipboard {
            pasteboard.clearContents()
            pasteboard.setString(content.plain, forType: .string)
            if let html = content.html, !html.isEmpty {
                pasteboard.setString(html, forType: .html)
            }
            if let id = content.fragment { CopiedFragment(id: id).write(to: pasteboard) }
        }
        canvas?.selectionDidChange(scrollToCaret: intent.map(Self.scrollsToCaret) ?? false)
    }

    nonisolated private static func scrollsToCaret(_ intent: EditIntent) -> Bool {
        switch intent {
        case .click, .clickUnit, .drag, .copy, .cellBlock: false
        default: true
        }
    }

    // MARK: - 실행 취소

    /// 엔진의 실행 취소 기록을 macOS 실행 취소(⌘Z)와 연결한다.
    /// 등록되면 문서가 '수정됨'으로 표시되어 저장 확인도 뜬다.
    private func registerUndo(actionName: String, steps: Int, isRedo: Bool = false) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated {
                for _ in 0..<steps {
                    editor.enqueue(isRedo ? .redo : .undo)
                }
                editor.registerUndo(actionName: actionName, steps: steps, isRedo: !isRedo)
            }
        }
        undoManager.setActionName(actionName)
    }

    /// 앞의 일과 따로 되돌아가게 한다. 한 이벤트 안에서 등록한 것은 한 묶음이 되기 때문이다.
    private func splitUndoGroup() {
        guard let undoManager, undoManager.groupsByEvent, undoManager.groupingLevel == 1 else { return }
        undoManager.endUndoGrouping()
        // 이벤트가 끝나면 저절로 닫힌다.
        undoManager.beginUndoGrouping()
    }

    // MARK: - 서식

    /// 창 오른쪽의 모양 판.
    var isShapePanelVisible = false
    var shapeTab = ShapeTab.char

    /// 도구 모음과 모양 판에서 값을 치고 있는 칸.
    @ObservationIgnored let openField = OpenField()

    /// 모양 판을 연다. 이미 그 쪽이 보이면 닫는다.
    func showShapePanel(_ tab: ShapeTab) {
        isShapePanelVisible = !(isShapePanelVisible && shapeTab == tab)
        shapeTab = tab
    }

    func openShapePanel(_ tab: ShapeTab) {
        isShapePanelVisible = true
        shapeTab = tab
    }

    /// 고른 글자의 모양을 바꾼다. 커서만 있으면 다음에 칠 글자의 모양을 바꿔 둔다.
    func format(_ change: CharFormat) { format(with: .charFormat(change)) }
    /// 고른 문단, 또는 커서가 든 문단의 모양을 바꾼다.
    func format(_ change: ParaFormat) { format(with: .paraFormat(change)) }

    private func format(with intent: EditIntent) {
        guard selection != nil else {
            show(notice: "모양을 바꿀 곳을 먼저 누르세요")
            return
        }
        enqueue(intent)
    }

    /// 켜고 끄는 글자 모양을 뒤집는다. 고른 글자에 섞여 있으면 모두 켠다.
    func toggle(_ item: WritableKeyPath<CharFormat, Bool?>) {
        var change = CharFormat()
        change[keyPath: item] = !(formatState?.char[keyPath: item] ?? false)
        format(change)
    }

    func setFontSize(_ points: Double) { format(CharFormat(fontSize: Length(min(max(points, 1), 4096)))) }

    private func show(notice new: EditorNotice, beep: Bool = true) {
        if beep { NSSound.beep() }
        notice = new
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(new.choice == nil ? 2.5 : 8))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }

    // MARK: - 목록

    /// 문단 첫머리에 "1. " 이나 "- " 를 치면 목록으로 바꾼다.
    var isAutoListEnabled = ListDefaults.isAutomatic {
        didSet { ListDefaults.isAutomatic = isAutoListEnabled }
    }

    /// 방금 "1. " 같은 글이 저절로 목록이 되었다. 바로 ⌫ 를 누르면 친 글자로 되돌린다.
    @ObservationIgnored private var isAutoListFresh = false

    /// 글머리표·번호 명령. 고른 문단들에, 커서만 있으면 그 문단에 실행한다.
    func list(_ action: ListAction) { format(with: .list(action)) }

    /// 글머리표를 붙이거나 뗀다. 붙일 때는 마지막에 고른 것을 쓴다.
    func toggleBullets() {
        let isOn = formatState?.list.kind == .bullet && formatState?.list.checked == nil
        list(isOn ? .clear : .bullet(ListDefaults.bullet))
    }

    func toggleNumbers() {
        list(formatState?.list.isNumbered == true ? .clear : .number(ListDefaults.numbers.levels))
    }

    func toggleToDo() {
        list(formatState?.list.checked != nil ? .clear : .bullet(BulletChoice.toDo))
    }

    func chooseBullet(_ character: String) {
        if character != BulletChoice.toDo { ListDefaults.bullet = character }
        list(.bullet(character))
    }

    /// 번호 모양을 고른다. 아래 수준의 문단에서는 고른 모양이 그 수준에 오게 한다.
    func chooseNumbers(_ preset: NumberPreset) {
        ListDefaults.numbers = preset
        let state = formatState?.list ?? ListState()
        let current = state.isNumbered ? state.levels ?? [] : []
        list(.number(preset.levels.shifted(to: current.isEmpty ? 0 : state.level ?? 0, keeping: current)))
    }

    /// 안내에 붙은 단추를 눌렀다.
    func take(_ choice: EditorNotice.Choice) {
        notice = nil
        if choice.replacesLast { undoManager?.undo() }
        switch choice.action {
        case let .list(action): list(action)
        case let .style(action): style(action)
        }
        canvas?.focusDocument()
    }

    // MARK: - 스타일

    /// 문서의 스타일들. 목록이 달라질 때마다, 그리고 스타일 목록이 화면에 있으면 문서를 고칠 때마다 다시 읽는다.
    private(set) var styleSheet: StyleSheet?
    /// 쓰는 문단 수까지 보이는 화면(고르는 창이나 모양 판의 스타일 쪽)이 떠 있는지.
    @ObservationIgnored var isShowingStyles = false {
        didSet { if isShowingStyles { loadStyles() } }
    }
    /// 모양 판에서 고치고 있는 스타일.
    var editedStyle: Int?
    var isStyleTabVisible: Bool { isShapePanelVisible && shapeTab == .style }
    @ObservationIgnored private var stylesTask: Task<Void, Never>?
    @ObservationIgnored private var needsStyles = false

    func style(_ action: StyleAction) { format(with: .style(action)) }

    /// 스타일을 모양 판에서 고친다.
    func editStyle(_ id: Int) {
        editedStyle = id
        openShapePanel(.style)
    }

    private func loadStyles() {
        guard let editing else { return }
        guard stylesTask == nil else {
            needsStyles = true
            return
        }
        stylesTask = Task {
            let sheet = try? await EngineThread.shared.run { try editing.styleSheet() }
            stylesTask = nil
            if let sheet { styleSheet = sheet }
            if let edited = editedStyle, styleSheet?[edited] == nil { editedStyle = nil }
            // 읽는 동안 또 바뀌었으면 다시 읽는다.
            if needsStyles {
                needsStyles = false
                loadStyles()
            }
        }
    }

    // MARK: - 찾기·바꾸기

    func showFind(replace: Bool = false) {
        guard isReady else { return }
        isFindBarVisible = true
        if replace { isReplaceVisible = true }
        findFocusRequest += 1
        if !findText.isEmpty { scheduleSearch(delay: .zero) }
    }

    func closeFind() {
        isFindBarVisible = false
        searchTask?.cancel()
        findMatches = []
        findHighlights = []
        findTotal = 0
        currentMatchIndex = nil
        canvas?.documentContentDidChange()
        canvas?.focusDocument()
    }

    func findNext() { moveToMatch(forward: true) }
    func findPrevious() { moveToMatch(forward: false) }

    /// 지금 선택한 결과를 바꾸고 다음 결과로 간다. 결과가 선택돼 있지 않으면 먼저 다음 결과로 간다.
    func replaceCurrent() {
        guard let index = currentMatchIndex, findMatches.indices.contains(index),
              selection == findMatches[index].selection
        else {
            findNext()
            return
        }
        advanceAfterSearch = true
        enqueue(.insert(replaceText))
    }

    func replaceAllMatches() {
        guard !findText.isEmpty, findTotal > 0 else {
            show(notice: "바꿀 내용을 찾지 못했어요")
            return
        }
        noticeAfterEdit = "\(findTotal)개를 바꿨어요"
        enqueue(.replaceAll(text: findText, replacement: replaceText, caseSensitive: findCaseSensitive))
    }

    private func moveToMatch(forward: Bool) {
        guard isReady else { return }
        if !isFindBarVisible || findText.isEmpty {
            showFind()
            return
        }
        guard !findMatches.isEmpty else {
            NSSound.beep()
            return
        }
        let index: Int
        if let current = currentMatchIndex, findMatches.indices.contains(current),
           selection == findMatches[current].selection
        {
            index = forward ? (current + 1) % findMatches.count
                : (current - 1 + findMatches.count) % findMatches.count
        } else {
            index = matchIndex(near: selection, forward: forward)
        }
        select(match: index)
    }

    private func select(match index: Int) {
        currentMatchIndex = index
        enqueue(.select(findMatches[index].selection))
        canvas?.documentContentDidChange()
    }

    /// 선택(커서) 위치에서 앞(또는 뒤)으로 가장 가까운 결과.
    private func matchIndex(near selection: TextSelection?, forward: Bool) -> Int {
        guard let selection else { return forward ? 0 : findMatches.count - 1 }
        func key(_ p: TextPosition) -> (UInt32, UInt32, UInt32) { (p.section, p.paragraph, p.scalarOffset) }
        let caret = key(forward ? selection.focus : selection.anchor)
        if forward {
            return findMatches.firstIndex { key($0.position) >= caret } ?? 0
        }
        return findMatches.lastIndex { key($0.position) < caret } ?? findMatches.count - 1
    }

    private func scheduleSearch(delay: Duration = .milliseconds(150)) {
        searchTask?.cancel()
        guard isFindBarVisible else { return }
        searchTask = Task {
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            await runSearch()
        }
    }

    private func runSearch() async {
        let text = findText
        let caseSensitive = findCaseSensitive
        guard let editing, !text.isEmpty else {
            findMatches = []
            findHighlights = []
            findTotal = 0
            currentMatchIndex = nil
            canvas?.documentContentDidChange()
            return
        }
        isSearching = true
        defer { isSearching = false }
        guard let result = try? await EngineThread.shared.run({
            try editing.find(text, caseSensitive: caseSensitive)
        }), text == findText, caseSensitive == findCaseSensitive else { return }

        findMatches = result.matches
        findHighlights = result.highlights
        findTotal = result.total
        if let selection, let exact = findMatches.firstIndex(where: { $0.selection == selection }) {
            currentMatchIndex = exact
        } else {
            currentMatchIndex = nil
        }
        canvas?.documentContentDidChange()

        // 하나 바꾸기 뒤에는 바꾼 자리 다음 결과로 이어서 간다.
        if advanceAfterSearch {
            advanceAfterSearch = false
            if !findMatches.isEmpty {
                select(match: matchIndex(near: selection, forward: true))
            }
        }
    }

    // MARK: - 저장·내보내기

    /// 저장 직전에 아직 보내지 않은 입력을 모두 반영하고 문서 바이트를 만든다.
    ///
    /// 자동 저장은 이 함수를 백그라운드 스레드에서 부르고, 그동안 메인 스레드는 멈춰서 기다린다(편집도 멈춘다).
    /// 그래서 상태를 읽어도 겹치지 않지만, 여기서 화면을 고치면 앱이 꺼지고 메인 스레드를 기다리면 서로 멈춘다.
    /// 화면 갱신은 저장이 끝나 메인 스레드가 풀린 뒤로 미룬다.
    func saveSnapshot(as format: DocumentFormat) throws -> Data {
        guard let editing else { throw EngineError.notReady }
        let queued = pending
        pending.removeAll()
        var results: [(EditSnapshot, EditIntent)] = []
        for intent in queued {
            if let snapshot = try? EngineThread.shared.sync({ try editing.perform(intent) }) {
                results.append((snapshot, intent))
            }
        }
        if !results.isEmpty {
            DispatchQueue.main.async { [self] in
                for (snapshot, intent) in results { apply(snapshot, for: intent) }
            }
        }
        let prepared = try EngineThread.shared.sync { try editing.prepareSave(as: format) }
        // SwiftUI는 파일을 다 쓴 시점을 알려주지 않아서, 바이트를 받은 즉시 확정한다.
        try EngineThread.shared.sync { try editing.acknowledgeSave(prepared) }
        return prepared.data
    }

    /// 편집 중인 내용으로 임시 PDF 파일을 만든다.
    func makePDF() async throws -> URL {
        guard let editing else { throw EngineError.notReady }
        isExporting = true
        defer { isExporting = false }
        return try await EngineThread.shared.run { try editing.exportPDF() }
    }

    // MARK: - 확대·축소 (화면에 맡긴다)

    func zoomIn() { canvas?.zoom(by: 1.25) }
    func zoomOut() { canvas?.zoom(by: 1 / 1.25) }
    func zoomToActualSize() { canvas?.setZoom(1) }
    func zoomToFitWidth() { canvas?.fitWidth() }
    func zoomToFitPage() { canvas?.fitPage() }
    func setZoom(percent: Int) { canvas?.setZoom(CGFloat(percent) / 100) }
}

extension FocusedValues {
    /// 지금 앞에 있는 문서 창의 편집기 (메뉴 명령에서 쓴다).
    @Entry var documentEditor: DocumentEditor?
}
