import AppKit
import CoreText

/// The prototype's CSS font stacks name public PingFang for CJK. AppKit's
/// private UI fallback changed faces across macOS releases (Hiragino interface
/// faces on macOS 26), which alters line boxes and weights, so resolve CJK
/// runs to the public face matching the requested weight before measuring or
/// drawing.
enum CJKFontFallback {
    private static let weightAxis = NSNumber(value: 0x77676874)

    static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let value = scalar.value
            return (0x2e80...0x9fff).contains(value) || (0xac00...0xd7af).contains(value)
                || (0xf900...0xfaff).contains(value) || (0xff00...0xff60).contains(value)
                || (0x20000...0x2ebef).contains(value)
        }
    }

    static func face(weight: Double, size: CGFloat) -> NSFont? {
        let name = weight >= 600 ? "PingFangSC-Semibold"
            : weight >= 500 ? "PingFangSC-Medium" : "PingFangSC-Regular"
        return NSFont(name: name, size: size)
    }

    static func weight(of font: NSFont) -> Double {
        if let value = (CTFontCopyVariation(font) as? [NSNumber: NSNumber])?[weightAxis]?.doubleValue {
            return value
        }
        if let table = CTFontCopyTable(font as CTFont, CTFontTableTag(kCTFontTableOS2), []) as Data?,
           table.count >= 6 {
            let weightClass = Int(table[4]) << 8 | Int(table[5])
            if weightClass > 0 { return Double(weightClass) }
        }
        return 400
    }

    static func attributed(_ text: String, font: NSFont, kerning: Double? = nil) -> NSMutableAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if let kerning { attributes[.kern] = kerning }
        let value = NSMutableAttributedString(string: text, attributes: attributes)
        let cjk = face(weight: weight(of: font), size: font.pointSize)
        var offset = 0
        for character in text {
            let piece = String(character)
            let length = piece.utf16.count
            if let cjk, containsCJK(piece) {
                value.addAttribute(.font, value: cjk, range: NSRange(location: offset, length: length))
            }
            offset += length
        }
        return value
    }
}
