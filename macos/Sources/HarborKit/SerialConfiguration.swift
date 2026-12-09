import Foundation
import CHarbor

public struct SerialConfiguration: Equatable {
    public static let baudRates = [1200,2400,4800,9600,19200,38400,57600,115200,230400]
    public var device: String
    public var baud = 115200
    public var dataBits = 8
    public var stopBits = 1
    public var parity = 0
    public var flow = 0
    public init(device: String) { self.device = device }
    public var isValid: Bool {
        device.hasPrefix("/dev/") && !device.contains("\0") && Self.baudRates.contains(baud)
            && (5...8).contains(dataBits) && (1...2).contains(stopBits)
            && (0...2).contains(parity) && (0...2).contains(flow)
    }
    public var summary: String { "\(URL(fileURLWithPath:device).lastPathComponent) · \(baud) · \(dataBits)\(["N","E","O"][min(2,max(0,parity))])\(stopBits)" }
    public func withOptions<T>(_ body: (inout hb_serial_opts) -> T) -> T {
        device.withCString { path in
            var options = hb_serial_opts()
            options.device = path; options.baud = Int32(baud)
            options.data_bits = Int32(dataBits); options.stop_bits = Int32(stopBits)
            options.parity = hb_serial_parity(rawValue:UInt32(clamping:parity))
            options.flow = hb_serial_flow(rawValue:UInt32(clamping:flow))
            return body(&options)
        }
    }
    public static func devices(in directory: URL = URL(fileURLWithPath:"/dev")) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath:directory.path)) ?? [])
            .filter { $0.hasPrefix("cu.") }.sorted().map { directory.appendingPathComponent($0).path }
    }
}
