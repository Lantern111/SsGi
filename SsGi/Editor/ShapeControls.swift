import AppKit
import SwiftUI

// 모양 판에 쓰는 칸들. 값이 nil 이면 고른 곳에 여러 값이 섞여 있다는 뜻이다.
// 편집은 엔진에서 차례로 처리되므로, 바꾼 값이 돌아올 때까지는 여기서 들고 있는 값을 보인다.

/// 값을 치고 있는 칸. Return 없이 문서를 눌러도, 커서가 옮겨 가기 전에 반영해서 고르고 있던 글에 적용되게 한다.
@Observable
final class OpenField {
    /// 보낸 편집이 모두 처리될 때마다 올라간다. 칸은 들고 있던 값을 놓고 문서의 값을 보인다.
    private(set) var settled = 0
    @ObservationIgnored private var submit: (() -> Void)?

    func open(_ submit: @escaping () -> Void) { self.submit = submit }
    func close() { submit = nil }
    func settle() { settled += 1 }

    func commit() {
        let submit = submit
        close()
        submit?()
    }
}

/// 글자로 고치는 칸. Return 을 누르거나 칸을 떠나면 반영한다.
struct CommitField: View {
    let title: String
    /// 지금 문서의 값.
    let value: String
    var prompt: String?
    /// 친 글을 반영하고, 칸에 보일 글을 돌려준다. 쓸 수 없는 글이면 nil.
    let commit: (String) -> String?

    @Environment(OpenField.self) private var openField: OpenField?
    @State private var text = ""
    /// 보냈지만 아직 돌아오지 않은 값.
    @State private var sent: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $text, prompt: prompt.map { Text($0) })
            .focused($isFocused)
            .onSubmit(submit)
            .onChange(of: value, initial: true, showValue)
            .onChange(of: openField?.settled) { if sent != nil { showValue() } }
            .onChange(of: text) { if text != sent ?? value { openField?.open(submit) } }
            .onChange(of: isFocused) { if !isFocused { submit() } }
            .onDisappear { openField?.close() }
    }

    private func showValue() {
        sent = nil
        text = value
    }

    private func submit() {
        openField?.close()
        // 칸을 떠나기만 해도 불리므로 그대로면 아무것도 하지 않는다. 보이는 것보다 자세한 값이 지워지면 안 된다.
        guard text != sent ?? value else { return }
        sent = commit(text)
        text = sent ?? value
    }
}

/// 숫자 칸과 위아래 화살표.
struct NumberField: View {
    let title: String
    let value: Double?
    let unit: String
    let range: ClosedRange<Double>
    var step = 1.0
    /// 여러 값이 섞였을 때 화살표가 시작하는 값.
    var standard = 0.0
    /// 여러 값이 섞였을 때 화살표가 하는 일. 저마다 그만큼 바꾼다.
    var changeEach: ((Double) -> Void)?
    let change: (Double) -> Void

    @Environment(OpenField.self) private var openField: OpenField?
    /// 보냈지만 아직 돌아오지 않은 값.
    @State private var sent: Double?

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                CommitField(title: title, value: (sent ?? value).map(Self.text) ?? "", prompt: value == nil ? "여러 값" : "0") { typed in
                    Double(typed.filter { $0.isNumber || $0 == "." || $0 == "-" }).map { Self.text(send($0)) }
                }
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 58)
                .onKeyPress(.upArrow) { nudge(by: step) }
                .onKeyPress(.downArrow) { nudge(by: -step) }
                Text(unit)
                    .foregroundStyle(.secondary)
                    .frame(width: 18, alignment: .leading)
                Stepper(title, onIncrement: { nudge(by: step) }, onDecrement: { nudge(by: -step) })
                    .labelsHidden()
            }
        }
        .onChange(of: value) { sent = nil }
        .onChange(of: openField?.settled) { sent = nil }
    }

    @discardableResult
    private func nudge(by amount: Double) -> KeyPress.Result {
        if let changeEach, value == nil, sent == nil {
            changeEach(amount)
        } else {
            send((sent ?? value ?? standard) + amount)
        }
        return .handled
    }

    @discardableResult
    private func send(_ number: Double) -> Double {
        let number = min(max(number, range.lowerBound), range.upperBound)
        sent = number
        change(number)
        return number
    }

    nonisolated static func text(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }
}

/// 막대와 숫자 칸. 막대를 끄는 동안 문서에 바로 보인다.
struct SliderField: View {
    let title: String
    let value: Int?
    let range: ClosedRange<Int>
    /// 꾸미지 않은 글자의 값.
    let standard: Int
    var changeEach: ((Int) -> Void)?
    let change: (Int) -> Void

