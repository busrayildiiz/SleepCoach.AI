import CoreFoundation
import XCTest

@MainActor
final class TodayPlanUITests: XCTestCase {
    private let parentID = "33333333-3333-3333-3333-333333333333"
    private let historicalNapID = "44444444-4444-4444-4444-444444444444"
    private let completedNightID = "55555555-5555-5555-5555-555555555555"
    private let wakeID = "66666666-6666-6666-6666-666666666666"

    private func launch(_ scenario: String, dark: Bool = false, large: Bool = false,
                        recordUpdateResumeNotification: String? = nil, arcReferenceNow: Date? = nil,
                        longCoachGuidance: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1" // Existing offline LLM agent.
        app.launchEnvironment["TODAY_PLAN_UI_TESTS"] = "1"
        app.launchEnvironment["TODAY_PLAN_SCENARIO"] = scenario
        app.launchEnvironment["TODAY_PLAN_UPDATE_RESUME_NOTIFICATION"] = recordUpdateResumeNotification
        if let arcReferenceNow {
            app.launchEnvironment["TODAY_PLAN_ARC_REFERENCE_NOW"] = String(arcReferenceNow.timeIntervalSince1970)
        }
        if longCoachGuidance { app.launchEnvironment["TODAY_PLAN_LONG_COACH_GUIDANCE"] = "1" }
        if dark { app.launchEnvironment["TODAY_PLAN_DARK"] = "1" }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        if !["empty", "missing-night", "historical-empty", "nap-without-bedtime", "coach-bedtime"].contains(scenario) {
            XCTAssertTrue(app.staticTexts["TEST FIXTURE — NOT A PREDICTION"].existsOrWait(timeout: 10))
        }
        XCTAssertTrue(app.staticTexts["home.plan.status"].existsOrWait(timeout: 5))
        return app
    }

    private func reveal(_ element: XCUIElement, app: XCUIApplication) {
        TestScrollViewport.home(app).reveal(element)
    }

