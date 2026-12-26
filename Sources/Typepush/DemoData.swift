#if DEBUG
import Foundation
import UIKit

/// A made-up blog for the App Store screenshots. Used only when a Debug build is launched with `-TypepushDemoData`
/// (the screenshot UI test does this); never compiled into a Release build.
/// It replaces the connected repository with a local one (the remote URL is a reserved example domain, so nothing
/// is ever fetched or pushed), so it is meant for a simulator only.
@MainActor
enum DemoData {
    static let argument = "-TypepushDemoData"

    static var isActive: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    /// The screenshots are taken in Japanese and in English (`-AppleLanguages (en)`); the blog is written in that language
    private static var english: Bool { Locale.preferredLanguages.first?.hasPrefix("en") ?? false }

    /// The post the screenshots open in the editor
    static var draftTitle: String { english ? "Blogging from my iPhone" : "iPhone だけでブログを書く" }

    static func install() {
        guard isActive else { return }
        do {
            try build()
        } catch {
            fatalError("Demo data: \(error)")
        }
    }

    private static func build() throws {
        let id = UUID(uuidString: "6C657474-6572-7075-7368-64656D6F0001")!
        let directory = AppModel.directory(for: id)
        try? FileManager.default.removeItem(at: directory)

        var profile = SiteProfile.default
        profile.siteRoot = ""
        profile.postPath = "content/posts/{year}/{slug}/index.md"
        profile.template = "---\ntitle: {{title}}\ndate: {{date}}\ndraft: true\ntags:\n  - untagged\ncover:\n  image: images/\n  relative: true\n---\n\n"
        profile.coverKey = "cover.image"
        profile.coverExtras = ["cover.relative": "true"]
        profile.placeholderTag = "untagged"
        let author = LocalRepository.Author(name: "Typepush", email: "typepush@example.com")
        let config = RepositoryConfig(id: id, remoteURL: URL(string: "https://git.example.com/me/blog")!, branch: "main",
                                      author: author, profile: profile, hooks: PushHooks(), images: ImageProcessor.Settings())

        let workspace = try BlogWorkspace(directory: directory, profile: profile, branch: "main", author: author)
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        func daysAgo(_ days: Int, hour: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: 12, second: 0, of: calendar.date(byAdding: .day, value: -days, to: now)!)!
        }

        // The server's history: published posts
        let posts: [(slug: String, title: String, days: Int, tags: [String], body: String)] = english ? [
            ("first-sourdough", "My first sourdough", 3, ["Cooking", "Bread"],
             "On the third day, the starter in the jar finally began to rise.\n\n## What I used\n\n- Whole wheat flour\n- Water\n- Patience\n"),
            ("winter-cycling", "Cycling on winter mornings", 11, ["Cycling", "Winter"],
             "On mornings below freezing, I wear two pairs of gloves.\n"),
            ("static-site-generators", "Comparing static site generators", 26, ["Web", "Blogging"],
             "I compared build speed, the number of themes, and how easy they are to write for.\n"),
            ("balcony-herbs", "Growing herbs on the balcony", 41, ["Plants"],
             "Basil needs plenty of sun.\n"),
            ("reading-log-autumn", "What I read this autumn", 58, ["Books"],
             "This autumn I read three long novels.\n"),
            ("new-keyboard", "A new keyboard", 77, ["Gadgets"],
             "With quieter keys, I can write late at night without worrying.\n"),
            ("year-in-review", "Looking back on the year", 340, ["Diary"],
             "The best part of this year was writing a post every week.\n"),
        ] : [
            ("first-sourdough", "はじめてのサワードウ", 3, ["料理", "パン"],
             "瓶の中の酵母が、三日目にようやく膨らみはじめました。\n\n## 用意したもの\n\n- 全粒粉\n- 水\n- 根気\n"),
            ("winter-cycling", "冬の朝に自転車で走る", 11, ["自転車", "冬"],
             "気温が氷点下の朝は、手袋を二枚重ねにしています。\n"),
            ("static-site-generators", "静的サイトジェネレータを比べてみた", 26, ["Web", "ブログ"],
             "ビルドの速さ、テーマの数、書きやすさで比べました。\n"),
            ("balcony-herbs", "ベランダでハーブを育てる", 41, ["植物"],
             "バジルは日当たりが大事でした。\n"),
            ("reading-log-autumn", "秋に読んだ本", 58, ["読書"],
             "今年の秋は、長い小説を三冊読みました。\n"),
            ("new-keyboard", "キーボードを新しくした", 77, ["ガジェット"],
             "静かなキーに変えたら、夜も気にせず書けるようになりました。\n"),
            ("year-in-review", "一年をふりかえる", 340, ["日記"],
             "今年いちばんの出来事は、毎週ブログを書けたことです。\n"),
        ]
        var files: [String: LocalRepository.Change] = [
            "hugo.toml": .write(Data("baseURL = 'https://blog.example.com/'\ntitle = 'My Blog'\n".utf8)),
            "archetypes/posts/index.md": .write(Data("---\ntitle: {{ .Name }}\ndate: {{ .Date }}\ndraft: true\n---\n".utf8)),
        ]
        for post in posts {
            let date = daysAgo(post.days, hour: 21)
            let year = calendar.component(.year, from: date)
            let text = "---\ntitle: \(YAMLScalar.format(post.title))\ndate: \(PostDate.format(date))\ntags:\n"
                + post.tags.map { "  - \($0)\n" }.joined()
                + "cover:\n  image: images/eyecatch.jpg\n  relative: true\n---\n\n" + post.body
            let path = profile.postFilePath(slug: post.slug, year: year)
            files[path] = .write(Data(text.utf8))
            files[profile.imagesDirectory(ofPost: path) + "/eyecatch.jpg"] = .write(illustration(seed: post.days))
        }
        let published = try workspace.local.commit(parent: nil, changes: files, message: "Publish posts", author: author)
        try workspace.local.setReference(workspace.remoteRef, to: published)
        try workspace.local.setReference(workspace.localRef, to: published)

