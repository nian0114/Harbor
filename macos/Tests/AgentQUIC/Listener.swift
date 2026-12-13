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
        let fixture = CommandLine.arguments.count == 3 ? try data(CommandLine.arguments[2]) : Data("ping".utf8)
        guard fixture.count <= 16*1024*1024 else { exit(6) }
        let digest = SHA256.hash(data:fixture)
        let options = NWProtocolQUIC.Options(alpn:["harbor-test"])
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
        var accepted = false
        listener.newConnectionHandler = { connection in
            connection.start(queue:.main)
            connection.receive(minimumIncompleteLength:fixture.count,maximumLength:fixture.count) { bytes,_,_,error in
                guard !accepted, bytes != nil else { connection.cancel(); return }
                guard error == nil, let bytes, bytes.count == fixture.count,
                      SHA256.hash(data:bytes) == digest else { exit(3) }
                accepted = true
                connection.send(content:Data("pong".utf8),completion:.contentProcessed { error in
                    if error != nil { exit(4) }
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.3) {
                        connection.cancel()
                        listener.cancel()
                        exit(0)
                    }
                })
            }
        }
        listener.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+10) { exit(5) }
        dispatchMain()
    }
}
