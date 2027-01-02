import AppKit
import SwiftUI

/// 문서 창 위쪽의 서식 도구 모음 (한컴 한글의 서식 도구 상자에 해당).
struct FormatBar: View {
    let editor: DocumentEditor

    /// 막대를 놓을 자리. 창이 좁으면 양쪽이 잘리므로 단추를 메뉴로 접고, 이름 칸을 줄이고, 끝으로 메뉴의 화살표까지 뺀다.
    private enum Room {
        case wide, medium, narrow, tight

        var isNarrow: Bool { self == .narrow || self == .tight }
        var styleWidth: CGFloat { switch self { case .wide: 84; case .medium: 64; case .narrow: 48; case .tight: 44 } }
        var fontWidth: CGFloat { switch self { case .wide: 128; case .medium: 84; case .narrow: 60; case .tight: 56 } }
    }

    private var state: FormatState { editor.formatState ?? FormatState() }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(.wide)
            bar(.medium)
            bar(.narrow)
            bar(.tight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func bar(_ room: Room) -> some View {
        let indicator: Visibility = room == .tight ? .hidden : .automatic
        return HStack(spacing: room.isNarrow ? 6 : 8) {
            Toggle(isOn: Binding(get: { editor.isPaintingFormat }, set: { _ in editor.toggleFormatPainter() })) {
                Label("서식 붓", systemImage: "paintbrush.pointed")
                    .labelStyle(.iconOnly)
            }
            .toggleStyle(.button)
            .help("서식 붓: 지금 모양을 복사해서 다음에 드래그한 글자에 입혀요 (모양 복사 ⌥⌘C · 붙이기 ⌥⌘V)")

            StyleMenu(editor: editor, width: room.styleWidth)
            FontNameMenu(current: state.char.fontName ?? (editor.formatState == nil ? "글꼴" : nil), width: room.fontWidth) {
                editor.format(CharFormat(fontName: $0))
            }
            FontSizeField(editor: editor, current: state.char.fontSize?.points)

            if !room.isNarrow { Divider().frame(height: 18) }

            ControlGroup {
                formatToggle("진하게 (⌘B)", symbol: "bold", \.bold)
                formatToggle("기울임 (⌘I)", symbol: "italic", \.italic)
                formatToggle("밑줄 (⌘U)", symbol: "underline", \.underline)
                formatToggle("취소선 (⇧⌘X)", symbol: "strikethrough", \.strikethrough)
            }
            .fixedSize()

            TextColorPicker(editor: editor, hex: state.char.textColor)
            HighlightMenu { editor.format(CharFormat(shadeColor: $0)) }
                .menuIndicator(indicator)

            if !room.isNarrow { Divider().frame(height: 18) }

            if room != .wide {
                AlignmentMenu(editor: editor, current: state.para.alignment)
                    .menuIndicator(indicator)
            } else {
                ControlGroup {
                    ForEach(ParagraphAlignment.allCases) { alignment in
                        formatToggle(alignment.label, symbol: alignment.symbol,
                                     isOn: state.para.alignment == alignment) {
                            editor.format(ParaFormat(alignment: alignment))
                        }
                    }
                }
                .fixedSize()
            }

            if room.isNarrow {
                ListMenu(editor: editor)
                    .menuIndicator(indicator)
            } else {
                ListButtons(editor: editor)
            }
            LineSpacingMenu(editor: editor, current: state.para.lineSpacingPercent, showsValue: !room.isNarrow)
                .menuIndicator(indicator)

            Spacer(minLength: 0)
            Toggle(isOn: Bindable(editor).isShapePanelVisible) {
                Label("모양 판", systemImage: "slider.horizontal.3")
                    .labelStyle(.iconOnly)
            }
            .toggleStyle(.button)
            .help("자간, 장평, 들여쓰기처럼 더 자세한 모양을 정해요 (글자 모양 ⌥L · 문단 모양 ⌥T · 스타일 F6)")
        }
    }

    private func formatToggle(_ title: String, symbol: String, _ path: WritableKeyPath<CharFormat, Bool?>) -> some View {
        formatToggle(title, symbol: symbol, isOn: state.char[keyPath: path] ?? false) { editor.toggle(path) }
    }

    private func formatToggle(
        _ title: String, symbol: String, isOn: Bool, action: @escaping () -> Void
    ) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { _ in action() })) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
        }
        .toggleStyle(.button)
        .help(title)
    }
}

// MARK: - 글꼴

/// 이 맥의 글꼴을 고르는 메뉴.
struct FontNameMenu: View {
    let current: String?
    let width: CGFloat
    /// 영문 글꼴을 고를 때, 되돌아갈 한글 글꼴.
    var likeKorean: String?
    let change: (String) -> Void

    var body: some View {
        Menu {
            if let likeKorean {
                Button("한글 글꼴과 같게") { change(likeKorean) }
                Divider()
            }
            Section("한글 글꼴") {
                ForEach(InstalledFonts.korean, id: \.self) { name in
                    Button(name) { change(name) }
                }
            }
            Section("그 밖의 글꼴") {
                ForEach(InstalledFonts.others, id: \.self) { name in
                    Button(name) { change(name) }
                }
            }
        } label: {
            Text(current ?? "여러 글꼴")
                .lineLimit(1)
                .frame(width: width, alignment: .leading)
        }
        .fixedSize()
        .help("글꼴")
    }
}

