import XCTest

@MainActor
final class HomeDashboardCardUITests: XCTestCase {
    private func launch(_ scenario: String = "missing", large: Bool = false, failure: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1" // Existing offline LLM test agent.
        app.launchEnvironment["HOME_CARD_UI_TESTS"] = "1"
        app.launchEnvironment["HOME_CARD_RESET"] = "1"
        app.launchEnvironment["HOME_CARD_SCENARIO"] = scenario
        if failure { app.launchEnvironment["HOME_WAKE_SAVE_FAIL"] = "1" }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        XCTAssertTrue(app.staticTexts["home.plan.status"].existsOrWait(timeout: 10), app.debugDescription)
        return app
    }
    private func screenshot(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "TEST-ONLY-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func disappears(_ element: XCUIElement) {
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)], timeout: 5), .completed)
    }
    private func tapVisibleRecordingCard(_ card: XCUIElement, app: XCUIApplication) {
        TestScrollViewport.home(app).tap(card)
    }

    private func revealWakePickerHour(_ hour: XCUIElement, in picker: XCUIElement, app: XCUIApplication) {
        let scroll = app.scrollViews["home.wake.scroll"]
        let navigation = app.navigationBars["Morning wake"]
        let cancel = navigation.buttons["home.wake.cancel"]
        let save = app.buttons["home.wake.save"]
        XCTAssertTrue(cancel.hittableOrWait())
        XCTAssertTrue(save.existsOrWait(timeout: 5))
        XCTAssertTrue(hour.existsOrWait(timeout: 5))
        var previousY: CGFloat?
        var stalledMoves = 0
        for move in 0...4 {
            guard scroll.exists && cancel.isHittable && save.exists else { break }
            let window = app.windows.firstMatch
            let bounds = window.frame
            let body = bounds.intersection(scroll.frame)
            let top = max(body.minY, navigation.frame.maxY)
            // The fixed footer begins 12 points above the Save button.
            let bottom = min(body.maxY, save.frame.minY - 12)
            guard !body.isEmpty && bottom > top else { break }
            let viewport = CGRect(x: body.minX, y: top, width: body.width,
                                  height: bottom - top).insetBy(dx: 2, dy: 2)
            let frame = hour.exists ? hour.frame : .null
            let pickerFrame = picker.exists ? picker.frame : .null
            guard !frame.isNull && !frame.isEmpty &&
                  !pickerFrame.isNull && !pickerFrame.isEmpty && !viewport.isEmpty else { break }
            // A native wheel's AX bounds can extend beyond its rendered DatePicker.
            // Keep the original selection center visible; do not recenter a clipped fragment.
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let visibleWheel = frame.intersection(pickerFrame).intersection(viewport)
            if !visibleWheel.isNull && !visibleWheel.isEmpty &&
               visibleWheel.contains(center) && hour.isHittable { return }
            if let previousY, abs(previousY - frame.midY) < 1 { stalledMoves += 1 }
            else { stalledMoves = 0 }
            previousY = frame.midY
            guard move < 4 && stalledMoves < 2 else { break }
            let distance = frame.midY - viewport.midY
            let moveDown = distance < 0
            let step = min(max(30, abs(distance)), viewport.height * 0.72)
            let start = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: viewport.minX + 8 - bounds.minX,
                dy: viewport.minY + viewport.height * (moveDown ? 0.12 : 0.88) - bounds.minY))
            let end = start.withOffset(CGVector(dx: 0, dy: moveDown ? step : -step))
            // Move the sheet content along its margin, not the picker wheels.
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        screenshot("wake-picker-unreachable", app: app)
        XCTFail("Wake hour is not reachable below the editor navigation bar: \(hour)\n\(app.debugDescription)")
    }

    func testWakeSaveHidesAndPersistsAcrossRelaunch() throws {
        let app = launch()
        screenshot("wake-visible", app: app)
        tapVisibleRecordingCard(app.buttons["home.wake.open"], app: app)
        XCTAssertTrue(app.navigationBars["Morning wake"].existsOrWait(timeout: 5))

        // The suggested 07:00 is still in the future when CI runs after midnight.
        // Enter an observed time that has already elapsed on the local wake day.
        let picker = app.datePickers["home.wake.time"]
        XCTAssertFalse(picker.exists)
        XCTAssertTrue(app.buttons["home.wake.now"].exists)
        XCTAssertTrue(app.buttons["home.wake.earlier"].exists)
        XCTAssertTrue(app.buttons["home.wake.later"].exists)
        TestScrollViewport.recording(app, title: "Morning wake", prefix: "home.wake")
            .tap(app.buttons["home.wake.edit"])
        XCTAssertTrue(picker.existsOrWait(timeout: 5), app.debugDescription)
        let wheels = picker.pickerWheels
        XCTAssertTrue(wheels.count == 2 || wheels.count == 3, picker.debugDescription)
        let usesMeridiem = wheels.count == 3
        let hour = wheels.element(boundBy: 0)
        let minute = wheels.element(boundBy: 1)
        revealWakePickerHour(hour, in: picker, app: app)
        XCTAssertTrue(hour.isHittable && minute.isHittable, picker.debugDescription)
        let initialHourValue = try XCTUnwrap(hour.value as? String, picker.debugDescription)
        let hourDigits = try XCTUnwrap(initialHourValue.split(whereSeparator: \.isWhitespace).first,
                                      "The wake hour wheel did not report a value.")
        XCTAssertNotNil(Int(hourDigits), "Unexpected wake hour format: \(initialHourValue)")
        let midnightHour = usesMeridiem ? "12" : String(repeating: "0", count: hourDigits.count)
        hour.adjust(toPickerWheelValue: midnightHour)
        minute.adjust(toPickerWheelValue: "00")
        if usesMeridiem {
            let period = wheels.element(boundBy: 2)
            XCTAssertTrue(period.isHittable, picker.debugDescription)
            period.adjust(toPickerWheelValue: "AM")
            XCTAssertEqual(period.value as? String, "AM", picker.debugDescription)
        }
        let hourValue = try XCTUnwrap(hour.value as? String, picker.debugDescription)
        let minuteValue = try XCTUnwrap(minute.value as? String, picker.debugDescription)
        XCTAssertEqual(Int(hourValue.split(whereSeparator: \.isWhitespace).first ?? ""),
                       usesMeridiem ? 12 : 0, "Unexpected wake hour: \(hourValue)")
        XCTAssertEqual(Int(minuteValue.split(whereSeparator: \.isWhitespace).first ?? ""),
                       0, "Unexpected wake minute: \(minuteValue)")
        app.buttons["home.wake.save"].tap()
        XCTAssertFalse(app.buttons["Confirm and Save"].exists,
                       "An explicitly edited wake time must not use the untouched-time confirmation.")
        disappears(app.navigationBars["Morning wake"])
        dismissSavedPlanUpdate(in: app) {
            let rows = app.descendants(matching: .any).matching(identifier: "home.update.change")
            XCTAssertEqual(rows.count, 1)
            XCTAssertTrue(rows.firstMatch.label.contains("Morning wake"))
            XCTAssertFalse(rows.firstMatch.label.contains("→"))
        }
        disappears(app.buttons["home.wake.open"])
        screenshot("wake-hidden-after-save", app: app)
        try app.terminateAndWait()
        app.launchEnvironment["HOME_CARD_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts["TEST FIXTURE — NOT A PREDICTION"].existsOrWait(timeout: 10))
        XCTAssertFalse(app.buttons["home.wake.open"].exists)
    }
    func testFailedSaveKeepsEditorAndWakeCard() {
        let app = launch(failure: true)
        let open = app.buttons["home.wake.open"]
        tapVisibleRecordingCard(open, app: app)
        let editor = app.navigationBars["Morning wake"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        let save = app.buttons["home.wake.save"]
        XCTAssertTrue(save.hittableOrWait())
        save.tap()
        let confirm = app.buttons["Confirm and Save"]
        XCTAssertTrue(confirm.hittableOrWait())
        confirm.tap()
        let alert = app.alerts["Could not save wake time"]
        XCTAssertTrue(alert.existsOrWait(timeout: 5))
        let ok = alert.buttons["OK"]
        XCTAssertTrue(ok.hittableOrWait())
        ok.tap()
        disappears(alert)
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        let cancel = editor.buttons["home.wake.cancel"]
        XCTAssertTrue(cancel.hittableOrWait())
        cancel.tap()
        disappears(editor)
        XCTAssertTrue(open.hittableOrWait())
        XCTAssertFalse(app.staticTexts["home.update.status"].exists)
    }
    func testRevealWaitsInPlaceWhenAddBreakIsVisibleBeforeHitTestingIsReady() {
        // Frames from the iPhone SE Home screen, with the fixed tab bar excluded.
        let viewport = CGRect(x: 2, y: 48, width: 371, height: 543)
        let button = CGRect(x: 191.5, y: 119, width: 154.5, height: 46)
        let clipped = button.offsetBy(dx: 0, dy: 430)
        XCTAssertEqual(TestScrollViewport.revealAction(for: button, in: viewport, isHittable: false), .waitForHit)
        XCTAssertEqual(TestScrollViewport.revealAction(for: button, in: viewport, isHittable: true), .ready)
        XCTAssertEqual(TestScrollViewport.revealAction(for: clipped, in: viewport, isHittable: true), .scroll)
        XCTAssertEqual(TestScrollViewport.revealAction(for: clipped, in: viewport, minimumTapSize: 44,
                                                       isHittable: true), .scroll)
        XCTAssertEqual(TestScrollViewport.revealAction(for: clipped.offsetBy(dx: 0, dy: -2), in: viewport,
                                                       minimumTapSize: 44, isHittable: true), .ready)
    }

    func testConfirmedNapPreservesAddBreakNavigation() {
        let app = launch("confirmed-nap")
        let summary = app.descendants(matching: .any).matching(identifier: "home.plan.status").firstMatch
        XCTAssertTrue(summary.existsOrWait(timeout: 5))
        XCTAssertTrue(summary.label.contains("Sleeping now"))
        screenshot("confirmed-ongoing", app: app)
        let home = TestScrollViewport.home(app)
        let addBreak = home.scroll.buttons["home.plan.addBreak"]
        guard let viewport = home.reveal(addBreak) else { return }
        let frame = addBreak.frame
        XCTAssertTrue(viewport.contains(frame))
        XCTAssertGreaterThanOrEqual(min(frame.width, frame.height) + TestScrollViewport.coordinateTolerance, 44)
        XCTAssertTrue(addBreak.isEnabled)
        addBreak.tap()

        let editor = app.navigationBars["Add Awake Break"]
        let unavailable = app.alerts["Record unavailable"]
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            if unavailable.exists { break }
            if editor.exists { return }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        screenshot("confirmed-nap-add-break-failure", app: app)
        let reason = unavailable.exists ? "Record unavailable appeared." : "Add Awake Break did not open."
        XCTFail("\(reason)\n\(app.debugDescription)")
    }
    func testLargeDynamicTypeAndExistingRecordDestination() {
        let app = launch(large: true)
        screenshot("large-dynamic-type", app: app)
        let wake = app.buttons["home.wake.open"]
        TestScrollViewport.home(app).reveal(wake)
        screenshot("large-dynamic-type-wake", app: app)
        tapVisibleRecordingCard(wake, app: app)
        XCTAssertTrue(app.navigationBars["Morning wake"].existsOrWait(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.datePickers["home.wake.time"].exists)
        app.buttons["home.wake.cancel"].tap()
        disappears(app.navigationBars["Morning wake"])
        // The contextual Add Nap action opens the existing recording editor.
        let add = app.buttons["home.plan.addNap"]
        tapVisibleRecordingCard(add, app: app)
        XCTAssertTrue(app.navigationBars["Add Nap"].existsOrWait(timeout: 5))
    }
}
