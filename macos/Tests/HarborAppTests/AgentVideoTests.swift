import XCTest
import AppKit
import CHarbor
import Metal
import HarborKit
@testable import Harbor

final class AgentVideoTests: XCTestCase {
    func testVideoToolboxSwitchesRangeOnKeyframe() throws {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_H264_FIXTURE"] else {
            throw XCTSkip("Requires the encoder fixture")
        }
        let file = try FileHandle(forReadingFrom:URL(fileURLWithPath:path))
        defer { try? file.close() }
        let header = try XCTUnwrap(file.read(upToCount:64))
        XCTAssertEqual(header.count,64)
        let length = header[56..<60].reversed().reduce(0) { ($0 << 8) | Int($1) }
        let limited = try XCTUnwrap(file.read(upToCount:length))
        // The fixture SPS ends in BT.709 VUI fields. The low bit before
        // colour_description_present_flag is video_full_range_flag.
        let tail = try XCTUnwrap(limited.range(of:Data([0x9a,0x80,0x80,0x80,0x81,0,0,0,1])))
        var full = limited
        full[tail.lowerBound] |= 1
        let decoder = AgentH264()
        for (payload,expected) in [(limited,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                                   (full,kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
                                   (limited,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)] {
            let image = try decoder.decode(payload,key:true,width:1920,height:1080)
            XCTAssertEqual(CVPixelBufferGetPixelFormatType(image),expected)
            XCTAssertTrue(AgentH264.verify(image,serial:1))
        }
    }

    func testMetalBT709FullAndVideoRange() throws {
        let renderer = try XCTUnwrap(TerminalMetalRenderer())
        let rect = CGRect(x:0,y:0,width:16,height:16)
        for full in [false,true] {
            let format = full ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            for rgb in [[0,0,0],[255,255,255],[137,137,137],[253,136,70],[255,0,0],[0,255,0],[0,0,255]] {
                var result: CVPixelBuffer?
                let options: [CFString:Any] = [kCVPixelBufferMetalCompatibilityKey:true,kCVPixelBufferIOSurfacePropertiesKey:[:]]
                XCTAssertEqual(CVPixelBufferCreate(nil,16,16,format,options as CFDictionary,&result),0)
                let pixel = try XCTUnwrap(result)
                let y = 0.2126*Double(rgb[0])+0.7152*Double(rgb[1])+0.0722*Double(rgb[2])
                let luma = UInt8(clamping:Int((full ? y : 16+219*y/255).rounded()))
                let scale = full ? 0.5 : 112.0/255
                func chroma(_ value: Double) -> UInt8 { UInt8(clamping:Int((128+scale*value).rounded())) }
                let u = chroma((Double(rgb[2])-y)/0.9278)
                let v = chroma((Double(rgb[0])-y)/0.7874)
                XCTAssertEqual(CVPixelBufferLockBaseAddress(pixel,[]),0)
                memset(CVPixelBufferGetBaseAddressOfPlane(pixel,0)!,Int32(luma),16*CVPixelBufferGetBytesPerRowOfPlane(pixel,0))
                let uv = CVPixelBufferGetBaseAddressOfPlane(pixel,1)!.assumingMemoryBound(to:UInt8.self)
                for i in stride(from:0,to:8*CVPixelBufferGetBytesPerRowOfPlane(pixel,1),by:2) {
                    uv[i]=u
                    uv[i+1]=v
                }
                CVPixelBufferUnlockBaseAddress(pixel,[])
                let planes = try XCTUnwrap(renderer.planes(pixel))
                let image = try XCTUnwrap(renderer.image([.nv12(planes,rect)],background:.init(0),size:rect.size))
                let data = try XCTUnwrap(image.dataProvider?.data)
                let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
                for i in 0..<3 {
                    XCTAssertEqual(Int(bytes[2-i]),rgb[i],accuracy:2,"full=\(full) rgb=\(rgb)")
                }
            }
        }
    }

    @MainActor func testPairingPanelAcrossThemes() throws {
        var options=hb_rd_opts()
        let session=RdSession(opts:&options)
        defer { session.free_() }
        let saved=(Lang.appliedChoice,Lang.activeCode,Lang.table)
        defer { Lang.apply(saved.0.rawValue,preferredLanguages:[saved.1],enTable:saved.2) }
        let root=Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let app=try XCTUnwrap(Bundle(url:root.appendingPathComponent("Harbor.app")))
        let original=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=original; Theme.mode=mode; Theme.reapply() }
        for locale in ["zh_CN","en"] {
            Lang.apply(locale,bundle:app)
            let panel=AgentPairPanel(session,host:"",rail:true)
            defer { panel.close() }
            let window=panel.simulatePairingPanel()
            panel.show()
            let content=try XCTUnwrap(window.contentView)
            for skin in AppTheme.all {
                Theme.appThemeID=skin.id
                Theme.mode=skin.isDark ? .dark : .light
                Theme.reapply()
                window.appearance=NSAppearance(named:skin.isDark ? .darkAqua : .aqua)
                let name=skin.id+"-640x262"
                XCTAssertEqual(content.bounds.size,NSSize(width:640,height:262))
                window.displayIfNeeded()
                content.layoutSubtreeIfNeeded()
                var rects=[NSRect]()
                for view in content.subviews {
                    XCTAssertTrue(content.bounds.contains(view.frame))
                    XCTAssertFalse(rects.contains { $0.intersects(view.frame) })
                    rects.append(view.frame)
                    XCTAssertLessThanOrEqual(view.intrinsicContentSize.width,view.bounds.width,name)
                }
                try ThemeCapture.snapshot(content,name:"pairing-"+locale+"-"+name)
            }
        }
    }

    func testPairedReportRetainsEncoderChangesAndUnconfirmedHeartbeats() throws {
        var sample = try XCTUnwrap(PairedFrameSample(target:120))
        let hardware = try XCTUnwrap(AgentCapability(Data([3,1,120,1])+Data(repeating:42,count:12)))
        sample.encoding.observe(encoder:1,tier:120,capability:hardware)
        sample.encoding.observe(encoder:0,tier:0,capability:nil)
        sample.encoding.observe(encoder:2,tier:60,capability:hardware)
        sample.encoding.observe(encoder:2,tier:30,capability:nil)
        sample.encoding.observe(encoder:1,tier:120,capability:hardware)
        let report = sample.report.encoding
        XCTAssertEqual(report.hardware,2)
        XCTAssertEqual(report.software,2)
        XCTAssertEqual(report.unknown,1)
        XCTAssertEqual(report.unconfirmed,2)
        XCTAssertEqual(report.changes,2)
        XCTAssertEqual(report.downshifts,2)
        XCTAssertEqual(report.tiers,[30,60,120])
    }

