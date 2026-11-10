import SwiftUI

/// 문서 위에 열리는 찾기·바꾸기 막대 (⌘F, ⌥⌘F). Esc 로 닫는다.
struct FindBar: View {
    @Bindable var editor: DocumentEditor
    @FocusState private var focusedField: Field?

    private enum Field { case find, replace }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                TextField("찾기", text: $editor.findText)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .find)
                    .onSubmit { editor.findNext() }
                    .frame(minWidth: 180, maxWidth: 320)

                Text(statusText)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(editor.findTotal == 0 && !editor.findText.isEmpty ? .red : .secondary)
                    .frame(minWidth: 72, alignment: .leading)
                    .help(inCellHint)

                ControlGroup {
                    Button {
                        editor.findPrevious()
                    } label: {
                        Label("이전", systemImage: "chevron.left")
                    }
                    .help("이전 찾기 (⇧⌘G)")
                    Button {
                        editor.findNext()
                    } label: {
                        Label("다음", systemImage: "chevron.right")
                    }
                    .help("다음 찾기 (⌘G)")
                }
                .fixedSize()
                .disabled(editor.findMatches.isEmpty)

                Toggle(isOn: $editor.findCaseSensitive) {
                    Text("Aa")
                }
                .toggleStyle(.button)
                .help("대소문자 구분")

                Button(editor.isReplaceVisible ? "바꾸기 닫기" : "바꾸기…") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        editor.isReplaceVisible.toggle()
                    }
                    focusedField = editor.isReplaceVisible ? .replace : .find
                }

                Spacer(minLength: 8)

                Button("완료") { editor.closeFind() }
                    .keyboardShortcut(.cancelAction)
            }

            if editor.isReplaceVisible {
                HStack(spacing: 8) {
                    TextField("바꿀 내용", text: $editor.replaceText)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .replace)
                        .onSubmit { editor.replaceCurrent() }
                        .frame(minWidth: 180, maxWidth: 320)

                    Button("바꾸기") { editor.replaceCurrent() }
                        .help("지금 결과를 바꾸고 다음 결과로 이동")
                        .disabled(editor.findMatches.isEmpty)
                    Button("모두 바꾸기") { editor.replaceAllMatches() }
                        .help("문서 전체에서 모두 바꾸기 (실행 취소 한 번으로 되돌릴 수 있어요)")
                        .disabled(editor.findTotal == 0)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
        .onAppear { focusedField = .find }
        .onChange(of: editor.findFocusRequest) { _, _ in
            focusedField = .find
        }
        .onExitCommand { editor.closeFind() }
    }

    private var statusText: String {
        if editor.findText.isEmpty { return "" }
        if editor.isSearching && editor.findTotal == 0 { return "찾는 중…" }
        if editor.findTotal == 0 { return "결과 없음" }
        let count = editor.findMatches.count
        if let index = editor.currentMatchIndex { return "\(index + 1) / \(count)" }
        return "\(count)개"
    }

    private var inCellHint: String {
        let hidden = editor.findTotal - editor.findMatches.count
        return hidden > 0 ? "글상자·수식 안 결과 \(hidden)개는 '모두 바꾸기'에는 포함되지만 아직 이동할 수 없어요." : ""
    }
}
