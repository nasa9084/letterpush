import XCTest
@testable import Letterpush

final class FrontMatterTests: XCTestCase {
    private let sample = """
    ---
    title: 'Sapporo.sre #1を開催&LT登壇しました'
    author: nasa9084
    date: 2026-12-04T19:45:00+09:00
    draft: true
    tags:
      - Event
      - SRE
    cover:
      image: images/sapporo_sre_1_logo.png
      relative: true
    # keep this comment
    slug: sapporo-sre-1
    ---

    本文です。
    ---
    区切りではない行
    """

    func testRead() throws {
        let fm = try FrontMatter(parsing: sample)
        XCTAssertEqual(fm.string("title"), "Sapporo.sre #1を開催&LT登壇しました")
        XCTAssertEqual(fm.string("date"), "2026-12-04T19:45:00+09:00")
        XCTAssertEqual(fm.bool("draft"), true)
        XCTAssertEqual(fm.list("tags"), ["Event", "SRE"])
        XCTAssertEqual(fm.string("cover.image"), "images/sapporo_sre_1_logo.png")
        XCTAssertEqual(fm.string("cover.relative"), "true")
        XCTAssertEqual(fm.string("slug"), "sapporo-sre-1")
        XCTAssertNil(fm.string("missing"))
        XCTAssertEqual(fm.topLevelKeys, ["title", "author", "date", "draft", "tags", "cover", "slug"])
        XCTAssertTrue(fm.body.hasPrefix("\n本文です。"))
    }

    func testRoundTripUnchanged() throws {
        XCTAssertEqual(try FrontMatter(parsing: sample).text, sample)
    }

    func testCRLFRoundTrip() throws {
        let crlf = sample.replacingOccurrences(of: "\n", with: "\r\n")
        let fm = try FrontMatter(parsing: crlf)
        XCTAssertEqual(fm.string("slug"), "sapporo-sre-1")
        XCTAssertEqual(fm.text, crlf)
    }

    func testEditsTouchOnlyTheirLines() throws {
        var fm = try FrontMatter(parsing: sample)
        fm.setString("title", "Letterpush を作った")
        fm.remove("draft")
        fm.setRaw("date", raw: "2026-12-07T02:29:00+09:00")
        fm.setString("cover.image", "images/eyecatch.jpg")
        fm.setList("tags", ["iOS", "Swift"])
        XCTAssertEqual(fm.text, """
        ---
        title: 'Letterpush を作った'
        author: nasa9084
        date: 2026-12-07T02:29:00+09:00
        tags:
          - iOS
          - Swift
        cover:
          image: images/eyecatch.jpg
          relative: true
        # keep this comment
        slug: sapporo-sre-1
        ---

        本文です。
        ---
        区切りではない行
        """)
    }

    func testPlainStaysPlainWhenSafe() throws {
        var fm = try FrontMatter(parsing: "---\ntitle: Hello\n---\n")
        fm.setString("title", "Goodbye")
        XCTAssertEqual(fm.string("title"), "Goodbye")
        XCTAssertEqual(fm.text, "---\ntitle: Goodbye\n---\n")
        fm.setString("title", "a: b")
        XCTAssertEqual(fm.text, "---\ntitle: 'a: b'\n---\n")
        XCTAssertEqual(fm.string("title"), "a: b")
    }

    func testDoubleQuotedKeepsStyle() throws {
        var fm = try FrontMatter(parsing: "---\ntitle: \"Say \\\"hi\\\"\"\n---\n")
        XCTAssertEqual(fm.string("title"), "Say \"hi\"")
        fm.setString("title", "It's")
        XCTAssertEqual(fm.text, "---\ntitle: \"It's\"\n---\n")
    }

    func testSingleQuoteEscaping() throws {
        var fm = try FrontMatter(parsing: "---\ntitle: 'It''s'\n---\n")
        XCTAssertEqual(fm.string("title"), "It's")
        fm.setString("title", "Don't")
        XCTAssertEqual(fm.text, "---\ntitle: 'Don''t'\n---\n")
    }

    func testFlowList() throws {
        var fm = try FrontMatter(parsing: "---\ntags: [a, 'b, c', d]\ndraft: false\n---\nbody")
        XCTAssertEqual(fm.list("tags"), ["a", "b, c", "d"])
        fm.setList("tags", ["x", "y: z"])
        XCTAssertEqual(fm.text, "---\ntags: [x, 'y: z']\ndraft: false\n---\nbody")
    }

    func testZeroIndentBlockList() throws {
        var fm = try FrontMatter(parsing: "---\ntags:\n- a\n- b\ntitle: t\n---\n")
        XCTAssertEqual(fm.list("tags"), ["a", "b"])
        fm.setList("tags", ["c"])
        XCTAssertEqual(fm.text, "---\ntags:\n- c\ntitle: t\n---\n")
    }

    func testAddMissingKeys() throws {
        var fm = try FrontMatter(parsing: "---\ntitle: t\n---\n")
        fm.setRaw("draft", raw: "true")
        fm.setString("cover.image", "images/eyecatch.jpg")
        fm.setList("tags", ["one"])
        XCTAssertEqual(fm.text, "---\ntitle: t\ndraft: true\ncover:\n  image: images/eyecatch.jpg\ntags:\n  - one\n---\n")
    }

    func testAddChildToExistingParent() throws {
        var fm = try FrontMatter(parsing: "---\ncover:\n    relative: true\n---\n")
        fm.setString("cover.image", "images/a.png")
        XCTAssertEqual(fm.text, "---\ncover:\n    image: images/a.png\n    relative: true\n---\n")
    }

    func testMissingAndUnterminated() {
        XCTAssertThrowsError(try FrontMatter(parsing: "# no front matter")) { XCTAssertEqual($0 as? FrontMatter.ParseError, .missing) }
        XCTAssertThrowsError(try FrontMatter(parsing: "---\ntitle: t\n")) { XCTAssertEqual($0 as? FrontMatter.ParseError, .unterminated) }
    }

    func testNeedsQuotes() {
        XCTAssertFalse(YAMLScalar.needsQuotes("golang"))
        XCTAssertFalse(YAMLScalar.needsQuotes("梅仕事"))
        XCTAssertTrue(YAMLScalar.needsQuotes("true"))
        XCTAssertTrue(YAMLScalar.needsQuotes("2026"))
        XCTAssertTrue(YAMLScalar.needsQuotes("#tag"))
        XCTAssertTrue(YAMLScalar.needsQuotes(""))
    }
}

final class LineDiffTests: XCTestCase {
    func testCounts() {
        let diff = LineDiff(old: "a\nb\nc", new: "a\nB\nc\nd")
        XCTAssertEqual(diff.added, 2)
        XCTAssertEqual(diff.removed, 1)
        XCTAssertEqual(diff.lines, [.same("a"), .removed("b"), .added("B"), .same("c"), .added("d")])
        XCTAssertEqual(LineDiff(old: "", new: "x").lines, [.added("x")])
    }
}
