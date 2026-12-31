import SwiftUI

/// 표 명령 하나. 메뉴 막대·오른쪽 클릭 메뉴·표 도구 막대가 같은 목록을 쓴다.
struct TableCommand: Identifiable {
    var title: String
    var symbol: String
    var action: TableAction
    var isEnabled = true
    var isOn = false
    var shortcut: KeyboardShortcut?

    var id: String { title }
}

/// 지금 고른 셀에 맞춘 표 명령들. 여러 줄·칸을 골랐으면 그 수만큼 추가한다.
struct TableCommands {
    let table: TableState?

    private var isInTable: Bool { table != nil }
    private var rowCount: Int { min(table?.block?.rowCount ?? 1, 100) }
    private var colCount: Int { min(table?.block?.colCount ?? 1, 100) }
    private var rows: String { rowCount > 1 ? "\(rowCount)줄" : "줄" }
    private var cols: String { colCount > 1 ? "\(colCount)칸" : "칸" }

    private static func arrow(_ key: KeyEquivalent) -> KeyboardShortcut {
        KeyboardShortcut(key, modifiers: [.control, .command])
    }

    var insertRows: [TableCommand] {
        [
            TableCommand(title: "위에 \(rows) 추가", symbol: "arrow.up.to.line",
                         action: .insertRows(below: false, count: rowCount, enter: false),
                         isEnabled: isInTable, shortcut: Self.arrow(.upArrow)),
            TableCommand(title: "아래에 \(rows) 추가", symbol: "arrow.down.to.line",
                         action: .insertRows(below: true, count: rowCount, enter: false),
                         isEnabled: isInTable, shortcut: Self.arrow(.downArrow)),
        ]
    }

    var insertColumns: [TableCommand] {
        [
            TableCommand(title: "왼쪽에 \(cols) 추가", symbol: "arrow.left.to.line",
                         action: .insertColumns(right: false, count: colCount),
                         isEnabled: isInTable, shortcut: Self.arrow(.leftArrow)),
            TableCommand(title: "오른쪽에 \(cols) 추가", symbol: "arrow.right.to.line",
                         action: .insertColumns(right: true, count: colCount),
                         isEnabled: isInTable, shortcut: Self.arrow(.rightArrow)),
        ]
    }

    var deleteRows: TableCommand {
        TableCommand(title: "\(rows) 지우기", symbol: "minus.square", action: .deleteRows, isEnabled: isInTable)
    }

    var deleteColumns: TableCommand {
        TableCommand(title: "\(cols) 지우기", symbol: "minus.square", action: .deleteColumns, isEnabled: isInTable)
    }

    var deleteTable: TableCommand {
        TableCommand(title: "표 지우기", symbol: "trash", action: .deleteTable, isEnabled: isInTable)
    }

    var equalizeHeights: TableCommand {
        TableCommand(title: "줄 높이를 같게", symbol: "equal", action: .equalizeHeights, isEnabled: isInTable)
    }

    var equalizeWidths: TableCommand {
        TableCommand(title: "칸 너비를 같게", symbol: "equal", action: .equalizeWidths, isEnabled: isInTable)
    }

    var merge: TableCommand {
        TableCommand(title: "셀 합치기", symbol: "arrow.down.right.and.arrow.up.left", action: .mergeCells,
                     isEnabled: table?.canMerge ?? false,
                     shortcut: KeyboardShortcut("m", modifiers: [.control, .command]))
    }

    var clear: TableCommand {
        TableCommand(title: "셀 내용 비우기", symbol: "eraser", action: .clearCells, isEnabled: isInTable)
    }

    var alignments: [TableCommand] {
        [("위", "align.vertical.top", 0), ("가운데", "align.vertical.center", 1), ("아래", "align.vertical.bottom", 2)]
            .map { name, symbol, value in
                TableCommand(title: "셀 \(name) 맞춤", symbol: symbol, action: .verticalAlign(value),
                             isEnabled: isInTable, isOn: table?.info.verticalAlign == value)
            }
    }

    var fills: [TableCommand] {
        [TableCommand(title: "배경 없음", symbol: "square.dashed", action: .fill(nil), isEnabled: isInTable,
                      isOn: isInTable && table?.info.fillColor == nil)]
            + TableFill.colors.map { name, hex in
                TableCommand(title: name, symbol: "square.fill", action: .fill(hex), isEnabled: isInTable,
                             isOn: table?.info.fillColor?.uppercased() == hex)
            }
    }

