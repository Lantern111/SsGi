import CoreGraphics
import Foundation

/// 화면에서 들어온 편집 의도. 엔진 스레드에서 `EditingSession.perform` 으로 처리한다.
nonisolated enum EditIntent: Sendable {
    case click(page: Int, x: Double, y: Double, extend: Bool)
    /// 두 번·세 번 누르기: 누른 자리의 낱말이나 문단을 고른다. 이어서 끌면 그 단위로 늘어난다.
    case clickUnit(page: Int, x: Double, y: Double, unit: SelectionUnit)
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
    case charFormat(CharFormat)
    case paraFormat(ParaFormat)
    /// 프로그램이 정한 선택 영역 (찾기 결과로 이동 등).
    case select(TextSelection)
    case replaceAll(text: String, replacement: String, caseSensitive: Bool)
    /// 서식을 살려 붙이기. 엔진이 HTML 을 못 받으면 `plain` 으로 붙인다.
    case pasteHtml(html: String, plain: String)
    /// 이 앱에서 복사한 내용을 개체와 서식째 붙이기. 엔진의 복사본이 바뀌었으면 HTML, 글자 순으로 붙인다.
    case pasteFragment(id: UInt64, html: String, plain: String)
    /// 모양 붙이기: 선택한 글자에 글자 모양을, 걸친 문단에 문단 모양을 적용한다.
    case pasteShape(char: CharFormat, para: ParaFormat)
    /// 조판 부호 지우기: 고른 갈래를 문서 전체에서 지운다.
    case deleteLayoutCodes([String])
    /// 글머리표와 문단 번호.
    case list(ListAction)
    /// 문단 첫머리에 친 "1. " 같은 글을 목록으로 바꾼다.
    case autoList(AutoList)
    /// 스타일 붙이기·만들기·고치기.
    case style(StyleAction)
    /// Tab/⇧Tab: 표에서는 셀을 옮기고, 목록의 첫머리나 여러 문단을 고른 데서는 수준을 바꾼다. 그 밖에는 탭을 넣는다.
    case tab(forward: Bool)
    /// 셀의 처음으로 커서를 옮긴다. 마지막 셀 다음이면 줄을 추가한다.
    case moveToCell(TextPosition)
    /// 표 만들기·편집. 셀 블록이 있으면 그 셀들에, 없으면 커서가 든 셀에 실행한다.
    case table(TableAction)
    /// 표 모양의 내용 붙이기: 표 안이면 지금 셀부터 채우고, 표 밖이면 새 표를 만든다.
    case pasteCells([[String]])
    /// 셀 블록을 시작하거나(F5) 끝낸다(Esc).
    case cellBlock(CellBlockChange)

    /// 엔진이 기록한 편집이 앱의 실행 취소 목록에 들어가야 하는지.
    var isUndoable: Bool {
        switch self {
        case .undo, .redo, .copy, .click, .clickUnit, .drag, .select, .cellBlock: false
        default: true
        }
    }

    /// 셀 블록을 두고 실행하는 의도인지. 나머지는 실행하기 전에 블록을 푼다.
    var usesCellBlock: Bool {
        switch self {
        case .drag, .cellBlock, .table, .pasteCells, .command, .copy, .cut, .charFormat, .paraFormat, .pasteShape,
             .list, .style: true
        case let .click(_, _, _, extend): extend
        default: false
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
        case .paste, .pasteHtml, .pasteFragment, .pasteCells: "붙이기"
        case .pasteShape: "모양 붙이기"
        case .cut: "오려 두기"
        case .replaceAll: "모두 바꾸기"
        case .deleteLayoutCodes: "조판 부호 지우기"
        case let .list(action): action.name
        case .autoList: "자동 목록"
        case let .style(action): action.name
        case .moveToCell: "줄 추가"
        case let .table(action): action.name
        default: "입력"
        }
    }
}

nonisolated enum CellBlockChange: Sendable, Equatable {
    /// 커서가 든 셀부터. 이미 블록이면 표 전체.
    case extend
    case whole
    case clear
}

/// 문서 아래에 잠깐 띄울 안내.
nonisolated struct EditorNotice: Sendable, Equatable, ExpressibleByStringInterpolation {
    enum Action: Sendable, Equatable {
        case list(ListAction)
        case style(StyleAction)
    }

    /// 안내에 붙는 단추. 방금 한 일을 다르게 하고 싶을 때 누른다.
    struct Choice: Sendable, Equatable {
        var title: String
        var action: Action
        /// 방금 한 것을 되돌리고 나서 한다.
        var replacesLast = false
    }

    var text: String
    var choice: Choice?

    init(_ text: String, choice: Choice? = nil) {
        self.text = text
        self.choice = choice
    }

    init(stringLiteral value: String) { text = value }
}

