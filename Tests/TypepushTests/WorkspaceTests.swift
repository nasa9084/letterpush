import XCTest
@testable import Typepush

/// The workspace without the network: "server" commits are made directly in the local repository and
/// pointed to by refs/remotes/origin/main.
final class WorkspaceTests: XCTestCase {
    private var directory: URL!
    private var workspace: BlogWorkspace!
    private let author = LocalRepository.Author(name: "Test", email: "test@example.invalid")
    private let post = "site/content/post/2026/hello/index.md"

    private var profile: SiteProfile {
        var profile = SiteProfile.default
        profile.siteRoot = "site"
        profile.postPath = "content/post/{year}/{slug}/index.md"
        profile.template = "---\ntitle: {{title}}\ndate: {{date}}\ndraft: true\ntags:\n  - untagged\ncover:\n  image: images/\n  relative: true\nslug: {{slug}}\n---\n\n"
        profile.coverKey = "cover.image"
        profile.coverExtras = ["cover.relative": "true"]
        profile.placeholderTag = "untagged"
        return profile
    }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        workspace = try BlogWorkspace(directory: directory, profile: profile, branch: "main", author: author)
        // The server's first commit, fetched and integrated
        let root = try serverCommit(parent: nil, [post: "---\ntitle: Hello\ndate: 2026-01-01T00:00:00+09:00\ntags:\n  - a\n---\nbody\n",
                                                 "site/hugo.toml": "title = 'x'\n"])
        XCTAssertEqual(try workspace.integrate(remoteTip: root), .fastForwarded)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    @discardableResult
    private func serverCommit(parent: ObjectID?, _ files: [String: String?]) throws -> ObjectID {
        let changes = files.mapValues { $0.map { LocalRepository.Change.write(Data($0.utf8)) } ?? .delete }
        let commit = try workspace.local.commit(parent: parent, changes: changes, message: "server", author: author)
        try workspace.local.setReference(workspace.remoteRef, to: commit)
        return commit
    }

    private func text(_ path: String) -> String? {
        workspace.read(path).map { String(decoding: $0, as: UTF8.self) }
    }

    func testEditCommitAndUnpushed() throws {
        try workspace.saveBody("new body\n", of: post)
        XCTAssertEqual(workspace.uncommittedChanges(), [post: .modified])
        XCTAssertTrue(text(post)!.hasSuffix("---\nnew body\n"))
        try workspace.commit(paths: [post], message: "Update hello")
        XCTAssertTrue(workspace.uncommittedChanges().isEmpty)
        XCTAssertEqual(try workspace.unpushedCommits().count, 1)
        XCTAssertEqual(try workspace.postsWithUnpushedCommits(), [post])
    }

    func testWritingTheSameContentsIsNoChange() throws {
        let original = workspace.read(post)!
        try workspace.write(post, Data("x".utf8))
        try workspace.write(post, original)
        XCTAssertTrue(workspace.uncommittedChanges().isEmpty)
    }

    func testRebaseOnServerChangesToOtherFiles() throws {
        try workspace.saveBody("mine\n", of: post)
        try workspace.commit(paths: [post], message: "Mine")
        try serverCommit(parent: workspace.remoteHead, ["site/hugo.toml": "title = 'renovated'\n"])
        XCTAssertEqual(try workspace.integrate(remoteTip: workspace.remoteHead), .rebased(commits: 1))
        XCTAssertEqual(text("site/hugo.toml"), "title = 'renovated'\n")
        XCTAssertTrue(text(post)!.hasSuffix("mine\n"))
        XCTAssertEqual(try workspace.unpushedCommits().count, 1)
        let info = try workspace.local.commitInfo(workspace.head!)
        XCTAssertEqual(info.message, "Mine")
        XCTAssertEqual(info.parents, [workspace.remoteHead!])
    }

