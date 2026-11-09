import AppKit
import Observation

/// 홈 화면에 보여줄 문서 한 개.
nonisolated struct LibraryItem: Identifiable, Hashable, Sendable {
    let url: URL
    let format: DocumentFormat
    let modified: Date?
    let size: Int?
    /// 둘러보는 위치 기준의 하위 폴더 경로 (바로 아래면 빈 문자열).
    let subfolder: String

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// 사이드바에서 고르는 위치.
enum LibraryLocation: Hashable {
    case recent
    case downloads
    case folder(URL)
}

/// 최근 문서·다운로드·연결한 폴더에서 한글 문서를 찾아 보여주는 모델.
///
/// 앱 샌드박스 안에서 동작한다:
/// - 다운로드 폴더는 entitlement(ENABLE_FILE_ACCESS_DOWNLOADS_FOLDER)로 바로 읽는다.
/// - 다른 폴더는 사용자가 한 번 '연결'하면 security-scoped 북마크로 저장해 두고 계속 쓴다.
@Observable
final class Library {
    var selection: LibraryLocation = .recent {
        didSet { if selection != oldValue { refresh() } }
    }
    private(set) var connectedFolders: [URL] = []
    private(set) var items: [LibraryItem] = []
    private(set) var isScanning = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private static let bookmarksKey = "connectedFolderBookmarks"

    init() {
        restoreConnectedFolders()
        refresh()
    }

    /// 샌드박스 안에서도 실제 홈 폴더 (~/Library/Containers/... 가 아니라 /Users/이름).
    static var realHomeDirectory: URL {
        if let home = getpwuid(getuid())?.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: home), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static var downloadsDirectory: URL {
        realHomeDirectory.appendingPathComponent("Downloads", isDirectory: true)
    }

    func title(for location: LibraryLocation) -> String {
        switch location {
        case .recent: "최근 문서"
        case .downloads: "다운로드"
        case let .folder(url): url.lastPathComponent
        }
    }

    // MARK: - 목록 갱신

    func refresh() {
        scanTask?.cancel()
        errorMessage = nil

        switch selection {
        case .recent:
            items = Self.recentItems()
            isScanning = false
        case .downloads:
            scan(Self.downloadsDirectory)
        case let .folder(url):
            scan(url)
        }
    }

    /// 문서를 열거나 닫으면 최근 문서가 바뀐다. 최근 문서를 보고 있을 때만 가볍게 다시 읽는다.
    func refreshRecentsIfShown() {
        guard selection == .recent else { return }
        items = Self.recentItems()
    }

    private func scan(_ root: URL) {
        isScanning = true
        items = []
        scanTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                Self.scanDocuments(in: root)
            }.value
            guard !Task.isCancelled else { return }
            switch result {
            case let .success(found):
                items = found
            case let .failure(error):
                errorMessage = error.localizedDescription
            }
            isScanning = false
        }
    }

    private static func recentItems() -> [LibraryItem] {
        NSDocumentController.shared.recentDocumentURLs.compactMap { url in
            guard let format = DocumentFormat(fileExtension: url.pathExtension) else { return nil }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return LibraryItem(url: url, format: format, modified: values?.contentModificationDate,
                               size: values?.fileSize, subfolder: url.deletingLastPathComponent().path)
        }
    }

    /// 하위 폴더까지 HWP/HWPX를 찾는다. 너무 깊거나 많은 폴더에서 멈추지 않게 깊이·개수를 제한한다.
    nonisolated private static func scanDocuments(
        in root: URL, maxDepth: Int = 4, limit: Int = 3000
    ) -> Result<[LibraryItem], Error> {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        var firstError: Error?
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, error in
                if firstError == nil { firstError = error }
                return true
            }
        ) else {
            return .failure(CocoaError(.fileReadNoPermission))
        }

        var found: [LibraryItem] = []
        let rootPath = root.standardizedFileURL.path
        for case let url as URL in enumerator {
            if Task.isCancelled || found.count >= limit { break }
            if enumerator.level > maxDepth {
                enumerator.skipDescendants()
                continue
            }
            guard let format = DocumentFormat(fileExtension: url.pathExtension),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true
            else { continue }

            let parent = url.deletingLastPathComponent().standardizedFileURL.path
            let subfolder = parent.hasPrefix(rootPath)
                ? String(parent.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                : parent
            found.append(LibraryItem(url: url, format: format, modified: values.contentModificationDate,
                                     size: values.fileSize, subfolder: subfolder))
        }

        if found.isEmpty, let firstError {
            return .failure(firstError)
        }
        return .success(found.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) })
    }

    // MARK: - 폴더 연결

    /// 폴더 고르는 창은 처음 연결할 때 한 번만 뜬다. 그 뒤로는 북마크로 다시 연다.
    func connectFolder(suggesting directory: URL? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "연결"
        panel.message = "SsGi에서 둘러볼 폴더를 고르세요. 한 번 연결하면 다음부터는 바로 열려요."
        panel.directoryURL = directory ?? Self.realHomeDirectory.appendingPathComponent("Documents")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addConnectedFolder(url)
    }

    func addConnectedFolder(_ url: URL) {
        let url = url.standardizedFileURL
        guard !connectedFolders.contains(url) else {
            selection = .folder(url)
            return
        }
        do {
            let bookmark = try url.bookmarkData(options: .withSecurityScope,
                                                includingResourceValuesForKeys: nil, relativeTo: nil)
            _ = url.startAccessingSecurityScopedResource()
            connectedFolders.append(url)
            var stored = UserDefaults.standard.array(forKey: Self.bookmarksKey) as? [Data] ?? []
            stored.append(bookmark)
            UserDefaults.standard.set(stored, forKey: Self.bookmarksKey)
            selection = .folder(url)
        } catch {
            errorMessage = "폴더를 연결하지 못했어요: \(error.localizedDescription)"
        }
    }

    func disconnectFolder(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
        connectedFolders.removeAll { $0 == url }
        saveBookmarks()
        if selection == .folder(url) { selection = .recent }
    }

    private func restoreConnectedFolders() {
        let stored = UserDefaults.standard.array(forKey: Self.bookmarksKey) as? [Data] ?? []
        var folders: [URL] = []
        for bookmark in stored {
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope,
                                     relativeTo: nil, bookmarkDataIsStale: &isStale)
            else { continue }
            _ = url.startAccessingSecurityScopedResource()
            folders.append(url.standardizedFileURL)
        }
        connectedFolders = folders
        saveBookmarks()
    }

    /// 오래된(stale) 북마크를 새로 만들어 다시 저장한다.
    private func saveBookmarks() {
        let bookmarks = connectedFolders.compactMap {
            try? $0.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        UserDefaults.standard.set(bookmarks, forKey: Self.bookmarksKey)
    }
}
