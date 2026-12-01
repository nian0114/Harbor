import AppKit
import XCTest
@testable import Harbor

final class SftpTargetLayoutTests: XCTestCase {
    func testProvisionalDocumentDoesNotGrowBeyondTheClipAcrossResizes() throws {
        let scroll = SftpTargetScroll()
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let document = FlippedView(frame:NSRect(x:0,y:0,width:476,height:350))
        let row = HostItem()
        row.frame = NSRect(x:14,y:10,width:448,height:58)
        document.addSubview(row); scroll.documentView = document
        let label = NSTextField(labelWithString:String(repeating:"host ",count:30))
        label.frame = NSRect(x:62,y:10,width:374,height:18)
        label.autoresizingMask = [.width]; row.addSubview(label)
        for width:CGFloat in [476,300,640,476,300,476] {
            scroll.frame = NSRect(x:0,y:0,width:width,height:200)
            scroll.tile(); scroll.needsLayout = true; scroll.layoutSubtreeIfNeeded()
            XCTAssertEqual(document.frame.width,scroll.contentSize.width,accuracy:0.5)
            XCTAssertEqual(row.frame.maxX,document.frame.width-14,accuracy:0.5)
            XCTAssertEqual(label.frame.maxX,row.bounds.width-12,accuracy:0.5)
            XCTAssertEqual(row.frame.height,58)
        }
    }
}
