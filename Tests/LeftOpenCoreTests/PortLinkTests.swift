import Foundation
import Testing
@testable import LeftOpenCore

@Suite struct PortLinkTests {
    @Test func readsPortAndPid() throws {
        let link = try #require(PortLink(URL(string: "leftopen://port/5173?pid=42")!))
        #expect(link.port == 5173)
        #expect(link.pid == 42)
        #expect(PortLink(URL(string: "leftopen://port/80")!)?.pid == nil)
    }

    @Test(arguments: ["leftopen://port/0", "leftopen://port/70000", "leftopen://port/abc", "leftopen://port",
                      "leftopen://close/5173", "leftopen://port/5173/close", "https://port/5173"])
    func rejectsAnythingElse(_ text: String) {
        #expect(PortLink(URL(string: text)!) == nil)
    }
}
