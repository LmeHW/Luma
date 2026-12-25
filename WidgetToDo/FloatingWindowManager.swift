import AppKit
import Combine
import SwiftUI

private final class FloatingPanel: NSWindow {
    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }
}

private final class WindowDragHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point) else { return super.hitTest(point) }
        return super.hitTest(point) ?? self
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }
}

private final class WindowDragHostingController<Content: View>: NSHostingController<Content> {
    override func loadView() {
        view = WindowDragHostingView(rootView: rootView)
    }
}

@MainActor
final class FloatingWindowManager: NSObject {
    // The inactive window rests above desktop icons, below ordinary application windows.
    private static let desktopLevel = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    private static let normalMinimumSize = CGSize(width: 260, height: 205)
    private var frameObservation: AnyCancellable?
    private var focusObservations = Set<AnyCancellable>()
    private let closesOtherWindows: Bool
    private let panel: FloatingPanel
    private var savedNormalFrame: CGRect?
    private(set) var isMiniMode: Bool = false
    private(set) var isPinned: Bool = false
    private var floats: Bool {
        isMiniMode ? (UserDefaults.standard.object(forKey: "miniFloats") as? Bool ?? true) : isPinned
    }

    func refreshMiniLevel() {
        guard isMiniMode else { return }
        panel.level = floats ? .floating : (panel.isKeyWindow ? .normal : Self.desktopLevel)
        if floats && panel.isVisible { panel.orderFront(nil) }
    }
    private var hasInitialFrame: Bool = false

