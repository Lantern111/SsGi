import AppKit
import QuickLookThumbnailing

/// Finder 아이콘·미리보기 막대에 문서 첫 페이지를 보여준다.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(
        for request: QLFileThumbnailRequest,
        _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {
        let fileURL = request.fileURL
        let maxSize = request.maximumSize
        let pixelSize = CGSize(width: maxSize.width * request.scale, height: maxSize.height * request.scale)

        Task {
            do {
                let image = try await RhwpQuickLook.onEngineThread {
                    try RhwpQuickLook.renderFirstPage(of: fileURL, fitting: pixelSize)
                }
                // 이미지 비율을 유지한 채 요청한 크기 안에 맞춘다.
                let aspect = CGFloat(image.width) / CGFloat(image.height)
                var size = maxSize
                if aspect > maxSize.width / maxSize.height {
                    size.height = maxSize.width / aspect
                } else {
                    size.width = maxSize.height * aspect
                }
                let reply = QLThumbnailReply(contextSize: size) { context in
                    context.interpolationQuality = .high
                    context.draw(image, in: CGRect(origin: .zero, size: size))
                    return true
                }
                handler(reply, nil)
            } catch {
                handler(nil, error)
            }
        }
    }
}
