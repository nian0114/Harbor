import AppKit
import HarborKit

/// A read-only projection of the destination's decision. The registered view
/// remains the drag destination, including over labels and the inter-zone gap.
struct FileDropZone: Equatable {
    let icon: String, title: String, target: String, hint: String
    var warning = false
}

final class FileDropPreview: NSView {
    private let material = NSVisualEffectView(), tint = NSView()
    private let header = NSView(), grid = NSView()
    private let file = NSImageView(), name = NSTextField(labelWithString:""), meta = NSTextField(labelWithString:"")
    private let primary = DropZoneView(), secondary = DropZoneView()
    private var sources: [URL] = []
    private var size = ""
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(identifier: String) {
        super.init(frame:.zero)
        wantsLayer = true
        autoresizingMask = [.width,.height]
        material.material = .hudWindow; material.blendingMode = .withinWindow; material.state = .active
        tint.wantsLayer = true; tint.layer?.backgroundColor = Theme.RGBA(0x0b111d,0.78).color.cgColor
        header.wantsLayer = true; header.layer?.cornerRadius = 9; header.layer?.borderWidth = 1
        header.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        header.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        file.image = hbIcon("file",size:14,tint:.white)
        name.font = .systemFont(ofSize:12,weight:.semibold); name.textColor = .white
        meta.font = .systemFont(ofSize:11.5); meta.textColor = Theme.RGBA(0x9db4d0).color
        name.lineBreakMode = .byTruncatingMiddle; meta.lineBreakMode = .byTruncatingTail
        [file,name,meta].forEach { header.addSubview($0) }
        header.setAccessibilityIdentifier("file-drop-summary")
        grid.setAccessibilityIdentifier(identifier); grid.addSubview(primary)
        [material,tint,header,grid].forEach { addSubview($0) }
    }
    required init?(coder:NSCoder) { nil }

    func show(in host:NSView, urls:[URL], detail:String, zone:FileDropZone, alternate:FileDropZone? = nil,
              alternateActive:Bool = false) {
        guard let first = urls.first else { dismiss(); return }
        if sources != urls {
            sources = urls; needsLayout = true
            let values = try? first.resourceValues(forKeys:[.fileSizeKey,.isDirectoryKey])
            size = values?.isDirectory == true ? L("文件夹") : values?.fileSize.map {
                ByteCountFormatter.string(fromByteCount:Int64($0),countStyle:.file)
            } ?? L("大小未知")
            name.stringValue = first.lastPathComponent
            if urls.count > 1 { size += " · " + String(format:L("共 %d 项"),urls.count) }
        }
        let summary = size + " · " + detail
        if meta.stringValue != summary { meta.stringValue = summary; needsLayout = true }
        primary.update(zone,active:!alternateActive)
        if let alternate {
            if secondary.superview == nil { grid.addSubview(secondary); needsLayout = true }
            secondary.update(alternate,active:alternateActive)
        } else if secondary.superview != nil {
            secondary.removeFromSuperview(); needsLayout = true
        }
        if superview !== host {
            frame = host.bounds; host.addSubview(self)
            ViewEntrance.show(self,duration:0.16,offset:8,key:"harbor-file-drop")
        }
    }
    func dismiss() {
        guard superview != nil else { return }
        ViewEntrance.cancel(in:self); removeFromSuperview(); sources = []
    }
    override func layout() {
        super.layout()
        material.frame = bounds; tint.frame = bounds
        let width = max(0,bounds.width-32)
        header.frame = NSRect(x:16,y:16,width:width,height:32)
        file.frame = NSRect(x:12,y:9,width:14,height:14)
        let available = max(0,width-54)
        let fullName = singleLineFrameWidth(name), fullMeta = singleLineFrameWidth(meta)
        // Reserve room for the filename only when both labels cannot fit.
        let metaWidth = min(fullMeta, max(available-fullName, floor(available*0.65)))
        let nameWidth = min(available-metaWidth,fullName)
        name.frame = NSRect(x:34,y:7,width:nameWidth,height:18)
        meta.frame = NSRect(x:name.frame.maxX+8,y:7,width:metaWidth,height:18)
        // Measure the divider in the same full-width coordinate space as action(relativeX:option:).
        grid.frame = NSRect(x:0,y:58,width:bounds.width,height:max(0,bounds.height-74))
        let divider = grid.bounds.width * FileDropConfiguration.uploadFraction
        primary.frame = NSRect(x:16,y:0,width:secondary.superview == nil ? width : max(0,divider-22),height:grid.bounds.height)
        secondary.frame = NSRect(x:divider+6,y:0,width:max(0,grid.bounds.width-divider-22),height:grid.bounds.height)
    }
}

