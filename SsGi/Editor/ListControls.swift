import SwiftUI

// 글머리표와 번호를 고르는 화면: 도구 모음의 단추와 견본, 모양 판의 "목록" 쪽.

// MARK: - 도구 모음

/// 글머리표와 번호를 켜고 끄는 단추. 옆의 화살표를 누르면 견본이 나온다.
struct ListButtons: View {
    let editor: DocumentEditor

    @State private var isBulletsPresented = false
    @State private var isNumbersPresented = false

    private var list: ListState { editor.formatState?.list ?? ListState() }

    var body: some View {
        split("글머리표", symbol: "list.bullet", help: "글머리표를 붙이거나 떼요 (⇧⌘L)", isOn: list.kind == .bullet,
              // 할 일도 켜진 것으로 보이므로 누르면 떼야 한다.
              isPresented: $isBulletsPresented, toggle: { list.kind == .bullet ? editor.list(.clear) : editor.toggleBullets() }) {
            VStack(spacing: 10) {
                BulletGallery(current: list.bullet) { choice in
                    isBulletsPresented = false
                    editor.chooseBullet(choice)
                    editor.canvas?.focusDocument()
                }
                footer
            }
            .padding(12)
            .frame(width: 252)
        }
        split("번호", symbol: "list.number", help: "번호를 매기거나 떼요 (⇧⌘N)", isOn: list.isNumbered,
              isPresented: $isNumbersPresented, toggle: editor.toggleNumbers) {
            VStack(spacing: 10) {
                NumberGallery(current: NumberPreset.matching(list.levels)) { preset in
                    isNumbersPresented = false
                    editor.chooseNumbers(preset)
                    editor.canvas?.focusDocument()
                }
                footer
            }
            .padding(12)
            .frame(width: 320)
        }
    }

    /// 수준 단추와, 더 자세히 정하는 판으로 가는 단추.
    private var footer: some View {
        HStack {
            LevelButtons(editor: editor, level: list.level)
            Spacer()
            Button("목록 모양…") {
                isBulletsPresented = false
                isNumbersPresented = false
                editor.openShapePanel(.list)
            }
        }
        .controlSize(.small)
    }

    private func split(
        _ title: String, symbol: String, help: String, isOn: Bool, isPresented: Binding<Bool>,
        toggle: @escaping () -> Void, @ViewBuilder gallery: @escaping () -> some View
    ) -> some View {
        ControlGroup {
            Toggle(isOn: Binding(get: { isOn }, set: { _ in toggle() })) {
                Label(title, systemImage: symbol)
                    .labelStyle(.iconOnly)
            }
            .toggleStyle(.button)
            .help(help)
            Button { isPresented.wrappedValue = true } label: {
                Label("\(title) 모양 고르기", systemImage: "chevron.down")
                    .labelStyle(.iconOnly)
                    .imageScale(.small)
            }
            .help("\(title) 모양 고르기")
        }
        .fixedSize()
        .popover(isPresented: isPresented, arrowEdge: .bottom, content: gallery)
    }
}

/// 좁은 창에서 단추 둘을 대신하는 메뉴.
struct ListMenu: View {
    let editor: DocumentEditor

    var body: some View {
        Menu {
            ListMenuItems(editor: editor, showsShortcuts: false)
        } label: {
            Image(systemName: editor.formatState?.list.isNumbered == true ? "list.number" : "list.bullet")
                .accessibilityLabel("목록")
        }
        .fixedSize()
        .help("글머리표와 번호")
    }
}

/// 한 수준 올리기·내리기.
private struct LevelButtons: View {
    let editor: DocumentEditor
    let level: Int?

    var body: some View {
        ControlGroup {
            Button { editor.list(.shiftLevel(-1)) } label: { Label("한 수준 올리기", systemImage: "decrease.indent") }
                .help("한 수준 위로 (⌘[ 또는 첫머리에서 ⇧Tab)")
                .disabled((level ?? 0) == 0)
            Button { editor.list(.shiftLevel(1)) } label: { Label("한 수준 내리기", systemImage: "increase.indent") }
                .help("한 수준 아래로 (⌘] 또는 첫머리에서 Tab)")
                .disabled((level ?? .max) >= [NumberLevel].maximumCount - 1)
        }
        .labelStyle(.iconOnly)
        .fixedSize()
    }
}

// MARK: - 견본

/// 고를 수 있는 글머리표들. 목록에 없는 기호는 아래 칸에 넣는다.
struct BulletGallery: View {
    let current: String?
    let choose: (String) -> Void

    @State private var other = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(BulletChoice.all, id: \.self) { character in
                    SampleTile(isSelected: current == character, label: "글머리표 \(character)") {
                        choose(character)
                    } content: {
                        Text(character)
                            .font(.system(size: 15))
                            .frame(height: 30)
                    }
                }
            }
            HStack(spacing: 6) {
                SampleTile(isSelected: current == BulletChoice.toDo || current == "☑", label: "할 일") {
                    choose(BulletChoice.toDo)
                } content: {
                    Label("할 일", systemImage: "checklist")
                        .frame(height: 28)
                }
                .help("네모를 누르면 체크돼요")
                TextField("다른 기호", text: $other)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .onSubmit {
                        if let character = other.trimmingCharacters(in: .whitespaces).first { choose(String(character)) }
                    }
                    .help("글머리표로 쓸 기호 하나를 넣고 Return 을 누르세요 (이모지 및 기호 ⌃⌘Space)")
            }
        }
    }
}

