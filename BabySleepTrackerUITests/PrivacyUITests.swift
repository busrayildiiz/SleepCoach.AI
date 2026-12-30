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
    }

    private func launchFixture() -> XCUIApplication {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        app.launch()
        let add = app.buttons["recording.addSleep"]
        XCTAssertTrue(add.existsOrWait(timeout: 5))
        XCTAssertTrue(add.isHittable || add.wait(for: \.isHittable, toEqual: true, timeout: 5))
        return app
    }

    private func tapWhenReady(_ button: XCUIElement, timeout: TimeInterval = 5,
                              file: StaticString = #filePath, line: UInt = #line) {
        guard button.existsOrWait(timeout: timeout),
              button.isHittable || button.wait(for: \.isHittable, toEqual: true, timeout: timeout) else {
            XCTFail("Control did not become hittable: \(button)", file: file, line: line)
            return
        }
        button.tap()
    }

    private func openSettings(in app: XCUIApplication, timeout: TimeInterval = 5) -> TestScrollViewport {
        tapWhenReady(app.buttons["Settings"], timeout: timeout)
        let scroll = app.scrollViews["settings.scroll"]
        XCTAssertTrue(scroll.existsOrWait(timeout: 5))
        return TestScrollViewport(app: app, scroll: scroll)
    }

    func testProfilePhotoSourcesFromSettingsAndEditor() {
        let app = launchFixture()
        let settings = openSettings(in: app)
        settings.tap(app.buttons["settings.photo"])
        XCTAssertTrue(app.buttons["Take Photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Choose from Library"].exists)
        tapWhenReady(app.buttons["Cancel"])
        XCTAssertTrue(app.buttons["Take Photo"].waitForNonExistence(timeout: 3))

        settings.tap(app.buttons["settings.editProfile"])
        tapWhenReady(app.buttons["profile.photo"])
        XCTAssertTrue(app.buttons["Take Photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Choose from Library"].exists)
    }

    private func openDeletion(in app: XCUIApplication) {
        openSettings(in: app).tap(app.buttons["deleteAllLocalData"])
        XCTAssertTrue(app.buttons["privacy.delete.confirm"].existsOrWait(timeout: 3))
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
        let history = TestScrollViewport(app: app, scroll: app.scrollViews["history.root"])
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
        XCTAssertTrue(waitUntilHittable(save))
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
        XCTAssertTrue(app.buttons["History"].existsOrWait(timeout: 10))
        app.buttons["History"].tap()
        let start = app.buttons["history.checkIn"]
        TestScrollViewport(app: app, scroll: app.scrollViews["history.root"]).reveal(start)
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
        XCTAssertTrue(waitUntilHittable(save))
        try captureCheckIn("review", app: app, dark: true)
        XCTAssertTrue(app.buttons["checkIn.edit.waking"].label.contains("Skipped"))
        XCTAssertTrue(app.buttons["checkIn.edit.outcome"].label.contains("Skipped"))
    }

    func testHistoryRangeDrillDownAndToday() {
        let app = launchFixture()
        tapWhenReady(app.buttons["History"])
        func capture(_ state: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "history-" + state
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let day = app.buttons["history.range.day"]
        XCTAssertTrue(waitUntilHittable(day))
        XCTAssertTrue(day.isSelected)
        XCTAssertTrue(app.buttons["history.overview.date"].existsOrWait(timeout: 5))
        XCTAssertTrue(app.buttons["history.checkIn"].exists)
        capture("day")
        tapWhenReady(app.buttons["history.range.week"])
        let bars = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.bar.'"))
        XCTAssertTrue(bars.firstMatch.existsOrWait(timeout: 5))
        XCTAssertEqual(bars.count, 7)
        XCTAssertFalse(app.buttons["history.week.coach"].exists)
        XCTAssertFalse(app.buttons["history.checkIn"].exists)
        capture("week")
        let date = bars.firstMatch.label
        tapWhenReady(bars.firstMatch)
        XCTAssertTrue(waitUntilHittable(day))
        XCTAssertTrue(day.isSelected)
        let strip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.strip.' AND label == %@", date))
        XCTAssertTrue(strip.firstMatch.existsOrWait(timeout: 5))
        XCTAssertTrue(strip.firstMatch.isSelected)
        XCTAssertTrue(app.buttons["history.records.nap"].existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["history.checkIn"].exists)
        capture("empty")
        tapWhenReady(app.buttons["history.range.month"])
        let monthDay = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.month.' AND label == %@", date)).firstMatch
        XCTAssertTrue(monthDay.existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["history.month.coach"].exists)
        capture("month")
        if !monthDay.isHittable { app.scrollViews["history.root"].swipeUp() }
        monthDay.tap()
        XCTAssertTrue(waitUntilHittable(strip.firstMatch))
        XCTAssertTrue(strip.firstMatch.isSelected)
        tapWhenReady(app.buttons["history.picker"])
        XCTAssertTrue(app.buttons["history.today"].existsOrWait(timeout: 5))
        if !app.buttons["history.today"].isHittable { app.swipeUp() }
        app.buttons["history.today"].tap()
        XCTAssertTrue(waitUntilHittable(day))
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

        tapWhenReady(app.buttons["History"])
        XCTAssertTrue(waitUntilHittable(weekRange), app.debugDescription)

        tapWhenReady(app.buttons["recording.addSleep"])
        let editor = app.navigationBars["Add Nap"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        tapWhenReady(app.buttons["recording.cancel"])
        let editorDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: editor
        )
        XCTAssertEqual(XCTWaiter.wait(for: [editorDismissed], timeout: 5), .completed)

        let weekView = app.buttons["history.week.period"]
        XCTAssertTrue(waitUntilHittable(weekRange), app.debugDescription)
        XCTAssertFalse(weekView.exists)
        weekRange.tap()
        XCTAssertTrue(waitUntilHittable(weekView), app.debugDescription)
        XCTAssertTrue(weekRange.isSelected)

        tapWhenReady(app.buttons["Home"])
        XCTAssertTrue(weekRange.waitForNonExistence(timeout: 5), app.debugDescription)
        tapWhenReady(app.buttons["History"])
        XCTAssertTrue(waitUntilHittable(weekView), app.debugDescription)
        XCTAssertTrue(weekRange.isSelected)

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
        while state != .notRunning && !backgroundStates.contains(state) && clock.now < deadline {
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
        guard addSleep.existsOrWait(timeout: 5),
              addSleep.isHittable || addSleep.wait(for: \.isHittable, toEqual: true, timeout: 5) else {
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
        if !addSleep.existsOrWait(timeout: 5) {
            fail("Expected Add Sleep to return after canceling Add Nap.")
        }
    }

    func testCloudReviewRequiresATapAndSeparatesLinkedBreaks() {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        app.launchEnvironment["RECORDING_REFERENCE_SCREENSHOTS"] = "1"
        app.launch()
        let settings = openSettings(in: app)
        let cloudButton = app.buttons["settings.cloud"]
        settings.tap(cloudButton)
        let navigation = app.navigationBars["Cloud & Family"]
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
        let cloud = TestScrollViewport(app: app, scroll: app.scrollViews["cloud.scroll"], navigation: navigation)
        let review = app.buttons["cloud.review"]
        let elements = app.descendants(matching: .any)
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertEqual(review.label, "Review local records")
        XCTAssertFalse(elements["cloud.sessions"].firstMatch.exists)
        cloud.tap(review)
        for (key, count) in [("sessions", "1"), ("breaks", "1"), ("wakes", "0")] {
            let row = elements["cloud." + key].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertEqual(row.value as? String, count)
        }
        XCTAssertEqual(review.label, "Refresh counts")
        let permission = elements["cloud.permission"].firstMatch
        XCTAssertTrue(permission.waitForExistence(timeout: 5))
        XCTAssertTrue(permission.label.contains("Off."))
        cloud.tap(review)
        XCTAssertEqual(elements["cloud.breaks"].firstMatch.value as? String, "1")
        XCTAssertFalse(elements["cloud.reviewFailure"].firstMatch.exists)
        tapWhenReady(app.buttons["cloud.done"])
        XCTAssertTrue(navigation.waitForNonExistence(timeout: 5))
        settings.tap(cloudButton)
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertEqual(review.label, "Review local records")
        XCTAssertFalse(elements["cloud.sessions"].firstMatch.exists)
    }

    func testDataHandlingExplanationIsReachableFromSettings() {
        let app = launchFixture()
        let settings = openSettings(in: app)
        let button = app.buttons["privacy.dataHandling"]
        let scroll = settings.scroll
        XCTAssertLessThanOrEqual(scroll.frame.maxY, app.buttons["recording.addSleep"].frame.minY,
                                 app.debugDescription)
        settings.tap(button)
        XCTAssertTrue(app.navigationBars["How Your Data Is Used"].existsOrWait(timeout: 5),
                      app.debugDescription)
        XCTAssertTrue(app.staticTexts["On this device"].exists)
        XCTAssertTrue(app.staticTexts["App preferences"].exists)
        XCTAssertFalse(app.staticTexts["3 members"].exists)
        tapWhenReady(app.buttons["privacy.dataHandling.done"])
        XCTAssertTrue(app.navigationBars["How Your Data Is Used"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(button.existsOrWait(timeout: 3))
    }

    func testCancellingDeletionKeepsExistingRecords() {
        let app = launchFixture()
        openDeletion(in: app)
        tapWhenReady(app.buttons["Cancel"])
        XCTAssertTrue(app.buttons["privacy.delete.confirm"].waitForNonExistence(timeout: 3))
        tapWhenReady(app.buttons["Home"])
        selectHomeSleepDay(Date().addingTimeInterval(-7200), in: app)
        let recordedDay = app.buttons["home.overview.details"]
        TestScrollViewport.home(app).tap(recordedDay)
        XCTAssertTrue(app.buttons["sleep.addBreak.11111111-1111-1111-1111-111111111111"]
            .existsOrWait(timeout: 5))
    }

    func testDeletionReturnsToLocalSetupAndRemainsDeletedAfterRelaunch() throws {
        let app = launchFixture()
        openDeletion(in: app)
        app.buttons["privacy.delete.confirm"].tap()
        XCTAssertTrue(app.buttons["profile.create"].existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["recording.addSleep"].exists)

        try app.terminateAndWait()
        app.launchEnvironment.removeValue(forKey: "RECORDING_UI_TESTS")
        // Legacy routing flags alone must never reopen a deleted/absent profile.
        app.launchArguments += ["-authComplete", "YES", "-onboardingComplete", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["profile.create"].existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["recording.addSleep"].exists)
        XCTAssertFalse(app.buttons["Continue with Apple"].exists)
        XCTAssertFalse(app.buttons["Continue with Google"].exists)

        app.buttons["profile.create"].tap()
        XCTAssertTrue(app.textFields["Your Name"].existsOrWait(timeout: 5))
        XCTAssertFalse(app.textFields["Email"].exists)
        XCTAssertFalse(app.secureTextFields["Password"].exists)
    }

    func testLiveAppearanceAndQuietHoursSurviveRelaunch() throws {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["DAYTIME_COVERAGE_UI_TESTS"] = "1"
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let appearance = app.buttons["settings.appearance.system"]
        let hours = app.buttons["settings.quietHours"]

        func openPreferences() -> TestScrollViewport {
            app.launch()
            let settings = openSettings(in: app, timeout: 8)
            settings.reveal(appearance)
            return settings
        }

        let viewport = openPreferences()

        func expectValue(_ element: XCUIElement, _ value: String) {
            let match = NSPredicate(format: "value == %@", value)
            let ready = XCTNSPredicateExpectation(predicate: match, object: element)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        }

        func choose(_ mode: String, effective: String) {
            let option = app.buttons["settings.appearance." + mode.lowercased()]
            viewport.tap(option)
            expectValue(option, effective)
            XCTAssertTrue(option.isSelected)
        }

        let systemReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value IN %@", ["Light", "Dark"] as NSArray), object: appearance)
        XCTAssertEqual(XCTWaiter.wait(for: [systemReady], timeout: 5), .completed)
        let system = try XCTUnwrap(appearance.value as? String)
        XCTAssertTrue(appearance.isSelected)
        choose("Light", effective: "Light")
        choose("Dark", effective: "Dark")
        choose("Light", effective: "Light")
        choose("Dark", effective: "Dark")
        choose("System", effective: system)
        choose("Light", effective: "Light")
        choose("System", effective: system)
        choose("Dark", effective: "Dark")

        viewport.tap(app.buttons["settings.appearance.custom"])
        XCTAssertTrue(app.buttons["settings.appearance.saveInterval"].waitForExistence(timeout: 3))
        tapWhenReady(app.buttons["Cancel"])
        XCTAssertTrue(app.buttons["settings.appearance.saveInterval"].waitForNonExistence(timeout: 5))
        expectValue(app.buttons["settings.appearance.dark"], "Dark")
        viewport.tap(app.buttons["settings.reminders"])
        XCTAssertTrue(app.switches["sleepcoach.reminder.nap"].waitForExistence(timeout: 3))
        tapWhenReady(app.buttons["Done"])
        XCTAssertTrue(app.navigationBars["Smart Reminders"].waitForNonExistence(timeout: 5))
        viewport.reveal(hours)
        expectValue(hours, "Off")
        for action in ["Cancel", "Save"] {
            viewport.tap(hours)
            let toggle = app.switches["quietHours.enabled"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 3))
            XCTAssertEqual(toggle.value as? String, "0")
            let control = toggle.switches.firstMatch
            tapWhenReady(control.exists ? control : toggle)
            expectValue(toggle, "1")
            tapWhenReady(app.navigationBars["Quiet Hours"].buttons[action])
            let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                      object: app.navigationBars["Quiet Hours"])
            XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        }
        let saved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS '10:00' AND value CONTAINS '7:00'"), object: hours)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 5), .completed)
        let summary = try XCTUnwrap(hours.value as? String)
        try app.terminateAndWait()
        app.launchEnvironment["DAYTIME_COVERAGE_RESET"] = "0"
        let restored = openPreferences()
        expectValue(app.buttons["settings.appearance.dark"], "Dark")
        restored.reveal(hours)
        expectValue(hours, summary)
    }
}