    func testDisplayEvidenceRetainsTransientViolations() throws {
        var sample = try XCTUnwrap(PairedFrameSample(target:60))
        XCTAssertFalse(sample.report.displayEligible)
        func observe(_ id: UInt32? = 1, hz: Int = 120, inside: Bool = true,
                     visible: Bool = true, saving: Bool = false) {
            sample.display.observe(id:id,builtin:id == 1,maxHz:hz,contained:inside,
                                   visible:visible,powerSaving:saving)
        }
        observe()
        XCTAssertTrue(sample.report.displayEligible)
        observe(2,hz:60,inside:false)
        observe(nil,visible:false,saving:true)
        observe()
        let result = sample.report
        XCTAssertFalse(result.displayEligible)
        XCTAssertEqual(result.display.ids,[1,2])
        XCTAssertEqual(result.display.minimumMaxHz,60)
        XCTAssertTrue(result.display.external && result.display.clipped && result.display.missing)
        XCTAssertTrue(result.display.hidden && result.display.lowPower)
        XCTAssertEqual(result.display.samples,4)
    }

    func testIdleResourceSamplesDoNotCountAsPresentations() throws {
        var sample = try XCTUnwrap(PairedFrameSample(target:120))
        var link = AgentLinkStats()
        func present(_ serial: UInt64, _ time: Double) {
            sample.submit(serial,marker:UInt32(serial),hd:true,times:.init())
            sample.presented(serial,at:time,link:link,rdpBytes:100,agentBytes:200)
        }
        sample.sampleResources(at:1,rdpBytes:0,agentBytes:0)
        present(1,2)
        present(2,3)
        for time in stride(from:8,through:43,by:5) {
            sample.sampleResources(at:Double(time),rdpBytes:100,agentBytes:200)
        }
        XCTAssertEqual(sample.report.macResources.count,9)
        XCTAssertEqual(sample.report.pacing.measured,1)
        XCTAssertTrue(link.beginProbe(at:43))
        var stamp = UInt64(42_000_000_000).littleEndian
        let reply = Data([2,1,120,0,0,0,0,0])+withUnsafeBytes(of:&stamp) { Data($0) }
        XCTAssertTrue(link.accept(reply,at:43.004))
        present(3,43.01)
        present(4,43.02)
        let gap = try XCTUnwrap(sample.report.gapPresentation)
        XCTAssertEqual(gap.marker,3)
        XCTAssertEqual(gap.present,43.01)
        XCTAssertEqual(gap.offset,1.002,accuracy:0.000001)
        XCTAssertEqual(gap.uncertainty,0.002,accuracy:0.000001)
        let pacing = sample.report.pacing
        XCTAssertEqual(pacing.beforeMaxInterval,2)
        XCTAssertEqual(pacing.afterMaxInterval,3)
        XCTAssertEqual(pacing.maxIntervalMS,40010,accuracy:0.01)
        XCTAssertEqual(pacing.lostFrames,0)
        present(5,90)
        XCTAssertNil(sample.report.gapPresentation)
    }

    func testPairedSampleUsesVisibleMarkersAndIgnoresTransportSequenceGaps() throws {
        XCTAssertNil(PairedFrameSample(target:90))
        var sample = try XCTUnwrap(PairedFrameSample(target:120))
        var link = AgentLinkStats()
        XCTAssertTrue(link.beginProbe(at:10))
        var stamp = UInt64(9_000_000_000).littleEndian
        let reply = Data([2,1,60,0,0,0,0,0])+withUnsafeBytes(of:&stamp) { Data($0) }
        XCTAssertTrue(link.accept(reply,at:10.002))
        func show(_ serial: UInt64,_ marker: UInt32?,_ time: Double) {
            sample.submit(serial,marker:marker,hd:true,times:.init(tier:60,capture:time-1.021))
            sample.presented(serial,at:time,link:link)
        }
        show(1,1,10.1)
        show(2,2,11.2)
        show(4,2,11.205)
        show(5,nil,11.206)
        show(7,3,11.208)
        show(8,5,11.224)
        let result = sample.report
        XCTAssertEqual(result.pacing.targetFPS,120)
        XCTAssertEqual(result.pacing.measured,3)
        XCTAssertEqual(result.pacing.lostFrames,1)
        XCTAssertEqual(result.pacing.longIntervals,1)
        XCTAssertEqual(result.pacing.rejected,1)
        XCTAssertEqual(result.unreadable,1)
        XCTAssertEqual(result.latencyCount,3)
        XCTAssertEqual(try XCTUnwrap(result.p95MS),20,accuracy:0.001)
        XCTAssertEqual(try XCTUnwrap(result.maxClockErrorMS),1,accuracy:0.001)
        XCTAssertEqual(result.latencyVerdict,.inconclusive)
    }

    func testPairedLatencyVerdictIncludesClockUncertaintyAndMissingSamples() throws {
        var link = AgentLinkStats()
        XCTAssertTrue(link.beginProbe(at:10))
        var stamp = UInt64(9_000_000_000).littleEndian
        let reply = Data([2,1,60,0,0,0,0,0])+withUnsafeBytes(of:&stamp) { Data($0) }
        XCTAssertTrue(link.accept(reply,at:10.004))
        func report(_ delay: Double, missing: Bool = false) throws -> PairedFrameSample.Report {
            var sample = try XCTUnwrap(PairedFrameSample(target:60))
            for serial in 1...3 {
                let time = 10.5+Double(serial)
                let capture = missing && serial == 3 ? nil : time-1.002-delay/1000
                sample.submit(UInt64(serial),marker:UInt32(serial),hd:true,times:.init(capture:capture))
                sample.presented(UInt64(serial),at:time,link:link)
            }
            return sample.report
        }
        XCTAssertEqual(try report(47).latencyVerdict,.withinLimit)
        XCTAssertEqual(try report(53).latencyVerdict,.overLimit)
        XCTAssertEqual(try report(47,missing:true).latencyVerdict,.inconclusive)
        let uncertain = try report(49)
        XCTAssertEqual(uncertain.latencyVerdict,.inconclusive)
        XCTAssertEqual(try XCTUnwrap(uncertain.p95LowerMS),47,accuracy:0.001)
        XCTAssertEqual(try XCTUnwrap(uncertain.p95UpperMS),51,accuracy:0.001)
    }

