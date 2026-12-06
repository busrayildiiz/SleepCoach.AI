import XCTest

@MainActor
final class RecordingNavigationTests: XCTestCase {
    private let parentID = "11111111-1111-1111-1111-111111111111"

    private func launch(accessibilitySize: Bool = false, appearance: String = "light", referenceCapture: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        if referenceCapture { app.launchEnvironment["RECORDING_REFERENCE_SCREENSHOTS"] = "1" }
        app.launchArguments += ["-appAppearance", appearance]
        if accessibilitySize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
    }

    @discardableResult
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> CGRect {
        for _ in 0..<8 {
            if element.exists && element.isHittable {
                let form = app.collectionViews.containing(.any, identifier: element.identifier).firstMatch
                let scroll = app.scrollViews.containing(.any, identifier: element.identifier).firstMatch
                let window = app.windows.firstMatch.frame
                var viewport = (form.exists ? form.frame : (scroll.exists ? scroll.frame : window)).intersection(window)
                let addSleep = app.buttons["recording.addSleep"]
                if element.identifier.hasPrefix("sleep."), addSleep.exists, addSleep.isHittable {
                    // The custom tab bar overlays the dashboard scroll view. Its raised Add
                    // button marks a conservative, measured bottom edge for visible content.
                    viewport.size.height = max(0, min(viewport.maxY, addSleep.frame.minY) - viewport.minY)
                }
                if element.identifier == "recording.ongoing" {
                    let save = app.buttons["recording.save"]
                    if save.exists && !save.frame.isEmpty {
                        // RecordingScreen's fixed bottom inset starts 12pt above Save.
                        // A wide AX switch can report hittable while its trailing thumb
                        // is covered by that inset, especially with a two-date header.
                        viewport.size.height = max(0, min(viewport.maxY, save.frame.minY - 12) - viewport.minY)
                    } else {
                        recordingDiagnostics("missing-save-viewport", element: element, app: app)
                        XCTFail("Could not measure the fixed recording Save area.")
                        return .null
                    }
                }
                // A partially visible button can be hittable while its tap center is offscreen.
                if !element.frame.isEmpty && viewport.contains(element.frame) { return viewport }
            }
            app.swipeUp()
        }
        recordingDiagnostics("visibility-failure", element: element, app: app)
        XCTFail("Could not fully reveal \(element.identifier) within eight scroll gestures.")
        return .null
    }

    private func recordingDiagnostics(_ reason: String, element: XCUIElement, app: XCUIApplication) {
        let save = app.buttons["recording.save"]
        capture("recording-\(reason)", app: app)
        print(app.debugDescription)
        let description = element.exists
            ? "frame=\(element.frame), hittable=\(element.isHittable), value=\(String(describing: element.value))"
            : "element is absent"
        let saveFrame = save.exists ? String(describing: save.frame) : "absent"
        print("Recording \(reason): \(description), saveFrame=\(saveFrame), window=\(app.windows.firstMatch.frame)")
    }

