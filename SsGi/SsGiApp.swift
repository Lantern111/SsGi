import SwiftUI

@main
struct SsGiApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: { HWPDocument() }) { file in
            ContentView(document: file.document, fileURL: file.fileURL)
        }
    }
}
