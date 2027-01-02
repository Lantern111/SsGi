import AppKit
import SwiftUI

// 스타일을 고르고 고치는 화면: 도구 모음의 스타일 칸, 모양 판의 "스타일" 쪽, 서식 메뉴.

// MARK: - 도구 모음

/// 지금 스타일을 보이는 칸. 누르면 고를 수 있는 스타일이 제 모양대로 나온다.
struct StyleMenu: View {
    let editor: DocumentEditor
    let width: CGFloat

    @State private var isPresented = false

    private var title: String {
        guard let state = editor.formatState?.style else { return "스타일" }
        return state.name ?? "여러 스타일"
    }

    var body: some View {
        Button { isPresented = true } label: {
            HStack(spacing: 4) {
                Text(title)
                    .lineLimit(1)
                    .frame(width: width, alignment: .leading)
                Image(systemName: "chevron.down")
                    .imageScale(.small)
                    .fontWeight(.semibold)
            }
        }
        .fixedSize()
        .help("스타일: 제목이나 본문처럼 정해 둔 모양을 한 번에 입혀요 (F6)")
        .accessibilityLabel("스타일")
        .accessibilityValue(title)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            StylePicker(editor: editor, isPresented: $isPresented)
        }
    }
}

/// 스타일을 고르는 창.
struct StylePicker: View {
    let editor: DocumentEditor
    @Binding var isPresented: Bool

    @State private var query = ""
    @State private var isNaming = false

    var body: some View {
        Group {
            if isNaming {
                NewStyleForm(editor: editor) { isPresented = false } cancel: { isNaming = false }
                    .padding(14)
            } else {
                gallery
            }
        }
        .frame(width: 290)
        .onAppear { editor.isShowingStyles = true }
        .onDisappear { editor.isShowingStyles = editor.isStyleTabVisible }
    }

