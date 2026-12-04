import AppKit
import CHarbor
import HarborKit

/// Shared startup/preview defaults. Reading preferences must not migrate or
/// overwrite an existing font choice or a legacy line-height value.
struct TerminalPreferences {
    static let systemFont = "system"
    static let defaultFont = "SF Mono"
    static let defaultSize: CGFloat = 13
    static let defaultLineHeight: CGFloat = 1.5
    let fontName: String
    let fontSize: CGFloat
    let lineHeight: CGFloat

    static func resolvedFont(_ name: String, size: CGFloat) -> NSFont {
        let system = NSFont.userFixedPitchFont(ofSize:size) ?? .monospacedSystemFont(ofSize:size,weight:.regular)
        if name == systemFont { return system }
        if name == "SF Mono" {
            // This is the named prototype font stack, not AppKit's private
            // UI monospace. Resolve it once for the terminal and all previews
            // so a missing optional font does not silently change cell pitch.
            return NSFont(name: "SFMono-Regular", size: size)
                ?? NSFont(name: "SF Mono", size: size)
                ?? NSFont(name: "JetBrainsMono-Regular", size: size)
                ?? NSFont(name: "JetBrains Mono", size: size)
                ?? NSFont(name: "Menlo", size: size)
                ?? system
        }
        return NSFont(name:name,size:size) ?? system
    }

    init(setting: (String) -> String?) {
        let storedFont = setting("font_family") ?? Self.defaultFont
        fontName = ["monospace", "ui-monospace"].contains(storedFont.lowercased()) ? Self.systemFont : storedFont
        func positive(_ key: String, fallback: CGFloat) -> CGFloat {
            guard let raw = setting(key), let value = Double(raw), value.isFinite, value > 0 else { return fallback }
            return CGFloat(value)
        }
        fontSize = positive("font_size", fallback: Self.defaultSize)
        lineHeight = positive("line_height", fallback: Self.defaultLineHeight)
    }

    static func setting(from object: OpaquePointer, key: String) -> String? {
        if let string = hb_obj_get_str(object, key) { return String(cString: string) }
        guard ["font_size", "line_height"].contains(key) else { return nil }
        // Core and other platforms store these as JSON numbers; older macOS
        // versions wrote strings. Accept both without changing the Vault.
        let number = hb_obj_get_double(object, key, .nan)
        return number.isFinite ? String(number) : nil
    }

    static func setAppTheme(_ id:String, mode:Theme.Mode, in vault:OpaquePointer?) -> Bool {
        guard let vault else { return false }
        var object:OpaquePointer?
        guard hb_vault_settings(vault,&object) == HB_OK,let object else { return false }
        defer { hb_obj_free(object) }
        hb_obj_set_str(object,"app_theme",AppTheme.for(id).id)
        hb_obj_set_str(object,"ui_theme",mode.rawValue)
        return hb_vault_put(vault,object) == HB_OK
    }

    /// Publish all reset values in one Vault write; a failed write must
    /// leave the previous preferences and the live terminal appearance intact.
    static func reset(in vault: OpaquePointer?) -> Bool {
        guard let vault else { return false }
        var object: OpaquePointer?
        guard hb_vault_settings(vault, &object) == HB_OK, let object else { return false }
        defer { hb_obj_free(object) }
        hb_obj_set_str(object, "theme", "harbor")
        hb_obj_set_str(object, "app_theme", "harbor-light")
        hb_obj_set_str(object, "ui_theme", "light")
        hb_obj_set_str(object, "font_family", Self.defaultFont)
        hb_obj_set_int(object, "font_size", 13)
        hb_obj_set_double(object, "line_height", 1.5)
        hb_obj_set_bool(object, "autocomplete", false)
        hb_obj_set_str(object, "tab_mode", "auto")
        return hb_vault_put(vault, object) == HB_OK
    }
}
