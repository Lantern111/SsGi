import AppKit
import SwiftUI

/// 선택한 위치의 한글 문서 목록. 두 번 클릭하면 연다.
struct FileListView: View {
    let library: Library
    let searchText: String
    let open: (URL) -> Void

    @State private var selection: Set<LibraryItem.ID> = []
    @State private var sortOrder = [KeyPathComparator(\LibraryItem.sortDate, order: .reverse)]

    private var visibleItems: [LibraryItem] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let matched = query.isEmpty
            ? library.items
            : library.items.filter { $0.name.localizedCaseInsensitiveContains(query) }
        return matched.sorted(using: sortOrder)
    }

    var body: some View {
        let items = visibleItems
        Group {
            if library.isScanning && library.items.isEmpty {
                ProgressView("한글 문서를 찾는 중…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = library.errorMessage {
                ContentUnavailableView {
                    Label("폴더를 읽지 못했어요", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                }
            } else if items.isEmpty {
                emptyState
            } else {
                table(items)
            }
        }
    }

    private func table(_ items: [LibraryItem]) -> some View {
        Table(items, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("이름", value: \.name) { item in
                HStack(spacing: 8) {
                    FormatBadge(format: item.format)
                    Text(item.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .width(min: 220, ideal: 340)

            TableColumn("위치", value: \.subfolder) { item in
                Text(item.subfolder.isEmpty ? "—" : item.subfolder)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .width(min: 100, ideal: 180)

            TableColumn("수정한 날짜", value: \.sortDate) { item in
                Text(item.modified.map { $0.formatted(.relative(presentation: .named)) } ?? "—")
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 120)

            TableColumn("크기", value: \.sortSize) { item in
                Text(item.size.map { $0.formatted(.byteCount(style: .file)) } ?? "—")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 60, ideal: 80)
        }
        .contextMenu(forSelectionType: LibraryItem.ID.self) { ids in
            Button("열기") { ids.forEach(open) }
            Divider()
            Button("Finder에서 보기") {
                NSWorkspace.shared.activateFileViewerSelecting(Array(ids))
            }
        } primaryAction: { ids in
            ids.forEach(open)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            switch library.selection {
            case .recent:
                ContentUnavailableView {
                    Label("아직 연 문서가 없어요", systemImage: "clock")
                } description: {
                    Text("왼쪽에서 다운로드나 연결한 폴더를 고르거나,\n한글 문서를 이 창에 끌어다 놓으세요.")
                } actions: {
                    Button("폴더 연결…") { library.connectFolder() }
                }
            case .downloads:
                ContentUnavailableView {
                    Label("다운로드 폴더에 한글 문서가 없어요", systemImage: "arrow.down.circle")
                } description: {
                    Text("메일이나 웹에서 받은 HWP·HWPX 파일이 여기에 보여요.")
                }
            case .folder:
                ContentUnavailableView {
                    Label("이 폴더에 한글 문서가 없어요", systemImage: "folder")
                } description: {
                    Text("하위 폴더까지 찾아봤지만 HWP·HWPX 파일이 없어요.")
                }
            }
        }
    }
}

/// 파일 형식 표시 (HWP / HWPX).
struct FormatBadge: View {
    let format: DocumentFormat

    var body: some View {
        Text(format.rawValue.uppercased())
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 34, height: 16)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(format == .hwpx ? Color.teal : Color.blue)
            )
    }
}

extension LibraryItem {
    var sortDate: Date { modified ?? .distantPast }
    var sortSize: Int { size ?? 0 }
}
