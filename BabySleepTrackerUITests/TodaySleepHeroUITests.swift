import XCTest

@MainActor
final class TodaySleepHeroUITests: XCTestCase {
    private func launch(_ scenario: String, live: Bool = false, sameDaySave: Bool = false, large: Bool = false, dark: Bool = false,
                        nightStartsToday: Bool = false, xxl: Bool = false, historicalNightStart: Date? = nil, cardReference: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1" // Existing offline LLM agent.
        app.launchEnvironment["SLEEP_HERO_UI_TESTS"] = "1"
        app.launchEnvironment["SLEEP_HERO_SCENARIO"] = scenario
        if sameDaySave { app.launchEnvironment["SLEEP_HERO_SAME_DAY_SAVE"] = "1" }
        if live || sameDaySave { app.launchEnvironment["SLEEP_HERO_LIVE_CLOCK"] = "1" }
        if nightStartsToday { app.launchEnvironment["SLEEP_HERO_NIGHT_STARTS_TODAY"] = "1" }
        if dark { app.launchEnvironment["SLEEP_HERO_DARK"] = "1" }
        if xxl { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"] }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        if cardReference {
            app.launchEnvironment["SLEEP_HERO_CARD_REFERENCES"] = "1"
            app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
            if !large && !xxl { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"] }
        }
        if let historicalNightStart {
            app.launchEnvironment["SLEEP_HERO_HISTORICAL_NIGHT_START"] = String(historicalNightStart.timeIntervalSince1970)
        }
        app.launch()
        XCTAssertTrue(app.staticTexts["TEST FIXTURE — NOT A PREDICTION"].existsOrWait(timeout: 10))
        return app
    }
    private func capture(_ name: String, app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "HERO-TEST-ONLY-\(name)"
        image.lifetime = .keepAlways
        add(image)
    }
    private func reveal(_ element: XCUIElement, app: XCUIApplication, aboveSave: Bool = false) {
        for _ in 0..<8 {
            let window = app.windows.firstMatch.frame
            let tab = app.buttons["recording.addSleep"]
            // Even a disabled Save footer can cover the middle of a large confirmation row.
            let bottom = aboveSave ? app.buttons["recording.save"].frame.minY - 12 :
                (tab.exists && tab.isHittable ? tab.frame.minY : window.maxY)
            let visible = CGRect(x: window.minX, y: window.minY + 44, width: window.width,
                                 height: max(0, bottom - window.minY - 44))
            let frame = element.exists ? element.frame : .null
            if !frame.isNull && element.isHittable {
                if aboveSave ? visible.contains(frame) : visible.contains(CGPoint(x: frame.midX, y: frame.midY)) { return }
            }
            // Keep large-type hero actions reachable on SE without overshooting them.
            let distance = frame.isNull ? visible.height : frame.midY - visible.midY
            let step = min(abs(distance), visible.height * 0.4)
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: visible.midX, dy: visible.midY))
            start.press(forDuration: 0.05,
                        thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance < 0 ? step : -step)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTFail("Hero action is not reachable")
    }

    private func tapHomeButton(_ identifier: String, app: XCUIApplication) {
        TestScrollViewport.home(app).tap(app.buttons[identifier])
    }

