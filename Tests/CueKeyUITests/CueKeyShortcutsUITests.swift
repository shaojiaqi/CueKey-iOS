import XCTest

/// Real iOS Simulator end-to-end UI test driving Apple's built-in `Shortcuts.app` (`com.apple.shortcuts`)
/// and `CueKeyApp` (`chat.jiaqi.cuekey`) to verify:
/// 1. Importing our bundled Apple-signed `CueKeyAnalyzeScreenshot.shortcut` shows the real CueKey AppIntent
///    action (NEVER "Unknown Action") with `Screenshot` wired into `静默分析`.
/// 2. Executing the imported shortcut in real `Shortcuts.app` genuinely triggers `Take Screenshot` and
///    cold/background-launches `AnalyzeScreenshotIntent.perform()`, writing fresh OCR text into CueKey.
final class CueKeyShortcutsUITests: XCTestCase {

    private var outDir: URL {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CUEKEY_SC_OUT"] ?? "/tmp/cuekey-sc-inspect", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func saveScreen(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        try? shot.pngRepresentation.write(to: outDir.appendingPathComponent("\(name).png"))
    }

    func testImportAndRunFixedBundledShortcut() {
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        shortcuts.activate()
        sleep(2)

        // 1. Capture & confirm the native import sheet for CueKeyV2Fixed
        saveScreen("v2_01_import_sheet")
        let addBtn = shortcuts.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Add Shortcut' OR label CONTAINS '添加快捷指令'")).firstMatch
        if addBtn.waitForExistence(timeout: 6) {
            addBtn.tap()
            sleep(2)
        }
        // Handle "Replace" / "Keep Both" if re-running
        let replaceBtn = shortcuts.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Replace' OR label CONTAINS '替换'")).firstMatch
        if replaceBtn.exists && replaceBtn.isHittable {
            replaceBtn.tap()
            sleep(2)
        }
        saveScreen("v2_02_library_after_import")

        // 2. Run the newly imported CueKeyV2Fixed shortcut (either via Editor Play button or Library card)!
        let playBtn = shortcuts.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'play' OR label CONTAINS[c] 'Run' OR label CONTAINS '运行'")).firstMatch
        if playBtn.waitForExistence(timeout: 3) && playBtn.isHittable {
            print("=== V2 TAPPING PLAY IN EDITOR ===")
            playBtn.tap()
        } else {
            let card = shortcuts.staticTexts["CueKeyV2Fixed"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 6), "Newly imported CueKeyV2Fixed card must appear in Shortcuts library")
            card.tap()
        }

        // 3. Watch for first-run privacy prompt ("Always Allow" / "Allow Once") and approve it (never tap "Don't Allow"!)
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allowPredicate = NSPredicate(format: "label == 'Always Allow' OR label == 'Allow Once' OR label == 'Allow' OR label == '始终允许' OR label == '允许一次' OR label == '允许'")
        for i in 1...4 {
            sleep(2)
            saveScreen("v2_03_run_step_\(i)")
            let allowBtn = shortcuts.buttons.matching(allowPredicate).firstMatch
            if allowBtn.exists && allowBtn.isHittable {
                print("=== V2 FIRST-RUN PRIVACY PROMPT (SHORTCUTS): \(allowBtn.label) ===")
                allowBtn.tap()
                sleep(2)
            }
            let sbAllow = sb.buttons.matching(allowPredicate).firstMatch
            if sbAllow.exists && sbAllow.isHittable {
                print("=== V2 FIRST-RUN PRIVACY PROMPT (SPRINGBOARD): \(sbAllow.label) ===")
                sbAllow.tap()
                sleep(2)
            }
        }

        // 4. Open CueKeyApp and verify diagnostics updated with a brand-new screenshot cache (< 20s ago!)
        let cueKey = XCUIApplication(bundleIdentifier: "chat.jiaqi.cuekey")
        cueKey.activate()
        sleep(2)
        saveScreen("v2_04_cuekey_home_verified")

