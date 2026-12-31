import SwiftUI

/// 커서가 표 안에 있을 때 표 오른쪽 여백에 붙는 세로 도구 막대.
/// 글을 가리지 않게 여백에 두고, 처음 쓰는 사람도 알 수 있게 단추마다 이름을 함께 보인다.
struct TableToolbar: View {
    let editor: DocumentEditor

    @State private var isFillPresented = false
    @State private var isBorderPresented = false

    var body: some View {
        let commands = TableCommands(table: editor.table)
        VStack(spacing: 1) {
            menu("줄", symbol: "rectangle.split.1x2", help: "줄 추가·지우기 (추가 ⌃⌘↑ ⌃⌘↓)") {
                TableCommandButtons(editor: editor, commands: commands.insertRows)
                Divider()
                TableCommandButtons(editor: editor, commands: [commands.equalizeHeights])
                Divider()
                TableCommandButtons(editor: editor, commands: [commands.deleteRows])
            }
            menu("칸", symbol: "rectangle.split.2x1", help: "칸 추가·지우기 (추가 ⌃⌘← ⌃⌘→)") {
                TableCommandButtons(editor: editor, commands: commands.insertColumns)
                Divider()
                TableCommandButtons(editor: editor, commands: [commands.equalizeWidths])
                Divider()
                TableCommandButtons(editor: editor, commands: [commands.deleteColumns])
            }
            separator
            button("합치기", symbol: commands.merge.symbol,
                   help: commands.merge.isEnabled ? "고른 셀 합치기 (⌃⌘M)" : "합칠 셀을 끌어서 고르세요") {
                editor.table(.mergeCells)
            }
            .disabled(!commands.merge.isEnabled)
            button("나누기", symbol: "arrow.up.left.and.arrow.down.right", help: "셀 나누기") {
                editor.isSplitCellsPresented = true
            }
            separator
            button("배경", symbol: "paintpalette", help: "셀 배경색") { isFillPresented = true }
                .popover(isPresented: $isFillPresented, arrowEdge: .trailing) { TableFillPicker(editor: editor) }
            button("테두리", symbol: "rectangle.split.2x2", help: "셀 테두리") { isBorderPresented = true }
                .popover(isPresented: $isBorderPresented, arrowEdge: .trailing) { TableBorderPicker(editor: editor) }
            menu("맞춤", symbol: "align.vertical.center", help: "셀 안에서 글의 세로 위치") {
                TableCommandButtons(editor: editor, commands: commands.alignments)
            }
            separator
            menu("계산", symbol: "sum", help: "합계·평균·곱. 숫자와 빈 셀을 함께 고르면 빈 셀에 결과가 들어가요") {
                TableFormulaMenu(editor: editor)
            }
            menu("더 보기", symbol: "ellipsis.circle", help: "표 전체 고르기, 비우기, 지우기") {
                Button { editor.selectWholeTable() } label: { Label("표 전체 고르기", systemImage: "square.dashed.inset.filled") }
                TableCommandButtons(editor: editor, commands: [commands.clear])
                Divider()
                Button("이 도구 막대 숨기기") { editor.isTableToolbarVisible = false }
                Divider()
                TableCommandButtons(editor: editor, commands: [commands.deleteTable])
            }
        }
        .padding(4)
        // 어두운 모드에서 흰 종이가 비치면 글자가 흐려 보여서 불투명하게 둔다.
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.18), radius: 5, y: 1)
        .padding(6)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("표 도구")
    }

    private var separator: some View {
        Divider().frame(width: 34).padding(.vertical, 2)
    }

    private func button(_ title: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { TableToolLabel(title: title, symbol: symbol) }
            .buttonStyle(TableToolButtonStyle())
            .help(help)
    }

    private func menu(
        _ title: String, symbol: String, help: String, @ViewBuilder content: () -> some View
    ) -> some View {
        Menu(content: content) { TableToolLabel(title: title, symbol: symbol) }
            .menuStyle(.button)
            .buttonStyle(TableToolButtonStyle())
            .menuIndicator(.hidden)
            .help(help)
    }
}

private struct TableToolLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .frame(height: 16)
            Text(title)
                .font(.system(size: 10))
        }
        .frame(width: 42, height: 34)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