    private func dismissed(_ navigation: XCUIElement) {
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: navigation)], timeout: 5), .completed)
    }

    private func roundTripThroughBackground(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let backgroundStates: [XCUIApplication.State] = [.runningBackground, .runningBackgroundSuspended]
        func waitForBackground() -> XCUIApplication.State {
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            var state = app.state
            while !backgroundStates.contains(state) && ContinuousClock.now < deadline {
                if state == .notRunning { break }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
                state = app.state
            }
            return state
        }

        guard app.state == .runningForeground else {
            XCTFail("Expected the app in the foreground before pressing Home.", file: file, line: line)
            return
        }
        XCUIDevice.shared.press(.home)
        var state = waitForBackground()
        // Home can leave the simulator in the app after a save. Switch apps without restarting the sleep session.
        if state == .runningForeground {
            print("Home left the app in the foreground. Switching to Settings.")
            let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
            settings.activate()
            guard settings.wait(for: .runningForeground, timeout: 5) else {
                XCTFail("Settings did not reach the foreground. Sleep app state: \(app.state)", file: file, line: line)
                return
            }
            state = waitForBackground()
        }
        guard backgroundStates.contains(state) else {
            XCTFail("Expected a running or suspended background app. State: \(state)", file: file, line: line)
            return
        }
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), "Expected the app to return to the foreground.",
                      file: file, line: line)
    }

    private func assertUpdateFeedback(_ app: XCUIApplication, screenshot: String) {
        dismissSavedPlanUpdate(in: app) {
            assertCenteredPlanUpdate(in: app, blocking: app.buttons["recording.addSleep"])
            capture(screenshot, app: app)
        }
    }

    func testCoachReasoningKeepsCurrentSleepSeparateFromAnObservedEnd() {
        let app = launch("coachNapActive", live: true, dark: true)
        app.buttons["AI Coach"].tap()
        XCTAssertTrue(app.staticTexts["coach.currentSleep"].existsOrWait(timeout: 5))
        XCTAssertEqual(app.staticTexts["coach.currentSleep"].label, "Sleeping now")
        XCTAssertFalse(app.staticTexts["coach.nextSleep"].exists)
        capture("coach-current-sleep", app: app)
        app.buttons["Reasoning"].tap()
        XCTAssertTrue(app.staticTexts["MEDICAL EVIDENCE"].existsOrWait(timeout: 5))
        let context = app.staticTexts["coach.reasoning.context"]
        reveal(context, app: app)
        XCTAssertTrue(context.label.contains("still sleeping"))
        XCTAssertFalse(app.staticTexts["coach.reasoning.details"].exists)
        capture("coach-reasoning-active", app: app)
    }

    func testLiveNapAppearsInHistoryBeforeBedtimeAndStopsOnFinish() {
        let app = launch("napActive", live: true)
        let finish = app.buttons["home.plan.finishNap"]
        XCTAssertTrue(finish.existsOrWait(timeout: 5))
        app.buttons["History"].tap()
        // The fixture starts 72 minutes ago and can belong to yesterday.
        let owner = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'history.strip.' AND value CONTAINS 'Day in progress'"
        )).firstMatch
        XCTAssertTrue(owner.existsOrWait(timeout: 5))
        if !owner.isSelected { owner.tap() }
        let segment = app.buttons["history.arc.22222222-2222-2222-2222-222222222222"]
        let total = app.buttons["history.overview.total"]
        XCTAssertTrue(segment.existsOrWait(timeout: 5))
        XCTAssertTrue(total.label.contains("Live"), total.label)
        XCTAssertFalse(app.buttons["history.overview.review"].exists)
        capture("history-live-nap", app: app)

        app.buttons["Home"].tap()
        tapHomeButton("home.plan.finishNap", app: app)
        let editor = app.navigationBars["Finish Nap"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        app.buttons["recording.save"].tap()
        dismissed(editor)
        assertUpdateFeedback(app, screenshot: "history-finish-nap-update")
        app.buttons["History"].tap()
        XCTAssertTrue(segment.existsOrWait(timeout: 5))
        XCTAssertFalse(total.label.contains("Live"), total.label)
        XCTAssertFalse(total.label.contains("Unavailable"), total.label)
    }

    func testNapEndRequiresSaveAndBreakKeepsParentRoute() {
        let app = launch("napActive", sameDaySave: true)
        let finish = app.buttons["home.plan.finishNap"]
        XCTAssertTrue(finish.existsOrWait(timeout: 5))
        XCTAssertEqual(finish.label, "Finish Nap")
        reveal(finish, app: app)
        finish.tap()
        XCTAssertTrue(app.navigationBars["Finish Nap"].existsOrWait(timeout: 5))
        let endTime = app.datePickers["home.nap.end.time"]
        XCTAssertFalse(endTime.exists)
        XCTAssertTrue(app.buttons["home.nap.end.earlier"].exists)
        XCTAssertTrue(app.buttons["home.nap.end.later"].exists)
        TestScrollViewport.recording(app, title: "Finish Nap", prefix: "home.nap", saveID: "recording.save")
            .tap(app.buttons["home.nap.end.edit"])
        XCTAssertTrue(endTime.existsOrWait(timeout: 5))
        XCTAssertTrue(app.datePickers["home.nap.end.date"].exists)
        XCTAssertTrue(app.staticTexts["home.nap.start"].exists)
        XCTAssertFalse(app.buttons["recording.start.edit"].exists, "Quick completion keeps the original nap start.")
        app.buttons["home.nap.cancel"].tap()
        dismissed(app.navigationBars["Finish Nap"])
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "home.plan.status").firstMatch.label.contains("Sleeping now"))
        XCTAssertFalse(app.staticTexts["home.update.status"].exists)
        tapHomeButton("home.plan.addBreak", app: app)
        XCTAssertTrue(app.navigationBars["Add Awake Break"].existsOrWait(timeout: 5))
        app.buttons["recording.cancel"].tap()
        dismissed(app.navigationBars["Add Awake Break"])
        reveal(finish, app: app)
        finish.tap()
        XCTAssertTrue(app.navigationBars["Finish Nap"].existsOrWait(timeout: 5))
        let save = app.buttons["recording.save"]
        XCTAssertEqual(save.label, "Save End Time")
        XCTAssertTrue(save.isHittable)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        dismissed(app.navigationBars["Finish Nap"])
        assertUpdateFeedback(app, screenshot: "finish-nap-update-light")
        let completed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Awake now"),
            object: app.descendants(matching: .any).matching(identifier: "home.plan.status").firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 5), .completed)
        XCTAssertFalse(app.buttons["home.plan.finishNap"].exists)
        tapHomeButton("home.overview.details", app: app)
        let addBreak = app.buttons["sleep.addBreak.22222222-2222-2222-2222-222222222222"]
        XCTAssertTrue(addBreak.existsOrWait(timeout: 5))
        revealDayDetail(addBreak, app: app)
        XCTAssertTrue(addBreak.isHittable)
        addBreak.tap()
        let breakEditor = app.navigationBars["Add Awake Break"]
        XCTAssertTrue(breakEditor.existsOrWait(timeout: 5))
        app.buttons["recording.cancel"].tap()
        dismissed(breakEditor)
        XCTAssertTrue(addBreak.exists)
    }

    func testFinishNapSheetRemainsUsableInDarkModeAtAccessibilitySize() {
        let app = launch("napActive", sameDaySave: true, large: true, dark: true)
        let finish = app.buttons["home.plan.finishNap"]
        reveal(finish, app: app)
        finish.tap()
        XCTAssertTrue(app.navigationBars["Finish Nap"].existsOrWait(timeout: 5))
        let picker = app.datePickers["home.nap.end.time"]
        XCTAssertTrue(picker.existsOrWait(timeout: 5))
        TestScrollViewport.recording(app, title: "Finish Nap", prefix: "home.nap", saveID: "recording.save")
            .reveal(picker)
        XCTAssertTrue(picker.isHittable)
        XCTAssertTrue(app.staticTexts["home.nap.end.selection"].exists)
        capture("finish-nap-dark-accessibility-xxxl", app: app)

        let save = app.buttons["recording.save"]
        XCTAssertTrue(save.isHittable)
        XCTAssertTrue(save.isEnabled)
        XCTAssertGreaterThanOrEqual(save.frame.height, 44)
        save.tap()
        dismissed(app.navigationBars["Finish Nap"])
        assertUpdateFeedback(app, screenshot: "finish-nap-update-dark-accessibility")
        let completed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Awake now"),
            object: app.descendants(matching: .any).matching(identifier: "home.plan.status").firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 5), .completed)
        XCTAssertFalse(finish.exists)
    }
    func testMorningPromptAndAccessibleAddNapNavigation() {
        let app = launch("morningUnconfirmed", large: true)
        let confirm = app.buttons["home.wake.open"]
        reveal(confirm, app: app)
        capture("morning-large-type", app: app)
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Morning Wake"].existsOrWait(timeout: 5))
        XCTAssertTrue(app.staticTexts["home.wake.date"].exists)
        app.buttons["home.wake.cancel"].tap()
        dismissed(app.navigationBars["Morning Wake"])
        XCTAssertTrue(app.buttons["home.wake.open"].exists)
        let nap = app.buttons["home.plan.addNap"]
        reveal(nap, app: app)
        nap.tap()
        XCTAssertTrue(app.navigationBars["Add Nap"].existsOrWait(timeout: 5))
    }

    func testBedtimeRecordNightCancelAndCompletedSave() {
        let app = launch("bedtimeRoutine", sameDaySave: true)
        let record = app.buttons["home.plan.event.bedtime"]
        reveal(record, app: app)
        record.tap()
        XCTAssertTrue(app.navigationBars["Add Night Sleep"].existsOrWait(timeout: 5))
        XCTAssertTrue(app.buttons["recording.end.edit"].exists)
        app.buttons["recording.cancel"].tap()
        dismissed(app.navigationBars["Add Night Sleep"])
        XCTAssertTrue(record.existsOrWait(timeout: 5), "Cancel must leave the routine cue unchanged.")
        reveal(record, app: app)
        record.tap()
        XCTAssertTrue(app.navigationBars["Add Night Sleep"].existsOrWait(timeout: 5))
        let save = app.buttons["recording.save"]
        reveal(save, app: app)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        dismissed(app.navigationBars["Add Night Sleep"])
        dismissSavedPlanUpdate(in: app)
        let summary = app.descendants(matching: .any).matching(identifier: "home.plan.status").firstMatch
        let confirmed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Awake now"), object: summary)
        XCTAssertEqual(XCTWaiter.wait(for: [confirmed], timeout: 5), .completed)
        XCTAssertFalse(record.exists)
        XCTAssertFalse(app.buttons["home.plan.endSleep"].exists)
    }

    func testBedtimeOngoingSaveAndForegroundPreserveConfirmedState() {
        let app = launch("bedtimeRoutine", live: true, large: true)
        let home = app.scrollViews["home.scroll"]
        let record = home.buttons["home.plan.event.bedtime"]
        let status = home.staticTexts["home.plan.status"]
        let endSleep = home.buttons["home.plan.endSleep"]
        func assertActiveNight(_ phase: String, file: StaticString = #filePath, line: UInt = #line) {
            let active = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND label CONTAINS %@", "Sleeping now · Night sleep"), object: status)
            guard XCTWaiter.wait(for: [active], timeout: 10) == .completed else {
                capture("bedtime-active-night-failure", app: app)
                XCTFail("Expected an ongoing night \(phase).\n\(app.debugDescription)", file: file, line: line)
                return
            }
            XCTAssertTrue(endSleep.exists, "Expected End Sleep \(phase).", file: file, line: line)
            XCTAssertFalse(record.exists, "Record Night should be gone \(phase).", file: file, line: line)
        }

        roundTripThroughBackground(app)
        XCTAssertTrue(record.existsOrWait(timeout: 5), "Foreground refresh must retain the eligible routine cue.")
        TestScrollViewport.home(app).reveal(record)
        capture("bedtime-routine-large-type", app: app)
        tapHomeButton("home.plan.event.bedtime", app: app)
        XCTAssertTrue(app.navigationBars["Add Night Sleep"].existsOrWait(timeout: 5), app.debugDescription)
        let ongoing = app.switches["recording.ongoing"]
        // The switch is the final control above the fixed Save footer.
        // A partially covered SwiftUI row can still report itself as hittable.
        let form = app.scrollViews.containing(.switch, identifier: "recording.ongoing").firstMatch
        XCTAssertTrue(form.existsOrWait(timeout: 5))
        for _ in 0..<4 {
            if ongoing.isHittable && ongoing.frame.maxY <= app.buttons["recording.save"].frame.minY - 12 { break }
            form.swipeUp()
        }
        XCTAssertTrue(ongoing.isHittable)
        XCTAssertLessThanOrEqual(ongoing.frame.maxY, app.buttons["recording.save"].frame.minY - 12)
        XCTAssertEqual(ongoing.value as? String, "0")
        let bounds = form.frame.intersection(app.windows.firstMatch.frame)
        let bottom = min(bounds.maxY, app.buttons["recording.save"].frame.minY - 12)
        let viewport = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width,
                              height: max(0, bottom - bounds.minY))
        XCTAssertTrue(setVisibleSwitch(ongoing, to: true, in: viewport),
                      "Still Sleeping must turn on using the visible native switch above Save.")
        XCTAssertEqual(ongoing.value as? String, "1")
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["recording.end.edit"])
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed)
        let save = app.buttons["recording.save"]
        reveal(save, app: app)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        dismissed(app.navigationBars["Add Night Sleep"])
        dismissSavedPlanUpdate(in: app)
        assertActiveNight("after saving")
        roundTripThroughBackground(app)
        assertActiveNight("after returning to the foreground")
        capture("bedtime-confirmed-night-large-type", app: app)
    }
}

