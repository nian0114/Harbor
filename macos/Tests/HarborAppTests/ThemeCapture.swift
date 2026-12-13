import AppKit
import HarborKit
import XCTest
@testable import Harbor

enum ThemeCapture {
    static func run(in window:NSWindow, widths:[CGFloat], render:(String)throws->Void) throws {
        let old = Theme.appThemeID, mode = Theme.mode, appearance = window.appearance
        let size = window.contentView!.bounds.size
        let minimum = window.contentMinSize
        defer {
            Theme.appThemeID = old
            Theme.mode = mode
            Theme.reapply()
            window.appearance = appearance
            window.contentMinSize = minimum
            window.setContentSize(size)
            NotificationCenter.default.post(name:.init("hb.app.theme"),object:nil)
        }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id
            Theme.mode = skin.isDark ? .dark : .light
            Theme.reapply()
            window.appearance = NSAppearance(named:skin.isDark ? .darkAqua : .aqua)
            NotificationCenter.default.post(name:.init("hb.app.theme"),object:nil)
            let sizes = widths.map { NSSize(width:$0,height:740) } + [NSSize(width:1440,height:900)]
            for size in sizes {
                window.contentMinSize = size.height == 900 ? size : minimum
                window.setContentSize(size)
                window.contentView?.layoutSubtreeIfNeeded()
                RunLoop.current.run(until:Date(timeIntervalSinceNow:0.04))
                let actual = try XCTUnwrap(window.contentView).bounds.size
                if size.height == 900 { XCTAssertEqual(actual,size) }
                try render("\(skin.id)-\(Int(actual.width))x\(Int(actual.height))")
            }
        }
    }

    static func snapshot(_ view:NSView, name:String) throws {
        view.layoutSubtreeIfNeeded()
        let scale = try XCTUnwrap(view.window?.backingScaleFactor)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:view.bounds))
        view.cacheDisplay(in:view.bounds,to:bitmap)
        XCTAssertEqual(CGFloat(bitmap.pixelsWide),view.bounds.width*scale,accuracy:1)
        XCTAssertEqual(CGFloat(bitmap.pixelsHigh),view.bounds.height*scale,accuracy:1)
        guard let path = ProcessInfo.processInfo.environment["HARBOR_THEME_CAPTURE_DIR"] else { return }
        let directory = URL(fileURLWithPath:path)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let png = try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
        try png.write(to:directory.appendingPathComponent("\(name)@\(Int(scale))x.png"))
    }
}
