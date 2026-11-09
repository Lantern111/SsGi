import SwiftUI

struct ContentView: View {
    @ObservedObject var document: HWPDocument
    let fileURL: URL?

    var body: some View {
        Group {
            if let session = document.session {
                PageListView(session: session)
            } else {
                DocumentInfoView(document: document, fileURL: fileURL)
            }
        }
        .frame(minWidth: 600, minHeight: 500)
        .task {
            document.openSessionIfNeeded()
        }
    }
}

/// 엔진이 연결되면 페이지를 위에서 아래로 이어서 보여준다.
private struct PageListView: View {
    let session: any DocumentSession
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                ForEach(0..<session.pageCount, id: \.self) { index in
                    PageView(session: session, index: index, scale: displayScale)
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

private struct PageView: View {
    let session: any DocumentSession
    let index: Int
    let scale: CGFloat

    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: scale)
                    .shadow(radius: 2)
            } else {
                Group {
                    if failed {
                        Text("\(index + 1)쪽을 그리지 못했어요")
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: 595, height: 842)
                .background(.background)
            }
        }
        .task(id: scale) {
            do {
                image = try session.renderPage(index, scale: scale)
            } catch {
                failed = true
            }
        }
    }
}

/// 엔진이 없거나 문서를 못 열었을 때 보여주는 파일 정보.
private struct DocumentInfoView: View {
    @ObservedObject var document: HWPDocument
    let fileURL: URL?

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

            if let message = document.sessionError {
                Text(message)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: 360)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    ContentView(document: HWPDocument(), fileURL: nil)
}
