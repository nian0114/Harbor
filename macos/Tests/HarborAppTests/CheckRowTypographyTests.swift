import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class CheckRowFixtures {
    struct Item { let id: String; let row: NSView; let bold: Bool; let standalone: Bool }
    var items: [Item] = []
    private var windows: [NSWindow] = []
    private var retained: [AnyObject] = []
    static func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    private func window(host: Bool = false) -> NSWindow {
        let rect = NSRect(x: 0, y: 0, width: 1400, height: 900)
        let result: NSWindow = host ? HostEditorWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            : NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        result.isReleasedWhenClosed = false; windows.append(result); return result
    }
    private func view(_ id: String, in root: NSView) throws -> NSView {
        try XCTUnwrap(Self.all(root).first { $0.accessibilityIdentifier() == id })
    }
    init() throws {
        items.append(Item(id: "share", row: ShareEnableRow(target: nil, action: nil), bold: true, standalone: false))
        let remote = RemoteSettingsEditor(session: true); retained.append(remote)
        items.append(Item(id: "audio", row: try view("rd-audio-row", in: remote), bold: true, standalone: false))
        let hw = window(host: true), form = HostForm(frame: hw.contentView!.bounds); hw.contentView = form
        var host = HostRec(id: ""); host.proto = "rdp"; form.fill(host)
        items.append(Item(id: "tunnel", row: try view("hf-tunnel-row", in: form), bold: true, standalone: false))
        let ww = window(), leaf = TermTab(title: "Check row fixture", view: ww.contentView!); retained.append(leaf)
        WatchDialog.present(leaf: leaf)
        let watch = try XCTUnwrap(ww.attachedSheet?.contentView as? HModal)
        let enable = try view("watch-enabled", in: watch)
        items.append(Item(id: "watch", row: try XCTUnwrap(enable.superview), bold: true, standalone: false))
        for (index, bit) in [1, 2, 4, 8].enumerated() {
            items.append(Item(id: "signal-\(index)", row: try view("watch-signal-\(bit)-row", in: watch), bold: false, standalone: false))
        }
        let focus = try view("watch-focus-dnd", in: watch)
        items.append(Item(id: "focus", row: try XCTUnwrap(focus.superview), bold: false, standalone: false))
        let kw = window(), page = KeychainPage(frame: kw.contentView!.bounds); kw.contentView = page
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("genKey"), to: page, from: nil))
        let key = try XCTUnwrap(kw.attachedSheet?.contentView as? HModal)
        items.append(Item(id: "key", row: try view("kgen-confirm-row", in: key), bold: true, standalone: false))
        let fw = window(), modal = HModal(title: "Check row forwarding"), forward = ForwardForm(frame: .zero)
        retained.append(forward); forward.install(in: modal); modal.present(kind: "check-row-forward", in: fw) { _ in }
        items.append(Item(id: "forward", row: try XCTUnwrap(try view("fwdf-auto", in: forward).superview), bold: false, standalone: false))
        let aw = window(), appearance = AppearancePanel(); aw.contentView = appearance
        items.append(Item(id: "autocomplete", row: try XCTUnwrap(try view("appearance-autocomplete", in: appearance).superview), bold: false, standalone: false))
        let hint = try XCTUnwrap(Self.all(appearance).compactMap { $0 as? NSTextField }.first {
            $0.stringValue == L("Vault / SFTP 在多标签时始终缩为图标，其余标签按此策略显示。") })
        items.append(Item(id: "tab-hint", row: hint, bold: false, standalone: true))
    }
    func close() {
        func end(_ window: NSWindow) {
            if let child = window.attachedSheet { end(child) }
            if let modal = window.contentView as? HModal { modal.dismiss(false) }
            window.orderOut(nil)
        }
        for window in windows { end(window); window.close() }
        windows.removeAll(); retained.removeAll()
    }
}

final class CheckRowTypographyTests: AppControllerTestCase {
    func testEveryActualCheckRowConsumerUsesTheDeclaredFontAndPublicCJKFallback() throws {
        let saved = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        Lang.apply("zh_CN")
        let fixture = try CheckRowFixtures(); defer { fixture.close() }
        XCTAssertEqual(fixture.items.count, 13)
        XCTAssertEqual(fixture.items.filter { !$0.standalone }.count, 12)
        // tab-hint carries the class name but is outside .check-row, so the
        // prototype's scoped .check-row .cr-sub rule does not apply to it.
        for item in fixture.items where !item.standalone {
            let labels = CheckRowFixtures.all(item.row).compactMap { $0 as? NSTextField }.filter { !$0.stringValue.isEmpty && $0.stringValue != "BETA" }
            XCTAssertFalse(labels.isEmpty, item.id)
            for (index, label) in labels.enumerated() {
                let detail = item.standalone || index > 0
                XCTAssertEqual(label.font?.pointSize, detail ? 11.5 : 13, item.id)
                if !detail { XCTAssertEqual(label.font, NSFont.systemFont(ofSize: 13, weight: item.bold ? .bold : .regular), item.id) }
                let shaped = CTLineCreateWithAttributedString(label.attributedStringValue)
                for run in CTLineGetGlyphRuns(shaped) as! [CTRun] {
                    let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                    let name = CTFontCopyPostScriptName(font) as String
                    XCTAssertFalse(name.contains("PingFangUIText"), "\(item.id): \(name)")
                }
            }
        }
    }
    func testSharedTitleUpdatesKeepItsPublicBoldRoleAndFullAccessibleText() throws {
        let saved = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        Lang.apply("zh_CN")
        let row = ShareEnableRow(target: nil, action: nil)
        for value in [L("正在开启…"), L("正在停止…"), L("开启云端共享")] {
            row.titleLabel.stringValue = value
            XCTAssertEqual(row.titleLabel.attributedStringValue.string, value)
            XCTAssertEqual(row.titleLabel.accessibilityValue() as? String, value)
            let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(row.titleLabel.attributedStringValue)) as! [CTRun]
            XCTAssertTrue(runs.contains { run in
                let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                return (CTFontCopyPostScriptName(font) as String) == "PingFangSC-Semibold"
            })
        }
    }
}
