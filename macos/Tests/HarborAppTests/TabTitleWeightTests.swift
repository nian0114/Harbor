import AppKit
import CoreText
import XCTest
@testable import Harbor

final class TabTitleWeightTests: XCTestCase {
    func testSelectedTitleMeasurementUses550AndReflowsExistingCells() throws {
        let strip = TabStrip(frame: NSRect(x: 0,y: 0,width: 900,height: 52))
        strip.displayMode = .never
        let names = ["Workspace production","Long session window title",String(repeating: "title ",count: 20)]
        let tabs = names.map { TermTab(title: $0,view: NSView()) }
        strip.tabs = tabs
        let base = NSFont.systemFont(ofSize: 13)
        let descriptor = base.fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [NSNumber(value: 0x77676874):550]])
        let activeFont = try XCTUnwrap(NSFont(descriptor: descriptor,size: 13))
        func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
        for selected in names.indices {
            strip.selected = selected; strip.layoutSubtreeIfNeeded()
            let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(strip.devState.utf8)) as? [String:Any])
            let entries = try XCTUnwrap(data["tabs"] as? [[String:Any]])
            for index in names.indices {
                let font = index == selected ? activeFont : base
                let width = (names[index] as NSString).size(withAttributes: [.font:font]).width
                XCTAssertEqual(try XCTUnwrap(entries[index]["titleWidth"] as? CGFloat),width,accuracy: 0.001)
                let frame = NSRectFromString(try XCTUnwrap(entries[index]["rect"] as? String))
                XCTAssertEqual(frame.width,max(index == selected ? 156 : 0,TabItemLayout.idealWidth(titleWidth: min(180,width),hasDot: false,closable: true,actions: 0)),accuracy: 0.01)
                let cell = try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first { $0.accessibilityIdentifier()=="tab-"+tabs[index].id.uuidString })
                XCTAssertEqual(cell.titleFont,font)
                if index == selected {
                    let axes = try XCTUnwrap(CTFontCopyVariation(cell.titleFont) as? [NSNumber:NSNumber])
                    XCTAssertEqual(axes[NSNumber(value: 0x77676874)]?.doubleValue,550)
                }
            }
        }
    }
}
