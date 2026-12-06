import XCTest
@testable import Letterpush

final class ProfileDetectorTests: XCTestCase {
    /// The layout of a Hugo blog in a subdirectory, with year folders and page bundles
    private let files: [String: String] = [
        "README.md": "readme",
        "blog/config.yml": "baseURL: x",
        "blog/themes/PaperMod/config.yml": "theme",
        "blog/archetypes/post/index.md": """
        ---
        title: {{ replace .Name "-" " " | title }}
        author: someone
        date: {{ .Date }}
        draft: true
        tags:
          - untagged
        cover:
          image: images/
          relative: true
        slug: {{ .Name }}
        ---
        """,
        "blog/content/post/2025/first/index.md": "---\ntitle: First\ncover:\n  image: images/a.png\n  relative: true\n---\n",
        "blog/content/post/2026/second/index.md": "---\ntitle: Second\ncover:\n  image: images/b.png\n  relative: true\n---\n",
        "blog/content/post/2026/second/images/b.png": "png",
        "blog/content/about/index.md": "---\ntitle: About\n---\n",
    ]

    func testHugoBlog() throws {
        let result = ProfileDetector.detect(paths: Array(files.keys)) { files[$0].map { Data($0.utf8) } }
        let profile = result.profile
        XCTAssertEqual(result.guesses, [])
        XCTAssertEqual(profile.siteRoot, "blog")
        XCTAssertEqual(profile.postPath, "content/post/{year}/{slug}/index.md")
        XCTAssertEqual(profile.coverKey, "cover.image")
        XCTAssertEqual(profile.coverExtras, ["cover.relative": "true"])
        XCTAssertEqual(profile.placeholderTag, "untagged")
        XCTAssertEqual(profile.coverPlaceholder, "images/")
        XCTAssertEqual(profile.template, """
        ---
        title: {{title}}
        author: someone
        date: {{date}}
        draft: true
        tags:
          - untagged
        cover:
          image: images/
          relative: true
        slug: {{slug}}
        ---

        """)
        let rendered = profile.renderTemplate(title: "Hello: world", slug: "hello", date: PostDate.parse("2026-12-07T01:58:00+09:00")!)
        let fm = try FrontMatter(parsing: rendered)
        XCTAssertEqual(fm.string("title"), "Hello: world")
        XCTAssertEqual(fm.string("slug"), "hello")
        XCTAssertNotNil(PostDate.parse(fm.string("date")!))

        XCTAssertEqual(profile.matchPost("blog/content/post/2026/second/index.md")?.slug, "second")
        XCTAssertEqual(profile.matchPost("blog/content/post/2026/second/index.md")?.year, 2026)
        XCTAssertNil(profile.matchPost("blog/content/about/index.md"))
        XCTAssertNil(profile.matchPost("blog/content/post/2026/second/images/b.png"))
        XCTAssertEqual(profile.postFilePath(slug: "third", year: 2027), "blog/content/post/2027/third/index.md")
    }

    func testEmptyRepositoryFallsBack() {
        let result = ProfileDetector.detect(paths: ["README.md"]) { _ in nil }
        XCTAssertEqual(result.profile.siteRoot, "")
        XCTAssertEqual(Set(result.guesses), ["siteRoot", "postPath", "template"])
        XCTAssertEqual(result.profile.postFilePath(slug: "a", year: 2026), "content/posts/a/index.md")
    }

    func testSlugAndImageNames() {
        XCTAssertTrue(SiteProfile.isValidSlug("sapporo-sre-1"))
        XCTAssertFalse(SiteProfile.isValidSlug("Sapporo"))
        XCTAssertFalse(SiteProfile.isValidSlug("-a"))
        XCTAssertFalse(SiteProfile.isValidSlug("日本語"))
        XCTAssertTrue(ImageNaming.isValidBaseName("eyecatch_2-B"))
        XCTAssertFalse(ImageNaming.isValidBaseName("a b"))
        XCTAssertFalse(ImageNaming.isValidBaseName("a.jpg"))
        XCTAssertEqual(ImageNaming.unique(base: "a", extension: "jpg", existing: ["a.jpg", "a-2.jpg"]), "a-3")
    }
}
