import Foundation

// 글머리표와 문단 번호. 이름이 엔진의 JSON 과 같아서 그대로 주고받는다.

// MARK: - 번호 모양

/// 번호 종류 (한글문서파일형식 표 41 의 코드).
nonisolated enum NumberStyle: Int, CaseIterable, Sendable, Identifiable {
    case digit = 0, circledDigit, romanUpper, romanLower, latinUpper, latinLower, circledLatinUpper, circledLatinLower,
         hangul, circledHangul, jamo, circledJamo, hangulNumber, hanjaNumber, circledHanja, decagon, hanjaDecagon

    var id: Int { rawValue }

    private var samples: [String] {
        switch self {
        case .digit: ["1", "2", "3"]
        case .circledDigit: ["①", "②", "③"]
        case .romanUpper: ["I", "II", "III"]
        case .romanLower: ["i", "ii", "iii"]
        case .latinUpper: ["A", "B", "C"]
        case .latinLower: ["a", "b", "c"]
        case .circledLatinUpper: ["Ⓐ", "Ⓑ", "Ⓒ"]
        case .circledLatinLower: ["ⓐ", "ⓑ", "ⓒ"]
        case .hangul: ["가", "나", "다"]
        case .circledHangul: ["㉮", "㉯", "㉰"]
        case .jamo: ["ㄱ", "ㄴ", "ㄷ"]
        case .circledJamo: ["㉠", "㉡", "㉢"]
        case .hangulNumber: ["일", "이", "삼"]
        case .hanjaNumber: ["一", "二", "三"]
        case .circledHanja: ["㊀", "㊁", "㊂"]
        case .decagon: ["갑", "을", "병"]
        case .hanjaDecagon: ["甲", "乙", "丙"]
        }
    }

    /// 미리 보기에 쓰는 처음 세 번호.
    func sample(_ number: Int) -> String { samples[min(max(number, 1), 3) - 1] }

    /// "1, 2, 3"
    var label: String { samples.joined(separator: ", ") }
}

/// 번호 한 수준의 모양.
nonisolated struct NumberLevel: Codable, Equatable, Sendable {
    /// 번호 서식. `^1` 자리에 1수준 번호가 들어간다 (`^1.`, `제^1장`, `^1.^2.`). 10수준은 `^:` 이다.
    var format: String
    /// `NumberStyle` 의 번호. 문서에는 우리가 모르는 번호도 있을 수 있다.
    var style: Int

    /// 그 수준의 번호를 가리키는 코드.
    static func code(_ level: Int) -> String { level < 9 ? "^\(level + 1)" : "^:" }
}

nonisolated extension [NumberLevel] {
    static let maximumCount = 10

    /// `level` 수준의 번호가 `number` 일 때의 글. 위 수준은 모두 첫 번호로 본다.
    func marker(level: Int, number: Int = 1) -> String {
        guard indices.contains(level) else { return "" }
        var text = self[level].format
        for (index, item) in enumerated() where index <= level {
            let style = NumberStyle(rawValue: item.style) ?? .digit
            text = text.replacingOccurrences(of: NumberLevel.code(index), with: style.sample(index == level ? number : 1))
        }
        let path = (0...level).map { (NumberStyle(rawValue: self[$0].style) ?? .digit).sample($0 == level ? number : 1) }
            .joined(separator: ".")
        return text.replacingOccurrences(of: "^N", with: path + ".").replacingOccurrences(of: "^n", with: path)
    }

    /// 견본의 첫 수준이 `level` 수준에 오도록 옮긴 것. 그 위 수준은 `current` 그대로 둔다.
    /// 1.1. 처럼 위 수준의 번호를 함께 쓰는 모양은 수준이 정해져 있어 옮기지 않는다.
    func shifted(to level: Int, keeping current: [NumberLevel]) -> [NumberLevel] {
        guard level > 0, !combinesLevels, current.count >= level else { return self }
        let moved = enumerated().prefix(Self.maximumCount - level).map { index, item in
            NumberLevel(
                format: item.format.replacingOccurrences(of: NumberLevel.code(index), with: NumberLevel.code(index + level)),
                style: item.style
            )
        }
        return Array(current.prefix(level)) + moved
    }

    var combinesLevels: Bool {
        enumerated().contains { index, item in
            (0..<index).contains { item.format.contains(NumberLevel.code($0)) } || item.format.lowercased().contains("^n")
        }
    }
}

