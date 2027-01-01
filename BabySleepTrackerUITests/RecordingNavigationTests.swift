import XCTest

@MainActor
extension XCTestCase {
    func confirmBackfilledNight(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let confirm = app.buttons["recording.backfill.confirm"]
        guard !reveal(confirm, in: app).isNull else { return }
        XCTAssertTrue(confirm.isEnabled, file: file, line: line)
        confirm.tap()

        let save = app.buttons["recording.save"]
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: save)
        guard XCTWaiter.wait(for: [enabled], timeout: 5) == .completed else {
            recordingDiagnostics("backfill-save-disabled", element: confirm, app: app)
            XCTFail("Confirming the observed times did not enable Save.", file: file, line: line)
            return
        }
        XCTAssertTrue(save.isHittable, file: file, line: line)
    }

    @discardableResult
    fileprivate func reveal(_ element: XCUIElement, in app: XCUIApplication) -> CGRect {
        for _ in 0..<8 {
            if element.exists && element.isHittable {
                // Read once per gesture. Each XCUIElement property queries the app again.
                let identifier = element.identifier
                let form = app.collectionViews.containing(.any, identifier: identifier).firstMatch
                let scroll = app.scrollViews.containing(.any, identifier: identifier).firstMatch
                let window = app.windows.firstMatch.frame
                var viewport = (form.exists ? form.frame : (scroll.exists ? scroll.frame : window)).intersection(window)
                let addSleep = app.buttons["recording.addSleep"]
                if identifier.hasPrefix("sleep."), addSleep.exists, addSleep.isHittable {
                    // Keep the visible target inside the scroll area above the tab bar.
                    viewport.size.height = max(0, min(viewport.maxY, addSleep.frame.minY) - viewport.minY)
                }
                if identifier == "recording.backfill.confirm" {
                    let save = app.buttons["recording.save"]
                    let saveFrame = save.exists ? save.frame : .null
                    if !saveFrame.isEmpty {
                        // RecordingScreen's fixed bottom inset starts 12pt above Save.
                        // A control can report hittable while partially covered by Save.
                        viewport.size.height = max(0, min(viewport.maxY, saveFrame.minY - 12) - viewport.minY)
                    } else {
                        recordingDiagnostics("missing-save-viewport", element: element, app: app)
                        XCTFail("Could not measure the fixed recording Save area.")
                        return .null
                    }
                }
                // A partially visible button can be hittable while its tap center is offscreen.
                let frame = element.frame
                if !frame.isEmpty && viewport.contains(frame) { return viewport }
            }
            app.swipeUp()
        }
        recordingDiagnostics("visibility-failure", element: element, app: app)
        XCTFail("Could not fully reveal \(element.identifier) within eight scroll gestures.")
        return .null
    }

    func setOngoing(_ enabled: Bool, in app: XCUIApplication, title: String? = nil,
                    file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.switches["recording.ongoing"]
        let control = toggle.switches.firstMatch
        let save = app.buttons["recording.save"]
        let end = app.buttons["recording.end.edit"]
        let notice = app.descendants(matching: .any)["recording.ongoingNotice"].firstMatch
        let form = TestScrollViewport(app: app, scroll: app.scrollViews["recording.scroll"],
                                      navigation: title.map { app.navigationBars[$0] }, footer: save)
        func fail(_ message: String) {
            let value = control.exists ? String(describing: control.value) : "missing"
            let saveTitle = save.exists ? save.label : "missing"
            recordingDiagnostics("ongoing-value-failure", element: toggle, app: app)
            XCTFail("\(message) Native switch: \(value), end field: \(end.exists), ongoing notice: \(notice.exists), save: \(saveTitle)",
                    file: file, line: line)
        }
        guard save.existsOrWait(timeout: 5), !save.frame.isEmpty else {
            fail("Could not measure the fixed recording Save area.")
            return
        }
        guard let viewport = form.reveal(toggle, file: file, line: line) else { return }
        let wasOngoing = !enabled
        guard toggle.value as? String == (wasOngoing ? "1" : "0"),
              end.exists == !wasOngoing, notice.exists == wasOngoing else {
            fail("The test must exercise a real Still Sleeping transition.")
            return
        }

        let window = app.windows.firstMatch
        let screen = window.frame
        guard control.waitForStableHitTarget(in: toggle, clippedTo: viewport),
              toggle.isHittable, toggle.isEnabled, viewport.contains(toggle.frame),
              let target = try? control.snapshot(), target.isEnabled,
              !target.frame.isEmpty, viewport.contains(target.frame) else {
            fail("Still Sleeping is not fully accessible above Save.")
            return
        }
        // A coordinate anchored to the nested SwiftUI switch resolves it repeatedly
        // during event synthesis. Use its measured center for one press in the scroll view.
        let center = CGPoint(x: target.frame.midX, y: target.frame.midY)
        let point = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: center.x - screen.minX, dy: center.y - screen.minY))
        point.press(forDuration: 0.2)

        let expected = enabled ? "1" : "0"
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: toggle)
        let endUpdated = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == %@", NSNumber(value: !enabled)), object: end
        )
        let noticeUpdated = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == %@", NSNumber(value: enabled)), object: notice
        )
        guard XCTWaiter.wait(for: [changed, endUpdated, noticeUpdated], timeout: 10) == .completed,
              toggle.value as? String == expected, end.exists == !enabled, notice.exists == enabled else {
            fail("Still Sleeping did not settle to \(expected) after one press at \(center).")
            return
        }
    }

    fileprivate func recordingDiagnostics(_ reason: String, element: XCUIElement, app: XCUIApplication) {
        let save = app.buttons["recording.save"]
        capture("recording-\(reason)", app: app)
        print(app.debugDescription)
        let description = element.exists
            ? "frame=\(element.frame), hittable=\(element.isHittable), value=\(String(describing: element.value))"
            : "element is absent"
        let saveFrame = save.exists ? String(describing: save.frame) : "absent"
        print("Recording \(reason): \(description), saveFrame=\(saveFrame), window=\(app.windows.firstMatch.frame)")
    }

    fileprivate func capture(_ name: String, app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}

