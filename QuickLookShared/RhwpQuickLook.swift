import CoreGraphics
import Foundation
#if canImport(CRhwpNative)
import CRhwpNative
#endif

/// Quick Look 확장에서 쓰는 rhwp 호출 모음.
///
/// rhwp 는 레이아웃 재귀가 깊어서, 기본 스택이 작은 Swift 동시성 스레드 대신
/// 스택을 넉넉히 잡은 전용 스레드에서 돌린다. 세션도 그 스레드 안에서 열고 닫는다.
enum RhwpQuickLook {
    nonisolated static func onEngineThread<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                continuation.resume(with: Result { try work() })
            }
            thread.stackSize = 16 << 20
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    #if canImport(CRhwpNative)
    /// 문서 전체를 PDF 로 바꾼다 (텍스트가 선택되는 벡터 PDF).
    nonisolated static func makePDF(from input: URL) throws -> Data {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SsGiQuickLook-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let output = folder.appendingPathComponent("preview.pdf")
        _ = try input.path.withCString { inputPath in
            try output.path.withCString { outputPath in
                try call { rhwp_export_pdf_direct(inputPath, outputPath, -1) }
            }
        }
        return try Data(contentsOf: output)
    }

    /// 첫 페이지를 `maxSize`(픽셀) 안에 들어가게 그린다.
    nonisolated static func renderFirstPage(of input: URL, fitting maxSize: CGSize) throws -> CGImage {
        let data = try Data(contentsOf: input)
        let opened = try data.withUnsafeBytes { bytes in
            try call { rhwp_session_open(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, nil, 0) }
        }
        guard let handle = (opened["handle"] as? NSNumber)?.uint64Value else { throw QuickLookError.invalidResponse }
        defer { _ = try? call { rhwp_session_close(handle) } }

        let size = try request(handle, ["op": "pageSize", "page": 0])["size"] as? [String: Any]
        let width = (size?["width"] as? NSNumber)?.doubleValue ?? 794
        let height = (size?["height"] as? NSNumber)?.doubleValue ?? 1123
        let scale = min(maxSize.width / width, maxSize.height / height, 4)

        let frame = try request(handle, ["op": "render", "page": 0, "scale": max(scale, 0.1)])
        guard let buffer = (frame["buffer"] as? NSNumber)?.uint64Value,
              let pixelWidth = (frame["width"] as? NSNumber)?.intValue,
              let pixelHeight = (frame["height"] as? NSNumber)?.intValue,
              let stride = (frame["stride"] as? NSNumber)?.intValue,
              let byteLength = (frame["byteLength"] as? NSNumber)?.intValue
        else { throw QuickLookError.invalidResponse }
        defer { _ = try? call { rhwp_session_buffer_release(buffer) } }

        var pixels = Data(count: byteLength)
        _ = try pixels.withUnsafeMutableBytes { destination in
            try call { rhwp_session_buffer_copy(buffer, destination.bindMemory(to: UInt8.self).baseAddress, byteLength) }
        }
        guard let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(
                  width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                  bytesPerRow: stride, space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
                      .union(.byteOrder32Big),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              )
        else { throw QuickLookError.invalidResponse }
        return image
    }

    // MARK: - FFI

    nonisolated private static func request(_ handle: UInt64, _ body: [String: Any]) throws -> [String: Any] {
        let json = try JSONSerialization.data(withJSONObject: body)
        return try json.withUnsafeBytes { bytes in
            try call { rhwp_session_request(handle, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count) }
        }
    }

    nonisolated private static func call(_ body: () -> UnsafeMutablePointer<CChar>?) throws -> [String: Any] {
        guard let pointer = body() else { throw QuickLookError.invalidResponse }
        defer { rhwp_string_free(pointer) }
        let data = Data(bytes: pointer, count: strlen(pointer))
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw QuickLookError.invalidResponse
        }
        guard object["ok"] as? Bool == true else {
            throw QuickLookError.engine(object["error"] as? String ?? "rhwp 오류")
        }
        return object
    }
    #else
    // rhwp 라이브러리(scripts/build-rhwp.sh)가 없으면 미리보기를 만들 수 없다.
    nonisolated static func makePDF(from input: URL) throws -> Data {
        throw QuickLookError.engine("rhwp 엔진이 연결되지 않았어요.")
    }

    nonisolated static func renderFirstPage(of input: URL, fitting maxSize: CGSize) throws -> CGImage {
        throw QuickLookError.engine("rhwp 엔진이 연결되지 않았어요.")
    }
    #endif
}

nonisolated enum QuickLookError: LocalizedError {
    case invalidResponse
    case engine(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: "rhwp 엔진이 알 수 없는 응답을 돌려줬어요."
        case let .engine(message): message
        }
    }
}