    private func waitForDismissal(_ editor: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: editor)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, file: file, line: line)
    }

    private func capture(_ name: String, app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "HOME-\(name)"
        image.lifetime = .keepAlways
        add(image)
    }

    private func event(_ id: String, app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "home.plan.event.\(id)").firstMatch
    }

    private func assertEmptyDayArc(_ app: XCUIApplication, historical: Bool = false) {
        let wake = event("morningWake", app: app)
        let bedtime = event("bedtime", app: app)
        XCTAssertTrue(app.descendants(matching: .any)["home.plan.arc"].firstMatch.exists)
        XCTAssertTrue(wake.exists && wake.isEnabled)
        XCTAssertTrue(bedtime.exists && bedtime.isEnabled)
        XCTAssertGreaterThanOrEqual(wake.frame.height, 44)
        XCTAssertGreaterThanOrEqual(bedtime.frame.height, 44)
        XCTAssertLessThan(wake.frame.midX, bedtime.frame.midX)
        XCTAssertTrue(wake.label.contains("Morning wake") && wake.label.contains("Not recorded"))
        XCTAssertTrue(bedtime.label.localizedCaseInsensitiveContains("bedtime"))
        XCTAssertTrue(bedtime.label.contains(historical ? "Not recorded" : "Pending"))
        XCTAssertFalse(event("nextNap", app: app).exists)
        XCTAssertFalse(app.buttons["home.plan.coach"].exists)
        let note = app.descendants(matching: .any)["home.plan.emptyCoachNote"].firstMatch
        if historical {
            XCTAssertTrue(wake.label.contains("Tap to add") && bedtime.label.contains("Tap to add"))
            XCTAssertEqual(app.staticTexts["home.plan.focus.value"].label, "Start with a record")
            XCTAssertTrue(note.exists && note.label.contains("Complete sleep and wake records can help improve estimates."))
            XCTAssertEqual(app.buttons["home.wake.open"].label, "Record wake time")
            XCTAssertTrue(app.buttons["home.plan.addSleep"].isEnabled)
        } else {
            XCTAssertTrue(note.exists && note.label.contains("Record a sleep to see coach guidance"))
            XCTAssertEqual(app.staticTexts["home.plan.status"].label, "Start with morning wake")
            XCTAssertEqual(app.staticTexts["home.plan.focus.value"].label, "Not recorded")
            XCTAssertEqual(app.buttons["home.wake.open"].label, "Add wake time")
            XCTAssertTrue(app.buttons["home.plan.addNap"].isEnabled)
            XCTAssertFalse(app.staticTexts["Ready to record"].exists)
        }
    }

    func testEmptyPlanDoesNotFabricateWakeOrFutureSchedule() {
        let app = launch("empty")
        XCTAssertEqual(app.staticTexts["home.overview.total"].label, "No sleep recorded")
        assertEmptyDayArc(app)
        capture("empty-light", app: app)

        let home = TestScrollViewport.home(app)
        home.tap(event("morningWake", app: app))
        let wakeEditor = app.navigationBars["Morning wake"]
        XCTAssertTrue(wakeEditor.existsOrWait(timeout: 5))
        XCTAssertTrue(wakeTimePicker(app, title: "Morning wake").exists)
        app.buttons["home.wake.cancel"].tap()
        waitForDismissal(wakeEditor)

        home.tap(event("bedtime", app: app))
        let nightEditor = app.navigationBars["Add Night Sleep"]
        XCTAssertTrue(nightEditor.existsOrWait(timeout: 5))
        XCTAssertTrue(app.buttons["recording.start.edit"].exists)
        app.buttons["recording.cancel"].tap()
        waitForDismissal(nightEditor)
        XCTAssertEqual(app.staticTexts["home.overview.total"].label, "No sleep recorded")
    }

    func testHistoricalEmptyDayKeepsRecordingAndDetailsOnTheSelectedDate() throws {
        let calendar = Calendar.current
        let expectedDay = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2))!
        let detailFormat = Date.FormatStyle(date: .omitted, time: .omitted, locale: .current,
                                           calendar: calendar, timeZone: calendar.timeZone)
            .day().month(.abbreviated).weekday(.abbreviated).year()
        let shortDate = Date.FormatStyle(date: .omitted, time: .omitted, locale: .current,
                                         calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated)
        let recordingDateFormat = DateFormatter()
        recordingDateFormat.calendar = calendar
        recordingDateFormat.dateFormat = "d MMM yyyy"
        for dark in [false, true] {
            let app = launch("historical-empty", dark: dark)
            let status = app.staticTexts["home.plan.status"]
            let date = app.buttons["home.plan.date"]
            let liveDate = date.label
            XCTAssertEqual(status.label, "Awake now")
            selectYesterdayOnHome(in: app)

            let home = TestScrollViewport.home(app)
            let details = app.buttons["home.overview.details"]
            XCTAssertTrue(status.existsOrWait(timeout: 5))
            XCTAssertEqual(status.label, "No sleep records for this day")
            XCTAssertNotEqual(date.label, liveDate)
            let historicalDate = date.label
            assertEmptyDayArc(app, historical: true)
            XCTAssertFalse(app.buttons["home.plan.endSleep"].exists)
            XCTAssertFalse(app.buttons["home.plan.details"].exists)
            XCTAssertFalse(app.staticTexts["Wake to next wake"].exists)
            XCTAssertEqual(app.staticTexts["home.overview.total"].label, "No sleep recorded")
            let note = app.descendants(matching: .any)["home.plan.emptyCoachNote"].firstMatch
            XCTAssertTrue(note.label.contains("No sleep records for \(expectedDay.formatted(shortDate))"))
            let tiles = app.descendants(matching: .any)
            let naps = tiles["home.overview.naps"].firstMatch
            let breaks = tiles["home.overview.breaks"].firstMatch
            let night = tiles["home.overview.night"].firstMatch
            XCTAssertTrue(naps.label.contains("0") && naps.label.contains("None recorded"))
            XCTAssertTrue(breaks.label.contains("0") && breaks.label.contains("None recorded"))
            XCTAssertTrue(night.label.contains("Not recorded"))
            XCTAssertEqual(naps.frame.height, night.frame.height, accuracy: 1)
            XCTAssertEqual(breaks.frame.height, night.frame.height, accuracy: 1)
            XCTAssertFalse(app.staticTexts["TEST FIXTURE — NOT A PREDICTION"].exists)
            let back = app.buttons["home.plan.backToToday"]
            XCTAssertTrue(back.label.contains("Today · Awake now"), back.label)
            capture(dark ? "historical-empty-dark" : "historical-empty-light", app: app)

            home.tap(event("morningWake", app: app))
            let wakeEditor = app.navigationBars["Historical Morning Wake"]
            XCTAssertTrue(wakeEditor.waitForExistence(timeout: 5))
            let displayDate = Date.FormatStyle(date: .long, time: .omitted, calendar: calendar, timeZone: calendar.timeZone)
            XCTAssertTrue(app.staticTexts[expectedDay.formatted(displayDate)].exists)
            XCTAssertFalse(app.datePickers["history.wake.date"].exists)
            let wakeForm = TestScrollViewport.recording(app, title: "Historical Morning Wake", prefix: "history.wake")
            let timePicker = app.datePickers["history.wake.dateTime"]
            let editTime = app.buttons["history.wake.dateTime.edit"]
            XCTAssertFalse(timePicker.exists)
            XCTAssertFalse(app.buttons["history.wake.dateTime.earlier"].isEnabled,
                           "The quick ruler cannot move midnight into the previous day.")
            wakeForm.tap(editTime)
            let wheels = timePicker.pickerWheels
            let hour = wheels.element(boundBy: 0)
            let minute = wheels.element(boundBy: 1)
            XCTAssertTrue(minute.waitForExistence(timeout: 5))
            wakeForm.reveal(timePicker)
            XCTAssertEqual(wheels.count, 2)
            let paddedHour = (hour.value as? String)?.hasPrefix("00") == true
            hour.adjust(toPickerWheelValue: paddedHour ? "07" : "7")
            minute.adjust(toPickerWheelValue: "30")
            wakeForm.tap(editTime)
            waitForDismissal(timePicker)
            let saveWake = app.buttons["history.wake.save"]
            XCTAssertFalse(saveWake.isEnabled)
            XCTAssertGreaterThanOrEqual(saveWake.frame.height, 52)
            let observed = app.switches["history.wake.confirmation"]
            let toggle = observed.switches.firstMatch
            wakeForm.reveal(toggle.exists ? toggle : observed)
            (toggle.exists ? toggle : observed).tap()
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: saveWake)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
            XCTAssertTrue(saveWake.isHittable)
            capture(dark ? "historical-wake-confirmed-dark" : "historical-wake-confirmed-light", app: app)
            wakeForm.tap(editTime)
            XCTAssertTrue(minute.waitForExistence(timeout: 5))
            wakeForm.reveal(timePicker)
            minute.adjust(toPickerWheelValue: "15")
            let reset = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: saveWake)
            XCTAssertEqual(XCTWaiter.wait(for: [reset], timeout: 5), .completed)
            XCTAssertEqual(observed.value as? String, "0")
            capture(dark ? "historical-wake-dark" : "historical-wake-light", app: app)
            app.buttons["history.wake.cancel"].tap()
            waitForDismissal(wakeEditor)

            if !dark {
                home.tap(event("bedtime", app: app))
                let historicalNight = app.navigationBars["Record Night Sleep"]
                XCTAssertTrue(historicalNight.existsOrWait(timeout: 5))
                let recordingDate = app.buttons["recording.date.edit"].value as? String
                XCTAssertTrue(recordingDate?.contains(recordingDateFormat.string(from: expectedDay)) == true)
                XCTAssertFalse(app.buttons["recording.save"].isEnabled)
                app.buttons["recording.cancel"].tap()
                waitForDismissal(historicalNight)

                home.tap(app.buttons["home.plan.addSleep"])
                let sleepEditor = app.navigationBars["Add Nap"]
                XCTAssertTrue(sleepEditor.existsOrWait(timeout: 5))
                XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "Nap duration")
                let sleepDate = app.buttons["recording.date.edit"].value as? String
                XCTAssertTrue(sleepDate?.contains(recordingDateFormat.string(from: expectedDay)) == true)
                app.buttons["recording.cancel"].tap()
                waitForDismissal(sleepEditor)
                XCTAssertEqual(status.label, "No sleep records for this day")
            }

            home.reveal(details)
            capture(dark ? "historical-empty-overview-dark" : "historical-empty-overview-light", app: app)
            home.tap(details)
            let detail = app.navigationBars["Day detail"]
            XCTAssertTrue(detail.existsOrWait(timeout: 5))
            XCTAssertEqual(app.staticTexts["history.day.date"].label, expectedDay.formatted(detailFormat))
            detail.buttons["Done"].tap()
            waitForDismissal(detail)
            if !dark {
                home.tap(app.buttons["home.wake.open"])
                let historicalWake = app.navigationBars["Historical Morning Wake"]
                XCTAssertTrue(historicalWake.existsOrWait(timeout: 5))
                let confirmation = app.switches["history.wake.confirmation"]
                let save = app.buttons["history.wake.save"]
                XCTAssertFalse(save.isEnabled)
                let switchControl = confirmation.switches.firstMatch
                (switchControl.exists ? switchControl : confirmation).tap()
                let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: save)
                XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
                save.tap()
                waitForDismissal(historicalWake)
                dismissSavedPlanUpdate(in: app)
                XCTAssertEqual(date.label, historicalDate)
                XCTAssertNotEqual(status.label, "No sleep records for this day")
                XCTAssertEqual(app.staticTexts["home.overview.total"].label, "No sleep recorded")
                XCTAssertFalse(note.exists)
            }
            XCTAssertTrue(back.existsOrWait(timeout: 5))
            home.tap(back)
            waitForDismissal(back)
            XCTAssertEqual(date.label, liveDate)
            XCTAssertEqual(status.label, "Awake now")
            try app.terminateAndWait()
        }
    }

    func testHistoricalEmptyDayActionsRemainReachableAtAccessibilitySize() {
        let app = launch("historical-empty", dark: true, large: true)
        selectYesterdayOnHome(in: app)
        let details = app.buttons["home.overview.details"]
        let home = TestScrollViewport.home(app)
        assertEmptyDayArc(app, historical: true)
        for button in [app.buttons["home.wake.open"], app.buttons["home.plan.addSleep"]] {
            home.reveal(button)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertTrue(button.isHittable)
        }
        home.reveal(details)
        XCTAssertGreaterThanOrEqual(details.frame.height, 44)
        XCTAssertFalse(app.buttons["home.plan.details"].exists)
        capture("historical-empty-dark-accessibility", app: app)
        home.tap(details)
        let detail = app.navigationBars["Day detail"]
        XCTAssertTrue(detail.existsOrWait(timeout: 5))
        detail.buttons["Done"].tap()
        waitForDismissal(detail)
        let back = app.buttons["home.plan.backToToday"]
        home.tap(back)
        waitForDismissal(back)
        XCTAssertEqual(app.staticTexts["home.plan.status"].label, "Awake now")
    }

    func testMissingNightLightAndDarkUseObservedPlanAndOverview() throws {
        for dark in [false, true] {
            let app = launch("missing-night", dark: dark)
            let theme = dark ? "dark" : "light"
            XCTAssertTrue(app.staticTexts["Needs a check"].existsOrWait(timeout: 5))
            XCTAssertEqual(app.staticTexts["home.plan.status"].label, "Night sleep not recorded")
            XCTAssertEqual(app.staticTexts["home.plan.focus.value"].label, "15:20")
            XCTAssertEqual(app.staticTexts["home.plan.arc.order"].label, "Events in order · night start unknown · not to scale")
            XCTAssertFalse(app.buttons["home.wake.open"].exists)
            XCTAssertFalse(app.staticTexts["TEST FIXTURE — NOT A PREDICTION"].exists)
            let planDate = app.buttons["home.plan.date"].label
            capture("missing-night-\(theme)-plan", app: app)

            let detail = app.buttons["home.overview.details"]
            reveal(detail, app: app)
            XCTAssertEqual(app.staticTexts["home.overview.total"].label, "2h 05m")
            XCTAssertTrue(app.staticTexts["Recorded daytime sleep"].exists)
            XCTAssertTrue(app.staticTexts["Night sleep is missing; this day is incomplete."].exists)
            XCTAssertTrue(planDate.contains(app.staticTexts["home.overview.date"].label))
            capture("missing-night-\(theme)-overview", app: app)
            try app.terminateAndWait()
        }
    }

    func testTappingTheArcAfterANapShowsOneFullWidthAddNapAction() {
        let app = launch("coach-bedtime")
        let nap = event("record:\(parentID)", app: app)
        reveal(nap, app: app)
        let arc = app.descendants(matching: .any)["home.plan.arc"].firstMatch
        let right = app.buttons["home.plan.awake.record:\(parentID)"]
        XCTAssertTrue(right.existsOrWait(timeout: 5))
        let point = arc.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 41))
        point.tap()
        XCTAssertTrue(right.isSelected)
        XCTAssertEqual(app.staticTexts["home.plan.focus.value"].label, "4h 20m")
        XCTAssertTrue(app.staticTexts["13:25–now"].exists)
        let add = app.buttons["home.plan.addNap"]
        XCTAssertTrue(add.exists && add.isEnabled)
        XCTAssertGreaterThanOrEqual(add.frame.width, arc.frame.width - 1)
        XCTAssertFalse(app.buttons["home.plan.recordNight"].exists)
        XCTAssertFalse(app.buttons["home.plan.resetSelection"].exists)
        XCTAssertFalse(app.buttons["home.plan.coach"].exists)
        TestScrollViewport.home(app).tap(add)
        let editor = app.navigationBars["Add Nap"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["recording.awakeWindow"].firstMatch.exists)
        XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "Nap duration")
        XCTAssertFalse(app.buttons["recording.kind.night"].exists)
        XCTAssertFalse(app.buttons["recording.save"].isEnabled)
        app.buttons["recording.cancel"].tap()
        waitForDismissal(editor)
        XCTAssertTrue(right.isSelected)
        reveal(nap, app: app)
        point.tap()
        XCTAssertFalse(right.isSelected)
        XCTAssertTrue(app.buttons["home.plan.coach"].exists)
    }

    func testHistoryAddOffersOnlyNewRecordsAndOpensSelectedDayEditor() throws {
        let calendar = Calendar.current
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())))
        let reference = try XCTUnwrap(calendar.date(bySettingHour: 20, minute: 21, second: 0, of: yesterday))
        for dark in [false, true] {
            let app = launch("nap-without-bedtime", dark: dark, arcReferenceNow: reference)
            app.buttons["History"].tap()
            let day = app.buttons["history.strip.\(Int(yesterday.timeIntervalSince1970))"]
            let history = TestScrollViewport.history(app)
            history.selectHistoryDate(day)
            let addRecord = app.buttons["history.records.add"]
            history.tap(addRecord)
            let nap = app.buttons["history.records.nap"]
            let night = app.buttons["history.records.night"]
            XCTAssertTrue(nap.existsOrWait(timeout: 5))
            XCTAssertTrue(night.hittableOrWait())
            XCTAssertFalse(app.buttons["history.records.wake"].exists)
            XCTAssertFalse(app.buttons["Day details"].exists)
            capture("history-add-\(dark ? "dark" : "light")", app: app)
            app.buttons["history.records.close"].tap()
            waitForDismissal(nap)
            history.tap(addRecord)
            XCTAssertTrue(night.hittableOrWait())
            night.tap()
            XCTAssertTrue(app.navigationBars["Record Night Sleep"].existsOrWait(timeout: 5))
            try app.terminateAndWait()
        }
    }

    func testNapArcSurvivesAddingDeletingAndReaddingNightInBothAppearances() throws {
        let calendar = Calendar.current
        // Keep the scenario in the past for the real recording editor on any CI run.
        let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: Date()))
        let now = try XCTUnwrap(calendar.date(bySettingHour: 20, minute: 21, second: 0, of: day))
        for dark in [false, true] {
            let theme = dark ? "dark" : "light"
            let app = XCTContext.runActivity(named: "\(theme) · Launch and seed plan") { _ in
                launch("nap-without-bedtime", dark: dark, arcReferenceNow: now)
            }
            let planDate = app.buttons["home.plan.date"].label
            let recordNight = app.buttons["home.plan.recordNight"]
            try XCTContext.runActivity(named: "\(theme) · Check nap and cancel night editor") { _ in
                try assertNapArcWithoutBedtime(in: app, dateLabel: planDate)
                capture("nap-arc-no-night-\(theme)", app: app)
                let editor = openNightEditor(using: recordNight, for: day, in: app)
                app.buttons["recording.cancel"].tap()
                waitForDismissal(editor)
                XCTAssertFalse(app.staticTexts["home.update.status"].exists)
                try assertNapArcWithoutBedtime(in: app, dateLabel: planDate)
            }

            let nightID = try XCTContext.runActivity(named: "\(theme) · Add night") { _ in
                let id = try addNight(using: recordNight, to: day, in: app)
                capture("nap-arc-night-added-\(theme)", app: app)
                return id
            }
            try XCTContext.runActivity(named: "\(theme) · Delete night and verify nap") { _ in
                deleteNight(nightID, in: app)
                try assertNapArcWithoutBedtime(in: app, dateLabel: planDate)
                capture("nap-arc-night-deleted-\(theme)", app: app)
            }
            XCTContext.runActivity(named: "\(theme) · Open nap editor and coach") { _ in
                let home = TestScrollViewport.home(app)
                home.tap(event("record:\(parentID)", app: app))
                XCTAssertFalse(recordNight.exists)
                home.tap(app.buttons["home.plan.editNap"])
                let napEditor = app.navigationBars["Edit Nap"]
                XCTAssertTrue(napEditor.existsOrWait(timeout: 5))
                app.buttons["recording.cancel"].tap()
                waitForDismissal(napEditor)
                home.tap(app.buttons["home.plan.coach"])
                let napCoach = app.staticTexts["About this nap"]
                XCTAssertTrue(napCoach.existsOrWait(timeout: 5))
                app.buttons["home.coach.close"].tap()
                waitForDismissal(napCoach)
            }
            try XCTContext.runActivity(named: "\(theme) · Relaunch and verify deletion") { _ in
                app.launchEnvironment["TODAY_PLAN_RESET"] = "0"
                try app.terminateAndWait()
                app.launch()
                try assertNapArcWithoutBedtime(in: app, dateLabel: planDate)
                capture("nap-arc-night-deleted-relaunch-\(theme)", app: app)
            }
            try XCTContext.runActivity(named: "\(theme) · Add replacement night") { _ in
                let replacement = try addNight(using: event("bedtime", app: app), to: day, in: app)
                XCTAssertNotEqual(replacement, nightID)
                XCTAssertEqual(app.buttons["home.plan.date"].label, planDate)
                capture("nap-arc-night-readded-\(theme)", app: app)
            }
            try app.terminateAndWait()
        }
    }

    func testAwakeSleepActionsStackAtAccessibilitySize() throws {
        let calendar = Calendar.current
        let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: Date()))
        let now = try XCTUnwrap(calendar.date(bySettingHour: 20, minute: 21, second: 0, of: day))
        let app = launch("nap-without-bedtime", dark: true, large: true, arcReferenceNow: now)
        let addNap = app.buttons["home.plan.addNap"]
        let recordNight = app.buttons["home.plan.recordNight"]
        reveal(recordNight, app: app)
        XCTAssertTrue(addNap.exists)
        XCTAssertEqual(recordNight.label, "Record night sleep")
        XCTAssertLessThan(addNap.frame.maxY, recordNight.frame.minY)
        XCTAssertEqual(addNap.frame.midX, recordNight.frame.midX, accuracy: 1)
        XCTAssertEqual(addNap.frame.height, recordNight.frame.height, accuracy: 1)
        capture("awake-sleep-actions-dark-accessibility", app: app)

        let editor = openNightEditor(using: recordNight, for: day, in: app)
        app.buttons["recording.cancel"].tap()
        waitForDismissal(editor)
        XCTAssertTrue(recordNight.exists)
    }

    // Read static attributes together. Take a fresh snapshot after each scroll or edit.
    private func planElements(in app: XCUIApplication) throws -> [any XCUIElementSnapshot] {
        let root = try app.snapshot()
        var pending = root.children
        var elements: [any XCUIElementSnapshot] = []
        while let element = pending.popLast() {
            if element.identifier.hasPrefix("home.plan.") { elements.append(element) }
            pending.append(contentsOf: element.children)
        }
        return elements
    }

    private func assertNapArcWithoutBedtime(in app: XCUIApplication, dateLabel: String) throws {
        let napID = "home.plan.event.record:\(parentID)"
        XCTAssertTrue(event("record:\(parentID)", app: app).existsOrWait(timeout: 5))
        revealHomeDate(in: app)
        let arc = try planElements(in: app)
        XCTAssertEqual(arc.first { $0.identifier == "home.plan.date" && $0.elementType == .button }?.label, dateLabel)
        XCTAssertEqual(arc.first { $0.identifier == "home.plan.status" && $0.elementType == .staticText }?.label, "Awake now")
        XCTAssertEqual(arc.first { $0.identifier == "home.plan.arc.order" && $0.elementType == .staticText }?.label,
                       "Events in order · not to scale")
        let nap = try XCTUnwrap(arc.first { $0.identifier == napID })
        XCTAssertTrue(nap.label.contains("Nap 1, 12:25–13:25"), nap.label)
        let window = app.windows.firstMatch.frame
        XCTAssertEqual(nap.frame.midX, window.midX, accuracy: 3)
        let wake = try XCTUnwrap(arc.first { $0.identifier == "home.plan.event.record:\(wakeID)" })
        XCTAssertTrue(wake.label.contains("08:30"))
        let bedtime = try XCTUnwrap(arc.first { $0.identifier == "home.plan.event.bedtime" })
        XCTAssertTrue(bedtime.isEnabled && event("bedtime", app: app).isHittable)
        XCTAssertTrue(bedtime.label.contains("Not recorded, Tap to add"), bedtime.label)

        reveal(app.buttons["home.plan.recordNight"], app: app)
        let actions = try planElements(in: app)
        let addNap = try XCTUnwrap(actions.first { $0.identifier == "home.plan.addNap" && $0.elementType == .button })
        let recordNight = try XCTUnwrap(actions.first { $0.identifier == "home.plan.recordNight" && $0.elementType == .button })
        XCTAssertTrue(addNap.isEnabled && recordNight.isEnabled)
        XCTAssertEqual(recordNight.label, "Record night sleep")
        XCTAssertGreaterThanOrEqual(recordNight.frame.height, 44)
        XCTAssertEqual(addNap.frame.height, recordNight.frame.height, accuracy: 1)
        XCTAssertEqual(addNap.frame.width, recordNight.frame.width, accuracy: 1)
        if window.width >= 390 {
            XCTAssertEqual(addNap.frame.midY, recordNight.frame.midY, accuracy: 1)
            XCTAssertLessThan(addNap.frame.maxX, recordNight.frame.minX)
        }
    }

    private func openNightEditor(using button: XCUIElement, for day: Date, in app: XCUIApplication) -> XCUIElement {
        TestScrollViewport.home(app).tap(button)
        let editor = app.navigationBars["Record Night Sleep"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM yyyy"
        let recordDate = app.buttons["recording.date.edit"].value as? String
        XCTAssertEqual(recordDate, formatter.string(from: day))
        XCTAssertFalse(app.buttons["recording.save"].isEnabled)
        return editor
    }

    private func addNight(using button: XCUIElement, to day: Date, in app: XCUIApplication) throws -> String {
        let editor = openNightEditor(using: button, for: day, in: app)
        for (endpoint, hour) in [("start", 19), ("end", 20)] {
            app.buttons["recording.\(endpoint).edit"].tap()
            let picker = app.datePickers["recording.\(endpoint).time"]
            XCTAssertTrue(picker.existsOrWait(timeout: 5))
            let wheels = picker.pickerWheels
            let isTwelveHour = wheels.count == 3
            wheels.element(boundBy: 0).adjust(toPickerWheelValue: String(isTwelveHour ? hour - 12 : hour))
            wheels.element(boundBy: 1).adjust(toPickerWheelValue: "00")
            if isTwelveHour { wheels.element(boundBy: 2).adjust(toPickerWheelValue: "PM") }
            app.buttons["recording.time.done"].tap()
            waitForDismissal(picker)
        }
        confirmBackfilledNight(in: app)
        app.buttons["recording.save"].tap()
        waitForDismissal(editor)
        dismissSavedPlanUpdate(in: app)

        revealHomeDate(in: app)
        let prefix = "home.plan.event.record:"
        let plan = try planElements(in: app)
        let saved = try XCTUnwrap(plan.first {
            $0.elementType == .button && $0.identifier.hasPrefix(prefix) && $0.label.contains("Night sleep, 19:00–20:00")
        })
        XCTAssertFalse(plan.contains { $0.identifier == "home.plan.event.bedtime" })
        XCTAssertFalse(plan.contains { $0.identifier == "home.plan.recordNight" })
        XCTAssertFalse(plan.contains { $0.identifier == "home.plan.arc.order" })
        let nap = try XCTUnwrap(plan.first { $0.identifier == prefix + parentID })
        XCTAssertTrue(nap.label.contains("Nap 1, 12:25–13:25"), nap.label)
        return String(saved.identifier.dropFirst(prefix.count))
    }

    private func deleteNight(_ recordID: String, in app: XCUIApplication) {
        TestScrollViewport.home(app).tap(app.buttons["home.overview.details"])
        let detail = app.navigationBars["Day detail"]
        XCTAssertTrue(detail.existsOrWait(timeout: 5))
        let record = app.descendants(matching: .any)["history.sleep.record.\(recordID)"].firstMatch
        TestScrollViewport.dayDetail(app).reveal(record)
        record.press(forDuration: 0.6)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.existsOrWait(timeout: 5))
        delete.tap()
        dismissSavedPlanUpdate(in: app, expectedTitles: ["Record deleted"])
        // A single accessibility lookup can outlast the editor dismissal timeout after a save.
        guard record.waitForNonExistence(timeout: 15) else {
            XCTFail("Night record \(recordID) remained in Day detail after deletion.")
            return
        }
        XCTAssertTrue(detail.exists, "Day detail closed before deletion could be verified.")
        detail.buttons["Done"].tap()
        waitForDismissal(detail)
    }

    func testMissingNightAccessibilityKeepsItsActionsAndRecordedEventsReachable() {
        let app = launch("missing-night", dark: true, large: true)
        let wake = event("record:\(wakeID)", app: app)
        let nap = event("record:\(parentID)", app: app)
        let night = event("bedtime", app: app)
        reveal(wake, app: app)
        XCTAssertTrue(wake.label.contains("07:10"))
        reveal(nap, app: app)
        XCTAssertTrue(nap.label.contains("14:20–15:20"))
        XCTAssertLessThan(wake.frame.midY, nap.frame.midY)
        XCTAssertLessThan(nap.frame.midY, night.frame.midY)
        nap.tap()
        let edit = app.buttons["home.plan.editNap"]
        reveal(edit, app: app)
        XCTAssertGreaterThanOrEqual(edit.frame.height, 44)
        XCTAssertFalse(app.buttons["home.plan.recordNight"].exists)
        XCTAssertEqual(app.staticTexts["home.plan.status"].label, "Night sleep not recorded")
        let coach = app.buttons["home.plan.coach"]
        reveal(coach, app: app)
        coach.tap()
        XCTAssertTrue(app.staticTexts["About this nap"].existsOrWait(timeout: 5))
        app.buttons["home.coach.close"].tap()
        waitForDismissal(app.buttons["home.coach.close"])

        let back = app.buttons["home.plan.resetSelection"]
        reveal(back, app: app)
        back.tap()
        let awake = app.buttons["home.plan.stillAwake"]
        reveal(awake, app: app)
        XCTAssertGreaterThanOrEqual(awake.frame.height, 44)
        awake.tap()
        XCTAssertEqual(app.staticTexts["home.plan.context"].label, "Awake confirmed at 00:18")
        XCTAssertFalse(app.staticTexts["home.update.status"].exists)
        reveal(coach, app: app)
        coach.tap()
        XCTAssertTrue(app.staticTexts["About tonight’s plan"].existsOrWait(timeout: 5))
        XCTAssertTrue(app.staticTexts["How a missing record affects guidance"].exists)
        app.buttons["home.coach.close"].tap()
        waitForDismissal(app.buttons["home.coach.close"])

        let recordNight = app.buttons["home.plan.recordNight"]
        reveal(recordNight, app: app)
        XCTAssertGreaterThanOrEqual(recordNight.frame.height, 44)
        capture("missing-night-dark-accessibility-confirmed-awake", app: app)
        recordNight.tap()
        XCTAssertTrue(app.navigationBars["Record Night Sleep"].existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["recording.save"].isEnabled)
        XCTAssertTrue(app.buttons["recording.start.edit"].exists)
        XCTAssertTrue(app.buttons["recording.end.edit"].exists)
        app.buttons["recording.cancel"].tap()
        XCTAssertTrue(recordNight.existsOrWait(timeout: 5))
        XCTAssertEqual(app.staticTexts["home.plan.context"].label, "Awake confirmed at 00:18")
    }

    func testHistoricalWakeEditorGatesSaveAndReturnsToSavedDayAtAccessibilitySize() {
        let app = launch("completed", large: true)
        TestScrollViewport.home(app).tap(app.buttons["home.overview.details"])
        let detail = app.navigationBars["Day detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 15))
        let selectedDate = app.staticTexts["history.day.date"]
        XCTAssertTrue(selectedDate.existsOrWait(timeout: 5))
        let todayLabel = selectedDate.label
        XCTAssertTrue(todayLabel.contains("Today"), todayLabel)
        let calendar = Calendar.current
        let expectedDay = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date()))!
        let display = Date.FormatStyle(date: .omitted, time: .omitted, locale: .current,
                                       calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.abbreviated).day().month(.abbreviated).year()
        let expectedLabel = expectedDay.formatted(display)

        func openEditor() {
            app.buttons["history.day.add"].tap()
            let open = app.buttons["history.wake.open"]
            XCTAssertTrue(open.existsOrWait(timeout: 5))
            open.tap()
            XCTAssertTrue(app.navigationBars["Historical Morning Wake"].existsOrWait(timeout: 5))
        }

        openEditor()
        let save = app.buttons["history.wake.save"]
        let confirmation = app.switches["history.wake.confirmation"]
        let datePicker = app.descendants(matching: .any).matching(identifier: "history.wake.dateTime").firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(confirmation.exists)
        XCTAssertTrue(datePicker.exists)
        XCTAssertTrue(app.datePickers["history.wake.date"].exists)
        app.buttons["history.wake.cancel"].tap()
        XCTAssertTrue(detail.existsOrWait(timeout: 5))
        XCTAssertEqual(selectedDate.label, todayLabel)

        openEditor()
        let initialPicker = datePicker.debugDescription
        func failureDetails(_ message: String) -> String {
            """
            \(message)
            Date picker when reopened: \(initialPicker)
            Date picker at failure: \(datePicker.debugDescription)
            \(app.debugDescription)
            """
        }

        let switchControl = confirmation.switches.firstMatch
        // At AX XXXL the row is much taller than the nested switch. A partially
        // visible switch can be hittable while its center is still clipped.
        let window = app.windows.firstMatch
        let screen = window.frame
        let contentTop = app.navigationBars["Historical Morning Wake"].frame.maxY
        let viewport = CGRect(x: screen.minX, y: contentTop, width: screen.width,
                              height: save.frame.minY - contentTop)
        let dateFrame = app.datePickers["history.wake.date"].frame
        XCTAssertGreaterThanOrEqual(dateFrame.minX, screen.minX)
        XCTAssertLessThanOrEqual(dateFrame.maxX, screen.maxX)
        func switchIsVisible() -> Bool {
            guard switchControl.exists, switchControl.isHittable else { return false }
            let frame = switchControl.frame
            return viewport.contains(frame)
        }
        // Drag along the sheet margin so the time wheel cannot consume the swipe.
        let start = window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: 8, dy: viewport.maxY - screen.minY - 24))
        let end = start.withOffset(CGVector(dx: 0, dy: -viewport.height * 0.65))
        for _ in 0..<4 where !switchIsVisible() {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(switchIsVisible(),
                      failureDetails("The nested confirmation switch could not be reached."))
        XCTAssertTrue(confirmation.isEnabled && switchControl.isEnabled,
                      failureDetails("The confirmation switch was disabled."))
        XCTAssertEqual(confirmation.value as? String, "0", failureDetails("A reopened editor must start unconfirmed."))
        guard setVisibleSwitch(confirmation, to: true, in: viewport) else {
            XCTFail(failureDetails("The confirmation switch did not turn on."))
            return
        }

        let saveEnabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [saveEnabled], timeout: 5), .completed,
                       failureDetails("Save did not enable after confirmation."))
        XCTAssertTrue(save.isEnabled, failureDetails("Save was disabled before submission."))
        XCTAssertTrue(save.isHittable)
        save.tap()
        dismissSavedPlanUpdate(in: app)
        XCTAssertTrue(detail.existsOrWait(timeout: 5))
        let returnedToSavedDay = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expectedLabel),
                                                           object: selectedDate)
        XCTAssertEqual(XCTWaiter.wait(for: [returnedToSavedDay], timeout: 5), .completed, selectedDate.label)
        XCTAssertTrue(app.buttons["history.wake.review"].exists)
    }

    func testCompletedWakeAndNetNapNavigateToExistingTimeline() {
        let app = launch("completed")
        let nap = event("record:\(parentID)", app: app)
        reveal(nap, app: app)
        XCTAssertTrue(nap.label.contains("Recorded"), nap.label)
        nap.tap()
        XCTAssertEqual(app.staticTexts["home.plan.focus.value"].label, "50m")
        let details = app.buttons["home.plan.details"]
        reveal(details, app: app)
        capture("completed-selected-light", app: app)
        details.tap()
        XCTAssertTrue(app.buttons["sleep.addBreak.\(parentID)"].existsOrWait(timeout: 5))
    }

    func testStandaloneMorningWakeEditPrefillsCancelsAndSavesRecordedAndVerifiedWake() throws {
        for scenario in ["morning-wake-recorded", "morning-wake-verified"] {
            let app = launch(scenario)
            let dayLabel = openDayDetailForWakeCorrection(app)
            let wake = app.descendants(matching: .any).matching(identifier: "history.day.wake").firstMatch
            XCTAssertTrue(wake.label.contains(scenario == "morning-wake-recorded" ? "Recorded" : "Verified"), wake.label)
            captureMorningWake("\(scenario)-edit-entry", app: app)

            openWakeCorrection(app)
            assertWakeSelection("8:20", app: app)
            XCTAssertFalse(app.staticTexts["home.wake.linkedExplanation"].exists)
            captureMorningWake("\(scenario)-persisted-prefill", app: app)
            selectWakeMinute("35", app: app)
            app.buttons["home.wake.cancel"].tap()
            waitForWakeEditorDismissal(app)
            XCTAssertEqual(app.staticTexts["history.day.date"].label, dayLabel)
            XCTAssertTrue(wake.label.contains("8:20"), "Cancel must retain the persisted wake: \(wake.label)")

            openWakeCorrection(app)
            assertWakeSelection("8:20", app: app)
            selectWakeMinute("35", app: app)
            app.buttons["home.wake.save"].tap()
            waitForWakeEditorDismissal(app, saved: true)
            assertCorrectedDayAndPlan(dayLabel, linked: false, app: app)
            try app.terminateAndWait()
        }
    }

    func testLinkedMorningWakeRequiresUpdateBothConsentAndRefreshesTheSameDay() {
        let resumeNotification = "ai.sleepcoach.tests.resume-record-update.\(UUID().uuidString)"
        let app = launch("morning-wake-linked", recordUpdateResumeNotification: resumeNotification)
        let dayLabel = openDayDetailForWakeCorrection(app)
        captureMorningWake("linked-edit-entry", app: app)
        openWakeCorrection(app)
        assertWakeSelection("8:20", app: app)
        XCTAssertTrue(app.staticTexts["home.wake.linkedExplanation"].exists)
        captureMorningWake("linked-persisted-prefill", app: app)

        selectWakeMinute("35", app: app)
        app.buttons["home.wake.save"].tap()
        let updateBoth = app.buttons["home.wake.updateBoth"]
        XCTAssertTrue(updateBoth.existsOrWait(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "8:35")).count > 0)
        captureMorningWake("linked-explicit-update-both", app: app)
        app.buttons["home.wake.updateBoth.cancel"].tap()
        waitForDismissal(updateBoth)
        XCTAssertTrue(app.buttons["home.wake.cancel"].hittableOrWait())
        app.buttons["home.wake.cancel"].tap()
        waitForWakeEditorDismissal(app)
        let wake = app.descendants(matching: .any).matching(identifier: "history.day.wake").firstMatch
        XCTAssertTrue(wake.label.contains("8:20"), "Cancelling consent must not write the correction: \(wake.label)")
        XCTAssertEqual(app.staticTexts["history.day.date"].label, dayLabel)

        // A reopened editor must still use persisted time, not the cancelled proposal.
        openWakeCorrection(app)
        assertWakeSelection("8:20", app: app)
        selectWakeMinute("35", app: app)
        app.buttons["home.wake.save"].tap()
        XCTAssertTrue(updateBoth.existsOrWait(timeout: 5))
        updateBoth.tap()
        captureRecordUpdateLoading(app, resumeNotification: resumeNotification)
        waitForWakeEditorDismissal(app, saved: true, updateScreenshot: "linked-light-centered-update")
        assertCorrectedDayAndPlan(dayLabel, linked: true, app: app)
    }

    func testLinkedMorningWakeEditAndConsentRemainReachableInDarkAccessibilitySize() {
        let app = launch("morning-wake-linked", dark: true, large: true)
        let dayLabel = openDayDetailForWakeCorrection(app)
        captureMorningWake("linked-dark-accessibility-edit-entry", app: app)
        openWakeCorrection(app)
        captureMorningWake("linked-dark-accessibility-editor-overview", app: app)
        let date = app.staticTexts["home.wake.date"]
        revealWakeControl(date, app: app, editor: true)
        XCTAssertTrue(date.isHittable)
        assertWakeSelection("8:20", app: app)
        selectWakeMinute("35", app: app)
        captureMorningWake("linked-dark-accessibility-picker", app: app)
        let save = app.buttons["home.wake.save"]
        XCTAssertTrue(save.isHittable && save.isEnabled)
        save.tap()
        let updateBoth = app.buttons["home.wake.updateBoth"]
        XCTAssertTrue(updateBoth.existsOrWait(timeout: 5))
        XCTAssertTrue(updateBoth.hittableOrWait() && updateBoth.isEnabled)
        captureMorningWake("linked-dark-accessibility-confirmation", app: app)
        updateBoth.tap()
        waitForWakeEditorDismissal(app, saved: true, updateScreenshot: "linked-dark-centered-update")
        assertCorrectedDayAndPlan(dayLabel, linked: true, app: app)
    }

    func testFutureMorningWakeCorrectionShowsErrorAndKeepsPersistedWakeUnchanged() {
        let app = launch("morning-wake-verified")
        let dayLabel = openDayDetailForWakeCorrection(app)
        openWakeCorrection(app)
        assertWakeSelection("8:20", app: app)
        let wheels = wakeTimePicker(app).pickerWheels
        let hour = wheels.element(boundBy: 0)
        revealWakeControl(hour, app: app, editor: true)
        if wheels.count == 3 {
            hour.adjust(toPickerWheelValue: "1")
            wheels.element(boundBy: 2).adjust(toPickerWheelValue: "PM")
        } else {
            hour.adjust(toPickerWheelValue: "13")
        }
        // B's captured clock is 12:07. The proposed 13:20 is still on the fixed day.
        app.buttons["home.wake.save"].tap()
        let error = app.alerts["Could not save wake time"]
        XCTAssertTrue(error.existsOrWait(timeout: 5), app.debugDescription)
        XCTAssertTrue(error.staticTexts["Choose a valid wake time on this date that keeps the sleep and awake breaks consistent."].exists)
        captureMorningWake("future-time-rejected-editor-retained", app: app)
        error.buttons["OK"].tap()
        waitForDismissal(error)
        XCTAssertTrue(app.navigationBars["Edit Morning Wake"].buttons["home.wake.cancel"].hittableOrWait())
        XCTAssertFalse(app.staticTexts["home.wake.pending"].exists, "Validation must not reserve an invalid correction.")
        app.buttons["home.wake.cancel"].tap()
        waitForWakeEditorDismissal(app)
        XCTAssertEqual(app.staticTexts["history.day.date"].label, dayLabel)
        let wake = app.descendants(matching: .any).matching(identifier: "history.day.wake").firstMatch
        XCTAssertTrue(wake.label.contains("8:20"), wake.label)
        captureMorningWake("future-time-rejected-original-wake", app: app)
    }

    private func openDayDetailForWakeCorrection(_ app: XCUIApplication) -> String {
        TestScrollViewport.home(app).tap(app.buttons["home.overview.details"])
        XCTAssertTrue(app.navigationBars["Day detail"].waitForExistence(timeout: 15), app.debugDescription)
        let date = app.staticTexts["history.day.date"]
        XCTAssertTrue(date.existsOrWait(timeout: 5))
        let dayLabel = date.label
        XCTAssertTrue(dayLabel.contains("Today"), dayLabel)
        let edit = app.buttons["history.wake.edit"]
        revealWakeControl(edit, app: app)
        XCTAssertTrue(edit.isEnabled && edit.isHittable)
        XCTAssertTrue(edit.label.contains("Edit morning wake"))
        return dayLabel
    }

    private func openWakeCorrection(_ app: XCUIApplication) {
        let edit = app.buttons["history.wake.edit"]
        revealWakeControl(edit, app: app)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Edit Morning Wake"].existsOrWait(timeout: 5))
        let date = app.staticTexts["home.wake.date"]
        XCTAssertTrue(date.existsOrWait(timeout: 5))
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.timeZone = .current
        formatter.dateFormat = "d MMM yyyy"
        XCTAssertTrue(date.label.contains(formatter.string(from: Date())), date.label)
    }

    private func assertWakeSelection(_ time: String, app: XCUIApplication) {
        let selected = app.staticTexts["home.wake.selection"]
        XCTAssertTrue(selected.existsOrWait(timeout: 5))
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", time), object: selected)
        XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 5), .completed, selected.label)
    }

    private func wakeTimePicker(_ app: XCUIApplication, title: String = "Edit Morning Wake") -> XCUIElement {
        let picker = app.datePickers["home.wake.time"]
        if !picker.exists {
            TestScrollViewport.recording(app, title: title, prefix: "home.wake").tap(app.buttons["home.wake.edit"])
        }
        XCTAssertTrue(picker.existsOrWait(timeout: 5), app.debugDescription)
        return picker
    }

    private func selectWakeMinute(_ minute: String, app: XCUIApplication) {
        let picker = wakeTimePicker(app)
        let minuteWheel = picker.pickerWheels.element(boundBy: 1)
        revealWakeControl(minuteWheel, app: app, editor: true)
        XCTAssertTrue(minuteWheel.isEnabled && minuteWheel.isHittable)
        minuteWheel.adjust(toPickerWheelValue: minute)
        assertWakeSelection("8:\(minute)", app: app)
    }

    private func captureRecordUpdateLoading(_ app: XCUIApplication, resumeNotification: String) {
        defer {
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                 CFNotificationName(rawValue: resumeNotification as CFString), nil, nil, true)
        }
        waitForDismissal(app.navigationBars["Edit Morning Wake"])
        let progress = app.descendants(matching: .any)["home.update.progress"].firstMatch
        XCTAssertTrue(progress.existsOrWait(timeout: 5), app.debugDescription)
        XCTAssertEqual(progress.label, "Recalculating all details…")
        XCTAssertTrue(app.staticTexts["home.update.status"].label.hasPrefix("Updating"))
        XCTAssertFalse(app.descendants(matching: .any)["home.update.change"].firstMatch.exists)
        XCTAssertFalse(app.buttons["home.update.done"].exists)
        assertCenteredPlanUpdate(in: app, blocking: app.buttons["history.day.add"])
        captureMorningWake("linked-light-centered-loading", app: app)
    }

    private func waitForWakeEditorDismissal(_ app: XCUIApplication, saved: Bool = false, updateScreenshot: String? = nil) {
        let editor = app.navigationBars["Edit Morning Wake"]
        guard !editor.exists || editor.waitForNonExistence(timeout: saved ? 15 : 5) else {
            captureMorningWake("editor-not-dismissed", app: app)
            XCTFail("Morning wake editor remained open after \(saved ? "save" : "cancel").\n\(app.debugDescription)")
            return
        }
        if saved {
            dismissSavedPlanUpdate(in: app) {
                guard let updateScreenshot else { return }
                assertCenteredPlanUpdate(in: app, blocking: app.buttons["history.day.add"])
                XCTAssertEqual(app.staticTexts["home.update.status"].label, "Record saved")
                let calendar = Calendar.current
                let today = calendar.startOfDay(for: Date())
                let previous = calendar.date(byAdding: .day, value: -1, to: today)!
                let date = Date.FormatStyle(date: .omitted, time: .omitted, locale: .current,
                                            calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated)
                let rows = app.descendants(matching: .any).matching(identifier: "home.update.change")
                XCTAssertEqual(rows.count, 1)
                XCTAssertTrue(rows.firstMatch.label.contains("Morning wake"))
                XCTAssertTrue(rows.firstMatch.label.contains("→"))
                let related = app.buttons["home.update.related"]
                XCTAssertTrue(related.existsOrWait(timeout: 5))
                XCTAssertEqual(related.value as? String, "Collapsed")
                related.tap()
                let nightEnd = rows.matching(NSPredicate(format: "label CONTAINS %@", "Night sleep end")).firstMatch
                XCTAssertTrue(nightEnd.existsOrWait(timeout: 5), app.debugDescription)
                XCTAssertEqual(related.value as? String, "Expanded")
                XCTAssertGreaterThanOrEqual(rows.count, 2)
                let changes = rows.allElementsBoundByIndex.map(\.label)
                XCTAssertTrue(changes.contains { $0.contains("Night sleep end") && $0.contains(previous.formatted(date)) },
                              changes.joined(separator: "\n"))
                XCTAssertTrue(changes.contains { $0.contains("Morning wake") && $0.contains(today.formatted(date)) },
                              changes.joined(separator: "\n"))
                captureMorningWake(updateScreenshot, app: app)
            }
        }
        let done = app.navigationBars["Day detail"].buttons["Done"]
        XCTAssertTrue(done.isHittable || done.wait(for: \.isHittable, toEqual: true, timeout: 10))
    }

    private func assertCorrectedDayAndPlan(_ dayLabel: String, linked: Bool, app: XCUIApplication) {
        XCTAssertEqual(app.staticTexts["history.day.date"].label, dayLabel)
        let wakes = app.descendants(matching: .any).matching(identifier: "history.day.wake")
        let corrected = wakes.matching(NSPredicate(format: "label CONTAINS %@", "8:35")).firstMatch
        guard corrected.waitForExistence(timeout: 15) else {
            let wake = wakes.firstMatch
            XCTFail("Expected morning wake at 8:35 after saving, found: \(wake.exists ? wake.label : "missing")")
            return
        }
        revealWakeControl(app.buttons["history.wake.edit"], app: app)
        captureMorningWake("\(linked ? "linked" : "standalone")-same-day-after-save", app: app)
        let detail = app.navigationBars["Day detail"]
        let done = detail.buttons["Done"]
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 10))
        done.tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 15), "Day detail remained open after tapping Done.")
        let observed = event("record:\(wakeID)", app: app)
        reveal(observed, app: app)
        XCTAssertTrue(observed.label.contains("8:35"), "Today's Plan must reload the observed correction: \(observed.label)")
        if linked {
            selectYesterdayOnHome(in: app)
            let night = event("record:\(completedNightID)", app: app)
            reveal(night, app: app)
            XCTAssertTrue(night.label.contains("Night sleep"), night.label)
            night.tap()
            let calendar = Calendar.current
            let yesterday = calendar.date(byAdding: .day, value: -1, to: Date())!
            let start = calendar.date(bySettingHour: 20, minute: 30, second: 0, of: yesterday)!
            let end = calendar.date(bySettingHour: 8, minute: 35, second: 0, of: Date())!
            let minutes = Int(end.timeIntervalSince(start) / 60)
            XCTAssertEqual(app.staticTexts["home.plan.focus.value"].label, "\(minutes / 60)h \(minutes % 60)m")
        }
        captureMorningWake("\(linked ? "linked" : "standalone")-refreshed-plan", app: app)
    }

    private func captureMorningWake(_ name: String, app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "MORNING-WAKE-TEST-ONLY-\(name)"
        image.lifetime = .keepAlways
        add(image)
    }

    private func revealWakeControl(_ element: XCUIElement, app: XCUIApplication, editor: Bool = false) {
        if editor {
            // Start scroll gestures above the fixed Save Changes footer, even at AX sizes.
            TestScrollViewport.recording(app, title: "Edit Morning Wake", prefix: "home.wake").reveal(element)
            return
        }
        let scroll = app.scrollViews["history.day.scroll"]
        let navigation = app.navigationBars["Day detail"]
        guard navigation.existsOrWait(timeout: 10), scroll.existsOrWait(timeout: 10) else {
            XCTFail("The expected editor did not appear: \(app.debugDescription)")
            return
        }
        var previousY: CGFloat?
        var stalledMoves = 0
        for move in 0...10 {
            guard navigation.exists, scroll.exists else {
                XCTFail("The expected editor must remain in front: \(app.debugDescription)")
                return
            }
            let window = app.windows.firstMatch
            let bounds = window.frame
            let body = bounds.intersection(scroll.frame)
            let top = max(body.minY, navigation.frame.maxY)
            let viewport = CGRect(x: body.minX, y: top, width: body.width, height: body.maxY - top).insetBy(dx: 2, dy: 2)
            let frame = element.exists ? element.frame : .null
            if !frame.isNull && !frame.isEmpty {
                let fits = frame.height <= viewport.height && frame.width <= viewport.width
                let visible = fits ? viewport.contains(frame) : viewport.contains(CGPoint(x: frame.midX, y: frame.midY))
                if visible && element.isHittable { return }
                if let previousY, abs(previousY - frame.midY) < 1 { stalledMoves += 1 }
                else { stalledMoves = 0 }
                previousY = frame.midY
            }
            guard move < 10, stalledMoves < 2, !viewport.isEmpty else { break }
            let distance = frame.isNull ? viewport.height : frame.midY - viewport.midY
            let up = distance < 0
            let step = min(max(30, abs(distance)), viewport.height * 0.72)
            let start = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: viewport.minX + 8 - bounds.minX,
                dy: viewport.minY + viewport.height * (up ? 0.12 : 0.88) - bounds.minY))
            let end = start.withOffset(CGVector(dx: 0, dy: up ? step : -step))
            // Drag the content margin, away from the wheel and full-width AX actions.
            start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0)
        }
        captureMorningWake("unreachable-control", app: app)
        XCTFail("Wake correction control was not reachable: \(element)\n\(app.debugDescription)")
    }

    func testUnifiedHomeCapturesPlanOverviewAndScopedCoachInBothAppearances() throws {
        for dark in [false, true] {
            let theme = dark ? "dark" : "light"
            let app = launch("approved-active", dark: dark)
            XCTAssertTrue(app.staticTexts["home.plan.status"].label.contains("Sleeping now · Nap 2"))
            XCTAssertFalse(app.staticTexts["Days with records"].exists)
            XCTAssertFalse(app.descendants(matching: .any)["home.sleep.summary"].firstMatch.exists)
            capture("active-\(theme)-plan", app: app)
            let overview = app.buttons["home.overview.details"]
            reveal(overview, app: app)
            XCTAssertEqual(app.staticTexts["home.overview.total"].label, "1h 28m")
            capture("active-\(theme)-overview", app: app)

            let first = event("record:\(historicalNapID)", app: app)
            reveal(first, app: app)
            first.tap()
            let edit = app.buttons["home.plan.editNap"]
            reveal(edit, app: app)
            XCTAssertFalse(app.buttons["home.plan.finishNap"].exists)
            XCTAssertFalse(app.buttons["home.plan.addBreak"].exists)
            XCTAssertTrue(app.staticTexts["home.plan.status"].label.contains("Sleeping now · Nap 2"))
            capture("completed-nap-selected-\(theme)", app: app)
            let coach = app.buttons["home.plan.coach"]
            reveal(coach, app: app)
            XCTAssertTrue(coach.label.contains("See coach guidance for this nap"), coach.label)
            coach.tap()
            XCTAssertTrue(app.staticTexts["About this nap"].existsOrWait(timeout: 5))
            XCTAssertTrue(app.staticTexts["Your next step"].existsOrWait(timeout: 5))
            XCTAssertFalse(app.descendants(matching: .any)["home.coach.estimate"].firstMatch.exists)
            assertCoachSheetDocked(in: app)
            capture("selected-nap-coach-\(theme)", app: app)
            app.buttons["home.coach.close"].tap()
            waitForDismissal(app.buttons["home.coach.close"])

            selectYesterdayOnHome(in: app)
            let historic = app.buttons["home.plan.backToToday"]
            XCTAssertTrue(historic.existsOrWait(timeout: 5))
            XCTAssertFalse(app.buttons["home.plan.finishNap"].exists)
            capture("historical-\(theme)", app: app)
            reveal(overview, app: app)
            overview.tap()
            let dayCoach = app.buttons["history.day.coach"]
            let detail = TestScrollViewport.dayDetail(app)
            XCTAssertTrue(detail.scroll.existsOrWait(timeout: 5))
            // Coach is the last action. Scroll to the footer before targeting it
            // so a short edge drag cannot activate the adjacent Review link.
            detail.scroll.swipeUp()
            detail.tap(dayCoach)
            XCTAssertTrue(app.staticTexts["About this day"].existsOrWait(timeout: 5))
            capture("historical-day-coach-\(theme)", app: app)
            try app.terminateAndWait()
        }
    }

    func testContextualBedtimeCoachFitsContentAndKeepsControlsReachable() throws {
        var shortLightTop: CGFloat?
        for (dark, large, long) in [(false, false, false), (true, false, false), (false, false, true), (true, true, false)] {
            let app = launch("coach-bedtime", dark: dark, large: large, longCoachGuidance: long)
            let date = app.buttons["home.plan.date"]
            let selectedDay = date.label
            let coach = app.buttons["home.plan.coach"]
            let ready = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == true AND label CONTAINS %@", "See coach guidance for bedtime"),
                object: coach)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
            // Let XCTest choose a hit point on the visible button at tap time.
            TestScrollViewport.home(app).reveal(coach)
            let frame = coach.frame
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44)
            coach.tap()

            let title = app.staticTexts["About this bedtime"]
            guard title.existsOrWait(timeout: 15) else {
                capture("bedtime-coach-did-not-open", app: app)
                XCTFail("Bedtime coach did not open after tapping the ready button.\n\(app.debugDescription)")
                return
            }
            XCTAssertTrue(app.staticTexts["Expected bedtime · Today"].exists)
            let estimate = app.staticTexts["home.coach.estimateTime"]
            XCTAssertTrue(estimate.existsOrWait(timeout: 5))
            XCTAssertEqual(app.staticTexts["home.coach.summaryLabel"].label, "Suggested bedtime window")
            XCTAssertEqual(estimate.label, "18:55–19:25")
            XCTAssertEqual(app.staticTexts["home.coach.estimateSource"].label, "Age-based")
            let interpretation = app.staticTexts["A gentle guide for this evening"]
            let nextStep = app.staticTexts["Your next step"]
            let basis = app.staticTexts["home.coach.basis"]

            assertCoachSheetDocked(in: app)
            let done = app.buttons["home.coach.done"]
            let close = app.buttons["home.coach.close"]
            if !dark && !long { shortLightTop = close.frame.minY }
            if long && app.windows.firstMatch.frame.height >= 750 {
                XCTAssertLessThan(close.frame.minY, try XCTUnwrap(shortLightTop))
            }
            if !long && !large {
                let explanation = app.staticTexts.matching(
                    NSPredicate(format: "label BEGINSWITH %@", "The estimated window is a planning reference")).firstMatch
                assertCoachSectionOrder([title, estimate, interpretation, explanation, nextStep, basis, done])
            }

            let name = large ? "dark-large-text" : long ? "light-long" : dark ? "dark" : "light"
            capture("bedtime-coach-\(name)", app: app)
            let scroll = app.scrollViews["home.coach.scroll"]
            if long || large {
                XCTAssertTrue(scroll.isHittable)
                let initialY = nextStep.exists ? nextStep.frame.minY : CGFloat.infinity
                let closeY = close.frame.minY
                let doneY = done.frame.maxY
                scroll.swipeUp()
                for _ in 0..<5 {
                    if basis.exists && basis.frame.maxY <= scroll.frame.maxY { break }
                    scroll.swipeUp()
                }
                XCTAssertTrue(nextStep.exists)
                XCTAssertLessThan(nextStep.frame.minY, initialY)
                XCTAssertLessThanOrEqual(basis.frame.maxY, scroll.frame.maxY + 2)
                XCTAssertTrue(close.isHittable && done.isHittable)
                XCTAssertEqual(close.frame.minY, closeY, accuracy: 2)
                XCTAssertEqual(done.frame.maxY, doneY, accuracy: 2)
                capture("bedtime-coach-\(name)-scrolled", app: app)
            } else {
                XCTAssertFalse(scroll.exists)
            }
            XCTAssertEqual(basis.label, "Based on age guidance.")
            (large ? close : done).tap()
            waitForDismissal(title)
            XCTAssertEqual(date.label, selectedDay)
            XCTAssertTrue(coach.label.contains("See coach guidance for bedtime"))
            if !large && !long {
                assertRecordedNapCoach(in: app, dark: dark)
            }
            try app.terminateAndWait()
        }
    }

    private func assertRecordedNapCoach(in app: XCUIApplication, dark: Bool) {
        let date = app.buttons["home.plan.date"]
        let selectedDay = date.label
        let nap = event("record:\(parentID)", app: app)
        let home = TestScrollViewport.home(app)
        home.tap(nap)
        home.tap(app.buttons["home.plan.coach"])
        let title = app.staticTexts["About this nap"]
        XCTAssertTrue(title.existsOrWait(timeout: 5))
        XCTAssertTrue(app.staticTexts["Nap 1 · Today"].exists)
        let interval = app.staticTexts["home.coach.summaryValue"]
        XCTAssertTrue(interval.existsOrWait(timeout: 5))
        XCTAssertEqual(app.staticTexts["home.coach.summaryLabel"].label, "Recorded nap")
        XCTAssertEqual(interval.label, "12:25–13:25")
        XCTAssertEqual(app.staticTexts["home.coach.summaryDetail"].label, "1h net sleep")
        XCTAssertFalse(app.staticTexts["home.coach.summaryStatus"].exists)
        XCTAssertFalse(app.staticTexts["home.coach.estimateSource"].exists)
        XCTAssertFalse(app.staticTexts["home.coach.estimateTime"].exists)
        let interpretation = app.staticTexts["What this nap shows"]
        let explanation = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "This nap contributed 1h of recorded sleep.")).firstMatch
        let nextStep = app.staticTexts["Your next step"]
        let basis = app.staticTexts["home.coach.basis"]
        XCTAssertEqual(basis.label, "Based on recorded sleep times and any recorded awake breaks.")
        let done = app.buttons["home.coach.done"]
        assertCoachSheetDocked(in: app)
        assertCoachSectionOrder([title, interval, interpretation, explanation, nextStep, basis, done])
        capture(dark ? "recorded-nap-coach-dark" : "recorded-nap-coach-light", app: app)
        done.tap()
        waitForDismissal(title)
        XCTAssertEqual(date.label, selectedDay)
        XCTAssertTrue(nap.isSelected)
    }

    func testOngoingNightCoachShowsElapsedAndGuidesRecordingTheEnd() {
        let app = launch("night-before-midnight")
        let status = app.staticTexts["home.plan.status"]
        let active = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Sleeping now · Night sleep"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [active], timeout: 5), .completed)
        TestScrollViewport.home(app).tap(app.buttons["home.plan.coach"])
        XCTAssertTrue(app.staticTexts["About this night"].existsOrWait(timeout: 5))
        let time = app.staticTexts["home.coach.summaryValue"]
        XCTAssertTrue(time.existsOrWait(timeout: 5))
        XCTAssertEqual(app.staticTexts["home.coach.summaryLabel"].label, "Night sleep started")
        XCTAssertEqual(time.label, "19:05")
        XCTAssertEqual(app.staticTexts["home.coach.summaryDetail"].label, "1h 26m elapsed since start")
        XCTAssertEqual(app.staticTexts["home.coach.summaryStatus"].label, "In progress")
        XCTAssertFalse(app.staticTexts["home.coach.estimateSource"].exists)
        XCTAssertTrue(app.staticTexts["This night is in progress"].exists)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "record the end when your baby wakes")).firstMatch.exists)
        XCTAssertEqual(app.staticTexts["home.coach.basis"].label, "Based on the recorded start time.")
    }

    private func assertCoachSectionOrder(_ elements: [XCUIElement], file: StaticString = #filePath, line: UInt = #line) {
        for element in elements {
            XCTAssertTrue(element.exists, element.debugDescription, file: file, line: line)
        }
        let positions = elements.map { $0.frame.minY }
        for (above, below) in zip(positions, positions.dropFirst()) {
            XCTAssertLessThan(above, below, file: file, line: line)
        }
    }

    func testRecordedWakeAndNightCoachKeepTheirOwnContextWithoutAnEstimate() throws {
        for dark in [false, true] {
            let app = launch("completed-event-icons", dark: dark)
            let date = app.buttons["home.plan.date"]
            let selectedDay = date.label
            let home = TestScrollViewport.home(app)
            let selections = [(wakeID, "About this morning wake"), (completedNightID, "About this night")]
            for (id, title) in selections {
                home.tap(event("record:\(id)", app: app))
                home.tap(app.buttons["home.plan.coach"])
                let heading = app.staticTexts[title]
                XCTAssertTrue(heading.existsOrWait(timeout: 5))
                XCTAssertTrue(app.staticTexts["Your next step"].existsOrWait(timeout: 5))
                XCTAssertFalse(app.descendants(matching: .any)["home.coach.estimate"].firstMatch.exists)
                assertCoachSheetDocked(in: app)
                if id == completedNightID {
                    capture(dark ? "night-coach-docked-dark" : "night-coach-docked-light", app: app)
                }
                app.buttons["home.coach.done"].tap()
                waitForDismissal(heading)
                XCTAssertEqual(date.label, selectedDay)
                XCTAssertTrue(event("record:\(id)", app: app).isSelected)
            }
            try app.terminateAndWait()
        }
    }

    private func assertCoachSheetDocked(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch.frame
        let sheet = app.descendants(matching: .any)["home.coach.sheet"].firstMatch
        let close = app.buttons["home.coach.close"]
        let done = app.buttons["home.coach.done"]
        let fitted = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                guard sheet.exists, close.isHittable, done.isHittable else { return false }
                // Resolve the sheet once per poll so both gaps use the same position.
                let sheetTop = sheet.frame.minY
                let exposedHeight = sheetTop - window.minY
                let topGap = close.frame.minY - sheetTop
                let bottomGap = window.maxY - done.frame.maxY
                return exposedHeight >= window.height * 0.16 && topGap <= 72 && (26...72).contains(bottomGap)
            },
            object: sheet
        )
        // A single accessibility pass can take five seconds on the compact runner.
        XCTAssertEqual(XCTWaiter.wait(for: [fitted], timeout: 15), .completed, app.debugDescription, file: file, line: line)
        XCTAssertGreaterThanOrEqual(close.frame.height, 44, file: file, line: line)
        XCTAssertGreaterThanOrEqual(done.frame.height, 44, file: file, line: line)
        let homeDate = app.buttons["home.plan.date"]
        XCTAssertFalse(homeDate.exists && homeDate.isHittable, file: file, line: line)
    }

    func testRecordedWakeNearBedtimeKeepsWakeActionsInBothAppearances() throws {
        for dark in [false, true] {
            let theme = dark ? "dark" : "light"
            let app = launch("approved-wake-near-bedtime", dark: dark)
            let record = app.buttons["home.plan.recordNight"]
            reveal(record, app: app)
            capture("expected-bedtime-\(theme)", app: app)
            let wake = event("record:\(wakeID)", app: app)
            reveal(wake, app: app)
            wake.tap()
            XCTAssertFalse(record.exists)
            let edit = app.buttons["home.plan.editWake"]
            reveal(edit, app: app)
            capture("recorded-wake-near-bedtime-\(theme)", app: app)
            edit.tap()
            XCTAssertTrue(app.navigationBars["Edit Morning Wake"].existsOrWait(timeout: 5))
            try app.terminateAndWait()
        }
    }

    func testAwakeForecastAndNightInLightAndDark() throws {
        for dark in [false, true] {
            let theme = dark ? "dark" : "light"
            let awake = launch("approved-awake", dark: dark)
            // Home can render the current status before the forecast is ready.
            let planned = event("nextNap", app: awake)
            XCTAssertTrue(planned.existsOrWait(timeout: 10))
            let status = awake.staticTexts["home.plan.status"]
            reveal(status, app: awake)
            XCTAssertEqual(status.label, "Awake for 2h 28m")
            status.tap()
            let duration = awake.buttons["home.plan.showEstimate"]
            XCTAssertTrue(duration.existsOrWait(timeout: 5))
            reveal(planned, app: awake)
            planned.tap()
            waitForDismissal(duration)
            let estimate = awake.buttons["home.plan.estimate"]
            XCTAssertTrue(estimate.existsOrWait(timeout: 5))
            reveal(estimate, app: awake)
            XCTAssertTrue(estimate.label.contains("Next nap"), estimate.label)
            estimate.tap()
            XCTAssertTrue(awake.staticTexts["Next nap estimate"].existsOrWait(timeout: 5))
            let closeEstimate = awake.buttons["home.plan.estimate.done"]
            XCTAssertTrue(closeEstimate.hittableOrWait())
            closeEstimate.tap()
            waitForDismissal(closeEstimate)
            XCTAssertTrue(awake.buttons["home.plan.addNap"].exists)
            XCTAssertFalse(awake.buttons["home.plan.finishNap"].exists)
            capture("awake-next-nap-\(theme)", app: awake)
            try awake.terminateAndWait()

            let night = launch("night-after-midnight", dark: dark)
            let end = night.buttons["home.plan.endSleep"]
            reveal(end, app: night)
            XCTAssertTrue(night.staticTexts["home.plan.status"].label.contains("Sleeping now · Night sleep"))
            XCTAssertTrue(night.buttons["home.plan.wokeUp"].isEnabled)
            capture("active-night-\(theme)", app: night)
            TestScrollViewport.home(night).tap(night.buttons["home.plan.details"])
            let details = night.scrollViews["home.plan.night.scroll"]
            XCTAssertTrue(details.existsOrWait(timeout: 5))
            let nap = details.buttons["home.plan.event.record:\(historicalNapID)"]
            XCTAssertTrue(nap.existsOrWait(timeout: 5), "The overnight plan retains the nap from the night’s owning day.")
            let closeNight = night.buttons["home.plan.night.done"]
            XCTAssertTrue(closeNight.hittableOrWait())
            closeNight.tap()
            waitForDismissal(details)
            waitForDismissal(closeNight)
            TestScrollViewport.home(night).tap(night.buttons["home.plan.wokeUp"])
            let backAsleep = night.buttons["home.plan.backAsleep"]
            XCTAssertTrue(backAsleep.existsOrWait(timeout: 5))
            XCTAssertFalse(backAsleep.isEnabled, "The wake has not reached one minute.")
            TestScrollViewport.home(night).tap(night.buttons["home.plan.undoWake"])
            XCTAssertTrue(night.buttons["home.plan.endSleep"].existsOrWait(timeout: 5))
            XCTAssertFalse(backAsleep.exists)
            try night.terminateAndWait()
        }
    }

    func testEmptyPlanInDarkMode() {
        let app = launch("empty", dark: true)
        assertEmptyDayArc(app)
        capture("empty-dark", app: app)
    }

    func testMultipleNapLabelsAndCoachStayReachableAtAccessibilitySize() {
        let app = launch("many", dark: true, large: true)
        let last = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Nap 5")).firstMatch
        reveal(last, app: app)
        last.tap()
        let coach = app.buttons["home.plan.coach"]
        reveal(coach, app: app)
        XCTAssertGreaterThanOrEqual(coach.frame.height, 44)
        XCTAssertTrue(coach.label.contains("See coach guidance for this nap"))
        capture("multi-nap-dark-accessibility", app: app)
        coach.tap()
        XCTAssertTrue(app.staticTexts["About this nap"].existsOrWait(timeout: 5))
    }
}

