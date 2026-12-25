import AppKit
import CoreText

/// AppKit's UI font hides some Latin punctuation from its cmap, so several
/// CSS-matched labels load the full system face (SFNS.ttf) through the URL of
/// the system font descriptor. CoreText does not retain the graphics font or
/// provider passed to CTFontCreateWithGraphicsFont, so keep both alive for the
/// lifetime of the cached NSFont.
enum SystemFaceTypography {
    private struct Entry {
        let font: NSFont
        let provider: CGDataProvider
        let graphics: CGFont
    }
    private static let lock = NSLock()
    private static var cache: [String: Entry] = [:]

    static func font(size: CGFloat, weight: Int = 400) -> NSFont {
        let key = "\(size)|\(weight)"
        lock.lock(); defer { lock.unlock() }
        if let entry = cache[key] { return entry.font }
        let base = NSFont.systemFont(ofSize: size)
        let fallbackWeight: NSFont.Weight = weight >= 700 ? .bold
            : weight >= 600 ? .semibold : weight >= 500 ? .medium : .regular
        guard let url = CTFontCopyAttribute(base, kCTFontURLAttribute) as? URL,
              let provider = CGDataProvider(url: url as CFURL),
              let graphics = CGFont(provider) else {
            return NSFont.systemFont(ofSize: size, weight: fallbackWeight)
        }
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontVariationAttribute: [NSNumber(value: 0x77676874): weight]] as CFDictionary)
        let font = CTFontCreateWithGraphicsFont(graphics, size, nil, descriptor) as NSFont
        cache[key] = Entry(font: font, provider: provider, graphics: graphics)
        return font
    }
}
