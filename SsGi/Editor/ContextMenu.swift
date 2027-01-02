import AppKit
import SwiftUI

/// 문서에서 오른쪽 클릭할 때 뜨는 메뉴. 자주 쓰는 편집·서식만 모았다.
@MainActor
struct ContextMenuBuilder {
    let editor: DocumentEditor

    func menu() -> NSMenu {
        let menu = NSMenu()
        let hasSelection = editor.hasSelection

        menu.addItem(action("오려 두기", key: "x", enabled: hasSelection) { editor.cut() })
        menu.addItem(action("복사하기", key: "c", enabled: hasSelection) { editor.copy() })
        menu.addItem(action("붙이기", key: "v", enabled: editor.canPaste) { editor.paste() })
        menu.addItem(action("서식 없이 붙이기", key: "v", modifiers: [.command, .option, .shift],
                            enabled: editor.canPaste) { editor.pastePlain() })
        menu.addItem(.separator())
        menu.addItem(action("모두 선택", key: "a") { editor.perform(.selectAll) })
        menu.addItem(.separator())
        addTableItems(to: menu)

        let state = editor.formatState ?? FormatState()
        for (title, key, path) in [("진하게", "b", \CharFormat.bold), ("기울임", "i", \.italic), ("밑줄", "u", \.underline)] {
            menu.addItem(toggle(title, key: key, isOn: state.char[keyPath: path] ?? false) { editor.toggle(path) })
        }
        menu.addItem(action("글자 모양…", key: "l", modifiers: .option) { editor.showShapePanel(.char) })
        menu.addItem(action("문단 모양…", key: "t", modifiers: .option) { editor.showShapePanel(.para) })

        let alignment = NSMenuItem(title: "문단 정렬", action: nil, keyEquivalent: "")
        let alignmentMenu = NSMenu()
        for option in ParagraphAlignment.allCases {
            alignmentMenu.addItem(toggle(option.label, isOn: state.para.alignment == option) {
                editor.format(ParaFormat(alignment: option))
            })
        }
        alignment.submenu = alignmentMenu
        menu.addItem(alignment)
        menu.addItem(listItem(state.list))
        menu.addItem(styleItem(state.style))

        let spacing = NSMenuItem(title: "줄 간격", action: nil, keyEquivalent: "")
        let spacingMenu = NSMenu()
        for percent in [100, 130, 160, 180, 200, 300] {
            spacingMenu.addItem(toggle("\(percent)%", isOn: state.para.lineSpacingPercent == percent) {
                editor.format(.lineSpacing(.percent, Double(percent)))
            })
        }
        spacing.submenu = spacingMenu
        menu.addItem(spacing)
        menu.addItem(.separator())

        menu.addItem(action("모양 복사", key: "c", modifiers: [.command, .option]) { editor.copyShape() })
        menu.addItem(action("모양 붙이기", key: "v", modifiers: [.command, .option],
                            enabled: editor.copiedShape != nil) { editor.pasteShape() })
        menu.addItem(.separator())
        menu.addItem(action("찾기…", key: "f") { editor.showFind() })
        return menu
    }

