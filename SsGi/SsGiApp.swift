import SwiftUI

@main
struct SsGiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // 첫 번째 장면이라 앱을 켜면 Finder 열기 창 대신 홈 창이 뜬다.
        Window("SsGi", id: AppState.homeWindowID) {
            HomeView()
        }
        .defaultSize(width: 960, height: 620)
        .windowResizability(.contentMinSize)

        DocumentGroup(newDocument: { HWPDocument() }) { file in
            ContentView(document: file.document, fileURL: file.fileURL)
        }
        .commands {
            AppCommands()
        }
    }
}
