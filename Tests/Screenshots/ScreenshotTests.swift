import StoreKitTest
import XCTest

/// Takes the App Store screenshots. The app is launched with a made-up blog (DemoData, Debug builds only), kept on
/// the device with no server. The workflow fixes the status bar before this runs. Each screenshot is kept as an
/// attachment of the result bundle
final class ScreenshotTests: XCTestCase {
    private let app = XCUIApplication()
    /// "ja" or "en", from SCREENSHOT_LANGUAGE (take-screenshots.sh passes it as TEST_RUNNER_SCREENSHOT_LANGUAGE)
    private let language = ProcessInfo.processInfo.environment["SCREENSHOT_LANGUAGE"] ?? "ja"

    /// The text on the screen in the language of the screenshots
    private func text(_ japanese: String, _ english: String) -> String { language == "en" ? english : japanese }

    func testTakeScreenshots() throws {
        continueAfterFailure = false
        // The purchase screens show their prices in yen: without a local store, the simulator asks the App Store of the US
        let store = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Typepush", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: store)
        session.resetToDefaultState()
        session.clearTransactions()
        // The prices stay in yen (the storefront of the file); the names of the purchases follow the language
        session.locale = Locale(identifier: text("ja_JP", "en_US"))
        app.launchArguments = ["-TypepushDemoData", "-AppleLanguages", "(\(language))", "-AppleLocale", text("ja_JP", "en_US")]
        app.launch()

        // 1. The posts: a draft being written and an unpushed fix at the top
        XCTAssertTrue(app.buttons["new-post"].waitForExistence(timeout: 30), "記事一覧が出ない")
        XCTAssertTrue(app.staticTexts[text("iPhone だけでブログを書く", "Blogging from my iPhone")].firstMatch.waitForExistence(timeout: 15), "デモの記事が出ない")
        sleep(1)
        snapshot("01-posts")

        // 2. The editor with the draft
        app.staticTexts[text("iPhone だけでブログを書く", "Blogging from my iPhone")].firstMatch.tap()
        XCTAssertTrue(app.textViews["editor-body"].waitForExistence(timeout: 15), "エディタが出ない")
        sleep(1)
        snapshot("02-editor")

        // 3. The post's info (front matter)
        app.descendants(matching: .any)["post-header"].firstMatch.tap()
        XCTAssertTrue(app.textViews["info-title"].firstMatch.waitForExistence(timeout: 10)
            || app.textFields["info-title"].firstMatch.waitForExistence(timeout: 5), "記事の情報が出ない")
        sleep(1)
        snapshot("03-info")

        // 4. Choosing tags from the ones the blog uses
        app.buttons["info-tags"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[text("料理", "Cooking")].firstMatch.waitForExistence(timeout: 10), "タグの一覧が出ない")
        sleep(1)
        snapshot("04-tags")
        goBack()
        let done = app.buttons[text("完了", "Done")].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()

        // 5. Commit and push, with what happens before the push
        let menu = app.buttons["editor-menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let changes = app.buttons[text("変更と commit", "Changes and commit")].firstMatch
        XCTAssertTrue(changes.waitForExistence(timeout: 5))
        changes.tap()
        XCTAssertTrue(app.staticTexts[text("commit メッセージ", "Commit message")].firstMatch.waitForExistence(timeout: 10), "変更の画面が出ない")
        // On a short display (the iPhone Duo outer display) the buttons are below the fold: the list has not made them yet
        let commitAndPush = app.buttons["commit-and-push"].firstMatch
        for _ in 0..<4 where !commitAndPush.exists {
            app.swipeUp()
        }
        XCTAssertTrue(commitAndPush.waitForExistence(timeout: 5), "commit して push のボタンが出ない")
        sleep(1)
        snapshot("05-commit")

        takePurchaseScreenshots()
        takeTipThanksScreenshot()
    }

    /// The purchases with their prices, for App Review (not for the App Store page): the tips in Settings, and the
    /// sheet that sells multiple sites
    private func takePurchaseScreenshots() {
        app.terminate()
        app.launch()
        let settings = app.buttons["open-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "設定のボタンが出ない")
        settings.tap()
        let lunch = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text("ランチ", "Lunch"))).firstMatch
        for _ in 0..<8 where !(lunch.exists && lunch.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(lunch.waitForExistence(timeout: 15), "投げ銭の商品が出ない")
        sleep(1)
        snapshot("review-tips")

        let multipleSites = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text("複数のサイトを使えるようにする", "Use multiple sites"))).firstMatch
        for _ in 0..<8 where !(multipleSites.exists && multipleSites.isHittable) {
            app.swipeDown(velocity: .slow)
        }
        XCTAssertTrue(multipleSites.exists, "複数のサイトの行が出ない")
        multipleSites.tap()
        XCTAssertTrue(app.buttons["buy-multiple-sites"].firstMatch.waitForExistence(timeout: 15), "購入の画面が出ない")
        let priced = NSPredicate(format: "label BEGINSWITH %@ OR label ENDSWITH %@", "Buy for", "で購入")
        XCTAssertTrue(app.buttons.matching(priced).firstMatch.waitForExistence(timeout: 15), "価格が出ない")
        sleep(1)
        snapshot("review-multisite")
    }

    /// The thanks after sending a tip. For checking, not for the App Store
    private func takeTipThanksScreenshot() {
        app.terminate()
        app.launchArguments += ["-TypepushTipThanks"]
        app.launch()
        let settings = app.buttons["open-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "設定のボタンが出ない")
        settings.tap()
        let thanks = app.descendants(matching: .any)["tip-thanks"].firstMatch
        for _ in 0..<8 where !(thanks.exists && thanks.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(thanks.exists, "お礼が出ない")
        sleep(1)
        snapshot("06-tip-thanks")
    }

    /// The system back button. On the iPhone Duo outer display it sits beside the status area, not in a navigation bar
    private func goBack() {
        let inBar = app.navigationBars[text("タグ", "Tags")].buttons.firstMatch
        if inBar.exists {
            inBar.tap()
        } else {
            let back = app.buttons.matching(NSPredicate(format: "label IN %@ OR identifier == %@", ["記事の情報", "戻る", "Post info", "Back"], "BackButton")).firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 5), "戻るボタンが見つからない")
            back.tap()
        }
        sleep(1)
    }

    /// The main display only (the iPhone Duo simulator boots folded; its inner display cannot be captured)
    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