extension TodaySleepHeroUITests {
    private func finishNightAndVerifyCanonicalWake(large: Bool) {
        // This fixture seeds only an ongoing night. The actual Home End Sleep Save
        // must create the wake; no preconstructed completed/wake pair is supplied.
        let app = launch("nightActive", live: true, large: large)
        tapHomeButton("home.plan.endSleep", app: app)
        let editor = app.navigationBars["Edit Night Sleep"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["recording.date.edit"].exists)
        XCTAssertFalse(app.buttons["recording.start.edit"].exists)
        XCTAssertFalse(app.buttons["recording.kind.nap"].exists)
        XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "Sleep duration")
        XCTAssertTrue(app.buttons["recording.end.edit"].exists)
        capture(large ? "edit-night-end-large" : "edit-night-end", app: app)
        let save = app.buttons["recording.save"]
        reveal(save, app: app)
        XCTAssertTrue(save.isEnabled); save.tap()
        dismissed(editor)
        dismissSavedPlanUpdate(in: app)
        let summary = app.descendants(matching: .any).matching(identifier: "home.plan.status").firstMatch
        let morning = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Awake now"), object: summary)
        XCTAssertEqual(XCTWaiter.wait(for: [morning], timeout: 5), .completed)
        XCTAssertFalse(app.buttons["home.wake.open"].exists)
        let wake = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "home.plan.event.record:", "wake")).firstMatch
        TestScrollViewport.home(app).reveal(wake)
        XCTAssertTrue(wake.exists)
        XCTAssertFalse(app.staticTexts["Good morning! ☀️"].exists,
                       "Home still shows the standalone Wake Up card after recording the wake.")
        capture(large ? "night-completed-canonical-wake-large" : "night-completed-canonical-wake", app: app)
    }
    func testHomeEndNightCreatesRecordedCanonicalWake() {
        finishNightAndVerifyCanonicalWake(large: false)
    }
    func testHomeEndNightCreatesCanonicalWakeAtAccessibilitySize() {
        finishNightAndVerifyCanonicalWake(large: true)
    }
}

