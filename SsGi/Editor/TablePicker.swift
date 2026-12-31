import SwiftUI

/// 격자 위에서 줄·칸 수를 고르는 판. 표 넣기와 셀 나누기가 함께 쓴다.
/// 격자를 누르면 바로 실행되고, 격자보다 크게 만들 때는 아래 칸에 수를 넣는다.
struct TableSizePicker: View {
    let gridRows: Int
    let gridCols: Int
    let limit: ClosedRange<Int>
    let buttonTitle: String
    let onPick: (_ rows: Int, _ cols: Int) -> Void
    var onCancel: (() -> Void)?

    @State private var rows: Int
    @State private var cols: Int
    @State private var hovered: Size?

    private struct Size: Equatable {
        var rows: Int
        var cols: Int
    }

    private static let cell: CGFloat = 20
    private static let gap: CGFloat = 3

    init(gridRows: Int, gridCols: Int, limit: ClosedRange<Int>, initial: (rows: Int, cols: Int), buttonTitle: String,
         onCancel: (() -> Void)? = nil, onPick: @escaping (_ rows: Int, _ cols: Int) -> Void) {
        self.gridRows = gridRows
        self.gridCols = gridCols
        self.limit = limit
        self.buttonTitle = buttonTitle
        self.onCancel = onCancel
        self.onPick = onPick
        _rows = State(initialValue: initial.rows)
        _cols = State(initialValue: initial.cols)
    }

    private var shown: Size { hovered ?? Size(rows: rows, cols: cols) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(shown.rows)줄 × \(shown.cols)칸")
                .font(.headline)
                .monospacedDigit()
                .contentTransition(.numericText())

            grid

            Divider()

            HStack(spacing: 12) {
                number("줄", value: $rows)
                number("칸", value: $cols)
                Spacer(minLength: 8)
                if let onCancel {
                    Button("취소", role: .cancel, action: onCancel)
                        .keyboardShortcut(.cancelAction)
                }
                Button(buttonTitle) { onPick(clamped(rows), clamped(cols)) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize()
    }

    private var grid: some View {
        let step = Self.cell + Self.gap
        return Canvas { context, _ in
            for row in 0..<gridRows {
                for col in 0..<gridCols {
                    let rect = CGRect(x: CGFloat(col) * step, y: CGFloat(row) * step, width: Self.cell, height: Self.cell)
                    let path = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3)
                    let isChosen = row < shown.rows && col < shown.cols
                    context.fill(path, with: .color(isChosen ? .accentColor.opacity(0.35) : .primary.opacity(0.05)))
                    context.stroke(path, with: .color(isChosen ? .accentColor : .secondary.opacity(0.45)), lineWidth: 1)
                }
            }
        }
        .frame(width: CGFloat(gridCols) * step - Self.gap, height: CGFloat(gridRows) * step - Self.gap)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case let .active(point): hovered = size(at: point)
            case .ended: hovered = nil
            }
        }
        .gesture(
            // 누른 채 끌어도 고를 수 있게 한다. 손을 뗀 자리로 정한다.
            DragGesture(minimumDistance: 0)
                .onChanged { hovered = size(at: $0.location) }
                .onEnded { value in
                    let size = size(at: value.location)
                    onPick(size.rows, size.cols)
                }
        )
        // 화면 읽기 사용자는 아래의 줄·칸 수를 쓴다.
        .accessibilityHidden(true)
    }

    private func size(at point: CGPoint) -> Size {
        let step = Self.cell + Self.gap
        return Size(rows: min(max(Int(point.y / step) + 1, 1), gridRows), cols: min(max(Int(point.x / step) + 1, 1), gridCols))
    }

    private func number(_ title: String, value: Binding<Int>) -> some View {
        HStack(spacing: 4) {
            TextField(title, value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 44)
            Stepper(title, value: value, in: limit)
                .labelsHidden()
            Text(title)
        }
        .fixedSize()
    }

    private func clamped(_ value: Int) -> Int { min(max(value, limit.lowerBound), limit.upperBound) }
}

/// 창 도구 막대의 표 넣기 단추.
struct InsertTableButton: View {
    @Bindable var editor: DocumentEditor

    var body: some View {
        Button {
            editor.isTablePickerPresented = true
        } label: {
            Label("표 넣기", systemImage: "tablecells")
        }
        .help("표 넣기 (⌃⌘T)")
        .popover(isPresented: $editor.isTablePickerPresented, arrowEdge: .bottom) {
            TableSizePicker(gridRows: 8, gridCols: 10, limit: 1...100, initial: (3, 3), buttonTitle: "넣기") { rows, cols in
                editor.isTablePickerPresented = false
                editor.insertTable(rows: rows, cols: cols)
            }
            .padding(16)
        }
    }
}

/// 셀 나누기 창.
struct SplitCellsSheet: View {
    let editor: DocumentEditor
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("셀 나누기")
                    .font(.headline)
                Text(description)
                    .foregroundStyle(.secondary)
            }
            TableSizePicker(gridRows: 5, gridCols: 11, limit: 1...50, initial: (1, 2), buttonTitle: "나누기",
                            onCancel: { dismiss() }) { rows, cols in
                // 1줄 1칸은 나눌 것이 없다.
                guard rows * cols > 1 else {
                    NSSound.beep()
                    return
                }
                dismiss()
                editor.table(.splitCells(rows: rows, cols: cols))
            }
        }
        .padding(20)
        .fixedSize()
    }

    private var description: String {
        let count = editor.table?.targetCellCount ?? 1
        return count > 1 ? "고른 셀 \(count)개를 각각 몇 줄, 몇 칸으로 나눌까요?" : "이 셀을 몇 줄, 몇 칸으로 나눌까요?"
    }
}
