import AppKit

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

        let state = editor.formatState ?? FormatState()
        menu.addItem(toggle("진하게", key: "b", isOn: state.bold, enabled: hasSelection) { editor.toggleBold() })
        menu.addItem(toggle("기울임", key: "i", isOn: state.italic, enabled: hasSelection) { editor.toggleItalic() })
        menu.addItem(toggle("밑줄", key: "u", isOn: state.underline, enabled: hasSelection) {
            editor.toggleUnderline()
        })

        let alignment = NSMenuItem(title: "문단 정렬", action: nil, keyEquivalent: "")
        let alignmentMenu = NSMenu()
        for option in ParagraphAlignment.allCases {
            alignmentMenu.addItem(toggle(option.label, isOn: state.alignment == option) {
                editor.setAlignment(option)
            })
        }
        alignment.submenu = alignmentMenu
        menu.addItem(alignment)

        let spacing = NSMenuItem(title: "줄 간격", action: nil, keyEquivalent: "")
        let spacingMenu = NSMenu()
        for percent in [100, 130, 160, 180, 200, 300] {
            spacingMenu.addItem(toggle("\(percent)%", isOn: state.lineSpacingPercent == percent) {
                editor.setLineSpacing(percent: percent)
            })
        }
        spacing.submenu = spacingMenu
        menu.addItem(spacing)
        menu.addItem(.separator())

        menu.addItem(action("모양 복사", key: "c", modifiers: [.command, .option]) { editor.copyStyle() })
        menu.addItem(action("모양 붙이기", key: "v", modifiers: [.command, .option],
                            enabled: editor.copiedStyle != nil) { editor.pasteStyle() })
        menu.addItem(.separator())
        menu.addItem(action("찾기…", key: "f") { editor.showFind() })
        return menu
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
