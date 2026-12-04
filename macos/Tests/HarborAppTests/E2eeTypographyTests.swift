import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class E2eeTypographyTests:AppControllerTestCase {
    private final class Target:NSObject {
        var calls=0
        @objc func recover() { calls+=1 }
    }
    private func fixture(_ body:(NSView,E2eeBannerView,NSStackView,NSStackView,HBtn,NSLayoutConstraint,Target)throws->Void) throws {
        let choice=Lang.appliedChoice,code=Lang.activeCode,table=Lang.table;Lang.apply("zh_CN")
        defer { Lang.apply(choice.rawValue,preferredLanguages:[code],enTable:table) }
        let target=Target(),banner=E2eeBannerView(title:L("端到端加密同步已开启 — 服务端零知识"),
            subtitle:L("主密钥由密码经 Argon2id 派生；保险库数据在设备端用 XChaCha20-Poly1305 加密后才上传。服务端仅存密文，无法解密任何凭据。"),
            actionTitle:L("轮换恢复码"),target:target,action:#selector(Target.recover))
        let root=NSView(frame:NSRect(x:0,y:0,width:1400,height:900)),window=NSWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=root;defer { window.close() }
        banner.translatesAutoresizingMaskIntoConstraints=false;root.addSubview(banner)
        let width=banner.widthAnchor.constraint(equalToConstant:1164)
        NSLayoutConstraint.activate([width,banner.leadingAnchor.constraint(equalTo:root.leadingAnchor),banner.topAnchor.constraint(equalTo:root.topAnchor)])
        for _ in 0..<5 { root.layoutSubtreeIfNeeded() }
        let row=try XCTUnwrap(banner.subviews.first as? NSStackView),column=try XCTUnwrap(row.arrangedSubviews[1] as? NSStackView),button=try XCTUnwrap(row.arrangedSubviews.last as? HBtn)
        try body(root,banner,row,column,button,width,target)
    }
    private func runs(_ text:NSAttributedString)->[String] {
        (CTLineGetGlyphRuns(CTLineCreateWithAttributedString(text)) as! [CTRun]).map {
            let attributes=CTRunGetAttributes($0) as NSDictionary
            return CTFontCopyPostScriptName(attributes[kCTFontAttributeName] as! CTFont) as String
        }
    }
    func testActualAccountCaptionsUsePublicFallbackAndNaturalLineBoxes() throws {
        try fixture { _,banner,_,column,button,_,_ in
            let labels=column.arrangedSubviews.compactMap { $0 as? NSTextField };XCTAssertEqual(labels.count,2)
            XCTAssertEqual(labels[0].intrinsicContentSize.height,19,accuracy:0.01)
            XCTAssertEqual(labels[1].intrinsicContentSize.height,18,accuracy:0.01)
            XCTAssertEqual(column.bounds.height,39,accuracy:0.01);XCTAssertEqual(banner.bounds.height,69,accuracy:0.01)
            XCTAssertTrue(runs(labels[0].attributedStringValue).contains("PingFangSC-Semibold"))
            XCTAssertTrue(runs(labels[1].attributedStringValue).contains("PingFangSC-Regular"))
            for label in labels {
                XCTAssertTrue(runs(label.attributedStringValue).contains(".SFNS-Bold") || runs(label.attributedStringValue).contains(".SFNS-Regular"))
                XCTAssertTrue((label as? VWrappingLabel)?.usesGrayscaleText == true)
            }
            XCTAssertTrue(button.usesMeasuredContent);XCTAssertTrue(button.usesGrayscaleText)
            XCTAssertEqual(button.bounds.size,NSSize(width:80,height:27))
            let buttonText=NSAttributedString(string:button.titleText,attributes:[.font:button.contentFont])
            XCTAssertTrue(runs(buttonText).contains("PingFangSC-Medium"))
        }
    }
    func testWrappedBannerRetainsTextObjectsActionAndTrailingPaddingAcrossSkins() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        try fixture { root,banner,row,column,button,width,target in
            let original=column.arrangedSubviews
            for skin in ["harbor-light","midnight-slate"] {
                Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark:.light;Theme.reapply()
                var heights:[CGFloat]=[]
                for value:CGFloat in [1164,400,1164] {
                    width.constant=value;for _ in 0..<5 { root.layoutSubtreeIfNeeded() }
                    heights.append(banner.bounds.height)
                    XCTAssertEqual(row.frame.minX,19,accuracy:0.01)
                    XCTAssertEqual(banner.bounds.maxX-row.frame.maxX,19,accuracy:0.01)
                    XCTAssertEqual(row.frame.minY,15,accuracy:0.01)
                    XCTAssertEqual(banner.bounds.maxY-row.frame.maxY,15,accuracy:0.01)
                    let rect=banner.convert(button.bounds,from:button)
                    XCTAssertEqual(rect.maxX,banner.bounds.maxX-19,accuracy:0.01)
                    XCTAssertEqual(button.bounds.size,NSSize(width:80,height:27))
                    for (before,after) in zip(original,column.arrangedSubviews) { XCTAssertTrue(before === after) }
                    button.performClick(nil)
                }
                XCTAssertGreaterThan(heights[1],heights[0]);XCTAssertEqual(heights[0],69,accuracy:0.01);XCTAssertEqual(heights[0],heights[2])
            }
            XCTAssertEqual(target.calls,6)
        }
    }
    func testLatinCaptionUsesItsOwnNormalLineAndButtonHeight() throws {
        try fixture { root,_,_,_,_,_,target in
            let banner=E2eeBannerView(title:"E2EE sync enabled",subtitle:"Encrypted on this device.",
                actionTitle:"Recovery",target:target,action:#selector(Target.recover))
            banner.translatesAutoresizingMaskIntoConstraints=false;root.addSubview(banner)
            NSLayoutConstraint.activate([banner.leadingAnchor.constraint(equalTo:root.leadingAnchor),
                banner.topAnchor.constraint(equalTo:root.topAnchor,constant:200),banner.widthAnchor.constraint(equalToConstant:800)])
            for _ in 0..<5 { root.layoutSubtreeIfNeeded() }
            let row=try XCTUnwrap(banner.subviews.first as? NSStackView),column=try XCTUnwrap(row.arrangedSubviews[1] as? NSStackView)
            let labels=column.arrangedSubviews.compactMap { $0 as? NSTextField },button=try XCTUnwrap(row.arrangedSubviews.last as? HBtn)
            XCTAssertEqual(labels[0].intrinsicContentSize.height,16,accuracy:0.01)
            XCTAssertEqual(labels[1].intrinsicContentSize.height,18,accuracy:0.01)
            XCTAssertEqual(column.bounds.height,36,accuracy:0.01);XCTAssertEqual(banner.bounds.height,66,accuracy:0.01)
            XCTAssertEqual(button.bounds.height,24,accuracy:0.01)
            // NSStackView aligns fractional natural widths to its pixel grid.
            XCTAssertEqual(button.bounds.width,button.paddedContentSize.width,accuracy:0.5)
            XCTAssertFalse(runs(labels[0].attributedStringValue).contains { $0.contains("PingFang") })
            button.performClick(nil);XCTAssertEqual(target.calls,1)
        }
    }
}
