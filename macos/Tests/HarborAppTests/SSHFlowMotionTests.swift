import AppKit
import XCTest
@testable import Harbor

final class SSHFlowMotionTests: XCTestCase {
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
