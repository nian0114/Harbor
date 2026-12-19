import Foundation

/// Pinned tabs stay compact in multi-tab strips, including when selected.
public enum TabDisplayMode: String, CaseIterable {
    case always, auto, never
    public init(setting: String?) { self = Self(rawValue: setting ?? "") ?? .auto }
    public func collapsed(widths: [CGFloat], available: CGFloat, selected: Int, pinned: Int) -> Set<Int> {
        let overflow = widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * 6 > max(0, available)
        return Set(widths.indices.filter { index in
            (index < pinned && widths.count > 1) ||
                (index != selected && (self == .always || (self == .auto && overflow)))
        })
    }
}
