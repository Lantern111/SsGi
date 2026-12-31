import CoreGraphics
import Foundation

/// 화면에서 들어온 편집 의도. 엔진 스레드에서 `EditingSession.perform` 으로 처리한다.
nonisolated enum EditIntent: Sendable {
    case click(page: Int, x: Double, y: Double, extend: Bool)
    case drag(page: Int, x: Double, y: Double)
    case insert(String)
    /// 한글 등 입력기 조합 중인 글자 (확정 전).
    case mark(String)
    /// 조합 중인 글자를 그대로 확정.
    case unmark
    case command(EditCommand)
    case undo
    case redo
    case paste(String)
    case copy
    case cut
    case charFormat(CharFormatChange)
    case paraFormat(ParaFormatChange)
    /// 프로그램이 정한 선택 영역 (찾기 결과로 이동 등).
    case select(TextSelection)
    case replaceAll(text: String, replacement: String, caseSensitive: Bool)
    /// 서식을 살려 붙이기. 엔진이 HTML 을 못 받으면 `plain` 으로 붙인다.
    case pasteHtml(html: String, plain: String)
    /// 모양 붙이기: 선택한 글자에 글자 모양을, 걸친 문단에 문단 모양을 적용한다.
    case applyStyle(char: CharFormatChange, para: ParaFormatChange)
    /// 조판 부호 지우기: 고른 갈래를 문서 전체에서 지운다.
    case deleteLayoutCodes([String])
    /// Tab/⇧Tab: 표의 다음·앞 칸 처음으로 커서를 옮긴다.
    case moveToCell(TextPosition)

    /// 엔진이 기록한 편집이 앱의 실행 취소 목록에 들어가야 하는지.
    var isUndoable: Bool {
        switch self {
        case .undo, .redo, .copy, .click, .drag, .select, .moveToCell: false
        default: true
        }
    }

    /// 커서 자리와 상관없이 문서 전체를 고치는 명령인지.
    var isDocumentWide: Bool {
        switch self {
        case .replaceAll, .deleteLayoutCodes: true
        default: false
        }
    }

    /// 실행 취소 메뉴에 보일 이름.
    var undoActionName: String {
        switch self {
        case .charFormat: "글자 모양"
        case .paraFormat: "문단 모양"
        case .paste, .pasteHtml: "붙이기"
        case .applyStyle: "모양 붙이기"
        case .cut: "오려 두기"
        case .replaceAll: "모두 바꾸기"
        case .deleteLayoutCodes: "조판 부호 지우기"
        default: "입력"
        }
    }
}

/// 사용자에게 안내만 하면 되는 편집 실패.
nonisolated enum EditNotice: Error {
    case lastCell

    var message: String {
        switch self {
        case .lastCell: "마지막 칸이에요"
        }
    }
}

/// 편집 하나를 처리한 뒤의 상태. 메인 스레드의 `DocumentEditor` 가 이걸로 화면을 고친다.
nonisolated struct EditSnapshot: Sendable {
    var sequence: Int
    var revision: UInt64
    var pageCount: Int
    /// 페이지 수가 바뀌었을 때만 채운다.
    var pageSizes: [CGSize]?
    var selection: TextSelection?
    var caret: CaretRect?
    var selectionRects: [SelectionRect]
    var isComposing: Bool
    var canUndo: Bool
    var canRedo: Bool
    var documentChanged: Bool
    /// 이 편집으로 엔진 실행 취소 기록에 쌓인 개수 (앱 실행 취소도 같은 수만큼 등록한다).
    var historyEntries: Int
    var clipboard: ClipboardContent?
    /// 선택 시작(또는 커서) 위치의 서식.
    var formatState: FormatState?
}

