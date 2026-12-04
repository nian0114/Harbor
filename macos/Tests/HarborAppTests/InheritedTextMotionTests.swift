import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class InheritedTextMotionTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func red(_ color: NSColor?) throws -> CGFloat {
        try XCTUnwrap(color?.usingColorSpace(.sRGB)?.redComponent)
    }
    func testRootForegroundAnimatesWhileExplicitColorsAndModalScopesResolveImmediately() throws {
        let old = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.clearInheritedTextPresentation();Theme.appThemeID=old;Theme.mode=mode;ViewEntrance.devReduceMotion=reduced;Theme.reapply() }
        Theme.appThemeID="harbor-light";Theme.mode = .light;ViewEntrance.devReduceMotion=false;Theme.reapply()
        let root=NSView(frame:NSRect(x:0,y:0,width:900,height:500))
        let window=NSWindow(contentRect:root.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=root;window.orderFrontRegardless();defer { window.close() }
        let heading=vSectionTitle("Hosts"), explicit=NSTextField(labelWithString:"Explicit")
        explicit.hbText="text";root.addSubview(heading);root.addSubview(explicit)
        let card=HostCard(frame:NSRect(x:20,y:20,width:350,height:66))
        var host=HostRec(id:"body-fixture");host.name="Body Host";host.os="ubuntu";card.host=host;root.addSubview(card)
        let hostName=try XCTUnwrap(all(card).compactMap { $0 as? NSTextField }.first { $0.stringValue==host.name })
        let fileCell=SftpFileCell();fileCell.l.stringValue="file.txt";root.addSubview(fileCell)
        let sftpHost=SftpHostRow(.init(id:nil,name:"Local",subtitle:"Fixture",group:"",os:"local"));root.addSubview(sftpHost)
        let onboarding=SSHOnboardingPage(host:host);root.addSubview(onboarding)
        let connectionName=try XCTUnwrap(all(onboarding).compactMap { $0 as? NSTextField }.first { $0.stringValue==host.label })
        let modal=HModal(title:"Modal"), modalLabel=vLabel("Modal inherited")
        modal.body.addArrangedSubview(modalLabel);root.addSubview(modal)
        let button=HBtn("Explicit button");root.addSubview(button)
        let empty=vEmptyState(icon:"search",title:"Empty",sub:"Subtitle");root.addSubview(empty)
        let emptyTitle=try XCTUnwrap(all(empty).compactMap { $0 as? NSTextField }.first { $0.stringValue=="Empty" })
        let motion=InheritedTextMotion(in:root,initial:Theme.text), source=Theme.text.color
        var layerResolutions=0
        root.wantsLayer=true;root.layer?.hbBgResolver={ layerResolutions+=1;return Theme.content.color.cgColor }
        Theme.appThemeID="midnight-slate";Theme.mode = .dark
        motion.change(to:Theme.text,animated:true);Theme.reapply()
        let resolutions=layerResolutions, target=Theme.text.color
        XCTAssertLessThan(try red(heading.textColor),try red(target)-0.1)
        for field in [explicit,modalLabel,emptyTitle] { XCTAssertEqual(try red(field.textColor),try red(target),accuracy:0.0001) }
        XCTAssertEqual(root.layer?.backgroundColor,Theme.content.color.cgColor)
        XCTAssertEqual(try red(button.attributedTitle.attribute(.foregroundColor,at:0,effectiveRange:nil) as? NSColor),try red(target),accuracy:0.0001)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        let during=try red(heading.textColor)
        XCTAssertGreaterThan(during,try red(source));XCTAssertLessThan(during,try red(target))
        XCTAssertEqual(try red(hostName.textColor),during,accuracy:0.0001)
        XCTAssertEqual(try red(fileCell.l.textColor),during,accuracy:0.0001)
        XCTAssertEqual(try red(sftpHost.name.textColor),during,accuracy:0.0001)
        XCTAssertEqual(try red(connectionName.textColor),during,accuracy:0.0001)
        XCTAssertEqual(layerResolutions,resolutions) // No global Theme.reapply per animation frame.
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.17))
        XCTAssertEqual(try red(heading.textColor),try red(target),accuracy:0.0001)
        XCTAssertEqual(hostName.stringValue,host.name);XCTAssertEqual(card.host?.id,"body-fixture")
    }

    func testRetargetingReparentingAndThemeFramesKeepEditorFocusAndSelection() throws {
        let old=Theme.appThemeID,mode=Theme.mode,reduced=ViewEntrance.devReduceMotion
        defer { Theme.clearInheritedTextPresentation();Theme.appThemeID=old;Theme.mode=mode;ViewEntrance.devReduceMotion=reduced;Theme.reapply() }
        Theme.appThemeID="nordic-mist";Theme.mode = .light;ViewEntrance.devReduceMotion=false;Theme.reapply()
        let root=NSView(frame:NSRect(x:0,y:0,width:600,height:300))
        let window=NSWindow(contentRect:root.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=root;window.orderFrontRegardless();defer { window.close() }
        let label=vLabel("Retained"),field=VField(placeholder:"Input",width:240)
        root.addSubview(label);root.addSubview(field);field.entry.stringValue="Keep selection";window.makeFirstResponder(field.entry)
        let editor=try XCTUnwrap(field.entry.currentEditor() as? NSTextView);editor.setSelectedRange(NSRange(location:2,length:4))
        let motion=InheritedTextMotion(in:root,initial:Theme.text)
        Theme.appThemeID="graphite-pro";Theme.mode = .dark;motion.change(to:Theme.text,animated:true);Theme.reapply()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.045));let middle=try red(motion.currentColor)
        motion.change(to:Theme.text,animated:true) // A repeated non-color settings event must not restart it.
        XCTAssertEqual(try red(label.textColor),middle,accuracy:0.02)
        let modal=HModal(title:"Scope");root.addSubview(modal);label.removeFromSuperview();modal.body.addArrangedSubview(label)
        XCTAssertEqual(try red(label.textColor),try red(Theme.text.color),accuracy:0.0001)
        label.removeFromSuperview();root.addSubview(label)
        XCTAssertLessThan(try red(label.textColor),try red(Theme.text.color)-0.05)
        let beforeReverse=try red(motion.currentColor)
        Theme.appThemeID="nordic-mist";Theme.mode = .light;motion.change(to:Theme.text,animated:true);Theme.reapply()
        XCTAssertEqual(try red(label.textColor),beforeReverse,accuracy:0.02)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.21))
        XCTAssertEqual(try red(label.textColor),try red(Theme.text.color),accuracy:0.0001)
        XCTAssertTrue(field.entry.currentEditor() === editor);XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(editor.selectedRange(),NSRange(location:2,length:4));XCTAssertEqual(field.entry.stringValue,"Keep selection")
        let beforeReducedTransition=try red(label.textColor)
        ViewEntrance.devReduceMotion=true;Theme.appThemeID="forest-night";Theme.mode = .dark
        motion.change(to:Theme.text,animated:true);Theme.reapply()
        XCTAssertEqual(try red(label.textColor),beforeReducedTransition,accuracy:0.02)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.21))
        XCTAssertEqual(try red(label.textColor),try red(Theme.text.color),accuracy:0.0001)
        ViewEntrance.devReduceMotion=false;Theme.appThemeID="warm-sand";Theme.mode = .light;motion.change(to:Theme.text,animated:true);Theme.reapply()
        root.isHidden=true;RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04));root.isHidden=false
        XCTAssertEqual(try red(label.textColor),try red(Theme.text.color),accuracy:0.0001)
    }
}