    /// `line` 은 테두리 창에서 마지막으로 고른 선이다.
    func borders(_ line: TableBorderLine) -> [TableCommand] {
        TableBorderPreset.allCases.map { preset in
            TableCommand(title: preset.label, symbol: preset.symbol,
                         action: .borders(preset.edges, preset == .none ? .none : line),
                         isEnabled: isInTable && (!preset.isInsideOnly || (table?.canMerge ?? false)))
        }
    }

    var formulas: [TableCommand] {
        TableFormula.all.map {
            TableCommand(title: $0.label, symbol: $0.direction == .left ? "arrow.right" : "arrow.down",
                         action: .formula($0), isEnabled: isInTable)
        }
    }
}

/// 셀 배경으로 고르기 좋은 옅은 색들. 글자가 잘 읽히는 밝기만 모았다.
enum TableFill {
    static let colors: [(name: String, hex: String)] = [
        ("연한 회색", "#F2F2F2"), ("회색", "#D9D9D9"), ("진한 회색", "#BFBFBF"), ("파랑", "#DCE6F2"),
        ("하늘", "#D5EDFA"), ("민트", "#D5F0EA"), ("연두", "#E2F0D9"), ("노랑", "#FFF2CC"),
        ("살구", "#FBE5D6"), ("분홍", "#FADADD"), ("보라", "#E6E0EC"), ("남색", "#1F4E79"),
    ]
}

/// 자주 쓰는 테두리 모양. 블록의 바깥 선과 안쪽 선을 가려 한 번에 바꾼다.
enum TableBorderPreset: String, CaseIterable, Identifiable {
    case all, outside, inside, top, bottom, left, right, none

    var id: Self { self }

    var label: String {
        switch self {
        case .all: "모든 선"
        case .outside: "바깥 선"
        case .inside: "안쪽 선"
        case .top: "위 선"
        case .bottom: "아래 선"
        case .left: "왼쪽 선"
        case .right: "오른쪽 선"
        case .none: "선 없애기"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .outside: "square"
        case .inside: "plus"
        case .top: "square.topthird.inset.filled"
        case .bottom: "square.bottomthird.inset.filled"
        case .left: "square.leftthird.inset.filled"
        case .right: "square.rightthird.inset.filled"
        case .none: "square.dashed"
        }
    }

    var edges: [CellEdge] {
        switch self {
        case .all, .none: CellEdge.allCases
        case .outside: [.top, .bottom, .left, .right]
        case .inside: [.insideHorizontal, .insideVertical]
        case .top: [.top]
        case .bottom: [.bottom]
        case .left: [.left]
        case .right: [.right]
        }
    }

    var isInsideOnly: Bool { self == .inside }
}

extension TableState {
    /// 셀을 두 개 넘게 골랐는지 (합치기·안쪽 선에 필요하다).
    var canMerge: Bool { block.map { $0 != info.caretCell.block } ?? false }

    /// 고른 셀의 수 (합친 셀은 하나로 센다).
    var targetCellCount: Int {
        let target = target
        return info.cells.count { target.contains(row: $0.row, col: $0.col) }
    }

    /// 명령이 어디에 적용되는지 알려 주는 말.
    var scope: String {
        guard let block, canMerge else { return "지금 셀에 적용" }
        return block == info.whole ? "표 전체에 적용" : "고른 셀 \(targetCellCount)개에 적용"
    }
}

/// 표 명령들을 메뉴 항목으로 늘어놓는다.
struct TableCommandButtons: View {
    let editor: DocumentEditor?
    let commands: [TableCommand]
    var hasShortcuts = false

    var body: some View {
        ForEach(commands) { command in
            Group {
                if command.isOn {
                    Toggle(isOn: Binding(get: { true }, set: { _ in editor?.table(command.action) })) { label(command) }
                } else {
                    Button { editor?.table(command.action) } label: { label(command) }
                }
            }
            .disabled(!command.isEnabled)
            .keyboardShortcut(hasShortcuts ? command.shortcut : nil)
        }
    }

    private func label(_ command: TableCommand) -> some View {
        Label {
            Text(command.title)
        } icon: {
            if case let .fill(hex?) = command.action {
                Image(systemName: command.symbol).foregroundStyle(Color(hex: hex) ?? .gray)
            } else {
                Image(systemName: command.symbol)
            }
        }
    }
}
