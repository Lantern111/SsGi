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
            ViewMenuItems()
        }
        CommandMenu("서식") {
            FormatMenuItems()
        }
        CommandMenu("표") {
            TableMenuItems()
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
        Button("모양 복사") { editor?.copyShape() }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(editor?.isReady != true)
        Button("모양 붙이기") { editor?.pasteShape() }
            .keyboardShortcut("v", modifiers: [.command, .option])
            .disabled(editor?.copiedShape == nil)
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
            // 한글과 같은 단축키.
            Button("글자 모양…") { editor?.showShapePanel(.char) }
                .keyboardShortcut("l", modifiers: .option)
            Button("문단 모양…") { editor?.showShapePanel(.para) }
                .keyboardShortcut("t", modifiers: .option)
            StyleMenuItems(editor: editor)
            Menu("조금씩 바꾸기") {
                Button("글자 크게") { editor?.format(CharFormat(fontSizeDelta: 1)) }
                    .keyboardShortcut("e", modifiers: [.option, .shift])
                Button("글자 작게") { editor?.format(CharFormat(fontSizeDelta: -1)) }
                    .keyboardShortcut("r", modifiers: [.option, .shift])
                Divider()
                Button("자간 넓게") { editor?.format(CharFormat(spacingDelta: 1)) }
                    .keyboardShortcut("w", modifiers: [.option, .shift])
                Button("자간 좁게") { editor?.format(CharFormat(spacingDelta: -1)) }
                    .keyboardShortcut("n", modifiers: [.option, .shift])
                Divider()
                Button("장평 넓게") { editor?.format(CharFormat(ratioDelta: 1)) }
                    .keyboardShortcut("k", modifiers: [.option, .shift])
                Button("장평 좁게") { editor?.format(CharFormat(ratioDelta: -1)) }
                    .keyboardShortcut("j", modifiers: [.option, .shift])
                Divider()
                Button("줄 간격 넓게") { editor?.format(ParaFormat(lineSpacingDelta: 10)) }
                    .keyboardShortcut("z", modifiers: [.option, .shift])
                Button("줄 간격 좁게") { editor?.format(ParaFormat(lineSpacingDelta: -10)) }
                    .keyboardShortcut("a", modifiers: [.option, .shift])
            }
            Divider()
            ListMenuItems(editor: editor)
            Divider()
            Button("진하게") { editor?.toggle(\.bold) }
                .keyboardShortcut("b")
            Button("기울임") { editor?.toggle(\.italic) }
                .keyboardShortcut("i")
            Button("밑줄") { editor?.toggle(\.underline) }
                .keyboardShortcut("u")
            Button("취소선") { editor?.toggle(\.strikethrough) }
                .keyboardShortcut("x", modifiers: [.command, .shift])
            Divider()
            Button("위 첨자") { editor?.toggle(\.superscript) }
                .keyboardShortcut("=", modifiers: [.command, .control])
            Button("아래 첨자") { editor?.toggle(\.subscript) }
                .keyboardShortcut("-", modifiers: [.command, .control])
            Divider()
            Button("왼쪽 정렬") { editor?.format(ParaFormat(alignment: .left)) }
                .keyboardShortcut("{")
            Button("가운데 정렬") { editor?.format(ParaFormat(alignment: .center)) }
                .keyboardShortcut("|")
            Button("오른쪽 정렬") { editor?.format(ParaFormat(alignment: .right)) }
                .keyboardShortcut("}")
            Button("양쪽 정렬") { editor?.format(ParaFormat(alignment: .justify)) }
            Button("배분 정렬") { editor?.format(ParaFormat(alignment: .distribute)) }
            Button("나눔 정렬") { editor?.format(ParaFormat(alignment: .split)) }
        }
        .disabled(editor?.isReady != true)
    }
}

/// 표 메뉴. 커서가 표 안에 있을 때만 켜지는 명령이 많다.
private struct TableMenuItems: View {
    @FocusedValue(\.documentEditor) private var editor

    var body: some View {
        let commands = TableCommands(table: editor?.table)
        Group {
            Button("표 넣기…") { editor?.isTablePickerPresented = true }
                .keyboardShortcut("t", modifiers: [.control, .command])
            Divider()
            TableCommandButtons(editor: editor, commands: commands.insertRows, hasShortcuts: true)
            TableCommandButtons(editor: editor, commands: commands.insertColumns, hasShortcuts: true)
            Divider()
            TableCommandButtons(editor: editor, commands: [commands.deleteRows, commands.deleteColumns, commands.deleteTable])
            Divider()
            Button("셀 고르기") { editor?.extendCellBlock() }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!)), modifiers: [])
                .disabled(editor?.table == nil)
            Button("표 전체 고르기") { editor?.selectWholeTable() }
                .disabled(editor?.table == nil)
        }
        .disabled(editor?.isReady != true)
        Group {
            TableCommandButtons(editor: editor, commands: [commands.merge], hasShortcuts: true)
            Button("셀 나누기…") { editor?.isSplitCellsPresented = true }
                .disabled(editor?.table == nil)
            TableCommandButtons(editor: editor, commands: [commands.clear])
            Divider()
            TableCommandButtons(editor: editor, commands: [commands.equalizeHeights, commands.equalizeWidths])
            Divider()
            Menu("셀 배경") { TableCommandButtons(editor: editor, commands: commands.fills) }
            Menu("셀 테두리") { TableCommandButtons(editor: editor, commands: commands.borders(editor?.borderLine ?? TableBorderLine())) }
            Menu("셀 맞춤") { TableCommandButtons(editor: editor, commands: commands.alignments) }
            Menu("계산식") { TableFormulaMenu(editor: editor) }
            Divider()
            Toggle("표 도구 막대", isOn: Binding(
                get: { editor?.isTableToolbarVisible ?? true },
                set: { editor?.isTableToolbarVisible = $0 }
            ))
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
        Button("쪽에 맞추기") { editor?.zoomToFitPage() }
            .keyboardShortcut("8")
            .disabled(editor == nil)
    }
}

/// 보기 › 쪽 모양·눈금자·격자·조판 부호. 화면에만 보이고 인쇄·PDF 는 그대로다.
private struct ViewMenuItems: View {
    @FocusedValue(\.documentEditor) private var editor

    var body: some View {
        Group {
            Divider()
            Picker("쪽 모양", selection: Binding(
                get: { editor?.pageArrangement ?? .one },
                set: { editor?.pageArrangement = $0 }
            )) {
                ForEach(PageArrangement.allCases) { arrangement in
                    Text(arrangement.label).tag(arrangement)
                }
            }
            Divider()
            Toggle("눈금자", isOn: binding(\.isRulerVisible))
                .keyboardShortcut("r")
            Toggle("격자", isOn: binding(\.isGridVisible))
            Divider()
            Toggle("조판 부호", isOn: binding(\.screenMarks.controlCodes))
                .keyboardShortcut("8", modifiers: [.command, .shift])
            Toggle("문단 부호", isOn: binding(\.screenMarks.paragraphMarks))
                // 조판 부호를 켜면 문단 부호도 함께 보인다.
                .disabled(editor?.screenMarks.controlCodes == true)
            Toggle("투명 선", isOn: binding(\.screenMarks.transparentBorders))
        }
        .disabled(editor?.isReady != true)
    }

    private func binding(_ keyPath: ReferenceWritableKeyPath<DocumentEditor, Bool>) -> Binding<Bool> {
        Binding(
            get: { editor?[keyPath: keyPath] ?? false },
            set: { editor?[keyPath: keyPath] = $0 }
        )
    }
}