@MainActor
final class RecordingNavigationTests: XCTestCase {
    private let parentID = "11111111-1111-1111-1111-111111111111"

    private func launch(accessibilitySize: Bool = false, appearance: String = "light", referenceCapture: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        if referenceCapture { app.launchEnvironment["RECORDING_REFERENCE_SCREENSHOTS"] = "1" }
        app.launchArguments += ["-appAppearance", appearance]
        if accessibilitySize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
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

    func testHistoryEditNapUsesSharedCardAndCancelPreservesRecord() {
        let app = launch()
        let day = Calendar.current.startOfDay(for: Date().addingTimeInterval(-7200))
        app.buttons["History"].tap()
        let selected = app.buttons["history.strip.\(Int(day.timeIntervalSince1970))"]
        let history = TestScrollViewport.history(app)
        history.selectHistoryDate(selected)
        let row = app.buttons["history.records.\(parentID)"]
        XCTAssertTrue(row.existsOrWait(timeout: 5))
        history.reveal(row)
        let saved = row.label
        row.tap()
        let editor = app.navigationBars["Edit Nap"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        XCTAssertTrue(app.buttons["recording.kind.nap"].isSelected)
        XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "Nap duration")
        XCTAssertTrue(app.buttons["recording.addBreak"].exists)
        XCTAssertFalse(app.switches["recording.ongoing"].exists)
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: editor)
        XCTAssertTrue(row.existsOrWait(timeout: 5))
        XCTAssertEqual(row.label, saved)
        XCTAssertTrue(selected.isSelected)
    }

