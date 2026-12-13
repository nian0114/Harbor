import Foundation
import CHarbor

/// Flat Vault fields keep defaults readable by every platform and normal E2EE.
public struct RemoteDesktopSettings: Equatable {
    public enum VideoMode: String, CaseIterable {
        case native, automatic, preferAgent
        public var label: String {
            switch self {
            case .native: return L("原生 RDP")
            case .automatic: return L("自动增强")
            case .preferAgent: return L("优先 Agent")
            }
        }
    }
    public var videoMode = VideoMode.native
    public enum Clipboard: String, CaseIterable {
        case both, a2b, b2a, none
        public var sends: Bool { self == .both || self == .a2b }
        public var receives: Bool { self == .both || self == .b2a }
        public var short: String { switch self { case .both: return "A↔B"; case .a2b: return "A→B"; case .b2a: return "B→A"; case .none: return "—" } }
        public var label: String { switch self {
        case .both: return L("双向转发 (A↔B)")
        case .a2b: return L("本地 → 远端 (A→B)")
        case .b2a: return L("远端 → 本地 (B→A)")
        case .none: return L("不转发")
        } }
        public var core: hb_rd_clipboard_policy { hb_rd_clipboard_policy(rawValue: UInt32(Self.allCases.firstIndex(of:self)!)) }
    }
    public static let resolutions = ["auto","1280x720","1440x900","1920x1080","2560x1440","custom"]
    public static let depths = [32,24,16,8]
    public var resolution = "auto"
    public var customWidth = 1600, customHeight = 900
    public var colorDepth = 32, audio = true
    public var clipboard = Clipboard.both
    public var toolbarPinned = true
    public init() {}
    public var isValid: Bool {
        Self.resolutions.contains(resolution) && Self.depths.contains(colorDepth)
            && (640...5120).contains(customWidth) && (480...2880).contains(customHeight)
    }
    public var resolutionLabel: String {
        resolution == "auto" ? L("自适应（当前窗口最大）") : resolution == "custom" ? L("自定义分辨率") : resolution.replacingOccurrences(of:"x",with:" × ")
    }
    public func colorDepthStatus(actual: Int?) -> String {
        guard let actual, actual > 0 else { return String(format:L("请求 %d-bit"),colorDepth) }
        if actual == colorDepth { return String(format:L("实际 %d-bit"),actual) }
        return String(format:L("实际 %d-bit（请求 %d-bit）"),actual,colorDepth)
    }
    public func dimensions(width: Int, height: Int) -> (Int,Int) {
        if resolution == "auto" { return (max(200,min(5120,width)) & ~1,max(200,min(2880,height)) & ~1) }
        if resolution == "custom" { return (customWidth,customHeight) }
        let parts = resolution.split(separator:"x").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0],parts[1]) : (1600,900)
    }
    public static func read(_ object: OpaquePointer) -> Self {
        var value = Self()
        let resolution = hb_obj_get_str(object,"rd_resolution").map { String(cString:$0) } ?? ""
        if Self.resolutions.contains(resolution) { value.resolution = resolution }
        value.customWidth = Int(hb_obj_get_int(object,"rd_custom_width",1600))
        value.customHeight = Int(hb_obj_get_int(object,"rd_custom_height",900))
        value.colorDepth = Int(hb_obj_get_int(object,"rd_color_depth",32))
        value.audio = hb_obj_get_bool(object,"rd_audio",true)
        value.videoMode = VideoMode(rawValue:hb_obj_get_str(object,"rd_video_mode_v1").map { String(cString:$0) } ?? "") ?? .native
        value.toolbarPinned = hb_obj_get_bool(object,"rd_toolbar_pinned",true)
        value.clipboard = Clipboard(rawValue:hb_obj_get_str(object,"rd_clipboard").map { String(cString:$0) } ?? "") ?? .both
        if !(640...5120).contains(value.customWidth) { value.customWidth = 1600 }
        if !(480...2880).contains(value.customHeight) { value.customHeight = 900 }
        if !Self.depths.contains(value.colorDepth) { value.colorDepth = 32 }
        return value
    }
    public func write(_ object: OpaquePointer) {
        hb_obj_set_str(object,"rd_resolution",resolution)
        hb_obj_set_str(object,"rd_video_mode_v1",videoMode.rawValue)
        hb_obj_set_int(object,"rd_custom_width",Int64(customWidth)); hb_obj_set_int(object,"rd_custom_height",Int64(customHeight))
        hb_obj_set_int(object,"rd_color_depth",Int64(colorDepth)); hb_obj_set_bool(object,"rd_audio",audio)
        hb_obj_set_str(object,"rd_clipboard",clipboard.rawValue)
        hb_obj_set_bool(object,"rd_toolbar_pinned",toolbarPinned)
    }
}