extension TodaySleepHeroUITests {
    func testHomeEndNightStillSleepingConfirmsWithoutRecordingWake() {
        let app = launch("nightActive", live: true, large: true, nightStartsToday: true)
        let end = app.buttons["home.plan.endSleep"]
        reveal(end, app: app); end.tap()
        let editor = app.navigationBars["Edit Night Sleep"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        let ongoing = app.switches["recording.ongoing"]
        reveal(ongoing, app: app)
        XCTAssertEqual(ongoing.value as? String, "0")
        XCTAssertTrue(ongoing.isEnabled)
        XCTAssertTrue(ongoing.isHittable)
        ongoing.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -20, dy: 0)).tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: ongoing)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        let save = app.buttons["recording.save"]
        reveal(save, app: app); XCTAssertTrue(save.isEnabled); save.tap()

        let home = app.scrollViews.containing(.staticText, identifier: "TEST FIXTURE — NOT A PREDICTION").firstMatch
        let summary = home.descendants(matching: .any).matching(identifier: "home.plan.status").firstMatch
        var actualLabel: String?
        func fail(_ reason: String, file: StaticString = #filePath, line: UInt = #line) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = "Still Sleeping failure screen"
            image.lifetime = .keepAlways
            add(image)
            let label = actualLabel ?? (summary.exists ? summary.label : "<unavailable>")
            let hierarchy = XCTAttachment(string: "Home summary label: \(label)\n\n\(app.debugDescription)")
            hierarchy.name = "Still Sleeping failure accessibility hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            XCTFail("\(reason) Home summary label: \(label)", file: file, line: line)
        }

        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: editor)
        guard XCTWaiter.wait(for: [closed], timeout: 5) == .completed,
              app.wait(for: .runningForeground, timeout: 5),
              home.existsOrWait(timeout: 10), summary.existsOrWait(timeout: 5) else {
            fail("The Home summary did not become accessible after closing the night editor.")
            return
        }
        let label = summary.label
        actualLabel = label
        guard label.contains("Sleeping now · Night sleep"), home.buttons["home.plan.endSleep"].exists else {
            fail("Expected an ongoing night and the End Sleep action on Home.")
            return
        }
        capture("night-still-sleeping-no-wake-large", app: app)

        // The active night’s owning day still has no recorded morning wake in this fixture.
        tapHomeButton("home.overview.details", app: app)
        let wake = app.descendants(matching: .any).matching(identifier: "history.day.wake").firstMatch
        guard app.navigationBars["Day detail"].existsOrWait(timeout: 5),
              wake.existsOrWait(timeout: 5),
              wake.label.contains("No wake recorded") else {
            fail("Expected today's sleep records to show that the wake was not recorded.")
            return
        }
        XCTAssertTrue(wake.label.contains("No wake recorded"), wake.label)
        XCTAssertFalse(wake.label.contains("Verified"))
        XCTAssertFalse(app.buttons["history.wake.review"].exists)
    }
}

