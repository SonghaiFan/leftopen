import AppKit
import SwiftUI

/// Shows the menu bar panel for a `leftopen://` link. MenuBarExtra has no API to open its own window,
/// so the same view gets a panel under the menu bar that closes like a menu does.
@MainActor
final class LinkPanel: NSPanel, NSWindowDelegate {
    private static var current: LinkPanel?
    private var outsideClicks: Any?

    static func show(model: MenuModel) {
        current?.close()
        let host = NSHostingController(rootView: MenuPanel(model: model))
        host.sizingOptions = [.preferredContentSize]
        let panel = LinkPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentViewController = host
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false   // LeftOpen is never the active app
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        host.view.wantsLayer = true
        host.view.layer?.cornerRadius = 12
        host.view.layer?.masksToBounds = true
        panel.setContentSize(host.view.fittingSize)
        panel.pin()
        panel.delegate = panel
        current = panel
        // Leave the keyboard with the app in use, so typing or dictation there never lands in the search field.
        panel.becomesKeyOnlyIfNeeded = true
        panel.orderFrontRegardless()
        panel.outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak panel] _ in
            MainActor.assumeIsolated { panel?.close() }
        }
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    func windowDidResize(_ notification: Notification) { pin() }
    func windowWillClose(_ notification: Notification) {
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        if Self.current === self { Self.current = nil }
    }

    /// Keeps the top edge under the menu bar near the pointer, where the link was clicked.
    private func pin() {
        let mouse = NSEvent.mouseLocation
        guard let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? .main)?.visibleFrame else { return }
        let x = isVisible ? frame.minX : mouse.x - frame.width / 2
        setFrameOrigin(NSPoint(x: min(max(x, area.minX + 8), area.maxX - frame.width - 8), y: area.maxY - frame.height - 6))
    }
}
