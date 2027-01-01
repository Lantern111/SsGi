import SwiftUI

/// 문서 아래쪽에 잠깐 떴다 사라지는 안내. 도구 모음에 두면 창이 좁을 때 글자가 잘려서 문서 위에 띄운다.
struct NoticeToast: View {
    let notice: EditorNotice?
    let choose: (EditorNotice.Choice) -> Void

    var body: some View {
        ZStack {
            if let notice {
                HStack(spacing: 10) {
                    Label(notice.text, systemImage: "info.circle")
                    if let choice = notice.choice {
                        Button(choice.title) { choose(choice) }
                            .buttonStyle(.link)
                            .fontWeight(.semibold)
                    }
                }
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
        .animation(.easeInOut(duration: 0.2), value: notice)
        // 단추가 없으면, 안내가 떠 있어도 그 아래 글자를 누를 수 있게 한다.
        .allowsHitTesting(notice?.choice != nil)
        .onChange(of: notice) { _, newValue in
            if let newValue { AccessibilityNotification.Announcement(newValue.text).post() }
        }
    }
}