    /// 막대로 고른 값. 손을 떼도 문서가 따라올 때까지는 이 값을 보인다.
    @State private var dragged: Double?
    @State private var isDragging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            NumberField(
                title: title, value: dragged ?? value.map(Double.init), unit: "%",
                range: Double(range.lowerBound)...Double(range.upperBound), standard: Double(standard),
                changeEach: changeEach.map { change in { change(Int($0)) } }
            ) { change(Int($0.rounded())) }
            Slider(value: Binding(get: { position }, set: drag), in: Double(range.lowerBound)...Double(range.upperBound)) {
                Text(title)
            } onEditingChanged: {
                isDragging = $0
                dropIfReached()
            }
            .labelsHidden()
            .controlSize(.small)
        }
        .onChange(of: value) { dropIfReached() }
    }

    private var position: Double { dragged ?? Double(value ?? standard) }

    private func drag(to new: Double) {
        let new = new.rounded()
        guard new != position else { return }
        dragged = new
        change(Int(new))
    }

    private func dropIfReached() {
        if !isDragging, dragged == value.map(Double.init) { dragged = nil }
    }
}

/// 켜고 끄는 단추들을 한 줄로.
struct ToggleRow: View {
    struct Item: Identifiable {
        let title: String
        let symbol: String
        let isOn: Bool
        let action: () -> Void
        var id: String { title }
    }

    let items: [Item]

    var body: some View {
        ControlGroup {
            ForEach(items) { item in
                Toggle(isOn: Binding(get: { item.isOn }, set: { _ in item.action() })) {
                    Label(item.title, systemImage: item.symbol)
                        .labelStyle(.iconOnly)
                }
                .toggleStyle(.button)
                .help(item.title)
            }
        }
        .fixedSize()
        .frame(maxWidth: .infinity)
    }
}

/// 여러 가지 가운데 하나를 고르는 메뉴. 값이 섞여 있으면 "여러 값"을 보인다.
struct ChoicePicker<Value: Hashable>: View {
    let title: String
    let value: Value?
    let choices: [(value: Value, label: String)]
    var sample: ((Value) -> NSImage?)?
    let change: (Value) -> Void

    var body: some View {
        Picker(title, selection: Binding(get: { value }, set: { if let new = $0 { change(new) } })) {
            if value == nil { Text("여러 값").tag(Value?.none) }
            ForEach(choices, id: \.value) { choice in
                if let image = sample?(choice.value) {
                    Label { Text(choice.label) } icon: { Image(nsImage: image) }.tag(Value?.some(choice.value))
                } else {
                    Text(choice.label).tag(Value?.some(choice.value))
                }
            }
        }
    }
}

/// 색 칸.
struct ColorField: View {
    let title: String
    let hex: String?
    let change: (String) -> Void

    var body: some View {
        ColorPicker(title, selection: Binding(
            get: { Color(hex: hex) ?? .black },
            set: { change($0.hexString) }
        ), supportsOpacity: false)
    }
}

extension LineShape {
    /// 메뉴에서 글자 옆에 보일 선 견본.
    var sample: NSImage {
        let image = NSImage(size: NSSize(width: 44, height: 12), flipped: false) { rect in
            NSColor.black.setStroke()
            func line(_ y: CGFloat, width: CGFloat = 1, dash: [CGFloat] = [], round: Bool = false) {
                let path = NSBezierPath()
                path.move(to: NSPoint(x: rect.minX + 1, y: y))
                path.line(to: NSPoint(x: rect.maxX - 1, y: y))
                path.lineWidth = width
                if round { path.lineCapStyle = .round }
                if !dash.isEmpty { path.setLineDash(dash, count: dash.count, phase: 0) }
                path.stroke()
            }
            func wave(_ y: CGFloat) {
                let path = NSBezierPath()
                path.move(to: NSPoint(x: rect.minX + 1, y: y))
                for x in stride(from: rect.minX + 1, to: rect.maxX - 4, by: 4) {
                    let bend: CGFloat = Int((x - rect.minX) / 4) % 2 == 0 ? 3 : -3
                    path.curve(to: NSPoint(x: x + 4, y: y), controlPoint1: NSPoint(x: x + 1.3, y: y + bend),
                               controlPoint2: NSPoint(x: x + 2.7, y: y + bend))
                }
                path.stroke()
            }
            switch self {
            case .solid: line(6)
            case .longDash: line(6, dash: [6, 2])
            case .dot: line(6, dash: [2, 2])
            case .dashDot: line(6, dash: [6, 2, 2, 2])
            case .dashDotDot: line(6, dash: [6, 2, 2, 2, 2, 2])
            case .longerDash: line(6, dash: [10, 3])
            case .roundDot: line(6, width: 2, dash: [0.1, 4], round: true)
            case .double: line(4.5); line(7.5)
            case .thinThick: line(8.5, width: 0.7); line(5, width: 2)
            case .thickThin: line(8, width: 2); line(4.5, width: 0.7)
            case .triple: line(9, width: 0.7); line(6, width: 1.6); line(3, width: 0.7)
            case .wave: wave(6)
            case .doubleWave: wave(4); wave(8)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
