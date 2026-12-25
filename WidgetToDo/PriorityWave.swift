import AppKit
import SwiftUI

struct PriorityWave {
    let id = UUID()
    let origin: UnitPoint
    let tint: Color
    let clearing: Bool
}

// Convert through AppKit so a strip inside a separately hosted scroll view
// still reports its position relative to the same window.
@MainActor final class PriorityOrigins: ObservableObject {
    private let views = NSMapTable<NSString, NSView>.strongToWeakObjects()
    func register(_ view: NSView, for name: String) { views.setObject(view, forKey: name as NSString) }
    func local(_ wave: PriorityWave) -> PriorityWave {
        guard let view = views.object(forKey: "card"), let root = view.window?.contentView,
              view.bounds.width > 0, view.bounds.height > 0 else { return wave }
        let bounds = view.convert(view.bounds, to: root)
        let top = root.isFlipped ? bounds.minY - root.bounds.minY : root.bounds.maxY - bounds.maxY
        let x = (wave.origin.x * root.bounds.width + root.bounds.minX - bounds.minX) / bounds.width
        let y = (wave.origin.y * root.bounds.height - top) / bounds.height
        return PriorityWave(origin: UnitPoint(x: x, y: y), tint: wave.tint, clearing: wave.clearing)
    }
    func point(_ name: String) -> UnitPoint {
        guard let view = views.object(forKey: name as NSString), let root = view.window?.contentView,
              root.bounds.width > 0, root.bounds.height > 0 else { return .center }
        let point: CGPoint
        if let event = NSApp.currentEvent, event.window === view.window,
           [.leftMouseUp, .leftMouseDown].contains(event.type),
           view.bounds.contains(view.convert(event.locationInWindow, from: nil)) {
            point = root.convert(event.locationInWindow, from: nil)
        } else {
            point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: root)
        }
        let y = (point.y - root.bounds.minY) / root.bounds.height
        return UnitPoint(x: min(1, max(0, (point.x - root.bounds.minX) / root.bounds.width)),
                         y: min(1, max(0, root.isFlipped ? y : 1 - y)))
    }
}

struct PriorityOrigin: NSViewRepresentable {
    let name: String
    let origins: PriorityOrigins
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { origins.register(view, for: name) }
}

private struct WaveKey: EnvironmentKey {
    static let defaultValue: (PriorityWave) -> Void = { _ in }
}
extension EnvironmentValues {
    var sendPriorityWave: (PriorityWave) -> Void {
        get { self[WaveKey.self] }
        set { self[WaveKey.self] = newValue }
    }
}

struct PriorityInk {
    struct Drop {
        let wave: PriorityWave
        let start: TimeInterval
        var released: TimeInterval?

        func opacity(at time: TimeInterval, duration: Double) -> Double {
            guard let released else { return 1 }
            let t = min(1, max(0, (time - released) / (duration * 0.7)))
            return 1 - t * t * (3 - 2 * t)
        }
    }

    private(set) var drops: [Drop] = []
    private(set) var eventID: UUID?
    mutating func accept(_ event: PriorityWave, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        eventID = event.id
        drops.removeAll { $0.opacity(at: now, duration: 4) == 0 }
        if let i = drops.indices.last, drops[i].released == nil { drops[i].released = now }
        if !event.clearing {
            drops.append(Drop(wave: event, start: now))
            if drops.count > 4 { drops.removeFirst() }
        }
    }
}

struct PriorityWash: View {
    let ink: PriorityInk
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("priorityInkStrength") private var strength = 0.7
    @AppStorage("priorityInkDuration") private var duration = 2.6
    @State private var settled: UUID?

    var body: some View {
        Group {
            if !opaque && contrast != .increased && strength > 0 {
                if reduced || settled == ink.eventID {
                    if let last = ink.drops.last, last.released == nil {
                        last.wave.tint.opacity(0.075 * strength)
                    }
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
                        let now = ProcessInfo.processInfo.systemUptime
                        Canvas(colorMode: .linear) { context, size in
                            for drop in ink.drops {
                                let alpha = drop.opacity(at: now, duration: duration) * strength
                                if alpha > 0 {
                                    Self.draw(drop.wave, in: context, size: size,
                                              t: min(1, max(0, (now - drop.start) / duration)), alpha: alpha)
                                }
                            }
                        }
                    }
                    .task(id: ink.eventID) {
                        do { try await Task.sleep(for: .seconds(duration)) } catch { return }
                        settled = ink.eventID
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: WidgetTheme.cornerRadius, style: .continuous))
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private static func draw(_ wave: PriorityWave, in context: GraphicsContext,
                             size: CGSize, t: Double, alpha: Double) {
        let x = size.width * wave.origin.x
        let y = size.height * wave.origin.y
        let reach = hypot(max(x, size.width - x), max(y, size.height - y))
        var layer = context
        let wash = t * t * (3 - 2 * t)
        layer.opacity = alpha * 0.075 * wash
        layer.fill(Path(CGRect(origin: .zero, size: size)), with: .color(wave.tint))
        guard t < 1, let mask = InkMist.mask(t) else { return }

        // Keep the deposit small at first, then carry the pigment out into the wash.
        let radius = 12 + reach * (1 - cos(t * .pi)) * 1.16 + 80 * t
        let image = Image(decorative: mask, scale: 1).renderingMode(.template).interpolation(.high)
        var pigment = layer.resolve(image)
        pigment.shading = .color(wave.tint)
        layer.opacity = alpha * 0.34 * (1 - wash) * (1 - 0.5 * t)
        layer.translateBy(x: x, y: y)
        layer.rotate(by: .radians(Double(wave.id.uuid.0) * .pi / 128))
        layer.draw(pigment, in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
    }
}

// A continuous concentration field. Two scales of cross-flow bend the same
// Gaussian, so no separate disks, seams or visible outline travel across the UI.
enum InkMist {
    static func mask(_ t: Double) -> CGImage? {
        let n = 96
        let phase = 3.8 * t
        let flow = (1 - exp(-12 * t)) * (1 - t * 0.75)
        var pixels = Data(count: n * n * 4)
        pixels.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            let out = buffer.bindMemory(to: UInt32.self)
            for j in 0..<n {
                let y = (Double(j) + 0.5) / Double(n) * 2 - 1
                let drift = sin(6 * y + phase) - sin(phase)
                for i in 0..<n {
                    let x = (Double(i) + 0.5) / Double(n) * 2 - 1
                    let r2 = x * x + y * y
                    let bend = flow * (1 - exp(-14 * r2))
                    let u = x + bend * (0.13 * drift + 0.052 * sin(13 * y + 5 * x - phase))
                    let v = y + bend * (0.17 * sin(6 * u - phase) + 0.047 * sin(14 * u - 7 * y + phase))
                    let w = u + bend * 0.083 * sin(9 * v + 4 * u + phase)
                    let d = w * w + v * v
                    let density = (0.72 * exp(-6.8 * d) + 0.28 * exp(-24 * d)) * exp(-4 * r2 * r2)
                    out[j * n + i] = UInt32(255 * density + 0.5) * 0x01010101
                }
            }
        }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

struct ComposerInk: ViewModifier {
    let radius: CGFloat
    @StateObject private var bounds = PriorityOrigins()
    @State private var ink = PriorityInk()
    func body(content: Content) -> some View {
        content.background { PriorityOrigin(name: "card", origins: bounds).allowsHitTesting(false) }
            .environment(\.sendPriorityWave) { ink.accept(bounds.local($0)) }
            .overlay {
                if !ink.drops.isEmpty {
                    PriorityWash(ink: ink).clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                }
            }
    }
}
