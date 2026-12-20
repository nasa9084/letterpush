import XCTest
@testable import Letterpush

/// The saved list of connected sites, and moving the one site of older versions into it.
final class RepositoryListTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func config(_ repo: String) -> RepositoryConfig {
        RepositoryConfig(id: UUID(), remoteURL: URL(string: "https://github.com/me/\(repo)")!, branch: "main",
                         author: .init(name: "Me", email: "me@example.invalid"), profile: .default,
                         hooks: PushHooks(), images: ImageProcessor.Settings())
    }

    private var listURL: URL { directory.appendingPathComponent("repositories.json") }
    private var legacyURL: URL { directory.appendingPathComponent("repository.json") }

    func testNothingSaved() {
        let list = RepositoryList.load(from: listURL, legacyURL: legacyURL)
        XCTAssertTrue(list.repositories.isEmpty)
        XCTAssertNil(list.current)
    }

    func testMovesTheOneRepositoryOfOlderVersions() throws {
        let old = config("blog")
        try JSONEncoder().encode(old).write(to: legacyURL)
        let list = RepositoryList.load(from: listURL, legacyURL: legacyURL)
        XCTAssertEqual(list.repositories, [old])
        XCTAssertEqual(list.current, old)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))
        XCTAssertEqual(RepositoryList.load(from: listURL, legacyURL: legacyURL), list)
    }

    func testSaveAndLoad() throws {
        var list = RepositoryList()
        let a = config("a"), b = config("b")
        list.upsert(a)
        list.upsert(b)
        list.currentID = b.id
        try list.save(to: listURL)
        let loaded = RepositoryList.load(from: listURL, legacyURL: legacyURL)
        XCTAssertEqual(loaded.repositories.map(\.id), [a.id, b.id])
        XCTAssertEqual(loaded.current?.id, b.id)
    }

    func testUpsertReplacesTheSameSite() {
        var list = RepositoryList()
        var a = config("a")
        list.upsert(a)
        a.branch = "trunk"
        list.upsert(a)
        XCTAssertEqual(list.repositories.count, 1)
        XCTAssertEqual(list.current?.branch, "trunk")
    }

    func testRemovingTheOpenSiteOpensAnother() {
        let a = config("a"), b = config("b"), c = config("c")
        var list = RepositoryList(repositories: [a, b, c], currentID: b.id)
        list.remove(b.id)
        XCTAssertEqual(list.current?.id, a.id)
        list.remove(c.id)
        XCTAssertEqual(list.current?.id, a.id)
        list.remove(a.id)
        XCTAssertNil(list.current)
        XCTAssertNil(list.currentID)
    }

    func testCurrentFallsBackToTheFirst() {
        let a = config("a")
        let list = RepositoryList(repositories: [a], currentID: UUID())
        XCTAssertEqual(list.current?.id, a.id)
    }
}
