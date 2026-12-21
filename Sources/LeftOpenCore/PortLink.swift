import Foundation

/// `leftopen://port/5173` or `leftopen://port/5173?pid=1234`: opens the panel on that port's page.
public struct PortLink: Equatable, Sendable {
    public let port: Int
    public let pid: Int32?

    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == "leftopen", url.host()?.lowercased() == "port",
              url.pathComponents.count == 2,
              let port = Int(url.pathComponents[1]), (1...65535).contains(port) else { return nil }
        self.port = port
        pid = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "pid" }?.value.flatMap(Int32.init)
    }

    /// The listener to show. A pid settles ports shared by several processes; without a match, any owner will do.
    public func match(in activities: [Activity]) -> Activity? {
        let owners = activities.filter { $0.listener.port == port }
        return owners.first { $0.listener.pid == pid } ?? owners.first
    }
}
