import SwiftUI

struct CompletionCheckmark: View {
    let isDone: Bool
    var tint: Color = WidgetTheme.accent
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var closed = true
    var body: some View {
        ZStack {
            Circle().trim(from: 0, to: closed ? 1 : 0.12)
                .stroke(tint, style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                .frame(width: 18.5, height: 18.5)
                .rotationEffect(.degrees(-90))
                .opacity(isDone ? 0 : 1)
            Image(systemName: "checkmark.circle.fill")
                .resizable()
                .symbolRenderingMode(.palette)
                .foregroundStyle(WidgetTheme.adaptive(0xFFFFFF, 0x382113), WidgetTheme.accent)
                .scaledToFit()
                .frame(width: 20, height: 20)
                .scaleEffect(isDone ? 1 : 0.78)
                .opacity(isDone ? 1 : 0)
                .animation(reduced ? nil : (isDone ? .spring(response: 0.26, dampingFraction: 0.78) : .easeOut(duration: 0.1)), value: isDone)
        }
        .frame(width: 19, height: 19)
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: isDone)
        .onChange(of: isDone) { _, done in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { closed = done || reduced }
        }
        .task(id: isDone) {
            guard !isDone, !reduced else { return }
            do { try await Task.sleep(for: .milliseconds(28)) } catch { return }
            withAnimation(.easeOut(duration: 0.26)) { closed = true }
        }
    }
}

struct OverdueTaskBadge: View {
    let days: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    var body: some View {
        Text("已延期 \(days) 天")
            .font(.system(size: 10, weight: .medium)).foregroundStyle(.red)
            .opacity(appeared || reduceMotion ? 1 : 0)
            .contentTransition(.numericText())
            .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { appeared = true } }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: days)
    }
}
