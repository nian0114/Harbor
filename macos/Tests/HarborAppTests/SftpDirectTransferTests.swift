import Foundation
import CHarbor
import XCTest
@testable import Harbor

final class SftpDirectTransferTests: XCTestCase {
    private final class Harness {
        let a=Session(shell:"/bin/cat",rows:24,cols:80,scrollback:0)
        let b=Session(shell:"/bin/cat",rows:24,cols:80,scrollback:0)
        var calls:[(Session,UInt32,[String:Any])] = []
        var aborts:[UInt32] = []
        var outcome:SftpDirectTransfer.Outcome?
        var job:SftpDirectTransfer!
        var nativeInputs: [String] = []
        init(native: Bool = false) {
            let blob = Data([0,0,0,11] + Array("ssh-ed25519".utf8) + [0,0,0,32] + Array(repeating:1,count:32))
            let peer = SftpNative.Peer("example.org\nalice\n" + blob.base64EncodedString(), port: 2222)
            job=SftpDirectTransfer(source:.init(session:a,host:"10.0.0.1"),
                target:.init(session:b,host:"10.0.0.2"),sourcePath:"/source",destination:"/target",policy:native ? 0 : 2,
                peer:native ? peer : nil,
                submit:{ [unowned self] session,command,line in
                    if command == SftpNative.command {
                        let id=UInt32(self.calls.count+1)
                        self.nativeInputs.append(line)
                        self.calls.append((session,id,[:]))
                        return id
                    }
                    XCTAssertTrue(command.contains("TLSv1_3"))
                    XCTAssertFalse(command.contains("10.0.0.1"))
                    let config=(try! JSONSerialization.jsonObject(with:Data(line.utf8))) as! [String:Any]
                    let id=UInt32(self.calls.count+1)
                    self.calls.append((session,id,config));return id
                },abort:{ [unowned self] _,id in self.aborts.append(id) },isAlive:{ _ in true })
            job.onCompletion={ [unowned self] in self.outcome=$0 }
            job.start()
        }
        func line(_ index:Int,_ value:[String:Any]) {
            let call=calls[index]
            let data=try! JSONSerialization.data(withJSONObject:value)
            job.receive(call.0,request:call.1,kind:HB_SFTP_R_CONTROL,message:String(data:data,encoding:.utf8))
        }
        func ready(_ index:Int=0) {
            line(index,["type":"ready","version":1,"port":2345,
                "pin":"sha256/"+Data(repeating:1,count:32).base64EncodedString(),"addresses":["127.0.0.1","10.0.0.2"]])
        }
        func done(_ index:Int,_ status:hb_sftp_status=HB_SFTP_OK) {
            let call=calls[index];job.receive(call.0,request:call.1,kind:HB_SFTP_R_DONE,status:status)
        }
        func error(_ index:Int,code:String="unreachable",started:Bool=false) {
            line(index,["type":"error","code":code,"started":started,"committing":false])
        }
        func close() { job.cancel();for index in calls.indices { done(index,HB_SFTP_ERR_CANCELLED) };a.free_();b.free_() }
    }
    func testNativeUsesVerifiedPeerAndWaitsForBothReceipts() {
        let h=Harness(native:true); defer { h.close() }
        XCTAssertTrue(h.calls.first?.0 === h.b)
        h.line(0,["type":"native_ready"])
        XCTAssertTrue(h.calls.last?.0 === h.a)
        XCTAssertTrue(h.nativeInputs.last?.contains("\nexample.org\nalice\n2222\nharbor-peer ssh-ed25519 ") == true)
        let receipt:[String:Any]=["type":"native_done","done":5,"files":1,"skipped":false]
        h.line(1,["type":"started"])
        h.line(1,receipt); h.done(1)
        XCTAssertNil(h.outcome)
        h.line(0,["type":"committing"])
        h.line(0,receipt); h.done(0)
        guard case .success(let result)?=h.outcome else { return XCTFail("native receipt") }
        XCTAssertEqual(result.path,"/target")
    }
    func testNativeOnlyFallsBackBeforePayloadAfterDrain() {
        for code in ["unsupported","authentication_failed"] {
            let h=Harness(native:true); defer { h.close() }
            h.line(0,["type":"native_ready"])
            h.error(1,code:code); h.done(1,HB_SFTP_ERR_CANCELLED)
            XCTAssertEqual(h.calls.count,2)
            h.done(0,HB_SFTP_ERR_CANCELLED)
            if code == "unsupported" {
                XCTAssertTrue(h.calls.last?.0 === h.b)
                XCTAssertEqual(h.calls.last?.2["role"] as? String,"receive")
            } else {
                guard case .failure?=h.outcome else { return XCTFail("unexpected retry") }
            }
        }
    }
    func testDirectReceiptWaitsForBothNativeChannelsAndKeepsSecretsInStdin() {
        let h=Harness();defer { h.close() }
        h.ready()
        XCTAssertEqual(h.calls.count,2)
        XCTAssertEqual(h.calls[0].2["token"] as? String,h.calls[1].2["token"] as? String)
        XCTAssertEqual((h.calls[0].2["token"] as? String)?.count,64)
        XCTAssertEqual(h.calls[1].2["hosts"] as? [String],["10.0.0.2"])
        let receipt:[String:Any] = ["type":"done","path":"/target (1)","done":20,"total":20,"files":1,"skipped":false]
        h.line(0,receipt);h.line(1,receipt);h.done(1)
        XCTAssertNil(h.outcome)
        h.done(0)
        guard case .success(let result)?=h.outcome else { return XCTFail("Expected direct success") }
        XCTAssertEqual(result.path,"/target (1)");XCTAssertEqual(result.bytes,20)
    }
    func testPrePayloadFailureDrainsBothPeersBeforeReverseAndThenRelay() {
        let h=Harness();defer { h.close() }
        h.ready();h.error(1);h.done(1,HB_SFTP_ERR_OTHER)
        XCTAssertEqual(h.calls.count,2);XCTAssertNil(h.outcome)
        // Cancellation diagnostics from the other helper must not turn safe fallback into failure.
        h.error(0,code:"cancelled");h.done(0,HB_SFTP_ERR_CANCELLED)
        XCTAssertEqual(h.calls.count,3)
        XCTAssertEqual(h.calls[2].2["role"] as? String,"send")
        XCTAssertEqual(h.calls[2].2["listen"] as? Bool,true)
        XCTAssertNotEqual(h.calls[0].2["token"] as? String,h.calls[2].2["token"] as? String)
        h.error(2,code:"unsupported");h.done(2,HB_SFTP_ERR_OTHER)
        guard case .unavailable?=h.outcome else { return XCTFail("Expected explicit unavailable route") }
    }
    func testLateStartedFromPeerForbidsRetryEvenAfterFirstFailure() {
        let h=Harness();defer { h.close() }
        h.ready();h.error(1);h.done(1,HB_SFTP_ERR_OTHER)
        h.line(0,["type":"started"]);h.error(0,code:"cancelled",started:true);h.done(0,HB_SFTP_ERR_CANCELLED)
        XCTAssertEqual(h.calls.count,2)
        guard case .failure?=h.outcome else { return XCTFail("Must not relay after started") }
    }
    func testUnsupportedShellWithDrainedEmptyOutputCanFallBack() {
        let h=Harness();defer { h.close() }
        h.done(0,HB_SFTP_ERR_OTHER)
        XCTAssertEqual(h.calls.count,2)
        h.done(1,HB_SFTP_ERR_OTHER)
        guard case .unavailable?=h.outcome else { return XCTFail("Drained startup failure should allow relay") }
    }
    func testForcedChannelClosureCannotBeUsedAsEvidenceForFallback() {
        let h=Harness();defer { h.close() }
        h.ready();h.error(1);h.done(1,HB_SFTP_ERR_OTHER)
        h.error(0,code:"cancelled")
        let call=h.calls[0]
        h.job.receive(call.0,request:call.1,kind:HB_SFTP_R_DONE,status:HB_SFTP_ERR_CANCELLED,drained:false)
        XCTAssertEqual(h.calls.count,2)
        guard case .failure?=h.outcome else { return XCTFail("Missing remote EOF must forbid fallback") }
    }
    func testCertificateFailureNeverFallsBack() {
        let h=Harness();defer { h.close() }
        h.ready();h.error(1,code:"certificate_mismatch");h.done(1,HB_SFTP_ERR_OTHER)
        h.error(0,code:"cancelled");h.done(0,HB_SFTP_ERR_CANCELLED)
        XCTAssertEqual(h.calls.count,2)
        guard case .failure?=h.outcome else { return XCTFail("Certificate failure is fatal") }
    }
    func testCancelRetainsCleanupUntilBothNativeCompletions() {
        let h=Harness();defer { h.close() }
        h.ready();h.job.cancel();XCTAssertEqual(Set(h.aborts),[1,2]);XCTAssertNil(h.outcome)
        h.done(0,HB_SFTP_ERR_CANCELLED);XCTAssertNil(h.outcome)
        h.done(1,HB_SFTP_ERR_CANCELLED)
        guard case .cancelled?=h.outcome else { return XCTFail("Expected cancellation") }
        XCTAssertEqual(h.calls.count,2)
    }
    func testDisconnectAndMalformedReceiptsAreFatal() {
        for badPath in ["/another/target","/target"] {
            let h=Harness();defer { h.close() }
            h.ready()
            if badPath == "/target" { h.job.endpointLost(h.a) }
            else { h.line(0,["type":"done","path":badPath,"done":0,"total":0,"files":0,"skipped":false]) }
            h.done(0,HB_SFTP_ERR_CANCELLED);h.done(1,HB_SFTP_ERR_CANCELLED)
            guard case .failure?=h.outcome else { return XCTFail("Unsafe fallback") }
            XCTAssertEqual(h.calls.count,2)
        }
    }
    func testHelperLauncherPreservesShellQuotingAndSelectsTLS13Python() throws {
        let process=Process();process.executableURL=URL(fileURLWithPath:"/bin/sh")
        process.arguments=["-c",SftpDirectHelper.command]
        let input=Pipe(),output=Pipe(),error=Pipe()
        process.standardInput=input;process.standardOutput=output;process.standardError=error
        try process.run()
        // A deliberately invalid config exercises the real embedded source through its shell launcher.
        input.fileHandleForWriting.write(Data("{}\n".utf8));try input.fileHandleForWriting.close()
        let result=output.fileHandleForReading.readDataToEndOfFile();process.waitUntilExit()
        let value=try XCTUnwrap(try JSONSerialization.jsonObject(with:result) as? [String:Any])
        XCTAssertEqual(value["type"] as? String,"error")
        XCTAssertEqual(value["code"] as? String,"invalid_config")
        XCTAssertEqual(process.terminationStatus,2)
    }
}
