import XCTest

/// Diagnostic: with the keyboard up, whether taps reach the editor's "…" menu button and the accessory bar's
/// buttons. Logs only
final class AccessoryBarProbeTests: XCTestCase {
    private let app = XCUIApplication()

    func testProbeAccessoryBar() {
        continueAfterFailure = false
        app.launchArguments = ["-LetterpushDemoData", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        XCTAssertTrue(app.buttons["new-post"].waitForExistence(timeout: 120), "記事一覧が出ない")
        XCTAssertTrue(app.staticTexts["iPhone だけでブログを書く"].firstMatch.waitForExistence(timeout: 30))
        sleep(1)
        app.staticTexts["iPhone だけでブログを書く"].firstMatch.tap()
        let body = app.textViews["editor-body"]
        XCTAssertTrue(body.waitForExistence(timeout: 15))
        body.tap()
        let bold = app.buttons["太字"].firstMatch
        XCTAssertTrue(bold.waitForExistence(timeout: 10), "太字ボタンが出ない")
        sleep(2)
        attach("probe-keyboard")

        var log = "screen \(app.frame)\n"
        for label in ["見出し", "太字", "リンク", "画像", "コード", "リスト", "ショートコード"] {
            let e = app.buttons[label].firstMatch
            log += "\(label): exists=\(e.exists) frame=\(e.exists ? e.frame : .zero)\n"
        }
        let menu = app.buttons["editor-menu"].firstMatch
        log += "editor-menu: exists=\(menu.exists) frame=\(menu.exists ? menu.frame : .zero)\n"
        for kb in app.keyboards.allElementsBoundByIndex { log += "keyboard frame=\(kb.frame)\n" }

        let origin = app.coordinate(withNormalizedOffset: .zero)
        let frame = menu.frame
        for (name, y) in [("top+4", frame.minY + 4), ("mid", frame.midY), ("bottom-4", frame.maxY - 4)] {
            origin.withOffset(CGVector(dx: frame.midX, dy: y)).tap()
            let opened = app.buttons["変更と commit"].firstMatch.waitForExistence(timeout: 3)
            log += "tap editor-menu \(name) y=\(Int(y)): \(opened ? "HIT" : "miss")\n"
            if opened {
                attach("probe-menu-\(name)")
                // Close the menu
                origin.withOffset(CGVector(dx: app.frame.midX, dy: app.frame.minY + 120)).tap()
                sleep(1)
            }
            if !bold.exists { body.tap(); _ = bold.waitForExistence(timeout: 5); sleep(1) }
        }

        func stars() -> Int { ((body.value as? String) ?? "").filter { $0 == "*" }.count }
        let before = stars()
        bold.tap()
        usleep(500_000)
        log += "tap 太字: \(stars() > before ? "HIT" : "miss")\n"

        print("ACCESSORY-PROBE\n" + log)
        let text = XCTAttachment(string: log)
        text.name = "probe-log"
        text.lifetime = .keepAlways
        add(text)
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
