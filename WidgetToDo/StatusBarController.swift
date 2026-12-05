import AppKit
import Combine

@MainActor
final class StatusBarController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let onToggle: () -> Void
    private let onSettings: () -> Void
    private let onQuit: () -> Void
    private let languageStore: LanguageStore
    private var menu: NSMenu?
    private var rightClickMonitor: Any?
    private var cancellable: AnyCancellable?

    init(
        onToggle: @escaping () -> Void,
        onSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void,
        languageStore: LanguageStore
    ) {
        self.onToggle = onToggle
        self.onSettings = onSettings
        self.onQuit = onQuit
        self.languageStore = languageStore
    }

    func install() {
        item.length = NSStatusItem.squareLength
        if let button = item.button {
            button.image = Self.menuBarMark()
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel(languageStore.text(.appTitle))

            button.toolTip = languageStore.text(.appTitle)
            button.target = self
            button.action = #selector(togglePanel)
            button.sendAction(on: .leftMouseUp)
        }

        let menu = makeMenu()
        self.menu = menu
        item.menu = menu
        cancellable = languageStore.$language.sink { [weak self] _ in
            self?.refreshLocalizedMenu()
        }

        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseUp) { [weak self] event in
            self?.handleRightMouseUp(event) ?? event
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: languageStore.text(.toggleWidget), action: #selector(togglePanel), keyEquivalent: "\\"))
        menu.addItem(NSMenuItem(title: languageStore.text(.settingsTitle), action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: languageStore.text(.quit), action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach {
            $0.target = self
        }
        return menu
    }

    private func refreshLocalizedMenu() {
        item.button?.toolTip = languageStore.text(.appTitle)
        let refreshedMenu = makeMenu()
        menu = refreshedMenu
        item.menu = refreshedMenu
    }

    private func handleRightMouseUp(_ event: NSEvent) -> NSEvent? {
        guard let button = item.button,
              let buttonWindow = button.window,
              event.window === buttonWindow else { return event }

        let clickPoint = button.convert(event.locationInWindow, from: nil)
        guard button.bounds.contains(clickPoint), let menu else { return event }
        presentContextMenu(menu, with: event, for: button)
        return nil
    }

    private func presentContextMenu(_ menu: NSMenu, with event: NSEvent, for button: NSStatusBarButton) {
        DispatchQueue.main.async {
            NSMenu.popUpContextMenu(menu, with: event, for: button)
        }
    }

    @objc
    private func togglePanel() {
        onToggle()
    }

    @objc
    private func openSettings() {
        onSettings()
    }

    @objc
    private func quit() {
        onQuit()
    }

    private static func menuBarMark() -> NSImage {
        let image = NSImage(size: NSSize(width: 19, height: 17), flipped: false) { _ in
            NSColor.black.setStroke()
            let list = NSBezierPath()
            list.lineWidth = 1.65
            list.lineCapStyle = .round
            for (y, end) in [(13.5, 16.0), (8.5, 9.5), (3.5, 7.0)] {
                list.move(to: NSPoint(x: 2.5, y: y))
                list.line(to: NSPoint(x: end, y: y))
            }
            list.stroke()

            let badge = NSBezierPath(ovalIn: NSRect(x: 10, y: 1.5, width: 7.8, height: 7.8))
            badge.lineWidth = 1.35
            badge.stroke()
            let check = NSBezierPath()
            check.lineWidth = 1.25
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            check.move(to: NSPoint(x: 12.0, y: 5.3))
            check.line(to: NSPoint(x: 13.4, y: 3.9))
            check.line(to: NSPoint(x: 15.8, y: 6.7))
            check.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
