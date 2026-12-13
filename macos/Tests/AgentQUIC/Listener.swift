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
        let live = split && CommandLine.arguments[2] == "-"
        let fixture = CommandLine.arguments.count >= 3 && !live ? try data(CommandLine.arguments[2]) : Data("ping".utf8)
        guard fixture.count <= 16*1024*1024 else { exit(6) }
        let digest = SHA256.hash(data:fixture)
        let link = ProcessInfo.processInfo.environment["HARBOR_TEST_LINK"]
        let options = NWProtocolQUIC.Options(alpn:[link == nil ? "harbor-test" : "harbor-agent-v1"])
        options.initialMaxStreamsUnidirectional = 32
        options.initialMaxStreamDataUnidirectional = live ? LiveReceiver.maximumPicture+1 : 1024*1024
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
        if let link {
            var verified = Set<UInt64>()
            var heartbeat = false
            var stalled: NWConnection?
            var secondHeartbeat = false
            var closedAt: UInt64?
            listener.newConnectionHandler = { connection in
                connection.stateUpdateHandler = { state in
                    guard case .ready = state else { return }
                    connection.stateUpdateHandler = nil
                    guard let meta = connection.metadata(definition:NWProtocolQUIC.definition) as? NWProtocolQUIC.Metadata else { exit(22) }
                    if meta.streamIdentifier != 0 {
                        let id = meta.streamIdentifier
                        if link == "stall" {
                            guard id == 2, stalled == nil else { exit(31) }
                            stalled = connection
                            return
                        }
                        guard id % 4 == 2, id < 32, link == "accept" else { connection.cancel(); return }
                        let index = Int(id / 4 + 1)
                        connection.receive(minimumIncompleteLength:65545,maximumLength:65545) { bytes,_,end,error in
                            guard end, error == nil, bytes == Data(repeating:UInt8(index),count:65536+index),
                                  verified.insert(id).inserted else { exit(23) }
                            connection.cancel()
                        }
                        return
                    }
                    connection.receive(minimumIncompleteLength:16,maximumLength:16) { data,_,end,error in
                        guard !end, error == nil, var bytes = data, bytes == Data(1...16) else {
                            fputs("nonce count=\(data?.count ?? -1) end=\(end) error=\(String(describing:error))\n",stderr)
                            exit(20)
                        }
                        if link == "reject" { bytes[0] ^= 1 }
                        else {
                            let started = DispatchTime.now().uptimeNanoseconds
                            bytes.append(contentsOf:[1,2,0x11,3,3,3,0x12,1])
                            connection.receive(minimumIncompleteLength:64,maximumLength:64) { reply,_,end,error in
                                guard let reply, reply.count == 64, !end, error == nil,
                                      reply.starts(with:[2,1,60,0,0,0,0,0]), reply[8..<16].contains(where:{ $0 != 0 }),
                                      reply[16..<32] == Data([3,1,60,1,4,5,6,7,8,9,10,11,12,13,14,15]),
                                      reply[32..<48] == Data([3,1,60,7,4,5,6,7,8,9,10,11,12,13,14,15]),
                                      reply.suffix(16) == Data([4,1,60,1,128,7,56,4,0,0,0,0,0,0,0,0])
                                else { exit(25) }
                                heartbeat = true
                                if link == "stall" {
                                    DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
                                        connection.send(content:Data([2]),completion:.contentProcessed { if $0 != nil { exit(32) } })
                                        connection.receive(minimumIncompleteLength:16,maximumLength:16) { data,_,_,error in
                                            secondHeartbeat = error == nil && data?.count == 16 && data?.first == 2
                                            connection.receive(minimumIncompleteLength:1,maximumLength:1) { _,_,end,error in
                                                guard end || error != nil else { exit(34) }
                                                let elapsed = DispatchTime.now().uptimeNanoseconds - started
                                                closedAt = elapsed
                                                fputs("Agent handshake to control close \(Double(elapsed)/1e6) ms\n",stderr)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        connection.send(content:bytes,completion:.contentProcessed { error in
                            guard error == nil else { exit(21) }
                            DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                                if link == "accept", verified.count != 8 || !heartbeat { exit(24) }
                                if link == "stall", stalled == nil || !secondHeartbeat || closedAt == nil { exit(33) }
                                connection.cancel()
                                exit(0)
                            }
                        })
                    }
                }
                connection.start(queue:.main)
            }
            listener.start(queue:.main)
            dispatchMain()
        }
        if live {
            let receiver = LiveReceiver()
            listener.newConnectionHandler = { receiver.accept($0) }
            listener.start(queue:.main)
            DispatchQueue.main.asyncAfter(deadline:.now() + .seconds(LiveReceiver.seconds+9)) { exit(15) }
            dispatchMain()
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

private final class LiveReceiver {
    static let maximumPicture = 8*1024*1024
    static let seconds = ProcessInfo.processInfo.environment["HARBOR_TEST_QUIC_SECONDS"] == "60" ? 60 : 6
    private let frameLimit = UInt64(seconds*120)
    private let viewer = FileHandle.standardInput
    private var control: NWConnection?
    private var pending = [UInt64:Data]()
    private var next: UInt64 = 1
    private var allowance = 32
    private var feedback: DispatchSourceRead?
    private var resets = 0
    private var last: UInt64?
    private let adaptive = ProcessInfo.processInfo.environment["HARBOR_VIDEO_ADAPT"] == "1"
    private var waitingFor: UInt64?

    func accept(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [self] state in
            guard case .ready = state,
                  let meta = connection.metadata(definition:NWProtocolQUIC.definition) as? NWProtocolQUIC.Metadata else { return }
            connection.stateUpdateHandler = nil
            if meta.streamIdentifier == 0 { startControl(connection) }
            else { receivePicture(connection) }
        }
        connection.start(queue:.main)
    }

    private func startControl(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength:16,maximumLength:16) { [self] data,_,_,error in
            guard control == nil, error == nil, let data, data.count == 16,
                  data.starts(with:"HAV2".utf8) else { exit(26) }
            control = connection
            viewer.write(data)
            let source = DispatchSource.makeReadSource(fileDescriptor:viewer.fileDescriptor,queue:.main)
            source.setEventHandler { [self] in
                var byte: UInt8 = 0
                guard read(viewer.fileDescriptor,&byte,1)==1,
                      byte==1 || (adaptive && byte & 0xfc == 0x10) else { exit(27) }
                connection.send(content:Data([byte]),completion:.contentProcessed { if $0 != nil { exit(28) } })
            }
            feedback = source
            source.resume()
            connection.receive(minimumIncompleteLength:8,maximumLength:8) { [self] bytes,_,_,error in
                guard error == nil, let bytes, bytes.count==8 else { exit(29) }
                let count = bytes.withUnsafeBytes { UInt64(littleEndian:$0.loadUnaligned(as:UInt64.self)) }
                guard count>0, count<=frameLimit, count+1>=next else { exit(30) }
                last = count
                flush()
            }
            flush()
        }
    }

    private func receivePicture(_ connection: NWConnection) {
        let limit = Self.maximumPicture+1
        connection.receive(minimumIncompleteLength:limit,maximumLength:limit) { [self] bytes,_,done,error in
            guard let meta = connection.metadata(definition:NWProtocolQUIC.definition) as? NWProtocolQUIC.Metadata,
                  meta.streamIdentifier % 4 == 2 else { return }
            let serial = meta.streamIdentifier/4+1
            guard serial <= frameLimit, pending[serial] == nil else { exit(21) }
            allowance += 1
            meta.localMaxStreamsUnidirectional = allowance
            connection.cancel()
            if error != nil {
                resets += 1
                guard serial >= next else { return }
                pending[serial] = Data()
            } else {
                guard serial >= next else { return }
                guard done, let bytes, bytes.count >= 48, bytes.count <= Self.maximumPicture, bytes.prefix(4) == Data("HAV2".utf8),
                      bytes.count > 48 || (bytes[6]==8 && ProcessInfo.processInfo.environment["HARBOR_TEST_QUIC_EXPIRY"]=="1"),
                      bytes.withUnsafeBytes({ UInt64(littleEndian:$0.loadUnaligned(fromByteOffset:16,as:UInt64.self)) }) == serial,
                      bytes.withUnsafeBytes({ Int(UInt32(littleEndian:$0.loadUnaligned(fromByteOffset:40,as:UInt32.self))) }) == bytes.count-48 else { exit(22) }
                pending[serial] = bytes
            }
            flush()
        }
    }

    private func flush() {
        guard let control else { return }
        while let bytes = pending.removeValue(forKey:next) {
            if !bytes.isEmpty { viewer.write(bytes) }
            next += 1
        }
        guard pending.count <= 32 else { exit(23) }
        // A late RESET_STREAM must not hold all subsequent pictures hostage.
        // The decoder handles sequence gaps and suppresses dependent pictures.
        if !pending.isEmpty, waitingFor != next {
            let missing = next
            waitingFor = missing
            DispatchQueue.main.asyncAfter(deadline:.now()+2.0/120) { [self] in
                guard next == missing, let first = pending.keys.min() else { return }
                next = first
                flush()
            }
        }
        if last == next-1 {
            guard adaptive || resets == 1 else { exit(24) }
            feedback?.cancel()
            control.send(content:Data("pong".utf8),completion:.contentProcessed { error in
                if error != nil { exit(25) }
                DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { exit(0) }
            })
        }
    }
}
