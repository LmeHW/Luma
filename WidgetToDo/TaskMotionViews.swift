import SwiftUI

struct CompletionCheckmark: View {
    let isDone: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Circle().strokeBorder(WidgetTheme.secondary.opacity(0.5), lineWidth: 1.5)
                .opacity(isDone ? 0 : 1)
            Circle().fill(LinearGradient(colors: [FloatingWidgetPalette.checkboxCompleteTop, FloatingWidgetPalette.checkboxCompleteBottom], startPoint: .top, endPoint: .bottom))
                .scaleEffect(isDone ? 1 : 0.65).opacity(isDone ? 1 : 0)
            CheckStroke().trim(from: 0, to: isDone ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .padding(4)
        }
        .frame(width: 16, height: 16)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.62), value: isDone)
    }
    private struct CheckStroke: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.width * 0.36, y: rect.height * 0.8))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.height * 0.15))
            return path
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
