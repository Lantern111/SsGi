import Foundation

// 글자 모양과 문단 모양. 이름과 단위가 엔진의 JSON 과 같아서 그대로 주고받는다.

/// 채운 항목만 뜻이 있는 모양 값들. 바꿀 때는 바꿀 항목만, 읽을 때는 고른 곳에 공통인 항목만 채운다.
nonisolated protocol FormatValues: Codable, Equatable, Sendable {}

nonisolated extension FormatValues {
    /// 채운 항목의 이름과 값.
    var json: [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    var keys: Set<String> { Set(json.keys) }

    /// "한 단계 크게"처럼 지금 값에 더하는 변경인지. 이런 변경은 하나로 합치면 안 된다.
    var isRelative: Bool { keys.contains { $0.hasSuffix("Delta") } }
}

// MARK: - 길이

nonisolated protocol LengthScale: Sendable {
    /// 파일에 적는 정수 몇이 1pt 인지.
    static var unitsPerPoint: Double { get }
}

/// 글자 크기는 1/100pt.
nonisolated enum FontScale: LengthScale { static let unitsPerPoint = 100.0 }
/// 문단 여백과 간격은 1/200pt.
nonisolated enum ParagraphScale: LengthScale { static let unitsPerPoint = 200.0 }

/// 포인트로 쓰고 파일의 정수로 저장하는 길이.
nonisolated struct Length<Scale: LengthScale>: Codable, Equatable, Sendable, ExpressibleByFloatLiteral,
    ExpressibleByIntegerLiteral
{
    var points: Double

    init(_ points: Double) { self.points = points }
    init(floatLiteral value: Double) { points = value }
    init(integerLiteral value: Int) { points = Double(value) }

    init(from decoder: Decoder) throws {
        points = try decoder.singleValueContainer().decode(Double.self) / Scale.unitsPerPoint
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Int((points * Scale.unitsPerPoint).rounded()))
    }
}

// MARK: - 글자

/// 글자 모양.
nonisolated struct CharFormat: FormatValues {
    var bold: Bool?
    var italic: Bool?
    var underlineType: UnderlinePosition?
    var strikethrough: Bool?
    var superscript: Bool?
    var `subscript`: Bool?
    /// 글꼴 이름. 바꾸면 모든 언어에, 읽으면 한글 글꼴이다. 문서에 없는 글꼴은 엔진이 추가한다.
    var fontName: String?
    /// 영문·숫자에만 쓰는 글꼴.
    var latinFontName: String?
    var fontSize: Length<FontScale>?
    /// "#RRGGBB"
    var textColor: String?
    /// 형광펜 색 "#RRGGBB". 없으면 "none".
    var shadeColor: String?

    /// 자간 (글자 크기에 대한 %, -50~50).
    var spacing: Int?
    /// 장평 (%, 50~200).
    var ratio: Int?
    /// 상대 크기 (%, 10~250).
    var relativeSize: Int?
    /// 글자 위치 (%, -100~100). 양수가 아래쪽이다.
    var charOffset: Int?
    var kerning: Bool?

    var underlineShape: Int?
    var underlineColor: String?
    var strikeShape: Int?
    var strikeColor: String?
    var outlineType: Int?
    /// 0 없음, 1 비연속(글자와 떨어진 그림자), 2 연속.
    var shadowType: Int?
    /// 그림자 거리 (글자 크기에 대한 %).
    var shadowOffsetX: Int?
    var shadowOffsetY: Int?
    var shadowColor: String?
    var emboss: Bool?
    var engrave: Bool?
    var emphasisDot: Int?

    // 지금 값에서 얼마나 바꿀지. 고른 글자들의 값이 서로 달라도 저마다 그만큼 바뀐다.
    var fontSizeDelta: Length<FontScale>?
    var spacingDelta: Int?
    var ratioDelta: Int?

    var underline: Bool? {
        get { underlineType.map { $0 != .none } }
        set { underlineType = newValue.map { $0 ? .bottom : .none } }
    }

    /// 꾸밈을 모두 뺀 모양. 글꼴과 크기, 글자 색은 그대로 둔다.
    static let plain = CharFormat(
        bold: false, italic: false, underlineType: UnderlinePosition.none, strikethrough: false,
        superscript: false, subscript: false, shadeColor: "none", spacing: 0, ratio: 100, relativeSize: 100,
        charOffset: 0, outlineType: 0, shadowType: 0, emboss: false, engrave: false, emphasisDot: 0
    )
}

nonisolated enum UnderlinePosition: String, Codable, Sendable {
    case none = "None"
    case bottom = "Bottom"
    case top = "Top"
    /// 글자 가운데. 있는 문서에서 보여 주기만 하고, 새로 그을 때는 취소선을 쓴다.
    case center = "Center"

    /// 지금 값과 함께 고를 수 있는 것들.
    static func choices(with current: Self?) -> [Self] {
        [.none, .bottom, .top] + (current == .center ? [.center] : [])
    }

    var label: String {
        switch self {
        case .none: "없음"
        case .bottom: "글자 아래"
        case .top: "글자 위"
        case .center: "글자 가운데"
        }
    }
}

/// 밑줄·취소선의 선 모양 (HWP 의 선 종류 번호).
nonisolated enum LineShape: Int, CaseIterable, Sendable, Identifiable {
    case solid = 0, longDash, dot, dashDot, dashDotDot, longerDash, roundDot, double, thinThick, thickThin, triple, wave,
         doubleWave

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .solid: "실선"
        case .longDash: "긴 점선"
        case .dot: "점선"
        case .dashDot: "일점쇄선"
        case .dashDotDot: "이점쇄선"
        case .longerDash: "파선"
        case .roundDot: "동그란 점선"
        case .double: "이중선"
        case .thinThick: "가는 선과 굵은 선"
        case .thickThin: "굵은 선과 가는 선"
        case .triple: "삼중선"
        case .wave: "물결선"
        case .doubleWave: "이중 물결선"
        }
    }
}

