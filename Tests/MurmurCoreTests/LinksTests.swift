import XCTest
@testable import MurmurCore

final class MurmurLinkTests: XCTestCase {
    func testRoundTripsAndRejectsOthers() {
        let links: [MurmurLink] = [.startMeeting, .stopMeeting, .meeting, .library(meetings: false), .library(meetings: true),
                                   .settings(page: nil), .settings(page: "speech")]
        for link in links {
            XCTAssertEqual(MurmurLink.parse(link.url), link, link.url.absoluteString)
        }
        XCTAssertEqual(MurmurLink.parse(URL(string: "MURMUR://Meeting/Start")!), .startMeeting)
        XCTAssertNil(MurmurLink.parse(URL(string: "murmur://meeting/delete")!))
        XCTAssertNil(MurmurLink.parse(URL(string: "murmur://")!))
        XCTAssertNil(MurmurLink.parse(URL(string: "https://meeting/start")!))
        XCTAssertNil(MurmurLink.parse(URL(string: "murmur://format-disk")!))
    }

    func testAnyPageNameMakesALink() {
        // A page name read from a link is percent-decoded, so it can hold anything.
        XCTAssertEqual(MurmurLink.parse(URL(string: "murmur://settings/a%20b")!), .settings(page: "a b"))
        XCTAssertEqual(MurmurLink.settings(page: "a b/c").url.absoluteString, "murmur://settings/a%20b%2Fc")
        XCTAssertEqual(MurmurLink.parse(MurmurLink.settings(page: "a b").url), .settings(page: "a b"))
    }
}
