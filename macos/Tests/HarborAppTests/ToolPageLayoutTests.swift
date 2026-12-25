import AppKit
import XCTest
import CHarbor
import HarborKit
@testable import Harbor

final class ToolPageLayoutTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func settle(_ view: NSView) { for _ in 0..<6 { view.needsLayout=true;view.layoutSubtreeIfNeeded() } }
    func testToolTableColumnsFitActualClipAtWideAndNarrowWidths() throws {
        for width: CGFloat in [1200,578] {
            for page in [KeychainPage(frame: NSRect(x: 0,y: 0,width: width,height: 800)),KnownPage(frame: NSRect(x: 0,y: 0,width: width,height: 800)),LogsPage(frame: NSRect(x: 0,y: 0,width: width,height: 800))] as [NSView] {
                let window=NSWindow(contentRect: page.frame,styleMask: [.borderless],backing: .buffered,defer: false)
                window.isReleasedWhenClosed=false;window.contentView!.addSubview(page);settle(page)
                let table=try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
                let clip=try XCTUnwrap(table.enclosingScrollView).contentView.bounds.width
                XCTAssertEqual(table.tableColumns.reduce(0) { $0+$1.width },clip,accuracy: 0.5,"\(type(of:page))")
                if page is KnownPage {
                    XCTAssertEqual(table.tableColumns[0].width,clip*0.28,accuracy:0.5)
                    XCTAssertEqual(table.tableColumns[4].width,92,accuracy:0.5)
                    for col in table.tableColumns[1...3] { XCTAssertEqual(col.width,(clip-92-clip*0.28)/3,accuracy:0.5) }
                } else if page is LogsPage {
                    XCTAssertEqual(table.tableColumns.count, 6)
                    let scale = min(1, clip*0.73/506)
                    let extra = min(max(0,164-176*scale),max(0,clip*0.15-72)+max(0,96*scale-64))
                    let fromProtocol = min(extra,max(0,clip*0.15-72))
                    let expected: [CGFloat] = [176*scale+extra, clip*0.12,
                        max(0, clip*0.73-376*scale), clip*0.15-fromProtocol,
                        104*scale, 96*scale-extra+fromProtocol]
                    for (column,value) in zip(table.tableColumns,expected) { XCTAssertEqual(column.width,value,accuracy:0.5) }
                    XCTAssertNil((table.tableColumns.last?.headerCell as? TableHeadCell)?.trailingIcon)
                } else {
                    let expected=(clip-(page is KeychainPage ? 114 : 0))/CGFloat(table.tableColumns.count-(page is LogsPage ? 0 : 1))
                    for col in table.tableColumns.dropLast(page is LogsPage ? 0 : 1) { XCTAssertEqual(col.width,expected,accuracy: 0.5) }
                }
                withExtendedLifetime(window) {}
            }
        }
    }
    func testKnownTypeSearchTrimsWithoutReplacingTheInput() throws {
        let obj=try XCTUnwrap(Vault.shared.newObj("known"));defer { Vault.shared.delete(String(cString:hb_obj_id(obj)));hb_obj_free(obj) }
        hb_obj_set_str(obj,"host","tool-search-fixture.invalid");hb_obj_set_str(obj,"keytype","ssh-ed25519");hb_obj_set_str(obj,"fingerprint","SHA256:fixture")
        Vault.shared.put(obj)
        let page=KnownPage(frame: NSRect(x: 0,y: 0,width: 1000,height: 800))
        let field=try XCTUnwrap(all(page).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="known-search" })
        field.stringValue=" SSH-ED25519 \n";NotificationCenter.default.post(name:NSControl.textDidChangeNotification,object:field)
        let table=try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
        XCTAssertGreaterThan(table.numberOfRows,0);XCTAssertEqual(field.stringValue," SSH-ED25519 \n")
    }
    func testSnippetCardsKeepOuterGuttersAndShadowAfterAttachment() throws {
        let obj=try XCTUnwrap(Vault.shared.newObj("snippet"));defer { Vault.shared.delete(String(cString:hb_obj_id(obj)));hb_obj_free(obj) }
        hb_obj_set_str(obj,"title","Layout fixture");hb_obj_set_str(obj,"body","echo fixture");Vault.shared.put(obj)
        let page=SnippetsPage(frame:NSRect(x:0,y:0,width:1000,height:800));let window=NSWindow(contentRect:page.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView!.addSubview(page);settle(page)
        let card=try XCTUnwrap(all(page).compactMap { $0 as? SnippetCard }.first)
        let scroll=try XCTUnwrap(card.enclosingScrollView)
        XCTAssertEqual(card.frame.minX,18,accuracy:0.5)
        XCTAssertEqual(card.frame.width,scroll.contentView.bounds.width-36,accuracy:0.5)
        XCTAssertEqual(card.shadow?.shadowBlurRadius,1);XCTAssertEqual(card.shadow?.shadowOffset,NSSize(width:0,height:-1))
        XCTAssertEqual(card.layer?.masksToBounds,false)
        let code=try XCTUnwrap(all(card).first { $0.accessibilityIdentifier()=="snippet-code" })
        let codeBox=try XCTUnwrap(code.superview)
        XCTAssertEqual(codeBox.frame.minX,17,accuracy:0.5)
        XCTAssertEqual(codeBox.frame.width,card.frame.width-34,accuracy:0.5)

        withExtendedLifetime(window) {}
    }

    func testSnippetActionsRemainUsableBesideShortAndTruncatedTitles() throws {
        for title in ["Fixture", String(repeating: "Long title ", count: 40)] {
            let card = SnippetCard(title: title, body: "printf fixture", scope: "Global")
            XCTAssertEqual(card.editBtn.image?.size, NSSize(width: 13, height: 13))
            XCTAssertEqual(card.delBtn.image?.size, NSSize(width: 13, height: 13))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let root = try XCTUnwrap(window.contentView)
            root.addSubview(card); card.translatesAutoresizingMaskIntoConstraints = false
            let width = card.widthAnchor.constraint(equalToConstant: 1000)
            NSLayoutConstraint.activate([width, card.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                                         card.topAnchor.constraint(equalTo: root.topAnchor)])
            for value: CGFloat in [1000, 330, 1000] {
                width.constant = value; settle(root)
                let edit = card.convert(card.editBtn.bounds, from: card.editBtn)
                let delete = card.convert(card.delBtn.bounds, from: card.delBtn)
                let tag = try XCTUnwrap(all(card).compactMap { $0 as? HostTagLabel }.first)
                let tagBackground = card.convert(tag.bounds, from: tag)
                XCTAssertEqual(edit.size, NSSize(width: 29, height: 29))
                XCTAssertEqual(delete.size, edit.size)
                XCTAssertTrue(card.bounds.contains(edit)); XCTAssertTrue(card.bounds.contains(delete))
                XCTAssertEqual(delete.minX - edit.maxX, 8, accuracy: 0.5)
                XCTAssertEqual(edit.minX - tagBackground.maxX, 16, accuracy: 0.5)
                XCTAssertEqual(edit.midY, delete.midY, accuracy: 0.5)
                if title == "Fixture" {
                    // Widening the card must leave the actions beside their metadata.
                    XCTAssertLessThan(delete.maxX, 300)
                }
            }
            withExtendedLifetime(window) {}
        }
    }
}