    /// 목록 메뉴. 번호 문단에서는 시작 번호를 바꾸는 명령이 먼저 나온다.
    private func listItem(_ list: ListState) -> NSMenuItem {
        let parent = NSMenuItem(title: "목록", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        if list.kind == .number {
            if let continued = list.continued {
                menu.addItem(action("앞 목록에 이어서 \(continued)") { editor.list(.continuePrevious) })
            } else if list.number != 1 {
                menu.addItem(action("1번부터 다시 시작") { editor.list(.restart(1)) })
            }
        }
        if let checked = list.checked {
            menu.addItem(toggle("다 했어요", isOn: checked) { editor.list(.check(!checked)) })
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(toggle("글머리표", key: "L", isOn: list.kind == .bullet && list.checked == nil) { editor.toggleBullets() })
        menu.addItem(toggle("번호 매기기", key: "N", isOn: list.isNumbered) { editor.toggleNumbers() })
        menu.addItem(toggle("할 일", isOn: list.checked != nil) { editor.toggleToDo() })
        menu.addItem(.separator())
        menu.addItem(action("한 수준 내리기", key: "]") { editor.list(.shiftLevel(1)) })
        menu.addItem(action("한 수준 올리기", key: "[") { editor.list(.shiftLevel(-1)) })
        menu.addItem(.separator())
        menu.addItem(action("목록 모양…") { editor.showShapePanel(.list) })
        parent.submenu = menu
        return parent
    }

    /// 스타일 메뉴. 쓰고 있는 것들만 보이고, 나머지는 스타일 판에서 고른다.
    private func styleItem(_ state: StyleState) -> NSMenuItem {
        let parent = NSMenuItem(title: "스타일", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        for style in (editor.styleSheet?.styles ?? []).filter({ $0.uses > 0 || $0.isBase }).prefix(12) {
            menu.addItem(toggle(style.name, isOn: style.id == (style.isCharStyle ? state.charId : state.id)) { editor.style(.apply(style.id)) })
        }
        if state.charId != nil {
            menu.addItem(.separator())
            menu.addItem(action("글자 스타일 벗기기") { editor.style(.clearChar) })
        }
        menu.addItem(.separator())
        menu.addItem(action("다른 스타일…") { editor.openShapePanel(.style) })
        parent.submenu = menu
        return parent
    }

    /// 표 안에서 눌렀으면 줄·칸·셀 명령을 함께 보인다.
    private func addTableItems(to menu: NSMenu) {
        guard let table = editor.table else {
            if editor.selection?.focus.isInTable != true {
                menu.addItem(action("표 넣기…") { editor.isTablePickerPresented = true })
                menu.addItem(.separator())
            }
            return
        }
        let commands = TableCommands(table: table)
        for command in commands.insertRows + commands.insertColumns { menu.addItem(item(command)) }
        menu.addItem(submenu("지우기", [[commands.deleteRows, commands.deleteColumns], [commands.deleteTable]]))
        menu.addItem(.separator())
        menu.addItem(item(commands.merge))
        menu.addItem(action("셀 나누기…") { editor.isSplitCellsPresented = true })
        menu.addItem(item(commands.clear))
        menu.addItem(submenu("크기를 같게", [[commands.equalizeHeights, commands.equalizeWidths]]))
        menu.addItem(submenu("셀 배경", [commands.fills]))
        menu.addItem(submenu("셀 테두리", [commands.borders(editor.borderLine)]))
        menu.addItem(submenu("셀 맞춤", [commands.alignments]))
        menu.addItem(submenu("계산식", [commands.formulas]))
        menu.addItem(.separator())
    }

    private func item(_ command: TableCommand) -> NSMenuItem {
        let item = toggle(command.title, isOn: command.isOn, enabled: command.isEnabled) { editor.table(command.action) }
        var image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
        if case let .fill(hex?) = command.action, let color = Color(hex: hex) {
            image = image?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [NSColor(color)]))
        }
        item.image = image
        return item
    }

    private func submenu(_ title: String, _ groups: [[TableCommand]]) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        for (index, group) in groups.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for command in group { menu.addItem(item(command)) }
        }
        parent.submenu = menu
        return parent
    }

    private func action(
        _ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command,
        enabled: Bool = true, handler: @escaping () -> Void
    ) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, keyEquivalent: key, handler: handler)
        item.keyEquivalentModifierMask = modifiers
        item.isEnabled = enabled
        return item
    }

    private func toggle(
        _ title: String, key: String = "", isOn: Bool, enabled: Bool = true, handler: @escaping () -> Void
    ) -> NSMenuItem {
        let item = action(title, key: key, enabled: enabled, handler: handler)
        item.state = isOn ? .on : .off
        return item
    }
}

/// 클로저로 동작하는 메뉴 항목.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func run() { handler() }
}
