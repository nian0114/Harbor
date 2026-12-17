import AppKit
import CHarbor
import HarborKit
import Vision
import XCTest
import CryptoKit
@testable import Harbor

extension RemoteAppCanvasView {
    var hasPresentedNativeContent: Bool {
        guard presentedFrames > 0, let texture = surface ?? source.texture else { return false }
        let size = CGSize(width:texture.width,height:texture.height)
        return !state.paintRegions(framebuffer:size,independent:surface != nil).isEmpty
    }
}

final class RemoteAppLiveTests: XCTestCase {
    func testAgentSessionIdentity() throws {
        XCTAssertEqual(AgentPairPanel.fingerprint(Data(0..<32)),
                       "00010203 04050607 08090A0B 0C0D0E0F 10111213 14151617 18191A1B 1C1D1E1F")
        let first = try XCTUnwrap(AgentSessionIdentity())
        let second = try XCTUnwrap(AgentSessionIdentity())
        XCTAssertNotEqual(first.fingerprint, second.fingerprint)
        var cert: SecCertificate?
        var key: SecKey?
        XCTAssertEqual(SecIdentityCopyCertificate(first.identity, &cert), errSecSuccess)
        XCTAssertEqual(SecIdentityCopyPrivateKey(first.identity, &key), errSecSuccess)
        let leaf = try XCTUnwrap(cert)
        XCTAssertEqual(Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data)), first.fingerprint)
        let algorithm = SecKeyAlgorithm.rsaSignatureMessagePSSSHA256
        let signature = try XCTUnwrap(SecKeyCreateSignature(try XCTUnwrap(key), algorithm,
                                                           second.fingerprint as CFData, nil))
        XCTAssertTrue(SecKeyVerifySignature(try XCTUnwrap(SecCertificateCopyKey(leaf)), algorithm,
                                             second.fingerprint as CFData, signature, nil))
    }

    func testTimingKeepsFirstEventAndExcludesPeerStrings() throws {
        var timing = DesktopConnectionTiming(start:10)
        var event = hb_rd_event()
        event.text = strdup("sensitive")
        event.text2 = strdup("technical detail")
        defer { free(event.text); free(event.text2) }
        event.type = HB_RD_EV_STAGE
        event.code = Int32(HB_RD_STAGE_HANDSHAKE.rawValue)
        timing.receive(event,at:10.01)
        event.type = HB_RD_EV_RAIL
        event.code = Int32(HB_RD_RAIL_WINDOW_FRAME.rawValue)
        timing.receive(event,at:10.15)
        timing.receive(event,at:10.25)
        event.type = HB_RD_EV_ERROR
        event.code = Int32(HB_RD_ERR_TIMEOUT.rawValue)
        timing.receive(event,at:11)
        event.code = Int32(HB_RD_ERR_DISCONNECTED.rawValue)
        timing.receive(event,at:12)
        XCTAssertEqual(timing.elapsedMS,["handshake":10,"windowFrame":150,"error":1000])
        XCTAssertEqual(timing.errorCode,Int32(HB_RD_ERR_TIMEOUT.rawValue))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(timing)) as? [String:Any])
        XCTAssertEqual(Set(json.keys),["errorCode","elapsedMS"])
    }

    private func openSession(alias:String, secret:UnsafePointer<CChar>, depth:Int32 = 32) throws -> RdSession {
        let env = ProcessInfo.processInfo.environment
        let host = try XCTUnwrap(env["HARBOR_RDP_TEST_HOST"])
        let user = try XCTUnwrap(env["HARBOR_RDP_TEST_USER"])
        let pin = try XCTUnwrap(env["HARBOR_RDP_TEST_PIN"])
        guard pin.hasPrefix("SHA256:") else { throw POSIXError(.EINVAL) }
        return host.withCString { address in user.withCString { account in pin.withCString { fingerprint in
            alias.withCString { program in
                var opts = hb_rd_opts()
                opts.proto = HB_RD_RDP; opts.host = address; opts.user = account; opts.port = 3389
                opts.cert_fp = fingerprint; opts.noninteractive = true; opts.connect_timeout_s = 12
                opts.width = 1600; opts.height = 1000; opts.color_depth = depth; opts.quality = HB_RD_Q_HIGH
                opts.clipboard = HB_RD_CLIP_NONE; opts.remote_app_local_move = !alias.isEmpty; opts.remote_app = alias.isEmpty ? nil : program
                opts.remote_app_avc420 = !alias.isEmpty && env["HARBOR_RAIL_AVC420"] == "1"
                opts.password = secret
                return RdSession(opts:&opts)
            }
        } } }
    }

    func testDesktopNegotiation() throws {
        guard ProcessInfo.processInfo.environment["HARBOR_RDP_MATRIX"] == "1" else {
            throw XCTSkip("Requires a Windows desktop fixture")
        }
        let password = try XCTUnwrap(getpass("Test password: "))
        defer { memset(password,0,strlen(password)) }
        for depth:Int32 in [32,16,24] {
            let desktop = try openSession(alias:"",secret:UnsafePointer(password),depth:depth)
            defer { desktop.onEvent=nil; desktop.stopSource(); desktop.close(); desktop.free_() }
            _ = try XCTUnwrap(desktop.rd)
            var actual:Int32 = 0, connections = 0, frames = 0
            desktop.onEvent = { e in
                if e.type == HB_RD_EV_CONNECTED { connections += 1 }
                if e.type == HB_RD_EV_COLOR_DEPTH { actual=e.code }
                if e.type == HB_RD_EV_FRAME { frames += 1 }
                if e.type == HB_RD_EV_ERROR { XCTFail("RDP error \(e.code)") }
            }
            for (w,h) in [(1600,1000),(1280,800),(1440,900)] {
                let start=frames
                if start>0 { desktop.requestSize(w,h) }
                let until=Date(timeIntervalSinceNow:16)
                var seen=false
                while Date()<until && !desktop.exited {
                    RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
                    if frames>start,let buffer=desktop.lockFb() {
                        seen=buffer.w==w && buffer.h==h
                        desktop.unlockFb()
                        if seen { break }
                    }
                }
                print("MATRIX depth=\(depth) actual=\(actual) size=\(w)x\(h) frames=\(frames) matched=\(seen)")
                XCTAssertTrue(seen)
                XCTAssertEqual(connections,1)
                XCTAssertTrue(actual==depth || actual==32)
            }
        }
    }

    func testDesktopClipboardMatrix() throws {
        guard ProcessInfo.processInfo.environment["HARBOR_RDP_CLIP_MATRIX"] == "1" else {
            throw XCTSkip("Requires an isolated Windows desktop with an available Run dialog")
        }
        let password = try XCTUnwrap(getpass("Test password: "))
        defer { memset(password,0,strlen(password)) }
        let desktop = try openSession(alias:"",secret:UnsafePointer(password))
        defer { desktop.onEvent=nil; desktop.stopSource(); desktop.close(); desktop.free_() }
        _ = try XCTUnwrap(desktop.rd)
        var expected="", received=false, frames=0
        desktop.onEvent = { event in
            if event.type == HB_RD_EV_FRAME { frames += 1 }
            if event.type == HB_RD_EV_CLIPBOARD,let text=event.text,String(cString:text)==expected { received=true }
            if event.type == HB_RD_EV_ERROR { XCTFail("Desktop disconnected") }
        }
        func wait(_ seconds:Double) { RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds)) }
        func tap(_ key:UInt32,_ modifier:UInt32=0) {
            if modifier>0 { desktop.key(0,modifier,true) }
            desktop.key(0,key,true); desktop.key(0,key,false)
            if modifier>0 { desktop.key(0,modifier,false) }
            wait(0.2)
        }
        func type(_ value:String) {
            for c in value.unicodeScalars { desktop.key(c.value,0,true); desktop.key(c.value,0,false) }
            wait(0.3)
        }
        wait(6)
        guard frames>0 else { return XCTFail("No desktop frame") }
        tap(27,133) // Win+R
        wait(1)
        defer { tap(9) }
        for policy in RemoteDesktopSettings.Clipboard.allCases {
            let marker="hb"+String(Int.random(in:100000...999999))
            desktop.setClipboard(policy)
            wait(0.5)
            tap(38,37) // Ctrl+A
            type(marker)
            tap(38,37)
            expected=marker; received=false
            tap(54,37) // Ctrl+C
            wait(0.8)
            let inbound=received
            XCTAssertEqual(inbound,policy.receives)
            let sent=marker+"42"
            desktop.clipboard(sent)
            wait(0.6)
            tap(38,37)
            tap(55,37) // Ctrl+V
            type("7")
            desktop.setClipboard(.both)
            wait(0.5)
            expected=(policy.sends ? sent : marker)+"7"; received=false
            tap(38,37); tap(54,37)
            wait(0.8)
            print("MATRIX clip=\(policy.rawValue) inbound=\(inbound) outboundMatchesPolicy=\(received)")
            XCTAssertTrue(received)
        }
    }

    func testDesktopAudioSwitch() throws {
        guard ProcessInfo.processInfo.environment["HARBOR_RDP_AUDIO_MATRIX"]=="1" else {
            throw XCTSkip("Requires an isolated desktop with Windows system sounds")
        }
        let password = try XCTUnwrap(getpass("Test password: "))
        defer { memset(password,0,strlen(password)) }
        let desktop = try openSession(alias:"",secret:UnsafePointer(password))
        defer { desktop.stopSource(); desktop.close(); desktop.free_() }
        let handle=try XCTUnwrap(desktop.rd)
        func wait(_ s:Double) { RunLoop.main.run(until:Date(timeIntervalSinceNow:s)) }
        wait(6)
        var ack="", command="", verified=false
        desktop.setClipboard(.both)
        desktop.onEvent = { e in
            if e.type==HB_RD_EV_CLIPBOARD, let text=e.text {
                let value=String(cString:text)
                if value.hasPrefix("hbTone") { ack=value.trimmingCharacters(in:.whitespacesAndNewlines) }
                verified=value==command
            }
        }
        _ = try XCTUnwrap(desktop.lockFb())
        desktop.unlockFb()
        for enabled in [true,false,true] {
            ack=""
            desktop.setAudio(enabled)
            wait(0.5)
            let before=hb_rd_audio_bytes(handle)
            desktop.key(0,133,true); desktop.key(0,27,true)
            desktop.key(0,27,false); desktop.key(0,133,false)
            wait(1)
            let token="hbTone"+String(Int.random(in:10000...99999))
            let play = #"powershell.exe -NoProfile -Command "Set-Clipboard -Value hbToneStart; Start-Sleep -Milliseconds 500; [System.Media.SystemSounds]::Asterisk.Play(); Start-Sleep -Seconds 2; Set-Clipboard -Value \#(token)""#
            command=play
            verified=false
            desktop.clipboard(play)
            wait(0.5)
            desktop.key(0,37,true); desktop.key(0,55,true)
            desktop.key(0,55,false); desktop.key(0,37,false)
            wait(0.5)
            for key:UInt32 in [38,54] {
                desktop.key(0,37,true); desktop.key(0,key,true)
                desktop.key(0,key,false); desktop.key(0,37,false)
                wait(0.35)
            }
            guard verified else { return XCTFail("Run field did not match") }
            desktop.key(0,36,true); desktop.key(0,36,false)
            let end=Date(timeIntervalSinceNow:8)
            while ack != token && Date()<end { wait(0.1) }
            guard ack==token else {return XCTFail(ack=="hbToneStart" ? "Playback started" : "No matching playback acknowledgement")}
            wait(1)
            let delta=hb_rd_audio_bytes(handle)-before
            print("MATRIX audio=\(enabled) bytes=\(delta)")
            XCTAssertEqual(delta>0,enabled)
            XCTAssertFalse(desktop.exited)
        }
    }

    private struct Attempt: Encodable {
        let timing: DesktopConnectionTiming
        let presentedMS: Int?
        let outcome: String

        init(_ timing:DesktopConnectionTiming, presentedMS:Int?) {
            self.timing = timing
            self.presentedMS = presentedMS
            let stages = timing.elapsedMS
            if let code = timing.errorCode { outcome = "connectionError\(code)" }
            else if stages["unavailable"] != nil { outcome = "unavailable" }
            else if stages["execFailed"] != nil { outcome = "execFailed" }
            else if stages["exit"] != nil { outcome = "earlyExit" }
            else if stages["connected"] == nil { outcome = "connectionTimeout" }
            else if stages["started"] == nil { outcome = "launchTimeout" }
            else if presentedMS == nil { outcome = "presentationTimeout" }
            else { outcome = "presented" }
        }

        var mustStop: Bool {
            guard let code = timing.errorCode else { return false }
            return [HB_RD_ERR_AUTH, HB_RD_ERR_CERT_REJECTED, HB_RD_ERR_CANCELLED].contains {
                Int32($0.rawValue) == code
            }
        }
    }

    func testAttemptNeedsLaunchAndPresentation() {
        var timing = DesktopConnectionTiming(start:0)
        var event = hb_rd_event()
        XCTAssertEqual(Attempt(timing,presentedMS:nil).outcome,"connectionTimeout")
        event.type = HB_RD_EV_CONNECTED
        timing.receive(event,at:1)
        XCTAssertEqual(Attempt(timing,presentedMS:1001).outcome,"launchTimeout")
        event.type = HB_RD_EV_RAIL
        event.code = Int32(HB_RD_RAIL_APP_STARTED.rawValue)
        timing.receive(event,at:2)
        XCTAssertEqual(Attempt(timing,presentedMS:nil).outcome,"presentationTimeout")
        XCTAssertEqual(Attempt(timing,presentedMS:2200).outcome,"presented")
        event.code = Int32(HB_RD_RAIL_EXEC_FAILED.rawValue)
        timing.receive(event,at:3)
        XCTAssertEqual(Attempt(timing,presentedMS:2200).outcome,"execFailed")
        for error in [HB_RD_ERR_AUTH, HB_RD_ERR_CERT_REJECTED, HB_RD_ERR_CANCELLED] {
            var failed = timing
            event.type = HB_RD_EV_ERROR
            event.code = Int32(error.rawValue)
            failed.receive(event,at:4)
            XCTAssertTrue(Attempt(failed,presentedMS:nil).mustStop)
        }
    }

    private func connectCalculator(secret:UnsafePointer<CChar>, screen:NSScreen) throws -> Attempt {
        let clock = ProcessInfo.processInfo
        let start = clock.systemUptime
        let session = try openSession(alias:"||Harbor.Calculator",secret:secret)
        defer { session.onEvent = nil; session.stopSource(); session.close(); session.free_() }
        _ = try XCTUnwrap(session.rd)
        let windows = try XCTUnwrap(RemoteAppWindows(session:session,
            origin:CGPoint(x:screen.visibleFrame.minX,y:screen.visibleFrame.maxY),pixelsPerPoint:2))
        defer { windows.invalidate() }
        session.onEvent = { windows.receive($0) }
        var presentedMS:Int?
        while clock.systemUptime - start < 30 {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02))
            let visible = windows.entries.values.contains { entry in
                entry.window.isVisible && entry.state.permitsActivation &&
                entry.canvas.hasPresentedNativeContent && ["Calculator","\u{8ba1}\u{7b97}\u{5668}"].contains {
                    entry.state.title.localizedCaseInsensitiveContains($0)
                }
            }
            if !visible { presentedMS = nil }
            else if presentedMS == nil {
                presentedMS = Int((clock.systemUptime - start) * 1000)
            }
            let stages = session.timing.elapsedMS
            if session.exited || session.timing.errorCode != nil || stages["execFailed"] != nil ||
                stages["unavailable"] != nil ||
                (presentedMS != nil && stages["connected"] != nil && stages["started"] != nil) { break }
        }
        return Attempt(session.timing,presentedMS:presentedMS)
    }

    func testThirtyCalculatorConnections() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["HARBOR_RAIL_LIVE"] == "1", env["HARBOR_RAIL_RELIABILITY"] == "1" else {
            throw XCTSkip("Requires an isolated Windows RemoteApp reliability fixture")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let secret = try XCTUnwrap(getpass("Test password: "))
        defer { memset(secret,0,strlen(secret)) }
        guard secret.pointee != 0 else { return XCTFail("Missing test password") }
        var counts = [String:Int]()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for index in 1...30 {
            let attempt = try autoreleasepool { try connectCalculator(secret:UnsafePointer(secret),screen:screen) }
            counts[attempt.outcome,default:0] += 1
            print("RAIL attempt \(index) \(String(decoding:try encoder.encode(attempt),as:UTF8.self))")
            if attempt.mustStop { break }
        }
        print("RAIL outcomes \(String(decoding:try encoder.encode(counts),as:UTF8.self))")
        XCTAssertEqual(counts["presented"],30)
    }

    func testPublishedWindowsPresent() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["HARBOR_RAIL_LIVE"] == "1" else { throw XCTSkip("Requires the live Windows Helper fixture") }
        _ = NSApplication.shared
        let nativeFocus = env["HARBOR_RAIL_NATIVE_FOCUS"] == "1"
        if nativeFocus && !CGPreflightPostEventAccess() { throw XCTSkip("Requires macOS event posting permission") }
        if nativeFocus { NSApp.finishLaunching() }
        let displayKey = NSDeviceDescriptionKey("NSScreenNumber")
        let benchmark = env["HARBOR_RAIL_BENCHMARK"] == "1"
        if benchmark && (!nativeFocus || env["HARBOR_RAIL_INPUT"] != "1") {
            return XCTFail("Live benchmark requires native focus and input")
        }
        let screen = try XCTUnwrap(benchmark ? NSScreen.screens.first {
            guard let id = $0.deviceDescription[displayKey] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(id.uint32Value) != 0
        } : NSScreen.screens.max { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond })
        let displayID = try XCTUnwrap(screen.deviceDescription[displayKey] as? NSNumber)
        let reuse = env["HARBOR_RAIL_REUSE"] == "1"
        let aliases = reuse ? ["||Harbor.Calculator","||Harbor.Paint","||Harbor.Notepad"] :
            ["||Harbor.Paint","||Harbor.Calculator","||Harbor.Notepad"]
        let session = try { () throws -> RdSession in
            let secret = try XCTUnwrap(getpass("Test password: "))
            defer { memset(secret,0,strlen(secret)) }
            return try openSession(alias:aliases[0],secret:UnsafePointer(secret))
        }()
        defer { session.onEvent = nil; session.stopSource(); session.close(); session.free_() }
        defer {
            if let bytes = try? JSONEncoder().encode(session.timing) {
                print("RAIL timing \(String(decoding:bytes,as:UTF8.self))")
            }
            if let rd = session.rd {
                let requested = env["HARBOR_RAIL_AVC420"] == "1"
                print("RAIL avc420Requested=\(requested) decoded=\(hb_rd_h264_frames(rd)) hardware=\(hb_rd_h264_hardware(rd))")
            }
        }
        let windows = try XCTUnwrap(RemoteAppWindows(session:session,
            origin:CGPoint(x:screen.visibleFrame.minX,y:screen.visibleFrame.maxY),pixelsPerPoint:2))
        defer { windows.invalidate() }
        var accepted = Set<UInt64>(), failures = 0
        var inputWindow: UInt32?
        var inputFrame: CGImage?
        var inputFrames = 0
        var surfaceUpdates: UInt64 = 0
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
                surfaceUpdates += event.total
            }
            if event.type == HB_RD_EV_ERROR {
                print("RAIL connection error code=\(event.code)")
                failures += 1
            }
            if event.type == HB_RD_EV_RAIL {
                if event.code == Int32(HB_RD_RAIL_APP_STARTED.rawValue) { accepted.insert(event.id) }
                if event.code == Int32(HB_RD_RAIL_EXEC_FAILED.rawValue) {
                    print("RAIL execute failure")
                    failures += 1
                }
            }
        }
        var activations = 0
        var pointerEvents = 0
        windows.onControl = { id,generation,control in
            let queued = session.remoteWindow(id,generation:generation,control:control)
            if control == .activate(true), queued { activations += 1 }
            return queued
        }
        windows.onInput = {
            switch $0 {
            case .pointer(let x,let y,let mask): pointerEvents += 1; session.pointer(x,y,mask)
            case .key(let symbol,let code,let down): session.key(symbol,code,down)
            case .releaseAll: session.releasePointer()
            case .wheel(let x,let y,let mask,let count):
                for _ in 0..<count { session.pointer(x,y,mask); session.pointer(x,y,mask & ~0x78) }
            }
        }
        func waitFor(_ seconds: Double, _ condition: @escaping () -> Bool) -> Bool {
            let end = ProcessInfo.processInfo.systemUptime + seconds
            if nativeFocus && !condition() && failures == 0 && !session.exited {
                let timer = Timer(timeInterval:0.03,repeats:true) { _ in
                    if condition() || failures != 0 || session.exited || ProcessInfo.processInfo.systemUptime >= end {
                        NSApp.stop(nil)
                        if let event = NSEvent.otherEvent(with:.applicationDefined,location:.zero,
                            modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:0,
                            context:nil,subtype:0,data1:0,data2:0) { NSApp.postEvent(event,atStart:false) }
                    }
                }
                RunLoop.main.add(timer,forMode:.common)
                NSApp.run()
                timer.invalidate()
            } else if !nativeFocus {
                while !condition() && failures == 0 && !session.exited && ProcessInfo.processInfo.systemUptime < end {
                    RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03))
                }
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
            windows.entries.values.filter { $0.window.isVisible && $0.canvas.hasPresentedNativeContent &&
                $0.window.screen?.deviceDescription[displayKey] as? NSNumber == displayID && $0.state.permitsActivation }
        }
        func match(_ names: [String]) -> RemoteAppWindows.Entry? {
            presented().filter { entry in names.contains { entry.state.title.localizedCaseInsensitiveContains($0) } }
                .max { $0.generation < $1.generation }
        }
        var calculatorWindow:RemoteAppWindows.Entry?
        if env["HARBOR_RAIL_MIGRATE"]=="1" { _=waitFor(3,{false}) }
        if nativeFocus {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps:true)
            guard waitFor(3,{ NSApp.isActive }) else { return XCTFail("The test application did not activate") }
            for (index,names) in titles.enumerated() {
                let candidate = windows.entries.values.filter { entry in entry.state.isShown &&
                    names.contains { entry.state.title.localizedCaseInsensitiveContains($0) } &&
                    windows.relations.focusTarget(for:entry.state.id) == entry.state.id
                }.max { $0.generation < $1.generation }
                let entry = try XCTUnwrap(candidate,"Missing native application \(index)")
                if index == 1 { calculatorWindow=entry }
                windows.focus(entry.state.id,generation:entry.generation)
                guard waitFor(10,{ NSApp.keyWindow === entry.window && entry.window.isKeyWindow && windows.active == entry.state.id &&
                    entry.canvas.hasPresentedNativeContent }) else {
                    print("RAIL initial app=\(index) id=\(entry.state.id) key=\(NSApp.keyWindow === entry.window) peer=\(windows.active) surface=\(entry.canvas.surface != nil) presents=\(entry.canvas.presentedFrames) remote=\(entry.canvas.state.frame) native=\(entry.window.frame) shown=\(entry.window.isVisible)")
                    print("RAIL rendering=\(entry.canvas.presentationDiagnostics) occlusion=\(entry.window.occlusionState.rawValue) activeSpace=\(entry.window.isOnActiveSpace) hidden=\(NSApp.isHidden)")
                    return XCTFail("Native application \(index) did not present after activation")
                }
            }
        }
        let ok = waitFor(10,{ titles.allSatisfy { match($0) != nil } })
        print("RAIL receipts=\(accepted.count) visible=\(windows.relations.visible.count) presented=\(presented().count) screenHz=\(screen.maximumFramesPerSecond)")
        guard ok else { return XCTFail("Missing application indices \(titles.indices.filter { match(titles[$0]) == nil })") }
        if env["HARBOR_RAIL_MIGRATE"] == "1" {
            let entry = try XCTUnwrap(calculatorWindow ?? match(titles[1]))
            let id = entry.state.id, panel = entry.window
            let original = panel.frame
            let screens=NSScreen.screens
            XCTAssertGreaterThan(Set(screens.map(\.backingScaleFactor)).count,1)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps:true)
            let dock=try XCTUnwrap(windows.dockEntries(host:"").first { $0.window === panel })
            _ = waitFor(0.5,{false})
            NSApp.activate(ignoringOtherApps:true)
            try XCTUnwrap(dock.focusRemote)()
            guard waitFor(5,{ panel.isKeyWindow && windows.active==id }) else {return XCTFail("Calculator activation key=\(panel.isKeyWindow) app=\(NSApp.isActive) peer=\(windows.active) id=\(id)")}
            XCTAssertEqual(windows.activateFromProxy(),id)
            if env["HARBOR_RAIL_PROXY"]=="1" {
                final class Receiver:NSObject,NSApplicationDelegate {
                    var receive:((URL)->Void)?
                    func application(_ application:NSApplication,open urls:[URL]) { urls.forEach { receive?($0) } }
                }
                let fm=FileManager.default
                let root=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try fm.createDirectory(at:root,withIntermediateDirectories:true)
                defer {try? fm.removeItem(at:root)}
                let favorites=RemoteAppFavorites(dataDir:root,hostID:UUID().uuidString)
                let alias="||Harbor.Calculator"
                try favorites.update(alias,add:true)
                let url=try RemoteAppShortcut.install(alias,favorites:favorites,applications:root,harbor:Bundle.main.bundleURL)
                let bundle=try XCTUnwrap(Bundle(url:url)?.bundleIdentifier)
                let receiver=Receiver(),old=NSApp.delegate
                defer {NSApp.delegate=old}
                NSApp.delegate=receiver
                var hits=0
                receiver.receive={ url in
                    guard let (host,request)=try? RemoteAppShortcut.resolve(url,dataDir:root),
                          host==favorites.hostID,request.program==alias else {return}
                    hits+=1
                    NSApp.activate(ignoringOtherApps:true)
                    dock.focusRemote?()
                }
                var proxy:NSRunningApplication?
                defer { proxy?.terminate() }
                for n in 1...2 {
                    if n>1 {
                        let other=try XCTUnwrap(match(titles[0]))
                        windows.focus(other.state.id,generation:other.generation)
                        XCTAssertTrue(waitFor(5,{other.window.isKeyWindow && windows.active==other.state.id}))
                    }
                    var opened:NSRunningApplication?
                    NSWorkspace.shared.openApplication(at:url,configuration:.init()) { app,_ in opened=app }
                    guard waitFor(8,{opened != nil && hits>=n && panel.isKeyWindow && windows.active==id}) else {
                        return XCTFail("Proxy did not activate calculator opens=\(hits) active=\(windows.active==id) key=\(panel.isKeyWindow)")
                    }
                    if let proxy { XCTAssertEqual(proxy.processIdentifier,opened?.processIdentifier) }
                    proxy=opened
                }
                RemoteAppShortcut.stopProxy(String(bundle.dropFirst("app.harbor.remote.".count)))
                XCTAssertTrue(waitFor(5,{proxy?.isTerminated==true}))
                XCTAssertTrue(windows.entries[id]?.window === panel)
                print("LIVE proxy dispatches=\(hits)")
            }
            for screen in screens {
                let pos=CGPoint(x:screen.visibleFrame.midX-panel.frame.width/2,y:screen.visibleFrame.midY-panel.frame.height/2)
                panel.setFrameOrigin(pos)
                let before=entry.canvas.presentedFrames
                entry.canvas.needsDisplay=true
                _=waitFor(1,{false})
                print("LIVE expected=\(screen.localizedName) actual=\(panel.screen?.localizedName ?? "-") frame=\(panel.frame) peer=\(entry.canvas.state.frame) key=\(panel.isKeyWindow) active=\(windows.active==id) front=\(NSApp.isActive)")
                XCTAssertTrue(NSApp.isActive)
                XCTAssertEqual(windows.active,id)
                XCTAssertEqual(panel.frame.origin.x,pos.x,accuracy:1)
                XCTAssertEqual(panel.frame.origin.y,pos.y,accuracy:1)
                XCTAssertEqual(panel.frame.size,original.size)
                XCTAssertEqual(panel.screen,screen)
                XCTAssertTrue(panel.isKeyWindow)
                XCTAssertTrue(windows.entries[id]?.window === panel)
                XCTAssertGreaterThan(entry.canvas.presentedFrames,before)
                XCTAssertEqual(entry.canvas.imageLayer?.contentsScale,screen.backingScaleFactor)
            }
            panel.setFrameOrigin(original.origin)
            _=waitFor(1,{false})
        }
        if env["HARBOR_RAIL_INPUT"] == "1" {
            let calculator = try XCTUnwrap(match(titles[1]))
            inputWindow = calculator.state.id
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps:true)
            if nativeFocus {
                guard waitFor(3,{ NSApp.isActive }) else { return XCTFail("The test application did not activate") }
            }
            XCTAssertEqual(windows.focus(calculator.state.id,generation:calculator.generation),calculator.state.id)
            // The hosted XCTest process may not receive foreground activation.
            // Exercise the production delegate callback before canvas input.
            if !nativeFocus { calculator.window.onActivate?(true) }
            guard waitFor(5,{ windows.active == calculator.state.id &&
                (!nativeFocus || (NSApp.isActive && NSApp.keyWindow === calculator.window && calculator.window.isKeyWindow &&
                    calculator.window.firstResponder === calculator.canvas)) }) else {
                print("RAIL activation queued=\(activations) nativeKey=\(calculator.window.isKeyWindow) appActive=\(NSApp.isActive) peerActive=\(windows.active) expected=\(calculator.state.id)")
                print("RAIL native key id=\(windows.entries.first { $0.value.window === NSApp.keyWindow }?.key ?? 0) canKey=\(calculator.window.canBecomeKey) visible=\(calculator.window.isVisible) current=\(windows.entries[calculator.state.id]?.window === calculator.window)")
                return XCTFail("Missing remote calculator activation")
            }
            print("RAIL native focus=\(nativeFocus) appActive=\(NSApp.isActive) key=\(calculator.window.isKeyWindow) activationRequests=\(activations)")
            func key(_ code: UInt16, _ text: String) throws {
                for type in [NSEvent.EventType.keyDown,.keyUp] {
                    let event = try XCTUnwrap(NSEvent.keyEvent(with:type,location:.zero,modifierFlags:[],
                        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:calculator.window.windowNumber,
                        context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code))
                    if nativeFocus {
                        let posted = try XCTUnwrap(CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:type == .keyDown))
                        posted.flags = []
                        posted.postToPid(getpid())
                    }
                    else if type == .keyDown { calculator.canvas.keyDown(with:event) }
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
            let originalCursor = nativeFocus ? CGEvent(source:nil)?.location : nil
            defer { if let originalCursor { CGWarpMouseCursorPosition(originalCursor) } }
            if nativeFocus {
                let screenPoint = calculator.window.convertPoint(toScreen:point)
                let desktopTop = try XCTUnwrap(NSScreen.screens.first).frame.maxY
                XCTAssertEqual(CGWarpMouseCursorPosition(CGPoint(x:screenPoint.x,y:desktopTop-screenPoint.y)),.success)
                guard waitFor(2,{ !calculator.window.ignoresMouseEvents }) else {
                    return XCTFail("Calculator remains outside the native pointer route")
                }
                let point = CGPoint(x:screenPoint.x,y:desktopTop-screenPoint.y)
                let listed = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
                let top = listed.first {
                    guard ($0[kCGWindowLayer as String] as? Int) == 0,
                          let bounds = $0[kCGWindowBounds as String] as? [String:Any],
                          let rect = CGRect(dictionaryRepresentation:bounds as CFDictionary) else { return false }
                    return rect.contains(point)
                }
                guard top?[kCGWindowNumber as String] as? Int == calculator.window.windowNumber else {
                    print("RAIL native hit window=\(top?[kCGWindowNumber as String] ?? "none") expected=\(calculator.window.windowNumber)")
                    return XCTFail("Calculator is occluded at the target click")
                }
            }
            let clickedFrame = inputFrames
            let previousPointers = pointerEvents
            var targetMouseEvents = 0
            let mouseMonitor = nativeFocus ? NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseUp]) { event in
                if event.window === calculator.window { targetMouseEvents += 1 }
                return event
            } : nil
            defer { if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) } }
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:calculator.window.windowNumber,
                    context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0))
                if nativeFocus {
                    let screenPoint = calculator.window.convertPoint(toScreen:point)
                    let desktopTop = try XCTUnwrap(NSScreen.screens.first).frame.maxY
                    let posted = try XCTUnwrap(CGEvent(mouseEventSource:nil,
                        mouseType:type == .leftMouseDown ? .leftMouseDown : .leftMouseUp,
                        mouseCursorPosition:CGPoint(x:screenPoint.x,y:desktopTop-screenPoint.y),mouseButton:.left))
                    posted.flags = []
                    posted.post(tap:.cghidEventTap)
                }
                else if type == .leftMouseDown { calculator.canvas.mouseDown(with:event) }
                else { calculator.canvas.mouseUp(with:event) }
            }
            guard waitFor(8,{ inputFrames > clickedFrame && displayPixels() == cleared })
            else {
                print("RAIL pointer delivered=\(pointerEvents-previousPointers) ignore=\(calculator.window.ignoresMouseEvents) active=\(windows.active) expected=\(calculator.state.id)")
                return XCTFail("Remote calculator did not return to its cleared display after canvas click")
            }
            if nativeFocus {
                XCTAssertGreaterThanOrEqual(targetMouseEvents,2)
                XCTAssertGreaterThanOrEqual(pointerEvents-previousPointers,2)
            }
            print("RAIL canvas mouse clear result=0")
            if benchmark {
                let baseline = calculator.canvas.presentationDiagnostics
                calculator.canvas.beginPacingSample(targetFPS:screen.maximumFramesPerSecond)
                let start = CACurrentMediaTime()
                let received = inputFrames, presented = calculator.canvas.presentedFrames
                let initialUpdates = surfaceUpdates
                var sent = 0
                var stopped = false
                let timer = Timer(timeInterval:1.0/120,repeats:true) { timer in
                    guard CACurrentMediaTime()-start < 5 else { timer.invalidate(); return }
                    guard NSApp.isActive, NSApp.keyWindow === calculator.window,
                          calculator.window.firstResponder === calculator.canvas,
                          windows.active == calculator.state.id, windows.entries[calculator.state.id]?.generation == calculator.generation,
                          calculator.window.occlusionState.contains(.visible),
                          calculator.window.screen?.deviceDescription[displayKey] as? NSNumber == displayID,
                          screen.frame.contains(calculator.window.frame) else {
                        stopped = true; timer.invalidate(); return
                    }
                    do {
                        if sent.isMultiple(of:2) { try key(26,"7") }
                        else { try key(53,"\u{1b}") }
                        sent += 1
                    } catch { stopped = true; timer.invalidate() }
                }
                RunLoop.main.add(timer,forMode:.common)
                let completed = waitFor(6,{ stopped || CACurrentMediaTime()-start >= 5 })
                timer.invalidate()
                guard completed, !stopped else { return XCTFail("Lost calculator benchmark target") }
                let elapsed = CACurrentMediaTime()-start
                let frames = inputFrames-received, shown = calculator.canvas.presentedFrames-presented
                let updates = surfaceUpdates-initialUpdates
                XCTAssertGreaterThanOrEqual(updates,UInt64(frames))
                print("RAIL GFX updates=\(updates) updateHz=\(Double(updates)/elapsed) mergedInCore=\(Int(updates)-frames)")
                let diagnostics = calculator.canvas.presentationDiagnostics
                let pacing = try XCTUnwrap(calculator.canvas.endPacingSample())
                XCTAssertFalse(pacing.sourceVerified)
                print(try pacing.json())
                func delta(_ name: String) -> Int {
                    (diagnostics[name] as? Int ?? 0) - (baseline[name] as? Int ?? 0)
                }
                for name in ["drawRequests","submitted","skipped","backpressure","drawableUnavailable",
                             "coalescedUpdates","deferredUploads","repeatedDraws","awaitingDraw"] {
                    print("RAIL benchmark \(name)=\(delta(name))")
                }
                XCTAssertEqual(frames,delta("submitted") - delta("repeatedDraws") +
                               delta("coalescedUpdates") + delta("awaitingDraw"))
                print("RAIL builtin=\(displayID) maxHz=\(screen.maximumFramesPerSecond) lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled) seconds=\(elapsed) keys=\(sent) received=\(frames) presented=\(shown) receiveFPS=\(Double(frames)/elapsed) callbackHz=\(Double(shown)/elapsed) presentedFPS=\(pacing.fps) sourceVerified=\(pacing.sourceVerified)")
                XCTAssertGreaterThan(sent,0)
                XCTAssertGreaterThan(frames,0)
                XCTAssertGreaterThan(shown,0)
                guard waitFor(2,{ NSApp.keyWindow === calculator.window && windows.active == calculator.state.id }) else {
                    return XCTFail("Lost target before final clear")
                }
                try key(26,"7")
                guard waitFor(5,{ displayPixels().map { $0 != cleared } == true }) else {
                    return XCTFail("Calculator did not respond before final clear")
                }
                let beforeClear = inputFrames
                try key(53,"\u{1b}")
                guard waitFor(5,{ inputFrames > beforeClear && displayPixels() == cleared }) else {
                    return XCTFail("Calculator did not clear after benchmark")
                }
            }
            inputWindow = nil; inputFrame = nil
        }
        if nativeFocus {
            let paint = try XCTUnwrap(windows.entries.values.filter { entry in
                titles[0].contains { entry.state.title.localizedCaseInsensitiveContains($0) } &&
                    windows.relations.focusTarget(for:entry.state.id) == entry.state.id
            }.max { $0.generation < $1.generation })
            windows.focus(paint.state.id,generation:paint.generation)
            guard waitFor(5,{ NSApp.keyWindow === paint.window && paint.window.isKeyWindow && windows.active == paint.state.id && match(titles[0]) != nil })
            else {
                print("RAIL paint key=\(paint.window.isKeyWindow) active=\(windows.active) expected=\(paint.state.id) surface=\(paint.canvas.surface != nil) frames=\(paint.canvas.presentedFrames) visible=\(paint.window.isVisible) sameScreen=\(paint.window.screen === screen) show=\(windows.entries[paint.state.id]?.state.show ?? 0)")
                return XCTFail("Missing focused Paint presentation")
            }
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
