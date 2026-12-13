import Foundation
import CryptoKit
import HarborKit

struct AgentCapability: Equatable, Codable {
    enum Fallback: UInt8 {
        case initialization = 1, failure, throughput, sourceRate

        var label: String {
            switch self {
            case .initialization: return L("编码降级：编码器初始化失败")
            case .failure: return L("编码降级：编码器运行错误")
            case .throughput: return L("编码降级：编码速度未达目标帧率")
            case .sourceRate: return L("编码降档：采集帧率低于目标")
            }
        }
    }

    func fallback(_ extensionReply: Data) -> Fallback? {
        guard extensionReply.count == 16 else { return nil }
        var bytes = Data(extensionReply)
        let code = bytes[3] >> 1
        bytes[3] &= 1
        guard AgentCapability(bytes,size:size) == self else { return nil }
        return Fallback(rawValue:code)
    }

    let encoder: UInt8
    let tier: UInt8
    let environment: Data
    let sustained: Bool
    struct Size: Codable, Equatable {
        let width, height: Int

        func accepts(_ reply: Data, encoder: UInt8, tier: UInt8) -> Bool {
            let bytes = Array(reply)
            guard bytes.count == 16, bytes[1] == encoder, bytes[2] == tier else { return false }
            // Older senders answer the third query with another assessment.
            if bytes[0] == 3 { return true }
            return bytes[0] == 4 && bytes[3] == 1 && bytes[8...].allSatisfy { $0 == 0 } &&
                Int(bytes[4]) + 256 * Int(bytes[5]) == width &&
                Int(bytes[6]) + 256 * Int(bytes[7]) == height
        }
    }
    let size: Size?

    private var identifiable: Bool { environment.contains { $0 != 0 } }

    func canReuse(_ previous: AgentCapability?) -> Bool {
        identifiable && previous?.size == size && previous?.environment == environment &&
            previous?.encoder == encoder && previous?.tier == tier
    }

    init?(_ reply: Data, size: Size? = nil) {
        self.size = size
        let b = Array(reply)
        guard b.count == 16, b[0] == 3, [1,2].contains(b[1]),
              [30,60,120].contains(b[2]), b[3] <= 1 else { return nil }
        encoder = b[1]
        tier = b[2]
        sustained = b[3] == 1
        environment = Data(b.suffix(12))
    }

    struct Cache {
        static let queue = DispatchQueue(label:"harbor.agent.capability",qos:.utility)
        let file: URL
        init(root: URL,host: String,rail: Bool) {
            let key = SHA256.hash(data:Data(host.utf8)).map { String(format:"%02x",$0) }.joined()
            file = root.appendingPathComponent("agent-capability-v1")
                .appendingPathComponent(key + (rail ? "-rail.json" : "-desktop.json"))
        }
        func evaluate(_ current: AgentCapability) throws -> Bool {
            let previous = (try? Data(contentsOf:file)).flatMap { try? JSONDecoder().decode(AgentCapability.self,from:$0) }
            let matches = current.canReuse(previous)
            if !matches, FileManager.default.fileExists(atPath:file.path) {
                try FileManager.default.removeItem(at:file)
            }
            guard current.identifiable else { return current.sustained }
            if current.sustained {
                if previous != current {
                    try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),
                        withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                    try JSONEncoder().encode(current).write(to:file,options:.atomic)
                }
                return true
            }
            return matches && previous?.sustained == true
        }
    }
}
