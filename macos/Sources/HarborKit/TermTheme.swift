import Foundation

/// 终端配色 —— 与 linux/src/hb-term-theme.c THEMES[] 同源。
public struct TermTheme: Equatable {
    public let id: String
    public let name: String
    public let bg: Theme.RGBA
    public let fg: Theme.RGBA
    public let cursor: Theme.RGBA
    public let dim: Theme.RGBA
    public let selection: Theme.RGBA
    public let find: Theme.RGBA     // 全部命中（琥珀半透明）
    public let findCur: Theme.RGBA  // 当前命中（更深）
    // 终端表面 chrome（find bar 等，对齐 .find-bar 的 --t-* 变量）
    public let bar: Theme.RGBA
    public let line: Theme.RGBA
    public let border: Theme.RGBA
    public let title: Theme.RGBA
    public let muted: Theme.RGBA
    public let ansi: [Theme.RGBA]   // 16 色；≥16 走 256 板

    public func color(_ type: UInt8, idx: UInt8,
                      r: UInt8, g: UInt8, b: UInt8,
                      def: Theme.RGBA) -> Theme.RGBA {
        switch type {
        case 0, 1: return def                    // DEFAULT_FG/BG
        case 2:                                    // INDEXED
            let i = Int(idx)
            if i < 16 { return ansi[i] }
            return Theme.palette256[i]
        default: return Theme.RGBA(r: Double(r)/255,
                                   g: Double(g)/255, b: Double(b)/255)
        }
    }
    public static func `for`(_ id: String?) -> TermTheme {
        id == "ubuntu" ? legacyUbuntu : all.first { $0.id == id } ?? all[0]
    }

