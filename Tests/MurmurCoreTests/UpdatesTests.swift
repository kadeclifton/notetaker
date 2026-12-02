import XCTest
@testable import MurmurCore

final class UpdatesTests: XCTestCase {
    func release(tag: String = "v0.1.4", assets: String? = nil, extra: String = "") -> String {
        let list = assets ?? #"[{"name":"Murmur-\#(tag).zip","browser_download_url":"https://github.com/o/r/releases/download/\#(tag)/Murmur-\#(tag).zip"}]"#
        return #"{"tag_name":"\#(tag)","html_url":"https://github.com/o/r/releases/tag/\#(tag)","body":"Notes","assets":\#(list)\#(extra)}"#
    }

    func testVersions() {
        XCTAssertLessThan(ReleaseVersion("0.1.3")!, ReleaseVersion("v0.1.10")!)
        XCTAssertLessThan(ReleaseVersion("0.9")!, ReleaseVersion("1.0.0")!)
        XCTAssertEqual(ReleaseVersion("v1.2"), ReleaseVersion("1.2.0"))
        XCTAssertEqual(ReleaseVersion("0.2.0-beta")?.description, "0.2.0-beta")
        XCTAssertLessThan(ReleaseVersion("0.2.1")!, ReleaseVersion("0.2.2-beta.1")!)
        XCTAssertLessThan(ReleaseVersion("0.2.2-beta.1")!, ReleaseVersion("0.2.2-beta.2")!)
        XCTAssertLessThan(ReleaseVersion("0.2.2-beta.2")!, ReleaseVersion("0.2.2-beta.10")!)
        XCTAssertLessThan(ReleaseVersion("0.2.2-beta.10")!, ReleaseVersion("0.2.2")!)
        XCTAssertFalse(ReleaseVersion("0.2.2")! < ReleaseVersion("0.2.2-beta.3")!)
        XCTAssertNil(ReleaseVersion("latest"))
        XCTAssertNil(ReleaseVersion(""))
    }

    func testFindsTheNewestReleaseAndItsZip() async throws {
        let client = FakeHTTPClient { _ in (200, self.release()) }
        let latest = try await UpdateChecker(repository: "o/r", client: client).latest()
        XCTAssertEqual(latest.tag, "v0.1.4")
        XCTAssertEqual(latest.download.absoluteString, "https://github.com/o/r/releases/download/v0.1.4/Murmur-v0.1.4.zip")
        XCTAssertEqual(latest.notes, "Notes")
        XCTAssertEqual(client.requests.first?.url?.absoluteString, "https://api.github.com/repos/o/r/releases/latest")
        XCTAssertTrue(UpdateChecker.isNewer(latest, than: "0.1.3"))
        XCTAssertFalse(UpdateChecker.isNewer(latest, than: "0.1.4"))
        XCTAssertFalse(UpdateChecker.isNewer(latest, than: "0.2.0"))
        XCTAssertFalse(UpdateChecker.isNewer(latest, than: "dev"), "an unversioned build is never offered one")
    }

    func testPicksTheMurmurZipAmongOtherFiles() throws {
        let assets = #"[{"name":"notes.txt","browser_download_url":"https://github.com/o/r/releases/download/v0.1.4/notes.txt"},{"name":"Murmur-v0.1.4.zip","browser_download_url":"https://github.com/o/r/releases/download/v0.1.4/m.zip"}]"#
        XCTAssertEqual(try UpdateChecker.parse(Data(release(assets: assets).utf8)).download.absoluteString,
                       "https://github.com/o/r/releases/download/v0.1.4/m.zip")
    }

