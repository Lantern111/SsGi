import Observation
import SwiftUI

/// 창들이 함께 쓰는 앱 상태.
@Observable
final class AppState {
    static let shared = AppState()

    /// 튜토리얼(사용법 카드)을 띄울지.
    var isShowingOnboarding = false

    /// 홈 창을 다시 열 때 쓴다. 아무 창이나 뜰 때 SwiftUI 환경에서 받아 둔다.
    @ObservationIgnored var openWindow: OpenWindowAction?

    static let homeWindowID = "home"

    func showHome() {
        openWindow?(id: Self.homeWindowID)
    }

    func showOnboarding() {
        isShowingOnboarding = true
        showHome()
    }
}

/// 첫 실행에서 튜토리얼을 봤는지 저장하는 키.
enum OnboardingStorage {
    static let hasSeenKey = "hasSeenOnboarding"
}