/// 사용자에게 안내만 하면 되는 편집 실패.
nonisolated enum EditNotice: Error {
    case notInTable
    case nestedTable
    case formulaNeedsEmptyCell

    var message: String {
        switch self {
        case .notInTable: "먼저 표 안을 누르세요"
        case .nestedTable: "표 안의 표에서는 아직 셀을 고를 수 없어요"
        case .formulaNeedsEmptyCell: "결과가 들어갈 마지막 셀은 비워 두고 함께 고르세요"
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
    /// 커서가 바깥 표 안에 있으면 그 표.
    var table: TableState?
    /// 입력기에 알려 줄 커서 둘레의 글.
    var inputText: InputText
    /// 끝난 뒤 보여줄 안내 (예: 줄을 추가했어요).
    var notice: EditorNotice?
    /// 편집 종류만으로는 알 수 없을 때, 실행 취소 메뉴에 보일 이름 (예: 할 일을 눌러 체크함).
    var undoName: String?
    /// 방금 친 글이 목록의 첫머리 모양이면 그것.
    var autoList: AutoList?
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
    /// 커서가 저절로 넘어간 줄의 끝에 있는지 (`EditOutcome.atLineEnd`).
    private var isAtLineEnd = false
    /// 낱말·문단 단위로 고르기 시작한 자리. 끄는 동안 이 단위로 늘린다.
    private var unitDrag: (unit: SelectionUnit, origin: TextSelection)?
    private var sequence = 0
    /// 끌거나 F5 로 고른 셀 블록의 두 모서리. 커서는 `anchor` 셀에 있다.
    private var cellBlock: (anchor: CellBlock, focus: CellBlock)?
    /// 끄는 동안 표 구조를 매번 다시 읽지 않도록 리비전과 함께 들고 있는다.
    private var cachedTable: (revision: UInt64, info: TableInfo)?
    private var notice: EditorNotice?
    private var undoName: String?
    /// 마지막으로 알려 준 목록과 스타일의 상태.
    private var list = ListState()
    private var style = StyleState()

    /// 이어서 친(또는 지운) 글자들. 낱말 단위로 실행 취소 한 번에 묶는다.
    private struct TypingRun {
        enum Kind { case typing, deleting }
        var kind: Kind
        /// 마지막 글자를 친 뒤의 커서. 여기서 이어지면 같은 묶음이다.
        var end: TextSelection
        var count: Int
        /// 빈칸으로 끝났으면 다음 글자부터 새 묶음이다.
        var isClosed: Bool
    }
    /// 막대를 끌거나 화살표를 거듭 눌러 같은 항목의 모양을 이어서 바꾸는 중. 실행 취소 한 번에 묶는다.
    private struct FormatRun {
        var keys: Set<String>
        var selection: TextSelection?
        var block: CellBlock?
        var time: ContinuousClock.Instant
    }
    private var formatRun: FormatRun?
    /// 이어서 바꾸는 것으로 볼 항목. 진하게처럼 켜고 끄는 것은 하나씩 되돌려야 한다.
    private static let adjustable: Set<String> = [
        "fontSize", "fontSizeDelta", "spacing", "spacingDelta", "ratio", "ratioDelta", "relativeSize", "charOffset",
        "textColor", "shadeColor", "underlineColor", "strikeColor", "shadowColor", "shadowOffsetX", "shadowOffsetY",
        "marginLeft", "marginRight", "indent", "spacingBefore", "spacingAfter", "lineSpacing", "lineSpacingType",
        "lineSpacingDelta", "list.start", "list.distance", "list.widthAdjust", "list.textColor", "list.fontSize",
    ]
    /// 스타일을 고치는 것(`style.3.fontSize`)도 그 항목과 같다.
    private static func isAdjustable(_ key: String) -> Bool {
        let name = key.hasPrefix("style.") ? String(key.split(separator: ".").last ?? "") : key
        return adjustable.contains(name)
    }
    private static let longestRun = 40
    private var typingRun: TypingRun?
    /// 조합을 시작할 때 커서가 묶음의 끝에 있었는지.
    private var isContinuingRun = false
    private var markedText = ""
    /// 조합을 시작한 자리.
    private var compositionStart: TextPosition?
    /// 조합 중에 저장하느라 먼저 확정한 글자의 범위. 입력기는 아직 조합 중이라, 이어서 오는 글자가 이것을 대신한다.
    private var savedComposition: TextSelection?
    /// 저장하면서 엔진에만 남은 기록 수. 다음 편집과 함께 앱의 실행 취소 목록에 올린다.
    private var unreportedEntries = 0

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
        var historyEntries = intent.isUndoable ? unreportedEntries : 0
        var clipboard: ClipboardContent?

        func apply(_ outcome: EditOutcome) {
            revision = outcome.revision
            selection = outcome.selection
            isAtLineEnd = outcome.atLineEnd
            compositionID = outcome.compositionId
            documentChanged = documentChanged || outcome.documentChanged
            if outcome.historyChanged { historyEntries += 1 }
        }

        func ensureEditing() throws {
            guard !isEditing else { return }
            // 아무 데도 누르지 않았으면(모두 바꾸기 등) 문서의 처음에서 시작한다.
            apply(try session.beginEdit(selection: selection ?? .caret(at: .documentStart), revision: revision))
            isEditing = true
        }

        func select(_ newSelection: TextSelection, atLineEnd: Bool = false) throws {
            if !isEditing {
                apply(try session.beginEdit(selection: newSelection, revision: revision))
                isEditing = true
                guard atLineEnd else { return }
            }
            apply(try session.setSelection(newSelection, atLineEnd: atLineEnd, revision: revision))
        }

        func commitComposition() throws {
            if let id = compositionID {
                apply(try session.commitComposition(id: id, revision: revision))
            }
        }

        /// 같은 표의 다른 셀까지 끌었으면 셀 블록으로 고른다. 글자 선택은 시작한 셀의 커서로 접는다.
        func selectCells(from anchor: TextPosition, to position: TextPosition) throws -> Bool {
            guard anchor.cellPath.count == 1, let info = try? tableInfo(at: anchor), info.holds(position),
                  let from = anchor.cellPath.first.map({ Int($0.cell) }), info.cells.indices.contains(from),
                  let to = position.cellPath.first.map({ Int($0.cell) }), info.cells.indices.contains(to)
            else { return false }
            if from == to, cellBlock == nil { return false }
            if from == to {
                // 시작한 셀로 돌아오면 다시 글자 선택.
                cellBlock = nil
                return false
            }
            cellBlock = (info.cells[from].block, info.cells[to].block)
            if selection?.isCollapsed != true { try select(.caret(at: anchor)) }
            return true
        }

        /// 저장 때문에 끊긴 조합을 잇는다: 먼저 확정해 둔 글자를 골라 놓아 다음 글자가 대신하게 한다.
        func resumeSavedComposition() throws {
            guard let range = savedComposition else { return }
            savedComposition = nil
            if compositionID == nil { try select(range) }
        }

        func continues(_ kind: TypingRun.Kind) -> Bool {
            typingRun.map { $0.kind == kind && $0.end == selection } ?? false
        }

        /// 방금 한 입력을 앞 입력과 묶는다. 묶었으면 앱의 실행 취소 목록에는 새로 올리지 않는다.
        func join(_ kind: TypingRun.Kind, count: Int, closes: Bool = false, isContinuing: Bool) throws {
            guard historyEntries == 1, let selection else {
                typingRun = nil
                return
            }
            var total = count
            if isContinuing, let run = typingRun, !run.isClosed, run.count + count <= Self.longestRun,
               try session.mergeLastEdits(revision: revision).historyChanged
            {
                historyEntries = 0
                total += run.count
            }
            typingRun = TypingRun(kind: kind, end: selection, count: total, isClosed: closes)
        }

        /// 모양을 바꾸고, 조금 전에 같은 항목을 바꾼 것이면 그것과 묶는다.
        func format(_ keys: Set<String>, _ change: (CellBlock?) throws -> EditOutcome) throws {
            let block = try currentBlock()
            let now = ContinuousClock.now
            let continues = formatRun.map {
                $0.keys == keys && $0.selection == selection && $0.block == block && $0.time.duration(to: now) < .seconds(1)
            } ?? false
            apply(try change(block))
            formatRun = nil
            guard historyEntries == 1, !keys.isEmpty, keys.allSatisfy(Self.isAdjustable) else { return }
            if continues, try session.mergeLastEdits(revision: revision).historyChanged { historyEntries = 0 }
            formatRun = FormatRun(keys: keys, selection: selection, block: block, time: .now)
        }

        func insert(_ text: String) throws {
            try ensureEditing()
            try resumeSavedComposition()
            if let id = compositionID {
                apply(try session.updateComposition(id: id, text: text, revision: revision))
                apply(try session.commitComposition(id: id, revision: revision))
            } else {
                isContinuingRun = continues(.typing)
                apply(try session.replaceSelection(with: text, revision: revision))
            }
            try join(.typing, count: text.count, closes: text.last?.isWhitespace ?? true, isContinuing: isContinuingRun)
        }

        func moveToCell(_ target: TextPosition) throws {
            do {
                try select(.caret(at: target))
            } catch let RhwpError.failed(_, message) where message.contains("outside the document") {
                // 마지막 셀 다음: 한글처럼 아래에 줄을 추가하고 그 줄 첫 셀로 간다.
                guard target.cellPath.count == 1 else { return }
                apply(try session.table(
                    .insertRows(below: true, count: 1, enter: true), block: nil, revision: revision
                ))
                notice = "아래에 줄을 추가했어요"
                undoName = "줄 추가"
            }
        }

        func list(_ action: ListAction) throws {
            try ensureEditing()
            try format(action.adjustedKeys) { try session.list(action, block: $0, revision: revision) }
            listAction = action
        }

        // 셀 블록은 블록에 쓰는 명령에서만 남는다. 다른 데를 누르거나 글자를 치면 풀린다.
        if !intent.usesCellBlock { cellBlock = nil }
        if case .drag = intent {} else { unitDrag = nil }
        switch intent {
        case .charFormat, .paraFormat, .list, .style: break
        default: formatRun = nil
        }
        notice = nil
        undoName = nil
        let listBefore = self.list
        var listAction: ListAction?
        var typedSpace = false
        switch intent {
        case .insert, .mark: break
        case .unmark, .command(.deleteBackward): savedComposition = nil
        default:
            typingRun = nil
            savedComposition = nil
        }

        switch intent {
        case let .click(page, x, y, extend):
            let hit = try session.hitTest(page: page, x: x, y: y)
            try commitComposition()
            if extend, let current = selection {
                if try !selectCells(from: current.anchor, to: hit.position) {
                    try select(TextSelection(anchor: current.anchor, focus: hit.position), atLineEnd: hit.atLineEnd)
                }
            } else {
                cellBlock = nil
                try select(.caret(at: hit.position), atLineEnd: hit.atLineEnd)
                if let isChecked = try checkBox(at: hit.position, x: x) {
                    apply(try session.list(.check(!isChecked), block: nil, revision: revision))
                    undoName = ListAction.check(true).name
                }
            }
            preferredX = nil

        case let .clickUnit(page, x, y, unit):
            let hit = try session.hitTest(page: page, x: x, y: y)
            try commitComposition()
            let origin = try session.selection(of: unit, at: hit.position)
            try select(origin)
            unitDrag = (unit, origin)
            preferredX = nil

        case let .drag(page, x, y):
            // 끄는 동안 그림 위나 표 바깥을 지나가면 그 자리는 건너뛴다 (글자 선택은 한 셀 안에서만).
            guard let hit = try? session.hitTest(page: page, x: x, y: y) else { break }
            let anchor = selection?.anchor ?? hit.position
            if try selectCells(from: anchor, to: hit.position) { break }
            guard anchor.isInSameContainer(as: hit.position) else { break }
            if let unitDrag {
                // 처음 고른 낱말은 그대로 두고, 지나간 쪽 낱말의 끝까지 늘린다.
                let reached = try session.selection(of: unitDrag.unit, at: hit.position)
                let isBackward = Self.isOrdered(reached.anchor, before: unitDrag.origin.anchor)
                try select(isBackward
                    ? TextSelection(anchor: unitDrag.origin.focus, focus: reached.anchor)
                    : TextSelection(anchor: unitDrag.origin.anchor, focus: reached.focus))
                break
            }
            try select(TextSelection(anchor: anchor, focus: hit.position), atLineEnd: hit.atLineEnd)

        case let .cellBlock(change):
            try commitComposition()
            guard let position = selection?.focus, let info = try? tableInfo(at: position) else {
                if change == .clear { break }
                throw selection?.focus.isInTable == true ? EditNotice.nestedTable : .notInTable
            }
            switch change {
            case .clear:
                cellBlock = nil
            case .extend:
                cellBlock = cellBlock == nil
                    ? (info.caretCell.block, info.caretCell.block)
                    : (info.whole, info.whole)
            case .whole:
                cellBlock = (info.whole, info.whole)
            }
            // 블록과 글자 선택이 겹쳐 보이지 않게 글자 선택은 커서로 접는다.
            if cellBlock != nil, selection?.isCollapsed == false { try select(.caret(at: position)) }

        case let .table(.formula(formula)):
            try ensureEditing()
            try commitComposition()
            let targets = try formulaTargets(formula)
            let committed = historyEntries
            cellBlock = nil
            preferredX = nil
            do {
                for target in targets {
                    try select(.caret(at: target.position))
                    apply(try session.table(.formulaText(target.expression), block: nil, revision: revision))
                }
            } catch {
                // 여러 셀 가운데 하나라도 안 되면 앞서 넣은 것도 되돌린다.
                for _ in committed..<historyEntries { apply(try session.undo(revision: revision)) }
                throw error
            }

        case let .table(action):
            try ensureEditing()
            try commitComposition()
            let block = try currentBlock()
            apply(try session.table(action, block: block, revision: revision))
            if !action.keepsBlock { cellBlock = nil }
            preferredX = nil

        case let .pasteCells(rows):
            try ensureEditing()
            try commitComposition()
            if let selection, selection.focus.isInTable {
                apply(try session.table(.fillCells(rows), block: try currentBlock(), revision: revision))
            } else {
                // 본문에서 글자를 골라 두었으면 그 자리를 대신한다.
                if selection?.isCollapsed == false {
                    apply(try session.replaceSelection(with: "", revision: revision))
                }
                let insertion = TableAction.insert(rows: rows.count, cols: rows.first?.count ?? 0, texts: rows)
                apply(try session.table(insertion, block: nil, revision: revision))
            }
            cellBlock = nil
            preferredX = nil

        case let .insert(text):
            try insert(text)
            typedSpace = text == " "
            preferredX = nil

        case let .mark(text):
            try ensureEditing()
            markedText = text
            let resumes = savedComposition != nil
            try resumeSavedComposition()
            if text.isEmpty {
                if let id = compositionID {
                    apply(try session.cancelComposition(id: id, revision: revision))
                } else if resumes {
                    apply(try session.replaceSelection(with: "", revision: revision))
                }
            } else {
                if compositionID == nil {
                    isContinuingRun = continues(.typing)
                    compositionStart = selection.map { Self.ordered($0)[0] }
                    apply(try session.beginComposition(revision: revision))
                }
                if let id = compositionID {
                    apply(try session.updateComposition(id: id, text: text, revision: revision))
                }
            }

        case .unmark:
            guard compositionID != nil else { break }
            try commitComposition()
            try join(.typing, count: markedText.count, isContinuing: isContinuingRun)

        case let .command(command):
            try ensureEditing()
            try commitComposition()
            if try performOnCellBlock(command, apply: apply) { break }
            let isContinuing = command == .deleteBackward && continues(.deleting)
            let before = selection
            let result = try session.execute(
                command, preferredX: command.isVertical ? preferredX : nil, revision: revision
            )
            apply(result.outcome)
            preferredX = command.isVertical ? result.preferredX : nil
            switch result.effect {
            case .objectSelected: notice = "한 번 더 누르면 지워요"
            case .fieldRemoved: notice = "빈 누름틀을 지웠어요"
            case nil: break
            }
            if command == .deleteBackward {
                // 커서는 그대로인데 문서가 바뀌었으면 글머리표를 뗀 것이다. 이어서 지우는 글자와 묶지 않는다.
                if before == selection { typingRun = nil } else { try join(.deleting, count: 1, isContinuing: isContinuing) }
            }
            // 셀 글자를 다 고른 채 한 번 더 모두 선택하면 표의 모든 셀을 고른다.
            if command == .selectAll, before == selection, let focus = selection?.focus,
               let info = try? tableInfo(at: focus)
            {
                try select(.caret(at: focus))
                cellBlock = (info.whole, info.whole)
            }

        case .undo:
            try ensureEditing()
            try commitComposition()
            let outcome = try session.undo(revision: revision)
            apply(outcome)
            // 엔진은 최근 편집만 기억한다. 앱의 목록에 더 남아 있어도 여기까지다.
            if !outcome.historyChanged { notice = "더 되돌릴 수 없어요" }

        case .redo:
            try ensureEditing()
            try commitComposition()
            apply(try session.redo(revision: revision))

        case let .paste(text):
            try ensureEditing()
            try commitComposition()
            apply(try session.pasteText(Self.pastable(text), revision: revision))

        case .copy:
            if let position = selection?.focus, let block = try currentBlock() {
                clipboard = TabularText.clipboard(try session.cellTexts(at: position, block: block))
                break
            }
            guard isEditing, let selection, !selection.isCollapsed else { break }
            clipboard = try session.copySelection(revision: revision)

        case .cut:
            if let position = selection?.focus, let block = try currentBlock() {
                try ensureEditing()
                try commitComposition()
                clipboard = TabularText.clipboard(try session.cellTexts(at: position, block: block))
                apply(try session.table(.clearCells, block: block, revision: revision))
                break
            }
            guard isEditing, let selection, !selection.isCollapsed else { break }
            try commitComposition()
            let result = try session.cutSelection(revision: revision)
            clipboard = result.content
            if let outcome = result.outcome { apply(outcome) }

        case let .charFormat(change):
            try ensureEditing()
            try commitComposition()
            try format(change.keys) { try session.applyCharFormat(change, block: $0, revision: revision) }
            if !documentChanged, selection?.isCollapsed == false { notice = "글자를 골라야 글자 모양을 바꿀 수 있어요" }

        case let .paraFormat(change):
            try ensureEditing()
            try commitComposition()
            try format(change.keys) { try session.applyParaFormat(change, block: $0, revision: revision) }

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
            try moveToCell(target)
            preferredX = nil

        case let .tab(forward):
            try commitComposition()
            if let position = selection?.focus, let leaf = position.cellPath.last {
                let cell = Int(leaf.cell) + (forward ? 1 : -1)
                guard cell >= 0 else {
                    notice = "첫 셀이에요"
                    break
                }
                var target = position
                target.cellPath[target.cellPath.count - 1] = CellPathEntry(
                    control: leaf.control, cell: UInt32(cell), paragraph: 0
                )
                target.scalarOffset = 0
                try moveToCell(target)
            } else if try tabShiftsLevel() {
                let action = ListAction.shiftLevel(forward ? 1 : -1)
                try list(action)
                undoName = action.name
            } else if forward {
                try insert("\t")
            }
            preferredX = nil

        case let .list(action):
            try ensureEditing()
            try commitComposition()
            try list(action)

        case let .style(action):
            try ensureEditing()
            try commitComposition()
            try format(action.adjustedKeys) { try session.style(action, block: $0, revision: revision) }

        case let .autoList(auto):
            guard compositionID == nil, let selection, selection.isCollapsed,
                  try typedBefore(selection.focus) == auto.typed
            else { break }
            apply(try session.execute(.deleteToLineStart, preferredX: nil, revision: revision).outcome)
            apply(try session.list(auto.action, block: nil, revision: revision))
            // "1. " 이라고 쳤으면 앞 목록에 이어지지 않고 1번부터다.
            if case .number = auto.action, try session.formatState(block: nil, revision: revision).list.number != 1 {
                apply(try session.list(.restart(1), block: nil, revision: revision))
            }
            while historyEntries > 1, try session.mergeLastEdits(revision: revision).historyChanged { historyEntries -= 1 }
            notice = "목록으로 바꿨어요. 글자로 두려면 바로 ⌫ 를 누르세요"

        case let .deleteLayoutCodes(kinds):
            try ensureEditing()
            try commitComposition()
            apply(try session.deleteLayoutCodes(kinds, revision: revision))

        case let .pasteHtml(html, plain):
            try ensureEditing()
            try commitComposition()
            apply(try pasteStyled(html: html, plain: plain))

        case let .pasteFragment(id, html, plain):
            try ensureEditing()
            try commitComposition()
            do {
                apply(try session.pasteFragment(id, revision: revision))
            } catch {
                apply(try pasteStyled(html: html, plain: plain))
            }

        case let .pasteShape(char, para):
            try ensureEditing()
            try commitComposition()
            let block = try currentBlock()
            if para != ParaFormat() {
                apply(try session.applyParaFormat(para, block: block, revision: revision))
            }
            if char != CharFormat() {
                apply(try session.applyCharFormat(char, block: block, revision: revision))
            }
        }

        if intent.isUndoable { unreportedEntries = 0 }
        var result = try snapshot(documentChanged: documentChanged, historyEntries: historyEntries, clipboard: clipboard)
        if let listAction {
            result.notice = Self.notice(after: listAction, isChanged: documentChanged, before: listBefore, now: self.list)
        }
        if case let .style(action) = intent {
            result.notice = notice(after: action, isChanged: documentChanged)
        }
        if typedSpace, !self.list.isInList, let selection, selection.isCollapsed {
            result.autoList = AutoList(typed: try typedBefore(selection.focus))
        }
        return result
    }

    // MARK: - 목록

    /// 문단의 처음부터 커서까지 친 글. 너무 길거나 앞에 개체가 있으면 빈 글이다.
    private func typedBefore(_ position: TextPosition) throws -> String {
        guard position.scalarOffset > 0, position.scalarOffset <= AutoList.longest else { return "" }
        let context = try session.inputText(revision: revision)
        guard context.start?.scalarOffset == 0 else { return "" }
        return String(String.UnicodeScalarView(context.text.unicodeScalars.prefix(Int(position.scalarOffset))))
    }

    /// Tab 이 수준을 바꿀 자리인지: 목록 문단의 첫머리거나, 여러 문단을 골랐을 때.
    private func tabShiftsLevel() throws -> Bool {
        guard let selection else { return false }
        if selection.anchor.leafParagraph != selection.focus.leafParagraph { return true }
        guard selection.isCollapsed, selection.focus.scalarOffset == 0, isEditing else { return false }
        return try session.formatState(block: nil, revision: revision).list.isInList
    }

    /// 글의 왼쪽에 있는 할 일의 네모를 눌렀으면 지금 체크했는지. 아니면 nil.
    private func checkBox(at position: TextPosition, x: Double) throws -> Bool? {
        guard position.scalarOffset == 0, let caret = try session.caretRect(for: position),
              x < caret.x - 1, x > caret.x - caret.height * 2
        else { return nil }
        return try session.formatState(block: nil, revision: revision).list.checked
    }

    /// 목록 명령이 사용자의 생각과 다를 수 있을 때, 다르게 하는 단추를 붙인 안내.
    private static func notice(after action: ListAction, isChanged: Bool, before: ListState, now: ListState) -> EditorNotice? {
        switch action {
        case let .shiftLevel(by) where !isChanged:
            return before.isInList ? (by < 0 ? "가장 위 수준이에요" : "가장 아래 수준이에요") : nil
        case let .number(levels, false) where isChanged:
            if before.kind == .number, (before.count ?? 0) > 1 {
                return EditorNotice("고른 문단의 번호만 바꿨어요", choice: .init(
                    title: "목록 전체 바꾸기", action: .list(.number(levels, wholeList: true)), replacesLast: true
                ))
            }
            if now.skipsText == true, let marker = now.marker {
                return EditorNotice("앞 번호에 이어 \(marker) 로 시작했어요", choice: .init(title: "1번부터 시작", action: .list(.restart(1))))
            }
            if let continued = now.continued {
                return EditorNotice("새 목록을 시작했어요", choice: .init(
                    title: "앞 목록에 이어서 \(continued)", action: .list(.continuePrevious)
                ))
            }
            return nil
        default: return nil
        }
    }

    // MARK: - 스타일

    func styleSheet() throws -> StyleSheet {
        try session.styleSheet()
    }

    private func notice(after action: StyleAction, isChanged: Bool) -> EditorNotice? {
        switch action {
        case let .apply(id, overwrite) where style.id == id && style.hasEmphasis && !overwrite:
            return EditorNotice(
                isChanged ? "따로 꾸민 글자는 그대로 뒀어요" : "이미 이 스타일이에요",
                choice: .init(title: "모두 스타일대로", action: .style(.apply(id, overwrite: true)))
            )
        case let .apply(id, _) where !isChanged && (style.id == id || selection?.isCollapsed == false):
            return "이미 이 스타일이에요"
        case let .add(new) where isChanged:
            return "‘\(new.name)’ 스타일을 만들었어요"
        case let .redefine(id):
            guard isChanged else { return "이미 스타일과 모양이 같아요" }
            guard let changed = (try? session.styleSheet())?[id] else { return nil }
            return changed.uses > 1 && !changed.isCharStyle
                ? "‘\(changed.name)’ 스타일을 바꿨어요. 이 스타일을 쓰는 문단 \(changed.uses)개가 함께 바뀌어요"
                : "‘\(changed.name)’ 스타일을 바꿨어요"
        case .delete where isChanged:
            return "스타일을 지웠어요"
        default: return nil
        }
    }

    private func pasteStyled(html: String, plain: String) throws -> EditOutcome {
        if !html.isEmpty, let outcome = try? session.pasteHtml(html, revision: revision) { return outcome }
        return try session.pasteText(Self.pastable(plain), revision: revision)
    }

    // MARK: - 셀 블록

    /// 지금 고른 셀 블록 (병합 셀까지 넓힌 것). 없으면 nil.
    private func currentBlock() throws -> CellBlock? {
        guard let cellBlock, let position = selection?.focus else { return nil }
        return try tableInfo(at: position).block(from: cellBlock.anchor, to: cellBlock.focus)
    }

    /// 셀 블록이 있을 때의 키: ⇧화살표는 블록을 늘리고, 지우기는 셀을 비운다. 처리했으면 true.
    private func performOnCellBlock(_ command: EditCommand, apply: (EditOutcome) -> Void) throws -> Bool {
        guard let current = cellBlock, let position = selection?.focus else { return false }
        let info = try tableInfo(at: position)
        var focus = current.focus
        switch command {
        case .deleteBackward, .deleteForward:
            apply(try session.table(.clearCells, block: try currentBlock(), revision: revision))
            return true
        case .moveLeft(extend: true): focus.startCol -= 1
        case .moveRight(extend: true): focus.startCol = focus.endCol + 1
        case .moveUp(extend: true): focus.startRow -= 1
        case .moveDown(extend: true): focus.startRow = focus.endRow + 1
        default:
            cellBlock = nil
            return false
        }
        // 옮긴 자리를 덮는 셀을 새 모서리로 삼는다. 표 끝이면 그대로 둔다.
        if let cell = info.cells.first(where: { $0.block.contains(row: focus.startRow, col: focus.startCol) }) {
            cellBlock = (current.anchor, cell.block)
        }
        return true
    }

    /// 계산식을 넣을 셀들. 여러 셀을 골랐으면 마지막 줄(칸)이고, 거기에 다른 내용이 있으면 덮어쓰지 않는다.
    private func formulaTargets(_ formula: TableFormula) throws -> [(position: TextPosition, expression: String)] {
        guard let position = selection?.focus else { throw EditNotice.notInTable }
        let info = try tableInfo(at: position)
        guard let block = try currentBlock(), block != info.caretCell.block else {
            return [(position, formula.expression)]
        }
        var seen: Set<Int> = []
        return try formula.placements(in: block).compactMap { place in
            guard let index = info.cells.firstIndex(where: { $0.block.contains(row: place.row, col: place.col) }),
                  seen.insert(index).inserted
            else { return nil }
            var target = position
            target.cellPath[0] = CellPathEntry(control: info.control, cell: UInt32(index), paragraph: 0)
            target.scalarOffset = 0
            let text = try session.cellTexts(at: target, block: info.cells[index].block).first?.first??.text ?? ""
            let canReplace = try text.allSatisfy(\.isWhitespace) || session.tableInfo(at: target).hasFormula
            guard canReplace else {
                throw EditNotice.formulaNeedsEmptyCell
            }
            return (target, place.expression)
        }
    }

    private func tableInfo(at position: TextPosition) throws -> TableInfo {
        if let cachedTable, cachedTable.revision == revision, cachedTable.info.holds(position) {
            return cachedTable.info
        }
        let info = try session.tableInfo(at: position)
        cachedTable = (revision, info)
        return info
    }

    /// 화면에 보일 표 상태. 커서가 든 쪽의 셀 자리를 함께 읽고, 블록이 있으면 앞뒤 쪽까지 읽는다.
    private func tableState(caretPage: Int?) -> TableState? {
        guard let position = selection?.focus, position.cellPath.count == 1, let caretPage,
              let info = try? session.tableInfo(at: position)
        else {
            cellBlock = nil
            return nil
        }
        cachedTable = (revision, info)
        let reach = cellBlock == nil ? 0 : 1
        let pages = max(caretPage - reach, 0)...max(min(caretPage + reach, pageCount - 1), caretPage)
        let rects = pages.flatMap { (try? session.tableGeometry(at: position, page: $0)) ?? [] }
        return TableState(info: info, rects: rects, block: try? currentBlock())
    }

    /// 지금 상태를 다시 읽는다. 리비전이 어긋나는 오류가 난 뒤에 쓴다.
    func resync() throws -> EditSnapshot {
        typingRun = nil
        formatRun = nil
        return try snapshot(documentChanged: true, historyEntries: 0, clipboard: nil)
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
        let caret = selection.flatMap { try? session.caretRect(for: $0.focus, atLineEnd: isAtLineEnd) }
        let rects = selection.flatMap { $0.isCollapsed ? nil : try? session.selectionRects(for: $0) } ?? []
        let format = selection == nil || !isEditing ? nil : try? session.formatState(block: currentBlock(), revision: revision)
        list = format?.list ?? ListState()
        style = format?.style ?? StyleState()
        return EditSnapshot(
            sequence: sequence, revision: revision, pageCount: pageCount, pageSizes: sizes,
            selection: selection, caret: caret, selectionRects: rects,
            isComposing: compositionID != nil, canUndo: info.canUndo, canRedo: info.canRedo,
            documentChanged: documentChanged, historyEntries: historyEntries, clipboard: clipboard,
            formatState: format, table: tableState(caretPage: caret?.page),
            inputText: (try? session.inputText(revision: revision)) ?? InputText(), notice: notice, undoName: undoName
        )
    }

    /// 붙일 글자에서 탭과 줄바꿈이 아닌 제어 문자를 뺀다. 문서에 넣을 수 없는 글자들이다.
    static func pastable(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars
            where ["\t", "\n", "\r"].contains(scalar) || scalar.properties.generalCategory != .control
        {
            result.append(scalar)
        }
        return String(result)
    }

    /// 선택 영역의 두 끝을 문서 순서로.
    private static func ordered(_ selection: TextSelection) -> [TextPosition] {
        [selection.anchor, selection.focus].sorted(by: isOrdered)
    }

    private static func isOrdered(_ first: TextPosition, before second: TextPosition) -> Bool {
        (first.section, first.paragraph, first.leafParagraph, first.scalarOffset)
            < (second.section, second.paragraph, second.leafParagraph, second.scalarOffset)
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
        // 저장한 뒤의 편집은 새 묶음으로 올려야 문서가 다시 '수정됨'이 된다.
        typingRun = nil
        formatRun = nil
        // 엔진은 조합 중에 저장하지 못한다. 지금까지 조합한 글자를 확정하고, 입력기가 이어서 보내는 글자가
        // 그 자리를 대신하도록 기억해 둔다. 잊으면 "하"를 조합하다 저장된 뒤 "하한"이 된다.
        if let id = compositionID {
            let outcome = try session.commitComposition(id: id, revision: revision)
            revision = outcome.revision
            compositionID = outcome.compositionId
            selection = outcome.selection
            isAtLineEnd = outcome.atLineEnd
            if outcome.historyChanged { unreportedEntries += 1 }
            savedComposition = compositionStart.map { TextSelection(anchor: $0, focus: outcome.selection.focus) }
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
