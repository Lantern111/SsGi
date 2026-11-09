import AppKit

/// 문서 앱의 기본 동작(시작할 때 Finder 열기 창, 빈 새 문서)을 끄고 홈 창을 쓰게 한다.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // 문서 앱은 문서 없이 시작하면 '열기' 패널을 띄우는데, SsGi는 홈 창을 대신 띄운다.
        UserDefaults.standard.register(defaults: ["NSShowAppCentricOpenPanelInsteadOfUntitledFile": false])
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    /// Dock 아이콘을 눌렀는데 열린 창이 없으면 홈 창을 다시 띄운다.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            AppState.shared.showHome()
        }
        return false
    }

    /// 파일 › 열기…(⌘O). 응답자 체인에서 앱 델리게이트가 NSDocumentController 보다 먼저 받으므로,
    /// Finder 열기 창 대신 SsGi 홈 창을 띄운다.
    @objc func openDocument(_ sender: Any?) {
        AppState.shared.showHome()
    }
}