/// 열린 문서 하나의 편집 상태. **엔진 스레드에서만** 만들고 쓴다.
///
/// 리비전·조합 ID 같은 엔진 상태를 여기서 들고 있어서, 메인 스레드가 아직 결과를 받기 전에
/// 다음 요청이 와도(예: 저장) 항상 최신 리비전으로 엔진을 부른다.
nonisolated final class EditingSession: @unchecked Sendable {
    private let engine: any DocumentEngine
    private let session: any DocumentSession
    private(set) var revision: UInt64
    private(set) var pageCount: Int
    private var selection: TextSelection?
    private var isEditing = false
    private var compositionID: UInt64?
    private var preferredX: Double?
    private var sequence = 0

    init(engine: any DocumentEngine, data: Data) throws {
        self.engine = engine
        session = try engine.openSession(data: data, password: nil)
        let info = try session.info()
        revision = info.revision
        pageCount = info.pageCount
    }

    func pageSizes() throws -> [CGSize] {
        try (0..<pageCount).map { try session.pageSize($0) }
    }

    func render(page: Int, scale: CGFloat) throws -> (image: CGImage, revision: UInt64) {
        (try session.renderPage(page, scale: scale), revision)
    }

    func close() {
        session.close()
    }

    // MARK: - 편집

    func perform(_ intent: EditIntent) throws -> EditSnapshot {
        var documentChanged = false
        var historyEntries = 0
        var clipboard: ClipboardContent?

        func apply(_ outcome: EditOutcome) {
            revision = outcome.revision
            selection = outcome.selection
            compositionID = outcome.compositionId
            documentChanged = documentChanged || outcome.documentChanged
            if outcome.historyChanged { historyEntries += 1 }
        }

        func ensureEditing() throws {
            guard !isEditing else { return }
            apply(try selection.map { try session.beginEdit(selection: $0, revision: revision) } ?? beginAtFirstCaret())
            isEditing = true
        }

        func select(_ newSelection: TextSelection) throws {
            if isEditing {
                apply(try session.setSelection(newSelection, revision: revision))
            } else {
                apply(try session.beginEdit(selection: newSelection, revision: revision))
                isEditing = true
            }
        }

        func commitComposition() throws {
            if let id = compositionID {
                apply(try session.commitComposition(id: id, revision: revision))
            }
        }

        switch intent {
        case let .click(page, x, y, extend):
            let hit = try session.hitTest(page: page, x: x, y: y)
            try commitComposition()
            if extend, let current = selection {
                try select(TextSelection(anchor: current.anchor, focus: hit.position))
            } else {
                try select(.caret(at: hit.position))
            }
            preferredX = nil

        case let .drag(page, x, y):
            // 끄는 동안 그림 위나 다른 표 칸을 지나가면 그 자리는 건너뛴다 (선택은 한 칸 안에서만).
            guard let hit = try? session.hitTest(page: page, x: x, y: y) else { break }
            let anchor = selection?.anchor ?? hit.position
            guard anchor.isInSameContainer(as: hit.position) else { break }
            try select(TextSelection(anchor: anchor, focus: hit.position))

        case let .insert(text):
            try ensureEditing()
            if let id = compositionID {
                apply(try session.updateComposition(id: id, text: text, revision: revision))
                apply(try session.commitComposition(id: id, revision: revision))
            } else {
                apply(try session.replaceSelection(with: text, revision: revision))
            }
            preferredX = nil

        case let .mark(text):
            try ensureEditing()
            if text.isEmpty {
                if let id = compositionID {
                    apply(try session.cancelComposition(id: id, revision: revision))
                }
            } else {
                if compositionID == nil {
                    apply(try session.beginComposition(revision: revision))
                }
                if let id = compositionID {
                    apply(try session.updateComposition(id: id, text: text, revision: revision))
                }
            }

        case .unmark:
            try commitComposition()

        case let .command(command):
            try ensureEditing()
            try commitComposition()
            let result = try session.execute(
                command, preferredX: command.isVertical ? preferredX : nil, revision: revision
            )
            apply(result.outcome)
            preferredX = command.isVertical ? result.preferredX : nil

        case .undo:
            try ensureEditing()
            try commitComposition()
            apply(try session.undo(revision: revision))

        case .redo:
            try ensureEditing()
            try commitComposition()
            apply(try session.redo(revision: revision))

        case let .paste(text):
            try ensureEditing()
            try commitComposition()
            apply(try session.pasteText(Self.pastable(text), revision: revision))

        case .copy:
            guard isEditing, let selection, !selection.isCollapsed else { break }
            clipboard = try session.copySelection(revision: revision)

        case .cut:
            guard isEditing, let selection, !selection.isCollapsed else { break }
            try commitComposition()
            let result = try session.cutSelection(revision: revision)
            clipboard = result.content
            if let outcome = result.outcome { apply(outcome) }

        case let .charFormat(change):
            try ensureEditing()
            try commitComposition()
            apply(try session.applyCharFormat(change, revision: revision))

        case let .paraFormat(change):
            try ensureEditing()
            try commitComposition()
            apply(try session.applyParaFormat(change, revision: revision))

        case let .select(newSelection):
            try commitComposition()
            try select(newSelection)
            preferredX = nil

        case let .replaceAll(text, replacement, caseSensitive):
            try ensureEditing()
            try commitComposition()
            apply(try session.replaceAll(text, with: replacement, caseSensitive: caseSensitive, revision: revision))

        case let .moveToCell(target):
            try commitComposition()
            do {
                try select(.caret(at: target))
            } catch let RhwpError.failed(_, message) where message.contains("outside the document") {
                throw EditNotice.lastCell
            }
            preferredX = nil

        case let .deleteLayoutCodes(kinds):
            try ensureEditing()
            try commitComposition()
            apply(try session.deleteLayoutCodes(kinds, revision: revision))

        case let .pasteHtml(html, plain):
            try ensureEditing()
            try commitComposition()
            do {
                apply(try session.pasteHtml(html, revision: revision))
            } catch {
                apply(try session.pasteText(Self.pastable(plain), revision: revision))
            }

        case let .applyStyle(char, para):
            try ensureEditing()
            try commitComposition()
            if let selection, !selection.isCollapsed {
                apply(try session.applyCharFormat(char, revision: revision))
            }
            if para != ParaFormatChange() {
                apply(try session.applyParaFormat(para, revision: revision))
            }
        }

        return try snapshot(documentChanged: documentChanged, historyEntries: historyEntries, clipboard: clipboard)
    }

    /// 아무 데도 누르지 않고 편집을 시작할 때(모두 바꾸기·조판 부호 지우기 등) 커서를 둘 수 있는 첫 자리에서 시작한다.
    /// 첫 줄에 표나 그림이 글자처럼 들어 있으면 엔진이 그 줄을 거절하므로 다음 문단이나 표 첫 칸을 찾는다.
    private func beginAtFirstCaret() throws -> EditOutcome {
        var firstError: Error?
        for section in UInt32(0)... {
            for paragraph in UInt32(0)... {
                var position = TextPosition(section: section, paragraph: paragraph, scalarOffset: 0, cellPath: [])
                do {
                    return try session.beginEdit(selection: .caret(at: position), revision: revision)
                } catch let RhwpError.failed(_, message) where message.contains("outside the document") {
                    // 이 구역의 끝. 구역의 첫 문단부터 없으면 문서의 끝이다.
                    if paragraph == 0 { throw firstError ?? EngineError.notReady }
                    break
                } catch {
                    if firstError == nil { firstError = error }
                }
                for control in UInt32(0)..<4 {
                    position.cellPath = [CellPathEntry(control: control, cell: 0, paragraph: 0)]
                    if let outcome = try? session.beginEdit(selection: .caret(at: position), revision: revision) {
                        return outcome
                    }
                }
            }
        }
        throw firstError ?? EngineError.notReady
    }

    /// 지금 상태를 다시 읽는다. 리비전이 어긋나는 오류가 난 뒤에 쓴다.
    func resync() throws -> EditSnapshot {
        try snapshot(documentChanged: true, historyEntries: 0, clipboard: nil)
    }

    private func snapshot(documentChanged: Bool, historyEntries: Int, clipboard: ClipboardContent?) throws
        -> EditSnapshot
    {
        sequence += 1
        let info = try session.info()
        revision = info.revision
        var sizes: [CGSize]?
        if info.pageCount != pageCount {
            pageCount = info.pageCount
            sizes = try pageSizes()
        }
        let caret = selection.flatMap { try? session.caretRect(for: $0.focus) }
        let rects = selection.flatMap { $0.isCollapsed ? nil : try? session.selectionRects(for: $0) } ?? []
        let format = selection.flatMap { try? session.formatState(at: Self.formatProbe(for: $0)) }
        return EditSnapshot(
            sequence: sequence, revision: revision, pageCount: pageCount, pageSizes: sizes,
            selection: selection, caret: caret, selectionRects: rects,
            isComposing: compositionID != nil, canUndo: info.canUndo, canRedo: info.canRedo,
            documentChanged: documentChanged, historyEntries: historyEntries, clipboard: clipboard,
            formatState: format
        )
    }

    /// 엔진이 아직 탭·제어 문자를 못 넣으므로, 붙일 글자에서 탭은 빈칸 네 개로 바꾸고
    /// 줄바꿈이 아닌 제어 문자는 뺀다 (표 계산기에서 복사한 내용도 붙도록).
    static func pastable(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar == "\t" {
                result.append(contentsOf: "    ".unicodeScalars)
            } else if scalar == "\n" || scalar == "\r" || scalar.properties.generalCategory != .control {
                result.append(scalar)
            }
        }
        return String(result)
    }

    /// 서식 표시는 선택 영역의 첫 글자 기준이다. 커서만 있으면 커서 앞 글자를 본다.
    private static func formatProbe(for selection: TextSelection) -> TextPosition {
        let ordered = [selection.anchor, selection.focus].sorted {
            ($0.section, $0.paragraph, $0.leafParagraph, $0.scalarOffset)
                < ($1.section, $1.paragraph, $1.leafParagraph, $1.scalarOffset)
        }
        guard selection.isCollapsed else { return ordered[0] }
        var position = selection.focus
        if position.scalarOffset > 0 { position.scalarOffset -= 1 }
        return position
    }

    // MARK: - 보기

    func pageMetrics(_ index: Int) throws -> PageMetrics {
        try session.pageMetrics(index)
    }

    /// 표시를 바꾸고 상태를 다시 읽는다. 조판 부호는 글자 사이에 그려져서 커서·선택 위치가 밀린다.
    func setScreenMarks(_ marks: ScreenMarks) throws -> EditSnapshot {
        try session.setScreenMarks(marks)
        return try resync()
    }

    // MARK: - 조판 부호

    func layoutCodeSummary() throws -> [LayoutCodeCount] {
        try session.layoutCodeSummary()
    }

    // MARK: - 찾기

    /// 찾기 결과와 본문 결과의 강조 영역을 한 번에 계산한다 (강조는 앞에서부터 `limit` 개까지).
    func find(_ text: String, caseSensitive: Bool, limit: Int = 1000) throws -> FindResult {
        let all = try session.searchAll(text, caseSensitive: caseSensitive)
        let body = Array(all.filter { !$0.inCell }.prefix(limit))
        let highlights = body.map { (try? session.selectionRects(for: $0.selection)) ?? [] }
        return FindResult(total: all.count, matches: body, highlights: highlights)
    }

    // MARK: - 저장·내보내기

    func prepareSave(as format: DocumentFormat) throws -> PreparedSave {
        if let id = compositionID {
            let outcome = try session.commitComposition(id: id, revision: revision)
            revision = outcome.revision
            compositionID = outcome.compositionId
        }
        return try session.prepareSave(as: format)
    }

    func acknowledgeSave(_ save: PreparedSave) throws {
        try session.acknowledgeSave(save)
    }

    /// 편집 중인 내용 그대로 PDF 를 만든다. 문서의 '수정됨' 상태는 건드리지 않는다.
    func exportPDF() throws -> URL {
        let prepared = try prepareSave(as: .hwp)
        try session.cancelSave(prepared)

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SsGi-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let input = folder.appendingPathComponent("document.hwp")
        let output = folder.appendingPathComponent("document.pdf")
        try prepared.data.write(to: input)
        try engine.exportPDF(input: input, output: output, page: nil)
        try? FileManager.default.removeItem(at: input)
        return output
    }
}
