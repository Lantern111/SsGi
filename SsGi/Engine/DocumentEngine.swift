import CoreGraphics
import Foundation

/// 문서 엔진(rhwp)과 앱 사이의 경계.
///
/// rhwp 네이티브 ABI 규칙을 그대로 따른다:
/// - 세션 핸들은 만든 OS 스레드에서만 쓸 수 있다. 그래서 세션은 `EngineThread` 에서만 만들고 쓴다.
/// - 편집 요청에는 현재 문서 리비전을 함께 보내고, 결과로 새 리비전과 선택 영역을 받는다.
/// - 저장은 prepare → (파일 쓰기) → acknowledge/cancel 3단계다.
nonisolated protocol DocumentEngine {
    var name: String { get }
    /// `data`가 비어 있으면 빈 새 문서를 만든다. 엔진 스레드에서 불러야 한다.
    func openSession(data: Data, password: String?) throws -> any DocumentSession
    /// 디스크의 문서 파일을 PDF로 내보낸다. `page` 가 nil 이면 전체.
    func exportPDF(input: URL, output: URL, page: Int?) throws
}

/// 열린 문서 하나. 모든 메서드는 엔진 스레드에서만 부른다.
nonisolated protocol DocumentSession: AnyObject {
    func info() throws -> DocumentInfo
    /// 페이지 크기 (96dpi 픽셀 = 화면 포인트로 그대로 쓴다).
    func pageSize(_ index: Int) throws -> CGSize
    /// `scale` 1.0 = 96dpi. 레티나 화면에서 100% 는 2.0 이다.
    func renderPage(_ index: Int, scale: CGFloat) throws -> CGImage

    /// 쪽의 여백·본문 영역·단 위치.
    func pageMetrics(_ index: Int) throws -> PageMetrics
    /// 화면에만 보이는 표시를 켜고 끈다. 문서도 리비전도 바뀌지 않으므로 화면은 직접 다시 그려야 한다.
    func setScreenMarks(_ marks: ScreenMarks) throws

    func hitTest(page: Int, x: Double, y: Double) throws -> HitTestResult
    /// `atLineEnd` 면 다음 줄의 처음이 아니라 저절로 넘어간 앞줄의 끝에 그린다.
    func caretRect(for position: TextPosition, atLineEnd: Bool) throws -> CaretRect?
    func selectionRects(for selection: TextSelection) throws -> [SelectionRect]

    func beginEdit(selection: TextSelection, revision: UInt64) throws -> EditOutcome
    func setSelection(_ selection: TextSelection, atLineEnd: Bool, revision: UInt64) throws -> EditOutcome
    /// 위치가 든 낱말이나 문단.
    func selection(of unit: SelectionUnit, at position: TextPosition) throws -> TextSelection
    func replaceSelection(with text: String, revision: UInt64) throws -> EditOutcome
    func pasteText(_ text: String, revision: UInt64) throws -> EditOutcome
    func beginComposition(revision: UInt64) throws -> EditOutcome
    func updateComposition(id: UInt64, text: String, revision: UInt64) throws -> EditOutcome
    func commitComposition(id: UInt64, revision: UInt64) throws -> EditOutcome
    func cancelComposition(id: UInt64, revision: UInt64) throws -> EditOutcome
    func execute(_ command: EditCommand, preferredX: Double?, revision: UInt64) throws
        -> (outcome: EditOutcome, preferredX: Double?, effect: DeleteEffect?)
    func undo(revision: UInt64) throws -> EditOutcome
    func redo(revision: UInt64) throws -> EditOutcome
    /// 선택한 내용을 돌려준다 (일반 텍스트 + 서식을 담은 HTML).
    func copySelection(revision: UInt64) throws -> ClipboardContent
    /// 선택한 내용을 돌려주고 지운다.
    func cutSelection(revision: UInt64) throws -> (content: ClipboardContent, outcome: EditOutcome?)
    /// HTML 을 서식을 살려 붙인다.
    func pasteHtml(_ html: String, revision: UInt64) throws -> EditOutcome
    /// 이 앱에서 마지막으로 복사한 문단들을 개체와 서식째 붙인다. 그 뒤에 다른 것을 복사했으면 오류다.
    func pasteFragment(_ id: UInt64, revision: UInt64) throws -> EditOutcome

    /// 선택한 글자의 모양을 바꾼다 (실행 취소 한 단위). `block` 을 주면 그 셀들의 글자 전체에 적용한다.
    /// 커서만 있으면 다음에 칠 글자의 모양을 미리 바꿔 둔다.
    func applyCharFormat(_ change: CharFormat, block: CellBlock?, revision: UInt64) throws -> EditOutcome
    /// 선택 영역이 걸친 문단들의 모양을 바꾼다 (실행 취소 한 단위). `block` 을 주면 그 셀들의 문단 전체에 적용한다.
    func applyParaFormat(_ change: ParaFormat, block: CellBlock?, revision: UInt64) throws -> EditOutcome

    /// 글머리표와 문단 번호 (실행 취소 한 단위). 바뀐 것이 없으면 기록도 남지 않는다.
    func list(_ action: ListAction, block: CellBlock?, revision: UInt64) throws -> EditOutcome

    /// 스타일 (실행 취소 한 단위). 바뀐 것이 없으면 기록도 남지 않는다.
    func style(_ action: StyleAction, block: CellBlock?, revision: UInt64) throws -> EditOutcome
    /// 문서의 스타일과 그 모양, 쓰는 문단 수.
    func styleSheet() throws -> StyleSheet

    /// 방금 한 편집을 그 앞 편집과 실행 취소 한 단위로 묶는다 (이어서 친 글자를 낱말 단위로 되돌리기 위해).
    func mergeLastEdits(revision: UInt64) throws -> EditOutcome

    /// 표 만들기·편집 (실행 취소 한 단위). `block` 이 없으면 커서가 든 셀에 실행한다.
    func table(_ action: TableAction, block: CellBlock?, revision: UInt64) throws -> EditOutcome
    /// 위치가 든 바깥 표의 구조. 표 밖이거나 표 안의 표면 오류다.
    func tableInfo(at position: TextPosition) throws -> TableInfo
    /// 위치가 든 표에서 그 쪽에 놓인 셀들의 자리.
    func tableGeometry(at position: TextPosition, page: Int) throws -> [CellRect]
    /// 셀 블록의 글. 병합 셀이 덮은 자리는 nil.
    func cellTexts(at position: TextPosition, block: CellBlock) throws -> [[CellText?]]
    /// 선택 영역이나 셀 블록의 공통 모양. 커서만 있으면 거기서 칠 글자의 모양이다.
    func formatState(block: CellBlock?, revision: UInt64) throws -> FormatState
    /// 커서 둘레의 글 (입력기용). 선택이 여러 문단에 걸치면 커서만 알려 준다.
    func inputText(revision: UInt64) throws -> InputText

    /// 문서 전체에서 글자를 찾는다 (문서 순서).
    func searchAll(_ text: String, caseSensitive: Bool) throws -> [SearchMatch]
    /// 조판 부호 지우기: 본문에 든 조판 부호를 갈래별로 센다 (0개인 갈래는 빠진다).
    func layoutCodeSummary() throws -> [LayoutCodeCount]
    /// 고른 갈래의 조판 부호를 문서 전체 본문에서 지운다 (실행 취소 한 단위).
    func deleteLayoutCodes(_ kinds: [String], revision: UInt64) throws -> EditOutcome

    /// 문서 전체에서 모두 바꾼다 (실행 취소 한 단위).
    func replaceAll(_ text: String, with replacement: String, caseSensitive: Bool, revision: UInt64) throws
        -> EditOutcome

    func prepareSave(as format: DocumentFormat) throws -> PreparedSave
    func acknowledgeSave(_ save: PreparedSave) throws
    func cancelSave(_ save: PreparedSave) throws
    func close()
}

