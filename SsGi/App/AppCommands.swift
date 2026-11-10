import SwiftUI

/// 파일·보기·도움말 메뉴.
/// 파일 › 열기…(⌘O)는 시스템 메뉴 항목 그대로 두고, 앱 델리게이트가 홈 창으로 바꿔 준다.
struct AppCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            NewDocumentButton()
        }
        CommandGroup(replacing: .printItem) {
            PrintMenuItems()
        }
        CommandGroup(after: .pasteboard) {
            FindMenuItems()
        }
        CommandGroup(after: .toolbar) {
            ZoomMenuItems()
        }
        CommandMenu("서식") {
            FormatMenuItems()
        }
        CommandGroup(replacing: .help) {
            Button("SsGi 사용법") {
                AppState.shared.showOnboarding()
            }
            .keyboardShortcut("?", modifiers: .command)
        }
    }
}

private struct NewDocumentButton: View {
    @Environment(\.newDocument) private var newDocument

    var body: some View {
        Button("새 문서") {
            newDocument { HWPDocument() }
        }
        .keyboardShortcut("n")
    }
}

private struct PrintMenuItems: View {
    @FocusedValue(\.documentEditor) private var editor

    var body: some View {
        Button("PDF로 내보내기…") {
            if let editor { DocumentActions.exportPDF(editor) }
        }
        .keyboardShortcut("e", modifiers: [.command, .option])
        .disabled(editor?.isReady != true)

        Button("프린트…") {
            if let editor { DocumentActions.print(editor) }
        }
        .keyboardShortcut("p")
        .disabled(editor?.isReady != true)
    }
}

private struct FindMenuItems: View {
    @FocusedValue(\.documentEditor) private var editor

    var body: some View {
        Button("서식 없이 붙이기") { editor?.pastePlain() }
            .keyboardShortcut("v", modifiers: [.command, .option, .shift])
            .disabled(editor?.isReady != true)
        Divider()
        Button("모양 복사") { editor?.copyStyle() }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(editor?.isReady != true)
        Button("모양 붙이기") { editor?.pasteStyle() }
            .keyboardShortcut("v", modifiers: [.command, .option])
            .disabled(editor?.copiedStyle == nil)
        Divider()
        Menu("찾기") {
            Button("찾기…") { editor?.showFind() }
                .keyboardShortcut("f")
            Button("찾아 바꾸기…") { editor?.showFind(replace: true) }
                .keyboardShortcut("f", modifiers: [.command, .option])
            Divider()
            Button("다음 찾기") { editor?.findNext() }
                .keyboardShortcut("g")
            Button("이전 찾기") { editor?.findPrevious() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Divider()
            Button("찾아가기…") { editor?.isGoToPagePresented = true }
                .keyboardShortcut("g", modifiers: [.command, .option])
        }
        .disabled(editor?.isReady != true)
        Button("조판 부호 지우기…") { editor?.showLayoutCodes() }
            .disabled(editor?.isReady != true)
    }
}

private struct FormatMenuItems: View {
    @FocusedValue(\.documentEditor) private var editor

    var body: some View {
        Group {
            Button("진하게") { editor?.toggleBold() }
                .keyboardShortcut("b")
            Button("기울임") { editor?.toggleItalic() }
                .keyboardShortcut("i")
            Button("밑줄") { editor?.toggleUnderline() }
                .keyboardShortcut("u")
            Button("취소선") { editor?.toggleStrikethrough() }
                .keyboardShortcut("x", modifiers: [.command, .shift])
            Divider()
            Button("위 첨자") { editor?.toggleSuperscript() }
                .keyboardShortcut("=", modifiers: [.command, .control])
            Button("아래 첨자") { editor?.toggleSubscript() }
                .keyboardShortcut("-", modifiers: [.command, .control])
            Divider()
            Button("왼쪽 정렬") { editor?.setAlignment(.left) }
                .keyboardShortcut("{")
            Button("가운데 정렬") { editor?.setAlignment(.center) }
                .keyboardShortcut("|")
            Button("오른쪽 정렬") { editor?.setAlignment(.right) }
                .keyboardShortcut("}")
            Button("양쪽 정렬") { editor?.setAlignment(.justify) }
            Button("배분 정렬") { editor?.setAlignment(.distribute) }
            Button("나눔 정렬") { editor?.setAlignment(.split) }
        }
        .disabled(editor?.isReady != true)
    }
}

private struct ZoomMenuItems: View {
    @FocusedValue(\.documentEditor) private var editor

    var body: some View {
        Divider()
        Button("확대") { editor?.zoomIn() }
            .keyboardShortcut("+")
            .disabled(editor == nil)
        Button("축소") { editor?.zoomOut() }
            .keyboardShortcut("-")
            .disabled(editor == nil)
        Button("실제 크기") { editor?.zoomToActualSize() }
            .keyboardShortcut("0")
            .disabled(editor == nil)
        Button("폭에 맞추기") { editor?.zoomToFitWidth() }
            .keyboardShortcut("9")
            .disabled(editor == nil)
    }
}
