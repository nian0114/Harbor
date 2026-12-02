import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHFlowMotionTests: XCTestCase {
    func testCompletedAndFailedNodesCastTheirShadowBelowTheCircleInEverySkin() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; ViewEntrance.devReduceMotion = reduced; Theme.reapply() }
        ViewEntrance.devReduceMotion = true
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light
            for failed in [false, true] {
                let root = NSView(frame: NSRect(x: 0, y: 0, width: 450, height: 120))
                root.wantsLayer = true; root.layer?.backgroundColor = Theme.content.color.cgColor
                let progress = SSHOnboardingProgress()
                progress.frame = NSRect(x: 20, y: 40, width: 410, height: 36); root.addSubview(progress)
                let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.contentView = root; window.orderFrontRegardless()
                defer { progress.stop(); window.close() }
                progress.update([.init(key: "plug", icon: "stepPlug", done: true), .init(key: "term", icon: "stepTerm")],
                                fraction: 0.3, failed: failed, working: false)
                root.layoutSubtreeIfNeeded(); CATransaction.flush()
                let node = try XCTUnwrap(progress.nodes.first)
                let frame = root.convert(node.bounds, from: node)
                let center = NSPoint(x: frame.midX, y: root.bounds.height-frame.midY)
                let bitmap = try XCTUnwrap(UICaptureBitmap(width: 450, height: 120))
                bitmap.paint(root, in: root.bounds)
                let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(bitmap.png)))
                let background = [Theme.content.r, Theme.content.g, Theme.content.b].map { Int(($0*255).rounded()) }
                var above = 0, below = 0
                for y in Int(center.y-28)..<Int(center.y+28) {
                    for x in Int(center.x-28)..<Int(center.x) {
                        let distance = hypot(CGFloat(x)+0.5-center.x, CGFloat(y)+0.5-center.y)
                        // The left outer annulus excludes the opaque node,
                        // symmetric error halo, glyph and right-hand track.
                        guard distance > 18, distance < 28 else { continue }
                        var pixel = [Int](repeating: 0, count: 4); image.getPixel(&pixel, atX: x, y: y)
                        let ink = zip(pixel.prefix(3), background).reduce(0) { $0 + abs($1.0-$1.1) }
                        if CGFloat(y)+0.5 < center.y { above += ink } else { below += ink }
                    }
                }
                XCTAssertGreaterThan(below, above, "\(skin.id), failed=\(failed): shadow must fall down in the actual raster")
            }
        }
    }

    func testSkinChangesRecolorRetainedPulseAndFailureLayersWithoutResettingProgress() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; ViewEntrance.devReduceMotion = reduced; Theme.reapply() }
        ViewEntrance.devReduceMotion = true
        let progress = SSHOnboardingProgress()
        progress.frame = NSRect(x: 0, y: 0, width: 410, height: 36)
        let model: [SSHOnboardingProgress.Node] = [.init(key: "plug", icon: "stepPlug", done: true),
            .init(key: "auth", icon: "stepPass", done: true, pulse: true), .init(key: "term", icon: "stepTerm")]
        let page = SSHOnboardingPage(target: try XCTUnwrap(SSHQuickTarget("fixture@example.invalid")), persistence: QuickSSHHostStore(vault: nil))
        defer { progress.stop(); page.invalidate() }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let submit = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "ssh-onboarding-submit" })
        let split = try XCTUnwrap(submit.superview?.superview)
        progress.update(model, fraction: 0.5, failed: false, working: true); progress.layoutSubtreeIfNeeded()
        let identities = progress.nodes.map(ObjectIdentifier.init)
        func layer(_ index: Int, _ name: String) throws -> CALayer {
            try XCTUnwrap(progress.nodes[index].layer?.sublayers?.first { $0.name == name })
        }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            progress.update(model, fraction: 0.5, failed: false, working: true); progress.layoutSubtreeIfNeeded()
            XCTAssertEqual(progress.nodes.map(ObjectIdentifier.init), identities)
            XCTAssertEqual(progress.fraction, 0.5)
            XCTAssertEqual(try layer(1, "ssh-step-surface").shadowColor, skin.color("accent-glow").color.cgColor)
            XCTAssertEqual(try layer(1, "ssh-step-surface").shadowOpacity, 1)
            XCTAssertEqual((try layer(1, "ssh-step-pulse-halo") as? CAShapeLayer)?.fillColor, skin.color("accent-ring").color.cgColor)
            XCTAssertEqual((try layer(1, "ssh-step-pulse-ring") as? CAShapeLayer)?.strokeColor, skin.color("accent-border").color.cgColor)
            let orbit = try layer(1, "ssh-step-orbit")
            XCTAssertEqual((orbit.sublayers?.first as? CAShapeLayer)?.strokeColor, skin.color("accent-border").color.cgColor)
            XCTAssertFalse(orbit.isHidden); XCTAssertNil(orbit.animation(forKey: "ssh-step-orbit"))
            XCTAssertEqual((split.shadow?.shadowColor as? NSColor), skin.color("accent-glow").color)
            XCTAssertEqual(split.shadow?.shadowBlurRadius, 1.5)
            progress.update(model, fraction: 1, failed: true, working: false); progress.layoutSubtreeIfNeeded()
            XCTAssertEqual(progress.layer?.sublayers?.first?.backgroundColor, skin.color("red-soft").color.cgColor)
            for index in progress.nodes.indices {
                XCTAssertEqual((try layer(index, "ssh-step-error-halo") as? CAShapeLayer)?.strokeColor, skin.color("red-soft").color.cgColor)
                XCTAssertEqual(try layer(index, "ssh-step-error-halo").opacity, 1)
                XCTAssertTrue(try layer(index, "ssh-step-pulse-halo").isHidden)
                XCTAssertTrue(try layer(index, "ssh-step-orbit").isHidden)
            }
        }
    }
    func testPulseKeepsItsStaticDecorationWhenMotionStopsAndRemovesItOnFailure() throws {
        let progress = SSHOnboardingProgress()
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:410,height:36),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = progress; window.orderFrontRegardless()
        let previous = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = previous; progress.stop(); window.close() }
        let model:[SSHOnboardingProgress.Node] = [.init(key:"plug",icon:"stepPlug",done:true,pulse:true),.init(key:"term",icon:"stepTerm")]
        progress.update(model,fraction:0.18,failed:false,working:true); progress.layoutSubtreeIfNeeded()
        let node = try XCTUnwrap(progress.nodes.first), layer = try XCTUnwrap(node.layer)
        func named(_ name:String) throws -> CALayer { try XCTUnwrap(layer.sublayers?.first { $0.name == name }) }
        let halo = try named("ssh-step-pulse-halo"), orbit = try named("ssh-step-orbit")
        let pulse = try named("ssh-step-pulse-ring"), surface = try named("ssh-step-surface")
        XCTAssertFalse(halo.isHidden); XCTAssertFalse(orbit.isHidden)
        XCTAssertEqual((orbit as? CAShapeLayer)?.lineWidth,2)
        XCTAssertEqual((pulse as? CAShapeLayer)?.lineWidth,1.5)
        XCTAssertEqual(surface.shadowOpacity,1); XCTAssertEqual(surface.shadowRadius,5)
        XCTAssertEqual(surface.shadowOffset,CGSize(width:0,height:-2))
        XCTAssertEqual(surface.shadowColor,Theme.c("accent-glow").color.cgColor)
        XCTAssertNotNil(orbit.animation(forKey:"ssh-step-orbit")); XCTAssertNotNil(pulse.animation(forKey:"ssh-step-ring"))
        XCTAssertEqual(layer.sublayerTransform.m11,1.06,accuracy:0.001)
        // Freeze rather than erase the rotating border and spread shadow.
        ViewEntrance.devReduceMotion = true
        XCTAssertNil(orbit.animation(forKey:"ssh-step-orbit")); XCTAssertNil(pulse.animation(forKey:"ssh-step-ring"))
        XCTAssertFalse(orbit.isHidden); XCTAssertFalse(halo.isHidden)
        progress.update(model,fraction:1,failed:true,working:false); progress.layoutSubtreeIfNeeded()
        XCTAssertTrue(orbit.isHidden); XCTAssertTrue(halo.isHidden)
        XCTAssertEqual(layer.sublayerTransform.m11,1,accuracy:0.001)
        XCTAssertEqual(try named("ssh-step-error-halo").opacity,1)
        progress.stop()
        XCTAssertTrue((orbit.animationKeys() ?? []).isEmpty)
    }
    func testNodeHighlightLightsOnlyTheTopAndFadesWithTheDelayedFailureStyle() throws {
        let progress = SSHOnboardingProgress()
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:410,height:36),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = progress; window.orderFrontRegardless()
        let prior = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = prior; progress.stop(); window.close() }
        var model: [SSHOnboardingProgress.Node] = [.init(key:"plug",icon:"stepPlug"),.init(key:"term",icon:"stepTerm")]
        progress.update(model,fraction:0,failed:false,working:false); progress.layoutSubtreeIfNeeded()
        func highlight(_ index:Int) throws -> CAShapeLayer {
            let surface = try XCTUnwrap(progress.nodes[index].layer?.sublayers?.first { $0.name == "ssh-step-surface" })
            XCTAssertEqual(surface.borderWidth,0)
            return try XCTUnwrap(surface.sublayers?.first { $0.name == "ssh-step-inset-highlight" } as? CAShapeLayer)
        }
        let light = try highlight(1), path = try XCTUnwrap(light.path)
        XCTAssertTrue(path.contains(CGPoint(x:14,y:27.5),using:.evenOdd))
        for point in [CGPoint(x:14,y:0.5),CGPoint(x:0.5,y:14),CGPoint(x:27.5,y:14),CGPoint(x:14,y:14)] {
            XCTAssertFalse(path.contains(point,using:.evenOdd),"Highlight leaked to \(point)")
        }
        XCTAssertEqual(light.opacity,0.14,accuracy:0.001)
        let clip = try XCTUnwrap((light.mask as? CAShapeLayer)?.path)
        XCTAssertFalse(clip.contains(CGPoint(x:14,y:-0.5)))
        model[1].done = true
        progress.update(model,fraction:1,failed:false,working:false); progress.layoutSubtreeIfNeeded()
        XCTAssertEqual(light.opacity,0.24,accuracy:0.001)
        progress.update(model,fraction:1,failed:true,working:false); progress.layoutSubtreeIfNeeded()
        XCTAssertEqual(light.opacity,0)
        let delayed = try XCTUnwrap(light.animation(forKey:"ssh-step-highlight") as? CAAnimationGroup)
        let fade = try XCTUnwrap(delayed.animations?.first as? CAAnimationGroup)
        XCTAssertEqual(fade.beginTime,0.045,accuracy:0.0001)
        XCTAssertEqual(fade.duration,0.28,accuracy:0.0001)
        window.setContentSize(NSSize(width:360,height:36)); progress.layoutSubtreeIfNeeded()
        XCTAssertNotNil(light.animation(forKey:"ssh-step-highlight"))
        ViewEntrance.devReduceMotion = true
        XCTAssertNil(light.animation(forKey:"ssh-step-highlight"))
        XCTAssertEqual(light.opacity,0)
        XCTAssertEqual(progress.nodes[1].frame.size,NSSize(width:28,height:28))
    }
    func testFailureCascadesTheWholeNodeStyleAndRepeatedLayoutPreservesTheDelay() throws {
        let progress = SSHOnboardingProgress()
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:410,height:36),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = progress; window.orderFrontRegardless()
        let prior = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = prior; progress.stop(); window.close() }
        let model: [SSHOnboardingProgress.Node] = ["plug","tofu","auth-1","auth-2","auth-3","term"].map {
            .init(key:$0,icon:"stepPass",done:$0 != "term",pulse:$0 == "auth-3")
        }
        progress.update(model,fraction:0.8,failed:false,working:true); progress.layoutSubtreeIfNeeded()
        progress.update(model,fraction:1,failed:true,working:false); progress.layoutSubtreeIfNeeded()
        let track = try XCTUnwrap(progress.layer?.sublayers?.first)
        XCTAssertEqual(track.backgroundColor,Theme.c("red-soft").color.cgColor)
        let fill = try XCTUnwrap(track.sublayers?.first as? CAGradientLayer)
        let colors = try XCTUnwrap(fill.colors as? [CGColor])
        XCTAssertEqual(colors.count,2)
        XCTAssertNotEqual(colors.first,colors.last)
        for (index,node) in progress.nodes.enumerated() {
            let surface = try XCTUnwrap(node.layer?.sublayers?.first { $0.animation(forKey:"ssh-step-color") != nil })
            let ring = try XCTUnwrap(node.layer?.sublayers?.first { $0.animation(forKey:"ssh-step-error-ring") != nil })
            for (layer,key) in [(surface,"ssh-step-color"),(ring,"ssh-step-error-ring")] {
                let delayed = try XCTUnwrap(layer.animation(forKey:key) as? CAAnimationGroup)
                let style = try XCTUnwrap(delayed.animations?.first as? CAAnimationGroup)
                XCTAssertEqual(style.beginTime,Double(index)*0.045,accuracy:0.0001)
                XCTAssertEqual(style.duration,0.28,accuracy:0.0001)
                XCTAssertEqual(style.fillMode,.backwards)
                XCTAssertTrue(style.animations?.allSatisfy { $0.duration == 0.28 } == true)
            }
            let paths = Set((surface.animation(forKey:"ssh-step-color") as? CAAnimationGroup)?.animations?.flatMap {
                ($0 as? CAAnimationGroup)?.animations?.compactMap { ($0 as? CABasicAnimation)?.keyPath } ?? []
            } ?? [])
            XCTAssertTrue(paths.isSuperset(of:["backgroundColor","shadowColor","shadowOpacity","shadowRadius"]))
        }
        window.setContentSize(NSSize(width:360,height:36)); progress.layoutSubtreeIfNeeded()
        XCTAssertTrue(progress.nodes.allSatisfy { node in
            node.layer?.sublayers?.contains { $0.animation(forKey:"ssh-step-error-ring") != nil } == true
        })
        ViewEntrance.devReduceMotion = true
        func layers(_ layer:CALayer) -> [CALayer] { [layer]+(layer.sublayers ?? []).flatMap(layers) }
        XCTAssertTrue(layers(try XCTUnwrap(progress.layer)).allSatisfy { ($0.animationKeys() ?? []).isEmpty })
        XCTAssertEqual(progress.fraction,1)
    }
    func testBodyEntranceKeepsFieldAndMenuHitGeometryAndKeyboardSubmission() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("example.invalid")),persistence:QuickSSHHostStore(vault:nil))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = page; window.orderFrontRegardless()
        let prior = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = prior; page.invalidate(); window.close() }
        func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
        func view(_ id:String) throws -> NSView {
            try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="ssh-onboarding-"+id })
        }
        page.layoutSubtreeIfNeeded(); page.animateEntrance()
        let body = try view("body"), header = try view("header")
        let bodyMotion = try XCTUnwrap(body.layer?.animation(forKey:"ssh-flow-body") as? CAAnimationGroup)
        XCTAssertEqual(bodyMotion.duration,0.2)
        XCTAssertNotNil(header.layer?.animation(forKey:"harbor-entrance"))
        let stepperMotion = try XCTUnwrap(page.progress.layer?.animation(forKey:"harbor-entrance") as? CAAnimationGroup)
        XCTAssertEqual(stepperMotion.animations?.first?.beginTime ?? -1,0.04,accuracy:0.0001)
        let field = try XCTUnwrap(page.username.superview)
        XCTAssertTrue(field.superview === body)
        XCTAssertNil(field.layer?.animation(forKey:"harbor-entrance"))
        let fieldFrame = field.convert(field.bounds,to:page.documentView)
        XCTAssertEqual(fieldFrame.minY,256,accuracy:0.1)
        XCTAssertEqual(fieldFrame.height,42,accuracy:0.1)
        let more = try XCTUnwrap(try view("more") as? NSButton)
        more.performClick(nil); page.layoutSubtreeIfNeeded()
        let menu = try view("menu"), actions = try XCTUnwrap(more.superview?.superview?.superview)
        let actionsFrame = actions.convert(actions.bounds,to:page.documentView)
        XCTAssertEqual(menu.frame.minY,actionsFrame.maxY+6,accuracy:0.1)
        ViewEntrance.devReduceMotion = true
        XCTAssertNil(body.layer?.animation(forKey:"ssh-flow-body"))
        window.setContentSize(NSSize(width:500,height:500)); page.layoutSubtreeIfNeeded()
        XCTAssertEqual(body.frame.width,410,accuracy:0.1)
        XCTAssertTrue(body.bounds.contains(field.frame))
        var submitted:String?
        page.onConnect = { host,_ in submitted = host.user }
        page.username.stringValue = "deploy"
        XCTAssertTrue(page.control(page.username,textView:NSTextView(),doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(submitted,"deploy"); XCTAssertEqual(page.phase,.connecting)
    }
    func testInsertedAuthenticationNodesReuseViewsAndFlipOnlyPresentationGeometry() throws {
        let progress = SSHOnboardingProgress()
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:410,height:36),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = progress; window.orderFrontRegardless()
        let prior = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = prior; progress.stop(); window.close() }
        var model: [SSHOnboardingProgress.Node] = [.init(key:"plug",icon:"stepPlug",done:true),.init(key:"tofu",icon:"stepFingerprint",done:true,pulse:true),.init(key:"term",icon:"stepTerm")]
        progress.update(model,fraction:0.5,failed:false,working:false); progress.layoutSubtreeIfNeeded()
        let fingerprint = progress.nodes[1], terminal = progress.nodes[2]
        let originalX = fingerprint.frame.minX
        model[1].pulse = false
        model.insert(.init(key:"auth-1",icon:"stepPass",done:true,pulse:true),at:2)
        progress.update(model,fraction:2/3,failed:false,working:true); progress.layoutSubtreeIfNeeded()
        XCTAssertTrue(progress.nodes[1] === fingerprint); XCTAssertTrue(progress.nodes[3] === terminal)
        XCTAssertLessThan(fingerprint.frame.minX,originalX)
        XCTAssertEqual(terminal.frame.maxX,410,accuracy:0.1)
        let flip = try XCTUnwrap(fingerprint.layer?.animation(forKey:"ssh-step-flip") as? CABasicAnimation)
        XCTAssertEqual(flip.duration,0.3); XCTAssertEqual(flip.toValue as? Int,0)
        // AppKit owns the backing transform; verify the actual final hit region
        // while its presentation layer is still sliding from the previous slot.
        let hit = progress.hitTest(NSPoint(x:fingerprint.frame.midX,y:fingerprint.frame.midY))
        XCTAssertTrue(hit === fingerprint || hit?.isDescendant(of:fingerprint) == true)
        if #available(macOS 14, *) { XCTAssertFalse(progress.clipsToBounds) }
        ViewEntrance.devReduceMotion = true
        XCTAssertNil(fingerprint.layer?.animation(forKey:"ssh-step-flip"))
        func animatedLayers(_ layer:CALayer) -> [CALayer] { [layer]+(layer.sublayers ?? []).flatMap(animatedLayers) }
        XCTAssertTrue(animatedLayers(try XCTUnwrap(progress.layer)).allSatisfy { ($0.animationKeys() ?? []).isEmpty })
        window.setContentSize(NSSize(width:280,height:36)); progress.layoutSubtreeIfNeeded()
        XCTAssertEqual(terminal.frame.maxX,280,accuracy:0.1)
        XCTAssertTrue(progress.nodes.allSatisfy { progress.bounds.contains($0.frame) })
    }
}