/// 고를 수 있는 번호 모양. 수준마다 다른 번호가 한 벌이다.
nonisolated struct NumberPreset: Identifiable, Equatable, Sendable {
    let name: String
    let levels: [NumberLevel]

    var id: String { name }

    private init(name: String, levels: [NumberLevel]) {
        self.name = name
        self.levels = levels
    }

    /// 처음 몇 수준만 정한 벌. `^` 자리에 그 수준의 번호가 들어간다. 깊은 수준은 아래 순서로 이어 채운다.
    private init(_ name: String, _ first: [(NumberStyle, String)]) {
        let rest: [(NumberStyle, String)] = [
            (.digit, "^."), (.hangul, "^."), (.digit, "^)"), (.hangul, "^)"), (.digit, "(^)"), (.hangul, "(^)"),
            (.circledDigit, "^"), (.circledHangul, "^"), (.jamo, "^"), (.romanLower, "^"), (.latinLower, "^)"),
            (.circledJamo, "^"),
        ]
        let unused = rest.filter { item in !first.contains { $0.0 == item.0 && $0.1 == item.1 } }
        let patterns = (first + unused).prefix([NumberLevel].maximumCount)
        self.init(name: name, levels: patterns.enumerated().map { index, item in
            NumberLevel(format: item.1.replacingOccurrences(of: "^", with: NumberLevel.code(index)), style: item.0.rawValue)
        })
    }

    /// 한글의 기본 번호: 1. 가. 1) 가) (1) (가) ①
    static let standard = NumberPreset("1. 가. 1)", [(.digit, "^."), (.hangul, "^."), (.digit, "^)")])

    static let all: [NumberPreset] = [
        standard,
        NumberPreset("1) 가) (1)", [(.digit, "^)"), (.hangul, "^)"), (.digit, "(^)")]),
        NumberPreset("(1) (가) ①", [(.digit, "(^)"), (.hangul, "(^)"), (.circledDigit, "^")]),
        NumberPreset("① ㉮ ㉠", [(.circledDigit, "^"), (.circledHangul, "^"), (.circledJamo, "^")]),
        NumberPreset("가. 1) 가)", [(.hangul, "^."), (.digit, "^)"), (.hangul, "^)")]),
        NumberPreset("ㄱ. 1) ㄱ)", [(.jamo, "^."), (.digit, "^)"), (.jamo, "^)")]),
        NumberPreset("Ⅰ. 1. 가.", [(.romanUpper, "^."), (.digit, "^."), (.hangul, "^.")]),
        NumberPreset("A. 1. a.", [(.latinUpper, "^."), (.digit, "^."), (.latinLower, "^.")]),
        outline,
        NumberPreset("제1장 제1절 1.", [(.digit, "제^장"), (.digit, "제^절"), (.digit, "^.")]),
        NumberPreset("제1조 ① 1.", [(.digit, "제^조"), (.circledDigit, "^"), (.digit, "^.")]),
    ]

    /// 위 수준의 번호를 함께 보이는 1. 1.1. 1.1.1.
    static let outline = NumberPreset(name: "1. 1.1. 1.1.1.", levels: (0..<[NumberLevel].maximumCount).map { level in
        NumberLevel(format: (0...level).map { NumberLevel.code($0) + "." }.joined(), style: NumberStyle.digit.rawValue)
    })

    /// 문서의 번호 모양과 같은 견본. 한글이 만든 문서는 8수준부터 비어 있기도 해서 7수준까지만 견준다.
    static func matching(_ levels: [NumberLevel]?) -> NumberPreset? {
        guard let levels else { return nil }
        return all.first { $0.levels.prefix(7) == levels.prefix(7) }
    }
}

/// 번호 서식을 번호와 그 앞뒤 글로 나눈 것. 이렇게 나눌 수 없는 서식이면 nil.
nonisolated struct NumberPattern: Equatable {
    var before: String
    var after: String
    /// 위 수준의 번호를 점으로 이어 함께 보이는지 (1.1).
    var showsPath: Bool

    init?(_ format: String, level: Int) {
        let path = Self.path(level)
        let number = level > 0 && format.contains(path) ? path : NumberLevel.code(level)
        guard let range = format.range(of: number) else { return nil }
        before = String(format[..<range.lowerBound])
        after = String(format[range.upperBound...])
        showsPath = level > 0 && number == path
        if before.contains("^") || after.contains("^") { return nil }
    }

    func format(level: Int) -> String {
        before + (showsPath ? Self.path(level) : NumberLevel.code(level)) + after
    }

    private static func path(_ level: Int) -> String {
        (0...level).map(NumberLevel.code).joined(separator: ".")
    }
}

// MARK: - 글머리표

nonisolated enum BulletChoice {
    static let all = ["●", "○", "■", "□", "◆", "◇", "▶", "▷", "•", "-", "※", "★", "☆", "✓", "☞", "❖", "❏", "→"]
    /// 할 일. 누르면 ☑ 로 바뀐다. 두 글자 모두 한글에서도 그대로 보인다.
    static let toDo = "☐"
}

// MARK: - 명령

