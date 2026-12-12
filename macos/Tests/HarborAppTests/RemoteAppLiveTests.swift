import AppKit
import CHarbor
import HarborKit
import Vision
import XCTest
@testable import Harbor

final class RemoteAppLiveTests: XCTestCase {
    func testPublishedWindowsPresent() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["HARBOR_RAIL_LIVE"] == "1" else { throw XCTSkip("Requires the live Windows Helper fixture") }
        let host = try XCTUnwrap(env["HARBOR_RDP_TEST_HOST"])
        let user = try XCTUnwrap(env["HARBOR_RDP_TEST_USER"])
        let pin = try XCTUnwrap(env["HARBOR_RDP_TEST_PIN"])
        guard pin.hasPrefix("SHA256:") else { return XCTFail("Missing pinned certificate") }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.max { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond })
        let reuse = env["HARBOR_RAIL_REUSE"] == "1"
        let aliases = reuse ? ["||Harbor.Calculator","||Harbor.Paint","||Harbor.Notepad"] :
            ["||Harbor.Paint","||Harbor.Calculator","||Harbor.Notepad"]
        let session = try host.withCString { address in try user.withCString { account in try pin.withCString { fingerprint in
            try aliases[0].withCString { program in
                var opts = hb_rd_opts()
                opts.proto = HB_RD_RDP; opts.host = address; opts.user = account; opts.port = 3389
                opts.cert_fp = fingerprint; opts.noninteractive = true; opts.connect_timeout_s = 12
                opts.width = 1600; opts.height = 1000; opts.color_depth = 32; opts.quality = HB_RD_Q_HIGH
                opts.clipboard = HB_RD_CLIP_NONE; opts.remote_app_local_move = true; opts.remote_app = program
                let secret = try XCTUnwrap(getpass("Test password: "))
                defer { memset(secret,0,strlen(secret)) }
                opts.password = UnsafePointer(secret)
                return RdSession(opts:&opts)
            }
        } } }
        defer { session.onEvent = nil; session.stopSource(); session.close(); session.free_() }
        let windows = try XCTUnwrap(RemoteAppWindows(session:session,
            origin:CGPoint(x:screen.visibleFrame.minX,y:screen.visibleFrame.maxY),pixelsPerPoint:2))
        defer { windows.invalidate() }
        var accepted = Set<UInt64>(), failures = 0
        var inputWindow: UInt32?
        var inputFrame: CGImage?
        var inputFrames = 0
        session.onEvent = { event in
            windows.receive(event)
            if event.type == HB_RD_EV_RAIL, event.code == Int32(HB_RD_RAIL_WINDOW_FRAME.rawValue),
               event.id == inputWindow.map(UInt64.init), let bytes = event.px, event.w > 0, event.h > 0,
               let provider = CGDataProvider(data:Data(bytes:bytes,count:Int(event.w*event.h)*4) as CFData) {
                inputFrame = CGImage(width:Int(event.w),height:Int(event.h),bitsPerComponent:8,bitsPerPixel:32,
                    bytesPerRow:Int(event.w)*4,space:CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipFirst.rawValue)],
                    provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)
                inputFrames += 1
            }
            if event.type == HB_RD_EV_ERROR {
                print("RAIL connection error code=\(event.code) detail=\(event.text2.map { String(cString:$0) } ?? "unspecified")")
                failures += 1
            }
            if event.type == HB_RD_EV_RAIL {
                if event.code == Int32(HB_RD_RAIL_APP_STARTED.rawValue) { accepted.insert(event.id) }
                if event.code == Int32(HB_RD_RAIL_EXEC_FAILED.rawValue) {
                    print("RAIL execute failure=\(event.text.map { String(cString:$0) } ?? "unspecified")")
                    failures += 1
                }
            }
        }
        var activations = 0
        windows.onControl = { id,generation,control in
            let queued = session.remoteWindow(id,generation:generation,control:control)
            if control == .activate(true), queued { activations += 1 }
            return queued
        }
        windows.onInput = {
            switch $0 {
            case .pointer(let x,let y,let mask): session.pointer(x,y,mask)
            case .key(let symbol,let code,let down): session.key(symbol,code,down)
            case .releaseAll: session.releasePointer()
            case .wheel(let x,let y,let mask,let count):
                for _ in 0..<count { session.pointer(x,y,mask); session.pointer(x,y,mask & ~0x78) }
            }
        }
        func waitFor(_ seconds: Double, _ condition: () -> Bool) -> Bool {
            let end = ProcessInfo.processInfo.systemUptime + seconds
            while !condition() && failures == 0 && !session.exited && ProcessInfo.processInfo.systemUptime < end {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03))
            }
            return condition() && failures == 0 && !session.exited
        }
        let titles = [["Paint","\u{753b}\u{56fe}"],["Calculator","\u{8ba1}\u{7b97}\u{5668}"],["Notepad","\u{8bb0}\u{4e8b}\u{672c}"]]
        var request: UInt64 = 0
        for (index,alias) in aliases.enumerated() {
            if index > 0 {
                let names = titles[alias.hasSuffix(".Paint") ? 0 : alias.hasSuffix(".Calculator") ? 1 : 2]
                if reuse && windows.entries.values.contains(where:{ entry in entry.state.isShown &&
                    names.contains { entry.state.title.localizedCaseInsensitiveContains($0) } }) { continue }
                request = session.launchRemoteApp(try XCTUnwrap(RemoteAppLaunchRequest(program:alias)))
                XCTAssertNotEqual(request,0)
            }
            guard waitFor(20,{ accepted.contains(request) && session.canLaunchRemoteApp }) else {
                return XCTFail("Launch failed for \(alias)")
            }
        }
        func presented() -> [RemoteAppWindows.Entry] {
            windows.entries.values.filter { $0.window.isVisible && $0.canvas.surface != nil &&
                $0.canvas.presentedFrames > 0 && $0.window.screen === screen && $0.state.permitsActivation }
        }
        func match(_ names: [String]) -> RemoteAppWindows.Entry? {
            presented().filter { entry in names.contains { entry.state.title.localizedCaseInsensitiveContains($0) } }
                .max { $0.generation < $1.generation }
        }
        let ok = waitFor(10,{ titles.allSatisfy { match($0) != nil } })
        print("RAIL receipts=\(accepted.count) visible=\(windows.relations.visible.count) presented=\(presented().count) screenHz=\(screen.maximumFramesPerSecond)")
        guard ok else { return XCTFail("Missing application indices \(titles.indices.filter { match(titles[$0]) == nil })") }
        if env["HARBOR_RAIL_INPUT"] == "1" {
            let calculator = try XCTUnwrap(match(titles[1]))
            inputWindow = calculator.state.id
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps:true)
            XCTAssertEqual(windows.focus(calculator.state.id,generation:calculator.generation),calculator.state.id)
            // The hosted XCTest process may not receive foreground activation.
            // Exercise the production delegate callback before canvas input.
            calculator.window.onActivate?(true)
            guard waitFor(5,{ windows.active == calculator.state.id }) else {
                print("RAIL activation queued=\(activations) nativeKey=\(calculator.window.isKeyWindow) appActive=\(NSApp.isActive) peerActive=\(windows.active) expected=\(calculator.state.id)")
                return XCTFail("Missing remote calculator activation")
            }
            func key(_ code: UInt16, _ text: String) throws {
                for type in [NSEvent.EventType.keyDown,.keyUp] {
                    let event = try XCTUnwrap(NSEvent.keyEvent(with:type,location:.zero,modifierFlags:[],
                        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:calculator.window.windowNumber,
                        context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code))
                    if type == .keyDown { calculator.canvas.keyDown(with:event) }
                    else { calculator.canvas.keyUp(with:event) }
                }
            }
            func recognize() throws -> [VNRecognizedTextObservation] {
                guard let image = inputFrame else { return [] }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                request.recognitionLanguages = ["en-US"]
                request.minimumTextHeight = 0.01
                try VNImageRequestHandler(cgImage:image).perform([request])
                return request.results ?? []
            }
            func waitForNumber(_ value: String) -> Bool {
                var recognizedFrame = -1
                var found = false
                return waitFor(8) {
                    guard inputFrames != recognizedFrame else { return found }
                    recognizedFrame = inputFrames
                    found = (try? recognize().contains {
                        $0.boundingBox.midY > 0.5 && $0.topCandidates(1).first?.string == value
                    }) == true
                    return found
                }
            }
            func displayPixels() -> Data? {
                guard let image = inputFrame, image.width == 214, (316...317).contains(image.height),
                      let crop = image.cropping(to:CGRect(x:10,y:60,width:194,height:50)) else { return nil }
                var pixels = Data(count:194*50*4)
                return pixels.withUnsafeMutableBytes { bytes -> Bool in
                    guard let context = CGContext(data:bytes.baseAddress,width:194,height:50,bitsPerComponent:8,
                        bytesPerRow:194*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
                    else { return false }
                    context.draw(crop,in:CGRect(x:0,y:0,width:194,height:50))
                    return true
                } ? pixels : nil
            }
            try key(53,"\u{1b}")
            try key(53,"\u{1b}")
            guard waitFor(5,{ inputFrame != nil }) else { return XCTFail("Missing calculator image") }
            let settled = ProcessInfo.processInfo.systemUptime + 0.3
            guard waitFor(1,{ ProcessInfo.processInfo.systemUptime >= settled }) else { return XCTFail("Connection lost while clearing") }
            let cleared = try XCTUnwrap(displayPixels(),"Requires the classic 214 px Calculator fixture")
            try key(26,"7")
            try key(69,"+")
            try key(28,"8")
            try key(36,"\r")
            guard waitForNumber("15") else { return XCTFail("Remote calculator did not show keyboard result 15") }
            XCTAssertNotEqual(displayPixels(),cleared)
            print("RAIL canvas keyboard result=15")
            let image = try XCTUnwrap(inputFrame)
            // Fixed classic Calculator fixture on the Windows test host.
            // Refuse other layouts instead of clicking an unverified button.
            guard image.width == 214, (316...317).contains(image.height) else {
                return XCTFail("Unsupported calculator fixture \(image.width)x\(image.height)")
            }
            let local = NSPoint(x:106.0/214*calculator.canvas.bounds.width,
                y:162.0/317*calculator.canvas.bounds.height)
            let point = calculator.canvas.convert(local,to:nil)
            let clickedFrame = inputFrames
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:calculator.window.windowNumber,
                    context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0))
                if type == .leftMouseDown { calculator.canvas.mouseDown(with:event) }
                else { calculator.canvas.mouseUp(with:event) }
            }
            guard waitFor(8,{ inputFrames > clickedFrame && displayPixels() == cleared })
            else { return XCTFail("Remote calculator did not return to its cleared display after canvas click") }
            print("RAIL canvas mouse clear result=0")
            inputWindow = nil; inputFrame = nil
        }
        let target = try XCTUnwrap(match(titles[0]))
        let id = target.state.id
        XCTAssertTrue(windows.requestMode(id,generation:target.generation,control:.minimize))
        guard waitFor(5,{ windows.entries[id].map { [2,6,7,11].contains($0.state.show) } == true }) else {
            return XCTFail("Missing minimize acknowledgement")
        }
        let count = target.canvas.presentedFrames
        XCTAssertTrue(windows.requestMode(id,generation:target.generation,control:.restore))
        guard waitFor(5,{ target.window.isVisible && target.canvas.presentedFrames > count }) else {
            return XCTFail("Missing restored window presentation")
        }
        let duration = min(3600,max(0,Int(env["HARBOR_RAIL_HOLD_SECONDS"] ?? "") ?? 0))
        let start = ProcessInfo.processInfo.systemUptime
        for second in 0..<duration {
            guard waitFor(2,{ ProcessInfo.processInfo.systemUptime-start >= Double(second+1) }),
                  titles.allSatisfy({ match($0) != nil }) else {
                return XCTFail("Connection or application lost at second \(second+1)")
            }
        }
        print("RAIL restore confirmed, observation seconds=\(duration)")
    }
}