/// 고를 수 있는 번호 모양들. 수준마다 어떻게 보이는지 함께 보인다.
struct NumberGallery: View {
    let current: NumberPreset?
    let choose: (NumberPreset) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(NumberPreset.all) { preset in
                SampleTile(isSelected: current == preset, label: preset.name) { choose(preset) } content: {
                    sample(preset)
                }
            }
        }
    }

    private func sample(_ preset: NumberPreset) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<3, id: \.self) { level in
                HStack(spacing: 4) {
                    Text(preset.levels.marker(level: level))
                        .font(.system(size: 11))
                        .fixedSize()
                    Capsule()
                        .fill(.tertiary)
                        .frame(height: 2)
                }
                .padding(.leading, CGFloat(level) * 8)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
    }
}

/// 견본 한 칸.
private struct SampleTile<Content: View>: View {
    let isSelected: Bool
    let label: String
    let action: () -> Void
    @ViewBuilder let content: Content

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content
                .frame(maxWidth: .infinity)
                .background(
                    isSelected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.primary.opacity(isHovered ? 0.1 : 0.04)),
                    in: .rect(cornerRadius: 6)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isSelected ? 1.5 : 1)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 모양 판

/// 모양 판의 "목록" 쪽.
struct ListShapeForm: View {
    let editor: DocumentEditor
    let list: ListState

    private enum Kind: Hashable { case none, bullet, number, toDo }

    private var kind: Kind? {
        switch list.kind {
        case nil: nil
        case ListState.Kind.none?: Kind.none
        case .bullet?: list.checked == nil ? .bullet : .toDo
        case .number?, .outline?: .number
        }
    }

