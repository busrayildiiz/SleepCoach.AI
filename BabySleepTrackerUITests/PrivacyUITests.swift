import XCTest
import UIKit

@MainActor
final class PrivacyUITests: XCTestCase {
    /// CI runs this first so a shared startup crash stops the job before dozens
    /// of unrelated UI cases each spend time waiting for the same missing app.
    func testLaunchShowsHome() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        addTeardownBlock {
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "STARTUP-TEST-ONLY-home"
            screenshot.lifetime = .keepAlways
            self.add(screenshot)
        }
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(app.buttons["recording.addSleep"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["recording.addSleep"].isHittable)
        XCTAssertFalse(app.otherElements["protectedDataUnavailable"].exists)
    }

    private func launchFixture() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["recording.addSleep"].waitForExistence(timeout: 5))
        return app
    }

    func testProfilePhotoSourcesFromSettingsAndEditor() {
        let app = launchFixture()
        app.buttons["Settings"].tap()
        let avatar = app.buttons["settings.photo"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        avatar.tap()
        XCTAssertTrue(app.buttons["Take Photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Choose from Library"].exists)
        app.buttons["Cancel"].tap()

        app.buttons["settings.editProfile"].tap()
        let editPhoto = app.buttons["profile.photo"]
        XCTAssertTrue(editPhoto.waitForExistence(timeout: 5))
        editPhoto.tap()
        XCTAssertTrue(app.buttons["Take Photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Choose from Library"].exists)
    }

    private func openDeletion(in app: XCUIApplication) {
        app.buttons["Settings"].tap()
        let scroll = app.scrollViews["settings.scroll"]
        let button = app.buttons["deleteAllLocalData"]
        for _ in 0..<8 {
            if button.exists && button.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(button.isHittable)
        button.tap()
        XCTAssertTrue(app.buttons["privacy.delete.confirm"].waitForExistence(timeout: 3))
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
            XCTAssertTrue(button.waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.buttons["checkIn.answer.extraAtSleep"].waitForExistence(timeout: 5))
        try tap("skip", capture: "closeness")
        try tap("answer.movement", capture: "practice")
        try tap("answer.normalDay", capture: "routine")
        try tap("answer.resettled", capture: "waking")
        try tap("answer.wokeContent", capture: "outcome")
        try tap("edit.settling", capture: "review")
        try tap("answer.easy")
        let save = app.buttons["checkIn.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.isHittable)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        history.reveal(start)
        try captureCheckIn("saved", app: app, dark: false)
        start.tap()
        let row = app.buttons["checkIn.edit.settling"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Easily"))
        XCTAssertTrue(app.buttons["checkIn.edit.closeness"].label.contains("Skipped"))
    }

    func testDailyCheckInDarkModeWithoutNaps() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        app.launchEnvironment["TODAY_PLAN_UI_TESTS"] = "1"
        app.launchEnvironment["TODAY_PLAN_SCENARIO"] = "empty"
        app.launchEnvironment["TODAY_PLAN_DARK"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 10))
        app.buttons["History"].tap()
        let start = app.buttons["history.checkIn"]
        TestScrollViewport(app: app, scroll: app.scrollViews["history.root"]).reveal(start)
        try captureCheckIn("invitation", app: app, dark: true)
        start.tap()
        let page = TestScrollViewport(app: app, scroll: app.scrollViews["checkIn.scroll"])
        for choice in ["difficult", "moreFeeds", "extraAllDay", "bothSkills", "normalDay"] {
            let button = app.buttons["checkIn.answer." + choice]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            page.reveal(button)
            try captureCheckIn(choice, app: app, dark: true)
            button.tap()
        }
        let skip = app.buttons["checkIn.skipNaps"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        page.reveal(skip)
        try captureCheckIn("skip-naps", app: app, dark: true)
        skip.tap()
        let save = app.buttons["checkIn.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.isHittable)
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
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        XCTAssertTrue(day.isSelected)
        XCTAssertTrue(app.buttons["history.overview.date"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["history.checkIn"].exists)
        capture("day")
        app.buttons["history.range.week"].tap()
        let bars = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.bar.'"))
        XCTAssertTrue(bars.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(bars.count, 7)
        XCTAssertFalse(app.buttons["history.week.coach"].exists)
        XCTAssertFalse(app.buttons["history.checkIn"].exists)
        capture("week")
        let date = bars.firstMatch.label
        bars.firstMatch.tap()
        XCTAssertTrue(day.isSelected)
        let strip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.strip.' AND label == %@", date))
        XCTAssertTrue(strip.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(strip.firstMatch.isSelected)
        XCTAssertTrue(app.buttons["history.records.nap"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["history.checkIn"].exists)
        capture("empty")
        app.buttons["history.range.month"].tap()
        let monthDay = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.month.' AND label == %@", date)).firstMatch
        XCTAssertTrue(monthDay.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["history.month.coach"].exists)
        capture("month")
        if !monthDay.isHittable { app.scrollViews["history.root"].swipeUp() }
        monthDay.tap()
        XCTAssertTrue(strip.firstMatch.isSelected)
        app.buttons["history.picker"].tap()
        XCTAssertTrue(app.buttons["history.today"].waitForExistence(timeout: 5))
        if !app.buttons["history.today"].isHittable { app.swipeUp() }
        app.buttons["history.today"].tap()
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        XCTAssertTrue(day.isSelected)
        let current = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.strip.' AND selected == true")).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        XCTAssertNotEqual(current.label, date)
    }

    func testRecordingEditorReturnsToHistoryTab() {
        let app = launchFixture()
        let weekRange = app.buttons["history.range.week"]
        XCTAssertFalse(weekRange.exists, app.debugDescription)
        XCTAssertFalse(app.buttons["privacy.dataHandling"].exists, app.debugDescription)

        app.buttons["History"].tap()
        XCTAssertTrue(weekRange.waitForExistence(timeout: 5))
        XCTAssertTrue(weekRange.isHittable, app.debugDescription)

        app.buttons["recording.addSleep"].tap()
        let editor = app.navigationBars["Add Nap"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        app.buttons["recording.cancel"].tap()
        let editorDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: editor
        )
        XCTAssertEqual(XCTWaiter.wait(for: [editorDismissed], timeout: 5), .completed)

        let weekView = app.buttons["history.week.period"]
        XCTAssertFalse(weekView.exists)
        XCTAssertTrue(weekRange.isHittable)
        weekRange.tap()
        XCTAssertTrue(weekView.waitForExistence(timeout: 5))
        XCTAssertTrue(weekView.isHittable)

        app.buttons["Home"].tap()
        XCTAssertFalse(weekRange.exists, app.debugDescription)
        app.buttons["History"].tap()
        XCTAssertTrue(weekView.waitForExistence(timeout: 5))
        XCTAssertTrue(weekView.isHittable)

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
        guard addSleep.waitForExistence(timeout: 5), addSleep.isHittable else {
            fail("Expected a hittable Add Sleep control after activation.")
            return
        }
        guard !app.otherElements["privacy.windowCover"].exists else {
            fail("The privacy cover is still present after activation.")
            return
        }
        addSleep.tap()
        guard app.navigationBars["Add Nap"].waitForExistence(timeout: 5) else {
            fail("Expected Add Sleep to open Add Nap after activation.")
            return
        }
        app.buttons["recording.cancel"].tap()
        if !addSleep.waitForExistence(timeout: 5) {
            fail("Expected Add Sleep to return after canceling Add Nap.")
        }
    }

    func testCloudReviewRequiresATapAndSeparatesLinkedBreaks() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        app.launchEnvironment["RECORDING_REFERENCE_SCREENSHOTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
        app.buttons["Settings"].tap()

        let settings = TestScrollViewport(app: app, scroll: app.scrollViews["settings.scroll"])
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
        app.buttons["cloud.done"].tap()
        XCTAssertTrue(navigation.waitForNonExistence(timeout: 5))
        settings.tap(cloudButton)
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertEqual(review.label, "Review local records")
        XCTAssertFalse(elements["cloud.sessions"].firstMatch.exists)
    }

    func testDataHandlingExplanationIsReachableFromSettings() {
        let app = launchFixture()
        app.buttons["Settings"].tap()
        let button = app.buttons["privacy.dataHandling"]
        let scroll = app.scrollViews["settings.scroll"]
        XCTAssertTrue(scroll.exists, app.debugDescription)
        XCTAssertLessThanOrEqual(scroll.frame.maxY, app.buttons["recording.addSleep"].frame.minY,
                                 app.debugDescription)
        for _ in 0..<8 {
            if button.exists && button.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(button.isHittable)
        button.tap()
        XCTAssertTrue(app.navigationBars["How Your Data Is Used"].waitForExistence(timeout: 5),
                      app.debugDescription)
        XCTAssertTrue(app.staticTexts["On this device"].exists)
        XCTAssertTrue(app.staticTexts["App preferences"].exists)
        XCTAssertFalse(app.staticTexts["3 members"].exists)
        app.buttons["privacy.dataHandling.done"].tap()
        XCTAssertTrue(button.waitForExistence(timeout: 3))
    }

    func testCancellingDeletionKeepsExistingRecords() {
        let app = launchFixture()
        openDeletion(in: app)
        app.buttons["Cancel"].tap()
        app.buttons["Home"].tap()
        selectHomeSleepDay(Date().addingTimeInterval(-7200), in: app)
        let recordedDay = app.buttons["home.overview.details"]
        for _ in 0..<8 {
            if recordedDay.exists && recordedDay.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(recordedDay.isHittable)
        recordedDay.tap()
        XCTAssertTrue(app.buttons["sleep.addBreak.11111111-1111-1111-1111-111111111111"]
            .waitForExistence(timeout: 5))
    }

    func testDeletionReturnsToLocalSetupAndRemainsDeletedAfterRelaunch() {
        let app = launchFixture()
        openDeletion(in: app)
        app.buttons["privacy.delete.confirm"].tap()
        XCTAssertTrue(app.buttons["profile.create"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["recording.addSleep"].exists)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "RECORDING_UI_TESTS")
        // Legacy routing flags alone must never reopen a deleted/absent profile.
        app.launchArguments += ["-authComplete", "YES", "-onboardingComplete", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["profile.create"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["recording.addSleep"].exists)
        XCTAssertFalse(app.buttons["Continue with Apple"].exists)
        XCTAssertFalse(app.buttons["Continue with Google"].exists)

        app.buttons["profile.create"].tap()
        XCTAssertTrue(app.textFields["Your Name"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["Email"].exists)
        XCTAssertFalse(app.secureTextFields["Password"].exists)
    }
}

@MainActor
final class SettingsPreferencesUITests: XCTestCase {
    func testLiveAppearanceAndQuietHoursSurviveRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DAYTIME_COVERAGE_UI_TESTS"] = "1"
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let viewport = TestScrollViewport(app: app, scroll: app.scrollViews["settings.scroll"])
        let appearance = app.buttons["settings.appearance.system"]
        let hours = app.buttons["settings.quietHours"]

        func openPreferences() {
            app.launch()
            let settings = app.buttons["Settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 8))
            settings.tap()
            viewport.reveal(appearance)
        }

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

        openPreferences()
        let system = (appearance.value as? String)?.hasSuffix("Dark") == true ? "Dark" : "Light"
        expectValue(appearance, system)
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
        app.buttons["Cancel"].tap()
        expectValue(app.buttons["settings.appearance.dark"], "Dark")
        viewport.tap(app.buttons["settings.reminders"])
        XCTAssertTrue(app.switches["sleepcoach.reminder.nap"].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        viewport.reveal(hours)
        expectValue(hours, "Off")
        for action in ["Cancel", "Save"] {
            viewport.tap(hours)
            let toggle = app.switches["quietHours.enabled"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 3))
            XCTAssertEqual(toggle.value as? String, "0")
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            app.buttons[action].tap()
            let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                      object: app.navigationBars["Quiet Hours"])
            XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        }
        let summary = hours.value as? String
        XCTAssertTrue(summary?.contains("10:00") == true && summary?.contains("7:00") == true)
        app.terminate()
        app.launchEnvironment["DAYTIME_COVERAGE_RESET"] = "0"
        openPreferences()
        expectValue(app.buttons["settings.appearance.dark"], "Dark")
        viewport.reveal(hours)
        expectValue(hours, summary ?? "")
    }
}
