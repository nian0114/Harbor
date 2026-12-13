import Foundation
import Network
import Security
import CryptoKit

// Loopback-only test peer. No keychain, persistent credentials or app settings.
@main
enum Listener {
    static func main() throws {
        func data(_ name: String) throws -> Data {
            try Data(contentsOf:URL(fileURLWithPath:name))
        }
        let certificate = SecCertificateCreateWithData(nil,try data("server.der") as CFData)!
        let attributes: [CFString:Any] = [kSecAttrKeyType:kSecAttrKeyTypeRSA,
                                         kSecAttrKeyClass:kSecAttrKeyClassPrivate]
        let key = SecKeyCreateWithData(try data("key.der") as CFData,attributes as CFDictionary,nil)!
        let identity = SecIdentityCreate(nil,certificate,key)!
        let expected = SHA256.hash(data:try data(CommandLine.arguments[1]))
        let split = CommandLine.arguments.count == 4
        let fixture = CommandLine.arguments.count >= 3 ? try data(CommandLine.arguments[2]) : Data("ping".utf8)
        guard fixture.count <= 16*1024*1024 else { exit(6) }
        let digest = SHA256.hash(data:fixture)
        let options = NWProtocolQUIC.Options(alpn:["harbor-test"])
        options.initialMaxStreamsUnidirectional = 32
        options.initialMaxStreamDataUnidirectional = 1024*1024
        options.initialMaxData = 16*1024*1024
        let tls = options.securityProtocolOptions
        sec_protocol_options_set_local_identity(tls,sec_identity_create(identity)!)
        sec_protocol_options_set_peer_authentication_required(tls,true)
        sec_protocol_options_set_verify_block(tls,{ _, trust, complete in
            let peer = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(peer) as? [SecCertificate],
                  let leaf = chain.first else { complete(false); return }
            complete(SHA256.hash(data:SecCertificateCopyData(leaf) as Data) == expected)
        },.main)
        let parameters = NWParameters(quic:options)
        parameters.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any)
        let listener = try NWListener(using:parameters)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                print(listener.port!.rawValue)
                fflush(stdout)
            case .failed(let error):
                print(error)
                exit(2)
            default: break
            }
        }
        var frames = [UInt64:SHA256.Digest]()
        if split {
            var offset = 16
            while offset < fixture.count {
                guard fixture.count-offset >= 48 else { exit(7) }
                let length = fixture.withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(fromByteOffset:offset+40,as:UInt32.self))) }
                let end = offset+48+length
                guard length > 0, end <= fixture.count else { exit(7) }
                frames[UInt64(frames.count+1)] = SHA256.hash(data:fixture[offset..<end])
                offset = end
            }
        }
        var control: NWConnection?
        var allowance = options.initialMaxStreamsUnidirectional
        var highest: UInt64 = 0
        let playback = split && ProcessInfo.processInfo.environment["HARBOR_TEST_QUIC_PACED"] != nil
        var pending = [UInt64:Data]()
        var next: UInt64 = 1
        let output = FileHandle.standardOutput
        let flush: () -> Void = {
            guard playback, control != nil else { return }
            while let part = pending.removeValue(forKey:next) {
                output.write(part)
                next += 1
            }
        }
        var reordered = 0
        var accepted = false
        let finish: () -> Void = {
            guard !accepted, frames.isEmpty, let connection = control else { return }
            accepted = true
            if !playback { print("reordered=\(reordered)") }
            connection.send(content:Data("pong".utf8),completion:.contentProcessed { error in
                if error != nil { exit(4) }
                DispatchQueue.main.asyncAfter(deadline:.now()+0.3) {
                    connection.cancel()
                    listener.cancel()
                    exit(0)
                }
            })
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue:.main)
            let count = split ? 16 : fixture.count
            connection.receive(minimumIncompleteLength:count,maximumLength:count) { bytes,_,_,error in
                guard !accepted, bytes != nil else { connection.cancel(); return }
                guard error == nil, let bytes, bytes.count == count else { exit(3) }
                if split && bytes != fixture.prefix(16) {
                    connection.receive(minimumIncompleteLength:1024*1024,maximumLength:1024*1024) { tail,_,done,error in
                        guard error == nil, done, let tail, tail.count >= 32 else { exit(8) }
                        let serial = tail.withUnsafeBytes { UInt64(littleEndian:$0.loadUnaligned(as:UInt64.self)) }
                        guard frames.removeValue(forKey:serial) == SHA256.hash(data:bytes+tail) else { exit(9) }
                        if serial < highest { reordered += 1 }
                        highest = max(highest,serial)
                        if playback {
                            pending[serial] = bytes+tail
                            flush()
                            guard pending.count <= 32 else { exit(11) }
                        }
                        guard let metadata = connection.metadata(definition:NWProtocolQUIC.definition) as? NWProtocolQUIC.Metadata else { exit(10) }
                        allowance += 1
                        metadata.localMaxStreamsUnidirectional = allowance
                        connection.cancel()
                        finish()
                    }
                } else {
                    guard control == nil, split || SHA256.hash(data:bytes) == digest else { exit(3) }
                    control = connection
                    if playback { output.write(bytes); flush() }
                    finish()
                }
            }
        }
        listener.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+(playback ? 75 : 15)) { exit(5) }
        dispatchMain()
    }
}
