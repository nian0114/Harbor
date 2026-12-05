import AppKit
import HarborKit
import XCTest
@testable import Harbor
final class WorkspaceGridPresetTests:XCTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    func testGridRejectsInvalidOrderBeforeMutatingTheTree() {
        let ids=(0..<4).map {_ in UUID()},model=WsModel(firstId:UUID())
        let first=model.root.leafId!
        for id in ids.prefix(3) { _ = model.split(target:model.leaves.last!,newLeaf:.init(leafId:id),horizontal:true) }
        let root=model.root,original=model.leaves.map { $0.leafId! },focus=model.focused
        for order in [Array(original.dropLast()),[first,first,ids[0],ids[1]],[first,ids[0],ids[1],UUID()]] {
            model.grid(orderedIDs:order)
            XCTAssertTrue(model.root === root);XCTAssertEqual(model.leaves.map { $0.leafId! },original)
            XCTAssertTrue(model.focused === focus)
        }
        model.grid(orderedIDs:Array(original.reversed()))
        XCTAssertEqual(model.leaves.map { $0.leafId! },Array(original.reversed()))
        XCTAssertTrue(model.focused === focus,"The UI, rather than the model, chooses preset keyboard focus")
    }
    func testGridButtonRestoresCreationOrderAndGivesKeyboardToFirstPaneAfterDocking() throws {
        let panes=(0..<4).map { _ in TermTab.local(rows:24,cols:80) },tab=WsTab(leaves:panes),ws=tab.ws
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:848),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=tab.view;defer { window.close() }
        XCTAssertTrue(ws.dockPane(panes[3].wsLeafId,beside:panes[0].wsLeafId,zone:.center));ws.layoutNow()
        XCTAssertFalse(ws.leavesList.elementsEqual(panes,by:{$0 === $1}))
        let button=try XCTUnwrap(all(tab.view).first {$0.accessibilityIdentifier()=="workspace-grid"} as? NSButton)
        button.performClick(nil);ws.layoutNow()
        XCTAssertTrue(ws.leavesList.elementsEqual(panes,by:{$0 === $1}))
        XCTAssertTrue(ws.focusedLeaf === panes[0]);XCTAssertTrue(window.firstResponder === panes[0].term)
        let root=ws.model.root;XCTAssertFalse(root.horizontal)
        XCTAssertTrue(root.a?.horizontal == true);XCTAssertTrue(root.b?.horizontal == true)
        for leaf in panes { XCTAssertTrue(ws.pages[leaf.wsLeafId] === leaf);XCTAssertNil(leaf.session) }
        let revision=ws.focusRevision;button.performClick(nil)
        XCTAssertEqual(ws.focusRevision,revision,"Reapplying the preset must not pulse unchanged focus")
    }
    func testGridFillsWithUnconnectedPickersAndPreservesAllSixLeavesInCreationOrder() throws {
        let panes=(0..<2).map { _ in TermTab.local(rows:24,cols:80) },tab=WsTab(leaves:panes),ws=tab.ws
        ws.gridPreset()
        XCTAssertEqual(ws.paneCount,4);XCTAssertTrue(ws.focusedLeaf === panes[0])
        let firstGrid=ws.leavesList
        XCTAssertTrue(firstGrid[2] is WorkspacePickerTab);XCTAssertTrue(firstGrid[3] is WorkspacePickerTab)
        XCTAssertTrue(ws.splitFocused(horizontal:false));let fifth=try XCTUnwrap(ws.focusedLeaf)
        XCTAssertTrue(ws.splitFocused(horizontal:true));let sixth=try XCTUnwrap(ws.focusedLeaf)
        let ordered=firstGrid+[fifth,sixth]
        XCTAssertTrue(ws.dockPane(sixth.wsLeafId,beside:panes[0].wsLeafId,zone:.center))
        ws.gridPreset()
        XCTAssertEqual(ws.paneCount,6);XCTAssertTrue(ws.leavesList.elementsEqual(ordered,by:{$0 === $1}))
        XCTAssertTrue(ws.focusedLeaf === panes[0]);XCTAssertTrue(ws.leavesList.allSatisfy {$0.session == nil})
        XCTAssertFalse(ws.splitFocused(horizontal:true));XCTAssertFalse(ws.splitFocused(horizontal:false))
        XCTAssertEqual(Set(ws.leavesList.map(\.wsLeafId)),Set(ordered.map(\.wsLeafId)))
    }
}
