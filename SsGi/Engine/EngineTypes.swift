import CoreGraphics
import Foundation

// rhwp 네이티브 ABI 의 JSON 형태를 그대로 옮긴 값 타입들. 필드 이름은 camelCase JSON 과 같다.

/// 표 안으로 한 단계 들어가는 경로 (표 컨트롤 → 셀 → 셀 안 문단).
nonisolated struct CellPathEntry: Codable, Hashable, Sendable {
    var control: UInt32
    var cell: UInt32
    var paragraph: UInt32
}

/// 문서 안의 커서 위치. 오프셋은 UTF-16 이 아니라 커서가 서는 칸 단위다: 유니코드 스칼라 하나와
/// 글자처럼 흐르는 개체 하나(수식, 글자처럼 취급하는 그림·표, 각주 번호…)가 각각 한 칸이다.
nonisolated struct TextPosition: Codable, Hashable, Sendable {
    var section: UInt32
    var paragraph: UInt32
    var scalarOffset: UInt32
    var cellPath: [CellPathEntry]

    static let documentStart = TextPosition(section: 0, paragraph: 0, scalarOffset: 0, cellPath: [])

    /// 이 위치가 든 문단의 번호: 본문이면 본문 문단, 표 셀 안이면 그 셀의 문단.
    var leafParagraph: UInt32 { cellPath.last?.paragraph ?? paragraph }

    var isInTable: Bool { !cellPath.isEmpty }

    /// 같은 구역의 본문끼리, 또는 같은 표 셀 안끼리인지 (엔진은 이 안에서만 선택을 받는다).
    func isInSameContainer(as other: TextPosition) -> Bool {
        guard section == other.section else { return false }
        switch (cellPath.last, other.cellPath.last) {
        case (nil, nil):
            return true
        case let (leaf?, otherLeaf?):
            return paragraph == other.paragraph
                && cellPath.dropLast() == other.cellPath.dropLast()
                && leaf.control == otherLeaf.control && leaf.cell == otherLeaf.cell
        default:
            return false
        }
    }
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
    /// 커서가 저절로 넘어간 줄의 끝에 있다. 같은 오프셋이 다음 줄의 처음이기도 해서 따로 알려 준다.
    var atLineEnd: Bool
}

/// 지우기 키가 글자 대신 한 일.
nonisolated enum DeleteEffect: String, Decodable, Sendable {
    /// 지울 자리에 표·그림 같은 개체가 있어서 먼저 골라만 두었다. 한 번 더 누르면 지운다.
    case objectSelected
    /// 빈 누름틀을 지웠다.
    case fieldRemoved
}

/// 두 번 누르면 낱말, 세 번 누르면 문단을 고른다.
nonisolated enum SelectionUnit: String, Sendable {
    case word
    case paragraph
}