/// The date is also the scroll anchor when checking the plan after a recording edit.
@MainActor
@discardableResult
private func revealHomeDate(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement? {
    let home = TestScrollViewport.home(app)
    let dates = home.scroll.buttons.matching(identifier: "home.plan.date")
    let date = dates.firstMatch
    guard app.wait(for: .runningForeground, timeout: 5),
          date.existsOrWait(timeout: 10), dates.count == 1,
          home.reveal(date, waitForStableHit: true, file: file, line: line) != nil else {
        XCTContext.runActivity(named: "Home date unavailable") { activity in
            activity.add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
            let addSleep = app.buttons["recording.addSleep"]
            let cover = app.descendants(matching: .any)["privacy.windowCover"].firstMatch
            let state = date.exists
                ? "frame=\(date.frame), enabled=\(date.isEnabled), hittable=\(date.isHittable)"
                : "missing"
            XCTFail("""
                Home date unavailable: \(state), matches=\(dates.count), app=\(app.state),
                privacy cover=\(cover.exists), Add Sleep hittable=\(addSleep.exists && addSleep.isHittable).
                \(app.debugDescription)
                """, file: file, line: line)
        }
        return nil
    }
    return date
}

@MainActor
private func choosePastDayOnHome(in app: XCUIApplication, select: () -> Void) {
    guard let date = revealHomeDate(in: app) else { return }
    date.tap()
    let yesterday = app.buttons["home.date.yesterday"]
    guard yesterday.hittableOrWait() else {
        XCTFail("The sleep day picker did not open.\n\(app.debugDescription)")
        return
    }
    select()
    XCTAssertTrue(yesterday.waitForNonExistence(timeout: 5), "The sleep day picker did not close.")
    XCTAssertTrue(app.buttons["home.plan.backToToday"].existsOrWait(timeout: 5),
                  "Home did not switch to a past day.\n\(app.debugDescription)")
}

@MainActor
func selectYesterdayOnHome(in app: XCUIApplication) {
    choosePastDayOnHome(in: app) {
        app.buttons["home.date.yesterday"].tap()
    }
}

/// Selects the fixture's actual owning day through the same Plan calendar used at runtime.
@MainActor
func selectHomeSleepDay(_ date: Date, in app: XCUIApplication, calendar: Calendar = .current) {
    let today = Date()
    guard !calendar.isDate(date, inSameDayAs: today) else { return }
    if calendar.isDateInYesterday(date) {
        selectYesterdayOnHome(in: app)
        return
    }

    choosePastDayOnHome(in: app) {
        let picker = app.scrollViews["home.date.picker"]
        let window = app.windows.firstMatch.frame
        if !calendar.isDate(date, equalTo: today, toGranularity: .month) {
            let previous = app.buttons["DatePicker.PreviousMonth"].firstMatch
            XCTAssertTrue(previous.waitForStableHitTarget(in: picker, clippedTo: window))
            previous.tap()
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        let target = app.buttons[formatter.string(from: date)].firstMatch
        XCTAssertTrue(target.waitForStableHitTarget(in: picker, clippedTo: window))
        target.tap()
        let show = app.buttons["home.date.show"]
        TestScrollViewport(app: app, scroll: picker).reveal(show)
        show.tap()
    }
}
