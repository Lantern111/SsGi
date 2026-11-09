import CoreGraphics
import Foundation

/// 문서 엔진(rhwp)과 앱 사이의 경계.
///
/// rhwp 네이티브 ABI 규칙을 그대로 따른다:
/// - 세션 핸들은 만든 OS 스레드에서만 쓸 수 있어서, 세션은 메인 스레드에서만 다룬다.
/// - 저장은 prepare → (파일 쓰기) → acknowledge/cancel 3단계다.
protocol DocumentEngine {
    var name: String { get }
    /// `data`가 비어 있으면 빈 새 문서를 만든다.
    func openSession(data: Data, password: String?) throws -> any DocumentSession
}

protocol DocumentSession: AnyObject {
    var pageCount: Int { get }
    var isDirty: Bool { get }
    func renderPage(_ index: Int, scale: CGFloat) throws -> CGImage
    func prepareSave(as format: DocumentFormat) throws -> PreparedSave
    func acknowledgeSave(_ save: PreparedSave) throws
    func cancelSave(_ save: PreparedSave) throws
    func close()
}

/// 엔진이 직렬화한 저장 결과. 디스크에 쓴 뒤 acknowledge 해야 dirty 상태가 풀린다.
nonisolated struct PreparedSave: Sendable {
    let data: Data
    let token: String
    let format: DocumentFormat
    /// 저장하면서 빠지는 요소에 대한 엔진의 경고 (HWPX ContentLossReport).
    let contentLossWarnings: [String]
}

enum EngineRegistry {
    /// rhwp 네이티브 라이브러리(RhwpNative.xcframework)를 링크하면 여기서 엔진을 돌려준다.
    static var current: (any DocumentEngine)? { nil }
}

nonisolated enum EngineError: LocalizedError {
    case engineUnavailable
    case unrecognizedFile

    var errorDescription: String? {
        switch self {
        case .engineUnavailable:
            "문서 엔진(rhwp)이 아직 연결되지 않아서 이 작업을 할 수 없어요."
        case .unrecognizedFile:
            "HWP 5.0 또는 HWPX 문서가 아니에요."
        }
    }
}
