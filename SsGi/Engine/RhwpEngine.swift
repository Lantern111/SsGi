#if canImport(CRhwpNative)
import CoreGraphics
import CRhwpNative
import Foundation

/// rhwp 네이티브 C ABI(`rhwp_native_ffi.h`) 위에 얹은 문서 엔진.
///
/// 모든 호출은 JSON 문자열을 돌려주고, 그 문자열은 `rhwp_string_free`로 풀어야 한다.
/// 렌더링·저장 결과 바이트는 별도 버퍼 핸들로 오며 `rhwp_session_buffer_release`로 푼다.
struct RhwpEngine: DocumentEngine {
    let name = "rhwp"

    func openSession(data: Data, password: String?) throws -> any DocumentSession {
        let passwordData = Data((password ?? "").utf8)
        let response = try data.withUnsafeBytes { document in
            try passwordData.withUnsafeBytes { secret in
                try RhwpFFI.call {
                    rhwp_session_open(
                        document.bindMemory(to: UInt8.self).baseAddress, document.count,
                        secret.bindMemory(to: UInt8.self).baseAddress, secret.count
                    )
                }
            }
        }
        guard let handle = (response["handle"] as? NSNumber)?.uint64Value else {
            throw RhwpError.invalidResponse
        }
        let pageCount = (response["pageCount"] as? NSNumber)?.intValue ?? 0
        return RhwpSession(handle: handle, pageCount: pageCount)
    }
}

final class RhwpSession: DocumentSession {
    private let handle: UInt64
    private(set) var pageCount: Int
    private var isClosed = false

    init(handle: UInt64, pageCount: Int) {
        self.handle = handle
        self.pageCount = pageCount
    }

    var isDirty: Bool {
        (try? request(["op": "info"])["isDirty"] as? Bool) ?? false
    }

    func pageSize(_ index: Int) throws -> CGSize {
        let result = try request(["op": "pageSize", "page": index])
        guard let size = result["size"] as? [String: Any],
              let width = (size["width"] as? NSNumber)?.doubleValue,
              let height = (size["height"] as? NSNumber)?.doubleValue
        else {
            throw RhwpError.invalidResponse
        }
        return CGSize(width: width, height: height)
    }

    func renderPage(_ index: Int, scale: CGFloat) throws -> CGImage {
        let frame = try request(["op": "render", "page": index, "scale": Double(scale)])
        let buffer = try frame.uint64("buffer")
        defer { RhwpFFI.releaseBuffer(buffer) }

        let width = try frame.int("width")
        let height = try frame.int("height")
        let stride = try frame.int("stride")
        let pixels = try RhwpFFI.copyBuffer(buffer, byteLength: try frame.int("byteLength"))

        // rgba8Premultiplied, sRGB: 메모리 순서 R,G,B,A
        guard let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(
                  width: width, height: height,
                  bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
                      .union(.byteOrder32Big),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              )
        else {
            throw RhwpError.invalidResponse
        }
        return image
    }

    func prepareSave(as format: DocumentFormat) throws -> PreparedSave {
        let result = try request(["op": "prepareSave", "format": format.rawValue])
        let buffer = try result.uint64("buffer")
        defer { RhwpFFI.releaseBuffer(buffer) }
        let data = try RhwpFFI.copyBuffer(buffer, byteLength: try result.int("byteLength"))

        guard let token = result["token"] else { throw RhwpError.invalidResponse }
        let tokenJSON = try JSONSerialization.data(withJSONObject: token, options: .fragmentsAllowed)
        return PreparedSave(
            data: data,
            token: String(decoding: tokenJSON, as: UTF8.self),
            format: format,
            contentLossWarnings: Self.warnings(from: result["report"])
        )
    }

    func acknowledgeSave(_ save: PreparedSave) throws {
        _ = try request(["op": "acknowledgeSave", "token": try Self.decodeToken(save.token)])
    }

    func cancelSave(_ save: PreparedSave) throws {
        _ = try request(["op": "cancelSave", "token": try Self.decodeToken(save.token)])
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        _ = try? RhwpFFI.call { rhwp_session_close(handle) }
    }

    // MARK: - Private

    private func request(_ body: [String: Any]) throws -> [String: Any] {
        let json = try JSONSerialization.data(withJSONObject: body)
        return try json.withUnsafeBytes { bytes in
            try RhwpFFI.call {
                rhwp_session_request(handle, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
            }
        }
    }

    private static func decodeToken(_ token: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(token.utf8), options: .fragmentsAllowed)
    }

    /// ContentLossReport: `{"count":0,"losses":[...],"outputFormat":"hwpx","schemaVersion":1}`.
    /// 손실 항목의 세부 구조는 아직 확인하지 못해서, `losses` 안의 문자열을 모아서 보여준다.
    private static func warnings(from report: Any?) -> [String] {
        guard let losses = (report as? [String: Any])?["losses"] as? [Any] else { return [] }
        var messages: [String] = []
        func collect(_ value: Any) {
            switch value {
            case let text as String: messages.append(text)
            case let list as [Any]: list.forEach(collect)
            case let object as [String: Any]: object.values.forEach(collect)
            default: break
            }
        }
        losses.forEach(collect)
        return messages
    }
}

nonisolated enum RhwpError: LocalizedError {
    case nullResponse
    case invalidResponse
    case failed(code: String, message: String)

    var errorDescription: String? {
        switch self {
        case .nullResponse, .invalidResponse:
            "rhwp 엔진이 알 수 없는 응답을 돌려줬어요."
        case let .failed(code, message):
            "rhwp 엔진 오류 (\(code)): \(message)"
        }
    }
}

private enum RhwpFFI {
    /// C 함수가 돌려준 JSON 문자열을 파싱하고 해제한다. `ok`가 false면 오류로 던진다.
    static func call(_ body: () -> UnsafeMutablePointer<CChar>?) throws -> [String: Any] {
        guard let pointer = body() else { throw RhwpError.nullResponse }
        defer { rhwp_string_free(pointer) }

        let data = Data(bytes: pointer, count: strlen(pointer))
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ok = object["ok"] as? Bool
        else {
            throw RhwpError.invalidResponse
        }
        guard ok else {
            throw RhwpError.failed(
                code: object["code"] as? String ?? "unknown",
                message: object["error"] as? String ?? "요청이 실패했어요."
            )
        }
        return object
    }

    static func copyBuffer(_ buffer: UInt64, byteLength: Int) throws -> Data {
        guard byteLength > 0 else { return Data() }
        var data = Data(count: byteLength)
        _ = try data.withUnsafeMutableBytes { destination in
            try call {
                rhwp_session_buffer_copy(buffer, destination.bindMemory(to: UInt8.self).baseAddress, byteLength)
            }
        }
        return data
    }

    static func releaseBuffer(_ buffer: UInt64) {
        _ = try? call { rhwp_session_buffer_release(buffer) }
    }
}

private extension Dictionary where Key == String, Value == Any {
    func int(_ key: String) throws -> Int {
        guard let value = (self[key] as? NSNumber)?.intValue else { throw RhwpError.invalidResponse }
        return value
    }

    func uint64(_ key: String) throws -> UInt64 {
        guard let value = (self[key] as? NSNumber)?.uint64Value else { throw RhwpError.invalidResponse }
        return value
    }
}
#endif