    func testCommittedConflictAndResolutions() throws {
        try workspace.saveBody("mine\n", of: post)
        try workspace.commit(paths: [post], message: "Mine")
        let mine = workspace.head!
        let server = try serverCommit(parent: workspace.remoteHead, [post: "---\ntitle: Theirs\n---\ntheirs\n"])
        XCTAssertEqual(try workspace.integrate(remoteTip: server), .conflicts([.init(path: post, kind: .committed)]))
        XCTAssertEqual(workspace.head, mine, "nothing changes on conflict")

        XCTAssertEqual(try workspace.integrate(remoteTip: server, resolutions: [post: .mine]), .rebased(commits: 1))
        XCTAssertTrue(text(post)!.hasSuffix("mine\n"))

        // Start over and take the server's version: the local commit becomes empty and is dropped
        try workspace.local.setReference(workspace.localRef, to: mine)
        XCTAssertEqual(try workspace.integrate(remoteTip: server, resolutions: [post: .theirs]), .rebased(commits: 0))
        XCTAssertEqual(workspace.head, server)
    }

    func testUncommittedConflictOnFastForward() throws {
        try workspace.saveBody("draft edit\n", of: post)
        let server = try serverCommit(parent: workspace.remoteHead, [post: "---\ntitle: Changed\n---\nserver\n"])
        XCTAssertEqual(try workspace.integrate(remoteTip: server), .conflicts([.init(path: post, kind: .uncommitted)]))
        XCTAssertEqual(try workspace.integrate(remoteTip: server, resolutions: [post: .mine]), .fastForwarded)
        XCTAssertTrue(text(post)!.hasSuffix("draft edit\n"))
        XCTAssertEqual(workspace.changes.entries[post]?.base, workspace.committedBlob(post), "the edit now builds on the server's version")
    }

    func testUncommittedEditSurvivesUnrelatedFastForward() throws {
        try workspace.saveBody("draft edit\n", of: post)
        let server = try serverCommit(parent: workspace.remoteHead, ["site/other.md": "x"])
        XCTAssertEqual(try workspace.integrate(remoteTip: server), .fastForwarded)
        XCTAssertEqual(workspace.uncommittedChanges(), [post: .modified])
        XCTAssertEqual(text("site/other.md"), "x")
    }

    func testCreatePostTagsCoverAndImages() throws {
        let date = PostDate.parse("2026-12-07T01:58:00+09:00")!
        let path = try workspace.createPost(title: "Typepush を作った", slug: "typepush", date: date)
        XCTAssertEqual(path, "site/content/post/2026/typepush/index.md")
        XCTAssertThrowsError(try workspace.createPost(title: "x", slug: "typepush", date: date))
        XCTAssertThrowsError(try workspace.createPost(title: "x", slug: "Bad Slug", date: date))

        var post = try XCTUnwrap(workspace.post(at: path))
        XCTAssertEqual(post.title, "Typepush を作った")
        XCTAssertTrue(post.isDraft)
        XCTAssertEqual(post.tags, ["untagged"])
        XCTAssertEqual(workspace.coverState(ofPost: path), .unset)

        try workspace.setTags(["untagged", "iOS"], of: path)
        XCTAssertEqual(workspace.post(at: path)?.tags, ["iOS"])

        let name = try workspace.uniqueImageBaseName("eyecatch", extension: "jpg", inPost: path)
        XCTAssertEqual(name, "eyecatch")
        let reference = try workspace.addImage(Data([1, 2, 3]), fileName: "\(name).jpg", toPost: path)
        XCTAssertEqual(reference, "images/eyecatch.jpg")
        XCTAssertEqual(try workspace.uniqueImageBaseName("eyecatch", extension: "jpg", inPost: path), "eyecatch-2")
        XCTAssertThrowsError(try workspace.addImage(Data([4]), fileName: "eyecatch.jpg", toPost: path))
        try workspace.setCover(reference, ofPost: path)
        XCTAssertEqual(workspace.coverState(ofPost: path), .set("images/eyecatch.jpg"))
        try workspace.setCover(nil, ofPost: path)
        XCTAssertEqual(workspace.coverState(ofPost: path), .unset)
        XCTAssertEqual(try workspace.imageNames(ofPost: path), ["eyecatch.jpg"])

        post = try XCTUnwrap(workspace.post(at: path))
        XCTAssertEqual(try workspace.postsWithUncommittedChanges(), [path])
        XCTAssertEqual(try workspace.uncommittedChangesByPost()[path]?.count, 2)
        XCTAssertTrue(try workspace.posts().contains { $0.path == path })
    }