    func testProbeWaitingFramesDoNotStartWarmup() throws {
        var sample = try XCTUnwrap(PairedFrameSample(target:120))
        XCTAssertNil(sample.report.p95MS)
        XCTAssertEqual(sample.report.latencyCount,0)
        for (i,time) in [1.0,31,32,32.5,33].enumerated() {
            let serial = UInt64(i+1)
            sample.submit(serial,marker:i<2 ? UInt32.max : UInt32(i-1),hd:true,times:.init())
            sample.presented(serial,at:time,link:AgentLinkStats())
        }
        let report = sample.report
        XCTAssertEqual(report.pacing.shown,3)
        XCTAssertEqual(report.pacing.measured,1)
        XCTAssertEqual(report.firstMarker,3)
        XCTAssertEqual(report.pacing.rejected,0)
    }

    func testReceiverIssuesForPairedMarkerRuns() throws {
        for (tier,duration) in [(60,60),(120,60),(120,3600)] {
            var sample = try XCTUnwrap(PairedFrameSample(target:tier))
            var link = AgentLinkStats()
            XCTAssertTrue(link.beginProbe(at:10))
            var stamp = UInt64(9_000_000_000).littleEndian
            let reply = Data([2,1,UInt8(tier),0,0,0,0,0])+withUnsafeBytes(of:&stamp) { Data($0) }
            XCTAssertTrue(link.accept(reply,at:10.004))
            let capability = try XCTUnwrap(AgentCapability(Data([3,1,UInt8(tier),1])+Data(repeating:1,count:12)))
            sample.display.observe(id:1,builtin:true,maxHz:120,contained:true,visible:true,powerSaving:false)
            sample.encoding.observe(encoder:1,tier:UInt8(tier),capability:capability)
            for frame in 0..<(duration*tier) {
                let time = 11+Double(frame)/Double(tier)
                if frame % tier == 0 {
                    XCTAssertTrue(link.beginProbe(at:time-0.004))
                    stamp = UInt64((time-1.004)*1e9).littleEndian
                    let heartbeat = Data([2,1,UInt8(tier),0,0,0,0,0])+withUnsafeBytes(of:&stamp) { Data($0) }
                    XCTAssertTrue(link.accept(heartbeat,at:time))
                }
                let serial = UInt64(frame+1)
                sample.submit(serial,marker:UInt32(serial),hd:true,times:.init(capture:time-1.032))
                sample.presented(serial,at:time,link:link,rdpBytes:serial*100,agentBytes:serial*200)
                if frame == tier*5 { XCTAssertEqual(sample.report.receiverIssues,[.duration]) }
            }
            let report = sample.report
            XCTAssertEqual(report.receiverIssues,[])
            XCTAssertEqual(report.latencyCount,(duration-1)*tier)
            XCTAssertEqual(try XCTUnwrap(report.p95MS),30,accuracy:0.001)
            XCTAssertEqual(try XCTUnwrap(report.p95UpperMS),32,accuracy:0.001)
            XCTAssertEqual(report.firstMarker,UInt32(tier+1))
            XCTAssertEqual(report.lastMarker,UInt32(duration*tier))
            XCTAssertEqual(report.macResources.count,duration/5)
            if duration == 3600 {
                var line = ""
                sample.enqueueReport { text in
                    XCTAssertFalse(Thread.isMainThread)
                    line = text
                }
                PairedFrameSample.flushReports()
                let prefix = "RemoteApp marker "
                XCTAssertTrue(line.hasPrefix(prefix))
                let data = Data(line.dropFirst(prefix.count).utf8)
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
                XCTAssertEqual(json["latencyCount"] as? Int,report.latencyCount)
                XCTAssertEqual(json["p95UpperMS"] as? Double,report.p95UpperMS)
                continue
            }
            XCTAssertEqual(sample.report.macResources.first?.rdpBytes,UInt64(tier+1)*100)
            XCTAssertEqual(sample.report.macResources.first?.agentBytes,UInt64(tier+1)*200)
            XCTAssertGreaterThan(try XCTUnwrap(sample.report.macResources.last).cpuSeconds,0)
            XCTAssertEqual(try XCTUnwrap(sample.report.firstCaptureSeconds),12-1.032,accuracy:0.000001)
            XCTAssertEqual(try XCTUnwrap(sample.report.lastCaptureSeconds),71-1/Double(tier)-1.032,accuracy:0.000001)
            var stale = sample
            let next = UInt64(60*tier+1)
            stale.submit(next,marker:UInt32(next),hd:true,times:.init(capture:78.968))
            stale.presented(next,at:80,link:link)
            XCTAssertEqual(stale.report.latencyVerdict,.inconclusive)
            XCTAssertEqual(stale.report.lastMarker,UInt32(next))
            XCTAssertEqual(stale.report.latencyCount,sample.report.latencyCount)
            sample.display.observe(id:2,builtin:false,maxHz:60,contained:true,visible:true,powerSaving:false)
            sample.encoding.observe(encoder:2,tier:30,capability:nil)
            for frame in 0...tier*5 {
                let serial = UInt64(60*tier+frame+1)
                let time = 71+Double(frame*2)/Double(tier)
                sample.submit(serial,marker:frame == 0 ? nil : UInt32(serial*2),hd:false,times:.init(capture:time-1.102))
                sample.presented(serial,at:time,link:link)
            }
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(sample.report)) as? [String:Any])
            XCTAssertEqual(json["receiverIssues"] as? [String],
                ["display","hardware","tier","resolution","marker","fps","loss","longIntervals","latency"])
        }
    }

    func testCongestedSenderRestartsAtRealIDR() throws {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_RECOVERY_FIXTURE"] else {
            throw XCTSkip("Requires the C++ picture queue fixture")
        }
        let file = try FileHandle(forReadingFrom:URL(fileURLWithPath:path))
        defer { try? file.close() }
        let decoder = AgentPictureDecoder()
        for (index,source) in [1,61,62].enumerated() {
            let header = try XCTUnwrap(file.read(upToCount:48))
            guard header.count == 48 else { return XCTFail("Incomplete header") }
            let count = header.withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(fromByteOffset:40,as:UInt32.self))) }
            let record = header + (try XCTUnwrap(file.read(upToCount:count)))
            let (picture,_) = try decoder.decode(record,serial:UInt64(index+1))
            XCTAssertEqual(AgentH264.marker(picture),UInt32(source))
        }
        XCTAssertNil(try file.read(upToCount:1))
    }
    func testDisposableSkipRequiresOptInAndPreservesDependencies() throws {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_H264_FIXTURE"] else {
            throw XCTSkip("Requires the encoder fixture")
        }
        let file = try Data(contentsOf:URL(fileURLWithPath:path))
        let firstSize = file.withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(fromByteOffset:56,as:UInt32.self))) }
        let second = 64+firstSize
        XCTAssertEqual(file[second+16],2)
        for enabled in [false,true] {
            var marker = Data(file[second..<second+48])
            marker[6] = 8
            marker.replaceSubrange(40..<48,with:Data(count:8))
            var stream = file
            stream[second+16] = 3
            stream.insert(contentsOf:marker,at:second)
            var decoder = try AgentRawDecoder { count in
                defer { stream.removeFirst(min(count,stream.count)) }
                return Data(stream.prefix(count))
            }
            decoder.allowDisposableSkip = enabled
            decoder.requestIDR = { XCTFail("The reference chain is intact") }
            XCTAssertNotNil(try decoder.next(verify:true))
            if enabled {
                // The second picture retains the original pixel marker.
                XCTAssertNotNil(try decoder.next(verify:false))
                XCTAssertEqual(decoder.serial,3)
                XCTAssertEqual(decoder.skippedPictures,1)
                XCTAssertTrue(AgentH264.verify(try XCTUnwrap(decoder.image),serial:2))
            } else {
                XCTAssertThrowsError(try decoder.next(verify:false))
            }
        }
    }

    func testBindingIgnoresPreviewCallbacksWithoutLosingFirstCanvasFrame() throws {
        var stats = AgentLinkStats()
        stats.sample(at:20)
        XCTAssertTrue(stats.beginProbe(at:20))
        var reply = Data([2,1,60,0,0,0,0,0])
        withUnsafeBytes(of:UInt64(10_010_000_000).littleEndian) { reply.append(contentsOf:$0) }
        XCTAssertTrue(stats.accept(reply,at:20.02))
        stats.decoded(serial:1,capture:10.1,size:25000)
        XCTAssertTrue(stats.presented(1,at:20.2))
        stats.decoded(serial:2,capture:10.5,size:100000)
        stats.bindPresentation(first:2,at:20.5)
        XCTAssertFalse(stats.presented(2,at:20.51))
        XCTAssertFalse(stats.presented(3,at:20.52))
        XCTAssertTrue(stats.presented(2,at:20.54,bound:true))
        XCTAssertFalse(stats.presented(2,at:20.55,bound:true))
        stats.sample(at:21)
        XCTAssertEqual(stats.mbps,1)
        XCTAssertEqual(stats.fps,0)
        XCTAssertNil(stats.p95)
        stats.sample(at:21.5)
        XCTAssertEqual(stats.fps,1)
        XCTAssertEqual(try XCTUnwrap(stats.p95),0.04,accuracy:0.000001)
    }

    func testLiveLatencyKeepsSampledClockBoundsAndExcludesExpiredSync() throws {
        var stats = AgentLinkStats()
        stats.sample(at:20)
        func heartbeat(_ sent:Double, _ error:Double) {
            XCTAssertTrue(stats.beginProbe(at:sent))
            var reply = Data([2,1,60,0,0,0,0,0])
            withUnsafeBytes(of:UInt64(((sent+error-10)*1e9).rounded()).littleEndian) { reply.append(contentsOf:$0) }
            XCTAssertTrue(stats.accept(reply,at:sent+2*error))
        }
        func frame(_ serial:UInt64, _ time:Double, _ delay:Double) {
            stats.decoded(serial:serial,capture:time-10-delay,size:100)
            stats.presented(serial,at:time)
        }
        heartbeat(20,0.010)
        for i in 1...18 { frame(UInt64(i),20.03+Double(i)*0.02,0.010) }
        frame(19,20.45,0.030)
        heartbeat(20.5,0.001)
        frame(20,20.6,0.032)
        stats.sample(at:21)
        // P95 is 30 ms. The lower bound is 20 ms and the upper is 33 ms.
        XCTAssertEqual(try XCTUnwrap(stats.p95),0.030,accuracy:0.000001)
        XCTAssertEqual(try XCTUnwrap(stats.p95Error),0.010,accuracy:0.000001)
        frame(21,27,0.035)
        stats.sample(at:28)
        XCTAssertNil(stats.p95)
        XCTAssertNil(stats.p95Error)
        XCTAssertGreaterThan(stats.fps,0)
    }

    func testClockWindowKeepsNextBestSampleWhenFastestExpires() throws {
        var link = AgentLinkStats()
        func heartbeat(_ sent:Double, _ received:Double, _ remote:UInt64, tier:UInt8 = 120) {
            var reply = Data([2,1,tier,0,0,0,0,0])
            withUnsafeBytes(of:remote.littleEndian) { reply.append(contentsOf:$0) }
            XCTAssertTrue(link.beginProbe(at:sent))
            XCTAssertTrue(link.accept(reply,at:received))
        }
        heartbeat(20,20.002,10_001_000_000)
        heartbeat(24,24.004,14_002_000_000)
        heartbeat(25,25.05,15_001_000_000,tier:60)
        XCTAssertEqual(link.tier,60)
        XCTAssertEqual(try XCTUnwrap(link.uncertainty),0.002,accuracy:1e-8)
        XCTAssertEqual(try XCTUnwrap(link.pressureOffset(at:25.06)),10,accuracy:1e-8)
        heartbeat(29.1,29.16,19_130_000_000)
        XCTAssertNil(link.pressureOffset(at:29.17))
        XCTAssertEqual(try XCTUnwrap(link.uncertainty),0.025,accuracy:1e-8)
    }

    func testPairedPressureTracksClockDriftWithoutHidingCongestion() {
        var link = AgentLinkStats(), pressure = AgentPressure()
        for second in 0...3601 {
            let remote = 10.0 + Double(second)
            let local = remote + 5000 + Double(second)*0.00005
            var reply = Data([2,1,120,0,0,0,0,0])
            withUnsafeBytes(of:UInt64(remote*1e9).littleEndian) { reply.append(contentsOf:$0) }
            XCTAssertTrue(link.beginProbe(at:local-0.001))
            XCTAssertTrue(link.accept(reply,at:local+0.001))
            let delay = second == 3600 ? 0.025 : 0.005
            for frame in 0...5 {
                let t = Double(frame)/10
                let receive = local+t+delay
                let signal = pressure.observe(.init(encode:remote+t,receive:receive),presented:receive+0.01,
                                              offset:link.pressureOffset(at:receive+0.01))
                XCTAssertEqual(signal,frame == 5 ? (second == 3600 ? 17 : 16) : nil)
            }
        }
        XCTAssertNil(link.pressureOffset(at:8620))
        XCTAssertTrue(link.beginProbe(at:8620))
        var slow = Data([2,1,120,0,0,0,0,0])
        withUnsafeBytes(of:UInt64(3620_000_000_000).littleEndian) { slow.append(contentsOf:$0) }
        XCTAssertTrue(link.accept(slow,at:8620.05))
        XCTAssertNil(link.pressureOffset(at:8620.06))
    }

    func testIdleGapStartsFreshPressureWindowWithoutLosingTransitBaseline() {
        var pressure = AgentPressure()
        func sample(_ time:Double, transit:Double, wait:Double) -> UInt8? {
            let received = time-wait
            return pressure.observe(.init(encode:received-transit, receive:received),presented:time)
        }
        XCTAssertNil(sample(1,transit:0.005,wait:0.01))
        XCTAssertNil(sample(1.1,transit:0.03,wait:0.08))
        XCTAssertNil(sample(10,transit:0.005,wait:0.01))
        XCTAssertNil(sample(10.25,transit:0.005,wait:0.01))
        XCTAssertEqual(sample(10.5,transit:0.005,wait:0.01),0x10)
        XCTAssertNil(sample(20,transit:0.03,wait:0.01))
        XCTAssertNil(sample(20.25,transit:0.03,wait:0.01))
        XCTAssertEqual(sample(20.5,transit:0.03,wait:0.01),0x11)
    }

    func testPressureKeepsPartialWindowDuringEncoderStall() {
        var pressure = AgentPressure()
        XCTAssertNil(pressure.observe(.init(capture:1,encode:1.01,receive:1.02),presented:1.10))
        XCTAssertEqual(pressure.observe(.init(capture:1.02,encode:1.7,receive:1.71),presented:1.72),0x12)
    }

    func testPressureRetainsNetworkStallAcrossPresentationGap() {
        var pressure = AgentPressure()
        XCTAssertNil(pressure.observe(.init(encode:1,receive:1.01),presented:1.02))
        XCTAssertEqual(pressure.observe(.init(encode:1.01,receive:1.65),presented:1.66),0x11)
    }

    func testDecodedPictureCoalescingKeepsLatestEvenWhileSourceIsIdle() {
        let sequence = AgentDecodedSequence()
        sequence.publish(1)
        XCTAssertFalse(sequence.superseded(1))
        sequence.publish(2)
        sequence.publish(3)
        XCTAssertTrue(sequence.superseded(1))
        XCTAssertTrue(sequence.superseded(2))
        XCTAssertFalse(sequence.superseded(3))
        sequence.publish(3)
        XCTAssertFalse(sequence.superseded(3))
    }

    func testPressureSeparatesTransitFromPresentation() {
        var pressure = AgentPressure()
        for (delay,wait,expected) in [(0.0,0.02,16),(0.02,0.02,17),(0,0.08,18),(0.02,0.08,19)] {
            for i in 0...5 {
                let sent = Double(i)/10 + Double(expected)
                let received = sent+5000+delay
                let signal = pressure.observe(.init(encode:sent,receive:received),presented:received+wait)
                XCTAssertEqual(signal,i == 5 ? UInt8(expected) : nil)
            }
        }
    }

    func testMissingH264DependenciesCoalesceRequestsAndRejectIncompleteEOF() throws {
        var wire = Data("HAV2".utf8)
        wire.append(contentsOf:[16,0,1,2,128,7,56,4,120,0,0,0])
        for id: UInt8 in [2,3,4] {
            wire.append(contentsOf:"HAV2".utf8)
            wire.append(contentsOf:[48,0,0,0,1,2,128,7,56,4,0,0,id])
            wire.append(Data(count:23))
            wire.append(contentsOf:[5,0,0,0,0,0,0,0,0,0,0,1,0x41])
        }
        var requests = 0
        var decoder = try AgentRawDecoder { count in
            defer { wire.removeFirst(min(count,wire.count)) }
            return Data(wire.prefix(count))
        }
        decoder.requestIDR = { requests += 1 }
        XCTAssertThrowsError(try decoder.next(verify:false))
        XCTAssertEqual(requests,1)
        XCTAssertEqual(decoder.serial,0)
        XCTAssertTrue(wire.isEmpty)
    }

    func testH264RejectsMissingParameterSets() {
        let decoder = AgentH264()
        let idr = Data([0,0,0,1,0x65,0x80])
        XCTAssertThrowsError(try decoder.decode(idr,key:true,width:1920,height:1080))
        XCTAssertThrowsError(try decoder.decode(idr,key:false,width:1920,height:1080))
    }

    func testPairedPictures() throws {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_H264_FIXTURE"] else {
            throw XCTSkip("Requires the encoder fixture")
        }
        let file = try FileHandle(forReadingFrom:URL(fileURLWithPath:path))
        defer { try? file.close() }
        try file.seek(toOffset:16)
        let decoder = AgentPictureDecoder()
        let sequence = AgentDecodedSequence()
        var previousFlags: UInt8 = 0
        var coalesced = 0
        for serial in UInt64(1)...30 {
            let header = try XCTUnwrap(file.read(upToCount:48))
            guard header.count == 48 else { return XCTFail("short header") }
            let size = header.withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(fromByteOffset:40,as:UInt32.self))) }
            let record = header + (try XCTUnwrap(file.read(upToCount:size)))
            if serial == 1 {
                let still = AgentPictureDecoder()
                _ = try still.decode(record,serial:1)
                var refresh = record
                refresh[6] = 5
                for index in UInt64(2)...3 {
                    let (image,_) = try still.decode(refresh,serial:index)
                    XCTAssertTrue(AgentH264.verify(image,serial:1))
                }
                var invalid = refresh
                invalid[24] ^= 1
                XCTAssertThrowsError(try still.decode(invalid,serial:4))
                let next = try XCTUnwrap(file.read(upToCount:48))
                let count = next.withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(fromByteOffset:40,as:UInt32.self))) }
                let body = try XCTUnwrap(file.read(upToCount:count))
                var stale = next
                stale.replaceSubrange(24..<32,with:repeatElement(UInt8(0),count:8))
                XCTAssertThrowsError(try still.decode(stale+body,serial:4))
                stale.replaceSubrange(24..<32,with:record[24..<32])
                XCTAssertThrowsError(try still.decode(stale+body,serial:4))
                let resumed = try still.decode(next+body,serial:4)
                XCTAssertTrue(AgentH264.verify(resumed.0,serial:2))
                try file.seek(toOffset:UInt64(16+record.count))
                XCTAssertThrowsError(try AgentPictureDecoder().decode(record,serial:2))
                XCTAssertThrowsError(try AgentPictureDecoder().decode(record.dropLast(),serial:1))
                XCTAssertThrowsError(try AgentPictureDecoder().decode(record + Data([0]),serial:1))
            }
            // Adjacent streams may finish in the opposite order from decode.
            let received = Double(serial ^ 1) / 120
            let (image,times) = try decoder.decode(record,serial:serial,received:received)
            sequence.publish(serial)
            if serial > 1 {
                let keep = sequence.shouldPresentPaired(serial-1,flags:previousFlags)
                if serial == 2 { XCTAssertTrue(keep) }
                if !keep { coalesced += 1 }
            }
            previousFlags = header[6]
            XCTAssertEqual(times.receive,received)
            XCTAssertGreaterThan(try XCTUnwrap(times.decode),received)
            XCTAssertTrue(AgentH264.verify(image,serial:serial))
        }
        XCTAssertGreaterThan(coalesced,0)
        XCTAssertTrue(sequence.shouldPresentPaired(30,flags:previousFlags))
        XCTAssertTrue(sequence.shouldPresentPaired(29,flags:5))
    }
    func testAgentHeartbeatAndPresentationMetrics() throws {
        var stats = AgentLinkStats()
        stats.sample(at:20)
        var reply = Data([2,1,60,0,0,0,0,0])
        withUnsafeBytes(of:UInt64(10_000_000_000).littleEndian) { reply.append(contentsOf:$0) }
        XCTAssertFalse(stats.accept(reply,at:20))
        XCTAssertTrue(stats.beginProbe(at:20))
        XCTAssertFalse(stats.beginProbe(at:20.5))
        XCTAssertFalse(stats.accept(reply.dropLast(),at:20.01))
        XCTAssertTrue(stats.accept(reply,at:20.02))
        XCTAssertEqual(try XCTUnwrap(stats.uncertainty),0.01,accuracy:0.00001)
        XCTAssertEqual(stats.tier,60)
        XCTAssertEqual(stats.encoder,1)
        stats.decoded(serial:1,capture:10.01,size:125000)
        stats.presented(1,at:0)
        stats.presented(1,at:20.05)
        stats.presented(1,at:20.06)
        stats.sample(at:21)
        XCTAssertEqual(stats.fps,1)
        XCTAssertEqual(stats.mbps,1)
        XCTAssertEqual(try XCTUnwrap(stats.p95),0.03,accuracy:0.00001)
        stats.sample(at:22)
        XCTAssertEqual(stats.fps,0)
        XCTAssertNil(stats.p95)
        XCTAssertFalse(stats.expired(at:22))
        XCTAssertTrue(stats.beginProbe(at:22))
        XCTAssertFalse(stats.expired(at:22.99))
        XCTAssertTrue(stats.expired(at:23))
        XCTAssertFalse(stats.accept(reply,at:23))
    }

    func testFallbackReportRequiresMatchingBaseAndSupportsLegacyReplies() throws {
        let base = Data([3,2,30,1])+Data(repeating:42,count:12)
        let report = try XCTUnwrap(AgentCapability(base))
        XCTAssertNil(report.fallback(base))
        var reply = base
        for code in UInt8(1)...4 {
            reply[3] = code << 1 | 1
            let packet = base + reply
            XCTAssertEqual(report.fallback(packet.suffix(16))?.rawValue,code)
            XCTAssertNil(AgentCapability(reply))
        }
        for index in [0,1,2,3,15] {
            var mismatch = reply
            mismatch[index] ^= 1
            XCTAssertNil(report.fallback(mismatch))
        }
        reply[3] = 255
        XCTAssertNil(report.fallback(reply))
        XCTAssertNil(report.fallback(reply.prefix(15)))
    }

    @MainActor func testUnknownEnvironmentRequiresCurrentLiveAssessment() throws {
        var options = hb_rd_opts()
        let session = RdSession(opts:&options)
        defer { session.free_() }
        let panel = AgentPairPanel(session,host:"",rail:true)
        defer { panel.close() }
        func report(_ measured: UInt8) throws -> AgentCapability {
            try XCTUnwrap(AgentCapability(Data([3,1,60,measured])+Data(repeating:0,count:12)))
        }
        panel.updateCapability(try report(1))
        XCTAssertTrue(panel.qualified)
        panel.updateCapability(try report(0))
        XCTAssertFalse(panel.qualified)
        panel.updateCapability(try report(1))
        XCTAssertTrue(panel.qualified)
    }

    @MainActor func testDelayedCacheHitCannotQualifyAReplacementTrial() throws {
        var options=hb_rd_opts()
        let session=RdSession(opts:&options)
        defer { session.free_() }
        let host=UUID().uuidString
        let cache=AgentCapability.Cache(root:Vault.shared.dataDir,host:host,rail:true)
        defer { try? FileManager.default.removeItem(at:cache.file) }
        let panel=AgentPairPanel(session,host:host,rail:true)
        defer { panel.close() }
        func report(_ tier:UInt8,_ sustained:UInt8=0) throws -> AgentCapability {
            try XCTUnwrap(AgentCapability(Data([3,1,tier,sustained])+Data(repeating:1,count:12)))
        }
        XCTAssertTrue(try cache.evaluate(report(60,1)))
        panel.updateCapability(try report(60))
        panel.updateCapability(try report(30))
        panel.updateCapability(try report(60))
        let drained=expectation(description:"All cache replies delivered")
        AgentCapability.Cache.queue.async { DispatchQueue.main.async { drained.fulfill() } }
        wait(for:[drained],timeout:3)
        XCTAssertFalse(panel.qualified)
        XCTAssertFalse(FileManager.default.fileExists(atPath:cache.file.path))
        panel.updateCapability(try report(60,1))
        XCTAssertTrue(panel.qualified)
        AgentCapability.Cache.queue.sync {}
    }

    func testCapabilityDimensionsMustMatchHeartbeatAndDecodedSize() {
        let hd = AgentCapability.Size(width:1920,height:1080)
        let reply = Data([4,1,120,1,128,7,56,4])+Data(repeating:0,count:8)
        XCTAssertTrue(hd.accepts((Data([0])+reply).suffix(16),encoder:1,tier:120))
        XCTAssertFalse(AgentCapability.Size(width:640,height:360).accepts(reply,encoder:1,tier:120))
        XCTAssertFalse(hd.accepts(reply.dropLast(),encoder:1,tier:120))
        for index in reply.indices {
            var changed = reply
            changed[index] ^= 1
            XCTAssertFalse(hd.accepts(changed,encoder:1,tier:120))
        }
        XCTAssertTrue(hd.accepts(Data([3,1,120,7])+Data(repeating:1,count:12),encoder:1,tier:120))
    }

    func testCapabilityCacheRequiresMatchingDecodedDimensions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let cache = AgentCapability.Cache(root:root,host:"host",rail:true)
        func result(_ size: AgentCapability.Size?,_ pass: UInt8) throws -> AgentCapability {
            try XCTUnwrap(AgentCapability(Data([3,1,120,pass])+Data(repeating:1,count:12),size:size))
        }
        let hd = AgentCapability.Size(width:1920,height:1080)
        XCTAssertTrue(try cache.evaluate(result(nil,1)))
        XCTAssertFalse(try cache.evaluate(result(hd,0)))
        XCTAssertTrue(try cache.evaluate(result(hd,1)))
        XCTAssertTrue(try cache.evaluate(result(hd,0)))
        XCTAssertFalse(try cache.evaluate(result(.init(width:1080,height:1920),0)))
    }

    func testCapabilityCacheMatchesEnvironmentAndSession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let cache = AgentCapability.Cache(root:root,host:"one",rail:true)
        func sample(_ environment: UInt8,_ passed: Bool,_ rate: UInt8 = 60) throws -> AgentCapability {
            try XCTUnwrap(AgentCapability(Data([3,1,rate,passed ? 1 : 0])+Data(repeating:environment,count:12)))
        }
        XCTAssertFalse(try cache.evaluate(sample(1,false)))
        XCTAssertTrue(try cache.evaluate(sample(1,true)))
        XCTAssertTrue(try cache.evaluate(sample(1,false)))
        XCTAssertFalse(try cache.evaluate(sample(1,false,30)))
        XCTAssertFalse(try cache.evaluate(sample(1,false,60)))
        XCTAssertTrue(try cache.evaluate(sample(1,true,60)))
        XCTAssertFalse(try AgentCapability.Cache(root:root,host:"two",rail:true).evaluate(sample(1,false)))
        XCTAssertFalse(try AgentCapability.Cache(root:root,host:"one",rail:false).evaluate(sample(1,false)))
        XCTAssertFalse(try cache.evaluate(sample(2,false)))
        XCTAssertFalse(try cache.evaluate(sample(1,false)))
        XCTAssertTrue(try cache.evaluate(sample(1,true)))
        let software = try XCTUnwrap(AgentCapability(Data([3,2,60,0])+Data(repeating:1,count:12)))
        XCTAssertFalse(try cache.evaluate(software))
        XCTAssertFalse(try cache.evaluate(sample(1,false)))
        XCTAssertTrue(try cache.evaluate(sample(1,true)))
        XCTAssertTrue(try cache.evaluate(sample(0,true)))
        XCTAssertFalse(try cache.evaluate(sample(1,false)))
        XCTAssertFalse(try cache.evaluate(sample(0,false)))
        XCTAssertNil(AgentCapability(Data(repeating:0,count:16)))
    }

    func testWindowIdentityEnvelope() throws {
        var header = Data("HAW1".utf8)
        header += Data([2,0,0,0, 1,0,0,0,0,0,0,0, 3,0,0,0, 4,0,0,0,
                        5,0,0,0,0,0,0,0, 8,7,6,5,4,3,2,1])
        let source = try XCTUnwrap(AgentWindowIdentity(header))
        XCTAssertEqual(source.generation,0x0102030405060708)
        XCTAssertEqual(source.session,2)
        XCTAssertEqual(source.handle,1)
        XCTAssertEqual(source.pid,3)
        XCTAssertEqual(source.thread,4)
        XCTAssertEqual(source.created,5)
        XCTAssertNil(AgentWindowIdentity(header.dropLast()))
        for i in [0,4,8,16,20,24,32] {
            var changed = header
            changed[i] += 1
            XCTAssertNotEqual(AgentWindowIdentity(changed),source)
        }
        header[16] = 0
        XCTAssertNil(AgentWindowIdentity(header))
    }

    func testH264FixtureAndMetalColor() throws {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_H264_FIXTURE"] else {
            throw XCTSkip("Generate a fixture with scripts/test-agent-encoder.py --output PATH")
        }
        let file = try FileHandle(forReadingFrom:URL(fileURLWithPath:path))
        defer { try? file.close() }
        var decoder = try AgentRawDecoder { try file.read(upToCount:$0) ?? Data() }
        let rect = try XCTUnwrap(decoder.next(verify:true))
        XCTAssertTrue(decoder.pixels.isEmpty)
        let renderer = try XCTUnwrap(TerminalMetalRenderer())
        let planes = try XCTUnwrap(renderer.planes(XCTUnwrap(decoder.image)))
        let image = try XCTUnwrap(renderer.image([.nv12(planes,rect)],background:.init(0),size:rect.size))
        let data = try XCTUnwrap(image.dataProvider?.data)
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        let offset = 540*image.bytesPerRow+64*4
        for (i,value) in [143,190,45].enumerated() {
            XCTAssertEqual(Double(bytes[offset+i]),Double(value),accuracy:8)
        }
        for _ in 1..<30 { XCTAssertNotNil(try decoder.next(verify:true)) }
    }

    func testUploadSlotsRemainExclusiveUntilCompletion() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let pool = FrameUploadPool()
        let a = try XCTUnwrap(pool.acquire(2048,device:device))
        let b = try XCTUnwrap(pool.acquire(512,device:device))
        XCTAssertFalse(a.buffer === b.buffer)
        XCTAssertNil(pool.acquire(256,device:device))
        pool.release(b.slot)
        let small = try XCTUnwrap(pool.acquire(128,device:device))
        XCTAssertTrue(small.buffer === b.buffer)
        pool.release(small.slot)
        let large = try XCTUnwrap(pool.acquire(1920*1080*4,device:device))
        XCTAssertEqual(large.slot,b.slot)
        XCTAssertFalse(large.buffer === a.buffer)
        XCTAssertGreaterThanOrEqual(large.buffer.length,1920*1080*4)
        pool.release(large.slot)
        pool.release(a.slot)
    }
    private func rawStream(_ changes: [Int:UInt8] = [:], truncate: Int = 0) throws -> AgentRawDecoder {
        var data = Data("HAV2".utf8)
        data.append(contentsOf:[16,0,0,1,128,7,56,4,120,0,0,0])
        func record(_ seq: UInt8, _ flags: UInt8, _ width: UInt8) {
            data.append(contentsOf:"HAV2".utf8)
            data.append(contentsOf:[48,0,flags,0,0,1,width,0,1,0,1,0,seq])
            data.append(Data(count:23))
            data.append(contentsOf:[8+width*4,0,0,0,0,0,0,0,0,0,0,0,width,0,1,0])
            data.append(Data(repeating:seq,count:Int(width)*4))
        }
        record(1,1,1)
        record(2,3,2)
        for (offset,value) in changes { data[offset] = value }
        data.removeLast(truncate)
        var offset = 0
        return try AgentRawDecoder { count in
            let end = min(data.count,offset+count)
            defer { offset = end }
            return data.subdata(in:offset..<end)
        }
    }

    func testRawResizeAndInvalidRecords() throws {
        var decoder = try rawStream()
        XCTAssertEqual(decoder.fps,120)
        XCTAssertEqual(try decoder.next(verify:false)?.width,1)
        XCTAssertEqual(try decoder.next(verify:false)?.width,2)
        XCTAssertEqual(decoder.pixels,Data(repeating:2,count:8))
        XCTAssertNil(try decoder.next(verify:false))
        for change: [Int:UInt8] in [[20:47],[22:0],[32:2],[56:255],[64:1],[76+6:2],[76+6:1],[76+52:1]] {
            var invalid = try rawStream(change)
            XCTAssertThrowsError(try {
                _ = try invalid.next(verify:false)
                _ = try invalid.next(verify:false)
            }())
        }
        var truncated = try rawStream(truncate:1)
        _ = try truncated.next(verify:false)
        XCTAssertThrowsError(try truncated.next(verify:false))
    }
    func testMarkerSurvivesJPEGAndRejectsCorruption() throws {
        let width = 128, height = 32, stride = width*4
        var data = [UInt8](repeating:0,count:stride*height)
        let count = data.count
        var actual: UInt32 = 0
        for id: UInt32 in [0,1,65535,65536,432000,0x12345678,.max] {
            XCTAssertTrue(hb_marker_write(&data,count,stride,id))
            XCTAssertTrue(hb_marker_read(data,count,stride,&actual))
            XCTAssertEqual(actual,id)
            let color = CGColorSpaceCreateDeviceRGB()
            let info = CGImageAlphaInfo.premultipliedLast.rawValue
            try data.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(data:buffer.baseAddress,width:width,height:height,
                    bitsPerComponent:8,bytesPerRow:stride,space:color,bitmapInfo:info))
                let image = NSBitmapImageRep(cgImage:try XCTUnwrap(context.makeImage()))
                let encoded = try XCTUnwrap(image.representation(using:.jpeg,properties:[.compressionFactor:0.65]))
                let decoded = try XCTUnwrap(NSBitmapImageRep(data:encoded)?.cgImage)
                context.clear(CGRect(x:0,y:0,width:width,height:height))
                context.draw(decoded,in:CGRect(x:0,y:0,width:width,height:height))
            }
            XCTAssertTrue(hb_marker_read(data,count,stride,&actual))
            XCTAssertEqual(actual,id)
            for y in 0..<8 { for x in 64..<72 { data[y*stride+x*4+1] ^= 255 } }
            XCTAssertFalse(hb_marker_read(data,count,stride,&actual))
        }
        XCTAssertFalse(hb_marker_read(data,count-1,stride,&actual))
        XCTAssertFalse(hb_marker_write(&data,count,0,0))
    }
    func testPacingWarmupAndLongIntervalBoundary() throws {
        var stats = FramePacingStats(targetFPS:120,sourceVerified:true)
        XCTAssertFalse(stats.record(serial:1,at:1))
        XCTAssertFalse(stats.record(serial:3,at:1.999))
        XCTAssertTrue(stats.record(serial:4,at:2))
        XCTAssertTrue(stats.record(serial:5,at:2.0125))
        XCTAssertTrue(stats.record(serial:7,at:2.03))
        let r = stats.report
        XCTAssertEqual(r.shown,5)
        XCTAssertEqual(r.measured,3)
        XCTAssertEqual(r.fps,2/0.03,accuracy:0.0001)
        XCTAssertEqual(r.longIntervalRatio,0.5)
        XCTAssertEqual(r.maxIntervalMS,17.5,accuracy:0.0001)
        XCTAssertEqual(r.lossRatio,0.25)
        XCTAssertEqual(r.sourceFrames,4)
        XCTAssertEqual(stats.report(through:9).lostFrames,3)
        XCTAssertEqual(stats.report(through:9).lossRatio,0.5)
        XCTAssertNoThrow(try JSONDecoder().decode(FramePacingStats.Report.self,from:Data(r.json().utf8)))
    }
    func testPacingRejectsStaleCallbacksAndAcceptsWrap() {
        var stats = FramePacingStats(targetFPS:60,sourceVerified:true)
        stats.record(serial:UInt64.max-1,at:1)
        stats.record(serial:UInt64.max,at:2)
        XCTAssertTrue(stats.record(serial:0,at:2.01))
        XCTAssertFalse(stats.record(serial:0,at:2.02))
        XCTAssertFalse(stats.record(serial:UInt64.max,at:2.03))
        XCTAssertFalse(stats.record(serial:1,at:2))
        XCTAssertFalse(stats.record(serial:1,at:.nan))
        XCTAssertFalse(stats.record(serial:nil,at:2.04))
        XCTAssertEqual(stats.report.rejected,5)
        XCTAssertEqual(stats.report.lostFrames,0)
    }
    func testUnmarkedCallbacksCannotProveSourceFrameLoss() {
        var stats = FramePacingStats(targetFPS:120,sourceVerified:false)
        for t in [1.0,2,2.1] { stats.record(serial:nil,at:t) }
        XCTAssertEqual(stats.report.measured,2)
        XCTAssertNil(stats.report.sourceFrames)
        XCTAssertNil(stats.report.lostFrames)
        XCTAssertNil(stats.report.lossRatio)
    }
    func testFirstFrameAndDeltaBounds() throws {
        var header = Data("HAV1".utf8)
        header.append(contentsOf:[1,0,0,0,0,0,0,0,0,0,0,0,0,5,208,2])
        XCTAssertEqual(try XCTUnwrap(AgentVideoHeader(header,expected:1)).count,1280*720*4)
        XCTAssertNil(AgentVideoHeader(header,expected:2))
        XCTAssertNil(AgentVideoHeader(header.dropLast(),expected:1))
        header[16] = 1; header[17] = 0
        XCTAssertNil(AgentVideoHeader(header,expected:1))
        header[4] = 2
        XCTAssertEqual(AgentVideoHeader(header,expected:2)?.count,720*4)
        header[14] = 1
        XCTAssertNil(AgentVideoHeader(header,expected:2))
        header[14] = 0; header[16] = 0
        XCTAssertNil(AgentVideoHeader(header,expected:2))
        header[16] = 1; header[0] = 0
        XCTAssertNil(AgentVideoHeader(header,expected:2))
    }

    func testMismatchedMarkerIsRejected() {
        var pixels = Data(count:1280*720*4)
        for bit in 0..<16 {
            let i = (360*1280+64+8*bit+4)*4
            pixels.replaceSubrange(i..<i+4,with:bit == 0 ? [0x96,0xdd,0xf6,0xff] : [0xa4,0xbd,0x38,0xff])
        }
        XCTAssertTrue(AgentVideo.matchesPattern(pixels,serial:1))
        XCTAssertFalse(AgentVideo.matchesPattern(pixels,serial:513))
        XCTAssertFalse(AgentVideo.matchesPattern(pixels.dropLast(),serial:1))
    }
}
