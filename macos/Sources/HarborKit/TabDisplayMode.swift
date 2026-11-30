import Foundation

/// The active tab retains its label and actions in all modes. Pinned tabs only
/// collapse once session/empty tabs exist, independent of the chosen policy.
public enum TabDisplayMode: String, CaseIterable {
    case always, auto, never
    public init(setting: String?) { self = Self(rawValue: setting ?? "") ?? .auto }
    public func collapsed(widths: [CGFloat], available: CGFloat, selected: Int, pinned: Int) -> Set<Int> {
        let overflow = widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * 6 > max(0, available)
        return Set(widths.indices.filter { index in
            index != selected && (self == .always || (index < pinned && widths.count > pinned)
                || (self == .auto && overflow))
        })
    }
}
