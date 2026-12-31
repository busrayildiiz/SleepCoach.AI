import XCTest
import UIKit

@MainActor
final class HomeTourUITests: XCTestCase {
    private func launch(_ scenario: String, dark: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = makeTestApplication()
        app.launchEnvironment["RECORDING_UI_TESTS"] = "1"
        app.launchEnvironment["TODAY_PLAN_UI_TESTS"] = "1"
        app.launchEnvironment["TODAY_PLAN_SCENARIO"] = scenario
        app.launchEnvironment["TODAY_PLAN_DARK"] = dark ? "1" : "0"
        app.launchEnvironment["HOME_TOUR_NEW_PROFILE"] = "1"
        // Keep the introduction on its first stop until we can use the real handoff.
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.extraLarge.rawValue]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        let introduction = app.buttons["introduction.skip"]
        XCTAssertTrue(introduction.hittableOrWait(timeout: 10), "Expected the day introduction before Home.")
        XCTAssertFalse(app.buttons["recording.addSleep"].exists)
        introduction.tap()
        XCTAssertTrue(introduction.waitForNonExistence(timeout: 10))
        return app
    }

    private func waitForGuideButton(_ button: XCUIElement, in app: XCUIApplication,
                                    file: StaticString = #filePath, line: UInt = #line) {
        // The guide sits above both Home and the tab bar. Its anchor can move as Home scrolls.
        let window = app.windows.firstMatch
        XCTAssertTrue(window.existsOrWait(timeout: 5) &&
                      button.waitForStableHitTarget(in: window, clippedTo: window.frame) && button.isEnabled,
                      "Tour button did not become reachable.\n\(app.debugDescription)", file: file, line: line)
    }

    private func assertHomeRestored(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let home = app.buttons["Home"]
        XCTAssertTrue(home.hittableOrWait(timeout: 10) &&
                      (home.isSelected || home.wait(for: \.isSelected, toEqual: true, timeout: 5)),
                      "Home did not become the active tab.", file: file, line: line)
        XCTAssertTrue(app.buttons["recording.addSleep"].hittableOrWait(), file: file, line: line)
        XCTAssertFalse(app.buttons["home.tour.open"].exists || app.buttons["home.tour.next"].exists ||
                       app.buttons["home.tour.skip"].exists, file: file, line: line)
    }

    func testEachStepOpensAndAdvancesWithoutActivatingHomeOrTabs() {
        let app = launch("empty")
        let skip = app.buttons["home.tour.skip"]
        let titles = ["Morning wake", "Add a nap", "Coach guidance", "AI Coach"]
        let addPoint = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
        for (index, title) in titles.enumerated() {
            // The identifiers repeat across steps. Wait for this step's accessible value.
            let position = "\(index + 1) of 4, " + title
            let open = app.buttons.matching(NSPredicate(
                format: "identifier == %@ AND value == %@", "home.tour.open", position
            )).firstMatch
            waitForGuideButton(open, in: app)
            XCTAssertEqual(open.value as? String, position)
            XCTAssertEqual(skip.exists, index < 3)
            open.tap()
            let next = app.buttons.matching(NSPredicate(
                format: "identifier == %@ AND value BEGINSWITH %@", "home.tour.next", position + ". "
            )).firstMatch
            waitForGuideButton(next, in: app)
            XCTAssertEqual(skip.exists, index < 3)
            if index == 1 {
                next.tap()
            } else {
                // Taps over the underlying dashboard, including the fixed Add button,
                // must advance the guide without opening a recording or changing tabs.
                let callout = next.frame
                let side: CGFloat = callout.midX < app.frame.midX ? 0.93 : 0.07
                let point = index == 3 ? addPoint : app.coordinate(withNormalizedOffset: CGVector(dx: side, dy: 0.40))
                XCTAssertFalse(callout.contains(point.screenPoint), "Expected a tap outside the callout.")
                point.tap()
            }
        }
        assertHomeRestored(app)
        XCTAssertTrue(app.buttons["recording.addSleep"].frame.contains(addPoint.screenPoint))
        XCTAssertTrue(app.buttons["home.wake.open"].existsOrWait(timeout: 5))
        XCTAssertTrue(app.buttons["home.plan.addNap"].isEnabled)
        XCTAssertFalse(app.navigationBars["Add Nap"].exists)
    }

    func testSkipRestoresHomeAndEmptyExistingProfileDoesNotRepeatGuide() throws {
        let app = launch("empty", dark: true)
        let skip = app.buttons["home.tour.skip"]
        waitForGuideButton(skip, in: app)
        skip.tap()
        assertHomeRestored(app)
        XCTAssertTrue(app.buttons["home.wake.open"].existsOrWait(timeout: 5))
        let history = app.buttons["History"]
        XCTAssertTrue(history.hittableOrWait())
        history.tap()
        XCTAssertTrue(history.isSelected || history.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["history.range.week"].hittableOrWait(timeout: 10))
        let home = app.buttons["Home"]
        XCTAssertTrue(home.hittableOrWait())
        home.tap()
        assertHomeRestored(app)
        XCTAssertTrue(app.buttons["home.wake.open"].existsOrWait(timeout: 5))
        try app.terminateAndWait()
        app.launchEnvironment.removeValue(forKey: "HOME_TOUR_NEW_PROFILE")
        app.launchEnvironment["TODAY_PLAN_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        assertHomeRestored(app)
        XCTAssertFalse(app.buttons["introduction.skip"].exists)
        XCTAssertTrue(app.buttons["home.wake.open"].existsOrWait(timeout: 5))
    }

    func testPopulatedProfileCannotStartTheEmptyDayTour() {
        let app = launch("active")
        assertHomeRestored(app)
        XCTAssertTrue(app.buttons["home.plan.finishNap"].existsOrWait(timeout: 5))
    }
}
