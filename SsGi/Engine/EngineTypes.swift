import CoreGraphics
import Foundation

// rhwp 네이티브 ABI 의 JSON 형태를 그대로 옮긴 값 타입들. 필드 이름은 camelCase JSON 과 같다.

/// 표 안으로 한 단계 들어가는 경로 (표 컨트롤 → 셀 → 셀 안 문단).
nonisolated struct CellPathEntry: Codable, Hashable, Sendable {
    var control: UInt32
    var cell: UInt32
    var paragraph: UInt32
}

/// 문서 안의 글자 위치. 오프셋은 UTF-16 이 아니라 유니코드 스칼라 단위다.
nonisolated struct TextPosition: Codable, Hashable, Sendable {
    var section: UInt32
    var paragraph: UInt32
    var scalarOffset: UInt32
    var cellPath: [CellPathEntry]

    static let documentStart = TextPosition(section: 0, paragraph: 0, scalarOffset: 0, cellPath: [])
}

nonisolated struct TextSelection: Codable, Hashable, Sendable {
    var anchor: TextPosition
    var focus: TextPosition

    var isCollapsed: Bool { anchor == focus }

    static func caret(at position: TextPosition) -> TextSelection {
        TextSelection(anchor: position, focus: position)
    }
}

/// 페이지 안 좌표 (96dpi 픽셀 = 화면 포인트).
nonisolated struct CaretRect: Codable, Hashable, Sendable {
    var page: Int
    var x: Double
    var y: Double
    var height: Double
}

nonisolated struct PageBounds: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

nonisolated struct SelectionRect: Codable, Hashable, Sendable {
    var page: Int
    var bounds: PageBounds
}

/// 편집 요청 하나의 결과.
nonisolated struct EditOutcome: Decodable, Sendable {
    var revision: UInt64
    var selection: TextSelection
    var documentChanged: Bool
    var historyChanged: Bool
    var compositionId: UInt64?
}

/// 엔진 편집 명령 (NativeEditCommand).
nonisolated enum EditCommand: Sendable, Equatable {
    case moveLeft(extend: Bool)
    case moveRight(extend: Bool)
    case moveUp(extend: Bool)
    case moveDown(extend: Bool)
    case lineStart(extend: Bool)
    case lineEnd(extend: Bool)
    case deleteBackward
    case deleteForward
    case splitParagraph
    case selectAll

    var isVertical: Bool {
        switch self {
        case .moveUp, .moveDown: true
        default: false
        }
    }

    func json(preferredX: Double?) -> [String: Any] {
        func move(_ name: String, _ extend: Bool) -> [String: Any] {
            ["command": name, "extendSelection": extend]
        }
        func vertical(_ name: String, _ extend: Bool) -> [String: Any] {
            var json: [String: Any] = ["command": name, "extendSelection": extend]
            json["preferredX"] = preferredX ?? NSNull()
            return json
        }
        switch self {
        case let .moveLeft(extend): return move("moveLeft", extend)
        case let .moveRight(extend): return move("moveRight", extend)
        case let .moveUp(extend): return vertical("moveUp", extend)
        case let .moveDown(extend): return vertical("moveDown", extend)
        case let .lineStart(extend): return move("home", extend)
        case let .lineEnd(extend): return move("end", extend)
        case .deleteBackward: return ["command": "deleteBackward"]
        case .deleteForward: return ["command": "deleteForward"]
        case .splitParagraph: return ["command": "splitParagraph"]
        case .selectAll: return ["command": "selectAll"]
        }
    }
}

nonisolated struct DocumentInfo: Decodable, Sendable {
    var pageCount: Int
    var revision: UInt64
    var canUndo: Bool
    var canRedo: Bool
    var isDirty: Bool
}

nonisolated struct HitTestResult: Decodable, Sendable {
    var position: TextPosition
    var caret: CaretRect?
}