    init<Content: View>(rootView: Content, closeOtherWindows: Bool = true) {
        self.closesOtherWindows = closeOtherWindows
        let panel = FloatingPanel(
            contentRect: NSRect(x: 240, y: 240, width: 340, height: 460),
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.level = Self.desktopLevel
        // Participate in Mission Control like an ordinary application window.
        panel.collectionBehavior = [.canJoinAllSpaces, .managed, .participatesInCycle]
        panel.minSize = Self.normalMinimumSize
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.ignoresMouseEvents = false
        panel.backgroundColor = .clear
        let hostingController = WindowDragHostingController(rootView: rootView)
        // The panel owns its size. A change of SwiftUI page must not resize the window.
        hostingController.sizingOptions = []
        panel.contentViewController = hostingController
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        self.panel = panel
        super.init()
        let center = NotificationCenter.default
        center.publisher(for: NSWindow.didBecomeKeyNotification, object: panel)
            .sink { [weak self] _ in self?.raiseForInteraction() }
            .store(in: &focusObservations)
        center.publisher(for: NSWindow.didResignKeyNotification, object: panel)
            .sink { [weak self] _ in
                // AppKit transfers key focus to sheets/menus before updating the window tree.
                DispatchQueue.main.async { [weak self] in self?.returnToDesktop() }
            }
            .store(in: &focusObservations)
        center.publisher(for: NSWindow.didEndSheetNotification, object: panel)
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, NSApp.isActive, self.panel.isVisible else { return }
                    if NSApp.keyWindow == nil || NSApp.keyWindow === self.panel {
                        self.panel.makeKeyAndOrderFront(nil)
                    }
                }
            }
            .store(in: &focusObservations)
        center.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in self?.returnToDesktop() }
            .store(in: &focusObservations)
        center.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard self?.panel.isVisible == true else { return }
                self?.raiseForInteraction()
            }
            .store(in: &focusObservations)
        // A native window drag can finish without a mouse-up in the app.
        let notifications = NotificationCenter.default
        frameObservation = notifications.publisher(for: NSWindow.didMoveNotification, object: panel)
            .merge(with: notifications.publisher(for: NSWindow.didResizeNotification, object: panel))
            .filter { [weak panel] _ in panel?.isVisible == true }
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !isMiniMode else { return }
                onFrameChanged?(currentFrameForPersistence())
            }
    }

    var onFrameChanged: ((CodableRect?) -> Void)?

    func setInitialState(isMiniMode: Bool, normalFrame: CodableRect?) {
        self.isMiniMode = isMiniMode
        self.savedNormalFrame = normalFrame?.cgRect
        self.hasInitialFrame = true

        let frame: CGRect
        if isMiniMode {
            let baseFrame = savedNormalFrame ?? panel.frame
            frame = MiniModeLayoutEngine.miniFrame(fromNormalFrame: baseFrame)
        } else if let savedNormalFrame {
            frame = savedNormalFrame
        } else {
            frame = panel.frame
        }
        panel.minSize = isMiniMode ? MiniModeLayoutEngine.defaultMiniSize : Self.normalMinimumSize
        panel.setFrame(frame, display: false)
    }

    func show() {
        let wasVisible = panel.isVisible
        if !wasVisible, !hasInitialFrame {
            panel.center()
        }
        panel.level = floats ? .floating : .normal
        panel.makeKeyAndOrderFront(nil)
        if closesOtherWindows { closeUnexpectedWindows() }
    }

    func setPinned(_ pinned: Bool) {
        isPinned = pinned
        if floats {
            panel.level = .floating
            panel.orderFront(nil)
        } else {
            panel.level = panel.isKeyWindow ? .normal : Self.desktopLevel
            if !NSApp.isActive {
                returnToDesktop()
            }
        }
    }

    private func raiseForInteraction() {
        panel.level = floats ? .floating : .normal
        panel.orderFront(nil)
    }

    private func returnToDesktop() {
        guard panel.isVisible, !floats else { return }
        if NSApp.isActive {
            if panel.isKeyWindow || panel.attachedSheet != nil { return }
            var focusedWindow = NSApp.keyWindow ?? NSApp.modalWindow
            while let window = focusedWindow {
                if window === panel { return }
                focusedWindow = window.sheetParent ?? window.parent
            }
        }
        panel.level = Self.desktopLevel
        panel.orderBack(nil)
    }

    func hide() {
        panel.orderOut(nil)
    }

    var isVisible: Bool {
        panel.isVisible
    }

    func toggle() {
        panel.isVisible ? hide() : show()
    }

    func collapse(animated: Bool = true, completion: (() -> Void)? = nil) {
        guard !isMiniMode else {
            completion?()
            return
        }
        savedNormalFrame = panel.frame
        let miniFrame = MiniModeLayoutEngine.miniFrame(fromNormalFrame: panel.frame)
        isMiniMode = true
        refreshMiniLevel()
        panel.minSize = MiniModeLayoutEngine.defaultMiniSize
        applyFrame(miniFrame, transition: .collapse, animated: animated, completion: completion)
    }

    func expand(animated: Bool = true, completion: (() -> Void)? = nil) {
        guard isMiniMode else {
            completion?()
            return
        }
        let visibleFrame = currentScreenVisibleFrame()
        let expandedFrame = MiniModeLayoutEngine.expandedFrame(
            fromMiniFrame: panel.frame,
            savedNormalFrame: savedNormalFrame.map(CodableRect.init),
            visibleFrame: visibleFrame
        )
        isMiniMode = false
        panel.level = isPinned ? .floating : (panel.isKeyWindow ? .normal : Self.desktopLevel)
        panel.minSize = Self.normalMinimumSize
        applyFrame(expandedFrame, transition: .expand, animated: animated, completion: completion)
    }

    func currentFrameForPersistence() -> CodableRect? {
        isMiniMode ? savedNormalFrame.map(CodableRect.init) : CodableRect(panel.frame)
    }

    private func applyFrame(
        _ frame: CGRect,
        transition: Transition,
        animated: Bool,
        completion: (() -> Void)? = nil
    ) {
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard shouldAnimate else {
            panel.setFrame(frame, display: true)
            completion?()
            return
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = transition.duration
            context.timingFunction = transition.timingFunction
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: {
            Task { @MainActor in
                completion?()
            }
        })
    }

    private enum Transition {
        case collapse
        case expand

        var duration: TimeInterval {
            switch self {
            case .collapse: return 0.25
            case .expand: return 0.28
            }
        }

        var timingFunction: CAMediaTimingFunction {
            // easeOut：起始速度较快，能显著降低「点了没反应」的延迟感，结束阶段自然减速
            CAMediaTimingFunction(name: .easeOut)
        }
    }

    private func currentScreenVisibleFrame() -> CGRect {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(panel.frame.origin) })
                ?? NSScreen.main
                ?? NSScreen.screens.first else {
            return NSScreen.main?.visibleFrame ?? .zero
        }
        return screen.visibleFrame
    }

    private func closeUnexpectedWindows() {
        for window in NSApp.windows where window !== panel {
            window.close()
        }
    }
}
