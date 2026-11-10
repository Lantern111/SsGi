import SwiftUI

/// 편집 › 조판 부호 지우기… 창.
/// 문서에 든 조판 부호를 갈래별 개수와 함께 보여 주고, 고른 갈래를 한 번에 지운다.
struct LayoutCodesSheet: View {
    let editor: DocumentEditor

    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []

    private var counts: [LayoutCodeCount] { editor.layoutCodeCounts }

    private var chosenTotal: Int {
        counts.filter { chosen.contains($0.kind) }.reduce(0) { $0 + $1.count }
    }

    private var removesContent: Bool {
        counts.contains { chosen.contains($0.kind) && $0.removesContent }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("조판 부호 지우기")
                    .font(.headline)
                Text("지울 조판 부호를 고르세요. 문서 전체 본문에서 지워요.")
                    .foregroundStyle(.secondary)
            }

            Group {
                if editor.isLoadingLayoutCodes {
                    ProgressView("조판 부호를 세는 중…")
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else if counts.isEmpty {
                    ContentUnavailableView(
                        "지울 조판 부호가 없어요",
                        systemImage: "checkmark.circle",
                        description: Text("본문에 표·그림·각주 같은 조판 부호가 없어요.")
                    )
                    .frame(minHeight: 140)
                } else {
                    list
                }
            }

            if removesContent {
                Label("표·그림·각주처럼 내용이 있는 개체는 안의 내용까지 지워져요.", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            Text("지운 뒤에도 실행 취소(⌘Z)로 되돌릴 수 있어요. 표 칸·머리말 안에 든 조판 부호는 지우지 않아요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if !counts.isEmpty {
                    Button(chosen.count == counts.count ? "모두 풀기" : "모두 고르기") {
                        chosen = chosen.count == counts.count ? [] : Set(counts.map(\.kind))
                    }
                }
                Spacer()
                Button("취소", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(chosenTotal > 0 ? "\(chosenTotal)개 지우기" : "지우기", role: .destructive) {
                    editor.deleteLayoutCodes(chosen)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosenTotal == 0)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(counts) { item in
                    Toggle(isOn: binding(for: item.kind)) {
                        HStack {
                            Label(item.label, systemImage: item.symbol)
                            Spacer()
                            Text("\(item.count)개")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                }
            }
        }
        .frame(maxHeight: 260)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private func binding(for kind: String) -> Binding<Bool> {
        Binding(
            get: { chosen.contains(kind) },
            set: { isOn in
                if isOn { chosen.insert(kind) } else { chosen.remove(kind) }
            }
        )
    }
}
