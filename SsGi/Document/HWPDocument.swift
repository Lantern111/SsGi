import Combine
import SwiftUI
import UniformTypeIdentifiers

/// 창 하나에 열린 HWP/HWPX 문서.
///
/// 파일 읽기(`init(configuration:)`)는 백그라운드에서 불릴 수 있어서 원본 바이트만 들고 있고,
/// 엔진 세션은 화면이 뜬 뒤 메인 스레드에서 연다 (rhwp 세션은 스레드에 묶여 있음).
/// SwiftUI는 `snapshot(contentType:)`를 메인 스레드에서 부르므로 `@preconcurrency`로 준수하고,
/// 혹시 다른 스레드에서 불리면 런타임 검사에 걸리게 한다.
@MainActor
final class HWPDocument: @preconcurrency ReferenceFileDocument {
    typealias Snapshot = Data

    nonisolated static let readableContentTypes: [UTType] = [.hwp, .hwpx]
    nonisolated static let writableContentTypes: [UTType] = [.hwpx, .hwp]

    /// 새 문서면 nil.
    let sourceFormat: DocumentFormat?
    let sourceData: Data

    @Published private(set) var session: (any DocumentSession)?
    @Published private(set) var sessionError: String?

    nonisolated init() {
        sourceFormat = nil
        sourceData = Data()
    }

    nonisolated init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let format = DocumentFormat.sniff(data) ?? DocumentFormat(contentType: configuration.contentType) else {
            throw EngineError.unrecognizedFile
        }
        sourceFormat = format
        sourceData = data
    }

    /// 세션은 만든 스레드(메인)에서 닫아야 해서 deinit도 메인 액터에서 돌린다.
    isolated deinit {
        session?.close()
    }

    func openSessionIfNeeded() {
        guard session == nil, sessionError == nil else { return }
        guard let engine = EngineRegistry.current else {
            sessionError = EngineError.engineUnavailable.localizedDescription
            return
        }
        do {
            session = try engine.openSession(data: sourceData, password: nil)
        } catch {
            sessionError = error.localizedDescription
        }
    }

    func snapshot(contentType: UTType) throws -> Data {
        guard let format = DocumentFormat(contentType: contentType) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if let session {
            let prepared = try session.prepareSave(as: format)
            // SwiftUI는 파일을 다 쓴 시점을 알려주지 않아서, 바이트를 받은 즉시 확정한다.
            try session.acknowledgeSave(prepared)
            return prepared.data
        }
        // 엔진이 없어도 같은 형식으로 복제/다른 이름 저장은 원본 그대로 쓸 수 있다.
        if format == sourceFormat, !sourceData.isEmpty {
            return sourceData
        }
        throw EngineError.engineUnavailable
    }

    nonisolated func fileWrapper(snapshot: Data, configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: snapshot)
    }
}
