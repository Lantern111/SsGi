import SwiftUI

/// 문서 아래쪽에 잠깐 떴다 사라지는 안내. 도구 모음에 두면 창이 좁을 때 글자가 잘려서 문서 위에 띄운다.
struct NoticeToast: View {
    let text: String?

    var body: some View {
        ZStack {
            if let text {
                Label(text, systemImage: "info.circle")
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                    .overlay(Capsule().strokeBorder(.separator))
                    .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.bottom, 16)
        .animation(.easeInOut(duration: 0.2), value: text)
        // 안내가 떠 있어도 그 아래 글자를 누를 수 있게 한다.
        .allowsHitTesting(false)
        .onChange(of: text) { _, newValue in
            if let newValue { AccessibilityNotification.Announcement(newValue).post() }
        }
    }
}