/// 엔진 편집 명령 (NativeEditCommand).
nonisolated enum EditCommand: Sendable, Equatable {
    case moveLeft(extend: Bool)
    case moveRight(extend: Bool)
    case moveUp(extend: Bool)
    case moveDown(extend: Bool)
    case wordLeft(extend: Bool)
    case wordRight(extend: Bool)
    /// 화면에 보이는 줄의 처음·끝.
    case lineStart(extend: Bool)
    case lineEnd(extend: Bool)
    case paragraphStart(extend: Bool)
    case paragraphEnd(extend: Bool)
    /// 문서의 처음·끝. 선택을 늘릴 때는 지금 셀이나 구역 안에서 멈춘다.
    case documentStart(extend: Bool)
    case documentEnd(extend: Bool)
    case deleteBackward
    case deleteForward
    case deleteWordBackward
    case deleteWordForward
    case deleteToLineStart
    case deleteToLineEnd
    case deleteToParagraphEnd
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
        case let .wordLeft(extend): return move("moveWordLeft", extend)
        case let .wordRight(extend): return move("moveWordRight", extend)
        case let .lineStart(extend): return move("home", extend)
        case let .lineEnd(extend): return move("end", extend)
        case let .paragraphStart(extend): return move("paragraphStart", extend)
        case let .paragraphEnd(extend): return move("paragraphEnd", extend)
        case let .documentStart(extend): return move("documentStart", extend)
        case let .documentEnd(extend): return move("documentEnd", extend)
        case .deleteBackward: return ["command": "deleteBackward"]
        case .deleteForward: return ["command": "deleteForward"]
        case .deleteWordBackward: return ["command": "deleteWordBackward"]
        case .deleteWordForward: return ["command": "deleteWordForward"]
        case .deleteToLineStart: return ["command": "deleteToLineStart"]
        case .deleteToLineEnd: return ["command": "deleteToLineEnd"]
        case .deleteToParagraphEnd: return ["command": "deleteToParagraphEnd"]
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

/// 클립보드에 올릴 내용. `html` 은 서식을 살린 붙이기에 쓴다.
nonisolated struct ClipboardContent: Sendable {
    var plain: String
    var html: String?
    /// 엔진이 들고 있는 복사본의 번호. 이 앱 안에서 붙이면 그림·수식·표와 서식까지 그대로 온다.
    var fragment: UInt64?
}

/// 찾기 결과 하나. 표 셀 안 결과는 `position.cellPath` 가 있다.
/// `inCell` 이면 커서를 둘 수 없는 곳(글상자·수식 등)이라 위치가 본문 기준이 아니다.
nonisolated struct SearchMatch: Decodable, Sendable, Equatable {
    var position: TextPosition
    var length: Int
    var inCell: Bool

    var selection: TextSelection {
        var end = position
        end.scalarOffset += UInt32(max(length, 0))
        return TextSelection(anchor: position, focus: end)
    }
}

/// 찾기 한 번의 결과 (본문 결과와 그 강조 영역).
nonisolated struct FindResult: Sendable {
    /// 표·글상자 안을 포함한 전체 개수.
    var total: Int
    /// 이동·강조할 수 있는 본문 결과.
    var matches: [SearchMatch]
    /// `matches` 와 같은 순서의 강조 영역.
    var highlights: [[SelectionRect]]
}

/// 조판 부호(컨트롤) 갈래 하나와 그 개수 (조판 부호 지우기).
nonisolated struct LayoutCodeCount: Decodable, Sendable, Identifiable, Equatable {
    /// 엔진의 갈래 이름 (`table`, `picture`, `footnote` …).
    var kind: String
    var count: Int

    var id: String { kind }

    /// 한컴 한글에서 쓰는 이름.
    var label: String {
        switch kind {
        case "table": "표"
        case "picture": "그림"
        case "shape": "그리기 개체·글상자"
        case "equation": "수식"
        case "footnote": "각주"
        case "endnote": "미주"
        case "header": "머리말"
        case "footer": "꼬리말"
        case "pageNumberPosition": "쪽 번호 위치"
        case "newNumber": "새 번호로 시작"
        case "pageHide": "감추기"
        case "bookmark": "책갈피"
        case "ruby": "덧말"
        case "charOverlap": "글자 겹치기"
        case "hiddenComment": "숨은 설명"
        case "indexMark": "찾아보기 표시"
        case "autoNumber": "번호 넣기"
        default: kind
        }
    }

    var symbol: String {
        switch kind {
        case "table": "tablecells"
        case "picture": "photo"
        case "shape": "square.on.circle"
        case "equation": "function"
        case "footnote", "endnote": "note.text"
        case "header": "rectangle.topthird.inset.filled"
        case "footer": "rectangle.bottomthird.inset.filled"
        case "pageNumberPosition", "autoNumber": "number"
        case "newNumber": "arrow.counterclockwise"
        case "pageHide": "eye.slash"
        case "bookmark": "bookmark"
        case "ruby": "textformat.size.smaller"
        case "charOverlap": "circle.circle"
        case "hiddenComment": "text.bubble"
        case "indexMark": "list.bullet.indent"
        default: "chevron.left.forwardslash.chevron.right"
        }
    }

    /// 지우면 안의 내용까지 사라지는 갈래.
    var removesContent: Bool {
        ["table", "picture", "shape", "equation", "footnote", "endnote", "header", "footer", "hiddenComment"]
            .contains(kind)
    }
}

/// 화면에만 보이는 표시. 인쇄·PDF 에는 나오지 않는다.
nonisolated struct ScreenMarks: Codable, Equatable, Sendable {
    /// 표·그림 같은 개체 표시와 문단 부호.
    var controlCodes = false
    /// 문단 부호만.
    var paragraphMarks = false
    /// 선이 없는 표 테두리를 흐린 선으로.
    var transparentBorders = false
}

/// 쪽 하나의 여백과 본문 영역 (눈금자용, 96dpi 픽셀 = 화면 포인트).
nonisolated struct PageMetrics: Decodable, Sendable, Equatable {
    struct Column: Decodable, Sendable, Equatable {
        var x: Double
        var width: Double
    }

    struct Area: Decodable, Sendable, Equatable {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
    }

    var width: Double
    var height: Double
    var bodyLeft: Double
    var bodyRight: Double
    var headerArea: Area
    var footerArea: Area
    /// 단마다의 가로 위치. 단이 하나면 본문 폭과 같다.
    var columns: [Column]

    /// 본문은 머리말 영역 바로 아래에서 시작해 꼬리말 영역 바로 위에서 끝난다.
    var bodyTop: Double { headerArea.y + headerArea.height }
    var bodyBottom: Double { footerArea.y }
}

nonisolated struct HitTestResult: Decodable, Sendable {
    var position: TextPosition
    var caret: CaretRect?
    /// 저절로 넘어간 줄의 끝을 눌렀다 (`EditOutcome.atLineEnd` 와 같은 뜻).
    var atLineEnd: Bool
}
