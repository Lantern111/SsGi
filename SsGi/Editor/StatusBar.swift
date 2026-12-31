import SwiftUI

/// 문서 창 아래쪽 상태 표시줄: 지금 쪽(누르면 찾아가기), 선택한 글자 수, 반영 상태, 배율.
struct StatusBar: View {
    @Bindable var editor: DocumentEditor

    var body: some View {
        HStack(spacing: 14) {
            Button {
                editor.isGoToPagePresented = true
            } label: {
                Label("\(editor.visiblePage + 1) / \(editor.pageSizes.count)쪽", systemImage: "doc.text")
                    .monospacedDigit()
            }
            .buttonStyle(.plain)
            .help("찾아가기 (⌥⌘G)")
            .popover(isPresented: $editor.isGoToPagePresented, arrowEdge: .top) {
                GoToPageView(editor: editor)
            }

            if let selectionText {
                Text(selectionText)
                    .monospacedDigit()
            }

            if let tableText {
                Label(tableText, systemImage: "tablecells")
                    .monospacedDigit()
                    .help("Tab 으로 다음 셀, ⇧Tab 으로 앞 셀로 가요. 셀을 끌면 여러 셀을 고를 수 있고, 경계선을 끌면 크기가 바뀌어요.")
            }

            if editor.isPaintingFormat {
                Label("서식 붓 켜짐 — 글자를 드래그하세요", systemImage: "paintbrush.pointed.fill")
                    .foregroundStyle(Color.accentColor)
            }

            Spacer()

            if editor.isBusy {
                ProgressView()
                    .controlSize(.mini)
                Text("반영하는 중…")
            }

            Picker("쪽 모양", selection: $editor.pageArrangement) {
                ForEach(PageArrangement.allCases) { arrangement in
                    Label(arrangement.label, systemImage: arrangement.symbol)
                        .labelStyle(.iconOnly)
                        .help(arrangement.label)
                        .tag(arrangement)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.mini)
            .fixedSize()
            .help("쪽 모양: 한 쪽·두 쪽·세 쪽")

            Text(editor.zoomLabel)
                .monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(.bar)
    }

    /// 커서가 든 셀의 자리, 또는 고른 셀 수.
    private var tableText: String? {
        guard editor.selection?.focus.isInTable == true else { return nil }
        guard let table = editor.table else { return "표 안의 표" }
        if let block = table.block {
            return "셀 \(table.targetCellCount)개 선택 (\(block.rowCount)줄 × \(block.colCount)칸)"
        }
        let cell = table.info.caretCell
        return "표 \(table.info.rowCount)×\(table.info.colCount) · \(cell.row + 1)줄 \(cell.col + 1)칸 · Tab 다음 셀"
    }

    /// 한 문단 안 선택이면 글자 수를 보여준다.
    private var selectionText: String? {
        guard let selection = editor.selection, !selection.isCollapsed else { return nil }
        let anchor = selection.anchor
        let focus = selection.focus
        guard anchor.section == focus.section, anchor.paragraph == focus.paragraph,
              anchor.cellPath == focus.cellPath
        else {
            return "여러 문단 선택"
        }
        let count = Int(max(anchor.scalarOffset, focus.scalarOffset) - min(anchor.scalarOffset, focus.scalarOffset))
        return "\(count)자 선택"
    }
}

/// 쪽 번호를 넣어 그 쪽으로 이동한다.
private struct GoToPageView: View {
    let editor: DocumentEditor
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("찾아가기")
                .font(.headline)
            HStack {
                TextField("쪽 번호", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                    .focused($focused)
                    .onSubmit(go)
                Text("/ \(editor.pageSizes.count)쪽")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("첫 쪽") { move(to: 1) }
                Button("끝 쪽") { move(to: editor.pageSizes.count) }
                Spacer()
                Button("이동", action: go)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 240)
        .onAppear {
            text = "\(editor.visiblePage + 1)"
            focused = true
        }
    }

    private func go() {
        guard let number = Int(text.trimmingCharacters(in: .whitespaces)) else {
            NSSound.beep()
            return
        }
        move(to: number)
    }

    private func move(to number: Int) {
        editor.isGoToPagePresented = false
        editor.goToPage(number)
    }
}