        // An unpushed fix to a published post
        let fixPath = profile.postFilePath(slug: "winter-cycling", year: calendar.component(.year, from: daysAgo(11, hour: 21)))
        try workspace.saveBody(english
            ? "On mornings below freezing, I wear two pairs of gloves.\n\nUpdate: ear warmers help too.\n"
            : "気温が氷点下の朝は、手袋を二枚重ねにしています。\n\n追記: 耳あてもあると快適でした。\n", of: fixPath)
        try workspace.commit(paths: [fixPath], message: "Update winter-cycling")

        // The draft being written (uncommitted), with an eyecatch and an image in the body
        let draft = try workspace.createPost(title: draftTitle, slug: "writing-on-iphone", date: daysAgo(0, hour: 9))
        let cover = try workspace.addImage(illustration(seed: 5), fileName: "eyecatch.jpg", toPost: draft)
        try workspace.setCover(cover, ofPost: draft)
        let photo = try workspace.addImage(illustration(seed: 9), fileName: "20261207-0930.jpg", toPost: draft)
        try workspace.setTags(english ? ["Blogging", "iPhone"] : ["ブログ", "iPhone"], of: draft)
        try workspace.saveBody(english ? """

        I can now write and publish posts with only my iPhone, on the train to work.

        ## Write

        I write the text in Markdown, and photos are shrunk on the spot and put in the post's folder.

        ![Morning by the window](\(photo))

        ## Publish

        Tap "Commit and push" and the draft flag comes off, the date becomes the current time, and the site starts building.

        """ : """

        通勤の電車の中で、iPhone だけで記事を書いて公開できるようにしました。

        ## 書く

        Markdown で本文を書き、写真はその場で縮小して記事のフォルダに入れます。

        ![朝の窓辺](\(photo))

        ## 公開する

        「commit して push」を押すと、下書きが外れて日付が今の時刻になり、サイトのビルドが始まります。

        """, of: draft)

        try RepositoryList(repositories: [config], currentID: config.id).save(to: AppModel.listURL)
    }

    /// A small abstract picture (sky, sun and hills) in colors that depend on `seed`
    private static func illustration(seed: Int) -> Data {
        let size = CGSize(width: 1200, height: 800)
        let palettes: [(UIColor, UIColor, UIColor)] = [
            (.systemTeal, .systemYellow, .systemGreen), (.systemIndigo, .systemOrange, .systemBrown),
            (.systemCyan, .systemPink, .systemMint), (.systemBlue, .white, .systemGray),
        ]
        let (sky, sun, hill) = palettes[seed % palettes.count]
        let image = UIGraphicsImageRenderer(size: size).image { context in
            sky.withAlphaComponent(0.6).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            sun.setFill()
            let x = CGFloat(200 + (seed * 137) % 800)
            context.cgContext.fillEllipse(in: CGRect(x: x, y: 140, width: 220, height: 220))
            hill.withAlphaComponent(0.85).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: -300, y: 500, width: 1100, height: 700))
            hill.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 400, y: 560, width: 1200, height: 700))
        }
        return image.jpegData(compressionQuality: 0.8)!
    }
}
#endif