    private func revealDayDetailAction(_ element: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch
        let navigation = app.navigationBars["Day detail"]
        let scroll = app.scrollViews["history.day.scroll"]
        XCTAssertTrue(navigation.buttons["Done"].waitForExistence(timeout: 5))
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        for _ in 0..<8 {
            let bounds = window.frame
            let area = scroll.frame.intersection(bounds)
            let top = max(area.minY, navigation.frame.maxY)
            let viewport = CGRect(x: area.minX, y: top, width: area.width, height: max(0, area.maxY - top))
            let frame = element.frame
            guard !viewport.isEmpty, !frame.isEmpty else { break }
            if viewport.contains(frame) && element.isHittable { return }
            // A full swipe can move the large-text action above the navigation bar.
            let distance = frame.midY - viewport.midY
            let step = min(max(30, abs(distance)), viewport.height * 0.55)
            let startY = viewport.minY + viewport.height * (distance < 0 ? 0.18 : 0.82)
            let start = window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: viewport.minX + 8 - bounds.minX, dy: startY - bounds.minY))
            start.press(forDuration: 0.01,
                        thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance < 0 ? step : -step)),
                        withVelocity: .default, thenHoldForDuration: 0)
        }
        recordingDiagnostics("day-detail-action-unreachable", element: element, app: app)
        XCTFail("Could not fully reveal \(element.identifier) in Day Detail.")
    }

    private func waitForDismissal(of navigationBar: XCUIElement,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let disappeared = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: navigationBar
        )
        let result = XCTWaiter.wait(for: [disappeared], timeout: 5)
        if result != .completed { print(XCUIApplication().debugDescription) }
        XCTAssertEqual(result, .completed,
                       "Recording sheet did not close within 5 seconds.", file: file, line: line)
    }

    func testAddNapCancelThenSaveDismissesAndPersists() {
        let app = launch()
        app.buttons["recording.addSleep"].tap()
        XCTAssertTrue(app.navigationBars["Add Nap"].waitForExistence(timeout: 5))
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: app.navigationBars["Add Nap"])
        app.buttons["recording.addSleep"].tap()
        let save = app.buttons["recording.save"]
        reveal(save, in: app)
        XCTAssertTrue(save.isEnabled, app.staticTexts["recording.validation"].exists
                      ? app.staticTexts["recording.validation"].label : "Save is disabled.")
        save.tap()
        waitForDismissal(of: app.navigationBars["Add Nap"])
        XCTAssertTrue(app.buttons["recording.addSleep"].waitForExistence(timeout: 5))
        let day = app.buttons["sleep.dayRecords.0"]
        reveal(day, in: app)
        day.tap()
        let savedNap = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier != %@",
            "sleep.addBreak.", "sleep.addBreak.\(parentID)"
        )).firstMatch
        reveal(savedNap, in: app)
    }

    func testAddAwakeBreakFromRecordDoesNotOpenEditorAndRefreshesNetSleep() {
        let app = launch(accessibilitySize: true)
        let day = app.buttons["sleep.dayRecords.0"]
        reveal(day, in: app)
        day.tap()
        let addBreak = app.buttons["sleep.addBreak.\(parentID)"]
        reveal(addBreak, in: app)
        addBreak.tap()
        XCTAssertTrue(app.navigationBars["Add Awake Break"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Edit Nap"].exists)
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: app.navigationBars["Add Awake Break"])
        XCTAssertTrue(addBreak.waitForExistence(timeout: 5))
        addBreak.tap()
        let save = app.buttons["recording.save"]
        reveal(save, in: app)
        XCTAssertTrue(save.isEnabled, app.staticTexts["recording.validation"].exists
                      ? app.staticTexts["recording.validation"].label : "Save is disabled.")
        save.tap()
        waitForDismissal(of: app.navigationBars["Add Awake Break"])
        let netSleep = app.staticTexts["sleep.netSleep.\(parentID)"]
        XCTAssertTrue(netSleep.waitForExistence(timeout: 5))
        XCTAssertEqual(netSleep.label, "55m net sleep")
        // Reopening the same interval must disable save instead of creating a duplicate.
        reveal(addBreak, in: app)
        addBreak.tap()
        reveal(save, in: app)
        XCTAssertFalse(save.isEnabled)
    }

    private func capture(_ name: String, app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    func testNativeTimeEditorCancelsWithoutChangesAndDoneAppliesSelection() throws {
        let app = launch()
        app.buttons["recording.addSleep"].tap()
        XCTAssertTrue(app.navigationBars["Add Nap"].waitForExistence(timeout: 5))
        let start = app.buttons["recording.start.edit"]
        let original = try XCTUnwrap(start.value as? String)
        XCTAssertFalse(app.switches["recording.ongoing"].exists)
        app.buttons["recording.date.edit"].tap()
        XCTAssertTrue(app.datePickers["recording.start.date"].waitForExistence(timeout: 5))
        app.buttons["recording.time.cancel"].tap()
        waitForDismissal(of: app.navigationBars["Start time"])
        XCTAssertEqual(start.value as? String, original)
        start.tap()
        let picker = app.datePickers["recording.start.time"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(app.datePickers["recording.start.date"].exists)
        let minute = picker.pickerWheels.element(boundBy: 1)
        let previous = try XCTUnwrap(minute.value as? String)
        let replacement = previous.contains("15") ? "45" : "15"
        minute.adjust(toPickerWheelValue: replacement)
        capture("recording-native-time-editor", app: app)
        app.buttons["recording.time.cancel"].tap()
        waitForDismissal(of: app.navigationBars["Start time"])
        XCTAssertEqual(start.value as? String, original)

        start.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: replacement)
        app.buttons["recording.time.done"].tap()
        waitForDismissal(of: app.navigationBars["Start time"])
        XCTAssertNotEqual(start.value as? String, original)
        XCTAssertTrue(app.navigationBars["Add Nap"].exists)
    }

    private func setOngoing(_ enabled: Bool, in app: XCUIApplication) {
        let toggle = app.switches["recording.ongoing"]
        let viewport = reveal(toggle, in: app)
        let initialValue = toggle.value as? String
        if initialValue != (enabled ? "0" : "1") {
            recordingDiagnostics("ongoing-initial-value-failure", element: toggle, app: app)
        }
        XCTAssertEqual(initialValue, enabled ? "0" : "1",
                       "The test must exercise a real Still Sleeping transition.")
        // SwiftUI exposes the label and switch as one wide accessibility frame.
        // Tap the trailing switch thumb rather than the row center at AX XXXL.
        let frame = toggle.frame
        let tapPoint = CGPoint(x: frame.maxX - 20, y: frame.midY)
        guard toggle.isHittable, !frame.isEmpty, viewport.contains(frame),
              frame.contains(tapPoint), viewport.contains(tapPoint) else {
            recordingDiagnostics("ongoing-tap-obscured", element: toggle, app: app)
            XCTFail("The full Still Sleeping switch and trailing tap point must be outside the fixed Save area.")
            return
        }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -20, dy: 0)).tap()
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", enabled ? "1" : "0"), object: toggle
        )
        let result = XCTWaiter.wait(for: [changed], timeout: 5)
        if result != .completed { recordingDiagnostics("ongoing-value-failure", element: toggle, app: app) }
        XCTAssertEqual(result, .completed,
                       "Still Sleeping did not reach the requested value.")
        let endUpdated = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == %@", NSNumber(value: !enabled)),
            object: app.buttons["recording.end.edit"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [endUpdated], timeout: 5), .completed,
                       "The end-time editor did not reflect Still Sleeping.")
    }

    func testOngoingNightHidesEndAndRemainsOngoingAfterSave() {
        let app = launch(accessibilitySize: true)
        app.buttons["recording.addSleep"].tap()
        app.buttons["recording.kind.night"].tap()
        XCTAssertTrue(app.navigationBars["Add Night Sleep"].waitForExistence(timeout: 5))
        setOngoing(true, in: app)
        XCTAssertFalse(app.buttons["recording.end.edit"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["recording.ongoingNotice"].firstMatch.exists)
        capture("recording-night-accessibility-ongoing", app: app)
        setOngoing(false, in: app)
        XCTAssertTrue(app.buttons["recording.end.edit"].exists)
        setOngoing(true, in: app)
        let save = app.buttons["recording.save"]
        reveal(save, in: app)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        waitForDismissal(of: app.navigationBars["Add Night Sleep"])
        let summary = app.descendants(matching: .any).matching(identifier: "home.sleep.summary").firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("Night sleep in progress"), summary.label)
        XCTAssertTrue(app.buttons["hero.endSleep"].exists)
        // Approved night heroes expose View details; Add Break remains on the parent record.
        let details = app.buttons["hero.details"]
        reveal(details, in: app)
        details.tap()
        let addBreak = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier != %@",
            "sleep.addBreak.", "sleep.addBreak.\(parentID)"
        )).firstMatch
        revealDayDetailAction(addBreak, in: app)
        addBreak.tap()
        XCTAssertTrue(app.navigationBars["Add Awake Break"].waitForExistence(timeout: 5))
        let parent = app.buttons["recording.parent"]
        XCTAssertTrue(parent.label.contains("Night Sleep"), parent.label)
        XCTAssertTrue(parent.label.contains("end unconfirmed"), parent.label)
        XCTAssertFalse(app.staticTexts["recording.netSleep"].exists)
        XCTAssertFalse(app.staticTexts["recording.resultingNetSleep"].exists)
        capture("recording-awake-ongoing-accessibility", app: app)
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: app.navigationBars["Add Awake Break"])
        XCTAssertTrue(addBreak.waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        waitForDismissal(of: addBreak)
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("Night sleep in progress"), summary.label)
        XCTAssertTrue(app.buttons["hero.endSleep"].exists)
    }

    func testRecordingVisualReviewInLightAndDarkAppearance() {
        for appearance in ["light", "dark"] {
            let app = launch(appearance: appearance, referenceCapture: true)
            let day = app.buttons["sleep.dayRecords.1"]
            reveal(day, in: app)
            day.tap()
            let awake = app.buttons["sleep.addBreak.\(parentID)"]
            reveal(awake, in: app)
            awake.tap()
            XCTAssertTrue(app.navigationBars["Add Awake Break"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["recording.save"].isHittable)
            capture("recording-awake-\(appearance)", app: app)
            app.buttons["recording.parent"].tap()
            XCTAssertTrue(app.navigationBars["Sleep Session"].waitForExistence(timeout: 5))
            app.buttons["recording.parent.done"].tap()
            waitForDismissal(of: app.navigationBars["Sleep Session"])
            XCTAssertTrue(app.navigationBars["Add Awake Break"].exists)
            app.buttons["recording.cancel"].tap()
            waitForDismissal(of: app.navigationBars["Add Awake Break"])
            app.buttons["Done"].tap()
            waitForDismissal(of: awake)

            app.buttons["recording.addSleep"].tap()
            XCTAssertTrue(app.navigationBars["Add Nap"].waitForExistence(timeout: 5))
            capture("recording-nap-\(appearance)", app: app)
            app.buttons["recording.kind.night"].tap()
            XCTAssertTrue(app.navigationBars["Add Night Sleep"].waitForExistence(timeout: 5))
            capture("recording-night-\(appearance)", app: app)
            app.switches["recording.ongoing"].tap()
            capture("recording-night-ongoing-\(appearance)", app: app)
            app.buttons["recording.cancel"].tap()
            waitForDismissal(of: app.navigationBars["Add Night Sleep"])
            app.terminate()
        }
    }

}
