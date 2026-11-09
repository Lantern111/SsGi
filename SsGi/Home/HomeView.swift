import SwiftUI
import UniformTypeIdentifiers

/// 앱을 켜면 뜨는 홈 창. Finder 열기 창 대신 여기서 문서를 고른다.
struct HomeView: View {
    @State private var library = Library()
    @Bindable private var appState = AppState.shared
    @AppStorage(OnboardingStorage.hasSeenKey) private var hasSeenOnboarding = false

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openDocument) private var openDocument
    @Environment(\.newDocument) private var newDocument

    @State private var searchText = ""
    @State private var isDropTargeted = false
    @State private var openError: String?

    var body: some View {
        NavigationSplitView {
            LibrarySidebar(library: library)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
        } detail: {
            FileListView(library: library, searchText: searchText, open: open)
        }
        .navigationTitle(library.title(for: library.selection))
        .searchable(text: $searchText, placement: .toolbar, prompt: "문서 이름 검색")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    library.refresh()
                } label: {
                    Label("새로 고침", systemImage: "arrow.clockwise")
                }
                .help("목록 새로 고침")

                Button {
                    newDocument { HWPDocument() }
                } label: {
                    Label("새 문서", systemImage: "square.and.pencil")
                }
                .help("새 문서 (⌘N)")
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
        .overlay {
            if isDropTargeted {
                DropOverlay()
            }
        }
        .sheet(isPresented: $appState.isShowingOnboarding) {
            OnboardingView {
                hasSeenOnboarding = true
                appState.isShowingOnboarding = false
            }
        }
        .alert("문서를 열지 못했어요", isPresented: Binding(
            get: { openError != nil },
            set: { if !$0 { openError = nil } }
        )) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(openError ?? "")
        }
        .frame(minWidth: 720, minHeight: 440)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            library.refreshRecentsIfShown()
        }
        .onAppear {
            appState.openWindow = openWindow
            if !hasSeenOnboarding {
                appState.isShowingOnboarding = true
            }
            library.refresh()
        }
    }

    private func open(_ url: URL) {
        Task {
            // 최근 문서는 security-scoped 북마크에서 온 URL이라 접근을 열어 줘야 한다.
            // 문서 창이 저장할 때도 필요해서 닫지 않는다.
            _ = url.startAccessingSecurityScopedResource()
            do {
                try await openDocument(at: url)
            } catch {
                openError = error.localizedDescription
            }
        }
    }

    /// 한글 문서를 놓으면 열고, 폴더를 놓으면 연결한다.
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            accepted = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                    if isDirectory {
                        library.addConnectedFolder(url)
                    } else if DocumentFormat(fileExtension: url.pathExtension) != nil {
                        open(url)
                    } else {
                        openError = "\(url.lastPathComponent)은(는) HWP·HWPX 문서가 아니에요."
                    }
                }
            }
        }
        return accepted
    }
}

private struct LibrarySidebar: View {
    let library: Library

    var body: some View {
        List(selection: Binding(
            get: { library.selection },
            set: { if let location = $0 { library.selection = location } }
        )) {
            Section("둘러보기") {
                Label("최근 문서", systemImage: "clock")
                    .tag(LibraryLocation.recent)
                Label("다운로드", systemImage: "arrow.down.circle")
                    .tag(LibraryLocation.downloads)
            }

            Section("연결한 폴더") {
                ForEach(library.connectedFolders, id: \.self) { url in
                    Label(url.lastPathComponent, systemImage: "folder")
                        .tag(LibraryLocation.folder(url))
                        .help(url.path)
                        .contextMenu {
                            Button("연결 해제") {
                                library.disconnectFolder(url)
                            }
                        }
                }

                Button {
                    library.connectFolder()
                } label: {
                    Label("폴더 연결…", systemImage: "plus.circle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("문서·데스크톱 같은 폴더를 한 번 연결하면 여기서 바로 둘러볼 수 있어요")
            }
        }
        .listStyle(.sidebar)
    }
}

private struct DropOverlay: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 16)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.accentColor.opacity(0.08))
            )
            .overlay {
                Label("놓으면 열려요", systemImage: "arrow.down.doc")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(12)
            .allowsHitTesting(false)
    }
}
