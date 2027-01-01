import XCTest

extension XCTestCase {
    /// Close the app through the instance that launched it, before the next test starts.
    @MainActor
    func makeTestApplication() -> XCUIApplication {
        let app = XCUIApplication()
        // XCTest runs later teardown blocks (including screenshot capture) first.
        addTeardownBlock {
            try await MainActor.run {
                try app.terminateAndWait()
            }
        }
        return app
    }
}

extension XCUIApplication {
    private enum TestAppError: Error {
        case terminationTimedOut(state: XCUIApplication.State)
    }

    @MainActor
    func terminateAndWait() throws {
        guard state != .notRunning else { return }
        terminate()
        guard wait(for: .notRunning, timeout: 5) else {
            throw TestAppError.terminationTimedOut(state: state)
        }
    }
}

extension XCUIElement {
    /// Avoid XCTest's first polling delay for elements already on screen.
    @MainActor
    func existsOrWait(timeout: TimeInterval) -> Bool {
        exists || waitForExistence(timeout: timeout)
    }

    /// Tab changes and sheet dismissals can expose the destination before it accepts taps.
    @MainActor
    func hittableOrWait(timeout: TimeInterval = 5) -> Bool {
        if exists && isHittable { return true }
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true"), object: self
        )
        return XCTWaiter.wait(for: [ready], timeout: timeout) == .completed
    }

    /// UIKit can publish an element before it has a usable activation point.
    /// Only query hittability after two matching layout snapshots.
    @MainActor
    func waitForStableHitTarget(in container: XCUIElement, clippedTo bounds: CGRect) -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        var previousContainer = CGRect.null
        var previousTarget = CGRect.null
        while ContinuousClock.now < deadline {
            let parent = container.exists ? container.frame : .null
            let visible = bounds.intersection(parent)
            let target = !visible.isEmpty && exists ? frame : .null
            if !target.isEmpty, visible.contains(CGPoint(x: target.midX, y: target.midY)),
               parent == previousContainer, target == previousTarget, isHittable {
                return true
            }
            previousContainer = parent
            previousTarget = target
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        return false
    }
}

/// Scrolls within the foreground content, with gesture endpoints kept clear
/// of row actions and the fixed navigation controls.
@MainActor
struct TestScrollViewport {
    // XCUI can report a 44-point edge as 43.99999999999994 after coordinate conversion.
    static let coordinateTolerance: CGFloat = 1e-9

    let app: XCUIApplication
    let scroll: XCUIElement
    var navigation: XCUIElement? = nil
    var footer: XCUIElement? = nil

    static func home(_ app: XCUIApplication) -> Self {
        Self(app: app, scroll: app.scrollViews["home.scroll"])
    }

    static func history(_ app: XCUIApplication) -> Self {
        Self(app: app, scroll: app.scrollViews["history.root"])
    }

    func selectHistoryDate(_ selected: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard selected.existsOrWait(timeout: 5),
              let viewport = reveal(selected, file: file, line: line),
              selected.waitForStableHitTarget(in: scroll, clippedTo: viewport) else {
            XCTFail("History date did not become reachable.\n\(app.debugDescription)", file: file, line: line)
            return
        }
        if selected.isSelected { return }
        selected.tap()
        XCTAssertTrue(selected.isSelected || selected.wait(for: \.isSelected, toEqual: true, timeout: 5),
                      "History did not select the requested day.\n\(app.debugDescription)", file: file, line: line)
    }

    static func dayDetail(_ app: XCUIApplication) -> Self {
        Self(app: app, scroll: app.scrollViews["history.day.scroll"], navigation: app.navigationBars["Day detail"])
    }

    static func recording(_ app: XCUIApplication, title: String, prefix: String = "recording",
                          saveID: String? = nil) -> Self {
        Self(app: app, scroll: app.scrollViews["\(prefix).scroll"], navigation: app.navigationBars[title],
             footer: app.buttons[saveID ?? "\(prefix).save"])
    }

