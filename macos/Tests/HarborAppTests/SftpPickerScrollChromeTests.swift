import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpPickerScrollChromeTests: XCTestCase {
    func testLargePickerOnlyMountsNearbyRowsAndPicksAfterScrolling() throws {
        let vault = try XCTUnwrap(Vault.shared.vault)
        var ids: [String] = []
        defer { for id in ids { _ = hb_vault_delete(vault, id) } }
        for index in 0..<1000 {
            let host = try XCTUnwrap(hb_obj_new("host"))
            defer { hb_obj_free(host) }
            hb_obj_set_str(host, "name", "picker-fixture-\(index)")
            hb_obj_set_str(host, "address", "localhost")
            hb_obj_set_str(host, "proto", "ssh")
            XCTAssertEqual(hb_vault_put(vault, host), HB_OK)
            ids.append(hb_obj_id(host).str)
        }
        let picker = SftpHostPicker(side: 0)
        picker.frame = NSRect(x: 0, y: 0, width: 500, height: 500)
        picker.layoutSubtreeIfNeeded()
        let document = try XCTUnwrap(picker.scroll.documentView)
        func rows() -> [SftpHostRow] { document.subviews.compactMap { $0 as? SftpHostRow } }
        XCTAssertGreaterThanOrEqual(picker.visibleTargets.count, 1001)
        XCTAssertLessThan(rows().count, 20)
        let last = try XCTUnwrap(picker.visibleTargets.last?.id)
        document.scroll(NSPoint(x: 0, y: document.bounds.height - picker.scroll.contentSize.height))
        let row = try XCTUnwrap(rows().first { $0.identifier?.rawValue == last })
        var selected: String?
        picker.onPick = { selected = $0 }
        row.onTap?()
        XCTAssertEqual(selected, last)
        XCTAssertLessThan(rows().count, 20)
        picker.search.stringValue = "picker-fixture-999"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        picker.layoutSubtreeIfNeeded()
        XCTAssertEqual(rows().map { $0.identifier?.rawValue }, [ids.last])
        XCTAssertEqual(picker.scroll.contentView.bounds.minY, 0)
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ view: NSView, until: () -> Bool = { true }) {
        let end = Date(timeIntervalSinceNow: 4)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            view.layoutSubtreeIfNeeded()
        } while !until() && Date() < end
    }
    private func mount(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view; settle(view)
        return window
    }
    private func field(_ id: String, in view: NSView) throws -> NSTextField {
        try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == id } as? NSTextField)
    }
    private func color(_ view: NSView, at point: NSPoint) throws -> NSColor {
        view.needsDisplay = true
        view.displayIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let x = min(bitmap.pixelsWide - 1, max(0, Int(point.x / view.bounds.width * CGFloat(bitmap.pixelsWide))))
        let y = min(bitmap.pixelsHigh - 1, max(0, Int(point.y / view.bounds.height * CGFloat(bitmap.pixelsHigh))))
        return try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
    }
    private func assertColor(_ actual: NSColor, _ expected: NSColor, file: StaticString = #filePath, line: UInt = #line) {
        let expected = expected.usingColorSpace(.sRGB)!
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.01, file: file, line: line)
    }

    func testFileTableSkinChangesPreserveRowsAndSelectionWhileRepaintingStateColors() throws {
        let oldID = Theme.appThemeID,oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        for name in ["first.txt","second.txt"] { try Data().write(to:directory.appendingPathComponent(name)) }
        let view = SftpView(),window = mount(view)
        defer { view.teardown(); window.close() }
        let pane = view.panes[0]; pane.pick(nil); settle(view) { pane.state == .browse }
        pane.browseTo(directory.path,nav:true); settle(view) { pane.shown.count == 2 }
        let table = pane.table,header = try XCTUnwrap(table.headerView)
        let row = try XCTUnwrap(table.rowView(atRow:0,makeIfNecessary:true))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        // Parent cacheDisplay may reuse a row's backing store. Render the real
        // draw paths into explicit sRGB so state changes and alpha composition
        // are measured independently of that cache and its display profile.
        func renderedPixel(_ target:NSView,at point:NSPoint,backgroundOnly:Bool = false) throws -> NSColor {
            let width = Int(ceil(target.bounds.width)),height = Int(ceil(target.bounds.height))
            let context = try XCTUnwrap(CGContext(data:nil,width:width,height:height,bitsPerComponent:8,
                bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(Theme.content.color.cgColor); context.fill(target.bounds)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:target.isFlipped)
            if backgroundOnly { (target as? NSTableRowView)?.drawBackground(in:target.bounds) }
            else { target.draw(target.bounds) }
            NSGraphicsContext.restoreGraphicsState()
            let data = try XCTUnwrap(context.data).assumingMemoryBound(to:UInt8.self)
            let y = height-1-min(height-1,max(0,Int(point.y))) // CGContext bitmap rows run from its upper edge.
            let index = (y*width+min(width-1,max(0,Int(point.x))))*4
            return NSColor(srgbRed:CGFloat(data[index])/255,green:CGFloat(data[index+1])/255,blue:CGFloat(data[index+2])/255,alpha:1)
        }
        func pixel(_ y:CGFloat) throws -> NSColor {
            try renderedPixel(row,at:NSPoint(x:row.bounds.maxX-5,y:y),backgroundOnly:true)
        }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            descendants(view).forEach { $0.needsDisplay = true }
            XCTAssertTrue(table.rowView(atRow:0,makeIfNecessary:true) === row)
            assertColor(try renderedPixel(header,at:NSPoint(x:4,y:header.bounds.midY)),skin.color("surface-2").color)
            table.deselectAll(nil); row.mouseEntered(with:event)
            assertColor(try pixel(row.bounds.midY),skin.color("hover-bg").color)
            assertColor(try pixel(row.bounds.maxY-0.5),skin.color("line-soft").color)
            table.selectRowIndexes(IndexSet([0,1]),byExtendingSelection:false)
            XCTAssertTrue(row.isSelected)
            let selected = skin.color("accent-soft-strong"),background = skin.color("content")
            let composite = Theme.RGBA(r:selected.r*selected.a+background.r*(1-selected.a),
                g:selected.g*selected.a+background.g*(1-selected.a),b:selected.b*selected.a+background.b*(1-selected.a))
            assertColor(try pixel(row.bounds.midY),composite.color)
            row.mouseExited(with:event)
            assertColor(try pixel(row.bounds.midY),composite.color)
            XCTAssertEqual(table.selectedRowIndexes,IndexSet([0,1]))
            XCTAssertEqual(pane.shown.map(\.name),["first.txt","second.txt"])
        }
    }

    func testPickerSearchUsesFullWidthSlotsAndFiltersWithoutReturn() throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        for (key, value) in ["name": "picker-query-fixture", "address": "fixture.invalid", "proto": "ssh", "user": "tester"] {
            hb_obj_set_str(object, key, value)
        }
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        let id = String(cString: hb_obj_id(object)); defer { _ = hb_vault_delete(Vault.shared.vault, id) }
        let view = SftpView(); let window = mount(view); defer { view.teardown(); window.close() }
        view.panes[1].pick(nil); settle(view) { view.panes[1].state == .browse }
        view.panes[1].devFilter(""); settle(view)
        let picker = try field("sftp-selfilter-0", in: view)
        let browser = try field("sftp-filterfield-1", in: view)
        let pickerBox = try XCTUnwrap(picker.superview as? ModalFieldBox)
        let browserBox = try XCTUnwrap(browser.superview as? ModalFieldBox)
        for field in [picker, browser] {
            XCTAssertFalse(field.isBordered); XCTAssertFalse(field.drawsBackground)
            XCTAssertEqual(field.focusRingType, .none)
            XCTAssertEqual(field.font?.pointSize, 13)
            XCTAssertEqual((field.placeholderAttributedString?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 13)
            let alignment = field.alignmentRect(forFrame: field.frame)
            XCTAssertEqual(alignment.height, field.intrinsicContentSize.height, accuracy: 0.5)
            let center=field === picker ? (field.superview!.bounds.height+1)/2 : field.superview!.bounds.midY
            XCTAssertEqual(alignment.midY,center,accuracy:0.5)
        }
        XCTAssertEqual(pickerBox.bounds.height, 40, accuracy: 0.5)
        XCTAssertEqual(pickerBox.layer?.cornerRadius, 0)
        XCTAssertEqual(pickerBox.layer?.borderWidth, 0)
        XCTAssertEqual(browserBox.bounds.height, 36, accuracy: 0.5)
        XCTAssertEqual(browserBox.layer?.cornerRadius, 8)
        XCTAssertEqual(pickerBox.convert(pickerBox.bounds, to: view.panes[0].container).minX, 0, accuracy: 0.5)
        window.makeFirstResponder(picker)
        let editor = try XCTUnwrap(picker.currentEditor() as? NSTextView)
        editor.selectAll(nil); editor.insertText("unmatched-picker-query", replacementRange: editor.selectedRange()); settle(view)
        let container = try XCTUnwrap(editor.textContainer), manager = try XCTUnwrap(editor.layoutManager)
        manager.ensureLayout(for: container)
        let renderedLine = editor.convert(manager.usedRect(for: container).offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y), to: pickerBox)
        XCTAssertEqual(renderedLine.midY,(pickerBox.bounds.height+1)/2,accuracy:0.5)
        XCTAssertTrue(descendants(view).compactMap { $0 as? SftpHostRow }.filter { !$0.isHiddenOrHasHiddenAncestor }.isEmpty)
        editor.selectAll(nil); editor.insertText("picker-query-fixture", replacementRange: editor.selectedRange()); settle(view)
        XCTAssertTrue(picker.currentEditor() === editor)
        manager.ensureLayout(for:container)
        let filteredLine=editor.convert(manager.usedRect(for:container).offsetBy(dx:editor.textContainerOrigin.x,dy:editor.textContainerOrigin.y),to:pickerBox)
        XCTAssertEqual(filteredLine.midY,renderedLine.midY,accuracy:0.01,"Counter updates must not shift the active text baseline")
        XCTAssertEqual(descendants(view).compactMap { $0 as? SftpHostRow }.filter { !$0.isHiddenOrHasHiddenAncestor }.count, 1)
    }

    func testPickerSurfacesFollowAllSkinsWithoutRebuildingTheActiveFilterEditor() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let picker = SftpHostPicker(side: 0)
        let window = mount(picker); window.orderFrontRegardless(); settle(picker)
        defer { window.close() }
        picker.search.stringValue = "unmatched-picker-surface-fixture"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: picker.search))
        XCTAssertTrue(window.makeFirstResponder(picker.search))
        let editor = try XCTUnwrap(picker.search.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 3, length: 4))
        let empty = try XCTUnwrap(descendants(picker).first { $0.accessibilityIdentifier() == "sftp-picker-empty-0" })
        let outline = try XCTUnwrap(empty.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        let hint = try field("sftp-selection-hint-0", in: picker)
        let slot = try XCTUnwrap(descendants(picker).first { String(describing: type(of: $0)) == "SftpPickerSlot" })
        let counter = try XCTUnwrap(picker.searchBox.count.superview)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light
            Theme.reapply(); picker.needsLayout = true; settle(picker)
            XCTAssertTrue(picker.search.currentEditor() === editor)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 3, length: 4))
            XCTAssertEqual(editor.string, "unmatched-picker-surface-fixture")
            XCTAssertTrue(picker.visibleTargets.isEmpty)
            XCTAssertEqual(empty.bounds.height, 137)
            let clear = try XCTUnwrap(descendants(empty).first { $0.accessibilityIdentifier() == "sftp-picker-empty-clear-0" })
            XCTAssertEqual(clear.frame.height, 27)
            XCTAssertEqual(outline.strokeColor, skin.color("line-strong").color.cgColor)
            XCTAssertEqual(outline.lineDashPattern,[3,2],"Match the browser's1pt dashed empty-state edge")
            XCTAssertEqual(hint.superview?.layer?.backgroundColor, skin.color("surface-2").color.cgColor)
            XCTAssertEqual(counter.frame.height, 17)
            XCTAssertEqual(counter.frame.midY,(picker.searchBox.bounds.height+1)/2)
            // Exercise the slot's real drawing path, including dashed edge ink,
            // instead of checking only a catalog or an unrelated layer color.
            let context = try XCTUnwrap(CGContext(data: nil, width: 30, height: 30,
                bitsPerComponent: 8, bytesPerRow: 120, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(Theme.content.color.cgColor); context.fill(slot.bounds)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: slot.isFlipped)
            slot.draw(slot.bounds)
            NSGraphicsContext.restoreGraphicsState()
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            let expected = skin.color("line-strong")
            let rgb = [expected.r, expected.g, expected.b].map { Int(($0 * 255).rounded()) }
            let edgeInk = (0..<900).filter { i in
                let x = i % 30, y = i / 30
                return (x < 3 || x > 26 || y < 3 || y > 26) && (0..<3).allSatisfy { abs(Int(bytes[i*4+$0])-rgb[$0]) <= 3 }
            }.count
            XCTAssertGreaterThan(edgeInk, 4, skin.id)
        }
    }

    func testHeaderCornerAndPersistentScrollerUseTheTableSurfacesInBothThemes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for i in 0..<80 { try Data().write(to: directory.appendingPathComponent(String(format: "file-%03d.txt", i))) }
        let view = SftpView(); let window = mount(view); defer { view.teardown(); window.close() }
        let pane = view.panes[1]; pane.pick(nil); settle(view) { pane.state == .browse }
        pane.browseTo(directory.path, nav: true); settle(view) { pane.shown.count == 80 }
        let scroll = try XCTUnwrap(pane.table.enclosingScrollView)
        let header = try XCTUnwrap(pane.table.headerView)
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        scroll.autohidesScrollers = false
        for mode: Theme.Mode in [.light, .dark] {
            Theme.mode = mode; Theme.reapply()
            for style: NSScroller.Style in [.legacy, .overlay] {
                scroll.scrollerStyle = style; settle(view)
                // SftpFilesScroll pins both the scroll view and its scroller
                // to overlay even when AppKit requests a legacy gutter.
                XCTAssertEqual(scroll.scrollerStyle, .overlay)
                XCTAssertEqual(scroll.verticalScroller?.scrollerStyle, .overlay)
                if style == .legacy {
                    let corner = try XCTUnwrap(pane.table.cornerView)
                    let cornerRect = corner.convert(corner.bounds, to: scroll)
                    let headerRect = header.convert(header.bounds, to: scroll)
                    XCTAssertEqual(cornerRect.minY, headerRect.minY, accuracy: 0.5)
                    XCTAssertEqual(cornerRect.height, headerRect.height, accuracy: 0.5)
                    assertColor(try color(corner, at: NSPoint(x: corner.bounds.midX, y: corner.bounds.midY)),
                                try color(header, at: NSPoint(x: 4, y: header.bounds.midY)))
                    for y in [CGFloat(0.25), corner.bounds.height - 0.25] {
                        assertColor(try color(corner, at: NSPoint(x: corner.bounds.midX, y: y)),
                                    try color(header, at: NSPoint(x: 4, y: y)))
                    }
                    let scroller = try XCTUnwrap(scroll.verticalScroller)
                    // Compare composited pixels so a transparent native slot
                    // is measured against the actual file background.
                    assertColor(try color(scroll, at: scroller.convert(NSPoint(x: scroller.bounds.midX, y: scroller.bounds.maxY - 10), to: scroll)),
                                try color(scroll, at: NSPoint(x: 4, y: scroll.bounds.midY)))
                }
            }
        }
    }
}