    func testCoverSettingsOnlyWhileSet() throws {
        let date = PostDate.parse("2026-12-07T01:58:00+09:00")!
        let path = try workspace.createPost(title: "New", slug: "new", date: date)
        let without = try XCTUnwrap(text(path))
        XCTAssertFalse(without.contains("cover"))
        XCTAssertTrue(without.contains("tags:\n  - untagged\nslug: new\n---\n"))

        try workspace.setCover("images/a.png", ofPost: path)
        XCTAssertTrue(text(path)!.contains("  - untagged\ncover:\n  image: images/a.png\n  relative: true\nslug: new\n---\n"))
        try workspace.setCover(nil, ofPost: path)
        XCTAssertEqual(text(path), without)
    }

    func testTemplateDefaultCoverIsKept() throws {
        workspace.profile.template = "---\ntitle: {{title}}\ncover:\n  image: /images/default.png\n---\n"
        let path = try workspace.createPost(title: "New", slug: "new", date: Date())
        try workspace.setCover("images/a.png", ofPost: path)
        try workspace.setCover(nil, ofPost: path)
        XCTAssertEqual(try workspace.frontMatter(of: path).string("cover.image"), "/images/default.png")
    }

    func testRemovingCoverKeepsOtherParams() throws {
        var profile = SiteProfile.default
        profile.coverKey = "params.cover"
        var fm = try FrontMatter(parsing: "---\nparams:\n  cover: images/a.png\n  math: true\n---\n")
        profile.removeCover(from: &fm)
        XCTAssertEqual(fm.text, "---\nparams:\n  math: true\n---\n")
    }

    func testCoverAddedWithExtras() throws {
        try workspace.setCover("images/a.png", ofPost: post)
        let fm = try workspace.frontMatter(of: post)
        XCTAssertEqual(fm.string("cover.image"), "images/a.png")
        XCTAssertEqual(fm.string("cover.relative"), "true")
        XCTAssertEqual(workspace.coverState(ofPost: post), .missing("images/a.png"))
    }

    func testPushHooks() throws {
        let now = PostDate.parse("2026-12-07T02:29:00+09:00")!
        let hooks = PushHooks()
        let path = try workspace.createPost(title: "New", slug: "new", date: PostDate.parse("2026-12-01T10:00:00+09:00")!)

        // A new draft: both hooks apply
        var actions = workspace.plannedHookActions(posts: [path], hooks: hooks, now: now)
        XCTAssertEqual(actions, [PushHookAction(path: path, title: "New", removesDraft: true, newDate: now)])
        try workspace.applyHookActions(actions)
        let fm = try workspace.frontMatter(of: path)
        XCTAssertNil(fm.bool("draft"))
        XCTAssertEqual(fm.string("date"), PostDate.format(now))

        // Already published on the server: editing it changes nothing
        XCTAssertTrue(workspace.isPublishedOnServer(post))
        try workspace.saveBody("edited\n", of: post)
        XCTAssertEqual(workspace.plannedHookActions(posts: [post], hooks: hooks, now: now), [])

        // Draft kept when the hook is off; no date change while it stays a draft
        let draft = try workspace.createPost(title: "Draft", slug: "draft", date: now)
        actions = workspace.plannedHookActions(posts: [draft], hooks: PushHooks(removeDraft: false, setPublishDate: true), now: now)
        XCTAssertEqual(actions, [])
    }
}
