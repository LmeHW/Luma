import SwiftUI

/// A brief, drawing-only celebration; no web runtime, sound, or input interception.
struct CompletionFireworks: View {
    @Environment(\.colorScheme) private var colorScheme
    let startedAt: Date
    var milestone = false
    private let colors: [Color] = [.orange, .pink, .mint, .cyan, .yellow]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            Canvas { context, size in
                let elapsed = timeline.date.timeIntervalSince(startedAt)
                for burst in 0..<(milestone ? 5 : 3) {
                    let t = elapsed - Double(burst) * 0.16
                    guard t >= 0, t < 1.35 else { continue }
                    let origin = CGPoint(x: size.width * [0.38, 0.66, 0.50, 0.28, 0.74][burst],
                                         y: size.height * [0.38, 0.32, 0.48, 0.56, 0.52][burst])
                    let fade = max(0, 1 - t / 1.35)
                    for index in 0..<38 {
                        let angle = Double(index) * 2.399963 + Double(burst)
                        let speed = 65 + Double((index * 31) % 78)
                        let distance = speed * (1 - exp(-2.6 * t)) / 1.7
                        let gravity = 35 * t * t
                        let point = CGPoint(x: origin.x + cos(angle) * distance,
                                            y: origin.y + sin(angle) * distance + gravity)
                        let tail = CGPoint(x: origin.x + cos(angle) * max(0, distance - 7 * fade),
                                           y: origin.y + sin(angle) * max(0, distance - 7 * fade) + gravity)
                        let color = colors[(index + burst) % colors.count]
                        var streak = Path(); streak.move(to: tail); streak.addLine(to: point)
                        context.stroke(streak, with: .color(color.opacity(fade * 0.8)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                        let radius = (index % 5 == 0 ? 2.2 : 1.3) * fade
                        context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)), with: .color(color.opacity(fade)))
                    }
                    var ring = Path()
                    let radius = 12 + t * 30
                    ring.addEllipse(in: CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2))
                    context.stroke(ring, with: .color(WidgetTheme.accent.opacity(max(0, 0.4 - t))), lineWidth: 0.8)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
