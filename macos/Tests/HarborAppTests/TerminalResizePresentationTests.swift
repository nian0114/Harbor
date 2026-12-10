import AppKit
import CHarbor
import QuartzCore
import XCTest
@testable import Harbor

final class TerminalResizePresentationTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    private func assertSurfaceGeometry(_ terminal: TerminalView, file: StaticString = #filePath, line: UInt = #line) throws {
        guard terminal.renderBackend.hasPrefix("Metal") else { return }
        let surface = try XCTUnwrap(terminal.layer?.sublayers?.compactMap { $0 as? CAMetalLayer }.first, file: file, line: line)
        let scale = terminal.window?.backingScaleFactor ?? 1
        XCTAssertEqual(surface.frame, terminal.bounds, file: file, line: line)
        XCTAssertEqual(surface.contentsScale, scale, file: file, line: line)
        XCTAssertEqual(surface.drawableSize, CGSize(width: ceil(terminal.bounds.width * scale),
            height: ceil(terminal.bounds.height * scale)), file: file, line: line)
    }

    func testSizeChangesSynchronizeDrawableGeometryWithoutMutatingTheVT() throws {
        let vt = try XCTUnwrap(hb_vt_new(24, 80, 0)), terminal = TerminalView()
        terminal.extVt = vt
        defer { terminal.extVt = nil; hb_vt_free(vt) }
        let text = "\u{1b}[?25lEverything up-to-date\r\nSync finished"
        text.withCString { hb_vt_feed(vt, $0, text.utf8.count) }
        terminal.frame = NSRect(x: 0, y: 0, width: 640, height: 400)
        let generation = hb_vt_generation(vt), cell = terminal.cellSizePx()
        // Include a sub-cell size change: an unchanged PTY grid still needs a
        // new drawable viewport rather than stretching the old framebuffer.
        for size in [NSSize(width: 640, height: 180), NSSize(width: 410, height: 180),
                     NSSize(width: 411, height: 181), NSSize(width: 640, height: 400)] {
            terminal.setFrameSize(size)
            try assertSurfaceGeometry(terminal)
            XCTAssertEqual(terminal.cellSizePx(), cell)
            XCTAssertEqual(hb_vt_generation(vt), generation)
            XCTAssertEqual(terminal.submittedFrames, 0, "Geometry updates must not synchronously acquire a GPU drawable")
        }
    }

    func testNativeNestedDividerChangesRefreshBothIdlePanesWithoutChangingFocus() throws {
        let left = TermTab.local(rows: 24, cols: 80), top = TermTab.local(rows: 24, cols: 80), bottom = TermTab.local(rows: 24, cols: 80)
        let workspace = Workspace(seed: left)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = workspace.view
        defer { workspace.killAll(); window.close() }
        XCTAssertTrue(workspace.insertPane(top, beside: left.wsLeafId, zone: .right))
        XCTAssertTrue(workspace.insertPane(bottom, beside: top.wsLeafId, zone: .bottom))
        workspace.layoutNow()
        let terminals = try [left, top, bottom].map { try XCTUnwrap($0.term) }
        let split = try XCTUnwrap(all(workspace.view).compactMap { $0 as? NSSplitView }.first { !$0.isVertical })
        let nested = try XCTUnwrap(workspace.model.root.b)
        let rootRatio = workspace.model.root.frac, focused = workspace.focusedLeaf
        let responder = window.firstResponder
        for ratio: CGFloat in [0.74, 0.26, 0.5] {
            terminals.forEach { $0.needsDisplay = false }
            // setPosition is the native divider's resize path. Do not force a
            // workspace rebuild, feed output, click, or transfer keyboard focus.
            split.setPosition(split.bounds.height * ratio - split.dividerThickness / 2, ofDividerAt: 0)
            split.layoutSubtreeIfNeeded()
            XCTAssertTrue(terminals[1].needsDisplay)
            XCTAssertTrue(terminals[2].needsDisplay)
            for terminal in terminals { try assertSurfaceGeometry(terminal) }
            XCTAssertEqual(nested.frac, Float(ratio), accuracy: 0.002)
            XCTAssertEqual(workspace.model.root.frac, rootRatio)
            XCTAssertTrue(workspace.focusedLeaf === focused)
            XCTAssertTrue(window.firstResponder === responder)
            XCTAssertTrue([left, top, bottom].allSatisfy { $0.session == nil })
        }
    }

    func testNoOpAndOriginOnlyLayoutDoNotInvalidateAnIdleTerminal() {
        let terminal = TerminalView()
        terminal.frame = NSRect(x: 0, y: 0, width: 640, height: 400)
        terminal.needsDisplay = false
        terminal.setFrameSize(terminal.frame.size)
        XCTAssertFalse(terminal.needsDisplay)
        terminal.setFrameOrigin(NSPoint(x: 20, y: 30))
        XCTAssertFalse(terminal.needsDisplay)
        XCTAssertEqual(terminal.submittedFrames, 0)
    }

    private func pumpApplication(timeout: TimeInterval = 2, until ready: () -> Bool) -> Bool {
        let application = NSApplication.shared, deadline = Date(timeIntervalSinceNow: timeout)
        repeat {
            // RunLoop alone does not dispatch AppKit's window-occlusion events.
            // Real visibility and drawable presentation require its event pump.
            while let event = application.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true) {
                application.sendEvent(event)
            }
            application.updateWindows()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
            if ready() { return true }
        } while Date() < deadline
        return ready()
    }

    func testVisibleIdlePanesPresentFreshDrawablesAfterDividerResizeWithoutClicks() throws {
        guard ProcessInfo.processInfo.environment["HARBOR_REQUIRE_METAL"] == "1" else {
            throw XCTSkip("Opt-in on-screen Metal resize check")
        }
        let application = NSApplication.shared, oldPolicy = application.activationPolicy()
        application.setActivationPolicy(.accessory); application.finishLaunching()
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 500),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.title = "Harbor isolated terminal resize check"; window.isReleasedWhenClosed = false
        let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: 640, height: 500))
        split.isVertical = false; split.dividerStyle = .thin; window.contentView = split
        let terminals = [TerminalView(), TerminalView()]
        var sources: [OpaquePointer] = []
        defer {
            window.orderOut(nil); window.close()
            terminals.forEach { $0.extVt = nil }
            sources.forEach(hb_vt_free)
            application.setActivationPolicy(oldPolicy)
        }
        for terminal in terminals {
            XCTAssertTrue(terminal.renderBackend.hasPrefix("Metal"), "On-screen regression requires Metal")
            let vt = try XCTUnwrap(hb_vt_new(30, 80, 0)); sources.append(vt)
            let text = "\u{1b}[?25lEverything up-to-date\r\nSync finished\r\nIdle pane"
            text.withCString { hb_vt_feed(vt, $0, text.utf8.count) }
            terminal.extVt = vt; split.addArrangedSubview(terminal)
        }
        split.adjustSubviews(); window.orderFrontRegardless()
        XCTAssertTrue(pumpApplication { window.occlusionState.contains(.visible) && terminals.allSatisfy { $0.frameStatistics?.latestPresentation != nil } },
            "Actual unoccluded drawable presentation required: \(terminals.map(\.presentationDiagnostics))")
        // Allow the initial output-free display clocks to become idle.
        _ = pumpApplication(timeout: 0.15) { false }
        let responder = window.firstResponder, generations = sources.map(hb_vt_generation)
        for ratio: CGFloat in [0.74, 0.26, 0.5] {
            let previous = terminals.map(\.submittedFrames)
            split.setPosition(split.bounds.height * ratio - split.dividerThickness / 2, ofDividerAt: 0)
            XCTAssertTrue(pumpApplication {
                terminals.enumerated().allSatisfy { index, terminal in
                    terminal.frameStatistics?.firstPresentation(atOrAfter: previous[index] + 1) != nil
                }
            }, "Each resized idle pane must present without output or focus: \(terminals.map(\.presentationDiagnostics))")
            for terminal in terminals { try assertSurfaceGeometry(terminal) }
            XCTAssertTrue(window.firstResponder === responder)
            XCTAssertEqual(sources.map(hb_vt_generation), generations)
            _ = pumpApplication(timeout: 0.1) { false }
            let idle = terminals.map(\.submittedFrames)
            terminals.forEach { $0.setFrameSize($0.frame.size) }
            _ = pumpApplication(timeout: 0.1) { false }
            XCTAssertEqual(terminals.map(\.submittedFrames), idle, "No-op layout must leave display clocks idle")
        }
        let hidden = terminals[1]
        hidden.isHidden = true
        _ = pumpApplication(timeout: 0.1) { false }
        let previous = hidden.submittedFrames
        hidden.setFrameSize(NSSize(width: hidden.bounds.width - 1, height: hidden.bounds.height - 1))
        _ = pumpApplication(timeout: 0.1) { false }
        XCTAssertEqual(hidden.submittedFrames, previous, "Hidden resized panes must not keep rendering")
        hidden.isHidden = false
        XCTAssertTrue(pumpApplication { hidden.frameStatistics?.firstPresentation(atOrAfter: previous + 1) != nil })
        try assertSurfaceGeometry(hidden)
    }
}
