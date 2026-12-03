import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class StatusPillLayoutTests: XCTestCase {
    func testLocalizedAndLatinTextKeepTheirOwnLineBoxesWhenTheStatusChanges() throws {
        let pill = VPill("关闭", kind: .off, dot: false)
        XCTAssertEqual(pill.intrinsicContentSize, NSSize(width: 41, height: 22))
        pill.setText("Touch ID", kind: .on)
        XCTAssertEqual(pill.intrinsicContentSize, NSSize(width: 68, height: 19))
        pill.setText("认证失败", kind: .err)
        XCTAssertEqual(pill.intrinsicContentSize, NSSize(width: 64, height: 22))
        pill.frame = NSRect(origin: .zero, size: pill.intrinsicContentSize)
        pill.layoutSubtreeIfNeeded()
        XCTAssertEqual(pill.layer?.cornerRadius, 11)
        pill.setText("OK", kind: .on)
        pill.frame.size = pill.intrinsicContentSize; pill.layoutSubtreeIfNeeded()
        XCTAssertEqual(pill.frame.height, 19)
        XCTAssertEqual(pill.layer?.cornerRadius, 9.5)
    }

    func testDotAndNativeTextStayCenteredWhileRetainedPillsChangeLanguageAndSkin() throws {
        let old = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let pill = VPill("已停止", kind: .off)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 150, height: 60))
        root.addSubview(pill)
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = root
        defer { window.close() }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let label = try XCTUnwrap(all(pill).compactMap { $0 as? NSTextField }.first)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for (text, height) in [("已停止", CGFloat(22)), ("Touch ID", 19)] {
                pill.setText(text, kind: .on)
                pill.frame = NSRect(x: 10, y: 10, width: pill.intrinsicContentSize.width, height: pill.intrinsicContentSize.height)
                pill.layoutSubtreeIfNeeded()
                let dot = try XCTUnwrap(all(pill).first { $0 !== pill && !($0 is NSTextField) && $0.frame.size == NSSize(width: 6, height: 6) })
                XCTAssertEqual(pill.bounds.height, height)
                XCTAssertEqual(dot.frame.minX, 9)
                XCTAssertEqual(dot.frame.midY, pill.bounds.midY, accuracy: 0.01)
                let textRect = pill.convert(label.alignmentRect(forFrame: label.frame), from: label.superview)
                XCTAssertEqual(textRect.minX, 20, accuracy: 0.01)
                XCTAssertEqual(textRect.midY, pill.bounds.midY, accuracy: 0.5)
                XCTAssertEqual(label.font?.pointSize, 11.5)
                XCTAssertEqual(pill.layer?.backgroundColor, Theme.greenPillBg.color.cgColor)
                XCTAssertEqual(label.textColor, Theme.greenPillFg.color)
            }
        }
    }
}
