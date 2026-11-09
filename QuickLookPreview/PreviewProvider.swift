import QuickLookUI
import UniformTypeIdentifiers

/// Finder 에서 스페이스바를 누르면 HWP/HWPX 를 PDF 로 보여준다.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let fileURL = request.fileURL
        let pdf = try await RhwpQuickLook.onEngineThread {
            try RhwpQuickLook.makePDF(from: fileURL)
        }
        let reply = QLPreviewReply(dataOfContentType: .pdf, contentSize: CGSize(width: 800, height: 1100)) { _ in
            pdf
        }
        reply.title = fileURL.lastPathComponent
        return reply
    }
}
