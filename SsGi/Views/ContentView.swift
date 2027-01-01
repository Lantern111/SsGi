import SwiftUI

struct ContentView: View {
    @ObservedObject var document: HWPDocument
    let fileURL: URL?

    @Environment(\.openWindow) private var openWindow
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Group {
            if let editor = document.editor {
                EditorScreen(editor: editor, document: document, fileURL: fileURL)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // 모양 판을 열면 그만큼 창도 넓어져야 문서와 도구 모음이 잘리지 않는다.
        .frame(minWidth: 640 + (document.editor?.isShapePanelVisible == true ? ShapePanel.width.upperBound : 0), minHeight: 500)
        .task {
            AppState.shared.openWindow = openWindow
            document.openEditorIfNeeded(
                undoManager: undoManager,
                displayName: fileURL?.deletingPathExtension().lastPathComponent ?? "새 문서"
            )
        }
        .onChange(of: undoManager) { _, newValue in
            document.editor?.undoManager = newValue
        }
        .onChange(of: fileURL) { _, newValue in
            document.editor?.displayName = newValue?.deletingPathExtension().lastPathComponent ?? "새 문서"
        }
    }
}

private struct EditorScreen: View {
    let editor: DocumentEditor
    @ObservedObject var document: HWPDocument
    let fileURL: URL?

    var body: some View {
        switch editor.status {
        case .loading:
            ProgressView("문서를 여는 중…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(message):
            DocumentInfoView(document: document, fileURL: fileURL, message: message)
        case .ready:
            VStack(spacing: 0) {
                FormatBar(editor: editor)
                Divider()
                if editor.isFindBarVisible {
                    FindBar(editor: editor)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    Divider()
                }
                DocumentCanvas(editor: editor)
                    .overlay(alignment: .bottom) { NoticeToast(notice: editor.notice) { editor.take($0) } }
                Divider()
                StatusBar(editor: editor)
            }
            .animation(.easeInOut(duration: 0.15), value: editor.isFindBarVisible)
            .inspector(isPresented: Bindable(editor).isShapePanelVisible) {
                ShapePanel(editor: editor)
                    .inspectorColumnWidth(min: ShapePanel.width.lowerBound, ideal: 280, max: ShapePanel.width.upperBound)
            }
            .environment(editor.openField)
            .sheet(isPresented: Bindable(editor).isLayoutCodesPresented) {
                LayoutCodesSheet(editor: editor)
            }
            .sheet(isPresented: Bindable(editor).isSplitCellsPresented) {
                SplitCellsSheet(editor: editor)
            }
                .focusedSceneValue(\.documentEditor, editor)
                .toolbar {
                    ToolbarItem(placement: .status) {
                        if editor.isBusy || editor.isExporting {
                            ProgressView()
                                .controlSize(.small)
                                .help(editor.isExporting ? "PDF를 만드는 중" : "편집 내용을 반영하는 중")
                        }
                    }
                    ToolbarItem {
                        InsertTableButton(editor: editor)
                    }
                    ToolbarItemGroup {
                        ZoomControl(editor: editor)
                    }
                }
        }
    }
}

/// 툴바의 확대·축소 버튼.
private struct ZoomControl: View {
    let editor: DocumentEditor

    var body: some View {
        ControlGroup {
            Button {
                editor.zoomOut()
            } label: {
                Label("축소", systemImage: "minus.magnifyingglass")
            }
            .help("축소 (⌘-)")

            Menu {
                Button("폭에 맞추기 (⌘9)") { editor.zoomToFitWidth() }
                Button("쪽에 맞추기 (⌘8)") { editor.zoomToFitPage() }
                Divider()
                ForEach([50, 75, 100, 125, 150, 200, 300], id: \.self) { percent in
                    Button("\(percent)%") { editor.setZoom(percent: percent) }
                }
            } label: {
                Text(editor.zoomLabel)
                    .monospacedDigit()
                    .frame(minWidth: 48)
            }
            .help("배율")

            Button {
                editor.zoomIn()
            } label: {
                Label("확대", systemImage: "plus.magnifyingglass")
            }
            .help("확대 (⌘+)")
        }
    }
}

/// 엔진이 없거나 문서를 못 열었을 때 보여주는 파일 정보.
private struct DocumentInfoView: View {
    @ObservedObject var document: HWPDocument
    let fileURL: URL?
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)

            Text(fileURL?.lastPathComponent ?? "새 문서")
                .font(.title2.bold())

            if let format = document.sourceFormat {
                LabeledContent("형식", value: format.displayName)
                LabeledContent("크기", value: document.sourceData.count.formatted(.byteCount(style: .file)))
            }

            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 360)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