nonisolated extension DocumentSession {
    func caretRect(for position: TextPosition) throws -> CaretRect? {
        try caretRect(for: position, atLineEnd: false)
    }

    func setSelection(_ selection: TextSelection, revision: UInt64) throws -> EditOutcome {
        try setSelection(selection, atLineEnd: false, revision: revision)
    }

    func applyCharFormat(_ change: CharFormat, revision: UInt64) throws -> EditOutcome {
        try applyCharFormat(change, block: nil, revision: revision)
    }

    func applyParaFormat(_ change: ParaFormat, revision: UInt64) throws -> EditOutcome {
        try applyParaFormat(change, block: nil, revision: revision)
    }
}

/// 엔진이 직렬화한 저장 결과. 디스크에 쓴 뒤 acknowledge 해야 dirty 상태가 풀린다.
nonisolated struct PreparedSave: Sendable {
    let data: Data
    /// 엔진이 발급한 저장 토큰. 엔진마다 형태가 달라서 그대로 되돌려줄 JSON 문자열로 들고 있다.
    let token: String
    let format: DocumentFormat
    /// 저장하면서 빠지는 요소에 대한 엔진의 경고 (HWPX ContentLossReport).
    let contentLossWarnings: [String]
}

enum EngineRegistry {
    /// rhwp 네이티브 라이브러리(scripts/build-rhwp.sh)가 있으면 rhwp 엔진을 쓴다.
    nonisolated static var current: (any DocumentEngine)? {
        #if canImport(CRhwpNative)
        RhwpEngine()
        #else
        nil
        #endif
    }
}

nonisolated enum EngineError: LocalizedError {
    case engineUnavailable
    case unrecognizedFile
    case notReady

    var errorDescription: String? {
        switch self {
        case .engineUnavailable:
            "문서 엔진(rhwp)이 아직 연결되지 않아서 이 작업을 할 수 없어요."
        case .unrecognizedFile:
            "HWP 또는 HWPX 문서가 아니에요."
        case .notReady:
            "문서를 아직 여는 중이에요. 잠시 뒤에 다시 해 주세요."
        }
    }
}
