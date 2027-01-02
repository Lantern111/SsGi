import Foundation

// 스타일: 이름을 붙여 둔 글자·문단 모양. 이름이 엔진의 JSON 과 같아서 그대로 주고받는다.

// MARK: - 목록

/// 문서에 든 스타일 하나.
nonisolated struct StyleInfo: Codable, Equatable, Sendable, Identifiable {
    /// 목록에서의 차례. 스타일을 지우거나 옮기면 달라진다.
    var id: Int
    var name: String
    var englishName = ""
    /// 글자에만 붙는 스타일.
    var isCharStyle = false
    /// 문단 끝에서 Return 을 누르면 이어질 스타일.
    var next = 0
    /// 쓰는 문단 수. 글자 스타일이면 쓰는 글자 구간 수다.
    var uses = 0
    /// 글머리표나 번호가 든 스타일이면 첫 번호.
    var marker: String?
    var char = CharFormat()
    var para = ParaFormat()

    /// 바탕글은 지우거나 옮기거나 이름을 바꿀 수 없다.
    var isBase: Bool { id == 0 }

    /// 한 줄 설명: "16pt · 진하게 · 가운데 정렬".
    var summary: String {
        var parts = [char.fontName, char.fontSize.map { NumberText.short($0.points) + "pt" }].compactMap { $0 }
        if char.bold == true { parts.append("진하게") }
        if char.italic == true { parts.append("기울임") }
        if !isCharStyle, let alignment = para.alignment, alignment != .justify { parts.append(alignment.label) }
        return parts.joined(separator: " · ")
    }
}

nonisolated struct StyleSheet: Codable, Equatable, Sendable {
    /// 스타일 목록이 달라질 때마다 바뀌는 값 (`StyleState.table` 과 견준다).
    var table: UInt32
    var styles: [StyleInfo]

    subscript(id: Int?) -> StyleInfo? {
        guard let id, styles.indices.contains(id) else { return nil }
        return styles[id]
    }

    /// 문서에 아직 없는 추천 스타일.
    var missingPresets: [StylePreset] {
        StylePreset.all.filter { preset in
            !styles.contains {
                $0.name == preset.style.name || (!$0.englishName.isEmpty && $0.englishName == preset.style.englishName)
            }
        }
    }

    func contains(name: String, isCharStyle: Bool, except id: Int? = nil) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces).lowercased()
        return styles.contains { $0.id != id && $0.isCharStyle == isCharStyle && $0.name.lowercased() == name }
    }
}

/// 고른 곳의 스타일.
nonisolated struct StyleState: Codable, Equatable, Sendable {
    /// 고른 문단들의 스타일. 문단마다 다르면 nil.
    var id: Int?
    var name: String?
    /// 고른 글자에 붙은 글자 스타일.
    var charId: Int?
    var charName: String?
    /// 문단이 스타일과 다르게 생겼는지. 낱말 몇 개만 꾸민 것은 `hasEmphasis` 다.
    var isChanged = false
    var hasEmphasis = false
    var table: UInt32 = 0
}

// MARK: - 명령

/// 새로 만들 스타일. `char` 나 `para` 를 주면 바탕글에 그것을 더한 모양이고, 아니면 고른 곳의 모양이다.
nonisolated struct NewStyle: Equatable, Sendable {
    var name: String
    var englishName = ""
    var isCharStyle = false
    var next: Int?
    var char: CharFormat?
    var para: ParaFormat?
}

