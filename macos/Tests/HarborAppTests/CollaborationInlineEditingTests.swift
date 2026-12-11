import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class CollaborationInlineEditingTests:AppControllerTestCase {
    func testDoubleClickStartsOneEditorAndCommitsOneUndoableRename() throws {
        var graph=CollaborationGraph(); let work=CollaborationGraph.Work(name:"Original work"); graph.works=[work]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:800,height:600),styleMask:[.titled],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false; host.contentView=canvas; host.makeKeyAndOrderFront(nil); defer { host.close() }
        canvas.fit()
        let point=canvas.viewport.screen(.init(x:40,y:20))
        let event=try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseDown,location:canvas.convert(point,to:nil),modifierFlags:[],timestamp:0,windowNumber:host.windowNumber,context:nil,eventNumber:1,clickCount:2,pressure:1))
        canvas.mouseDown(with:event)
        let field=try XCTUnwrap(canvas.subviews.first { $0.accessibilityIdentifier() == "collaboration-inline-edit" } as? NSTextField)
        let input=try XCTUnwrap(field.currentEditor() as? NSTextView)
        input.insertText("Renamed in place",replacementRange:NSRange(location:0,length:input.string.utf16.count))
        host.makeFirstResponder(canvas)
        XCTAssertEqual(editor.graph.work(work.id)?.name,"Renamed in place")
        canvas.undo(nil); XCTAssertEqual(editor.graph,graph)
    }
}