nonisolated enum ListAction: Sendable, Equatable {
    case bullet(String)
    /// `wholeList` 면 커서가 든 목록 전체의 번호 모양을 바꾼다. 아니면 고른 문단에만 새로 매긴다.
    case number([NumberLevel], wholeList: Bool = false)
    case clear
    /// 양수면 한 수준 아래로. 목록이 아닌 문단은 왼쪽 여백이 10pt 씩 움직인다.
    case shiftLevel(Int)
    /// 지금 문단부터 새 목록을 그 번호로 시작한다.
    case restart(Int)
    /// 지금 문단부터를 앞 목록에 잇는다.
    case continuePrevious
    /// 지금 문단이 든 목록의 모양을 그 수준에서 바꾼다.
    case customize(ListStyle)
    case check(Bool)

    var json: [String: Any] {
        switch self {
        case let .bullet(character): ["type": "bullet", "char": character]
        case let .number(levels, wholeList):
            [
                "type": "number", "wholeList": wholeList,
                "levels": levels.map { ["format": $0.format, "style": $0.style] as [String: Any] },
            ]
        case .clear: ["type": "clear"]
        case let .shiftLevel(by): ["type": "shiftLevel", "by": by]
        case let .restart(start): ["type": "restart", "start": start]
        case .continuePrevious: ["type": "continue"]
        case let .customize(style): style.json.merging(["type": "customize"]) { $1 }
        case let .check(on): ["type": "check", "on": on]
        }
    }

    /// 실행 취소 메뉴에 보일 이름.
    var name: String {
        switch self {
        case .bullet: "글머리표"
        case .number: "번호 매기기"
        case .clear: "목록 해제"
        case .shiftLevel: "수준 바꾸기"
        case .restart, .continuePrevious: "시작 번호"
        case .customize: "목록 모양"
        case .check: "할 일 체크"
        }
    }

    /// 막대를 끌 때처럼 이어서 바꾸면 실행 취소 하나로 묶을 항목들.
    var adjustedKeys: Set<String> {
        switch self {
        case .restart: ["list.start"]
        case let .customize(style): style.adjustedKeys
        default: []
        }
    }
}

/// 목록의 한 수준에서 바꿀 것. 비운 항목은 그대로 둔다.
nonisolated struct ListStyle: FormatValues {
    /// 번호 서식과 종류 (번호 목록만).
    var format: String?
    var style: Int?
    /// 번호와 글 사이 (글자 크기에 대한 %).
    var distance: Int?
    /// 번호가 놓이는 칸 안의 정렬: 0 왼쪽, 1 가운데, 2 오른쪽.
    var align: Int?
    /// 번호가 놓이는 칸을 넓힐 너비.
    var widthAdjust: Length<FontScale>?
    /// 번호나 글머리표의 글자 모양에서 바꿀 것. 크기를 정하지 않으면 본문 크기를 따른다.
    var char: CharFormat?
    /// 글자 모양을 따로 정하지 않고 본문을 따르게 한다.
    var followsText: Bool?

    fileprivate var json: [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    fileprivate var adjustedKeys: Set<String> {
        Set((keys.subtracting(["char"]).union(char?.keys ?? [])).map { "list.\($0)" })
    }
}

/// 문단 첫머리에 치면 목록이 되는 글. 한글의 "자동 글머리 기호 넣기"와 "자동 번호 매기기"에 해당한다.
nonisolated struct AutoList: Sendable, Equatable {
    /// 친 글 (빈칸까지).
    let typed: String
    let action: ListAction

    private static let actions: [String: ListAction] = {
        var actions: [String: ListAction] = [
            "* ": .bullet("●"), "- ": .bullet("-"), "-- ": .bullet("■"), "> ": .bullet("▶"),
            "[] ": .bullet(BulletChoice.toDo), "[ ] ": .bullet(BulletChoice.toDo),
        ]
        // "A. " 나 "제1조 " 처럼 글에서도 흔히 쓰는 것은 바꾸지 않는다.
        for preset in NumberPreset.all.reversed() {
            let typed = preset.levels.marker(level: 0)
            if ["1.", "1)", "(1)", "①", "가."].contains(typed) { actions[typed + " "] = .number(preset.levels) }
        }
        return actions
    }()

    static let longest = actions.keys.map(\.unicodeScalars.count).max() ?? 0

    init?(typed: String) {
        guard let action = Self.actions[typed] else { return nil }
        self.typed = typed
        self.action = action
    }
}

// MARK: - 지금 상태

/// 고른 문단의 목록 상태. 문단마다 값이 다른 항목은 nil 이다.
nonisolated struct ListState: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case none, bullet, number, outline }

    var kind: Kind?
    /// 0 이 1수준이다.
    var level: Int?
    var bullet: String?
    /// 할 일이면 체크했는지. 할 일이 아니면 nil.
    var checked: Bool?
    var levels: [NumberLevel]?
    var distance: Int?
    var align: Int?
    var widthAdjust: Length<FontScale>?
    /// 번호의 글자 모양을 따로 정하지 않았는지.
    var followsText: Bool?
    var char: CharFormat?

    // 아래는 고른 첫 문단의 것.

    /// 문단 앞에 보이는 번호 ("3.").
    var marker: String?
    var number: Int?
    /// 같은 번호로 이어진 문단 수.
    var count: Int?
    /// 목록의 처음이고 앞에 다른 목록이 있으면, 이어서 셀 때의 번호.
    var continued: String?
    /// 보통 문단을 사이에 두고 앞 번호에 이어지는 중인지.
    var skipsText: Bool?

    var isNumbered: Bool { kind == .number || kind == .outline }
    var isInList: Bool { kind != nil && kind != ListState.Kind.none }
}