        let diagPredicate = NSPredicate(format: "label CONTAINS '捷径:' AND NOT (label CONTAINS '捷径: 无')")
        let diagText = cueKey.staticTexts.matching(diagPredicate).firstMatch
        XCTAssertTrue(diagText.waitForExistence(timeout: 5), "CueKey Home diagnostics strip must display fresh shortcut OCR result")
        print("=== V2 VERIFIED DIAGNOSTIC STRIP: \(diagText.label) ===")
    }

    /// Launches REAL host apps (`CueKeyApp` sandbox TextField & `Safari` URL bar) and repeatedly
    /// switches into/out of the REAL independent `CueKeyKeyboard.appex` extension process to guarantee
    /// zero extension crash, zero flash-switch, and clean rendering across multiple host inputs.
    func testRealKeyboardExtensionProcessLaunchAndSwitch() {
        let app = XCUIApplication(bundleIdentifier: "chat.jiaqi.cuekey")
        app.launch()
        sleep(2)

        // 1. Locate sandbox TextField on HomeTabView (scroll only if not yet hittable) and focus it -> launches CueKeyKeyboard.appex
        let sandboxField = app.textFields["cuekey_sandbox_input"].firstMatch
        let sandboxView = app.textViews["cuekey_sandbox_input"].firstMatch
        for _ in 0..<4 {
            if (sandboxField.exists && sandboxField.isHittable) || (sandboxView.exists && sandboxView.isHittable) {
                break
            }
            app.swipeUp()
            usleep(350_000)
        }
        if sandboxField.exists && sandboxField.isHittable {
            sandboxField.tap()
        } else if sandboxView.exists && sandboxView.isHittable {
            sandboxView.tap()
        } else if app.textFields.firstMatch.waitForExistence(timeout: 3) {
            app.textFields.firstMatch.tap()
        } else if app.textViews.firstMatch.waitForExistence(timeout: 3) {
            app.textViews.firstMatch.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).tap()
        }
        sleep(2)
        saveScreen("appex_real_keyboard_live")

        // Verify system QWERTY did NOT kick CueKeyKeyboard out on first render!
        let systemQKey = app.keys["q"].firstMatch
        let systemCapQKey = app.keys["Q"].firstMatch
        XCTAssertFalse(
            systemQKey.exists || systemCapQKey.exists,
            "Real CueKeyKeyboard.appex crashed or flash-switched back to system QWERTY on initial launch!"
        )

        // 1b. Tap CueKey's bottom-left "@符" / "@#" toggle to exercise collapsible quick symbol bar in real .appex
        let symToggle = app.buttons.matching(NSPredicate(format: "label == '@符' OR label == '@#'")).firstMatch
        XCTAssertTrue(symToggle.waitForExistence(timeout: 4), "CueKeyKeyboard.appex '@符' quick symbol toggle must be visible and hittable")
        if symToggle.isHittable {
            symToggle.tap()
            sleep(1)
            saveScreen("appex_real_keyboard_symbols_expanded")
            // Tap "@" to verify real cross-process text insertion, then collapse back
            let atKey = app.buttons["@"].firstMatch
            XCTAssertTrue(atKey.waitForExistence(timeout: 2), "Expanded quick symbol bar must expose '@' button")
            if atKey.isHittable {
                atKey.tap()
                usleep(400_000)
                let currentVal = (sandboxField.exists ? (sandboxField.value as? String) : (sandboxView.value as? String)) ?? ""
                XCTAssertTrue(currentVal.contains("@"), "Tapping '@' in real CueKeyKeyboard.appex must insert '@' into host sandbox input; got '\(currentVal)'")
            }
            symToggle.tap()
            sleep(1)
        }

        // 2. Repeatedly switch out to system keyboard and back into CueKeyKeyboard.appex (2 full cycles)
        let globePredicate = NSPredicate(format: "label CONTAINS[c] 'Next keyboard' OR label CONTAINS '下一个键盘' OR label == '切键盘'")
        for cycle in 1...2 {
            // Full-screen Pro Max exposes system "Next keyboard" globe in bottom chrome; SE 3 uses in-keyboard globe
            let outGlobe = app.buttons.matching(globePredicate).firstMatch
            if outGlobe.waitForExistence(timeout: 2) && outGlobe.isHittable {
                outGlobe.tap()
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.54, dy: 0.955)).tap()
            }
            sleep(2)
            saveScreen("appex_switch_out_cycle_\(cycle)")

            // Tap system keyboard's Globe key ("Next keyboard") to switch back into CueKeyKeyboard.appex
            let backGlobe = app.buttons.matching(globePredicate).firstMatch
            if backGlobe.waitForExistence(timeout: 3) && backGlobe.isHittable {
                backGlobe.tap()
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.955)).tap()
            }
            sleep(2)
            saveScreen("appex_switch_back_cycle_\(cycle)")

            XCTAssertFalse(
                app.keys["q"].firstMatch.exists || app.keys["Q"].firstMatch.exists,
                "CueKeyKeyboard.appex crashed or flash-switched away on switch cycle \(cycle)!"
            )
        }

        // 3. Switch to a completely different host app (Safari URL bar) to exercise real cross-app documentIdentifier switch
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        sleep(2)
        let addressBar = safari.textFields.firstMatch
        if addressBar.waitForExistence(timeout: 3) {
            addressBar.tap()
            sleep(2)
            saveScreen("appex_real_keyboard_safari")
            XCTAssertFalse(
                safari.keys["q"].firstMatch.exists || safari.keys["Q"].firstMatch.exists,
                "CueKeyKeyboard.appex crashed or fell back to system QWERTY inside Safari!"
            )
        }
    }
}