extension TodaySleepHeroUITests {
    private func revealDayDetail(_ element: XCUIElement, app: XCUIApplication, requiresTap: Bool = true) {
        let scroll = app.scrollViews["history.day.scroll"]
        XCTAssertTrue(scroll.existsOrWait(timeout: 5))
        let window = app.windows.firstMatch
        let nav = app.navigationBars["Day detail"]
        for _ in 0..<8 {
            let foreground = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND hittable == true"), object: nav.buttons["Done"])
            guard XCTWaiter.wait(for: [foreground], timeout: 3) == .completed else {
                capture("day-detail-scroll-presented-unexpected-screen", app: app)
                XCTFail("Scrolling left Day detail: \(app.debugDescription)")
                return
            }
            let bounds = window.frame
            let area = bounds.intersection(scroll.frame)
            let top = nav.exists ? max(area.minY, nav.frame.maxY) : area.minY
            let viewport = CGRect(x: area.minX, y: top, width: area.width, height: max(0, area.maxY - top))
            guard !viewport.isEmpty, !viewport.isNull, element.exists else { break }
            let frame = element.frame
            let visible = requiresTap ? viewport.contains(CGPoint(x: frame.midX, y: frame.midY)) : viewport.contains(frame)
            if visible && (!requiresTap || element.isHittable) { return }
            let distance = frame.midY - viewport.midY
            let step = min(max(30, abs(distance)), viewport.height * 0.55)
            let startY = viewport.minY + viewport.height * (distance < 0 ? 0.18 : 0.82)
            // Use the scroll content margin so a navigation drag cannot begin on a row action.
            let start = window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: viewport.minX + 8 - bounds.minX, dy: startY - bounds.minY))
            start.press(forDuration: 0.01,
                        thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance < 0 ? step : -step)),
                        withVelocity: .default, thenHoldForDuration: 0)
        }
        capture("day-detail-target-unreachable", app: app)
        XCTFail("Day Detail element was unreachable: \(element)\n\(app.debugDescription)")
    }

    func testDayDetailShowsUnknownNetForAnOngoingNapAtLargeTextSize() {
        let app = launch("napNetUnknown", live: true, large: true)
        tapHomeButton("home.overview.details", app: app)
        let suffix = "22222222-2222-2222-2222-222222222222"
        let unknown = app.staticTexts["sleep.netSleepUnknown." + suffix]
        XCTAssertTrue(unknown.existsOrWait(timeout: 5))
        XCTAssertEqual(unknown.label, "Net sleep unknown")
        XCTAssertFalse(app.staticTexts["sleep.netSleep." + suffix].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "history.day.planning").firstMatch.exists)
        revealDayDetail(unknown, app: app, requiresTap: false)
        capture("ongoing-nap-unknown-net-xxxl", app: app)
        let addBreak = app.buttons["sleep.addBreak." + suffix]
        revealDayDetail(addBreak, app: app)
        XCTAssertTrue(addBreak.isHittable)
        capture("day-detail-ongoing-actions-xxxl", app: app)
        let review = app.buttons["daytimeReview.open"]
        revealDayDetail(review, app: app)
        XCTAssertTrue(review.isHittable)
        capture("day-detail-today-review-link-xxxl", app: app)
    }

    func testHistoricalPickerCancelPreservesConfirmationAndAcceptedRevertClearsIt() throws {
        let app = launch("staleNight", live: true)
        let review = app.buttons["home.plan.endSleep"]
        reveal(review, app: app)
        review.tap()
        let confirmation = app.buttons["recording.end.confirm"]
        let end = app.buttons["recording.end.edit"]
        let save = app.buttons["recording.save"]
        XCTAssertTrue(confirmation.existsOrWait(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        reveal(confirmation, app: app, aboveSave: true)
        confirmation.tap()
        XCTAssertTrue(save.isEnabled, "The unchanged endpoint can be explicitly confirmed.")

        reveal(end, app: app)
        end.tap()
        let picker = app.datePickers["recording.end.time"]
        XCTAssertTrue(picker.existsOrWait(timeout: 5))
        let minute = picker.pickerWheels.element(boundBy: 1)
        let original = try selectedMinute(in: minute)
        let other = original == 15 ? "45" : "15"
        minute.adjust(toPickerWheelValue: other)
        app.buttons["recording.time.cancel"].tap()
        dismissed(app.navigationBars["End time"])
        XCTAssertTrue(save.isEnabled)

        reveal(end, app: app)
        end.tap()
        XCTAssertTrue(picker.existsOrWait(timeout: 5))
        XCTAssertEqual(try selectedMinute(in: minute), original)
        minute.adjust(toPickerWheelValue: other)
        minute.adjust(toPickerWheelValue: String(format: "%02d", original))
        XCTAssertEqual(try selectedMinute(in: minute), original)
        app.buttons["recording.time.done"].tap()
        dismissed(app.navigationBars["End time"])
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(confirmation.isEnabled)
    }

    func testHistoricalCompletionPersistsNightAndWakeAfterSelectingDateThenTime() throws {
        try completeHistoricalNight(timeFirst: false)
    }

    func testHistoricalCompletionPersistsNightAndWakeAfterSelectingTimeThenDateAtAccessibilitySize() throws {
        try completeHistoricalNight(timeFirst: true)
    }

    private func completeHistoricalNight(timeFirst: Bool) throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let wakeDay = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let startDay = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: wakeDay))
        let start = try XCTUnwrap(calendar.date(bySettingHour: 20, minute: 12, second: 0, of: startDay))
        let wakeTime = try XCTUnwrap(calendar.date(bySettingHour: 7, minute: 21, second: 0, of: wakeDay))
        let reviewTime = try XCTUnwrap(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: wakeDay))
        let app = launch("staleNight", live: true, xxl: timeFirst, historicalNightStart: start)
        let review = app.buttons["home.plan.endSleep"]
        reveal(review, app: app)
        review.tap()

        let editor = app.navigationBars["Edit Night Sleep"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["recording.start.edit"].exists)
        XCTAssertTrue(app.staticTexts[recordingTimestamp(start, calendar: calendar)].exists)
        let save = app.buttons["recording.save"]
        XCTAssertFalse(save.isEnabled)
        let end = app.buttons["recording.end.edit"]
        reveal(end, app: app)
        end.tap()

        let datePicker = app.datePickers["recording.end.date"]
        XCTAssertTrue(datePicker.existsOrWait(timeout: 5))
        if timeFirst {
            let beforeDateChange = try XCTUnwrap(calendar.date(bySettingHour: 7, minute: 21, second: 0, of: today))
            selectMorningTime(in: app, expected: recordingTimestamp(beforeDateChange, calendar: calendar))
        }
        selectHistoricalDate(wakeDay, from: today, calendar: calendar, in: app)
        let expected = recordingTimestamp(wakeTime, calendar: calendar)
        if !timeFirst { selectMorningTime(in: app, expected: expected) }
        let selection = app.staticTexts["recording.end.selection"]
        XCTAssertEqual(selection.label, expected)
        app.buttons["recording.time.done"].tap()
        dismissed(app.navigationBars["End time"])
        XCTAssertEqual(end.value as? String, expected)
        XCTAssertFalse(save.isEnabled)

        let confirmation = app.buttons["recording.end.confirm"]
        reveal(confirmation, app: app, aboveSave: true)
        XCTAssertTrue(confirmation.isEnabled)
        confirmation.tap()
        let confirmed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Observed end confirmed"), object: confirmation)
        XCTAssertEqual(XCTWaiter.wait(for: [confirmed], timeout: 5), .completed)
        XCTAssertEqual(confirmation.label, "Observed end confirmed")
        XCTAssertFalse(confirmation.isEnabled)
        reveal(save, app: app)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        dismissed(editor)
        dismissSavedPlanUpdate(in: app)
        dismissed(review)

        try app.terminateAndWait()
        app.launchEnvironment["SLEEP_HERO_RESET"] = "0"
        app.launchEnvironment["SLEEP_HERO_HISTORICAL_REVIEW_TIME"] = String(reviewTime.timeIntervalSince1970)
        app.launch()
        XCTAssertTrue(app.staticTexts["TEST FIXTURE — NOT A PREDICTION"].existsOrWait(timeout: 10))
        XCTAssertFalse(app.buttons["home.plan.endSleep"].exists)

        let wakes = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "home.plan.event.record:", "Morning wake"))
        let wake = wakes.firstMatch
        reveal(wake, app: app)
        XCTAssertEqual(wakes.count, 1)
        XCTAssertTrue(wake.label.contains("07:21"), wake.label)
        let overviewDay = app.staticTexts["home.overview.date"]
        XCTAssertTrue(overviewDay.label.contains(wakeDay.formatted(.dateTime.day().month(.wide))))

        tapHomeButton("home.plan.date", app: app)
        let previous = app.buttons["home.date.yesterday"]
        XCTAssertTrue(previous.existsOrWait(timeout: 5))
        previous.tap()
        tapHomeButton("home.overview.details", app: app)
        XCTAssertTrue(app.navigationBars["Day detail"].existsOrWait(timeout: 5))
        let selectedDay = app.staticTexts["history.day.date"]
        XCTAssertTrue(selectedDay.existsOrWait(timeout: 5))
        let dateStyle = Date.FormatStyle(date: .omitted, time: .omitted, locale: .current,
                                         calendar: calendar, timeZone: calendar.timeZone)
        XCTAssertEqual(selectedDay.label, startDay.formatted(dateStyle.weekday(.abbreviated).day().month(.abbreviated).year()),
                       "The completed night must stay on its original Sleep Day after relaunch.")
        let nightID = "22222222-2222-2222-2222-222222222222"
        let night = app.descendants(matching: .any).matching(identifier: "history.sleep.record.\(nightID)").firstMatch
        XCTAssertTrue(night.existsOrWait(timeout: 5))
        revealDayDetail(night, app: app)
        let timeStyle = dateStyle.hour().minute()
        XCTAssertTrue(night.label.contains("\(start.formatted(timeStyle))–\(wakeTime.formatted(timeStyle))"), night.label)
        XCTAssertTrue(night.label.contains("Ends \(wakeDay.formatted(dateStyle.day().month(.abbreviated)))"), night.label)
        XCTAssertFalse(night.label.contains("End unconfirmed"), night.label)
        let editNight = app.buttons["history.sleep.edit.\(nightID)"]
        XCTAssertTrue(editNight.exists)
        XCTAssertEqual(editNight.label, "Edit Night sleep")
        capture(timeFirst ? "historical-time-first-persisted" : "historical-date-first-persisted", app: app)
    }

    private func selectMorningTime(in app: XCUIApplication, expected: String) {
        let wheels = app.datePickers["recording.end.time"].pickerWheels
        let hours = wheels.element(boundBy: 0)
        reveal(hours, app: app)
        // A wheel may still be decelerating when adjust returns on compact
        // devices. Let each selection settle before moving the next wheel.
        func select(_ wheel: XCUIElement, _ target: String) {
            for _ in 0..<2 {
                wheel.adjust(toPickerWheelValue: target)
                let ready = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "value == %@ OR value BEGINSWITH %@", target, target + " "),
                    object: wheel)
                if XCTWaiter.wait(for: [ready], timeout: 3) == .completed { return }
            }
            XCTFail("The time picker did not settle on \(target). Current value: \(String(describing: wheel.value))")
        }
        // Scrolling through 12 can flip AM/PM. Finish both before setting minutes.
        select(hours, "7")
        if wheels.count == 3 { select(wheels.element(boundBy: 2), "AM") }

        // The wheel can report 21 before the editor has received the final value.
        // Verify the bound timestamp before leaving the time picker or changing days.
        let minutes = wheels.element(boundBy: 1)
        let selection = app.staticTexts["recording.end.selection"]
        for attempt in 0..<2 {
            if attempt == 1 { select(minutes, "15") } // Force a fresh value change.
            select(minutes, "21")
            let applied = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", expected), object: selection)
            if XCTWaiter.wait(for: [applied], timeout: 5) == .completed { return }
        }
        XCTFail("Expected the editor to show \(expected) after time selection, got \(selection.label).")
    }

    private func selectedMinute(in wheel: XCUIElement) throws -> Int {
        let value = try XCTUnwrap(wheel.value as? String, "The minute wheel did not report a value.")
        let number = value.split(whereSeparator: \.isWhitespace).first.flatMap { Int($0) }
        return try XCTUnwrap(number.flatMap { (0...59).contains($0) ? $0 : nil },
                            "Expected a minute from 0 through 59 in the wheel value '\(value)'.")
    }

    private func waitUntilHittable(_ element: XCUIElement) -> Bool {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: element)
        return XCTWaiter.wait(for: [ready], timeout: 5) == .completed
    }

    private func selectHistoricalDate(_ date: Date, from initialDay: Date, calendar: Calendar, in app: XCUIApplication) {
        let datePicker = app.datePickers["recording.end.date"]
        reveal(datePicker, app: app)
        let control = datePicker.buttons.firstMatch
        if control.exists && control.isHittable {
            control.tap()
        } else {
            datePicker.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        let previousMonthID = "DatePicker.PreviousMonth"
        let popover = app.datePickers.containing(.button, identifier: previousMonthID).firstMatch
        if !calendar.isDate(date, equalTo: initialDay, toGranularity: .month) {
            let previousMonth = popover.buttons[previousMonthID]
            guard waitUntilHittable(previousMonth) else {
                XCTFail("The opened calendar's previous-month button is unreachable. \(app.debugDescription)")
                return
            }
            previousMonth.tap()
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        let label = formatter.string(from: date)
        let day = popover.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        guard waitUntilHittable(day) else {
            XCTFail("The opened calendar's '\(label)' button is unreachable. \(app.debugDescription)")
            return
        }
        day.tap()
        if popover.exists {
            let dismissPopup = app.buttons["PopoverDismissRegion"].firstMatch
            if dismissPopup.exists && dismissPopup.isHittable { dismissPopup.tap() }
            dismissed(popover)
        }
    }

    private func recordingTimestamp(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let zone = calendar.timeZone.abbreviation(for: date) ?? calendar.timeZone.identifier
        return "\(formatter.string(from: date)) \(zone)"
    }

    func testStaleNightCanBeReviewedLaterOrConfirmedWithoutAnElapsedTimer() {
        let app = launch("staleNight", live: true, xxl: true)
        let review = app.buttons["home.plan.endSleep"]
        XCTAssertTrue(review.existsOrWait(timeout: 5))
        XCTAssertEqual(review.label, "Review end")
        XCTAssertEqual(app.staticTexts["home.plan.focus.value"].label, "End unconfirmed")
        reveal(review, app: app)
        review.tap()

        let editor = app.navigationBars["Edit Night Sleep"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["recording.start.edit"].exists)
        XCTAssertFalse(app.buttons["recording.date.edit"].exists)
        XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "End unconfirmed")
        XCTAssertEqual(app.staticTexts["recording.duration"].label, "–")
        XCTAssertFalse(app.buttons["recording.save"].isEnabled)
        let deferReview = app.buttons["recording.cancel"]
        XCTAssertEqual(deferReview.label, "Review later")
        deferReview.tap()
        dismissed(editor)
        XCTAssertTrue(review.exists)

        reveal(review, app: app)
        review.tap()
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        let ongoing = app.switches["recording.ongoing"]
        reveal(ongoing, app: app)
        ongoing.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -20, dy: 0)).tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: ongoing)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        let save = app.buttons["recording.save"]
        reveal(save, app: app)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        dismissed(editor)

        let summary = app.descendants(matching: .any).matching(identifier: "home.plan.status").firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Sleeping now · Night sleep"), object: summary)], timeout: 5), .completed)
        XCTAssertEqual(app.staticTexts["home.plan.focus.value"].label, "Unavailable")
        XCTAssertEqual(app.buttons["home.plan.endSleep"].label, "End Sleep")
        XCTAssertFalse(app.buttons["home.wake.open"].exists)
        capture("stale-night-still-sleeping-xxl", app: app)
        app.buttons["AI Coach"].tap()
        let current = app.staticTexts["coach.currentSleep"]
        XCTAssertTrue(current.existsOrWait(timeout: 5))
        XCTAssertEqual(current.label, "Sleeping tonight")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "coach.sleepPreparation").firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Time's up"].exists)
    }
}
