import CHarbor
import XCTest
@testable import Harbor

final class ShareParticipantPermissionTests: XCTestCase {
    func testGuestRemainsReadOnlyWhenOwnerChangesToCollaborativeMode() throws {
        var guest = try XCTUnwrap(ShareService.Part.fromOwnerEvent(.init(type: HB_SH_EV_PAKE_OK, id: 3, code: Int32(HB_SHARE_COLLAB))))
        XCTAssertTrue(guest.guest)
        XCTAssertFalse(guest.canInput)
        guest.applyMode(HB_SHARE_COLLAB)
        XCTAssertFalse(guest.canInput)
        XCTAssertEqual(guest.permission, HB_SHARE_VIEW)
    }
    func testMemberWithNoDeviceNameUsesTheAuthenticatedJoinedEvent() throws {
        var member = try XCTUnwrap(ShareService.Part.fromOwnerEvent(.init(type: HB_SH_EV_JOINED, id: 2, code: Int32(HB_SHARE_COLLAB), name: "Member", device: "")))
        XCTAssertFalse(member.guest)
        XCTAssertTrue(member.canInput)
        member.applyMode(HB_SHARE_VIEW)
        XCTAssertFalse(member.canInput)
        member.applyMode(HB_SHARE_COLLAB)
        XCTAssertTrue(member.canInput)
        XCTAssertNil(ShareService.Part.fromOwnerEvent(.init(type: HB_SH_EV_LEFT, id: 2)))
    }
}
