import AppKit
import SwiftUI

/// 처음 실행할 때 뜨는 사용법 카드. 도움말 › SsGi 사용법(⌘?)으로 다시 볼 수 있다.
struct OnboardingView: View {
    let onFinish: () -> Void

    @State private var page = 0
    private let pages = OnboardingPage.all

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if page < pages.count - 1 {
                    Button("건너뛰기", action: onFinish)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 20)
            .padding([.top, .horizontal], 20)

            OnboardingCard(page: pages[page])
                .id(page)
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity)
                ))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            HStack {
                Button("이전") { go(to: page - 1) }
                    .opacity(page == 0 ? 0 : 1)
                    .disabled(page == 0)

                Spacer()
                PageDots(count: pages.count, current: page)
                Spacer()

                if page == pages.count - 1 {
                    Button("시작하기", action: onFinish)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("다음") { go(to: page + 1) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.large)
            .padding(20)
        }
        .frame(width: 580, height: 460)
        .onKeyPress(.rightArrow) { go(to: page + 1); return .handled }
        .onKeyPress(.leftArrow) { go(to: page - 1); return .handled }
    }

    private func go(to newPage: Int) {
        guard pages.indices.contains(newPage) else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            page = newPage
        }
    }
}

private struct OnboardingCard: View {
    let page: OnboardingPage

    var body: some View {
        VStack(spacing: 18) {
            page.illustration
                .frame(height: 110)

            Text(page.title)
                .font(.title.bold())
                .multilineTextAlignment(.center)

            Text(page.message)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)

            if !page.tips.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(page.tips, id: \.text) { tip in
                        HStack(spacing: 12) {
                            Text(tip.key)
                                .font(.system(.body, design: .rounded).weight(.semibold))
                                .frame(minWidth: 52)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
                            Text(tip.text)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 48)
    }
}

private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(index == current ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(count)쪽 중 \(current + 1)쪽")
    }
}

private struct OnboardingPage {
    struct Tip {
        let key: String
        let text: String
    }

    let symbol: String?
    let title: String
    let message: String
    var tips: [Tip] = []

    @ViewBuilder
    var illustration: some View {
        if let symbol {
            Image(systemName: symbol)
                .font(.system(size: 52, weight: .regular))
                .foregroundStyle(Color.accentColor)
                .frame(width: 104, height: 104)
                .background(Circle().fill(Color.accentColor.opacity(0.12)))
        } else {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 110, height: 110)
        }
    }

    static let all: [OnboardingPage] = [
        OnboardingPage(
            symbol: nil,
            title: "SsGi에 오신 걸 환영해요",
            message: "맥에서 한글 문서(HWP·HWPX)를 바로 열어 보고,\n원하는 형식으로 저장할 수 있어요."
        ),
        OnboardingPage(
            symbol: "folder",
            title: "문서는 홈 화면에서 골라요",
            message: "최근 문서·다운로드·연결한 폴더의 한글 문서가 목록으로 보여요.\n두 번 클릭하면 열리고, 파일을 창에 끌어다 놓아도 돼요.",
            tips: [
                Tip(key: "＋", text: "다른 폴더는 ‘폴더 연결…’로 한 번만 연결하면 돼요"),
                Tip(key: "⌘O", text: "언제든 홈 화면을 다시 열어요"),
            ]
        ),
        OnboardingPage(
            symbol: "square.and.pencil",
            title: "눌러서 바로 고쳐요",
            message: "글을 누르면 그 자리에 커서가 놓여요.\n글꼴·정렬은 위쪽 도구 모음에서, 저장 형식은 별도 저장…에서 골라요.",
            tips: [
                Tip(key: "⌘Z", text: "마음에 안 들면 되돌리기"),
                Tip(key: "1.", text: "문단 첫머리에 치고 한 칸 띄우면 번호 목록이 돼요"),
                Tip(key: "⌘F", text: "찾기 · 바꾸기는 ⌥⌘F"),
            ]
        ),
        OnboardingPage(
            symbol: "tablecells",
            title: "표는 옆에 뜨는 도구로",
            message: "표를 누르면 옆에 줄·칸·배경·테두리 도구가 나와요.\n셀은 끌어서 고르고, 선을 끌면 크기가 바뀌어요.",
            tips: [
                Tip(key: "⌃⌘T", text: "표 넣기"),
                Tip(key: "Tab", text: "다음 셀로 · 마지막 셀에서는 줄이 늘어나요"),
            ]
        ),
        OnboardingPage(
            symbol: "sparkles",
            title: "준비됐어요",
            message: "문서 편집 기능은 계속 추가될 예정이에요.\n이 안내는 도움말 메뉴에서 언제든 다시 볼 수 있어요.",
            tips: [
                Tip(key: "⌘N", text: "새 문서"),
                Tip(key: "⌘?", text: "SsGi 사용법 다시 보기"),
            ]
        ),
    ]
}

#Preview {
    OnboardingView {}
}
