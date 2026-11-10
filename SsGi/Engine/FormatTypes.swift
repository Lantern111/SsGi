import Foundation

/// 글자 모양 변경. 바꿀 항목만 채운다 (rhwp `applyCharFormat` 키와 같다).
nonisolated struct CharFormatChange: Sendable, Equatable {
    var bold: Bool?
    var italic: Bool?
    var underline: Bool?
    var strikethrough: Bool?
    var isSuperscript: Bool?
    var isSubscript: Bool?
    /// 글꼴 이름. 엔진이 문서 글꼴 목록에서 찾거나 추가한다.
    var fontName: String?
    /// 포인트(pt).
    var fontSize: Double?
    /// "#RRGGBB"
    var textColor: String?
    /// 형광펜 색 "#RRGGBB". 지우려면 "none".
    var shadeColor: String?

    /// 같은 선택 영역에 연달아 들어온 변경은 하나로 합친다 (뒤의 값이 이긴다).
    func merged(with later: CharFormatChange) -> CharFormatChange {
        CharFormatChange(
            bold: later.bold ?? bold,
            italic: later.italic ?? italic,
            underline: later.underline ?? underline,
            strikethrough: later.strikethrough ?? strikethrough,
            isSuperscript: later.isSuperscript ?? isSuperscript,
            isSubscript: later.isSubscript ?? isSubscript,
            fontName: later.fontName ?? fontName,
            fontSize: later.fontSize ?? fontSize,
            textColor: later.textColor ?? textColor,
            shadeColor: later.shadeColor ?? shadeColor
        )
    }
}

/// 문단 정렬 (한글의 6가지 정렬).
nonisolated enum ParagraphAlignment: String, CaseIterable, Sendable, Identifiable {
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

/// 문단 모양 변경. 바꿀 항목만 채운다 (rhwp `applyParaFormat` 키와 같다).
nonisolated struct ParaFormatChange: Sendable, Equatable {
    var alignment: ParagraphAlignment?
    /// 줄 간격 (글자 크기에 대한 %).
    var lineSpacingPercent: Int?

    func merged(with later: ParaFormatChange) -> ParaFormatChange {
        ParaFormatChange(
            alignment: later.alignment ?? alignment,
            lineSpacingPercent: later.lineSpacingPercent ?? lineSpacingPercent
        )
    }
}

/// 커서·선택 위치의 현재 서식 (서식 도구 모음 표시용).
nonisolated struct FormatState: Sendable, Equatable {
    var bold = false
    var italic = false
    var underline = false
    var strikethrough = false
    var isSuperscript = false
    var isSubscript = false
    var fontName: String?
    /// 포인트(pt).
    var fontSize: Double?
    /// "#RRGGBB"
    var textColor: String?
    /// 형광펜 색 (없으면 nil)
    var shadeColor: String?
    var alignment: ParagraphAlignment?
    var lineSpacingPercent: Int?
}

extension CharFormatChange {
    /// 모양 복사: 지금 서식을 그대로 옮길 변경으로 만든다.
    nonisolated init(copying state: FormatState) {
        self.init(
            bold: state.bold, italic: state.italic, underline: state.underline,
            strikethrough: state.strikethrough, isSuperscript: state.isSuperscript,
            isSubscript: state.isSubscript, fontName: state.fontName, fontSize: state.fontSize,
            textColor: state.textColor, shadeColor: state.shadeColor ?? "none"
        )
    }
}

extension ParaFormatChange {
    nonisolated init(copying state: FormatState) {
        self.init(alignment: state.alignment, lineSpacingPercent: state.lineSpacingPercent)
    }
}