    func testNothingToInstall() async {
        XCTAssertThrowsError(try UpdateChecker.parse(Data(release(assets: "[]").utf8))) {
            XCTAssertEqual($0 as? UpdateError, .noDownload("v0.1.4"))
        }
        XCTAssertThrowsError(try UpdateChecker.parse(Data(release(extra: #","prerelease":true"#).utf8))) {
            XCTAssertEqual($0 as? UpdateError, .noRelease)
        }
        do {
            _ = try await UpdateChecker(repository: "o/r", client: FakeHTTPClient { _ in (404, #"{"message":"Not Found"}"#) }).latest()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? UpdateError, .noRelease)
        }
        do {
            _ = try await UpdateChecker(repository: "not a repo").latest()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? UpdateError, .badRepository("not a repo"))
        }
    }

    func testNoRepositoryIsAnError() async {
        do {
            _ = try await UpdateChecker(repository: Config().updates.repository).latest()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? UpdateError, .badRepository(""))
        }
    }
}

final class BetaUpdatesTests: XCTestCase {
    private func item(_ tag: String, prerelease: Bool) -> String {
        #"{"tag_name":"\#(tag)","html_url":"https://github.com/o/r/releases/tag/\#(tag)","prerelease":\#(prerelease),"#
            + #""assets":[{"name":"Murmur-\#(tag).zip","browser_download_url":"https://github.com/o/r/releases/download/\#(tag)/Murmur-\#(tag).zip"}]}"#
    }

    func testBetaChannelPicksTheNewestIncludingPrereleases() async throws {
        let list = "[" + [item("v0.2.1", prerelease: false), item("v0.2.2-beta.2", prerelease: true),
                          item("v0.2.2-beta.1", prerelease: true)].joined(separator: ",") + "]"
        let client = FakeHTTPClient { request in
            XCTAssertTrue(request.url!.absoluteString.hasSuffix("/releases?per_page=15"))
            return (200, list)
        }
        let newest = try await UpdateChecker(repository: "o/r", client: client).latest(includeBetas: true)
        XCTAssertEqual(newest.tag, "v0.2.2-beta.2")
        XCTAssertTrue(UpdateChecker.isNewer(newest, than: "0.2.1"))
        XCTAssertFalse(UpdateChecker.isNewer(newest, than: "0.2.2"), "a beta never replaces the release it leads up to")
    }

    func testStableChannelNeverTakesAPrerelease() {
        XCTAssertThrowsError(try UpdateChecker.parse(Data(item("v0.2.2-beta.1", prerelease: true).utf8)))
    }

    func testOddEntriesInTheListAreSkipped() throws {
        let list = "[" + [item("v0.2.1", prerelease: false), #"{"tag_name":"v9.9.9"}"#, "42",
                          #"{"tag_name":"v9.0.0","html_url":"https://github.com/o/r","draft":true,"assets":[]}"#].joined(separator: ",") + "]"
        XCTAssertEqual(try UpdateChecker.parseNewest(Data(list.utf8)).tag, "v0.2.1")
        XCTAssertThrowsError(try UpdateChecker.parseNewest(Data("{}".utf8))) { XCTAssertEqual($0 as? UpdateError, .noRelease) }
    }
}

final class ReleaseNotesTests: XCTestCase {
    let notes = """
    # What's new in 0.2.3

    - **Meeting Notes hear FaceTime.** The call's audio now comes straight from macOS, so FaceTime
      calls are in the notes.
    - **Remove Murmur…** Settings → About takes it off your Mac.
    - **No more made-up "Thank you."** Quiet stretches no longer turn into filler.
    - A plain bullet with `code` in it

    ---

    # Installing Murmur

    - **Download** the DMG.
    """

    func testHighlightsAreTheBoldLeads() {
        XCTAssertEqual(ReleaseNotes.highlights(notes), [
            "Meeting Notes hear FaceTime",
            "Remove Murmur…",
            "No more made-up \"Thank you.\"",
            "A plain bullet with code in it",
        ])
        XCTAssertEqual(ReleaseNotes.highlights(notes, limit: 2).count, 2)
    }

    func testNoWhatsNewMeansNoHighlights() {
        XCTAssertEqual(ReleaseNotes.highlights("# Installing Murmur\n\n- **Download** the DMG.\n"), [])
        XCTAssertEqual(ReleaseNotes.highlights(""), [])
        // A curly apostrophe in the heading counts too.
        XCTAssertEqual(ReleaseNotes.highlights("## What\u{2019}s New\n- **One.** Two."), ["One"])
    }

    func testReleaseInfoCarriesThem() throws {
        let json = """
        {"tag_name":"v0.2.3","html_url":"https://github.com/o/r/releases/tag/v0.2.3","body":"# What's new in 0.2.3\\n\\n- **Copy Summary.** One click.\\n",
         "draft":false,"prerelease":false,
         "assets":[{"name":"Murmur-v0.2.3.zip","browser_download_url":"https://github.com/o/r/releases/download/v0.2.3/Murmur-v0.2.3.zip"}]}
        """
        let release = try UpdateChecker.parse(Data(json.utf8))
        XCTAssertEqual(release.highlights, ["Copy Summary"])
    }
}