    func testHistoryMonthPreviewOpensTheSelectedNightAndItsAwakeBreak() throws {
        let app = launch(appearance: "dark", referenceCapture: true)
        let calendar = Calendar.current
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: Date()))
        let end = try XCTUnwrap(calendar.date(bySettingHour: 6, minute: 30, second: 0, of: yesterday))
        let owner = calendar.startOfDay(for: end.addingTimeInterval(-8 * 3600))
        // The fixture ends yesterday, so there is always a second selectable date in this month.
        let step = calendar.component(.day, from: owner) == 1 ? 1 : -1
        let other = calendar.startOfDay(for: try XCTUnwrap(calendar.date(byAdding: .day, value: step, to: owner)))
        let history = TestScrollViewport.history(app)
        app.buttons["History"].tap()
        let selected = app.buttons["history.strip.\(Int(owner.timeIntervalSince1970))"]
        history.selectHistoryDate(selected)
        app.buttons["history.range.month"].tap()

        let original = app.buttons["history.month.\(Int(owner.timeIntervalSince1970))"]
        let adjacent = app.buttons["history.month.\(Int(other.timeIntervalSince1970))"]
        let metric = app.buttons["history.month.metric.night"]
        XCTAssertTrue(metric.existsOrWait(timeout: 5))
        metric.tap()
        XCTAssertTrue(metric.isSelected)
        history.reveal(adjacent)
        adjacent.tap()
        XCTAssertTrue(adjacent.isSelected)
        XCTAssertFalse(selected.exists)
        history.reveal(original)
        original.tap()
        XCTAssertTrue(original.isSelected)
        history.tap(app.buttons["history.month.preview"])
        XCTAssertTrue(selected.existsOrWait(timeout: 5))
        XCTAssertTrue(selected.isSelected)

        let pause = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.break.'")).firstMatch
        history.reveal(pause)
        XCTAssertTrue(pause.label.contains("37"), pause.label)
        pause.tap()
        XCTAssertTrue(app.buttons["history.break.edit"].existsOrWait(timeout: 5))
        let duration = app.descendants(matching: .any).matching(identifier: "history.break.duration").firstMatch
        XCTAssertTrue(duration.existsOrWait(timeout: 5))
        XCTAssertTrue(duration.label.contains("37m"), duration.label)
        app.buttons["history.break.done"].tap()
        XCTAssertTrue(app.buttons["history.break.done"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(selected.isSelected)
    }

    func testHistoryEditNightShowsBothDatesAndSavedBreakAndCancelPreservesRecord() throws {
        let app = launch(appearance: "dark", referenceCapture: true)
        let calendar = Calendar.current
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: Date()))
        let end = try XCTUnwrap(calendar.date(bySettingHour: 6, minute: 30, second: 0, of: yesterday))
        let start = end.addingTimeInterval(-8 * 3600)
        let day = calendar.startOfDay(for: start)
        app.buttons["History"].tap()
        let selected = app.buttons["history.strip.\(Int(day.timeIntervalSince1970))"]
        let history = TestScrollViewport.history(app)
        history.selectHistoryDate(selected)
        let row = app.buttons["history.records.\(parentID)"]
        XCTAssertTrue(row.existsOrWait(timeout: 5))
        history.reveal(row)
        let saved = row.label
        row.tap()
        let editor = app.navigationBars["Edit Night Sleep"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        XCTAssertTrue(app.buttons["recording.kind.night"].isSelected)
        XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "Sleep duration")
        XCTAssertEqual(app.staticTexts["recording.duration"].label, "8 h")
        let format = DateFormatter()
        format.dateFormat = "d MMM yyyy"
        XCTAssertEqual(app.buttons["recording.date.edit"].value as? String,
                       format.string(from: start) + " – " + format.string(from: end))
        XCTAssertTrue(app.buttons["recording.start.edit"].exists)
        XCTAssertTrue(app.buttons["recording.end.edit"].exists)
        let pause = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'recording.break.saved.'")).firstMatch
        reveal(pause, in: app)
        XCTAssertTrue(pause.label.contains("37"), pause.label)
        XCTAssertEqual(app.buttons["recording.addBreak"].value as? String, "Saved net sleep: 7 h 23 m")
        capture("edit-night-overnight-dark", app: app)
        setOngoing(true, in: app)
        XCTAssertFalse(app.buttons["recording.end.edit"].exists)
        XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "End unconfirmed")
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: editor)
        XCTAssertTrue(row.existsOrWait(timeout: 5))
        XCTAssertEqual(row.label, saved)
        XCTAssertTrue(selected.isSelected)
    }

    func testHistorySleepRecordsAddNapUsesTheSharedCardAndSelectedDate() throws {
        let app = launch(referenceCapture: true)
        let calendar = Calendar.current
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: Date()))
        let nightEnd = try XCTUnwrap(calendar.date(bySettingHour: 6, minute: 30, second: 0, of: yesterday))
        let day = calendar.startOfDay(for: nightEnd.addingTimeInterval(-8 * 3600))
        app.buttons["History"].tap()
        let selected = app.buttons["history.strip.\(Int(day.timeIntervalSince1970))"]
        let history = TestScrollViewport.history(app)
        history.selectHistoryDate(selected)
        let add = app.buttons["history.records.add"]
        XCTAssertTrue(add.existsOrWait(timeout: 5))
        history.reveal(add)
        add.tap()
        let nap = app.buttons["history.records.nap"]
        XCTAssertTrue(nap.existsOrWait(timeout: 5))
        XCTAssertTrue(app.buttons["history.records.wake"].exists)
        XCTAssertFalse(app.buttons["history.records.night"].exists)
        nap.tap()
        let editor = app.navigationBars["Add Nap"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        XCTAssertTrue(app.buttons["recording.kind.nap"].isSelected)
        XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "Nap duration")
        let format = DateFormatter()
        format.dateFormat = "d MMM yyyy"
        XCTAssertEqual(app.buttons["recording.date.edit"].value as? String, format.string(from: day))
        XCTAssertFalse(app.switches["recording.ongoing"].exists)
        app.buttons["recording.end.edit"].tap()
        let end = app.navigationBars["End time"]
        XCTAssertTrue(end.existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["recording.time.stillSleeping"].exists)
        app.buttons["recording.time.cancel"].tap()
        waitForDismissal(of: end)
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: editor)
        XCTAssertTrue(selected.existsOrWait(timeout: 5))
        XCTAssertTrue(selected.isSelected)
    }

    func testHistoryPastNightUsesSharedCardAndRequiresConfirmationAfterSwitchingToOngoing() throws {
        let app = launch(appearance: "dark")
        let calendar = Calendar.current
        let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -3, to: calendar.startOfDay(for: Date())))
        app.buttons["History"].tap()
        let selected = app.buttons["history.strip.\(Int(day.timeIntervalSince1970))"]
        let history = TestScrollViewport.history(app)
        history.selectHistoryDate(selected)
        // The night action can be below the compact viewport until we scroll.
        let night = app.buttons["history.records.night"]
        history.tap(night)

        let editor = app.navigationBars["Record Night Sleep"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        let format = DateFormatter()
        format.dateFormat = "d MMM yyyy"
        XCTAssertEqual(app.buttons["recording.date.edit"].value as? String, format.string(from: day))
        XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "Sleep duration")
        XCTAssertFalse(app.buttons["recording.kind.nap"].exists)
        let wake = app.switches["recording.backfill.linkWake"]
        XCTAssertEqual(wake.value as? String, "0")
        let save = app.buttons["recording.save"]
        XCTAssertFalse(save.isEnabled)
        capture("record-night-history-dark", app: app)

        confirmBackfilledNight(in: app)
        setOngoing(true, in: app)
        XCTAssertFalse(wake.exists)
        XCTAssertFalse(save.isEnabled)
        XCTAssertEqual(app.buttons["recording.backfill.confirm"].label, "Confirm observed start")
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: editor)
        XCTAssertTrue(night.existsOrWait(timeout: 5))
        XCTAssertTrue(selected.isSelected)
    }

    func testHistoryEmptyTodayUsesTheSharedCardWithStillSleeping() {
        let app = launch(referenceCapture: true)
        app.buttons["History"].tap()
        let history = TestScrollViewport.history(app)
        let nap = app.buttons["history.records.nap"]
        XCTAssertTrue(nap.existsOrWait(timeout: 5))
        history.reveal(nap)
        nap.tap()
        XCTAssertTrue(app.navigationBars["Add Nap"].existsOrWait(timeout: 5))
        XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "Nap duration")
        setOngoing(true, in: app)
        XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "Elapsed so far")
        XCTAssertFalse(app.buttons["recording.end.edit"].exists)
    }

    func testAddNapCancelThenSaveDismissesAndPersists() throws {
        let app = launch()
        app.buttons["recording.addSleep"].tap()
        XCTAssertTrue(app.navigationBars["Add Nap"].existsOrWait(timeout: 5))
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: app.navigationBars["Add Nap"])
        app.buttons["recording.addSleep"].tap()
        let save = app.buttons["recording.save"]
        reveal(save, in: app)
        XCTAssertTrue(save.isEnabled, app.staticTexts["recording.validation"].exists
                      ? app.staticTexts["recording.validation"].label : "Save is disabled.")
        // The prefilled one-hour nap can start yesterday. Day detail owns it by start date.
        let interval = try XCTUnwrap(app.buttons["recording.date.edit"].value as? String)
        let firstDay = try XCTUnwrap(interval.components(separatedBy: " – ").first)
        let format = DateFormatter()
        format.dateFormat = "d MMM yyyy"
        let startDay = try XCTUnwrap(format.date(from: firstDay.replacingOccurrences(of: "Today, ", with: "")))
        save.tap()
        waitForDismissal(of: app.navigationBars["Add Nap"])
        XCTAssertTrue(app.buttons["recording.addSleep"].existsOrWait(timeout: 5))
        selectHomeSleepDay(startDay, in: app)
        TestScrollViewport.home(app).tap(app.buttons["home.overview.details"])
        let savedNap = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier != %@",
            "sleep.addBreak.", "sleep.addBreak.\(parentID)"
        )).firstMatch
        reveal(savedNap, in: app)
    }

    func testAddAwakeBreakFromRecordDoesNotOpenEditorAndRefreshesNetSleep() throws {
        let app = launch(accessibilitySize: true)
        selectHomeSleepDay(Date().addingTimeInterval(-7200), in: app)
        TestScrollViewport.home(app).tap(app.buttons["home.overview.details"])
        let addBreak = app.buttons["sleep.addBreak.\(parentID)"]
        let detail = TestScrollViewport.dayDetail(app)
        func tapAddBreak() {
            XCTAssertTrue(app.navigationBars["Day detail"].existsOrWait(timeout: 5))
            detail.reveal(addBreak)
            addBreak.tap()
        }
        tapAddBreak()
        XCTAssertTrue(app.navigationBars["Add Awake Break"].existsOrWait(timeout: 5))
        XCTAssertFalse(app.navigationBars["Edit Nap"].exists)
        let form = TestScrollViewport.recording(app, title: "Add Awake Break")
        let duration = app.staticTexts["recording.awakeDuration"]
        let start = app.buttons["recording.start.edit"]
        let originalStart = try XCTUnwrap(start.value as? String)
        let preset = app.buttons["recording.break.preset.15"]
        let decrease = app.buttons["recording.break.decrease"]
        let increase = app.buttons["recording.break.increase"]
        XCTAssertEqual(duration.label, "5 m")
        form.tap(preset)
        XCTAssertTrue(preset.isSelected)
        XCTAssertEqual(duration.label, "15 m")
        for control in [decrease, increase] {
            let frame = control.frame
            XCTAssertGreaterThanOrEqual(frame.height + TestScrollViewport.coordinateTolerance, 44)
            XCTAssertGreaterThanOrEqual(frame.width + TestScrollViewport.coordinateTolerance, 44)
        }
        form.tap(decrease)
        XCTAssertEqual(duration.label, "14 m")
        XCTAssertFalse(preset.isSelected)
        form.tap(increase)
        XCTAssertEqual(duration.label, "15 m")
        XCTAssertTrue(preset.isSelected)
        XCTAssertEqual(start.value as? String, originalStart)
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: app.navigationBars["Add Awake Break"])
        XCTAssertTrue(addBreak.existsOrWait(timeout: 5))
        tapAddBreak()
        XCTAssertTrue(app.navigationBars["Add Awake Break"].existsOrWait(timeout: 5))
        XCTAssertEqual(duration.label, "5 m", "Cancelled quick changes must not affect a new break.")
        let save = app.buttons["recording.save"]
        reveal(save, in: app)
        XCTAssertTrue(save.isEnabled, app.staticTexts["recording.validation"].exists
                      ? app.staticTexts["recording.validation"].label : "Save is disabled.")
        save.tap()
        waitForDismissal(of: app.navigationBars["Add Awake Break"])
        dismissSavedPlanUpdate(in: app)
        let netSleep = app.staticTexts["sleep.netSleep.\(parentID)"]
        XCTAssertTrue(netSleep.existsOrWait(timeout: 5))
        XCTAssertEqual(netSleep.label, "55m net sleep")
        // Reopening the same interval must disable save instead of creating a duplicate.
        tapAddBreak()
        reveal(save, in: app)
        XCTAssertFalse(save.isEnabled)
        form.reveal(duration)
        XCTAssertFalse(increase.isEnabled, "A one-minute adjustment cannot overlap a saved wake interval.")
    }

    func testRulerAdjustsOnlyTheSelectedTimeAndClosesBeforeSettling() throws {
        let app = launch(referenceCapture: true)
        app.buttons["recording.addSleep"].tap()
        let editor = app.navigationBars["Add Nap"]
        XCTAssertTrue(editor.existsOrWait(timeout: 5))
        let form = TestScrollViewport.recording(app, title: "Add Nap")
        let start = app.buttons["recording.start.quick"]
        let end = app.buttons["recording.end.quick"]
        let originalStart = try XCTUnwrap(start.value as? String)
        let originalEnd = try XCTUnwrap(end.value as? String)
        let earlier = app.buttons["recording.start.earlier"]
        let later = app.buttons["recording.start.later"]
        let adjustEnd = app.buttons["recording.end.earlier"]
        XCTAssertFalse(earlier.exists || adjustEnd.exists)

        form.tap(start)
        XCTAssertTrue(earlier.existsOrWait(timeout: 5))
        XCTAssertFalse(adjustEnd.exists)
        XCTAssertFalse(app.datePickers["recording.start.time"].exists)
        // The preset can start within five minutes of midnight. Stay on that local day.
        let moveEarlier = earlier.isEnabled
        form.tap(moveEarlier ? earlier : later)
        XCTAssertNotEqual(start.value as? String, originalStart)
        XCTAssertEqual(end.value as? String, originalEnd)
        XCTAssertEqual(app.staticTexts["recording.duration"].label, moveEarlier ? "1 h 5 m" : "55 m")
        form.tap(moveEarlier ? later : earlier)
        XCTAssertEqual(start.value as? String, originalStart)
        form.tap(end)
        XCTAssertTrue(adjustEnd.existsOrWait(timeout: 5))
        XCTAssertFalse(earlier.exists)
        form.tap(end)
        waitForDismissal(of: adjustEnd)
        XCTAssertEqual(end.value as? String, originalEnd)

        let manual = app.buttons["settling.manual"]
        form.reveal(manual)
        XCTAssertTrue(app.buttons["settling.start"].exists)
        XCTAssertTrue(app.buttons["recording.save"].isEnabled)
        manual.tap()
        XCTAssertTrue(app.textFields["settling.minutes"].existsOrWait(timeout: 5))
        XCTAssertFalse(app.buttons["recording.save"].isEnabled)
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: editor)
    }

    func testNativeTimeEditorCancelsWithoutChangesAndDoneAppliesSelection() throws {
        let app = launch()
        app.buttons["recording.addSleep"].tap()
        XCTAssertTrue(app.navigationBars["Add Nap"].existsOrWait(timeout: 5))
        let start = app.buttons["recording.start.edit"]
        let original = try XCTUnwrap(start.value as? String)
        XCTAssertEqual(app.switches["recording.ongoing"].value as? String, "0")
        XCTAssertTrue(app.buttons["recording.end.edit"].exists)
        app.buttons["recording.date.edit"].tap()
        XCTAssertTrue(app.datePickers["recording.start.date"].existsOrWait(timeout: 5))
        app.buttons["recording.time.cancel"].tap()
        waitForDismissal(of: app.navigationBars["Start time"])
        XCTAssertEqual(start.value as? String, original)
        start.tap()
        let picker = app.datePickers["recording.start.time"]
        XCTAssertTrue(picker.existsOrWait(timeout: 5))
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
        XCTAssertTrue(picker.existsOrWait(timeout: 5))
        picker.pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: replacement)
        app.buttons["recording.time.done"].tap()
        waitForDismissal(of: app.navigationBars["Start time"])
        XCTAssertNotEqual(start.value as? String, original)
        XCTAssertTrue(app.navigationBars["Add Nap"].exists)
    }

    func testEndEditorCanReturnToAnOngoingNapWithoutSavingAnEnd() throws {
        let app = launch()
        app.buttons["recording.addSleep"].tap()
        XCTAssertTrue(app.navigationBars["Add Nap"].existsOrWait(timeout: 5))
        let start = app.buttons["recording.start.edit"]
        let end = app.buttons["recording.end.edit"]
        let previousStart = try XCTUnwrap(start.value as? String)
        let previousEnd = try XCTUnwrap(end.value as? String)
        end.tap()
        let sheet = app.navigationBars["End time"]
        XCTAssertTrue(sheet.existsOrWait(timeout: 5))
        let ongoing = app.buttons["recording.time.stillSleeping"]
        reveal(ongoing, in: app)
        ongoing.tap()
        waitForDismissal(of: sheet)
        XCTAssertTrue(app.navigationBars["Add Nap"].exists)
        XCTAssertEqual(start.value as? String, previousStart)
        XCTAssertFalse(end.exists)
        XCTAssertTrue(app.buttons["recording.save"].isEnabled)
        setOngoing(false, in: app)
        XCTAssertEqual(end.value as? String, previousEnd)
    }

    private func openAddNap(in app: XCUIApplication) {
        let window = app.windows.firstMatch
        let add = app.buttons["recording.addSleep"]
        guard window.existsOrWait(timeout: 10), add.existsOrWait(timeout: 10),
              add.waitForStableHitTarget(in: window, clippedTo: window.frame), add.isEnabled else {
            XCTFail("Add Sleep did not become reachable.\n\(app.debugDescription)")
            return
        }
        add.tap()
        XCTAssertTrue(app.navigationBars["Add Nap"].existsOrWait(timeout: 15))
        XCTAssertTrue(app.buttons["recording.start.edit"].existsOrWait(timeout: 5))
    }

    func testAddNapStillSleepingSavesAnActiveNapAndOffersFinish() throws {
        let app = launch()
        openAddNap(in: app)
        let start = app.buttons["recording.start.edit"]
        let original = try XCTUnwrap(start.value as? String)
        let caption = app.staticTexts["recording.duration.caption"]
        XCTAssertEqual(caption.label, "Nap duration")
        setOngoing(true, in: app)
        XCTAssertEqual(caption.label, "Elapsed so far")
        XCTAssertTrue(app.descendants(matching: .any)["recording.ongoingNotice"].firstMatch.exists)
        XCTAssertEqual(start.value as? String, original)
        setOngoing(false, in: app)
        XCTAssertEqual(caption.label, "Nap duration")
        XCTAssertEqual(start.value as? String, original)
        setOngoing(true, in: app)
        let save = app.buttons["recording.save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        let finish = app.buttons["home.plan.finishNap"]
        XCTAssertTrue(finish.existsOrWait(timeout: 15))
        waitForDismissal(of: app.navigationBars["Add Nap"])
        TestScrollViewport.home(app).tap(finish)
        XCTAssertTrue(app.navigationBars["Finish Nap"].existsOrWait(timeout: 5))
        XCTAssertTrue(app.staticTexts["home.nap.start"].exists)
    }

    func testOngoingNightHidesEndAndRemainsOngoingAfterSave() {
        // The default nap ends seconds after the minute-aligned start of the
        // new night. Use the completed historical fixture for a clean live interval.
        let app = launch(accessibilitySize: true, referenceCapture: true)
        openAddNap(in: app)
        let nightKind = app.buttons["recording.kind.night"]
        XCTAssertTrue(nightKind.hittableOrWait())
        nightKind.tap()
        XCTAssertTrue(app.navigationBars["Add Night Sleep"].existsOrWait(timeout: 5))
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
        // Wait for Home to reflect the save before checking the outgoing sheet.
        XCTAssertTrue(app.buttons["home.plan.endSleep"].existsOrWait(timeout: 15))
        waitForDismissal(of: app.navigationBars["Add Night Sleep"])
        let summary = app.descendants(matching: .any).matching(identifier: "home.plan.status").firstMatch
        XCTAssertTrue(summary.existsOrWait(timeout: 5))
        XCTAssertTrue(summary.label.contains("Sleeping now · Night sleep"), summary.label)
        // The overnight summary links to the owning sleep day and its break editor.
        TestScrollViewport.home(app).tap(app.buttons["home.plan.details"])
        let night = app.scrollViews["home.plan.night.scroll"]
        let closeNight = app.buttons["home.plan.night.done"]
        let window = app.windows.firstMatch
        XCTAssertTrue(night.existsOrWait(timeout: 5))
        XCTAssertTrue(closeNight.waitForStableHitTarget(in: window, clippedTo: window.frame))
        let dayDetails = night.buttons["home.plan.night.dayDetails"]
        XCTAssertTrue(dayDetails.existsOrWait(timeout: 5))
        // This is the last row. Swipe only inside the sheet when it is clipped.
        // A slow press-drag across Add earlier wake can open the break editor.
        let viewport = night.frame.intersection(window.frame)
        for _ in 0..<3 {
            guard night.exists, dayDetails.exists, dayDetails.frame.maxY > viewport.maxY else { break }
            night.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(dayDetails.waitForStableHitTarget(in: night, clippedTo: viewport))
        let frame = dayDetails.frame
        let visible = viewport.intersection(frame)
        guard dayDetails.isEnabled, frame.maxY <= closeNight.frame.minY,
              visible.height + TestScrollViewport.coordinateTolerance >= 44,
              visible.width + TestScrollViewport.coordinateTolerance >= 44 else {
            XCTFail("View day details did not become reachable.\n\(app.debugDescription)")
            return
        }
        dayDetails.tap()
        waitForDismissal(of: night)
        let detail = app.navigationBars["Day detail"]
        XCTAssertTrue(detail.existsOrWait(timeout: 5))
        let addBreak = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier != %@",
            "sleep.addBreak.", "sleep.addBreak.\(parentID)"
        )).firstMatch
        // A full-window swipe can skip this row entirely at AX XXXL.
        TestScrollViewport.dayDetail(app).tap(addBreak)
        XCTAssertTrue(app.navigationBars["Add Awake Break"].existsOrWait(timeout: 5))
        let parent = app.buttons["recording.parent"]
        XCTAssertTrue(parent.label.contains("Night Sleep"), parent.label)
        XCTAssertTrue(parent.label.contains("end unconfirmed"), parent.label)
        XCTAssertFalse(app.staticTexts["recording.netSleep"].exists)
        XCTAssertFalse(app.staticTexts["recording.resultingNetSleep"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["recording.break.pending"].exists)
        capture("recording-awake-ongoing-accessibility", app: app)
        reveal(parent, in: app)
        parent.tap()
        let sheet = app.navigationBars["Sleep Session"]
        XCTAssertTrue(sheet.existsOrWait(timeout: 5))
        XCTAssertEqual(app.staticTexts["recording.session.caption"].label, "Time since start")
        XCTAssertEqual(app.staticTexts["recording.session.breaks"].label, "No awake breaks saved yet")
        capture("session-open-accessibility", app: app)
        app.buttons["recording.parent.done"].tap()
        waitForDismissal(of: sheet)
        XCTAssertTrue(app.navigationBars["Add Awake Break"].existsOrWait(timeout: 5))
        XCTAssertTrue(app.buttons["recording.cancel"].hittableOrWait())
        app.buttons["recording.cancel"].tap()
        waitForDismissal(of: app.navigationBars["Add Awake Break"])
        XCTAssertTrue(addBreak.existsOrWait(timeout: 5))
        let done = detail.buttons["Done"]
        XCTAssertTrue(done.hittableOrWait())
        done.tap()
        waitForDismissal(of: detail)
        waitForDismissal(of: addBreak)
        XCTAssertTrue(summary.existsOrWait(timeout: 5))
        XCTAssertTrue(summary.label.contains("Sleeping now · Night sleep"), summary.label)
        XCTAssertTrue(app.buttons["home.plan.endSleep"].exists)
    }

    func testRecordingVisualReviewInLightAndDarkAppearance() throws {
        for appearance in ["light", "dark"] {
            let app = launch(appearance: appearance, referenceCapture: true)
            let calendar = Calendar.current
            let yesterday = calendar.date(byAdding: .day, value: -1, to: Date())!
            let end = calendar.date(bySettingHour: 6, minute: 30, second: 0, of: yesterday)!
            selectHomeSleepDay(end.addingTimeInterval(-8 * 3600), in: app)
            let details = app.buttons["home.overview.details"]
            TestScrollViewport.home(app).reveal(details)
            details.tap()
            let detail = app.navigationBars["Day detail"]
            XCTAssertTrue(detail.existsOrWait(timeout: 5))
            let awake = app.buttons["sleep.addBreak.\(parentID)"]
            TestScrollViewport.dayDetail(app).reveal(awake)
            awake.tap()
            XCTAssertTrue(app.navigationBars["Add Awake Break"].existsOrWait(timeout: 5))
            XCTAssertTrue(app.buttons["recording.save"].hittableOrWait())
            XCTAssertEqual(app.staticTexts["recording.duration.caption"].label, "Time awake")
            XCTAssertEqual(app.buttons["recording.start.edit"].label, "Woke up")
            XCTAssertEqual(app.buttons["recording.end.edit"].label, "Fell back asleep")
            XCTAssertFalse(app.switches["recording.ongoing"].exists)
            XCTAssertTrue(app.staticTexts["recording.resultingNetSleep"].exists)
            let endButton = app.buttons["recording.end.edit"]
            let previous = endButton.value as? String
            let form = TestScrollViewport.recording(app, title: "Add Awake Break")
            form.tap(endButton)
            let picker = app.navigationBars["Fell back asleep"]
            XCTAssertTrue(picker.existsOrWait(timeout: 5))
            XCTAssertFalse(app.buttons["recording.time.stillSleeping"].exists)
            app.buttons["recording.time.cancel"].tap()
            waitForDismissal(of: picker)
            XCTAssertEqual(endButton.value as? String, previous)
            capture("recording-awake-\(appearance)", app: app)
            form.tap(app.buttons["recording.parent"])
            XCTAssertTrue(app.navigationBars["Sleep Session"].existsOrWait(timeout: 5))
            XCTAssertEqual(app.staticTexts["recording.session.caption"].label, "Net sleep")
            XCTAssertEqual(app.staticTexts["recording.session.duration"].label, "7 h 23 m")
            XCTAssertEqual(app.staticTexts["recording.session.breaks"].label, "Saved awake breaks")
            capture("session-completed-\(appearance)", app: app)
            app.buttons["recording.parent.done"].tap()
            waitForDismissal(of: app.navigationBars["Sleep Session"])
            XCTAssertEqual(endButton.value as? String, previous)
            XCTAssertTrue(app.navigationBars["Add Awake Break"].existsOrWait(timeout: 5))
            XCTAssertTrue(app.buttons["recording.cancel"].hittableOrWait())
            app.buttons["recording.cancel"].tap()
            waitForDismissal(of: app.navigationBars["Add Awake Break"])
            let done = detail.buttons["Done"]
            XCTAssertTrue(done.hittableOrWait())
            done.tap()
            waitForDismissal(of: detail)
            waitForDismissal(of: awake)

            XCTAssertTrue(app.buttons["recording.addSleep"].hittableOrWait())
            app.buttons["recording.addSleep"].tap()
            XCTAssertTrue(app.navigationBars["Add Nap"].existsOrWait(timeout: 5))
            capture("recording-nap-\(appearance)", app: app)
            setOngoing(true, in: app)
            capture("recording-nap-ongoing-\(appearance)", app: app)
            setOngoing(false, in: app)
            let night = app.buttons["recording.kind.night"]
            TestScrollViewport.recording(app, title: "Add Nap").reveal(night)
            night.tap()
            XCTAssertTrue(app.navigationBars["Add Night Sleep"].existsOrWait(timeout: 5))
            let nightForm = TestScrollViewport.recording(app, title: "Add Night Sleep")
            let quickEnd = app.buttons["recording.end.quick"]
            let endAdjustment = app.buttons["recording.end.earlier"]
            XCTAssertFalse(endAdjustment.exists)
            capture("recording-night-\(appearance)", app: app)
            nightForm.tap(quickEnd)
            XCTAssertTrue(endAdjustment.existsOrWait(timeout: 5))
            setOngoing(true, in: app)
            XCTAssertFalse(endAdjustment.exists)
            capture("recording-night-ongoing-\(appearance)", app: app)
            app.buttons["recording.cancel"].tap()
            waitForDismissal(of: app.navigationBars["Add Night Sleep"])
            try app.terminateAndWait()
        }
    }

}
