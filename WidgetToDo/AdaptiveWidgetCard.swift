import SwiftUI

/// In-window forms keep a readable width and breathing room, even in the smallest panel.
struct AdaptiveWidgetCard<Content: View>: View {
    var maxWidth: CGFloat
    var maxHeight: CGFloat
    private let content: (CGSize) -> Content

    init(maxWidth: CGFloat = NewTaskFormMetrics.cardWidth,
         maxHeight: CGFloat = NewTaskFormMetrics.cardMaxHeight,
         @ViewBuilder content: @escaping (CGSize) -> Content) {
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.content = content
    }

    init(maxWidth: CGFloat = NewTaskFormMetrics.cardWidth,
         maxHeight: CGFloat = NewTaskFormMetrics.cardMaxHeight,
         @ViewBuilder content: @escaping () -> Content) {
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.content = { _ in content() }
    }

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: max(0, min(maxWidth, geometry.size.width - 32)),
                              height: max(0, min(maxHeight, geometry.size.height - 32)))
            content(size)
                .frame(width: size.width, height: size.height)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
    }
}
