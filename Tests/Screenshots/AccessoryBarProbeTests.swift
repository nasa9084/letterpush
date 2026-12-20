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
        let menu = app.buttons["BottomOverflowBarButtonItem"].firstMatch
        log += "editor-menu: exists=\(menu.exists) frame=\(menu.exists ? menu.frame : .zero)\n"
        for kb in app.keyboards.allElementsBoundByIndex { log += "keyboard frame=\(kb.frame)\n" }

        let origin = app.coordinate(withNormalizedOffset: .zero)
        // A tap in the gap between two of the bar's buttons, over the body text: if it reaches the text view,
        // the cursor moves to the line under it, and "Z" is typed there
        let left = app.buttons["太字"].firstMatch.frame, right = app.buttons["リンク"].firstMatch.frame
        let gap = CGPoint(x: (left.maxX + right.minX) / 2, y: left.midY)
        origin.withOffset(CGVector(dx: gap.x, dy: gap.y)).tap()
        sleep(1)
        app.typeText("Z")
        sleep(1)
        let text = (body.value as? String) ?? ""
        if let z = text.firstIndex(of: "Z") {
            let lineStart = text[..<z].lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
            let lineEnd = text[z...].firstIndex(of: "\n") ?? text.endIndex
            log += "gap tap at \(gap): Z typed in line [\(text[lineStart..<lineEnd])]\n"
        } else {
            log += "gap tap at \(gap): no Z\n"
        }
        attach("probe-gap")

        func stars() -> Int { ((body.value as? String) ?? "").filter { $0 == "*" }.count }
        let before = stars()
        bold.tap()
        usleep(500_000)
        log += "tap 太字: \(stars() > before ? "HIT" : "miss")\n"

        print("ACCESSORY-PROBE\n" + log)
        let logAttachment = XCTAttachment(string: log)
        logAttachment.name = "probe-log"
        logAttachment.lifetime = .keepAlways
        add(logAttachment)
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
