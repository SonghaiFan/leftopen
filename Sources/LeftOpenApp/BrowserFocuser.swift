import AppKit
import LeftOpenCore

/// Brings forward the browser an AI session drives. A browser the agent's tool launched is its own
/// process (even when it's Google Chrome), so that exact process is activated, never the user's
/// other Chrome windows. The Chrome extension drives the user's own Chrome, which is activated as is.
enum BrowserFocuser {
    static let chromeBundleID = "com.google.Chrome"

    static func target(for use: BrowserUse) -> NSRunningApplication? {
        if let pid = use.browserPID {
            return NSRunningApplication(processIdentifier: pid).flatMap { $0.isTerminated ? nil : $0 }
        }
        if use.tool == .chromeExtension {
            // An agent's own Chrome has the same bundle id: prefer the one the user opened (from launchd).
            let chromes = NSRunningApplication.runningApplications(withBundleIdentifier: chromeBundleID).filter { !$0.isTerminated }
            let probe = SessionHostProbe.live
            return chromes.first { probe.parent($0.processIdentifier) == 1 } ?? chromes.first
        }
        return nil
    }

    static func canFocus(_ use: BrowserUse?) -> Bool {
        use.map { target(for: $0) != nil } ?? false
    }

    @MainActor @discardableResult
    static func focus(_ use: BrowserUse) -> Bool {
        guard let app = target(for: use) else { return false }
        if app.isHidden { app.unhide() }
        return app.activate(options: [.activateAllWindows])
    }
}
