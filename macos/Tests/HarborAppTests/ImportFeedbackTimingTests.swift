import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ImportFeedbackTimingTests: AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    func testActualImportWarningGetsNineSecondsWhilePlainAndFailureReportsGetSix() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer { OperationFeedback.dismissAll(in:window);window.close() }
        let root=try XCTUnwrap(window.contentView),input=NSTextField(frame:NSRect(x:20,y:20,width:200,height:24))
        root.addSubview(input);window.makeFirstResponder(input);let focus=window.firstResponder
        for (name,json,ttl,hasAction) in [("warnings","[{}]",9.0,true),("empty","[]",6.0,false),("syntax","{",6.0,false)] {
            OperationFeedback.dismissAll(in:window)
            let url=directory.appendingPathComponent(name+".json")
            try json.write(to:url,atomically:true,encoding:.utf8)
            var reloads=0
            VaultFileActions.importFile(.snippets,from:input,path:url.path) { reloads+=1 }
            let card=try XCTUnwrap(all(root).compactMap { $0 as? SftpToast }.first)
            XCTAssertEqual(card.ttl,ttl,name)
            XCTAssertEqual(card.actionButton != nil,hasAction,name)
            if hasAction { XCTAssertEqual(card.actionButton?.titleText,L("查看警告"));XCTAssertEqual(card.actionButton?.isEnabled,true) }
            XCTAssertEqual(card.phase,.visible);XCTAssertEqual(reloads,1)
            XCTAssertTrue(window.firstResponder === focus)
        }
    }
}
