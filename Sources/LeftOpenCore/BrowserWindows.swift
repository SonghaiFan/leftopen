import CoreGraphics
import Foundation

/// The windows a browser process has, as far as the user can see them. A browser can stay running
/// with no window at all (Playwright keeps its browser after the agent closes its last page); then
/// all it owns are thin offscreen strips that can't be brought forward.
public struct BrowserWindow: Sendable, Equatable {
    public let ownerPID: Int32
    public let layer: Int
    public let width: Double
    public let height: Double

    public init(ownerPID: Int32, layer: Int, width: Double, height: Double) {
        self.ownerPID = ownerPID
        self.layer = layer
        self.width = width
        self.height = height
    }

    /// A normal-level window big enough to be a browser window. Minimized ones count: they are
    /// offscreen but can be restored.
    public var isReal: Bool { layer == 0 && width >= 200 && height >= 150 }
}

public enum BrowserWindows {
    /// Real windows per owning process.
    public static func counts(_ windows: [BrowserWindow]) -> [Int32: Int] {
        windows.filter(\.isReal).reduce(into: [:]) { $0[$1.ownerPID, default: 0] += 1 }
    }

    /// Every window of every process, including minimized and offscreen ones.
    public static func live() -> [BrowserWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { return nil }
            let bounds = info[kCGWindowBounds as String] as? [String: Any] ?? [:]
            return BrowserWindow(ownerPID: pid,
                                 layer: (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0,
                                 width: (bounds["Width"] as? NSNumber)?.doubleValue ?? 0,
                                 height: (bounds["Height"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    public static func liveCount(pid: Int32) -> Int { counts(live())[pid] ?? 0 }
}

/// What a click on "Show Browser" should do, decided again at click time.
public enum BrowserShowOutcome: Equatable, Sendable {
    /// Bring this process and one of its windows forward.
    case focus(pid: Int32)
    /// The browser is running but has no window to show; it can be closed if the session launched it.
    case noWindows(pid: Int32, canClose: Bool)
    /// The session's browser has exited since the last scan.
    case closed
    /// Nothing to show (no browser known for this session).
    case unavailable

    /// `alive` and `windows` describe the target at click time: the launched browser when there is
    /// one, otherwise (for the Chrome extension) the user's own Chrome.
    public static func decide(use: BrowserUse, target: Int32?, alive: Bool, windows: Int) -> BrowserShowOutcome {
        guard let target else { return use.browserPID != nil ? .closed : .unavailable }
        guard alive else { return .closed }
        let launched = use.browserPID == target
        return windows > 0 ? .focus(pid: target) : .noWindows(pid: target, canClose: launched)
    }
}
