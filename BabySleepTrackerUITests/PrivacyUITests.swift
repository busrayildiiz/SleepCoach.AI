import XCTest
import UIKit

@MainActor
final class PrivacyUITests: XCTestCase {
    /// CI runs this first so a shared startup crash stops the job before dozens
    /// of unrelated UI cases each spend time waiting for the same missing app.
    func testLaunchShowsHome() {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        addTeardownBlock {
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "STARTUP-TEST-ONLY-home"
            screenshot.lifetime = .keepAlways
            self.add(screenshot)
        }
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        let addSleep = app.buttons["recording.addSleep"]
        XCTAssertTrue(addSleep.existsOrWait(timeout: 5))
        // The accessibility tree can expose the button before Home accepts taps.
        XCTAssertTrue(addSleep.isHittable || addSleep.wait(for: \.isHittable, toEqual: true, timeout: 10),
                      "Add Sleep appeared but did not become hittable after launch. App state: \(app.state)")
        XCTAssertFalse(app.otherElements["protectedDataUnavailable"].exists)
        XCTAssertFalse(app.buttons["introduction.next"].exists)
    }

    private func launchFixture(contentSize: UIContentSizeCategory? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize.rawValue]
        }
        app.launch()
        XCTAssertTrue(app.buttons["recording.addSleep"].hittableOrWait(timeout: 10), app.debugDescription)
        return app
    }

    private func openDeletion(in app: XCUIApplication) {
        app.buttons["Settings"].tap()
        let scroll = app.scrollViews["settings.scroll"]
        let button = app.buttons["deleteAllLocalData"]
        XCTAssertTrue(scroll.existsOrWait(timeout: 5))
        for _ in 0..<8 {
            if button.exists && button.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(button.hittableOrWait())
        button.tap()
        XCTAssertTrue(app.buttons["privacy.delete.confirm"].hittableOrWait())
    }

    /// Check the rendered surface, not just the preference used by the fixture.
    private func captureCheckIn(_ name: String, app: XCUIApplication, dark: Bool) throws {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "daily-check-in-" + (dark ? "dark-" : "light-") + name
        attachment.lifetime = .keepAlways
        add(attachment)

        let image = try XCTUnwrap(shot.image.cgImage)
        let size = 32
        let context = try XCTUnwrap(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        let buffer = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let pixels = UnsafeBufferPointer(start: buffer, count: size * size).sorted()
        let median = pixels[pixels.count / 2]
        XCTAssertEqual(median < 128, dark, "Wrong appearance in \(name), median brightness \(median)")
        XCTAssertGreaterThan(Int(pixels.last!) - Int(pixels.first!), 30, "Blank screen in \(name)")
    }

    func testTodayCheckInAnswersBackSkipReviewAndReopen() throws {
        let app = launchFixture()
        app.buttons["History"].tap()
        let history = TestScrollViewport.history(app)
        let page = TestScrollViewport(app: app, scroll: app.scrollViews["checkIn.scroll"])
        let start = app.buttons["history.checkIn"]
        func tap(_ id: String, capture: String? = nil) throws {
            let button = app.buttons["checkIn." + id]
            XCTAssertTrue(button.existsOrWait(timeout: 5))
            page.reveal(button)
            if let capture { try captureCheckIn(capture, app: app, dark: false) }
            button.tap()
        }
        history.reveal(start)
        try captureCheckIn("invitation", app: app, dark: false)
        start.tap()
        try tap("answer.easy", capture: "settling")
        try tap("back")
        try tap("answer.difficult")
        try tap("answer.moreFeeds", capture: "feeding")
        XCTAssertTrue(app.buttons["checkIn.answer.extraAtSleep"].existsOrWait(timeout: 5))
        try tap("skip", capture: "closeness")
        try tap("answer.movement", capture: "practice")
        try tap("answer.normalDay", capture: "routine")
        try tap("answer.resettled", capture: "waking")
        try tap("answer.wokeContent", capture: "outcome")
        try tap("edit.settling", capture: "review")
        try tap("answer.easy")
        let save = app.buttons["checkIn.save"]
        XCTAssertTrue(save.hittableOrWait())
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        history.reveal(start)
        try captureCheckIn("saved", app: app, dark: false)
        start.tap()
        let row = app.buttons["checkIn.edit.settling"]
        XCTAssertTrue(row.existsOrWait(timeout: 5))
        XCTAssertTrue(row.label.contains("Easily"))
        XCTAssertTrue(app.buttons["checkIn.edit.closeness"].label.contains("Skipped"))
    }

    func testDailyCheckInDarkModeWithoutNaps() throws {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        app.launchEnvironment["TODAY_PLAN_UI_TESTS"] = "1"
        app.launchEnvironment["TODAY_PLAN_SCENARIO"] = "empty"
        app.launchEnvironment["TODAY_PLAN_DARK"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["History"].hittableOrWait(timeout: 10))
        app.buttons["History"].tap()
        let start = app.buttons["history.checkIn"]
        TestScrollViewport.history(app).reveal(start)
        try captureCheckIn("invitation", app: app, dark: true)
        start.tap()
        let page = TestScrollViewport(app: app, scroll: app.scrollViews["checkIn.scroll"])
        for choice in ["difficult", "moreFeeds", "extraAllDay", "bothSkills", "normalDay"] {
            let button = app.buttons["checkIn.answer." + choice]
            XCTAssertTrue(button.existsOrWait(timeout: 5))
            page.reveal(button)
            try captureCheckIn(choice, app: app, dark: true)
            button.tap()
        }
        let skip = app.buttons["checkIn.skipNaps"]
        XCTAssertTrue(skip.existsOrWait(timeout: 5))
        page.reveal(skip)
        try captureCheckIn("skip-naps", app: app, dark: true)
        skip.tap()
        let save = app.buttons["checkIn.save"]
        XCTAssertTrue(save.hittableOrWait())
        try captureCheckIn("review", app: app, dark: true)
        XCTAssertTrue(app.buttons["checkIn.edit.waking"].label.contains("Skipped"))
        XCTAssertTrue(app.buttons["checkIn.edit.outcome"].label.contains("Skipped"))
    }

    func testHistoryRangeDrillDownAndToday() {
        let app = launchFixture()
        app.buttons["History"].tap()
        func capture(_ state: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "history-" + state
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let day = app.buttons["history.range.day"]
        XCTAssertTrue(day.hittableOrWait())
        XCTAssertTrue(day.isSelected)
        XCTAssertTrue(app.buttons["history.overview.date"].existsOrWait(timeout: 5))
        XCTAssertTrue(app.buttons["history.checkIn"].exists)
        capture("day")
        app.buttons["history.range.week"].tap()
        let bars = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.bar.'"))
        XCTAssertTrue(bars.firstMatch.existsOrWait(timeout: 5))
        XCTAssertEqual(bars.count, 7)
        let defaultWeek = bars.allElementsBoundByIndex.map(\.identifier)
        app.buttons["history.range.month"].tap()
        XCTAssertTrue(app.buttons["history.month.today"].existsOrWait(timeout: 5))
        app.buttons["history.range.week"].tap()
        XCTAssertTrue(bars.firstMatch.existsOrWait(timeout: 5))
        XCTAssertEqual(bars.allElementsBoundByIndex.map(\.identifier), defaultWeek)
        XCTAssertFalse(app.buttons["history.week.coach"].exists)
        XCTAssertFalse(app.buttons["history.checkIn"].exists)
        capture("week")
        app.buttons["history.week.average"].tap()
        let summaryDone = app.buttons["history.summary.done"]
        XCTAssertTrue(summaryDone.hittableOrWait())
        XCTAssertTrue(app.navigationBars["Week summary"].exists)
        summaryDone.tap()
        XCTAssertTrue(summaryDone.waitForNonExistence(timeout: 5))
        XCTAssertTrue(bars.firstMatch.hittableOrWait())
        let date = bars.firstMatch.label
        bars.firstMatch.tap()
        XCTAssertTrue(day.wait(for: \.isSelected, toEqual: true, timeout: 5))
        let strip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.strip.' AND label == %@", date))
        XCTAssertTrue(strip.firstMatch.existsOrWait(timeout: 5))
        XCTAssertTrue(strip.firstMatch.isSelected)
        XCTAssertTrue(app.buttons["history.records.nap"].existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["history.checkIn"].exists)
        capture("empty")
        app.buttons["history.range.month"].tap()
        let monthDay = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.month.' AND label == %@", date)).firstMatch
        TestScrollViewport.history(app).reveal(monthDay)
        XCTAssertTrue(monthDay.existsOrWait(timeout: 5))
        XCTAssertTrue(monthDay.isSelected)
        XCTAssertFalse(app.buttons["history.month.coach"].exists)
        capture("month")
        monthDay.tap()
        XCTAssertTrue(strip.firstMatch.existsOrWait(timeout: 5))
        XCTAssertTrue(strip.firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["history.picker"].hittableOrWait())
        app.buttons["history.picker"].tap()
        let today = app.buttons["history.today"]
        XCTAssertTrue(today.existsOrWait(timeout: 5))
        if !today.isHittable {
            app.scrollViews.containing(.button, identifier: "history.today").firstMatch.swipeUp()
        }
        XCTAssertTrue(today.hittableOrWait())
        today.tap()
        XCTAssertTrue(today.waitForNonExistence(timeout: 5))
        XCTAssertTrue(day.existsOrWait(timeout: 5))
        XCTAssertTrue(day.isSelected)
        let current = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.strip.' AND selected == true")).firstMatch
        XCTAssertTrue(current.existsOrWait(timeout: 5))
        XCTAssertNotEqual(current.label, date)
    }

    func testRecordingEditorReturnsToHistoryTab() {
        let app = launchFixture()
        let weekRange = app.buttons["history.range.week"]
        XCTAssertFalse(weekRange.exists, app.debugDescription)
        XCTAssertFalse(app.buttons["privacy.dataHandling"].exists, app.debugDescription)

        app.buttons["History"].tap()
        XCTAssertTrue(weekRange.hittableOrWait(), app.debugDescription)

        app.buttons["recording.addSleep"].tap()
        let editor = app.navigationBars["Add Nap"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        let cancel = app.buttons["recording.cancel"]
        XCTAssertTrue(cancel.hittableOrWait())
        cancel.tap()
        let editorDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: editor
        )
        XCTAssertEqual(XCTWaiter.wait(for: [editorDismissed], timeout: 5), .completed)

        let weekView = app.buttons["history.week.period"]
        XCTAssertTrue(weekRange.hittableOrWait(), app.debugDescription)
        XCTAssertFalse(weekView.exists)
        weekRange.tap()
        XCTAssertTrue(weekView.hittableOrWait(), app.debugDescription)

        app.buttons["Home"].tap()
        XCTAssertTrue(weekRange.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["home.plan.status"].existsOrWait(timeout: 5), app.debugDescription)
        app.buttons["History"].tap()
        // History rebuilds its content on activation. Do not reselect Week to mask a lost selection.
        XCTAssertTrue(weekView.hittableOrWait(timeout: 10), app.debugDescription)
        XCTAssertTrue(weekRange.isSelected, app.debugDescription)

        // Check the top content and bottom tab bar on both simulator sizes.
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "history-tab-after-recording-dismissal"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testBackgroundRoundTripRestoresUsablePrivateScreens() {
        let app = launchFixture()
        let addSleep = app.buttons["recording.addSleep"]
        let clock = ContinuousClock()
        let started = clock.now
        var observations: [String] = []

        func observeState(_ phase: String) -> XCUIApplication.State {
            let state = app.state
            observations.append("+\(started.duration(to: clock.now)) \(phase): \(state)")
            return state
        }

        func fail(_ reason: String, file: StaticString = #filePath, line: UInt = #line) {
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Privacy round-trip failure screen"
            screenshot.lifetime = .keepAlways
            add(screenshot)

            let state = observeState("at failure")
            let report = "\(reason) Elapsed \(started.duration(to: clock.now)).\n" + observations.joined(separator: "\n")
            let trace = XCTAttachment(string: report)
            trace.name = "Privacy round-trip application states"
            trace.lifetime = .keepAlways
            add(trace)
            if state == .runningForeground {
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = "Privacy round-trip accessibility hierarchy"
                hierarchy.lifetime = .keepAlways
                add(hierarchy)
            }
            XCTFail(report, file: file, line: line)
        }

        guard app.wait(for: .runningForeground, timeout: 5), addSleep.exists, addSleep.isHittable,
              observeState("before Home") == .runningForeground else {
            fail("Expected the app in the foreground with a hittable Add Sleep control before pressing Home.")
            return
        }
        XCUIDevice.shared.press(.home)
        let backgroundWaitStarted = clock.now
        let deadline = backgroundWaitStarted.advanced(by: .seconds(10))
        let backgroundStates: [XCUIApplication.State] = [.runningBackground, .runningBackgroundSuspended]
        var state = observeState("after Home")
        while !backgroundStates.contains(state) && clock.now < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            state = observeState("after Home")
        }
        guard backgroundStates.contains(state) else {
            fail("No background state observed in \(backgroundWaitStarted.duration(to: clock.now)) after pressing Home.")
            return
        }

        app.activate()
        guard app.wait(for: .runningForeground, timeout: 5) else {
            fail("Expected the app to return to the foreground after activation.")
            return
        }
        _ = observeState("after activation")
        guard addSleep.hittableOrWait() else {
            fail("Expected a hittable Add Sleep control after activation.")
            return
        }
        guard !app.otherElements["privacy.windowCover"].exists else {
            fail("The privacy cover is still present after activation.")
            return
        }
        addSleep.tap()
        guard app.navigationBars["Add Nap"].existsOrWait(timeout: 5) else {
            fail("Expected Add Sleep to open Add Nap after activation.")
            return
        }
        app.buttons["recording.cancel"].tap()
        if !app.navigationBars["Add Nap"].waitForNonExistence(timeout: 5) || !addSleep.hittableOrWait() {
            fail("Expected Add Sleep to return after canceling Add Nap.")
        }
    }

    func testDataHandlingExplanationIsReachableFromSettings() {
        let app = launchFixture()
        app.buttons["Settings"].tap()
        let button = app.buttons["privacy.dataHandling"]
        let scroll = app.scrollViews["settings.scroll"]
        XCTAssertTrue(scroll.existsOrWait(timeout: 5), app.debugDescription)
        XCTAssertLessThanOrEqual(scroll.frame.maxY, app.buttons["recording.addSleep"].frame.minY,
                                 app.debugDescription)
        for _ in 0..<8 {
            if button.exists && button.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(button.hittableOrWait())
        button.tap()
        XCTAssertTrue(app.navigationBars["How Your Data Is Used"].existsOrWait(timeout: 5),
                      app.debugDescription)
        XCTAssertTrue(app.staticTexts["On this device"].exists)
        XCTAssertTrue(app.staticTexts["App preferences"].exists)
        XCTAssertFalse(app.staticTexts["3 members"].exists)
        app.buttons["privacy.dataHandling.done"].tap()
        XCTAssertTrue(app.navigationBars["How Your Data Is Used"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(button.hittableOrWait())
    }

    func testCancellingDeletionKeepsExistingRecords() {
        let app = launchFixture()
        openDeletion(in: app)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["privacy.delete.confirm"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Home"].hittableOrWait())
        app.buttons["Home"].tap()
        XCTAssertTrue(app.staticTexts["home.plan.status"].existsOrWait(timeout: 5))
        selectHomeSleepDay(Date().addingTimeInterval(-7200), in: app)
        let recordedDay = app.buttons["home.overview.details"]
        TestScrollViewport.home(app).reveal(recordedDay)
        recordedDay.tap()
        XCTAssertTrue(app.buttons["sleep.addBreak.11111111-1111-1111-1111-111111111111"]
            .existsOrWait(timeout: 5))
    }

    func testOnlyANewProfileGetsTheSkippableDayIntroduction() throws {
        // Larger text uses manual pacing. Skip stays available even on slow simulators.
        let app = launchFixture(contentSize: .extraLarge)
        openDeletion(in: app)
        app.buttons["privacy.delete.confirm"].tap()

        func captureSetup(_ step: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "ONBOARDING-" + step
            shot.lifetime = .keepAlways
            add(shot)
        }

        func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
            let button = app.buttons[id]
            XCTAssertTrue(button.hittableOrWait(timeout: 10), "Cannot tap \(id)", file: file, line: line)
            button.tap()
        }

        func enter(_ name: String, field: String) {
            let input = app.textFields[field]
            XCTAssertTrue(input.hittableOrWait(timeout: 10), "Cannot reach \(field)")
            input.tap()
            input.typeText(name + "\n")
            tap("Continue")
        }
        tap("profile.create")
        enter("Alex", field: "Your Name")
        enter("Sam", field: "Baby Name")
        XCTAssertTrue(app.staticTexts["A typical day"].existsOrWait(timeout: 5))
        XCTAssertTrue(app.datePickers["profile.usualWake"].existsOrWait(timeout: 5))
        XCTAssertTrue(app.datePickers["profile.usualBedtime"].existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["Create Profile"].exists)
        captureSetup("usual-times")

        tap("Back")
        let baby = app.textFields["Baby Name"]
        XCTAssertTrue(baby.hittableOrWait())
        XCTAssertEqual(baby.value as? String, "Sam")
        tap("Continue")
        XCTAssertTrue(app.staticTexts["A typical day"].existsOrWait(timeout: 5))
        tap("Continue")
        tap("Create Profile")

        let skip = app.buttons["introduction.skip"]
        XCTAssertTrue(skip.hittableOrWait(timeout: 10))
        XCTAssertFalse(app.buttons["recording.addSleep"].exists)
        captureSetup("one-day")
        skip.tap()
        XCTAssertTrue(skip.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["home.tour.open"].hittableOrWait(timeout: 10))
        captureSetup("first-home-tour")
        tap("home.tour.skip")
        XCTAssertTrue(app.buttons["recording.addSleep"].hittableOrWait(timeout: 10))
        try app.terminateAndWait()
        app.launchEnvironment.removeValue(forKey: "RECORDING_UI_TESTS")
        app.launch()
        XCTAssertTrue(app.buttons["recording.addSleep"].hittableOrWait(timeout: 10))
        let greeting = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "home.greeting", "Alex"
        )).firstMatch
        XCTAssertTrue(greeting.existsOrWait(timeout: 5), "Home did not restore the saved parent name.")
        XCTAssertFalse(app.buttons["introduction.next"].exists)
        XCTAssertFalse(app.buttons["home.tour.skip"].exists)
        XCTAssertFalse(app.buttons["home.tour.open"].exists)
    }

    func testDeletionReturnsToLocalSetupAndRemainsDeletedAfterRelaunch() throws {
        let app = launchFixture()
        openDeletion(in: app)
        app.buttons["privacy.delete.confirm"].tap()
        XCTAssertTrue(app.buttons["profile.create"].hittableOrWait(timeout: 10))
        XCTAssertFalse(app.buttons["recording.addSleep"].exists)

        try app.terminateAndWait()
        app.launchEnvironment.removeValue(forKey: "RECORDING_UI_TESTS")
        // Legacy routing flags alone must never reopen a deleted/absent profile.
        app.launchArguments += ["-authComplete", "YES", "-onboardingComplete", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["profile.create"].hittableOrWait(timeout: 10))
        XCTAssertFalse(app.buttons["recording.addSleep"].exists)
        XCTAssertFalse(app.buttons["Continue with Apple"].exists)
        XCTAssertFalse(app.buttons["Continue with Google"].exists)

        app.buttons["profile.create"].tap()
        XCTAssertTrue(app.textFields["Your Name"].existsOrWait(timeout: 5))
        XCTAssertFalse(app.textFields["Email"].exists)
        XCTAssertFalse(app.secureTextFields["Password"].exists)
    }
}