private final class DropZoneView: NSView {
    private let title = NSTextField(labelWithString:""), target = NSTextField(labelWithString:"")
    private let hint = NSTextField(wrappingLabelWithString:""), box = NSView(), icon = NSImageView()
    private let border = CAShapeLayer(), ring = CALayer()
    private var zone: FileDropZone?
    private var active = false
    override var isFlipped: Bool { true }
    override init(frame:NSRect) {
        super.init(frame:frame); wantsLayer = true
        layer?.cornerRadius = 12; layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowRadius = 16; layer?.shadowOffset = CGSize(width:0,height:-12)
        ring.cornerRadius = 15; ring.borderWidth = 3; ring.borderColor = Theme.c("accentRing").color.cgColor
        border.fillColor = nil; border.lineWidth = 2
        layer?.addSublayer(ring); layer?.addSublayer(border)
        title.font = .systemFont(ofSize:14.5,weight:.semibold); title.textColor = Theme.RGBA(0xf2f7ff).color
        title.lineBreakMode = .byTruncatingTail
        target.font = .monospacedSystemFont(ofSize:12,weight:.regular); target.textColor = Theme.RGBA(0xbae6fd).color
        target.lineBreakMode = .byTruncatingMiddle; target.setAccessibilityIdentifier("file-drop-target")
        box.wantsLayer = true; box.layer?.cornerRadius = 6; box.layer?.borderWidth = 1
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.34).cgColor
        box.layer?.borderColor = NSColor.white.withAlphaComponent(0.1).cgColor
        hint.font = .systemFont(ofSize:11.5); hint.textColor = Theme.RGBA(0x9db4d0).color
        icon.wantsLayer = true; icon.layer?.cornerRadius = 12; icon.layer?.borderWidth = 1
        for field in [title,target,hint] { field.alignment = .center }
        [title,icon,box,hint].forEach { addSubview($0) }; box.addSubview(target)
    }
    required init?(coder:NSCoder) { nil }
    func update(_ value:FileDropZone, active:Bool) {
        guard zone != value || self.active != active else { return }
        zone = value; self.active = active
        setAccessibilityIdentifier(active ? "file-drop-active" : "file-drop-inactive")
        title.stringValue = value.title; target.stringValue = value.target; hint.stringValue = value.hint
        let insert = value.icon == "keyboard" || value.icon == "terminal"
        let accent = Theme.RGBA(value.warning ? 0xf0a13a : insert ? 0x5ec49e : 0x38bdf8)
        icon.image = hbIcon(value.icon,size:24,tint:Theme.RGBA(value.warning ? 0xfbbf24 : insert ? 0x6ee7b7 : 0x7dd3fc).color)
        icon.layer?.backgroundColor = accent.withAlpha(value.warning ? 0.18 : 0.15).color.cgColor
        icon.layer?.borderColor = accent.withAlpha(value.warning ? 0.4 : 0.3).color.cgColor
        let blue = Theme.c("blue").color
        border.strokeColor = (value.warning ? accent.withAlpha(0.55).color : active ? blue : Theme.RGBA(0x8cb2e0,0.36).color).cgColor
        border.lineDashPattern = active ? nil : [6,4]
        ring.isHidden = !active || value.warning
        layer?.shadowOpacity = ring.isHidden ? 0 : 0.35
        let fill = Theme.RGBA(0x101a2c,0.88).color.blended(withFraction:0.2,of:blue)
        layer?.backgroundColor = (value.warning ? Theme.RGBA(0x302210,0.72).color : active ? fill : Theme.RGBA(0x141f34,0.68).color)?.cgColor
        needsLayout = true
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.frame = bounds.insetBy(dx:-3,dy:-3); border.frame = bounds
        border.path = CGPath(roundedRect:bounds.insetBy(dx:1,dy:1),cornerWidth:11,cornerHeight:11,transform:nil)
        CATransaction.commit()
        let width = max(0,bounds.width-(bounds.width < 200 ? 16 : 40))
        let targetWidth = min(width,singleLineFrameWidth(target)+20)
        let hintWidth = min(320,width)
        let hintHeight = ceil(hint.cell?.cellSize(forBounds:NSRect(x:0,y:0,width:hintWidth,height:90)).height ?? 0)
        box.isHidden = target.stringValue.isEmpty
        let bodyHeight: CGFloat = box.isHidden ? 20 : 52
        icon.isHidden = bounds.height < bodyHeight+hintHeight+76 || width < 44
        let iconSpace:CGFloat = icon.isHidden ? 0 : 52
        let visibleHint = min(hintHeight,max(0,bounds.height-bodyHeight-iconSpace-16))
        hint.isHidden = visibleHint < 14
        let height = iconSpace+bodyHeight+(hint.isHidden ? 0 : visibleHint+8)
        let y = (bounds.height-height)/2
        icon.frame = NSRect(x:bounds.midX-22,y:y,width:44,height:44)
        title.frame = NSRect(x:bounds.midX-width/2,y:y+iconSpace,width:width,height:20)
        box.frame = NSRect(x:bounds.midX-targetWidth/2,y:title.frame.maxY+8,width:targetWidth,height:24)
        target.frame = NSRect(x:10,y:3,width:max(0,targetWidth-20),height:18)
        hint.frame = NSRect(x:bounds.midX-hintWidth/2,y:y+iconSpace+bodyHeight+8,width:hintWidth,height:visibleHint)
    }
}
