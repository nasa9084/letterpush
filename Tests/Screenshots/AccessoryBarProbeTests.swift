import XCTest

/// Diagnostic: where on the keyboard accessory bar a tap reaches its button. Logs only, never fails on the outcome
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
        attach("probe-keyboard", XCUIScreen.main.screenshot())

        var log = "screen \(app.frame)\n"
        for label in ["見出し", "太字", "リンク", "画像", "コード", "リスト", "ショートコード"] {
            let e = app.buttons[label].firstMatch
            log += "\(label): exists=\(e.exists) hittable=\(e.exists && e.isHittable) frame=\(e.exists ? e.frame : .zero)\n"
        }
        for toolbar in app.toolbars.allElementsBoundByIndex { log += "toolbar frame=\(toolbar.frame)\n" }
        for kb in app.keyboards.allElementsBoundByIndex { log += "keyboard frame=\(kb.frame)\n" }

        let frame = bold.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func stars() -> Int { ((body.value as? String) ?? "").filter { $0 == "*" }.count }
        // Inside the button's frame, and the bar's full height across the button's slot
        let ys: [(String, CGFloat)] = [
            ("frame.top-6", frame.minY - 6), ("frame.top+3", frame.minY + 3), ("frame.mid", frame.midY),
            ("frame.bottom-3", frame.maxY - 3), ("frame.bottom+6", frame.maxY + 6),
        ]
        let xs: [(String, CGFloat)] = [
            ("frame.left-12", frame.minX - 12), ("frame.left+3", frame.minX + 3), ("frame.mid", frame.midX),
            ("frame.right-3", frame.maxX - 3), ("frame.right+12", frame.maxX + 12),
        ]
        for (yName, y) in ys {
            for (xName, x) in xs {
                let before = stars()
                origin.withOffset(CGVector(dx: x, dy: y)).tap()
                usleep(400_000)
                let worked = stars() > before
                log += "tap x=\(xName)(\(Int(x))) y=\(yName)(\(Int(y))): \(worked ? "HIT" : "miss")\n"
                // A tap elsewhere may have closed the keyboard; bring it back
                if !bold.exists { body.tap(); _ = bold.waitForExistence(timeout: 5); sleep(1) }
            }
        }
        print("ACCESSORY-PROBE\n" + log)
        let text = XCTAttachment(string: log)
        text.name = "probe-log"
        text.lifetime = .keepAlways
        add(text)
    }

    private func attach(_ name: String, _ screenshot: XCUIScreenshot) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