    @discardableResult
    func reveal(_ target: XCUIElement, waitForStableHit: Bool = false,
                file: StaticString = #filePath, line: UInt = #line) -> CGRect? {
        visibleTarget(target, minimumTapSize: nil, waitForStableHit: waitForStableHit,
                      file: file, line: line)?.viewport
    }

    enum RevealAction: Equatable { case scroll, waitForHit, ready }

    static func revealAction(for frame: CGRect, in viewport: CGRect, minimumTapSize: CGFloat? = nil,
                             isHittable: @autoclosure () -> Bool) -> RevealAction {
        guard !frame.isEmpty, !viewport.isEmpty else { return .scroll }
        let fits = frame.width <= viewport.width && frame.height <= viewport.height
        let inPlace = fits ? viewport.contains(frame) : viewport.contains(CGPoint(x: frame.midX, y: frame.midY))
        if let minimumTapSize {
            let visible = viewport.intersection(frame)
            if visible.width + coordinateTolerance >= minimumTapSize,
               visible.height + coordinateTolerance >= minimumTapSize, isHittable() { return .ready }
        } else if inPlace && isHittable() {
            return .ready
        }
        // Scrolling cannot improve the hit test for a control already in position.
        return inPlace ? .waitForHit : .scroll
    }

    private func visibleTarget(_ target: XCUIElement, minimumTapSize: CGFloat?, waitForStableHit: Bool = false,
                               file: StaticString, line: UInt) -> (viewport: CGRect, frame: CGRect)? {
        guard scroll.existsOrWait(timeout: 5) else {
            XCTFail("Missing scroll view for \(target)\n\(app.debugDescription)", file: file, line: line)
            return nil
        }
        let window = app.windows.firstMatch
        var viewport = CGRect.null
        var previousY: CGFloat?
        var stalledMoves = 0
        var hitDeadline: ContinuousClock.Instant?
        let maximumMoves = 18

        var move = 0
        var layoutDeadline: ContinuousClock.Instant?
        var settleDeadline: ContinuousClock.Instant?
        while true {
            guard move == 0 || scroll.exists, navigation?.exists != false else {
                XCTFail("Left the expected screen while revealing \(target).\n\(app.debugDescription)", file: file, line: line)
                return nil
            }
            let screen = window.frame
            let body = screen.intersection(scroll.frame)
            let top = max(body.minY, navigation?.frame.maxY ?? screen.minY + 44)
            // The recording footer starts 12 points above the fixed save button.
            let bottom = footer.flatMap { $0.exists ? min(body.maxY, $0.frame.minY - 12) : nil } ?? body.maxY
            viewport = CGRect(x: body.minX, y: top, width: body.width, height: max(0, bottom - top))
                .insetBy(dx: 2, dy: 4)
            let frame = target.exists ? target.frame : .null
            // There is no reliable scroll direction until both frames are known.
            if (waitForStableHit || hitDeadline != nil) && (viewport.isEmpty || frame.isEmpty) {
                let deadline = hitDeadline ?? layoutDeadline ?? ContinuousClock.now.advanced(by: .seconds(5))
                layoutDeadline = deadline
                guard ContinuousClock.now < deadline else { break }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
                continue
            }
            guard !viewport.isEmpty else { break }
            let fits = !frame.isEmpty && frame.width <= viewport.width && frame.height <= viewport.height
            // Dragging down at the top cannot make a visible header hittable.
            if waitForStableHit && (!fits || viewport.contains(frame)) {
                guard target.waitForStableHitTarget(in: scroll, clippedTo: viewport),
                      target.isEnabled else { return nil }
                let settled = target.frame
                guard !settled.isEmpty, viewport.contains(settled) else { return nil }
                return (viewport, settled)
            }
            switch Self.revealAction(for: frame, in: viewport, minimumTapSize: minimumTapSize,
                                     isHittable: target.isHittable) {
            case .ready:
                return (viewport, frame)
            case .waitForHit:
                // Re-read both frames on each pass. Only resume scrolling if layout moves the target.
                let deadline = hitDeadline ?? ContinuousClock.now.advanced(by: .seconds(15))
                hitDeadline = deadline
                guard ContinuousClock.now < deadline else {
                    XCTFail("Visible target \(target) at \(frame) remained unreachable inside \(viewport).\n\(app.debugDescription)",
                            file: file, line: line)
                    return nil
                }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
                continue
            case .scroll:
                hitDeadline = nil
            }
            if !frame.isEmpty {
                if let previousY, abs(previousY - frame.midY) < 2 { stalledMoves += 1 }
                else { stalledMoves = 0 }
                previousY = frame.midY
            }
            // After a drag, accessibility can report the same frame before hit testing
            // catches up. Recheck the viewport and target without sending another drag.
            if stalledMoves >= 2 || move == maximumMoves || settleDeadline != nil {
                let deadline = settleDeadline ?? ContinuousClock.now.advanced(by: .seconds(3))
                settleDeadline = deadline
                guard ContinuousClock.now < deadline else { break }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
                continue
            }

            let distance: CGFloat
            if frame.isEmpty {
                distance = viewport.height
            } else if fits && frame.maxY > viewport.maxY {
                // Bring the clipped edge into view without flinging tall AX
                // buttons past the opposite edge.
                let inset = min(20, (viewport.height - frame.height) / 2)
                distance = frame.maxY - viewport.maxY + inset
            } else if fits && frame.minY < viewport.minY {
                let inset = min(20, (viewport.height - frame.height) / 2)
                distance = frame.minY - viewport.minY - inset
            } else {
                distance = frame.midY - viewport.midY
            }
            let towardBottom = distance >= 0
            let travel = min(max(abs(distance), 60), viewport.height * 0.70)
            let startY = viewport.minY + viewport.height * (towardBottom ? 0.86 : 0.14)
            let start = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: viewport.minX + 3 - screen.minX, dy: startY - screen.minY))
            let end = start.withOffset(CGVector(dx: 0, dy: towardBottom ? -travel : travel))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
            move += 1
        }
        XCTFail("Could not reveal \(target) inside \(viewport).\n\(app.debugDescription)", file: file, line: line)
        return nil
    }

    func tap(_ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        // Use the same frame that passed the 44-point visibility and hit testing checks.
        guard let (viewport, frame) = visibleTarget(button, minimumTapSize: 44, file: file, line: line) else { return }
        let visible = viewport.intersection(frame)
        button.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: visible.midX - frame.minX, dy: visible.midY - frame.minY)).tap()
    }

    /// After a sheet closes or a scroll settles, wait in place once the whole button is visible.
    func tapToOpen(_ identifier: String, expecting title: String,
                   file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let buttons = scroll.buttons.matching(identifier: identifier)
        let button = buttons.firstMatch
        func fail(_ reason: String) -> Bool {
            XCTContext.runActivity(named: "Opening \(title) from \(identifier)") { activity in
                activity.add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
            }
            XCTFail("\(reason) App: \(app.state), matches: \(buttons.count).\n\(app.debugDescription)",
                    file: file, line: line)
            return false
        }

        guard app.wait(for: .runningForeground, timeout: 5),
              button.existsOrWait(timeout: 5), buttons.count == 1 else {
            return fail("Expected one \(identifier) button in the foreground scroll view.")
        }
        let window = app.windows.firstMatch
        let screen = window.frame
        guard let (_, frame) = visibleTarget(button, minimumTapSize: nil, waitForStableHit: true,
                                             file: file, line: line),
              frame.width + Self.coordinateTolerance >= 44,
              frame.height + Self.coordinateTolerance >= 44 else {
            return fail("Could not confirm a stable, hittable 44-point target for \(identifier).")
        }
        // Anchor the gesture to the window so XCTest doesn't re-query the button during synthesis.
        window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - screen.minX, dy: frame.midY - screen.minY))
            .press(forDuration: 0.2)
        guard app.navigationBars[title].existsOrWait(timeout: 10) else {
            return fail("\(title) did not appear after one press on \(identifier) at \(frame).")
        }
        return true
    }
}

