import SwiftUI

/// 모양 판에 보일 쪽.
enum ShapeTab: String, CaseIterable, Identifiable {
    case char
    case para
    case list
    case style

    var id: String { rawValue }

    var label: String {
        switch self {
        case .char: "글자"
        case .para: "문단"
        case .list: "목록"
        case .style: "스타일"
        }
    }
}

/// 글자·문단 모양의 칸을 바꾸면 달라지는 것: 고른 글이거나, 스타일 하나.
struct ShapeTarget {
    let editor: DocumentEditor
    var style: StyleInfo?

    func format(_ change: CharFormat) {
        if let style { editor.style(.modify(style.id, char: change)) } else { editor.format(change) }
    }

    func format(_ change: ParaFormat) {
        if let style { editor.style(.modify(style.id, para: change)) } else { editor.format(change) }
    }

    func toggle(_ path: WritableKeyPath<CharFormat, Bool?>) {
        guard let style else { return editor.toggle(path) }
        var change = CharFormat()
        change[keyPath: path] = !(style.char[keyPath: path] ?? false)
        format(change)
    }
}

/// 창 오른쪽의 모양 판. 한컴 한글의 글자 모양·문단 모양 창에 해당하지만, 바꾸는 대로 문서에 바로 보인다.
struct ShapePanel: View {
    static let width: ClosedRange<CGFloat> = 260...320

    let editor: DocumentEditor

