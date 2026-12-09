import Foundation
import CHarbor
import XCTest
@testable import HarborKit

final class SSHAgentBackendTests: XCTestCase {
    private var root: URL!
    private var engine: SSHAgentBackend!
    override func setUpWithError() throws {
        root = URL(fileURLWithPath:"/tmp/hb-agent-test-"+UUID().uuidString.prefix(12))
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    }
    override func tearDownWithError() throws {
        engine?.stop(); engine = nil
        try FileManager.default.removeItem(at:root)
    }
    private func start(allow: Bool = true) throws {
        let helper = root.appendingPathComponent("helper")
        let capture = "printf '%s\\n' \"$@\" > '"+root.appendingPathComponent("prompt").path+"'\n"
        try Data(("#!/bin/sh\n"+capture+(allow ? "printf '%s\\n' yes\n" : "exit 1\n")).utf8).write(to:helper)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:helper.path)
        engine = SSHAgentBackend(directory:root.appendingPathComponent("runtime"),helperExecutable:helper)
        try engine.start(token:"confirmation-token") { _,_,reply in reply(nil) }
    }
    private func generated(_ type: hb_key_type) throws -> (Data,String) {
        var key = hb_key_info()
        XCTAssertEqual(hb_key_generate(type,type == HB_KEY_RSA ? 3072 : 0,"Harbor agent fixture",&key),HB_OK)
        defer { hb_key_info_clear(&key) }
        let secret = try XCTUnwrap(key.private_text)
        return (Data(bytes:secret,count:strlen(secret)),String(cString:try XCTUnwrap(key.public_line)))
    }
    private func sshAdd(_ arguments: [String]) throws -> (Int32,String) {
        let process = Process(); process.executableURL = URL(fileURLWithPath:"/usr/bin/ssh-add")
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment; environment["SSH_AUTH_SOCK"] = engine.socketPath
        process.environment = environment
        let output = Pipe(); process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try process.run(); let bytes = output.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        return (process.terminationStatus,String(decoding:bytes,as:UTF8.self))
    }
    func testAllSoftwareAlgorithmsSignWithRealOpenSSHAndNoPrivateKeyFile() throws {
        try start()
        XCTAssertEqual(try sshAdd(["-l"]).0,1)
        for type in [HB_KEY_ED25519,HB_KEY_ECDSA_P256,HB_KEY_ECDSA_P384,HB_KEY_ECDSA_P521,HB_KEY_RSA] {
            let (secret,publicLine) = try generated(type)
            try engine.add(privateKey:secret,confirmation:false,token:"import")
            let publicFile = root.appendingPathComponent("identity.pub")
            try Data((publicLine+"\n").utf8).write(to:publicFile)
            XCTAssertEqual(try sshAdd(["-T",publicFile.path]).0,0)
            XCTAssertTrue(try sshAdd(["-L"]).1.contains(publicLine))
            try engine.removeAll()
        }
        let files = try FileManager.default.contentsOfDirectory(at:engine.directory,includingPropertiesForKeys:[.isRegularFileKey])
        for file in files where (try file.resourceValues(forKeys:[.isRegularFileKey])).isRegularFile == true {
            XCTAssertFalse(String(decoding:try Data(contentsOf:file),as:UTF8.self).contains("PRIVATE KEY"))
        }
    }
    func testSignConfirmationCanAllowOrDenyTheActualAgentRequest() throws {
        let (secret,publicLine) = try generated(HB_KEY_ED25519)
        let file = root.appendingPathComponent("identity.pub"); try Data((publicLine+"\n").utf8).write(to:file)
        for allow in [false,true] {
            try start(allow:allow)
            try engine.add(privateKey:secret,confirmation:true,token:"import")
            XCTAssertEqual(try sshAdd(["-T",file.path]).0,allow ? 0 : 1)
            let prompt = try String(contentsOf:root.appendingPathComponent("prompt"),encoding:.utf8)
            XCTAssertNotNil(SSHAgentPrompt.fingerprint(in:prompt),prompt)
            engine.stop()
        }
    }
    func testSecondOwnerCannotReplaceTheLiveSocketAndStopRemovesIt() throws {
        try start()
        let second = SSHAgentBackend(directory:engine.directory,helperExecutable:root.appendingPathComponent("helper"))
        XCTAssertThrowsError(try second.start(token:"another") { _,_,reply in reply(nil) })
        second.stop()
        XCTAssertEqual(try sshAdd(["-l"]).0,1)
        let path = engine.socketPath
        engine.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath:path))
        XCTAssertThrowsError(try engine.add(privateKey:Data([1]),confirmation:false,token:"stale"))
    }
    func testRealHarborAskpassExecutableUsesThePrivateBrokerForSigning() throws {
        let executable = Bundle(for:Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Harbor")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath:executable.path))
        engine = SSHAgentBackend(directory:root.appendingPathComponent("runtime"),helperExecutable:executable)
        let lock = NSLock(); var requests = 0
        try engine.start(token:"sign-token") { token,prompt,reply in
            lock.lock(); requests += 1; lock.unlock()
            reply(token == "sign-token" && SSHAgentPrompt.fingerprint(in:prompt) != nil ? "yes" : nil)
        }
        let (secret,publicLine) = try generated(HB_KEY_ED25519)
        try engine.add(privateKey:secret,confirmation:true,token:"import-token")
        let file = root.appendingPathComponent("identity.pub"); try Data((publicLine+"\n").utf8).write(to:file)
        XCTAssertEqual(try sshAdd(["-T",file.path]).0,0)
        lock.lock(); let count = requests; lock.unlock(); XCTAssertGreaterThan(count,0)
    }
    func testAnotherSameUserProcessCannotRedeemTheAgentToken() throws {
        let executable = Bundle(for:Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Harbor")
        engine = SSHAgentBackend(directory:root.appendingPathComponent("runtime"),helperExecutable:executable)
        try engine.start(token:"known-token") { _,_,reply in XCTFail("untrusted parent must never reach authorization"); reply("secret") }
        XCTAssertNil(AgentAskpassSocket.request(path:engine.directory.appendingPathComponent("askpass.sock").path,
            token:"known-token",prompt:"spoofed request"))
    }
    func testEncryptedPrivateKeyUsesSeparateImportAndSigningAuthorization() throws {
        let executable = Bundle(for:Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Harbor")
        let fixture = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../core/tests/data/agent/encrypted-ed25519").standardizedFileURL
        engine = SSHAgentBackend(directory:root.appendingPathComponent("runtime"),helperExecutable:executable)
        let lock = NSLock(); var imports = 0,signs = 0
        try engine.start(token:"sign-token") { token,prompt,reply in
            if token == "import-token" {
                lock.lock(); imports += 1; let attempt = imports; lock.unlock()
                reply(attempt <= 3 ? "harbor-agent-fixture" : nil)
            } else if token == "sign-token",SSHAgentPrompt.fingerprint(in:prompt) != nil {
                lock.lock(); signs += 1; lock.unlock(); reply("yes")
            } else { reply(nil) }
        }
        try engine.add(privateKey:Data(contentsOf:fixture),confirmation:true,token:"import-token")
        XCTAssertEqual(try sshAdd(["-T",fixture.path+".pub"]).0,0)
        lock.lock(); let imported = imports,confirmed = signs; lock.unlock()
        XCTAssertGreaterThan(imported,0); XCTAssertGreaterThan(confirmed,0)
    }
}