    public static let all:[TermTheme] = [
        TermTheme(id:"harbor",name:L("Harbor 柔雾"),
            bg:.init(0x162028),fg:.init(0xcad6de),cursor:.init(0x5ec49e),dim:.init(0x7a909e),
            selection:.init(0x6da8d6,0.25),find:.init(0xdbb870,0.35),findCur:.init(0xdbb870,0.7),
            bar:.init(0x121b22),line:.init(0x1d2a34),border:.init(0x283946),title:.init(0x9ab0be),muted:.init(0x6c8290),
            ansi:[.init(0x283946),.init(0xe07a7a),.init(0x5ec49e),.init(0xdbb870),.init(0x6da8d6),.init(0xb198cd),.init(0x5fb8cc),.init(0xcad6de),.init(0x6c8290),.init(0xe07a7a),.init(0x5ec49e),.init(0xdbb870),.init(0x6da8d6),.init(0xb198cd),.init(0x5fb8cc),.init(0xe2ecef)]),
        TermTheme(id:"nord",name:L("Nord 极夜"),
            bg:.init(0x2e3440),fg:.init(0xd8dee9),cursor:.init(0xa3be8c),dim:.init(0x7b88a1),
            selection:.init(0x81a1c1,0.25),find:.init(0xebcb8b,0.35),findCur:.init(0xebcb8b,0.7),
            bar:.init(0x272c36),line:.init(0x353c4a),border:.init(0x434c5e),title:.init(0xaeb9cc),muted:.init(0x76839b),
            ansi:[.init(0x434c5e),.init(0xd06f79),.init(0xa3be8c),.init(0xebcb8b),.init(0x81a1c1),.init(0xb48ead),.init(0x88c0d0),.init(0xd8dee9),.init(0x76839b),.init(0xd06f79),.init(0xa3be8c),.init(0xebcb8b),.init(0x81a1c1),.init(0xb48ead),.init(0x88c0d0),.init(0xeceff4)]),
        TermTheme(id:"catppuccin",name:L("Catppuccin 摩卡"),
            bg:.init(0x1e1e2e),fg:.init(0xcdd6f4),cursor:.init(0xa6e3a1),dim:.init(0x7f849c),
            selection:.init(0x89b4fa,0.25),find:.init(0xf9e2af,0.35),findCur:.init(0xf9e2af,0.7),
            bar:.init(0x181825),line:.init(0x28283d),border:.init(0x363650),title:.init(0xa6adc8),muted:.init(0x777c94),
            ansi:[.init(0x363650),.init(0xf38ba8),.init(0xa6e3a1),.init(0xf9e2af),.init(0x89b4fa),.init(0xcba6f7),.init(0x89dceb),.init(0xcdd6f4),.init(0x777c94),.init(0xf38ba8),.init(0xa6e3a1),.init(0xf9e2af),.init(0x89b4fa),.init(0xcba6f7),.init(0x89dceb),.init(0xe4e9fc)]),
        TermTheme(id:"gruvbox",name:L("Gruvbox 暖棕"),
            bg:.init(0x282828),fg:.init(0xd4be98),cursor:.init(0xa9b665),dim:.init(0x928374),
            selection:.init(0x7daea3,0.25),find:.init(0xd8a657,0.35),findCur:.init(0xd8a657,0.7),
            bar:.init(0x1d2021),line:.init(0x32302f),border:.init(0x45403d),title:.init(0xbdae93),muted:.init(0x887a6c),
            ansi:[.init(0x45403d),.init(0xea6962),.init(0xa9b665),.init(0xd8a657),.init(0x7daea3),.init(0xd3869b),.init(0x89b482),.init(0xd4be98),.init(0x887a6c),.init(0xea6962),.init(0xa9b665),.init(0xd8a657),.init(0x7daea3),.init(0xd3869b),.init(0x89b482),.init(0xebdbb2)]),
        TermTheme(id:"everforest",name:L("Everforest 森雾"),
            bg:.init(0x272e33),fg:.init(0xd3c6aa),cursor:.init(0xa7c080),dim:.init(0x859289),
            selection:.init(0x7fbbb3,0.25),find:.init(0xdbbc7f,0.35),findCur:.init(0xdbbc7f,0.7),
            bar:.init(0x21272b),line:.init(0x303940),border:.init(0x3d4850),title:.init(0x9da9a0),muted:.init(0x7a8478),
            ansi:[.init(0x3d4850),.init(0xe67e80),.init(0xa7c080),.init(0xdbbc7f),.init(0x7fbbb3),.init(0xd699b6),.init(0x83c092),.init(0xd3c6aa),.init(0x7a8478),.init(0xe67e80),.init(0xa7c080),.init(0xdbbc7f),.init(0x7fbbb3),.init(0xd699b6),.init(0x83c092),.init(0xe4dcc8)]),
        TermTheme(id:"solarized",name:L("Solarized 暗青"),
            bg:.init(0x002b36),fg:.init(0x93a1a1),cursor:.init(0x859900),dim:.init(0x657b83),
            selection:.init(0x268bd2,0.25),find:.init(0xb58900,0.35),findCur:.init(0xb58900,0.7),
            bar:.init(0x073642),line:.init(0x0b3f4c),border:.init(0x14505e),title:.init(0x839496),muted:.init(0x586e75),
            ansi:[.init(0x14505e),.init(0xdc322f),.init(0x859900),.init(0xb58900),.init(0x268bd2),.init(0xd33682),.init(0x2aa198),.init(0x93a1a1),.init(0x586e75),.init(0xdc322f),.init(0x859900),.init(0xb58900),.init(0x268bd2),.init(0xd33682),.init(0x2aa198),.init(0xeee8d5)]),
        TermTheme(id:"paper-warm",name:L("暖羊皮纸"),
            bg:.init(0xfdf6e3),fg:.init(0x586e75),cursor:.init(0x5f8700),dim:.init(0x93a1a1),
            selection:.init(0x1e70b8,0.25),find:.init(0x9c7100,0.35),findCur:.init(0x9c7100,0.7),
            bar:.init(0xf3ecd8),line:.init(0xe8e0ca),border:.init(0xd8cfb8),title:.init(0x586e75),muted:.init(0x839496),
            ansi:[.init(0xd8cfb8),.init(0xc9302c),.init(0x5f8700),.init(0x9c7100),.init(0x1e70b8),.init(0xa43e82),.init(0x1f867e),.init(0x586e75),.init(0x839496),.init(0xc9302c),.init(0x5f8700),.init(0x9c7100),.init(0x1e70b8),.init(0xa43e82),.init(0x1f867e),.init(0x073642)]),
        TermTheme(id:"light",name:L("晨雾浅灰"),
            bg:.init(0xf2f5f7),fg:.init(0x334155),cursor:.init(0x1f845a),dim:.init(0x7c8b9c),
            selection:.init(0x2563eb,0.25),find:.init(0xa16207,0.35),findCur:.init(0xa16207,0.7),
            bar:.init(0xe7ecef),line:.init(0xdce3e8),border:.init(0xcbd5dd),title:.init(0x475569),muted:.init(0x7c8b9c),
            ansi:[.init(0xcbd5dd),.init(0xc8373d),.init(0x1f845a),.init(0xa16207),.init(0x2563eb),.init(0x8357b5),.init(0x0e7490),.init(0x334155),.init(0x7c8b9c),.init(0xc8373d),.init(0x1f845a),.init(0xa16207),.init(0x2563eb),.init(0x8357b5),.init(0x0e7490),.init(0x0f172a)])
    ]
    private static var legacyUbuntu:TermTheme { TermTheme(id:"ubuntu",name:L("Ubuntu"),
            bg:.init(0x2c1024),fg:.init(0xdfd6dc),cursor:.init(0x8cc265),dim:.init(0x9e8797),
            selection:.init(0x7aa6da,0.25),find:.init(0xdeb974,0.35),findCur:.init(0xdeb974,0.7),
            bar:.init(0x230c1c),line:.init(0x3a1830),border:.init(0x4e2342),title:.init(0xc7b4c1),muted:.init(0x8f7888),
            ansi:[.init(0x4e2342),.init(0xe07676),.init(0x8cc265),.init(0xdeb974),.init(0x7aa6da),.init(0xb68cc7),.init(0x67b7c7),.init(0xdfd6dc),.init(0x8f7888),.init(0xe07676),.init(0x8cc265),.init(0xdeb974),.init(0x7aa6da),.init(0xb68cc7),.init(0x67b7c7),.init(0xf2edf0)]) }
}
