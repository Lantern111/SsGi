import Foundation
import UniformTypeIdentifiers

nonisolated extension UTType {
    /// 한컴 뷰어가 등록하는 식별자를 그대로 가져다 쓴다 (Config/Info.plist의 UTImportedTypeDeclarations).
    static let hwp = UTType(importedAs: "com.haansoft.hancomofficeviewer.mac.hwp")
    static let hwpx = UTType(importedAs: "com.haansoft.hancomofficeviewer.mac.hwpx")
}

/// SsGi가 다루는 문서 형식.
nonisolated enum DocumentFormat: String, CaseIterable, Sendable {
    case hwp
    case hwpx

    var contentType: UTType {
        switch self {
        case .hwp: .hwp
        case .hwpx: .hwpx
        }
    }

    var displayName: String {
        switch self {
        case .hwp: "HWP (한글 바이너리)"
        case .hwpx: "HWPX (개방형 XML)"
        }
    }

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "hwp": self = .hwp
        case "hwpx": self = .hwpx
        default: return nil
        }
    }

    init?(contentType: UTType) {
        if contentType.conforms(to: .hwpx) {
            self = .hwpx
        } else if contentType.conforms(to: .hwp) {
            self = .hwp
        } else {
            return nil
        }
    }

    /// 확장자가 틀린 파일도 있어서 앞부분 바이트로 실제 형식을 판별한다.
    static func sniff(_ data: Data) -> DocumentFormat? {
        let head = data.prefix(128)
        // HWP 5.0: OLE 복합 파일(CFB) 서명
        let cfbSignature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
        if head.starts(with: cfbSignature) {
            return .hwp
        }
        // HWP 3.x: "HWP Document File V3.00" 로 시작하는 옛 바이너리
        if head.starts(with: Data("HWP Document File".utf8)) {
            return .hwp
        }
        // HWPX: ZIP 컨테이너, 첫 항목 mimetype = "application/hwp+zip"
        let zipSignature: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
        if head.starts(with: zipSignature),
           head.range(of: Data("application/hwp+zip".utf8)) != nil {
            return .hwpx
        }
        return nil
    }
}
