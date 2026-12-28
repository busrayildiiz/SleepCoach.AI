#if DEBUG
import XCTest
@testable import BabySleepTracker

final class FamilyDemoTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testSessionSwitchClearsSelectionAndDoesNotExposeOtherBabies() throws {
        var demo = FamilyDemo()
        demo.createProfile()
        XCTAssertTrue(demo.accessible.isEmpty)
        demo.signIn(as: .first)
        demo.createProfile()
        let privateID = try XCTUnwrap(demo.selectedID)
        demo.add(.wake, at: now)
        demo.createProfile()
        demo.invite(.second, at: now)
        demo.signIn(as: .second)
        XCTAssertNil(demo.selectedID)
        XCTAssertTrue(demo.accessible.isEmpty)
        let invite = try XCTUnwrap(demo.incoming(at: now).first)
        XCTAssertTrue(demo.accept(invite.id, at: now))
        XCTAssertEqual(demo.accessible.count, 1)
        XCTAssertTrue(demo.records.isEmpty)
        demo.select(privateID)
        XCTAssertNil(demo.selected)
        demo.add(.nap, at: now)
        demo.signIn(as: nil)
        XCTAssertTrue(demo.accessible.isEmpty)
        demo.signIn(as: .first)
        demo.select(privateID)
        XCTAssertEqual(demo.records.map(\.kind), [.wake])
    }

    func testInvitationIsTargetedSingleUseAndExpiresAtDeadline() throws {
        var demo = FamilyDemo()
        demo.signIn(as: .first)
        demo.createProfile()
        demo.invite(.second, at: now)
        demo.signIn(as: .second)
        let invite = try XCTUnwrap(demo.incoming(at: now).first)
        XCTAssertFalse(demo.accept(invite.id, at: now.addingTimeInterval(86_400)))
        demo.signIn(as: .first)
        demo.select(invite.profileID)
        demo.invite(.second, at: now)
        demo.signIn(as: .second)
        let fresh = try XCTUnwrap(demo.incoming(at: now).first)
        XCTAssertFalse(demo.accept(invite.id, at: now))
        demo.signIn(as: .guest)
        XCTAssertTrue(demo.incoming(at: now).isEmpty)
        XCTAssertFalse(demo.accept(fresh.id, at: now))
        demo.signIn(as: .second)
        XCTAssertTrue(demo.accept(fresh.id, at: now))
        XCTAssertFalse(demo.accept(fresh.id, at: now))
    }

    func testSharedHistorySurvivesRevocationAndOnlyOwnerCanInvite() throws {
        var demo = FamilyDemo()
        demo.signIn(as: .first)
        demo.createProfile()
        let id = try XCTUnwrap(demo.selectedID)
        demo.add(.nap, at: now)
        demo.invite(.second, at: now)
        demo.signIn(as: .second)
        let invite = try XCTUnwrap(demo.incoming(at: now).first)
        XCTAssertTrue(demo.accept(invite.id, at: now))
        XCTAssertFalse(demo.isOwner)
        XCTAssertEqual(demo.records.map(\.kind), [.nap])
        demo.add(.wake, at: now)
        demo.invite(.guest, at: now)
        demo.signIn(as: .guest)
        XCTAssertTrue(demo.incoming(at: now).isEmpty)
        demo.signIn(as: .first)
        demo.select(id)
        demo.revoke(.second)
        XCTAssertEqual(demo.records.map(\.kind), [.wake, .nap])
        demo.signIn(as: .second)
        demo.select(id)
        XCTAssertTrue(demo.records.isEmpty)
        XCTAssertFalse(demo.accept(invite.id, at: now))
    }
}
#endif
