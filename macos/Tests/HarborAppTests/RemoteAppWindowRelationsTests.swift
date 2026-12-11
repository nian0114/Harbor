import Foundation
import HarborKit
import XCTest

final class RemoteAppWindowRelationsTests: XCTestCase {
    private func node(_ id: UInt32, generation: UInt64, owner: UInt32 = 0, ownerGeneration: UInt64 = 0,
                      show: Int = 5, disabled: Bool = false, noActivate: Bool = false) throws -> RemoteAppWindowRelations.Node {
        let json: [String:Any] = ["id":id,"owner":owner,"owner_generation":String(ownerGeneration),"style":disabled ? 0x08000000 : 0,
            "extended_style":noActivate ? 0x08000000 : 0,"show":show,"title":"Window","x":20,"y":40,"width":400,"height":200,
            "client_x":20,"client_y":40,"client_width":400,"client_height":200,"client_delta_x":0,"client_delta_y":0,
            "visible_x":20,"visible_y":40,"rects_known":false,"visibility_known":true,"client_offset_known":true,"rects":[],"visibility":[[0,0,400,200]]]
        let state = try XCTUnwrap(RemoteAppWindowState.decode(JSONSerialization.data(withJSONObject:json),id:id))
        return .init(state:state,generation:generation)
    }
    private func relations(_ nodes: [RemoteAppWindowRelations.Node], order: [UInt32] = [], active: UInt32 = 0) -> RemoteAppWindowRelations {
        .init(nodes:Dictionary(uniqueKeysWithValues:nodes.map { ($0.state.id,$0) }),order:order,active:active)
    }
    func testModalOwnersAndNoActivatePopupsKeepPointerAndKeyboardEligibilitySeparate() throws {
        let r = relations(try [node(1,generation:1,disabled:true),node(2,generation:2,owner:1,ownerGeneration:1),
            node(3,generation:3,owner:2,ownerGeneration:2,noActivate:true)],order:[1,2,3],active:3)
        XCTAssertEqual(r.parents,[2:1,3:2]); XCTAssertEqual(r.visible,[1,2,3]); XCTAssertEqual(r.enabled,[2,3]); XCTAssertEqual(r.focusable,[2])
        XCTAssertEqual(r.focusTarget(for:1),2); XCTAssertEqual(r.focusTarget(for:3),2)
        XCTAssertEqual(r.frontToBack,[3,2,1]); XCTAssertEqual(r.ownerFirst,[1,2,3]); XCTAssertEqual(r.descendants(of:1),[2,3])
        let modeless = relations(try [node(1,generation:1),node(2,generation:2,owner:1,ownerGeneration:1)])
        XCTAssertEqual(modeless.focusTarget(for:1),1,"Owned alone must not be treated as modal")
    }
    func testDisabledOwnerFocusUsesActiveEnabledDescendantThenServerZOrder() throws {
        let nodes = try [node(1,generation:1,disabled:true),node(2,generation:2,owner:1,ownerGeneration:1),
            node(3,generation:3,owner:1,ownerGeneration:1),node(4,generation:4,owner:1,ownerGeneration:1,noActivate:true)]
        XCTAssertEqual(relations(nodes,order:[4,3,2,1],active:2).focusTarget(for:1),2)
        XCTAssertEqual(relations(nodes,order:[4,3,2,1],active:4).focusTarget(for:1),3)
        XCTAssertNil(relations(try [node(1,generation:1,disabled:true)]).focusTarget(for:1))
    }
    func testUnboundOwnersWaitForAnExactInstanceAndCannotBindAReusedID() throws {
        let parent = try node(1,generation:1), pending = try node(2,generation:2,owner:1)
        let provisional = relations([parent,pending]); XCTAssertTrue(provisional.parents.isEmpty); XCTAssertEqual(provisional.visible,[1,2])
        let bound = try node(2,generation:2,owner:1,ownerGeneration:1)
        XCTAssertEqual(relations([parent,bound]).parents,[2:1])
        let replacement = try node(1,generation:3), grandchild = try node(4,generation:4,owner:2,ownerGeneration:2)
        let stale = relations([replacement,bound,grandchild]); XCTAssertEqual(stale.visible,[1]); XCTAssertNil(stale.parents[2])
        let rebound = try node(2,generation:2,owner:1,ownerGeneration:3)
        XCTAssertEqual(relations([replacement,rebound,grandchild]).visible,[1,2,4])
        XCTAssertTrue(relations([bound]).visible.isEmpty)
    }
    func testOwnerVisibilityHidesDescendantsButNeverManufacturesChildShowState() throws {
        let child = try node(2,generation:2,owner:1,ownerGeneration:1)
        XCTAssertTrue(relations(try [node(1,generation:1,show:2),child]).visible.isEmpty)
        XCTAssertEqual(relations(try [node(1,generation:1),child]).visible,[1,2])
        XCTAssertEqual(relations(try [node(1,generation:1),node(2,generation:2,owner:1,ownerGeneration:1,show:0)]).visible,[1])
        XCTAssertEqual(relations(try [node(1,generation:1,show:2),node(2,generation:2)]).visible,[2])
    }
    func testSelfAndCyclicOwnershipNeverReachNativeParentChildAPIs() throws {
        let r = relations(try [node(1,generation:1,owner:1,ownerGeneration:1),node(2,generation:2,owner:3,ownerGeneration:3),
            node(3,generation:3,owner:2,ownerGeneration:2),node(4,generation:4,owner:2,ownerGeneration:2),
            node(5,generation:5),node(6,generation:6,owner:5,ownerGeneration:5)])
        XCTAssertEqual(r.parents,[6:5]); XCTAssertEqual(r.visible,[1,2,3,4,5,6])
        XCTAssertEqual(r.frontToBack.count,6); XCTAssertEqual(Set(r.ownerFirst).count,6)
    }
}
