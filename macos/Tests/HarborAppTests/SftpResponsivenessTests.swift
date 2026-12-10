import AppKit
import CHarbor
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class SftpResponsivenessTests:XCTestCase {
    private func result(_ count:Int) throws -> UnsafeMutablePointer<hb_sftp_result> {
        let result=try XCTUnwrap(calloc(1,MemoryLayout<hb_sftp_result>.stride)).assumingMemoryBound(to:hb_sftp_result.self)
        result.pointee.req=42;result.pointee.kind=HB_SFTP_R_DONE;result.pointee.status=HB_SFTP_OK
        result.pointee.entries=try XCTUnwrap(calloc(count,MemoryLayout<hb_sftp_entry>.stride)).assumingMemoryBound(to:hb_sftp_entry.self)
        result.pointee.n=count
        for index in 0..<count {
            result.pointee.entries[index].name=strdup("entry-\(index)-fixture.log")
            result.pointee.entries[index].size=UInt64(index)
        }
        return result
    }
    private func settle(_ duration:TimeInterval=0.2) { RunLoop.main.run(until:Date(timeIntervalSinceNow:duration)) }

    func testLargeNativeResultTransfersOwnershipAndYieldsTheMainQueueBeforeDelivery() throws {
        let session=Session(shell:"/bin/cat",rows:24,cols:80,scrollback:0)
        defer { session.free_() }
        let completed=expectation(description:"owned directory decoded"), owned=try result(100000)
        var mainWorkRan=false, consumerCalls=0, ordinaryCalls=0
        var dispatchMs=0.0
        session.consumeSftpResult={ value in
            consumerCalls += 1
            let start=ProcessInfo.processInfo.systemUptime
            RemoteFs.decodeOwned(value) { copied in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertTrue(mainWorkRan,"Directory decoding must leave time for AppKit work")
                XCTAssertEqual(copied.entries.count,100000)
                XCTAssertEqual(copied.entries.last?.name,"entry-99999-fixture.log")
                XCTAssertEqual(copied.entries.last?.size,99999)
                print("SFTP_DIRECTORY_ASYNC dispatch_ms=\(dispatchMs) entries=\(copied.entries.count)")
                completed.fulfill()
            }
            dispatchMs=(ProcessInfo.processInfo.systemUptime-start)*1000
            return true
        }
        session.onEvent={ if $0.type == HB_SESS_EV_SFTP { ordinaryCalls += 1 } }
        hb_test_session_emit_sftp(session.sess,owned)
        session.drain()
        DispatchQueue.main.async { mainWorkRan=true }
        wait(for:[completed],timeout:4)
        XCTAssertEqual(consumerCalls,1);XCTAssertEqual(ordinaryCalls,0)
    }
    func testUnclaimedResultsRetainNormalEventOwnershipAndOrder() throws {
        let session=Session(shell:"/bin/cat",rows:24,cols:80,scrollback:0)
        defer { session.free_() }
        var requests:[UInt32]=[]
        session.consumeSftpResult={ _ in false }
        session.onEvent={ event in if let value=event.sftp {
            requests.append(value.pointee.req)
            XCTAssertEqual(value.pointee.n,2)
            XCTAssertEqual(String(cString:value.pointee.entries[1].name),"entry-1-fixture.log")
        } }
        for id:UInt32 in [42,43] { let value=try result(2);value.pointee.req=id;hb_test_session_emit_sftp(session.sess,value) }
        session.drain();settle()
        XCTAssertEqual(requests,[42,43])
    }
    private final class CountingFs:Fs {
        var paths:[String]=[]
        override func list(_ directory:String,_ completion:@escaping(FsRes)->Void) {
            paths.append(directory);completion(FsRes(ok:true))
        }
    }
    func testBatchCompletionsShareOneRefreshAndCannotRefreshAnotherDirectoryOrPane() {
        let browser=SftpView(),left=CountingFs(),right=CountingFs()
        defer { browser.teardown() }
        browser.panes[0].fs=left;browser.panes[1].fs=right
        browser.panes[0].browseTo("/first",nav:false);browser.panes[1].browseTo("/other",nav:false)
        settle()
        for _ in 0..<100 { browser.panes[0].refreshAfterTransfer() }
        XCTAssertEqual(left.paths,["/first"])
        settle()
        XCTAssertEqual(left.paths,["/first","/first"])
        XCTAssertEqual(right.paths,["/other"])
        browser.panes[0].refreshAfterTransfer()
        browser.panes[0].browseTo("/second",nav:false)
        settle()
        XCTAssertEqual(left.paths,["/first","/first","/second"])
    }
}
