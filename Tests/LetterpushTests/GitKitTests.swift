import XCTest
@testable import Letterpush

final class PktLineTests: XCTestCase {
    func testEncode() {
        XCTAssertEqual(String(decoding: PktLine.encode("want abc\n"), as: UTF8.self), "000dwant abc\n")
    }

    func testParseSpecialPackets() throws {
        let data = Data("0000000100020008abc\n".utf8)
        XCTAssertEqual(try PktLine.parse(data), [.flush, .delimiter, .responseEnd, .data(Data("abc\n".utf8))])
        XCTAssertEqual(try PktLine.parse(data).last?.text, "abc")
    }

    func testErrorLine() {
        XCTAssertThrowsError(try PktLine.parse(PktLine.encode("ERR access denied\n"))) { error in
            guard case let GitError.remote(message) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(message, "access denied")
        }
    }

    func testTruncated() {
        XCTAssertThrowsError(try PktLine.parse(Data("0010abc".utf8)))
    }

    func testSideBand() throws {
        var payload = Data([1]); payload.append(Data("PACK".utf8))
        var progress = Data([2]); progress.append(Data("Counting objects\n".utf8))
        let sideBand = try SideBand([.data(progress), .data(payload), .flush])
        XCTAssertEqual(sideBand.data, Data("PACK".utf8))
        XCTAssertEqual(sideBand.progress, ["Counting objects"])
    }
}

/// Fetches real public repositories over the network (no token), then commits and builds a push pack locally.
/// Nothing is pushed.
final class FetchAndCommitTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The blog repository has ~590 MB of images; the filtered fetch must leave the large ones on the server,
    /// and a commit on top must still work and push only the new objects.
    func testFilteredFetchCommitAndPushPack() async throws {
        let local = try LocalRepository(path: directory)
        let client = SmartHTTPClient(remote: URL(string: "https://github.com/nasa9084/blog.web-apps.tech")!, token: nil)
        var lines: [String] = []
        let sync = RemoteSync(local: local, client: client) { lines.append($0) }

        let fetched = try await sync.fetch(branches: ["main"])
        let tip = try XCTUnwrap(fetched.tips["main"])
        XCTAssertEqual(fetched.refs.defaultBranch, "main")
        print("EXP fetch:", lines)
        XCTAssertEqual(local.referenceTarget("refs/remotes/origin/main"), tip)

        let files = try local.files(commit: tip).values.filter { !$0.isSubmodule }
        let missing = files.filter { !local.hasObject($0.blob) }.count
        print("EXP files=\(files.count) missing=\(missing)")
        XCTAssertGreaterThan(files.count, 500)
        XCTAssertGreaterThan(missing, 300, "large images should not be downloaded")
        XCTAssertNotNil(local.blobData(try XCTUnwrap(files.first { $0.path.hasSuffix("index.md") }).blob), "Markdown is on the device")

        // The site profile is worked out from the repository itself
        let byPath = try local.files(commit: tip)
        let detected = ProfileDetector.detect(paths: Array(byPath.keys)) { byPath[$0].flatMap { local.blobData($0.blob) } }
        print("EXP profile:", detected.profile, detected.guesses)
        XCTAssertEqual(detected.guesses, [])
        XCTAssertEqual(detected.profile.siteRoot, "blog.web-apps.tech")
        XCTAssertEqual(detected.profile.postPath, "content/post/{year}/{slug}/index.md")
        XCTAssertEqual(detected.profile.coverKey, "cover.image")

        let commit = try local.commit(
            parent: tip,
            changes: [
                "blog.web-apps.tech/content/post/2026/test/index.md": .write(Data("---\ntitle: test\n---\n".utf8)),
                "blog.web-apps.tech/content/post/2026/test/images/a.jpg": .write(Data(repeating: 7, count: 300_000)),
            ],
            message: "Test", author: .init(name: "Test", email: "test@example.invalid"))
        XCTAssertTrue(local.hasObject(commit))

        let (pack, objectCount) = try local.packForPush(tip: commit, hiding: [tip])
        print("EXP push pack objects=\(objectCount) bytes=\(pack.count)")
        // commit + 7 trees on the path + 2 blobs
        XCTAssertEqual(objectCount, 10)
        XCTAssertTrue(pack.starts(with: "PACK".utf8))

        // A second fetch has nothing new
        lines.removeAll()
        _ = try await sync.fetch(branches: ["main"])
        XCTAssertEqual(lines.first?.hasPrefix("Already up to date"), true)
    }

    func testReopenRepository() async throws {
        do {
            let local = try LocalRepository(path: directory)
            let client = SmartHTTPClient(remote: URL(string: "https://github.com/nasa9084/letterpush")!, token: nil)
            _ = try await RemoteSync(local: local, client: client).fetch(branches: ["main"])
        }
        let reopened = try LocalRepository(path: directory)
        let tip = try XCTUnwrap(reopened.referenceTarget("refs/remotes/origin/main"))
        XCTAssertTrue(reopened.hasObject(tip))
    }
}