/// SwiftUI exposes both a labelled row and a smaller native switch.
/// A scroll can consume the first tap. Never tap again after a state change.
@MainActor
func setVisibleSwitch(_ row: XCUIElement, to enabled: Bool, in viewport: CGRect) -> Bool {
    let initial = enabled ? "0" : "1"
    let target = enabled ? "1" : "0"

    for attempt in 0..<2 {
        let control = row.switches.firstMatch
        guard control.exists, control.isHittable, control.isEnabled, row.isEnabled,
              !control.frame.isEmpty, viewport.contains(control.frame) else { return false }
        let current = row.value as? String
        if attempt > 0 && current == target { return true }
        guard current == initial else { return false }

        control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", target), object: row)
        switch XCTWaiter.wait(for: [changed], timeout: 5) {
        case .completed: return true
        case .timedOut where attempt == 0: continue
        default: return false
        }
    }
    return false
}

@MainActor
func dismissSavedPlanUpdate(in app: XCUIApplication, expectedTitles: [String] = ["Changes saved", "Record saved"],
                            file: StaticString = #filePath, line: UInt = #line,
                            beforeDismiss: () -> Void = {}) {
    // The status is already present while recalculating. Done only appears after refresh finishes.
    // Wait for that transition before reading a title from a potentially slow accessibility snapshot.
    let done = app.buttons["home.update.done"]
    guard done.existsOrWait(timeout: 15) else {
        XCTFail("Plan update did not show Done.\n\(app.debugDescription)", file: file, line: line)
        return
    }
    // A failed refresh can also show Done and a saved title.
    guard !app.descendants(matching: .any)["home.update.failure"].firstMatch.exists else {
        XCTFail("Plan refresh unavailable after saving.\n\(app.debugDescription)", file: file, line: line)
        return
    }
    let receipt = app.staticTexts.matching(NSPredicate(
        format: "identifier == %@ AND label IN %@", "home.update.status", expectedTitles as NSArray
    )).firstMatch
    guard receipt.existsOrWait(timeout: 5) else {
        XCTFail("Expected a plan update titled \(expectedTitles).\n\(app.debugDescription)", file: file, line: line)
        return
    }
    beforeDismiss()
    if done.isHittable {
        done.tap()
    } else {
        TestScrollViewport(app: app, scroll: app.scrollViews["home.update"]).tap(done, file: file, line: line)
    }
    XCTAssertTrue(app.staticTexts["home.update.status"].waitForNonExistence(timeout: 5),
                  "Plan update remained visible after Done.", file: file, line: line)
}

@MainActor
func assertCenteredPlanUpdate(in app: XCUIApplication, blocking control: XCUIElement,
                              file: StaticString = #filePath, line: UInt = #line) {
    let modal = app.descendants(matching: .any)["home.update"].firstMatch
    guard modal.exists else {
        XCTFail("The record update modal is missing.\n\(app.debugDescription)", file: file, line: line)
        return
    }
    let panel = modal.frame
    let window = app.windows.firstMatch.frame
    XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(panel), file: file, line: line)
    XCTAssertLessThanOrEqual(panel.width, 381, file: file, line: line)
    XCTAssertEqual(panel.midX, window.midX, accuracy: 4, file: file, line: line)
    // The safe-area center can differ from the window center in a system sheet.
    XCTAssertEqual(panel.midY, window.midY, accuracy: window.height * 0.08, file: file, line: line)
    XCTAssertFalse(control.exists && control.isHittable, "The visible background must be blocked.", file: file, line: line)
}
