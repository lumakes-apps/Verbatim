import SwiftUI

/// 格子用的 A–Z 索引（系統的 sectionIndexLabel 只支援 List）：貼在右緣，按住上下拖曳跳到該字母，換字母時輕觸回饋。
/// 只列出有內容的字母，跟系統的索引一樣不會跳到空段。
struct AlphabetIndex: View {
    let letters: [String]
    let onSelect: (String) -> Void
    @State private var active: String?

    /// 每個字母的高度：27 個字母約 430 pt，最小的 iPhone 扣掉導覽列、分頁列也放得下。
    private let step: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            ForEach(letters, id: \.self) { letter in
                Text(letter)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Sakura.accent)
                    .frame(width: Space.page, height: step)
            }
        }
        .padding(.vertical, Space.tight * 3)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { pick(at: $0.location.y) }
                .onEnded { _ in active = nil }
        )
        .sensoryFeedback(.selection, trigger: active) { _, new in new != nil }
        .accessibilityElement()
        .accessibilityLabel("字母索引")
        .accessibilityAdjustableAction { direction in
            let current = active.flatMap(letters.firstIndex(of:)) ?? -1
            let next = direction == .increment ? current + 1 : current - 1
            guard letters.indices.contains(next) else { return }
            active = letters[next]
            onSelect(letters[next])
        }
    }

    private func pick(at y: CGFloat) {
        guard !letters.isEmpty else { return }
        let index = min(max(Int((y - Space.tight * 3) / step), 0), letters.count - 1)
        let letter = letters[index]
        guard letter != active else { return }
        active = letter
        onSelect(letter)
    }
}
