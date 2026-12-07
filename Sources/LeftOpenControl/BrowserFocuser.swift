import AppKit
import ApplicationServices
import LeftOpenCore

/// Brings forward the browser an AI session drives. A browser the agent's tool launched is its own
/// process (even when it's Google Chrome), so that exact process is activated, never the user's
/// other Chrome windows. The Chrome extension drives the user's own Chrome, which is activated as is.
/// Every click is decided again from the live process and its windows, not the last scan.
public enum BrowserFocuser {
    public static let chromeBundleID = "com.google.Chrome"

    /// The process a click would bring forward: the launched browser, or the user's own Chrome.
    public static func targetPID(for use: BrowserUse) -> Int32? {
        if let pid = use.browserPID { return pid }
        if use.tool == .chromeExtension {
            // An agent's own Chrome has the same bundle id: prefer the one the user opened (from launchd).
            let chromes = NSRunningApplication.runningApplications(withBundleIdentifier: chromeBundleID).filter { !$0.isTerminated }
            let probe = SessionHostProbe.live
            return (chromes.first { probe.parent($0.processIdentifier) == 1 } ?? chromes.first)?.processIdentifier
        }
        return nil
    }

    /// Whether a click can do anything at all; what it does is decided when clicked.
    public static func canShow(_ use: BrowserUse?) -> Bool {
        guard let use else { return false }
        return use.browserPID != nil || use.tool == .chromeExtension
    }

    public static func outcome(for use: BrowserUse) -> BrowserShowOutcome {
        let target = targetPID(for: use)
        let app = target.flatMap { NSRunningApplication(processIdentifier: $0) }
        let alive = app.map { !$0.isTerminated } ?? false
        let windows = target.map(BrowserWindows.liveCount) ?? 0
        return BrowserShowOutcome.decide(use: use, target: target, alive: alive, windows: windows)
    }

    /// Shows the browser when it has a window, and otherwise says why not.
    @MainActor
    public static func show(_ use: BrowserUse) -> BrowserShowOutcome {
        let outcome = outcome(for: use)
        if case .focus(let pid) = outcome, let app = NSRunningApplication(processIdentifier: pid) {
            if app.isHidden { app.unhide() }
            raiseWindow(pid: pid)
            // macOS 14 only lets the active app hand focus on; LeftOpen is active while its panel is clicked.
            NSApp?.yieldActivation(to: app)
            app.activate(options: [.activateAllWindows])
        }
        return outcome
    }

    /// Restores a minimized window and puts it on top. Needs Accessibility; without it, activating
    /// the app still brings any visible window forward.
    private static func raiseWindow(pid: Int32) {
        guard AXIsProcessTrusted() else { return }
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], !windows.isEmpty else { return }
        let window = windows.first { !isMinimized($0) } ?? windows[0]
        if isMinimized(window) {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    private static func isMinimized(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value) == .success else { return false }
        return (value as? Bool) ?? false
    }
}
