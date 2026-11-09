import Combine
import SwiftUI
import UniformTypeIdentifiers

/// 창 하나에 열린 HWP/HWPX 문서.
///
/// 파일 읽기(`init(configuration:)`)는 백그라운드에서 불릴 수 있어서 원본 바이트만 들고 있고,
/// 편집기(엔진 세션)는 화면이 뜬 뒤에 연다.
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

    @Published private(set) var editor: DocumentEditor?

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

    /// 엔진 세션은 엔진 스레드에 있으니 그쪽에서 닫도록 맡긴다.
    isolated deinit {
        editor?.close()
    }

    func openEditorIfNeeded(undoManager: UndoManager?, displayName: String) {
        guard editor == nil else { return }
        let editor = DocumentEditor()
        editor.undoManager = undoManager
        editor.displayName = displayName
        self.editor = editor
        let data = sourceData
        Task { await editor.open(data: data) }
    }

    func snapshot(contentType: UTType) throws -> Data {
        guard let format = DocumentFormat(contentType: contentType) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if let editor, editor.isReady {
            return try editor.saveSnapshot(as: format)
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
