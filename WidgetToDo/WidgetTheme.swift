import AppKit
import SwiftUI

/// Shared appearance for the floating widget and its forms.
/// Smoked obsidian glass in dark mode and cool frosted alabaster in light mode.
enum WidgetTheme {
    static let cornerRadius: CGFloat = 24
    static let glassOpacityKey = "widgetGlassOpacity"
    static let defaultGlassOpacity: Double = 0.20
    static let glassBlurKey = "widgetGlassBlur"
    static let defaultGlassBlur: Double = 0.25
    static let cardOpacityKey = "widgetCardOpacity"
    static let defaultCardOpacity: Double = 0.56
    static let shell = adaptive(0xF5F7FA, 0x080A0F).opacity(0.25)
    static let content = adaptive(0xFFFFFF, 0x121010)
    static let control = adaptive(0x0F172A, 0xFFFFFF).opacity(0.06)
    static let hover = adaptive(0x0F172A, 0xFFFFFF).opacity(0.08)
    static let border = adaptive(0x0F172A, 0xFFFFFF).opacity(0.09)
    static let text = Color(nsColor: .labelColor)
    static let secondary = Color(nsColor: .secondaryLabelColor)
    static let accent = adaptive(0xB85328, 0xE58A54)
    static let ringAccent = accent
    static let primaryAction = adaptive(0x241D1A, 0xD4723B)
    static let journalAccent = adaptive(0x466D9D, 0x93B4DC)
    static let success = adaptive(0xB85328, 0xE58A54)
    static let danger = adaptive(0xC83E37, 0xF87171)
    static let warning = adaptive(0xB46312, 0xF59E0B)
    static let emeraldGlow = adaptive(0xB85328, 0xE58A54)

    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static func priorityBadgeText(_ name: String?, dark: Bool) -> Color? {
        if !dark {
            switch name?.lowercased() {
            case "medium", "中": return Color(red: 0.55, green: 0.30, blue: 0.015)
            case "high", "urgent", "高", "紧急": return Color(red: 0.70, green: 0.14, blue: 0.13)
            default: return priority(name)
            }
        }
        switch name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "high", "urgent", "高", "紧急": return Color(red: 1, green: 0.73, blue: 0.70)
        case "medium", "中": return Color(red: 1, green: 0.84, blue: 0.48)
        case "low", "低": return Color(red: 0.56, green: 0.90, blue: 0.68)
        default: return nil
        }
    }

    static func priority(_ name: String?) -> Color? {
        switch name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "high", "urgent", "高", "紧急": return danger
        case "medium", "中": return warning
        case "low", "低": return adaptive(0x24724C, 0x8DE6AF)
        default: return nil
        }
    }
}

/// A drawing-only backing: event handling remains with SwiftUI and the panel.
struct WidgetWindowMaterial: NSViewRepresentable {
    var alpha: Double = 1.0
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = PassiveVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        view.alphaValue = CGFloat(alpha)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.state = .active
        nsView.isHidden = reduceTransparency || alpha <= 0.01
        nsView.alphaValue = CGFloat(alpha)
    }
}

private final class PassiveVisualEffectView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        state = .active
    }
}


enum WidgetAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    static let preferenceKey = "widgetAppearance"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    @MainActor
    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

struct WidgetPanelSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(WidgetTheme.glassOpacityKey) private var glassOpacity: Double = WidgetTheme.defaultGlassOpacity
    @AppStorage(WidgetTheme.glassBlurKey) private var glassBlur: Double = WidgetTheme.defaultGlassBlur

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WidgetTheme.cornerRadius, style: .continuous)
        let clampedTint = min(max(glassOpacity, 0.0), 0.85)
        let clampedBlur = min(max(glassBlur, 0.0), 1.0)
        let tintColor = colorScheme == .dark
            ? Color(red: 0.05, green: 0.04, blue: 0.04).opacity(clampedTint * 0.72)
            : Color(red: 0.96, green: 0.95, blue: 0.94).opacity(clampedTint * 0.72)

        ZStack {
            if reduceTransparency {
                shape.fill(WidgetTheme.content)
            } else {
                if clampedBlur > 0.01 {
                    WidgetWindowMaterial(alpha: clampedBlur)
                }
                if clampedTint > 0.01 {
                    shape.fill(tintColor)
                }
                if #available(macOS 26, *) {
                    Color.clear
                        .glassEffect(.clear, in: shape)
                }
                LinearGradient(
                    colors: [
                        Color.white.opacity(colorScheme == .dark ? 0.08 : 0.22),
                        Color.clear,
                        Color.black.opacity(colorScheme == .dark ? 0.10 : 0.02)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .clipShape(shape)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    @ViewBuilder
    func widgetGlassControl(interactive: Bool = true) -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
        } else {
            self.background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(WidgetTheme.border, lineWidth: 1).allowsHitTesting(false) }
        }
    }
}

/// Keep compositing behind the content so type and priority colors stay sharp.
struct LumaGlass: ViewModifier {
    var radius: CGFloat = 21
    var focused = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(WidgetTheme.cardOpacityKey) private var density = WidgetTheme.defaultCardOpacity
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    private var dark: Bool { scheme == .dark }
    private var tint: Color {
        let amount = min(1, max(0, (density - 0.05) / 0.9))
        return dark ? Color(red: 20/255, green: 20/255, blue: 24/255).opacity(0.16 + 0.22 * amount)
                    : Color.white.opacity(0.06 + 0.16 * amount)
    }
    @ViewBuilder private var substrate: some View {
        if opaque || contrast == .increased {
            shape.fill(Color(nsColor: .windowBackgroundColor))
        } else if #available(macOS 26, *) {
            // The system samples and refracts the live backdrop, not the foreground.
            shape.fill(.clear).glassEffect(.regular, in: shape)
        } else {
            shape.fill(.regularMaterial)
        }
    }
    func body(content: Content) -> some View {
        let glint = Color.white.opacity(dark ? 0.34 : 0.88)
        content.foregroundStyle(.primary)
            .background {
                substrate
                    .saturation(opaque ? 1 : dark ? 1.6 : 1.8)
                    .brightness(opaque ? 0 : dark ? -0.035 : 0.025)
                    .overlay { shape.fill(tint) }
                    .shadow(color: .black.opacity(dark ? 0.17 : 0.065), radius: 7, y: 3)
                    .allowsHitTesting(false)
            }
            .overlay {
                ZStack {
                    if !opaque {
                        shape.strokeBorder(LinearGradient(colors: [glint, .clear, .clear, glint.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                        shape.inset(by: 1.6).strokeBorder(LinearGradient(colors: [glint.opacity(0.42), .clear, glint.opacity(0.27)], startPoint: .top, endPoint: .bottom), lineWidth: 0.65)
                        shape.inset(by: 0.8).strokeBorder(LinearGradient(colors: [.red.opacity(0.065), .clear, .blue.opacity(0.065)], startPoint: .topTrailing, endPoint: .bottomLeading), lineWidth: 0.75)
                    }
                    if focused || contrast == .increased {
                        shape.strokeBorder(focused ? WidgetTheme.accent.opacity(0.6) : WidgetTheme.secondary, lineWidth: 1)
                    }
                }.allowsHitTesting(false)
            }
    }
}
