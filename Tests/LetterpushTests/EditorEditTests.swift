import XCTest
@testable import Letterpush

final class HeadingEditTests: XCTestCase {
    func testLevelOfLine() {
        XCTAssertEqual(HeadingEdit.level(ofLine: "本文").level, 0)
        XCTAssertEqual(HeadingEdit.level(ofLine: "## 見出し\n").level, 2)
        XCTAssertEqual(HeadingEdit.level(ofLine: "## 見出し\n").markerLength, 3)
        XCTAssertEqual(HeadingEdit.level(ofLine: "###\n").markerLength, 3)
        XCTAssertEqual(HeadingEdit.level(ofLine: "#hashtag").level, 0)
        XCTAssertEqual(HeadingEdit.level(ofLine: "####### seven").level, 0)
    }

    func testTapCycle() {
        XCTAssertEqual([0, 1, 2, 3, 4, 5, 6].map(HeadingEdit.nextLevel(after:)), [2, 2, 3, 4, 0, 0, 0])
    }

    func testAddsMarkerAndKeepsCursorInText() {
        let text = "一行目\n見出しにする\n三行目"
        let change = HeadingEdit.change(in: text, selection: NSRange(location: 6, length: 0), toLevel: 2)
        XCTAssertEqual(change.range, NSRange(location: 4, length: 0))
        XCTAssertEqual(change.replacement, "## ")
        XCTAssertEqual(change.selection, NSRange(location: 9, length: 0))
    }

    func testChangesLevel() {
        let text = "## 見出し"
        let change = HeadingEdit.change(in: text, selection: NSRange(location: 5, length: 0), toLevel: 4)
        XCTAssertEqual(change.range, NSRange(location: 0, length: 3))
        XCTAssertEqual(change.replacement, "#### ")
        XCTAssertEqual(change.selection, NSRange(location: 7, length: 0))
    }

    func testRemovesMarker() {
        let text = "前\n### 見出し"
        let change = HeadingEdit.change(in: text, selection: NSRange(location: 3, length: 0), toLevel: 0)
        XCTAssertEqual(change.range, NSRange(location: 2, length: 4))
        XCTAssertEqual(change.replacement, "")
        // The cursor was inside the marker: it goes to the start of the text
        XCTAssertEqual(change.selection, NSRange(location: 2, length: 0))
        XCTAssertEqual(HeadingEdit.currentLevel(in: text, at: 8), 3)
    }
}

final class ShortcodeTests: XCTestCase {
    func testParsesNamedAndPositionalParameters() {
        let bookmark = ShortcodeCatalog.parse(name: "bookmark", template: """
        <a href="{{ .Get "url" }}">{{ .Get "title" }}</a>{{ with .Get "thumbnail" }}{{ . }}{{ end }}{{ .Get "url" }}
        """)
        XCTAssertEqual(bookmark.parameters, .named(["url", "title", "thumbnail"]))
        XCTAssertFalse(bookmark.hasInner)
        let user = ShortcodeCatalog.parse(name: "twitter_user", template: #"<a href="https://twitter.com/{{ .Get 0}}">@{{ .Get 0 }}</a>"#)
        XCTAssertEqual(user.parameters, .positional(1))
        let gallery = ShortcodeCatalog.parse(name: "gallery", template: #"<figure>{{ .Inner }}{{ with .Get "caption" }}{{ . }}{{ end }}</figure>"#)
        XCTAssertTrue(gallery.hasInner)
    }

    func testSnippets() {
        let x = Shortcode(name: "x", parameters: .named(["user", "id"]), hasInner: false)
        XCTAssertEqual(x.snippet().text, #"{{< x user="" id="" >}}"#)
        XCTAssertEqual(x.snippet().cursor, 12)
        let embed = Shortcode(name: "web-embed", parameters: .named(["url"]), hasInner: false)
        let withURL = embed.snippet(selection: "https://example.com")
        XCTAssertEqual(withURL.text, #"{{< web-embed url="https://example.com" >}}"#)
        XCTAssertEqual(withURL.cursor, (withURL.text as NSString).length)
        let youtube = Shortcode(name: "youtube", parameters: .positional(1), hasInner: false)
        XCTAssertEqual(youtube.snippet().text, "{{< youtube  >}}")
        XCTAssertEqual(youtube.snippet().cursor, 12)
        let details = Shortcode(name: "details", parameters: .named(["summary"]), hasInner: true)
        let wrapped = details.snippet(selection: "中身")
        XCTAssertEqual(wrapped.text, #"{{< details summary="" >}}中身{{< /details >}}"#)
        XCTAssertEqual(wrapped.cursor, 21)
    }

    func testCatalogPrefersSiteShortcodes() {
        let files: [String: String] = [
            "site/layouts/shortcodes/web-embed.html": #"{{ $url := .Get "url" }}"#,
            "site/layouts/shortcodes/x.html": #"{{ .Get "id" }}"#,
            "site/layouts/shortcodes/x.amp.html": "",
            "site/layouts/partials/head.html": "",
            "site/themes/T/layouts/shortcodes/collapse.html": #"{{ .Get "summary" }}{{ .Inner }}"#,
            "site/content/post/a/index.md": "",
        ]
        let catalog = ShortcodeCatalog.available(paths: Array(files.keys), siteRoot: "site") { files[$0].map { Data($0.utf8) } }
        let names = catalog.map(\.name)
        XCTAssertEqual(Array(names.prefix(3)), ["collapse", "web-embed", "x"])
        XCTAssertEqual(catalog.first { $0.name == "x" }?.parameters, .named(["id"]))
        XCTAssertEqual(names.filter { $0 == "x" }.count, 1)
        XCTAssertTrue(names.contains("youtube"))
    }
}
