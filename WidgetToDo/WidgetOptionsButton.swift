import AppKit
import SwiftUI

/// Keep the button's image independent of AppKit's menu tracking and selection.
struct WidgetOptionsButton: NSViewRepresentable {
    enum Item {
        case action(String, symbol: String? = nil, enabled: Bool = true, perform: () -> Void)
        case separator
    }

    let items: [Item]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = FirstClickButton(frame: .zero)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        button.contentTintColor = .secondaryLabelColor
        button.setAccessibilityLabel("选项")
        button.toolTip = "切换页面和更多操作"
        button.target = context.coordinator
        button.action = #selector(Coordinator.openMenu(_:))
        return button
    }

    func updateNSView(_ view: NSButton, context: Context) {
        context.coordinator.items = items
    }

    final class Coordinator: NSObject {
        var items: [Item] = []
        private var presentedItems: [Item] = []

        @objc func openMenu(_ button: NSButton) {
            let menu = NSMenu()
            menu.autoenablesItems = false
            presentedItems = items
            for (index, entry) in presentedItems.enumerated() {
                switch entry {
                case .separator:
                    menu.addItem(.separator())
                case let .action(title, symbol, enabled, _):
                    let item = NSMenuItem(title: title, action: #selector(performItem(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = index
                    item.isEnabled = enabled
                    if let symbol {
                        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                    }
                    menu.addItem(item)
                }
            }
            let anchor = NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY + 5 : button.bounds.minY - 5)
            menu.popUp(positioning: nil, at: anchor, in: button)
            presentedItems = []
        }

        @objc private func performItem(_ sender: NSMenuItem) {
            guard presentedItems.indices.contains(sender.tag),
                  case let .action(_, _, enabled, perform) = presentedItems[sender.tag], enabled else { return }
            // Update the SwiftUI page only after AppKit ends menu tracking.
            DispatchQueue.main.async { perform() }
        }
    }
}

private final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}