nonisolated enum StyleAction: Sendable, Equatable {
    /// 문단 스타일이면 고른 문단에, 글자 스타일이면 고른 글자나 커서가 닿은 낱말에 붙인다.
    /// 일부 글자만 따로 꾸민 것은 `overwrite` 여야 스타일대로 바뀐다.
    case apply(Int, overwrite: Bool = false)
    /// 글자 스타일을 벗긴다.
    case clearChar
    case add(NewStyle)
    /// 스타일을 고른 곳의 모양으로 바꾼다. 쓰는 곳이 모두 따라 바뀐다.
    case redefine(Int)
    case modify(Int, char: CharFormat = CharFormat(), para: ParaFormat = ParaFormat())
    case rename(Int, String)
    case setNext(Int, Int)
    /// `replacement` 가 없으면 쓰던 문단의 모양은 그대로 두고 바탕글로 돌린다.
    case delete(Int, replacement: Int? = nil)
    case move(Int, to: Int)

    var json: [String: Any] {
        switch self {
        case let .apply(id, overwrite): return ["type": "apply", "id": id, "overwrite": overwrite]
        case .clearChar: return ["type": "clearChar"]
        case let .add(style):
            var json: [String: Any] = [
                "type": "add", "name": style.name, "englishName": style.englishName,
                "kind": style.isCharStyle ? "char" : "para",
            ]
            if let next = style.next { json["next"] = next }
            if let char = style.char { json["char"] = char.json }
            if let para = style.para { json["para"] = para.json }
            return json
        case let .redefine(id): return ["type": "redefine", "id": id]
        case let .modify(id, char, para): return ["type": "modify", "id": id, "char": char.json, "para": para.json]
        case let .rename(id, name): return ["type": "rename", "id": id, "name": name]
        case let .setNext(id, next): return ["type": "setNext", "id": id, "next": next]
        case let .delete(id, replacement):
            return replacement.map { ["type": "delete", "id": id, "replacement": $0] } ?? ["type": "delete", "id": id]
        case let .move(id, to): return ["type": "move", "id": id, "to": to]
        }
    }

    /// 실행 취소 메뉴에 보일 이름.
    var name: String {
        switch self {
        case .apply: "스타일"
        case .clearChar: "글자 스타일 벗기기"
        case .add: "스타일 만들기"
        case .redefine, .modify: "스타일 고치기"
        case .rename: "스타일 이름"
        case .setNext: "다음 스타일"
        case .delete: "스타일 지우기"
        case .move: "스타일 옮기기"
        }
    }

    /// 막대를 끌 때처럼 이어서 바꾸면 실행 취소 하나로 묶을 항목들.
    var adjustedKeys: Set<String> {
        guard case let .modify(id, char, para) = self else { return [] }
        return Set(char.keys.union(para.keys).map { "style.\(id).\($0)" })
    }
}

// MARK: - 추천 스타일

/// 문서에 없을 때 한 번에 넣을 수 있는 스타일. 글꼴은 문서의 바탕글을 따른다.
nonisolated struct StylePreset: Identifiable, Equatable, Sendable {
    let style: NewStyle

    var id: String { style.name }

    private init(_ name: String, _ englishName: String, char: CharFormat, para: ParaFormat? = nil, returnsToBase: Bool = false) {
        style = NewStyle(name: name, englishName: englishName, isCharStyle: para == nil, next: returnsToBase ? 0 : nil,
                         char: char, para: para)
    }

    /// 한컴의 기본 스타일은 본문과 똑같이 생겨서, 글을 쓸 때 정말 필요한 것들을 마련해 둔다.
    static let all: [StylePreset] = [
        StylePreset("문서 제목", "Title", char: CharFormat(bold: true, fontSize: 22),
                    para: ParaFormat(alignment: .center, spacingAfter: 6), returnsToBase: true),
        StylePreset("부제목", "Subtitle", char: CharFormat(fontSize: 13, textColor: "#595959"),
                    para: ParaFormat(alignment: .center, spacingAfter: 14), returnsToBase: true),
        StylePreset("큰 제목", "Heading 1", char: CharFormat(bold: true, fontSize: 16),
                    para: ParaFormat(spacingBefore: 14, spacingAfter: 4, keepWithNext: true), returnsToBase: true),
        StylePreset("중간 제목", "Heading 2", char: CharFormat(bold: true, fontSize: 13),
                    para: ParaFormat(spacingBefore: 10, spacingAfter: 3, keepWithNext: true), returnsToBase: true),
        StylePreset("작은 제목", "Heading 3", char: CharFormat(bold: true, fontSize: 11),
                    para: ParaFormat(spacingBefore: 8, spacingAfter: 2, keepWithNext: true), returnsToBase: true),
        StylePreset("인용", "Quote", char: CharFormat(textColor: "#595959"),
                    para: ParaFormat(marginLeft: 20, marginRight: 20, spacingBefore: 4, spacingAfter: 4)),
        StylePreset("작은 글", "Small Text", char: CharFormat(fontSize: 8.5, textColor: "#595959"), para: ParaFormat(lineSpacing: 140)),
        StylePreset("강조", "Emphasis", char: CharFormat(bold: true, textColor: "#C00000")),
        StylePreset("형광 표시", "Highlight", char: CharFormat(shadeColor: "#FFF2A8")),
    ]
}

nonisolated enum NumberText {
    /// 소수점 아래가 있으면 한 자리까지.
    static func short(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }
}