    var body: some View {
        Section("종류") {
            Picker("종류", selection: Binding(get: { kind }, set: { if let new = $0 { choose(new) } })) {
                Text("없음").tag(Kind?.some(.none))
                Text("글머리표").tag(Kind?.some(.bullet))
                Text("번호").tag(Kind?.some(.number))
                Text("할 일").tag(Kind?.some(.toDo))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch kind {
            case .bullet: BulletGallery(current: list.bullet, choose: editor.chooseBullet)
            case .number: NumberGallery(current: NumberPreset.matching(list.levels), choose: editor.chooseNumbers)
            case .toDo:
                Toggle("다 했어요", isOn: Binding(get: { list.checked ?? false }, set: { editor.list(.check($0)) }))
                    .help("문서에서 네모를 눌러도 돼요")
            default: EmptyView()
            }
        }

        if let level = list.level {
            Section("수준") {
                LabeledContent("\(level + 1)수준") { LevelButtons(editor: editor, level: level) }
            }
        }

        if list.kind == .number, let number = list.number {
            Section("세는 번호") {
                NumberField(title: "이 문단의 번호", value: Double(number), unit: "번", range: 1...9999) {
                    editor.list(.restart(Int($0)))
                }
                .help("바꾸면 뒤에 이어지는 문단도 따라와요")
                if let continued = list.continued {
                    Button("앞 목록에 이어서 \(continued)") { editor.list(.continuePrevious) }
                } else if number != 1 {
                    Button("1번부터 다시 시작") { editor.list(.restart(1)) }
                }
            }
        }

        if list.isNumbered, let level = list.level, let levels = list.levels, levels.indices.contains(level) {
            NumberPatternSection(editor: editor, level: level, shape: levels[level])
        }

        if list.isInList, list.kind != nil {
            Section("자리와 색") {
                SliderField(title: "글과의 간격", value: list.distance, range: 0...200, standard: 50) {
                    editor.list(.customize(ListStyle(distance: $0)))
                }
                .help("번호나 글머리표와 글 사이. 글자 크기에 대한 비율이에요")
                NumberField(title: "자리 넓히기", value: list.widthAdjust?.points, unit: "pt", range: -100...300) {
                    editor.list(.customize(ListStyle(widthAdjust: Length($0))))
                }
                .help("번호가 놓이는 칸을 넓혀요. 번호의 자릿수가 달라도 글을 가지런히 맞출 때 써요")
                ChoicePicker(title: "자리 안에서", value: list.align, choices: [(0, "왼쪽"), (1, "가운데"), (2, "오른쪽")]) {
                    editor.list(.customize(ListStyle(align: $0)))
                }
                ColorField(title: "색", hex: list.char?.textColor ?? editor.formatState?.char.textColor) {
                    editor.list(.customize(ListStyle(char: CharFormat(textColor: $0))))
                }
                Toggle("진하게", isOn: Binding(
                    get: { list.char?.bold ?? (list.followsText == true ? editor.formatState?.char.bold ?? false : false) },
                    set: { editor.list(.customize(ListStyle(char: CharFormat(bold: $0)))) }
                ))
                if list.followsText == false {
                    Button("본문 글자 모양 따르기") { editor.list(.customize(ListStyle(followsText: true))) }
                }
            }
        }

        Section {
            Toggle("자동 목록", isOn: Binding(get: { editor.isAutoListEnabled }, set: { editor.isAutoListEnabled = $0 }))
        } footer: {
            Text("문단 첫머리에 1. 이나 - 를 치고 한 칸 띄우면 목록으로 바꿔요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func choose(_ kind: Kind) {
        switch kind {
        case .none: editor.list(.clear)
        case .bullet: editor.list(.bullet(ListDefaults.bullet))
        case .number: editor.list(.number(ListDefaults.numbers.levels))
        case .toDo: editor.list(.bullet(BulletChoice.toDo))
        }
    }
}

/// 한 수준의 번호 서식을 "앞 글자 · 번호 · 뒤 글자"로 나눠 고치는 칸.
private struct NumberPatternSection: View {
    let editor: DocumentEditor
    let level: Int
    let shape: NumberLevel

    var body: some View {
        Section("\(level + 1)수준의 번호 모양") {
            ChoicePicker(title: "번호", value: shape.style, choices: NumberStyle.allCases.map { ($0.rawValue, $0.label) }) {
                editor.list(.customize(ListStyle(style: $0)))
            }
            if let pattern = NumberPattern(shape.format, level: level) {
                AffixField(title: "앞에 붙일 글", text: pattern.before) { text in change { $0.before = text } }
                AffixField(title: "뒤에 붙일 글", text: pattern.after) { text in change { $0.after = text } }
                if level > 0 {
                    Toggle("위 수준 번호와 함께", isOn: Binding(
                        get: { pattern.showsPath }, set: { isOn in change { $0.showsPath = isOn } }
                    ))
                    .help("1.1. 처럼 위 수준의 번호를 앞에 붙여요")
                }
            }
        }
    }

    /// 서식의 한 부분만 바꾼다. 칸이 들고 있는 동작은 예전에 그릴 때의 것일 수 있어서, 나머지는 지금 서식에서 읽는다.
    private func change(_ edit: (inout NumberPattern) -> Void) {
        guard let levels = editor.formatState?.list.levels, levels.indices.contains(level),
              var pattern = NumberPattern(levels[level].format, level: level) else { return }
        edit(&pattern)
        editor.list(.customize(ListStyle(format: pattern.format(level: level))))
    }
}

/// 번호 앞뒤에 붙는 짧은 글.
private struct AffixField: View {
    let title: String
    let text: String
    let change: (String) -> Void

    var body: some View {
        LabeledContent(title) {
            CommitField(title: title, value: text, prompt: "없음") { typed in
                // `^` 는 번호 자리를 뜻하는 글자라 글로 쓸 수 없다.
                let clean = String(typed.filter { $0 != "^" }.prefix(20))
                change(clean)
                return clean
            }
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .frame(width: 70)
        }
    }
}

// MARK: - 메뉴

/// 서식 메뉴의 목록 항목들.
struct ListMenuItems: View {
    let editor: DocumentEditor?
    var showsShortcuts = true

    private var list: ListState { editor?.formatState?.list ?? ListState() }

    private func shortcut(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command) -> KeyboardShortcut? {
        showsShortcuts ? KeyboardShortcut(key, modifiers: modifiers) : nil
    }

    var body: some View {
        Toggle("글머리표", isOn: Binding(get: { list.kind == .bullet && list.checked == nil }, set: { _ in editor?.toggleBullets() }))
            .keyboardShortcut(shortcut("l", [.command, .shift]))
        Toggle("번호 매기기", isOn: Binding(get: { list.isNumbered }, set: { _ in editor?.toggleNumbers() }))
            .keyboardShortcut(shortcut("n", [.command, .shift]))
        Toggle("할 일", isOn: Binding(get: { list.checked != nil }, set: { _ in editor?.toggleToDo() }))
        Button("한 수준 내리기") { editor?.list(.shiftLevel(1)) }
            .keyboardShortcut(shortcut("]"))
        Button("한 수준 올리기") { editor?.list(.shiftLevel(-1)) }
            .keyboardShortcut(shortcut("["))
        Menu("시작 번호") {
            Button("1번부터 다시 시작") { editor?.list(.restart(1)) }
                .disabled(list.kind != .number || list.number == 1)
            Button(list.continued.map { "앞 목록에 이어서 \($0)" } ?? "앞 목록에 이어서") { editor?.list(.continuePrevious) }
                .disabled(list.continued == nil)
        }
        Button("목록 모양…") { editor?.showShapePanel(.list) }
        Toggle("자동 목록", isOn: Binding(
            get: { editor?.isAutoListEnabled ?? true }, set: { editor?.isAutoListEnabled = $0 }
        ))
    }
}