/// 이 맥에 설치된 글꼴 (표시 이름). 한글이 들어간 이름을 먼저 보여준다.
private enum InstalledFonts {
    static let all: [String] = {
        let manager = NSFontManager.shared
        let names = manager.availableFontFamilies.map { family in
            manager.localizedName(forFamily: family, face: nil)
        }
        return Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }()

    static let korean = all.filter { $0.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }
    static let others = all.filter { !korean.contains($0) }
}

private struct FontSizeField: View {
    let editor: DocumentEditor
    let current: Double?

    private static let presets: [Double] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 72]

    var body: some View {
        HStack(spacing: 2) {
            CommitField(title: "크기", value: current.map(NumberField.text) ?? "") { typed in
                guard let size = Double(typed.trimmingCharacters(in: .whitespaces)), size > 0 else { return nil }
                editor.setFontSize(size)
                return NumberField.text(size)
            }
            .frame(width: 38)
            .multilineTextAlignment(.trailing)
            .onSubmit { editor.canvas?.focusDocument() }
            Menu {
                ForEach(Self.presets, id: \.self) { size in
                    Button(NumberField.text(size)) { editor.setFontSize(size) }
                }
            } label: {
                Text("pt")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .help("글자 크기")
    }
}

// MARK: - 색

private struct TextColorPicker: View {
    let editor: DocumentEditor
    let hex: String?

    var body: some View {
        ColorPicker(selection: Binding(
            get: { Color(hex: hex) ?? .black },
            set: { editor.format(CharFormat(textColor: $0.hexString)) }
        ), supportsOpacity: false) {
            Label("글자 색", systemImage: "character")
        }
        .labelsHidden()
        .help("글자 색")
    }
}

struct HighlightMenu: View {
    /// 지금 색을 함께 보일 때.
    var current: String?
    /// "#RRGGBB" 이거나, 지우면 "none".
    let change: (String) -> Void

    private static let colors: [(String, String)] = [
        ("노랑", "#FFFF00"), ("연두", "#00FF00"), ("하늘", "#00FFFF"),
        ("분홍", "#FF00FF"), ("주황", "#FFC000"),
    ]

    var body: some View {
        Menu {
            ForEach(Self.colors, id: \.1) { name, hex in
                Button {
                    change(hex)
                } label: {
                    Label {
                        Text(name)
                    } icon: {
                        Image(systemName: "circle.fill")
                            .foregroundStyle(Color(hex: hex) ?? .yellow)
                    }
                }
            }
            Divider()
            Button("형광펜 지우기") { change("none") }
        } label: {
            if let current {
                Label {
                    Text(current == "none" ? "없음" : Self.colors.first { $0.1 == current.uppercased() }?.0 ?? "다른 색")
                } icon: {
                    Image(systemName: current == "none" ? "circle.slash" : "circle.fill")
                        .foregroundStyle(Color(hex: current) ?? .secondary)
                }
            } else {
                Label("형광펜", systemImage: "highlighter")
                    .labelStyle(.iconOnly)
            }
        }
        .fixedSize()
        .help("형광펜")
    }
}

// MARK: - 문단

/// 창이 좁을 때 정렬 단추 여섯 개를 대신하는 메뉴.
private struct AlignmentMenu: View {
    let editor: DocumentEditor
    let current: ParagraphAlignment?

    var body: some View {
        Menu {
            ForEach(ParagraphAlignment.allCases) { alignment in
                Button { editor.format(ParaFormat(alignment: alignment)) } label: { Label(alignment.label, systemImage: alignment.symbol) }
            }
        } label: {
            Label(current?.label ?? "문단 정렬", systemImage: current?.symbol ?? ParagraphAlignment.justify.symbol)
                .labelStyle(.iconOnly)
        }
        .fixedSize()
        .help("문단 정렬")
    }
}

private struct LineSpacingMenu: View {
    let editor: DocumentEditor
    let current: Int?
    let showsValue: Bool

    private static let presets = [100, 130, 160, 180, 200, 300]

    var body: some View {
        Menu {
            ForEach(Self.presets, id: \.self) { percent in
                Button("\(percent)%") { editor.format(.lineSpacing(.percent, Double(percent))) }
            }
        } label: {
            let value = current.map { "\($0)%" } ?? "줄 간격"
            if showsValue {
                Label(value, systemImage: "arrow.up.and.down.text.horizontal")
            } else {
                Image(systemName: "arrow.up.and.down.text.horizontal")
                    .accessibilityLabel(value)
            }
        }
        .fixedSize()
        .help("줄 간격")
    }
}

// MARK: - 색 변환

extension Color {
    /// "#RRGGBB" → Color
    init?(hex: String?) {
        guard var hex = hex?.trimmingCharacters(in: .whitespaces), !hex.isEmpty else { return nil }
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    /// Color → "#RRGGBB" (sRGB)
    var hexString: String {
        let color = NSColor(self).usingColorSpace(.sRGB) ?? .black
        let r = Int((color.redComponent * 255).rounded())
        let g = Int((color.greenComponent * 255).rounded())
        let b = Int((color.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
