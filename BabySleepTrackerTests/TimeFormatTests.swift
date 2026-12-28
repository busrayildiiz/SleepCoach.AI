
import XCTest
@testable import BabySleepTracker

final class TimeFormatTests: XCTestCase {

    // MARK: - minutes

    func testMinutesReturnsMinutesOnlyWhenLessThanOneHour() {
        XCTAssertEqual(
            TimeFormat.minutes(45),
            "45m"
        )
    }

    func testMinutesReturnsHoursOnlyForExactHour() {
        XCTAssertEqual(
            TimeFormat.minutes(120),
            "2h"
        )
    }

    func testMinutesReturnsHoursAndMinutes() {
        XCTAssertEqual(
            TimeFormat.minutes(125),
            "2h 5m"
        )
    }

    func testMinutesReturnsZeroMinutes() {
        XCTAssertEqual(
            TimeFormat.minutes(0),
            "0m"
        )
    }

    func testMinutesHandlesSingleMinute() {
        XCTAssertEqual(
            TimeFormat.minutes(1),
            "1m"
        )
    }

    func testMinutesHandlesNegativeValuesAccordingToCurrentBehavior() {
        XCTAssertEqual(
            TimeFormat.minutes(-5),
            "-5m"
        )
    }

    // MARK: - ampm

    func testAmpmFormatsMorningTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current

        let components = DateComponents(
            calendar: calendar,
            year: 2026,
            month: 8,
            day: 16,
            hour: 9,
            minute: 30
        )

        let date = calendar.date(from: components)!

        XCTAssertEqual(
            TimeFormat.ampm(date),
            "9:30 AM"
        )
    }
    
    func testAmpmFormatsAfternoonTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current

        let components = DateComponents(
            calendar: calendar,
            year: 2026,
            month: 8,
            day: 16,
            hour: 14,
            minute: 5
        )

        let date = calendar.date(from: components)!

        XCTAssertEqual(
            TimeFormat.ampm(date),
            "2:05 PM"
        )
    }
    func testAmpmFormatsMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current

        let components = DateComponents(
            calendar: calendar,
            year: 2026,
            month: 8,
            day: 16,
            hour: 0,
            minute: 0
        )

        let date = calendar.date(from: components)!

        XCTAssertEqual(
            TimeFormat.ampm(date),
            "12:00 AM"
        )
    }
    func testAmpmFormatsNoon() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current

        let components = DateComponents(
            calendar: calendar,
            year: 2026,
            month: 8,
            day: 16,
            hour: 12,
            minute: 0
        )

        let date = calendar.date(from: components)!

        XCTAssertEqual(
            TimeFormat.ampm(date),
            "12:00 PM"
        )
    }
}

final class AppearanceScheduleTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        Date(timeIntervalSinceReferenceDate: Double(hour * 60 + minute) * 60)
    }

    func testDarkIntervalShowsBothEndsAsOneDailyRange() {
        let schedule = AppearanceSchedule(darkStart: 20 * 60 + 5, lightStart: 7 * 60)
        XCTAssertEqual(schedule.darkInterval, "20:05 – 07:00")
    }

    func testOvernightScheduleIncludesDarkStartAndExcludesLightStart() {
        let schedule = AppearanceSchedule(darkStart: 20 * 60 + 15, lightStart: 7 * 60)
        XCTAssertEqual(schedule.scheme(at: time(20, 14), calendar: utc), .light)
        XCTAssertEqual(schedule.scheme(at: time(20, 15), calendar: utc), .dark)
        XCTAssertEqual(schedule.scheme(at: time(0), calendar: utc), .dark)
        XCTAssertEqual(schedule.scheme(at: time(6, 59), calendar: utc), .dark)
        XCTAssertEqual(schedule.scheme(at: time(7), calendar: utc), .light)
    }

    func testSameDayScheduleUsesDeviceLocalTime() {
        let schedule = AppearanceSchedule(darkStart: 12 * 60, lightStart: 14 * 60)
        var local = utc
        local.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
        XCTAssertEqual(schedule.scheme(at: time(9), calendar: utc), .light)
        XCTAssertEqual(schedule.scheme(at: time(9), calendar: local), .dark)
        XCTAssertEqual(schedule.scheme(at: time(11), calendar: local), .light)
    }

    func testIdenticalOrInvalidTimesFollowSystemAppearance() {
        for start in [-1, 420, 1440] {
            let schedule = AppearanceSchedule(darkStart: start, lightStart: 420)
            XCTAssertNil(schedule.scheme(at: time(21), calendar: utc))
        }
    }
}
