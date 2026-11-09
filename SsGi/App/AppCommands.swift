import SwiftUI

/// 파일·도움말 메뉴.
/// 파일 › 열기…(⌘O)는 시스템 메뉴 항목 그대로 두고, HomeDocumentController 가 홈 창으로 바꿔 준다.
struct AppCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            NewDocumentButton()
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