nonisolated enum OutlineShape: Int, CaseIterable, Sendable, Identifiable {
    case none = 0, solid, dot, thick, dash, dashDot, dashDotDot

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .none: "없음"
        case .solid: "실선"
        case .dot: "점선"
        case .thick: "굵은 실선"
        case .dash: "파선"
        case .dashDot: "일점쇄선"
        case .dashDotDot: "이점쇄선"
        }
    }
}

/// 글자 위에 찍는 강조점.
nonisolated enum EmphasisDot: Int, CaseIterable, Sendable, Identifiable {
    case none = 0, filled, hollow, caron, tilde, center, colon

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .none: "없음"
        case .filled: "● 검은 점"
        case .hollow: "○ 흰 점"
        case .caron: "ˇ 꺾쇠"
        case .tilde: "˜ 물결"
        case .center: "･ 가운뎃점"
        case .colon: "： 쌍점"
        }
    }
}

// MARK: - 문단

/// 문단 정렬 (한글의 6가지 정렬).
nonisolated enum ParagraphAlignment: String, Codable, CaseIterable, Sendable, Identifiable {
    case justify
    case left
    case center
    case right
    case distribute
    case split

    var id: String { rawValue }

    var label: String {
        switch self {
        case .justify: "양쪽 정렬"
        case .left: "왼쪽 정렬"
        case .center: "가운데 정렬"
        case .right: "오른쪽 정렬"
        case .distribute: "배분 정렬"
        case .split: "나눔 정렬"
        }
    }

    var symbol: String {
        switch self {
        case .justify: "text.justify"
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        case .distribute: "text.justify.leading"
        case .split: "text.justify.trailing"
        }
    }
}

nonisolated enum LineSpacingType: String, Codable, CaseIterable, Sendable, Identifiable {
    case percent = "Percent"
    case fixed = "Fixed"
    case spaceOnly = "SpaceOnly"
    case minimum = "Minimum"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .percent: "글자에 따라"
        case .fixed: "고정 값"
        case .spaceOnly: "여백만 지정"
        case .minimum: "최소"
        }
    }

    var unit: String { self == .percent ? "%" : "pt" }
}

/// 문단 모양.
nonisolated struct ParaFormat: FormatValues {
    var alignment: ParagraphAlignment?
    var marginLeft: Length<ParagraphScale>?
    var marginRight: Length<ParagraphScale>?
    /// 첫 줄 들여쓰기. 음수면 내어쓰기(둘째 줄부터 들어간다).
    var indent: Length<ParagraphScale>?
    var spacingBefore: Length<ParagraphScale>?
    var spacingAfter: Length<ParagraphScale>?
    var lineSpacingType: LineSpacingType?
    /// `percent` 면 %, 나머지는 1/200pt. 읽고 쓸 때는 `lineSpacingValue` 를 쓴다.
    var lineSpacing: Int?
    /// 한글 줄 나눔: 0 어절, 1 글자.
    var koreanBreakUnit: Int?
    /// 영문 줄 나눔: 0 단어, 1 하이픈, 2 글자.
    var englishBreakUnit: Int?
    var widowOrphan: Bool?
    var keepWithNext: Bool?
    var keepLines: Bool?
    var pageBreakBefore: Bool?
    /// 한 줄에 글자 크기가 섞였을 때: 0 글꼴 기준, 1 위, 2 가운데, 3 아래.
    var verticalAlign: Int?
    /// 글꼴이 정한 높이로 줄 높이를 잡는다.
    var fontLineHeight: Bool?
    var singleLine: Bool?
    var autoSpaceKrEn: Bool?
    var autoSpaceKrNum: Bool?
    /// 줄 간격을 지금 값에서 몇 % 바꿀지.
    var lineSpacingDelta: Int?
    /// 모양 복사로 옮길 목록: 종류와 수준, 가리키는 번호·글머리표 정의. 목록 명령은 `ListAction` 을 쓴다.
    var headType: String?
    var paraLevel: Int?
    var numberingId: Int?

    /// 줄 간격 값 (종류에 따라 % 나 pt).
    var lineSpacingValue: Double? {
        guard let lineSpacing, let lineSpacingType else { return nil }
        return lineSpacingType == .percent ? Double(lineSpacing) : Double(lineSpacing) / ParagraphScale.unitsPerPoint
    }

    static func lineSpacing(_ type: LineSpacingType, _ value: Double) -> ParaFormat {
        let raw = type == .percent ? value : value * ParagraphScale.unitsPerPoint
        return ParaFormat(lineSpacingType: type, lineSpacing: Int(raw.rounded()))
    }

    /// 글자 크기에 대한 % 로 정한 줄 간격. 다른 종류면 nil.
    var lineSpacingPercent: Int? { lineSpacingType == .percent ? lineSpacing : nil }
}

// MARK: - 지금 모양

/// 고른 곳, 또는 커서에서 칠 글자의 모양. 고른 것들의 값이 서로 다른 항목은 nil 이다.
nonisolated struct FormatState: Codable, Sendable, Equatable {
    var char = CharFormat()
    var para = ParaFormat()
    var list = ListState()
    var style = StyleState()
}