    var body: some View {
        VStack(spacing: 0) {
            Picker("모양", selection: Bindable(editor).shapeTab) {
                ForEach(ShapeTab.allCases) { tab in
                    Text(tab.label).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            if let state = editor.formatState {
                Form {
                    switch editor.shapeTab {
                    case .char: CharShapeForm(target: ShapeTarget(editor: editor), shape: state.char)
                    case .para: ParaShapeForm(target: ShapeTarget(editor: editor), shape: state.para)
                    case .list: ListShapeForm(editor: editor, list: state.list)
                    case .style: StyleForm(editor: editor, state: state.style)
                    }
                }
                .formStyle(.grouped)
                .controlSize(.small)
                // 값을 넣고 Return 을 누르면 바로 이어서 글을 쓸 수 있게 문서로 돌아간다.
                .onSubmit { editor.canvas?.focusDocument() }
            } else {
                ContentUnavailableView("글자를 누르세요", systemImage: "character.cursor.ibeam",
                                       description: Text("커서를 둔 곳의 모양이 여기에 나타나요."))
            }
        }
    }
}

/// 엔진이 아직 그리지 못하는 항목에 붙이는 안내.
private struct HancomOnlyNote: View {
    var body: some View {
        Text("문서에 저장되어 한글에서 열면 적용돼요. SsGi 화면에는 아직 그려지지 않아요.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 글자

struct CharShapeForm: View {
    let target: ShapeTarget
    let shape: CharFormat

    var body: some View {
        Section("글꼴") {
            LabeledContent("글꼴") {
                FontNameMenu(current: shape.fontName, width: 128) { target.format(CharFormat(fontName: $0)) }
            }
            LabeledContent("영문 글꼴") {
                FontNameMenu(current: shape.latinFontName, width: 128, likeKorean: shape.fontName) {
                    target.format(CharFormat(latinFontName: $0))
                }
            }
            .help("영문자와 숫자에만 다른 글꼴을 쓸 수 있어요")
            NumberField(title: "크기", value: shape.fontSize?.points, unit: "pt", range: 1...4096,
                        changeEach: { target.format(CharFormat(fontSizeDelta: Length($0))) }) {
                target.format(CharFormat(fontSize: Length($0)))
            }
            ToggleRow(items: [
                item("진하게 (⌘B)", "bold", \.bold),
                item("기울임 (⌘I)", "italic", \.italic),
                item("밑줄 (⌘U)", "underline", \.underline),
                item("취소선 (⇧⌘X)", "strikethrough", \.strikethrough),
                item("위 첨자 (⌃⌘=)", "textformat.superscript", \.superscript),
                item("아래 첨자 (⌃⌘-)", "textformat.subscript", \.subscript),
            ])
            ColorField(title: "글자 색", hex: shape.textColor) { target.format(CharFormat(textColor: $0)) }
            LabeledContent("형광펜") { HighlightMenu(current: shape.shadeColor) { target.format(CharFormat(shadeColor: $0)) } }
        }

        Section("간격과 폭") {
            SliderField(title: "자간", value: shape.spacing, range: -50...50, standard: 0,
                        changeEach: { target.format(CharFormat(spacingDelta: $0)) }) {
                target.format(CharFormat(spacing: $0))
            }
            .help("글자와 글자 사이를 좁히거나 넓혀요")
            SliderField(title: "장평", value: shape.ratio, range: 50...200, standard: 100,
                        changeEach: { target.format(CharFormat(ratioDelta: $0)) }) {
                target.format(CharFormat(ratio: $0))
            }
            .help("글자의 높이는 두고 가로 폭만 바꿔요")
            SliderField(title: "상대 크기", value: shape.relativeSize, range: 10...250, standard: 100) {
                target.format(CharFormat(relativeSize: $0))
            }
            .help("정한 크기의 몇 %로 그릴지 정해요")
            SliderField(title: "글자 위치", value: shape.charOffset, range: -100...100, standard: 0) {
                target.format(CharFormat(charOffset: $0))
            }
            .help("글자를 줄에서 위나 아래로 옮겨요. 음수면 위, 양수면 아래예요")
        }

        Section("밑줄과 취소선") {
            ChoicePicker(title: "밑줄", value: shape.underlineType,
                         choices: UnderlinePosition.choices(with: shape.underlineType).map { ($0, $0.label) }) {
                target.format(CharFormat(underlineType: $0))
            }
            if shape.underline != false {
                linePicker("밑줄 모양", shape.underlineShape) { target.format(CharFormat(underlineShape: $0)) }
                ColorField(title: "밑줄 색", hex: shape.underlineColor) { target.format(CharFormat(underlineColor: $0)) }
            }
            Toggle("취소선", isOn: Binding(get: { shape.strikethrough ?? false },
                                        set: { target.format(CharFormat(strikethrough: $0)) }))
            if shape.strikethrough != false {
                linePicker("취소선 모양", shape.strikeShape) { target.format(CharFormat(strikeShape: $0)) }
                ColorField(title: "취소선 색", hex: shape.strikeColor) { target.format(CharFormat(strikeColor: $0)) }
            }
        }

        Section("꾸미기") {
            ChoicePicker(title: "외곽선", value: shape.outlineType,
                         choices: OutlineShape.allCases.map { ($0.rawValue, $0.label) }) {
                target.format(CharFormat(outlineType: $0))
            }
            ChoicePicker(title: "그림자", value: shape.shadowType,
                         choices: [(0, "없음"), (1, "떨어진 그림자"), (2, "이어진 그림자")]) { type in
                // 거리가 0이면 글자에 가려 안 보이므로 처음 켤 때 알맞은 거리를 준다.
                let isFlat = (shape.shadowOffsetX ?? 0) == 0 && (shape.shadowOffsetY ?? 0) == 0
                target.format(isFlat && type != 0
                    ? CharFormat(shadowType: type, shadowOffsetX: 10, shadowOffsetY: 10, shadowColor: "#B2B2B2")
                    : CharFormat(shadowType: type))
            }
            if shape.shadowType != 0 {
                SliderField(title: "가로 거리", value: shape.shadowOffsetX, range: -100...100, standard: 10) {
                    target.format(CharFormat(shadowOffsetX: $0))
                }
                SliderField(title: "세로 거리", value: shape.shadowOffsetY, range: -100...100, standard: 10) {
                    target.format(CharFormat(shadowOffsetY: $0))
                }
                ColorField(title: "그림자 색", hex: shape.shadowColor) { target.format(CharFormat(shadowColor: $0)) }
            }
            ChoicePicker(title: "강조점", value: shape.emphasisDot,
                         choices: EmphasisDot.allCases.map { ($0.rawValue, $0.label) }) {
                target.format(CharFormat(emphasisDot: $0))
            }
            ChoicePicker(title: "양각·음각", value: relief, choices: [(0, "없음"), (1, "양각 (볼록하게)"), (2, "음각 (오목하게)")]) {
                target.format(CharFormat(emboss: $0 == 1, engrave: $0 == 2))
            }
        }

        Section {
            Toggle("커닝", isOn: Binding(get: { shape.kerning ?? false }, set: { target.format(CharFormat(kerning: $0)) }))
                .help("AV 처럼 사이가 떠 보이는 글자 짝을 글꼴이 정한 만큼 당겨요")
        } header: {
            Text("한글에서 보이는 설정")
        } footer: {
            HancomOnlyNote()
        }

        Section {
            Button("꾸밈 모두 지우기") { target.format(.plain) }
                .frame(maxWidth: .infinity)
                .help("진하게·밑줄·자간 같은 꾸밈을 모두 빼요. 글꼴과 크기, 글자 색은 그대로예요")
        }
    }

    private var relief: Int? {
        guard let emboss = shape.emboss, let engrave = shape.engrave else { return nil }
        return emboss ? 1 : engrave ? 2 : 0
    }

    private func item(_ title: String, _ symbol: String, _ path: WritableKeyPath<CharFormat, Bool?>) -> ToggleRow.Item {
        ToggleRow.Item(title: title, symbol: symbol, isOn: shape[keyPath: path] ?? false) { target.toggle(path) }
    }

    private func linePicker(_ title: String, _ value: Int?, change: @escaping (Int) -> Void) -> some View {
        ChoicePicker(title: title, value: value, choices: LineShape.allCases.map { ($0.rawValue, $0.label) },
                     sample: { LineShape(rawValue: $0)?.sample }, change: change)
    }
}

// MARK: - 문단

struct ParaShapeForm: View {
    let target: ShapeTarget
    let shape: ParaFormat

    /// 여백과 간격에 넣을 수 있는 가장 큰 값 (pt).
    private static let longest = 1000.0

    var body: some View {
        Section("정렬") {
            ToggleRow(items: ParagraphAlignment.allCases.map { alignment in
                ToggleRow.Item(title: alignment.label, symbol: alignment.symbol, isOn: shape.alignment == alignment) {
                    target.format(ParaFormat(alignment: alignment))
                }
            })
        }

        Section("여백과 첫 줄") {
            NumberField(title: "왼쪽 여백", value: shape.marginLeft?.points, unit: "pt", range: 0...Self.longest) {
                target.format(ParaFormat(marginLeft: Length($0)))
            }
            NumberField(title: "오른쪽 여백", value: shape.marginRight?.points, unit: "pt", range: 0...Self.longest) {
                target.format(ParaFormat(marginRight: Length($0)))
            }
            ChoicePicker(title: "첫 줄", value: firstLine,
                         choices: [(0, "보통"), (1, "들여쓰기"), (-1, "내어쓰기")]) { direction in
                let width = shape.indent.map { abs($0.points) } ?? 0
                target.format(ParaFormat(indent: Length(Double(direction) * (width == 0 ? 10 : width))))
            }
            .help("들여쓰기는 첫 줄만, 내어쓰기는 둘째 줄부터 안으로 들여요")
            if let direction = firstLine, direction != 0 {
                NumberField(title: direction > 0 ? "들여쓸 너비" : "내어쓸 너비", value: shape.indent.map { abs($0.points) },
                            unit: "pt", range: 0...Self.longest) {
                    target.format(ParaFormat(indent: Length(Double(direction) * $0)))
                }
            }
        }

        Section("줄 간격") {
            ChoicePicker(title: "종류", value: shape.lineSpacingType, choices: LineSpacingType.allCases.map { ($0, $0.label) }) {
                // % 와 pt 는 뜻이 달라서 종류를 바꾸면 그 종류에 알맞은 값부터 시작한다.
                target.format(.lineSpacing($0, Self.usualSpacing[$0] ?? 160))
            }
            if let type = shape.lineSpacingType {
                NumberField(title: "값", value: shape.lineSpacingValue, unit: type.unit,
                            range: type == .percent ? 10...500 : 0...Self.longest, step: type == .percent ? 10 : 1) {
                    target.format(.lineSpacing(type, $0))
                }
                if type == .percent {
                    HStack(spacing: 4) {
                        ForEach([100, 130, 160, 180, 200], id: \.self) { percent in
                            Button("\(percent)") { target.format(.lineSpacing(.percent, Double(percent))) }
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }

        Section("문단 사이") {
            NumberField(title: "문단 위", value: shape.spacingBefore?.points, unit: "pt", range: 0...Self.longest) {
                target.format(ParaFormat(spacingBefore: Length($0)))
            }
            NumberField(title: "문단 아래", value: shape.spacingAfter?.points, unit: "pt", range: 0...Self.longest) {
                target.format(ParaFormat(spacingAfter: Length($0)))
            }
        }

        Section("줄을 나누는 곳") {
            ChoicePicker(title: "한글", value: shape.koreanBreakUnit, choices: [(1, "글자"), (0, "어절")]) {
                target.format(ParaFormat(koreanBreakUnit: $0))
            }
            .help("어절로 하면 띄어쓰기가 있는 곳에서만 줄이 넘어가요")
            ChoicePicker(title: "영문", value: shape.englishBreakUnit, choices: [(0, "단어"), (1, "하이픈"), (2, "글자")]) {
                target.format(ParaFormat(englishBreakUnit: $0))
            }
        }

        Section("쪽") {
            toggle("항상 새 쪽에서 시작", \.pageBreakBefore, help: "문단 앞에서 항상 쪽 나눔")
        }

        Section {
            toggle("한 줄만 떨어지지 않게", \.widowOrphan, help: "외톨이줄 보호: 문단의 첫 줄이나 마지막 줄만 다른 쪽에 남지 않게 해요")
            toggle("다음 문단과 같은 쪽에", \.keepWithNext, help: "다음 문단과 함께: 제목이 쪽 끝에 홀로 남지 않게 해요")
            toggle("문단을 나누지 않기", \.keepLines, help: "문단 보호: 문단이 두 쪽에 걸치면 통째로 다음 쪽으로 보내요")
            toggle("한 줄로 줄여 쓰기", \.singleLine, help: "한 줄로 입력: 글이 길면 글자 사이를 좁혀 한 줄에 넣어요")
            toggle("한글과 영어 사이 띄우기", \.autoSpaceKrEn, help: "한글과 영어 간격을 자동 조절")
            toggle("한글과 숫자 사이 띄우기", \.autoSpaceKrNum, help: "한글과 숫자 간격을 자동 조절")
            toggle("글꼴에 맞춘 줄 높이", \.fontLineHeight, help: "글꼴에 어울리는 줄 높이: 글꼴이 정한 위아래 높이로 줄을 잡아요")
            ChoicePicker(title: "줄 안의 세로 정렬", value: shape.verticalAlign,
                         choices: [(0, "글꼴 기준"), (1, "위"), (2, "가운데"), (3, "아래")]) {
                target.format(ParaFormat(verticalAlign: $0))
            }
            .help("한 줄에 크기가 다른 글자가 섞였을 때 어디에 맞출지 정해요")
        } header: {
            Text("한글에서 보이는 설정")
        } footer: {
            HancomOnlyNote()
        }
    }

    private static let usualSpacing: [LineSpacingType: Double] = [.percent: 160, .fixed: 16, .spaceOnly: 6, .minimum: 16]

    /// 1 들여쓰기, -1 내어쓰기, 0 보통.
    private var firstLine: Int? {
        shape.indent.map { $0.points > 0 ? 1 : $0.points < 0 ? -1 : 0 }
    }

    private func toggle(_ title: String, _ path: WritableKeyPath<ParaFormat, Bool?>, help: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { shape[keyPath: path] ?? false },
            set: { isOn in
                var change = ParaFormat()
                change[keyPath: path] = isOn
                target.format(change)
            }
        ))
        .help(help)
    }
}