private struct TableToolButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? .primary : .tertiary)
            .background(
                .primary.opacity(configuration.isPressed ? 0.16 : isHovered && isEnabled ? 0.08 : 0),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

/// 계산식 메뉴 내용. 무엇이 더해지는지 헷갈리지 않게 방향으로 나눠 보인다.
struct TableFormulaMenu: View {
    let editor: DocumentEditor?

    var body: some View {
        let commands = TableCommands(table: editor?.table).formulas
        Section("왼쪽 셀들로") {
            TableCommandButtons(editor: editor, commands: commands.filter { $0.isRowFormula })
        }
        Section("위쪽 셀들로") {
            TableCommandButtons(editor: editor, commands: commands.filter { !$0.isRowFormula })
        }
    }
}

private extension TableCommand {
    var isRowFormula: Bool {
        if case let .formula(formula) = action { return formula.direction == .left }
        return false
    }
}

/// 셀 배경색 고르기.
struct TableFillPicker: View {
    let editor: DocumentEditor

    private var current: String? { editor.table?.info.fillColor?.uppercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TableScopeHeader(editor: editor, title: "셀 배경")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 8), count: 6), spacing: 8) {
                ForEach(TableFill.colors, id: \.hex) { color in
                    Button {
                        editor.table(.fill(color.hex))
                    } label: {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color(hex: color.hex) ?? .gray)
                            .strokeBorder(current == color.hex ? Color.accentColor : .secondary.opacity(0.4),
                                          lineWidth: current == color.hex ? 2.5 : 1)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .help(color.name)
                    .accessibilityLabel(color.name)
                }
            }
            HStack {
                Button("배경 없음") { editor.table(.fill(nil)) }
                Spacer()
                ColorPicker("다른 색", selection: Binding(
                    get: { Color(hex: current) ?? .white },
                    set: { editor.table(.fill($0.hexString)) }
                ), supportsOpacity: false)
                .fixedSize()
            }
        }
        .padding(14)
        .frame(width: 248)
    }
}

/// 셀 테두리 고르기: 선 모양을 정하고, 바꿀 자리를 누르면 바로 적용된다.
struct TableBorderPicker: View {
    @Bindable var editor: DocumentEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TableScopeHeader(editor: editor, title: "셀 테두리")

            Grid(alignment: .leading, verticalSpacing: 8) {
                GridRow {
                    Text("선").foregroundStyle(.secondary)
                    Picker("선", selection: $editor.borderLine.kind) {
                        ForEach(TableBorderLine.Kind.allCases.filter { $0 != .none }) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                }
                GridRow {
                    Text("굵기").foregroundStyle(.secondary)
                    Picker("굵기", selection: $editor.borderLine.width) {
                        ForEach(TableBorderLine.widths, id: \.index) { Text("\($0.millimeters)mm").tag($0.index) }
                    }
                    .labelsHidden()
                }
                GridRow {
                    Text("색").foregroundStyle(.secondary)
                    ColorPicker("색", selection: Binding(
                        get: { Color(hex: editor.borderLine.color) ?? .black },
                        set: { editor.borderLine.color = $0.hexString }
                    ), supportsOpacity: false)
                    .labelsHidden()
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 6), count: 4), spacing: 6) {
                ForEach(TableBorderPreset.allCases) { preset in
                    Button {
                        editor.table(.borders(preset.edges, preset == .none ? .none : editor.borderLine))
                    } label: {
                        VStack(spacing: 4) {
                            BorderIcon(edges: preset == .none ? [] : preset.edges)
                            Text(preset.label).font(.system(size: 10))
                        }
                        .frame(width: 56, height: 44)
                    }
                    .buttonStyle(TableToolButtonStyle())
                    .disabled(preset.isInsideOnly && editor.table?.canMerge != true)
                }
            }
        }
        .padding(14)
        .frame(width: 270)
    }
}

/// 배경·테두리 창의 제목과, 어느 셀에 적용되는지. 셀 하나면 표 전체를 고르는 단추를 함께 보인다.
private struct TableScopeHeader: View {
    let editor: DocumentEditor
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline)
            HStack {
                Text(editor.table?.scope ?? "표 안을 누르세요")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if editor.table?.block != editor.table?.info.whole {
                    Button("표 전체") { editor.selectWholeTable() }
                        .buttonStyle(.link)
                }
            }
            .font(.callout)
        }
    }
}

/// 바뀔 선만 진하게 그린 작은 표 그림.
private struct BorderIcon: View {
    let edges: [CellEdge]

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
            for edge in CellEdge.allCases {
                context.stroke(path(edge, in: rect), with: .color(.secondary.opacity(0.6)),
                               style: StrokeStyle(lineWidth: 1, dash: [1.5, 2]))
            }
            for edge in edges {
                context.stroke(path(edge, in: rect), with: .foreground, style: StrokeStyle(lineWidth: 2, lineCap: .square))
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }

    private func path(_ edge: CellEdge, in rect: CGRect) -> Path {
        let (start, end) = switch edge {
        case .top: (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY))
        case .bottom: (CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY))
        case .left: (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY))
        case .right: (CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY))
        case .insideHorizontal: (CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY))
        case .insideVertical: (CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.midX, y: rect.maxY))
        }
        return Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
    }
}
