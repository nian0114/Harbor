import AppKit
import CHarbor
import HarborKit
import HarborFrameTestSupport
import Metal
import XCTest
@testable import Harbor

final class RemoteAppRenderingTests: XCTestCase {
    @MainActor func testResourceSamplesCountOnlyShownRemoteAppsInThisSession() throws {
        let owner=session(), other=session()
        defer { owner.free_(); other.free_() }
        var windows=[RemoteAppWindow]()
        defer { windows.forEach { $0.close() } }
        for s in [owner,owner,other] {
            let source=try XCTUnwrap(RemoteAppFramebuffer(session:s))
            let window=RemoteAppWindow(frame:NSRect(x:100,y:100,width:100,height:100))
            windows.append(window)
            window.contentView=try XCTUnwrap(RemoteAppCanvasView(source:source,state:try state()))
            window.orderFrontRegardless()
        }
        var resources=MarkerResources()
        resources.observe(at:0,rdpBytes:0,session:owner)
        windows[1].orderOut(nil)
        resources.observe(at:1,rdpBytes:1,session:owner)
        resources.observe(at:5,rdpBytes:2,session:owner)
        XCTAssertEqual(resources.samples.map(\.railWindows),[2,1])
    }

    @MainActor func testNativeRailMarkersFollowPresentedSurfaces() async throws {
        try await checkMarkers(shared:false)
    }
    @MainActor func testNativeRailMarkersFollowSharedDesktopCrop() async throws {
        try await checkMarkers(shared:true)
    }
    @MainActor private func checkMarkers(shared: Bool) async throws {
        let s = session()
        defer { s.free_() }
        let source = try XCTUnwrap(RemoteAppFramebuffer(session:s))
        let canvas = try XCTUnwrap(RemoteAppCanvasView(source:source,state:try state([
            "width":1920,"height":1080,"client_width":1920,"client_height":1080,
            "visibility_known":shared,"visibility":[[0,0,1920,1080]]])))
        let sample = try XCTUnwrap(NativeRailSample(target:120))
        canvas.nativeSample = sample
        XCTAssertFalse(canvas.hasPresentedNativeContent)
        let window = NSWindow(contentRect:NSRect(x:100,y:100,width:480,height:270),
                              styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        window.level = .floating
        window.center()
        window.orderFrontRegardless()
        defer { window.close() }
        window.displayIfNeeded()
        CATransaction.flush()
        let visibleDeadline = Date().addingTimeInterval(2)
        while !window.occlusionState.contains(.visible), Date()<visibleDeadline {
            // The XCTest host needs both event dispatch and main queue progress.
            if let event = NSApp.nextEvent(matching:.any,until:Date().addingTimeInterval(0.01),
                                           inMode:.default,dequeue:true) { NSApp.sendEvent(event) }
            try await Task.sleep(nanoseconds:1_000_000)
        }
        guard window.occlusionState.contains(.visible) else {
            return XCTFail("RAIL sample window never became visible")
        }
        try await Task.sleep(nanoseconds:150_000_000)
        let width = shared ? 2048 : 1920, height = shared ? 1100 : 1080
        var pixels = [UInt8](repeating:0,count:width*height*4)
        func show(_ marker: UInt32) async throws {
            let before = canvas.presentedFrames
            pixels.withUnsafeMutableBufferPointer { data in
                let offset = (shared ? 65*width+66 : 64*width+64)*4
                XCTAssertTrue(hb_marker_write(data.baseAddress!+offset,data.count-offset,width*4,marker))
                if !shared { canvas.receiveSurface(data.baseAddress!,width:width,height:height) }
            }
            if shared {
                let region = CGRect(x:66,y:65,width:128,height:32)
                publish(s,pixels:pixels,width:width,height:height,rect:region)
                source.damage(region)
            }
            canvas.updateLayer()
            CATransaction.flush()
            let limit = Date().addingTimeInterval(1)
            while canvas.presentedFrames == before && Date()<limit { try await Task.sleep(nanoseconds:10_000_000) }
            XCTAssertGreaterThan(canvas.presentedFrames,before)
            XCTAssertTrue(canvas.hasPresentedNativeContent)
            try await Task.sleep(nanoseconds:30_000_000)
        }
        try await show(.max)
        try await show(1)
        try await Task.sleep(nanoseconds:1_050_000_000)
        try await show(121)
        try await show(121)
        try await show(123)
        let report = sample.report
        XCTAssertEqual(report.firstMarker,121)
        XCTAssertEqual(report.macResources.count,1)
        XCTAssertGreaterThan(try XCTUnwrap(report.macResources.first).residentBytes,0)
        XCTAssertEqual(report.lastMarker,123)
        XCTAssertEqual(report.pacing.lostFrames,1)
        XCTAssertEqual(report.pacing.measured,2)
        XCTAssertGreaterThanOrEqual(report.duplicates,1)
        XCTAssertEqual(report.unreadable,0)
        if shared {
            canvas.state = try state(["width":1920,"height":1080,"client_width":1920,"client_height":1080,
                                      "visibility":[[256,0,1920,1080]]])
            try await show(124)
            XCTAssertEqual(sample.report.lastMarker,123)
            XCTAssertEqual(sample.report.pacing.measured,2)
            XCTAssertGreaterThan(sample.report.unreadable,0)
        }
    }
    private enum FixtureError: Error { case invalidState }
    func testDecodeDeadlineOnlyAppliesToInFlightPictures() {
        var watchdog = AgentDecodeWatchdog()
        XCTAssertNil(watchdog.expiredStart(at:60))
        XCTAssertTrue(watchdog.begin(at:61))
        XCTAssertTrue(watchdog.begin(at:61.2))
        XCTAssertFalse(watchdog.begin(at:61.4))
        XCTAssertNil(watchdog.expiredStart(at:61.999))
        XCTAssertEqual(watchdog.expiredStart(at:62),61)
        watchdog.finish()
        XCTAssertNil(watchdog.expiredStart(at:62.1))
        XCTAssertEqual(watchdog.expiredStart(at:62.3),61.2)
        watchdog.finish()
        XCTAssertNil(watchdog.expiredStart(at:120))
    }

    @MainActor func testPairedPicturePreservesNativeCanvasAndLatestSurface() async throws {
        try await checkRecovery(stall:false)
    }
    func testFirstKeyframeDeadlineEndsOnSubmissionEvenWhenWindowIsHidden() {
        var missing = AgentPresentationWatchdog()
        missing.requestKeyframe(at:10)
        XCTAssertNil(missing.expiredStart(at:14.99,visible:false))
        XCTAssertEqual(missing.expiredStart(at:15,visible:false),10)

        var hidden = AgentPresentationWatchdog()
        hidden.requestKeyframe(at:10)
        hidden.submit(42,at:14.9)
        XCTAssertNil(hidden.expiredStart(at:15,visible:false))
        XCTAssertNil(hidden.expiredStart(at:60,visible:false))
        XCTAssertNil(hidden.expiredStart(at:61,visible:true))
        XCTAssertNil(hidden.expiredStart(at:61.9,visible:true))
        hidden.present(42,at:61.95)
        XCTAssertNil(hidden.expiredStart(at:100,visible:true))
    }

    func testPresentationDeadlineRequiresVisiblePendingFramesAndForwardProgress() {
        var monitor = AgentPresentationWatchdog()
        monitor.submit(1,at:1)
        monitor.submit(2,at:1.9)
        XCTAssertEqual(monitor.expiredStart(at:2,visible:true),1)
        monitor.present(1,at:2.1)
        monitor.present(1,at:3)
        XCTAssertNil(monitor.expiredStart(at:3,visible:true))
        XCTAssertEqual(monitor.expiredStart(at:3.2,visible:true),2.1)
        XCTAssertNil(monitor.expiredStart(at:4,visible:false))
        XCTAssertNil(monitor.expiredStart(at:60,visible:true))
        XCTAssertEqual(monitor.expiredStart(at:61,visible:true),60)
        monitor.present(2,at:62)
        XCTAssertNil(monitor.expiredStart(at:120,visible:true))
    }
    @MainActor func testStalledPresentationRestoresNativeCanvasWithinTwoSeconds() async throws {
        try await checkRecovery(stall:true,presentation:true)
    }
    @MainActor func testHiddenRemoteAppPresentsPendingAgentFramesAfterFiveSeconds() async throws {
        try await checkRecovery(stall:false,hidden:true)
    }
    @MainActor func testStalledDecoderRestoresNativeCanvasWithinTwoSeconds() async throws {
        try await checkRecovery(stall:true)
    }
    @MainActor func testRebindingBeforeFirstPresentationDiscardsOldCallbacksAndPendingImage() async throws {
        try await checkRecovery(stall:false,rebind:true)
    }
    @MainActor func testAutomaticBindingRestoresNativeOnUnverifiedDowngrade() async throws {
        try await checkRecovery(stall:false,downgrade:true)
    }
    @MainActor func testAutomaticBindingPreservesEncoderReasonAfterClosingPanel() async throws {
        try await checkRecovery(stall:false,downgrade:true,reportedReason:.throughput)
    }
    @MainActor func testPictureStreamEndingBeforeReceiveRestoresNative() async throws {
        try await checkRecovery(stall:false,streamEnded:true)
    }
    @MainActor func testStreamEndingWhileHiddenPresentsLatestNativeOnRestore() async throws {
        try await checkRecovery(stall:false,streamEnded:true,hidden:true)
    }
    @MainActor func testIdleHeartbeatTimeoutRestoresLatestNativeFrame() async throws {
        try await checkRecovery(stall:false,interruption:.heartbeat)
    }
    @MainActor func testOutOfRangePictureReportsVideoInterruption() async throws {
        try await checkRecovery(stall:false,interruption:.outOfRange)
    }
    @MainActor func testResizeRestoresNativeUntilMatchingTrialPasses() async throws {
        try await checkRecovery(stall:false,interruption:.resize)
    }
    @MainActor func testIdleWindowIdentityChangeRestoresLatestNativeFrame() async throws {
        try await checkRecovery(stall:false,interruption:.identity)
    }
    private enum Interruption { case heartbeat, outOfRange, resize, identity }
    @MainActor private func checkRecovery(stall: Bool, rebind: Bool = false, downgrade: Bool = false, streamEnded: Bool = false, presentation: Bool = false, hidden: Bool = false, reportedReason: AgentCapability.Fallback? = nil, interruption: Interruption? = nil) async throws {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_H264_FIXTURE"] else {
            throw XCTSkip("Requires the encoder fixture")
        }
        let file = try FileHandle(forReadingFrom:URL(fileURLWithPath:path))
        defer { try? file.close() }
        var decoder = try AgentRawDecoder { try file.read(upToCount:$0) ?? Data() }
        XCTAssertNotNil(try decoder.next(verify:true))
        let image = try XCTUnwrap(decoder.image)
        let s = session()
        defer { s.free_() }
        let source = try XCTUnwrap(RemoteAppFramebuffer(session:s))
        let canvas = try XCTUnwrap(RemoteAppCanvasView(source:source,state:try state()))
        let rectFrame = NSRect(x:100,y:100,width:320,height:240)
        let window = hidden ? RemoteAppWindow(frame:rectFrame) :
            NSWindow(contentRect:rectFrame,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        let screen = try XCTUnwrap(NSScreen.screens.first {
            guard let id = $0.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(id.uint32Value) != 0
        } ?? NSScreen.main)
        window.setFrameOrigin(NSPoint(x:screen.visibleFrame.midX-160,y:screen.visibleFrame.midY-120))
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        NSApp.activate(ignoringOtherApps:true)
        window.level = .floating
        window.orderFrontRegardless()
        window.displayIfNeeded()
        CATransaction.flush()
        try await Task.sleep(nanoseconds:150_000_000)
        // XCTest runs the main queue without the application's event loop.
        let visibilityDeadline = Date().addingTimeInterval(1)
        while !window.occlusionState.contains(.visible), Date() < visibilityDeadline {
            if let event = NSApp.nextEvent(matching:.any,until:Date().addingTimeInterval(0.01),
                                           inMode:.default,dequeue:true) {
                NSApp.sendEvent(event)
            }
        }
        defer { window.close() }
        let frame = window.frame
        let responder = window.firstResponder
        var pixels = [UInt8](repeating:0,count:48)
        pixels.withUnsafeBytes { canvas.receiveSurface($0.baseAddress!,width:4,height:3) }
        var seen = false
        var presented = [UInt64]()
        let layer = try XCTUnwrap(canvas.imageLayer as? CAMetalLayer)
        let nativeCount = layer.maximumDrawableCount
        if hidden && streamEnded { layer.framebufferOnly = false }
        XCTAssertEqual(nativeCount,3)
        if hidden && !streamEnded {
            window.orderOut(nil)
            CATransaction.flush()
            XCTAssertFalse(window.isVisible)
        }
        if rebind {
            XCTAssertTrue(canvas.displayAgent(image,serial:90,first:true) { _,_ in
                XCTFail("Revoked binding delivered a presentation")
            })
            XCTAssertTrue(canvas.displayAgent(image,serial:91,first:false) { _,_ in })
            canvas.restoreNative()
        }
        XCTAssertTrue(canvas.displayAgent(image,serial:1,first:true) { serial,time in
            if time > 0, presented.last != serial { presented.append(serial) }
            if serial == (stall || rebind ? 1 : 3) && time > 0 { seen = true }
        })
        XCTAssertEqual(layer.maximumDrawableCount,2)
        if !stall && !rebind {
            // No main-loop turn before the last update, then the source goes idle.
            for serial in UInt64(2)...3 {
                XCTAssertNotNil(try decoder.next(verify:true))
                let next = try XCTUnwrap(decoder.image)
                XCTAssertTrue(canvas.displayAgent(next,serial:serial,first:false) { _,_ in })
            }
        }
        if hidden && !streamEnded {
            try await Task.sleep(nanoseconds:5_200_000_000)
            XCTAssertFalse(window.isVisible)
            XCTAssertTrue(presented.isEmpty)
            window.orderFrontRegardless()
        }
        let deadline = Date().addingTimeInterval(2)
        while !seen && Date() < deadline {
            if hidden, let event = NSApp.nextEvent(matching:.any,until:Date().addingTimeInterval(0.01),
                                                   inMode:.default,dequeue:true) {
                NSApp.sendEvent(event)
            }
            CATransaction.flush()
            try await Task.sleep(nanoseconds:10_000_000)
        }
        if !seen { XCTFail("visibility=\(window.occlusionState.rawValue) bounds=\(canvas.bounds) layer=\(String(describing:canvas.imageLayer?.frame)) \(canvas.presentationDiagnostics)") }
        if rebind { try await Task.sleep(nanoseconds:100_000_000) }
        var display = PairedFrameSample.Display()
        display.observe(window:canvas.window)
        let screenID = try XCTUnwrap(screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber)
        XCTAssertEqual(display.ids,[screenID.uint32Value])
        XCTAssertEqual(display.minimumMaxHz,screen.maximumFramesPerSecond)
        XCTAssertFalse(display.hidden || display.clipped)
        print("Agent display evidence \(String(decoding:try JSONEncoder().encode(display),as:UTF8.self))")
        XCTAssertEqual(presented,stall || rebind ? [1] : [1,3])
        var firstRestoredPixel: (Double,[UInt8])?
        if hidden && streamEnded {
            window.orderOut(nil)
            CATransaction.flush()
            XCTAssertFalse(window.isVisible)
            canvas.inspectDrawable = { command,texture in
                guard let buffer=texture.device.makeBuffer(length:256,options:.storageModeShared),
                      let blit=command.makeBlitCommandEncoder() else { return { _ in XCTFail("Missing pixel readback") } }
                blit.copy(from:texture,sourceSlice:0,sourceLevel:0,
                          sourceOrigin:MTLOrigin(x:texture.width/2,y:texture.height/2,z:0),
                          sourceSize:MTLSize(width:1,height:1,depth:1),to:buffer,destinationOffset:0,
                          destinationBytesPerRow:256,destinationBytesPerImage:256)
                blit.endEncoding()
                return { time in
                    if time > 0 && firstRestoredPixel == nil {
                        firstRestoredPixel = (time,Array(UnsafeRawBufferPointer(start:buffer.contents(),count:4)))
                    }
                }
            }
        }
        pixels = [UInt8](repeating:255,count:48)
        pixels.withUnsafeBytes { canvas.receiveSurface($0.baseAddress!,width:4,height:3) }
        var identityChangedAt: Double?
        if stall {
            s.pairPanel = AgentPairPanel(s,host:"",rail:true)
            s.pairPanel?.simulateStalledDecode(on:canvas,presentation:presentation)
        } else if let interruption {
            let panel = AgentPairPanel(s,host:"",rail:true)
            s.pairPanel = panel
            panel.simulateAutomaticBinding(on:canvas)
            switch interruption {
            case .identity:
                identityChangedAt = CACurrentMediaTime()
                panel.simulateIdentityChange()
            case .heartbeat: panel.simulateMissingHeartbeat()
            case .outOfRange: panel.simulateOutOfRangePicture()
            case .resize:
                let small = AgentCapability.Size(width:640,height:360)
                let large = AgentCapability.Size(width:1920,height:1080)
                func result(_ size: AgentCapability.Size,_ pass: UInt8) throws -> AgentCapability {
                    try XCTUnwrap(AgentCapability(Data([3,1,120,pass])+Data(repeating:1,count:12),size:size))
                }
                panel.observeSize(small)
                let original = try XCTUnwrap(s.agentFallback)
                panel.updateCapability(try result(small,1))
                XCTAssertTrue(panel.qualified)
                panel.observeSize(large)
                XCTAssertTrue(s.agentFallback === original)
                panel.updateCapability(try result(small,1))
                panel.updateCapability(try result(large,0))
                XCTAssertTrue(panel.bound && panel.awaitingResizeTrial && !panel.qualified)
                panel.updateCapability(try result(large,1))
                XCTAssertTrue(panel.bound && !panel.awaitingResizeTrial && panel.qualified)
                XCTAssertTrue(s.pairPanel === panel)
            }
        } else if streamEnded {
            let panel = AgentPairPanel(s,host:"",rail:true)
            s.pairPanel = panel
            panel.simulateAutomaticBinding(on:canvas)
            panel.simulatePictureEnd(received:true)
            XCTAssertTrue(panel.bound)
            XCTAssertNil(s.agentFallback)
            panel.simulatePictureEnd(received:false)
            XCTAssertFalse(panel.bound)
            XCTAssertNil(s.pairPanel)
            XCTAssertEqual(s.agentFallback?.reason,L("视频流中断"))
        } else if downgrade {
            let panel = AgentPairPanel(s,host:"",rail:true)
            s.pairPanel = panel
            func report(_ tier: UInt8,_ measured: UInt8) throws -> AgentCapability {
                try XCTUnwrap(AgentCapability(Data([3,1,tier,measured])+Data(repeating:1,count:12)))
            }
            panel.updateCapability(try report(60,1))
            panel.simulateAutomaticBinding(on:canvas)
            panel.updateCapability(try report(60,0))
            XCTAssertTrue(panel.qualified && panel.bound)
            let detail = reportedReason.map { Data([3,1,30,$0.rawValue << 1])+Data(repeating:1,count:12) } ?? Data()
            panel.updateCapability(try report(30,0),extensionReply:detail)
            XCTAssertFalse(panel.qualified || panel.bound)
            XCTAssertNil(s.pairPanel)
            XCTAssertEqual(s.agentFallback?.reason,reportedReason?.label ?? L("等待编码能力验证"))
        } else {
            s.agentFallback = AgentFallback("fixture",canvas:canvas)
        }
        if hidden && streamEnded {
            CATransaction.flush()
            try await Task.sleep(nanoseconds:300_000_000)
            XCTAssertNil(s.agentFallback?.presentedAt)
            window.orderFrontRegardless()
        }
        let limit = Date().addingTimeInterval(2)
        while s.agentFallback?.milliseconds == nil && Date() < limit {
            if hidden && streamEnded, let event = NSApp.nextEvent(matching:.any,until:Date().addingTimeInterval(0.01),
                                                                 inMode:.default,dequeue:true) {
                NSApp.sendEvent(event)
            }
            CATransaction.flush()
            try await Task.sleep(nanoseconds:10_000_000)
        }
        let elapsed = try XCTUnwrap(s.agentFallback?.milliseconds)
        if hidden && streamEnded {
            let pixel = try XCTUnwrap(firstRestoredPixel)
            XCTAssertEqual(pixel.0,s.agentFallback?.presentedAt)
            XCTAssertEqual(pixel.1,[255,255,255,255])
        }
        if let identityChangedAt {
            let recovery = (try XCTUnwrap(s.agentFallback?.presentedAt) - identityChangedAt)*1000
            XCTAssertEqual(s.agentFallback?.reason,L("窗口身份变化"))
            XCTAssertNil(s.pairPanel)
            XCTAssertGreaterThanOrEqual(recovery,elapsed)
            XCTAssertLessThan(recovery,2000)
            print("Agent identity change to native presentation ms=\(recovery)")
        } else if let interruption, interruption != .resize {
            XCTAssertEqual(s.agentFallback?.reason,interruption == .heartbeat ? L("Agent 心跳超时") : L("视频流中断"))
            if interruption == .heartbeat { XCTAssertGreaterThanOrEqual(elapsed,1000) }
            XCTAssertNil(s.pairPanel)
        }
        if stall {
            XCTAssertGreaterThanOrEqual(elapsed,1000)
            XCTAssertEqual(s.agentFallback?.reason,presentation ? L("画面呈现失败") : L("视频解码失败"))
            XCTAssertNil(s.pairPanel)
        }
        XCTAssertLessThan(elapsed,2000)
        if interruption == .resize { s.pairPanel?.close() }
        XCTAssertEqual(layer.maximumDrawableCount,nativeCount)
        print("Agent native presentation recovery ms=\(elapsed)")
        XCTAssertTrue(window.contentView === canvas)
        XCTAssertTrue(window.firstResponder === responder)
        XCTAssertTrue(source.session === s)
        XCTAssertEqual(window.frame,frame)
        let texture = try XCTUnwrap(canvas.surface)
        let rect = CGRect(x:0,y:0,width:4,height:3)
        let latest = try XCTUnwrap(source.renderer.image([.image(texture,rect)],background:.init(0),size:rect.size))
        XCTAssertEqual(try rgba(latest),pixels)
    }
    private func state(_ changes: [String: Any] = [:], id: UInt32 = 10) throws -> RemoteAppWindowState {
        var json: [String: Any] = ["id":10,"owner":0,"style":0,"extended_style":0,"show":5,"title":"Editor",
            "x":2,"y":1,"width":4,"height":3,"client_x":2,"client_y":1,"client_width":4,"client_height":3,
            "client_delta_x":0,"client_delta_y":0,"visible_x":2,"visible_y":1,
            "rects_known":false,"visibility_known":true,"client_offset_known":true,"rects":[],"visibility":[[0,0,4,3]]]
        json.merge(changes) { _, new in new }
        guard let value = RemoteAppWindowState.decode(try JSONSerialization.data(withJSONObject:json),id:id) else { throw FixtureError.invalidState }
        return value
    }
    func testVisibilityUsesItsOwnOriginAndClipsShapeAndFramebuffer() throws {
        let s = try state(["client_x":4,"client_y":4,"client_delta_x":2,"client_delta_y":3,
                           "visible_x":3,"visible_y":2,"rects_known":true,"rects":[[0,0,3,2]]])
        XCTAssertEqual(s.paintRegions(framebuffer:CGSize(width:8,height:6)),[CGRect(x:1,y:1,width:2,height:1)])
        let negative = try state(["x":-1,"y":-1,"client_x":-1,"client_y":-1,"visible_x":-1,"visible_y":-1])
        XCTAssertEqual(negative.paintRegions(framebuffer:CGSize(width:2,height:2)),[CGRect(x:1,y:1,width:2,height:2)])
    }
    func testUnknownEmptyAndHiddenRegionsNeverExposeDesktopPixels() throws {
        for changes: [String: Any] in [["visibility_known":false], ["visibility":[]], ["rects_known":true], ["show":0], ["show":2]] {
            XCTAssertTrue(try state(changes).paintRegions(framebuffer:CGSize(width:8,height:6)).isEmpty)
        }
        XCTAssertNil(RemoteAppWindowState.decode(Data("{}".utf8),id:10))
        XCTAssertThrowsError(try state(["visibility":[[4,0,1,3]]]))
        XCTAssertThrowsError(try state(["title":"bad\nname"]))
        XCTAssertThrowsError(try state(id:11))
        XCTAssertThrowsError(try state(["width":32769]))
    }
    func testOwnerGenerationKeepsFullPrecisionAndWindowActivationFlagsRemainDistinct() throws {
        let large = try state(["owner":20,"owner_generation":"9007199254740993"])
        XCTAssertEqual(large.ownerInstanceGeneration,9_007_199_254_740_993)
        XCTAssertTrue(large.isEnabled); XCTAssertTrue(large.permitsActivation)
        XCTAssertEqual(try state().ownerInstanceGeneration,0)
        let disabled = try state(["style":0x08000000]); XCTAssertFalse(disabled.isEnabled); XCTAssertFalse(disabled.permitsActivation)
        let tooltip = try state(["extended_style":0x08000000]); XCTAssertTrue(tooltip.isEnabled); XCTAssertFalse(tooltip.permitsActivation)
        for value in ["-1","01","18446744073709551616"] { XCTAssertThrowsError(try state(["owner_generation":value])) }
        XCTAssertThrowsError(try state(["owner_generation":9007199254740993]))
    }
    func testOmittedClientOriginUsesWindowGeometryUntilAnExplicitOffsetArrives() throws {
        let missing = try state(["client_offset_known":false,"client_x":0,"client_y":0])
        XCTAssertEqual(missing.paintRegions(framebuffer:CGSize(width:8,height:6)),[CGRect(x:0,y:0,width:4,height:3)])
        // An explicit zero must remain zero instead of taking the fallback.
        let zero = try state(["client_offset_known":true,"client_x":0,"client_y":0])
        XCTAssertEqual(zero.paintRegions(framebuffer:CGSize(width:8,height:6)),[CGRect(x:2,y:1,width:2,height:2)])
    }
    private func session() -> RdSession {
        var opts = hb_rd_opts(); opts.proto = HB_RD_VNC; opts.port = 1
        return "127.0.0.1".withCString { opts.host = $0; return RdSession(opts:&opts) }
    }
    private func publish(_ s: RdSession, pixels: [UInt8], width: Int, height: Int, rect: CGRect? = nil) {
        let d = rect ?? CGRect(x:0,y:0,width:width,height:height)
        XCTAssertTrue(pixels.withUnsafeBufferPointer {
            hb_test_rd_update(s.rd,$0.baseAddress,Int32(width),Int32(height),Int32(d.minX),Int32(d.minY),Int32(d.width),Int32(d.height))
        })
    }
    private func rgba(_ image: CGImage) throws -> [UInt8] {
        var result = [UInt8](repeating:0,count:image.width*image.height*4)
        try result.withUnsafeMutableBytes { bytes in
            let ctx = try XCTUnwrap(CGContext(data:bytes.baseAddress,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,
                                              space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        }
        return result
    }
    func testSharedAtlasUploadsOnceAndTwoWindowsCropWithoutNeighborBleed() throws {
        let s = session(); defer { s.free_() }
        guard let source = RemoteAppFramebuffer(session:s) else { throw XCTSkip("Metal unavailable") }
        let second = try XCTUnwrap(TerminalMetalRenderer())
        // BGRX: red / green / blue / white, with X=0 in every pixel.
        var pixels: [UInt8] = [0,0,255,0, 0,255,0,0, 255,0,0,0, 255,255,255,0]
        publish(s,pixels:pixels,width:4,height:1)
        for _ in 0..<32 { source.damage(nil) }
        XCTAssertEqual(source.uploads,0)
        let atlas = try XCTUnwrap(source.prepare())
        XCTAssertTrue(source.prepare() === atlas); XCTAssertEqual(source.uploads,1); XCTAssertEqual(source.copiedBytes,16)
        let size = CGSize(width:12,height:8), rect = CGRect(origin:.zero,size:size)
        let first = try rgba(XCTUnwrap(source.renderer.image([.imageRegion(atlas,rect,source:CGRect(x:1,y:0,width:1,height:1))],background:Theme.RGBA(0,0),size:size)))
        XCTAssertEqual(first,Array(repeating:[UInt8](arrayLiteral:0,255,0,255),count:96).flatMap { $0 })
        let blue = try rgba(XCTUnwrap(second.image([.imageRegion(atlas,rect,source:CGRect(x:2,y:0,width:1,height:1))],background:Theme.RGBA(0,0),size:size)))
        XCTAssertEqual(blue,Array(repeating:[UInt8](arrayLiteral:0,0,255,255),count:96).flatMap { $0 })
        pixels[4] = 42; pixels[5] = 84; pixels[6] = 126
        let dirty = CGRect(x:1,y:0,width:1,height:1)
        publish(s,pixels:pixels,width:4,height:1,rect:dirty); source.damage(dirty)
        XCTAssertTrue(source.prepare() === atlas)
        let updated = try rgba(XCTUnwrap(second.image([.imageRegion(atlas,rect,source:dirty)],background:Theme.RGBA(0,0),size:size)))
        XCTAssertEqual(Array(updated.prefix(4)),[126,84,42,255]); XCTAssertEqual(source.copiedBytes,20)
        XCTAssertEqual(Array(first.prefix(4)),[0,255,0,255])
        source.detach(); XCTAssertNil(source.prepare())
    }
    func testResizeCreatesANewAtlasAndFirstCopyIsAlwaysFull() throws {
        let s = session(); defer { s.free_() }
        guard let source = RemoteAppFramebuffer(session:s) else { throw XCTSkip("Metal unavailable") }
        publish(s,pixels:Array(repeating:64,count:16),width:2,height:2)
        let first = try XCTUnwrap(source.prepare())
        _ = source.renderer.image([.image(first,CGRect(x:0,y:0,width:2,height:2))],background:Theme.RGBA(0),size:CGSize(width:2,height:2))
        publish(s,pixels:Array(repeating:128,count:32),width:4,height:2,rect:CGRect(x:1,y:0,width:1,height:1))
        source.damage(CGRect(x:1,y:0,width:1,height:1))
        let next = try XCTUnwrap(source.prepare()); XCTAssertFalse(first === next)
        let image = try rgba(XCTUnwrap(source.renderer.image([.image(next,CGRect(x:0,y:0,width:4,height:2))],background:Theme.RGBA(0),size:CGSize(width:4,height:2))))
        XCTAssertEqual(Array(image.prefix(4)),[0,0,0,255]); XCTAssertEqual(Array(image[4..<8]),[128,128,128,255])
        XCTAssertEqual(source.copiedBytes,48)
    }
    func testWindowInputUsesAbsoluteFramebufferPixelsAndRejectsMaskedAreas() throws {
        _ = NSApplication.shared
        let s = session(); defer { s.free_() }
        guard let source = RemoteAppFramebuffer(session:s) else { throw XCTSkip("Metal unavailable") }
        publish(s,pixels:Array(repeating:0,count:8*6*4),width:8,height:6)
        _ = try XCTUnwrap(source.prepare())
        let snapshot = try state(["rects_known":true,"rects":[[1,1,4,3]]])
        let canvas = try XCTUnwrap(RemoteAppCanvasView(source:source,state:snapshot))
        canvas.setFrameSize(CGSize(width:80,height:60))
        XCTAssertNil(canvas.fbPoint(CGPoint(x:0,y:0)))
        let point = try XCTUnwrap(canvas.fbPoint(CGPoint(x:40,y:30)))
        XCTAssertEqual(point.0,4); XCTAssertEqual(point.1,2)
        XCTAssertNil(canvas.fbPoint(CGPoint(x:80,y:30)))
        canvas.state = try state(["visibility":[]])
        XCTAssertNil(canvas.fbPoint(CGPoint(x:40,y:30)))
    }
    func testCanvasWithoutAnyPixelsWaitsForAFrameInsteadOfRequestingDrawables() throws {
        _ = NSApplication.shared
        let s = session(); defer { s.free_() }
        guard let source = RemoteAppFramebuffer(session:s) else { throw XCTSkip("Metal unavailable") }
        let canvas = try XCTUnwrap(RemoteAppCanvasView(source:source,state:state()))
        canvas.needsDisplay = false
        canvas.updateLayer()
        XCTAssertNil(source.texture); XCTAssertFalse(source.needsRetry)
        XCTAssertFalse(canvas.needsDisplay,"Waiting for the first FRAME must not schedule another drawable pass")
    }
}