    private var gallery: some View {
        VStack(spacing: 0) {
            if (editor.styleSheet?.styles.count ?? 0) > 30 {
                TextField("스타일 찾기", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .padding([.horizontal, .top], 10)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(StyleGroup.groups(editor.styleSheet, query: query)) { group in
                        Text(group.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.top, 8)
                        ForEach(group.styles) { style in
                            StyleRow(style: style, isCurrent: isCurrent(style)) { choose(.apply(style.id)) }
                        }
                        ForEach(group.presets) { preset in
                            StyleRow(preset: preset, base: editor.styleSheet?[0]) { choose(.add(preset.style)) }
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: 360)
            Divider()
            HStack {
                Button("지금 모양으로 새 스타일…") { isNaming = true }
                Spacer()
                Button("고치기…") {
                    isPresented = false
                    editor.openShapePanel(.style)
                }
            }
            .controlSize(.small)
            .padding(10)
        }
    }

    private func isCurrent(_ style: StyleInfo) -> Bool {
        let state = editor.formatState?.style
        return style.id == (style.isCharStyle ? state?.charId : state?.id)
    }

    private func choose(_ action: StyleAction) {
        isPresented = false
        editor.style(action)
        editor.canvas?.focusDocument()
    }
}

// MARK: - 목록

/// 스타일을 쓰임새로 나눈 묶음. 문서에 스타일이 수십 개여도 실제로 쓰는 것은 몇 개라서 먼저 보인다.
struct StyleGroup: Identifiable {
    let title: String
    var styles: [StyleInfo] = []
    var presets: [StylePreset] = []

    var id: String { title }

    static func groups(_ sheet: StyleSheet?, query: String = "") -> [StyleGroup] {
        guard let sheet else { return [] }
        let query = query.trimmingCharacters(in: .whitespaces)
        func matches(_ name: String) -> Bool { query.isEmpty || name.localizedCaseInsensitiveContains(query) }
        let found = sheet.styles.filter { matches($0.name) }
        return [
            StyleGroup(title: "쓰고 있는 스타일", styles: found.filter { $0.uses > 0 || $0.isBase }),
            StyleGroup(title: "추천 스타일", presets: sheet.missingPresets.filter { matches($0.style.name) }),
            StyleGroup(title: "그 밖의 스타일", styles: found.filter { $0.uses == 0 && !$0.isBase }),
        ].filter { !$0.styles.isEmpty || !$0.presets.isEmpty }
    }
}

/// 이름을 그 스타일의 모양으로 보이는 한 줄.
struct StyleRow: View {
    private let name: String
    private let marker: String?
    private let char: CharFormat
    private let detail: String
    private let hint: String
    private let isCharStyle: Bool
    private let isPreset: Bool
    let isCurrent: Bool
    let action: () -> Void

    @State private var isHovered = false

    init(style: StyleInfo, isCurrent: Bool, showsUses: Bool = false, action: @escaping () -> Void) {
        name = style.name
        marker = style.marker
        char = style.char
        let key = StyleShortcut.label(style.id)
        detail = showsUses ? (style.uses == 0 ? "" : style.isCharStyle ? "\(style.uses)곳" : "문단 \(style.uses)개") : key ?? ""
        hint = [style.summary, key].compactMap { $0 }.joined(separator: " · ")
        isCharStyle = style.isCharStyle
        isPreset = false
        self.isCurrent = isCurrent
        self.action = action
    }

    /// 글꼴은 이 문서의 바탕글(`base`)을 따른다.
    init(preset: StylePreset, base: StyleInfo?, action: @escaping () -> Void) {
        name = preset.style.name
        marker = nil
        var char = preset.style.char ?? CharFormat()
        char.fontName = base?.char.fontName
        char.fontSize = char.fontSize ?? base?.char.fontSize
        self.char = char
        detail = ""
        hint = "누르면 이 스타일을 문서에 넣고 바로 입혀요"
        isCharStyle = preset.style.isCharStyle
        isPreset = true
        isCurrent = false
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isCurrent ? "checkmark" : isCharStyle ? "character" : "paragraphsign")
                    .font(.system(size: 10, weight: isCurrent ? .bold : .regular))
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .frame(width: 14)
                StyleText(text: [marker, name].compactMap { $0 }.joined(separator: " "), char: char)
                Spacer(minLength: 8)
                if isPreset {
                    Image(systemName: "plus.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 30)
            .background(.primary.opacity(isHovered ? 0.08 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(hint)
        .accessibilityLabel("\(name), \(isCharStyle ? "글자 스타일" : "문단 스타일")")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// 글을 스타일의 모양으로 보인다. 목록의 한 줄에 어울리게 크기의 차이는 줄인다.
struct StyleText: View {
    let text: String
    let char: CharFormat

    var body: some View {
        let (font, needsBold) = font
        Text(text)
            .font(font)
            .underline(char.underline == true)
            .strikethrough(char.strikethrough == true)
            .lineLimit(1)
            .overlay {
                // 명조처럼 굵은 글꼴이 따로 없으면 조금 옮겨 겹쳐 찍는다. 문서의 글자도 이렇게 굵어진다.
                if needsBold { Text(text).font(font).lineLimit(1).offset(x: 0.6) }
            }
            .foregroundStyle(color)
            .background(shade)
    }

    private var font: (Font, needsBold: Bool) {
        let size = min(max(8 + (char.fontSize?.points ?? 10) * 0.5, 11), 19)
        let isBold = char.bold == true, isItalic = char.italic == true
        let traits: NSFontTraitMask = [isBold ? .boldFontMask : [], isItalic ? .italicFontMask : []]
        let manager = NSFontManager.shared
        for family in [char.fontName, Self.substitute(char.fontName)].compactMap({ $0 }) {
            if let font = manager.font(withFamily: family, traits: traits, weight: isBold ? 9 : 5, size: size)
                ?? manager.font(withFamily: family, traits: [], weight: 5, size: size)
            {
                return (Font(font), isBold && !manager.traits(of: font).contains(.boldFontMask))
            }
        }
        let system = Font.system(size: size, weight: isBold ? .bold : .regular)
        return (isItalic ? system.italic() : system, false)
    }

    /// 이 맥에 없는 글꼴이면 바탕 계열은 명조로, 나머지는 시스템 글꼴로 보인다.
    private static func substitute(_ name: String?) -> String? {
        let serif = ["바탕", "명조", "궁서", "batang", "myung", "myeong", "serif", "times"]
        guard let name = name?.lowercased(), serif.contains(where: name.contains) else { return nil }
        return "AppleMyungjo"
    }

    /// 검은 글자는 어두운 모드에서 안 보이므로 보통 글자색으로 바꾼다.
    private var color: Color {
        guard let hex = char.textColor, let color = NSColor(Color(hex: hex) ?? .black).usingColorSpace(.sRGB) else { return .primary }
        let brightness = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
        if brightness < 0.2 || brightness > 0.92 { return .primary }
        return color.saturationComponent < 0.1 ? .secondary : Color(nsColor: color)
    }

    private var shade: Color {
        guard let hex = char.shadeColor, hex != "none" else { return .clear }
        return (Color(hex: hex) ?? .clear).opacity(0.6)
    }
}

// MARK: - 새 스타일

/// 고른 곳의 모양에 이름을 붙인다.
struct NewStyleForm: View {
    let editor: DocumentEditor
    let done: () -> Void
    let cancel: () -> Void

    @State private var name = ""
    @State private var isCharStyle = false
    @FocusState private var isNameFocused: Bool

    private var isTaken: Bool { editor.styleSheet?.contains(name: name, isCharStyle: isCharStyle) == true }
    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("지금 모양으로 새 스타일")
                .font(.headline)
            if let char = editor.formatState?.char {
                StyleText(text: trimmed.isEmpty ? "가나다 ABC 123" : trimmed, char: char)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(.quinary, in: .rect(cornerRadius: 6))
            }
            TextField("스타일 이름", text: $name, prompt: Text("예: 장 제목"))
                .textFieldStyle(.roundedBorder)
                .focused($isNameFocused)
                .onSubmit(add)
            Picker("종류", selection: $isCharStyle) {
                Text("문단 전체").tag(false)
                Text("고른 글자만").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text(isTaken ? "같은 이름의 스타일이 이미 있어요" : isCharStyle
                ? "글꼴, 크기, 색처럼 글자 모양만 기억해요" : "글자 모양과 정렬, 간격, 글머리표까지 기억해요")
                .font(.caption)
                .foregroundStyle(isTaken ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            HStack {
                Spacer()
                Button("취소", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("만들기", action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || isTaken)
            }
        }
        .onAppear { isNameFocused = true }
    }

    private func add() {
        guard !trimmed.isEmpty, !isTaken else { return }
        editor.style(.add(NewStyle(name: trimmed, isCharStyle: isCharStyle)))
        editor.canvas?.focusDocument()
        done()
    }
}

// MARK: - 모양 판

/// 모양 판의 "스타일" 쪽: 목록에서 누르면 입히고, 고치기로 들어가면 그 스타일의 모양을 바꾼다.
struct StyleForm: View {
    let editor: DocumentEditor
    let state: StyleState

    @State private var isNaming = false
    @State private var removed: StyleInfo?

    var body: some View {
        Group {
            if let style = editor.styleSheet?[editor.editedStyle] {
                StyleDetail(editor: editor, style: style, remove: remove)
            } else {
                list
            }
        }
        .onAppear { editor.isShowingStyles = true }
        .onDisappear { editor.isShowingStyles = false }
        .alert("‘\(removed?.name ?? "")’ 스타일을 지울까요?", isPresented: Binding(get: { removed != nil }, set: { if !$0 { removed = nil } }),
               presenting: removed) { style in
            Button("모양은 그대로 두고 지우기") { delete(style, replacement: nil) }
            Button(style.isCharStyle ? "둘레 글처럼 바꾸고 지우기" : "바탕글 모양으로 바꾸고 지우기") { delete(style, replacement: 0) }
            Button("취소", role: .cancel) {}
        } message: { style in
            Text(style.isCharStyle ? "이 스타일을 쓰는 글자가 \(style.uses)곳 있어요." : "이 스타일을 쓰는 문단이 \(style.uses)개 있어요.")
        }
    }

    @ViewBuilder private var list: some View {
        Section {
            LabeledContent("이 문단") { Text(state.name ?? "여러 스타일").fontWeight(.semibold) }
            if let id = state.id, state.isChanged {
                VStack(alignment: .leading, spacing: 6) {
                    Text("스타일과 다르게 꾸몄어요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button { editor.style(.apply(id)) } label: { Text("스타일대로 되돌리기").frame(maxWidth: .infinity) }
                        .help("직접 바꾼 모양을 지우고 스타일의 모양으로 돌아가요")
                    Button { editor.style(.redefine(id)) } label: { Text("이 모양으로 스타일 바꾸기").frame(maxWidth: .infinity) }
                        .help("‘\(state.name ?? "")’ 스타일을 쓰는 다른 문단도 함께 바뀌어요")
                }
            } else if let id = state.id, state.hasEmphasis {
                Button("따로 꾸민 글자도 스타일대로") { editor.style(.apply(id, overwrite: true)) }
            }
            if let name = state.charName {
                LabeledContent("이 글자") { Text(name).fontWeight(.semibold) }
                Button("글자 스타일 벗기기") { editor.style(.clearChar) }
            }
        }
        ForEach(StyleGroup.groups(editor.styleSheet)) { group in
            Section(group.title) {
                ForEach(group.styles) { style in
                    HStack(spacing: 2) {
                        StyleRow(style: style, isCurrent: style.id == (style.isCharStyle ? state.charId : state.id), showsUses: true) {
                            editor.style(.apply(style.id))
                            editor.canvas?.focusDocument()
                        }
                        Button { editor.editedStyle = style.id } label: {
                            Label("고치기", systemImage: "slider.horizontal.3").labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .help("‘\(style.name)’ 스타일 고치기")
                        .accessibilityLabel("‘\(style.name)’ 스타일 고치기")
                    }
                    .contextMenu { menu(for: style) }
                }
                ForEach(group.presets) { preset in
                    StyleRow(preset: preset, base: editor.styleSheet?[0]) {
                        editor.style(.add(preset.style))
                        editor.canvas?.focusDocument()
                    }
                }
            }
        }
        Section {
            Button("지금 모양으로 새 스타일…") { isNaming = true }
                .frame(maxWidth: .infinity)
                .popover(isPresented: $isNaming, arrowEdge: .leading) {
                    NewStyleForm(editor: editor) { isNaming = false } cancel: { isNaming = false }
                        .padding(14)
                        .frame(width: 270)
                }
        }
    }

    @ViewBuilder private func menu(for style: StyleInfo) -> some View {
        Button("고치기…") { editor.editedStyle = style.id }
        Button("이 모양으로 바꾸기") { editor.style(.redefine(style.id)) }
            .help("커서를 둔 곳의 모양을 이 스타일에 담아요")
        if !style.isBase {
            Divider()
            Menu("단축키") {
                // 단축키는 목록의 차례를 따르므로, 그 자리로 옮기면 된다.
                ForEach(1..<StyleShortcut.count, id: \.self) { place in
                    Toggle(StyleShortcut.label(place) ?? "", isOn: Binding(
                        get: { style.id == place }, set: { _ in editor.style(.move(style.id, to: place)) }
                    ))
                    .disabled(place >= (editor.styleSheet?.styles.count ?? 0))
                }
            }
            Button("위로 옮기기") { editor.style(.move(style.id, to: style.id - 1)) }
                .disabled(style.id <= 1)
            Button("아래로 옮기기") { editor.style(.move(style.id, to: style.id + 1)) }
                .disabled(style.id + 1 >= (editor.styleSheet?.styles.count ?? 0))
            Divider()
            Button("지우기…", role: .destructive) { remove(style) }
        }
    }

    /// 쓰는 곳이 있으면 어떻게 할지 묻고, 없으면 바로 지운다.
    private func remove(_ style: StyleInfo) {
        if style.uses > 0 { removed = style } else { delete(style, replacement: nil) }
    }

    private func delete(_ style: StyleInfo, replacement: Int?) {
        editor.editedStyle = nil
        editor.style(.delete(style.id, replacement: replacement))
    }
}

/// 스타일 하나를 고치는 화면. 바꾸는 대로 쓰는 곳이 모두 바뀐다.
private struct StyleDetail: View {
    let editor: DocumentEditor
    let style: StyleInfo
    let remove: (StyleInfo) -> Void

    @State private var showsPara = false

    var body: some View {
        Section {
            Button { editor.editedStyle = nil } label: { Label("스타일 목록", systemImage: "chevron.left") }
                .buttonStyle(.borderless)
            StyleSample(style: style)
            if style.isBase {
                LabeledContent("이름") { Text(style.name) }
                    .help("바탕글은 이름을 바꾸거나 지울 수 없어요")
            } else {
                LabeledContent("이름") {
                    CommitField(title: "이름", value: style.name) { typed in
                        let name = typed.trimmingCharacters(in: .whitespaces)
                        guard !name.isEmpty, editor.styleSheet?.contains(name: name, isCharStyle: style.isCharStyle, except: style.id) != true
                        else { return nil }
                        editor.style(.rename(style.id, name))
                        return name
                    }
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                }
            }
            if !style.isCharStyle {
                Picker("Return 뒤에는", selection: Binding(get: { style.next }, set: { editor.style(.setNext(style.id, $0)) })) {
                    Text("같은 스타일").tag(style.id)
                    ForEach((editor.styleSheet?.styles ?? []).filter { !$0.isCharStyle && $0.id != style.id }) { other in
                        Text(other.name).tag(other.id)
                    }
                }
                .help("이 스타일의 문단 끝에서 Return 을 누르면 다음 문단이 이 스타일로 시작해요")
            }
        } footer: {
            Text(uses)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if !style.isCharStyle {
            Picker("모양", selection: $showsPara) {
                Text("글자 모양").tag(false)
                Text("문단 모양").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        if showsPara && !style.isCharStyle {
            ParaShapeForm(target: ShapeTarget(editor: editor, style: style), shape: style.para)
        } else {
            CharShapeForm(target: ShapeTarget(editor: editor, style: style), shape: style.char)
        }
        if !style.isBase {
            Section {
                Button("스타일 지우기…", role: .destructive) { remove(style) }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var uses: String {
        if style.uses == 0 { return "아직 쓰는 곳이 없어요." }
        return style.isCharStyle
            ? "바꾸면 이 스타일을 쓰는 글자 \(style.uses)곳이 함께 바뀌어요."
            : "바꾸면 이 스타일을 쓰는 문단 \(style.uses)개가 함께 바뀌어요."
    }
}

private struct StyleSample: View {
    let style: StyleInfo

    var body: some View {
        StyleText(text: [style.marker, "가나다 ABC 123"].compactMap { $0 }.joined(separator: " "), char: style.char)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: alignment)
    }

    private var alignment: Alignment {
        switch style.para.alignment {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
    }
}

// MARK: - 메뉴

/// 처음 열 개의 스타일은 ⌃1~⌃0 으로 붙인다. 한컴의 Ctrl+1~0 과 같은 차례다.
enum StyleShortcut {
    static let count = 10

    static func key(_ id: Int) -> KeyEquivalent? {
        (0..<count).contains(id) ? KeyEquivalent(Character("\((id + 1) % 10)")) : nil
    }

    static func label(_ id: Int) -> String? {
        key(id).map { "⌃\($0.character)" }
    }
}

/// 서식 메뉴의 스타일 항목들.
struct StyleMenuItems: View {
    let editor: DocumentEditor?

    private var state: StyleState { editor?.formatState?.style ?? StyleState() }

    var body: some View {
        Button("스타일…") { editor?.showShapePanel(.style) }
            .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF6FunctionKey)!)), modifiers: [])
        Menu("스타일 입히기") {
            ForEach((editor?.styleSheet?.styles ?? []).prefix(StyleShortcut.count)) { style in
                Toggle(style.name, isOn: Binding(
                    get: { style.id == (style.isCharStyle ? state.charId : state.id) },
                    set: { _ in editor?.style(.apply(style.id)) }
                ))
                .keyboardShortcut(StyleShortcut.key(style.id).map { KeyboardShortcut($0, modifiers: .control) })
            }
            Divider()
            Button("글자 스타일 벗기기") { editor?.style(.clearChar) }
                .keyboardShortcut("-", modifiers: .control)
                .disabled(state.charId == nil)
            Button("이 모양으로 스타일 바꾸기") { if let id = state.id { editor?.style(.redefine(id)) } }
                .disabled(state.id == nil || !state.isChanged)
        }
    }
}
