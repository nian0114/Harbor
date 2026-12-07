import AppKit
import CoreText
import HarborKit

/// CSS grid rows stretch both borders to the taller card. Each card keeps its
/// own natural content height and centers that content within the shared row.
final class AppearanceThemeRow: NSStackView {
    init(buttons: [NSButton]) {
        super.init(frame: .zero)
        orientation = .horizontal; distribution = .fillEqually; alignment = .centerY; spacing = 10
        buttons.forEach { addArrangedSubview($0) }
        if let first = buttons.first {
            for button in buttons.dropFirst() {
                button.heightAnchor.constraint(equalTo: first.heightAnchor).isActive = true
            }
        }
        if #available(macOS 14, *) { clipsToBounds = false }
    }
    required init?(coder: NSCoder) { nil }
}

/// .theme-card keeps its halo outside the border, so selection never changes
/// the card's content size or the two-column layout.
final class AppearanceThemeButton: FocusVisibleButton {
    private static let nameFont: NSFont = {
        let base = NSFont.systemFont(ofSize: 12, weight: .semibold)
        guard let url = CTFontCopyAttribute(base, kCTFontURLAttribute) as? URL,
              let provider = CGDataProvider(url: url as CFURL), let graphics = CGFont(provider) else { return base }
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontVariationAttribute: [NSNumber(value: 0x77676874): 600]] as CFDictionary)
        return CTFontCreateWithGraphicsFont(graphics, 12, nil, descriptor) as NSFont
    }()
    let theme: TermTheme
    private let halo = CAShapeLayer()
    private lazy var colorMotion = ControlColorMotion(in:self)
    private var heightConstraint: NSLayoutConstraint!
    private var previewHeight: CGFloat = 71.675
    private var metadataHeight: CGFloat = 17
    private var hovering = false
    var previewFontName = TerminalPreferences.defaultFont {
        didSet { if previewFontName != oldValue { needsLayout = true; needsDisplay = true } }
    }
    var previewFont: NSFont { TerminalPreferences.resolvedFont(previewFontName, size: 10.5) }
    var themeTag: String {
        switch theme.id {
        case "harbor": return L("默认护眼")
        case "nord": return L("低反差")
        case "catppuccin": return L("柔和粉彩")
        case "gruvbox": return L("零蓝光")
        case "everforest": return L("长看护眼")
        case "solarized": return L("等明度")
        case "paper-warm": return L("浅色护眼")
        case "light": return L("柔浅色")
        default: return ""
        }
    }
    private let lines = ["nian@host:~$ ai-task", "Reading 42 files · src/vt.c", "✔ Task completed (6.1s)"]
    static let height: CGFloat = 115.675
    private var naturalHeight: CGFloat { previewHeight+metadataHeight+27 }
    var previewRect: NSRect {
        NSRect(x: 9.5, y: 9.5+max(0, bounds.height-naturalHeight)/2,
               width: max(0, bounds.width-19), height: previewHeight)
    }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 136, height: naturalHeight) }
    override var state: NSControl.StateValue {
        didSet { needsLayout = true; updateSelection(animated:true) }
    }
    var displayedColors: [NSColor] {
        colorMotion.colors.isEmpty ? selectionColors : colorMotion.colors
    }
    private var selectionColors: [NSColor] {
        [(state == .on ? Theme.blue : hovering ? Theme.c("line-strong") : Theme.line).color,
         (state == .on ? Theme.blue : Theme.text).color]
    }
    init(theme: TermTheme) {
        self.theme = theme
        super.init(frame: .zero)
        title = theme.name
        isBordered = false
        setButtonType(.onOff)
        setAccessibilityLabel(theme.name + " · " + themeTag)
        setAccessibilityIdentifier("appearance-theme-" + theme.id)
        toolTip = ([theme.name, themeTag] + lines).joined(separator: "\n")
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.hbBgResolver = { [weak self] in self?.updateSelection(animated:false); return NSColor.clear.cgColor }
        if #available(macOS 14, *) { clipsToBounds = false }
        halo.fillColor = nil
        halo.lineWidth = 3
        halo.strokeColor = Theme.c("accent-ring").color.cgColor
        layer?.addSublayer(halo)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
        heightConstraint = heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height)
        heightConstraint.isActive = true
        updateSelection(animated:false)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        if bounds.width > 50 {
            let layout = previewLines(width: max(1, previewRect.width-22))
            let required = max(54, CGFloat(layout.reduce(0) { $0+$1.count })*15.225+6+20)
            let metadata = metaLayout()
            if abs(required-previewHeight) > 0.01 || abs(metadata.height-metadataHeight) > 0.01 {
                previewHeight = required; metadataHeight = metadata.height
                heightConstraint.constant = required+metadataHeight+27
                invalidateIntrinsicContentSize()
                needsDisplay = true
            }
        }
        halo.frame = bounds
        halo.path = CGPath(roundedRect: bounds.insetBy(dx: -1.5, dy: -1.5),
            cornerWidth: 12.5, cornerHeight: 12.5, transform: nil)
    }
    private func updateSelection(animated:Bool) {
        halo.strokeColor=Theme.c("accent-ring").color.cgColor
        colorMotion.set(selectionColors,animated:animated)
        let target:Float = state == .on ? 1 : 0
        let current = halo.presentation()?.opacity ?? halo.opacity
        CATransaction.begin(); CATransaction.setDisableActions(true)
        halo.opacity = target; halo.removeAnimation(forKey:"harbor-theme-halo")
        if animated, window?.isVisible == true, !isHiddenOrHasHiddenAncestor,
           !ViewEntrance.reduceMotion, abs(current-target)>0.001 {
            let fade = CABasicAnimation(keyPath:"opacity")
            fade.fromValue = current; fade.toValue = target; fade.duration = 0.2
            fade.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(fade,to:halo,key:"harbor-theme-halo",owner:self)
        }
        CATransaction.commit(); needsDisplay = true
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateSelection(animated:false) }
    override func viewDidHide() {
        super.viewDidHide(); hovering = false; ViewEntrance.cancel(in:self); updateSelection(animated:false)
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; updateSelection(animated:true) }
    override func mouseExited(with event: NSEvent) { hovering = false; updateSelection(animated:true) }
    private func attributed(_ text: String, font: NSFont, color: NSColor,
                            fallback: NSFont? = nil) -> NSAttributedString {
        guard let fallback else {
            return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        }
        let result = NSMutableAttributedString(attributedString: vSystemText(text, font: font, fallbackFont: fallback))
        result.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: result.length))
        return result
    }
    /// Use the same typesetter for height measurement and actual drawing. Each
    /// logical CSS flex child may wrap; only children receive the 3pt gap.
    private func wrapped(_ value: NSAttributedString, width: CGFloat) -> [CTLine] {
        guard value.length > 0 else { return [] }
        let typesetter = CTTypesetterCreateWithAttributedString(value)
        var start = 0, lines: [CTLine] = []
        while start < value.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(max(1, width))))
            lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
            start += count
        }
        return lines
    }
    private func previewLines(width: CGFloat) -> [[CTLine]] {
        let command = NSMutableAttributedString(attributedString: attributed("nian@host:~$ ", font: previewFont, color: theme.cursor.color))
        command.append(attributed("ai-task", font: previewFont, color: theme.ansi[15].color))
        return [command, attributed(lines[1], font: previewFont, color: theme.fg.color),
                attributed(lines[2], font: previewFont, color: theme.cursor.color)].map { wrapped($0, width: width) }
    }
    private struct Metadata {
        let name: [CTLine], tag: [CTLine]
        let nameWidth: CGFloat, tagWidth: CGFloat
        let nameLineHeight: CGFloat, tagLineHeight: CGFloat
        let height: CGFloat
    }
    private func naturalLineHeight(_ lines: [CTLine]) -> CGFloat {
        lines.map { line in
            var ascent: CGFloat = 0, descent: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            return ascent.rounded() + descent.rounded()
        }.max() ?? 0
    }
    private func metaLayout() -> Metadata {
        let font = Self.nameFont
        let name = attributed(theme.name, font: font, color: displayedColors[1],
            fallback: NSFont(name: "PingFangSC-Semibold", size: 12) ?? font)
        let tagFont = NSFont.systemFont(ofSize: 10)
        let tag = attributed(themeTag, font: tagFont, color: Theme.dyn("text3"),
            fallback: NSFont(name: "PingFangSC-Regular", size: 10) ?? tagFont)
        let check: CGFloat = state == .on ? 18 : 0 // 5pt gap + 13pt check
        let nameWidth = ceil(name.size().width)+check, tagWidth = ceil(tag.size().width)
        let available = max(1, previewRect.width-4-4) // meta horizontal padding + flex gap
        let total = max(1, nameWidth+tagWidth), shortage = max(0, total-available)
        let targetName = max(check+1, nameWidth-shortage*nameWidth/total)
        let targetTag = max(1, min(tagWidth, available-targetName))
        let nameLines = wrapped(name, width: max(1, targetName-check))
        let tagLines = wrapped(tag, width: targetTag)
        let nameLineHeight = max(state == .on ? 13 : 0, naturalLineHeight(nameLines))
        let tagLineHeight = naturalLineHeight(tagLines)
        return Metadata(name: nameLines, tag: tagLines, nameWidth: targetName, tagWidth: targetTag,
                        nameLineHeight: nameLineHeight, tagLineHeight: tagLineHeight,
                        height: max(CGFloat(nameLines.count)*nameLineHeight, CGFloat(tagLines.count)*tagLineHeight))
    }
    private func paint(_ lines: [CTLine], at origin: NSPoint, lineHeight: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for (index, line) in lines.enumerated() {
            var ascent: CGFloat = 0, descent: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            let baseline = (lineHeight-ascent.rounded()-descent.rounded())/2+ascent.rounded()
            context.saveGState()
            context.textMatrix = .identity
            context.translateBy(x: origin.x, y: origin.y+CGFloat(index)*lineHeight+baseline)
            context.scaleBy(x: 1, y: -1)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let selected = state == .on, colors = displayedColors
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75),
                                   xRadius: 10.25, yRadius: 10.25)
        Theme.card.color.setFill(); outline.fill()
        outline.lineWidth = 1.5
        colors[0].setStroke(); outline.stroke()
        let sample = previewRect
        theme.bg.color.setFill()
        NSBezierPath(roundedRect: sample, xRadius: 8, yRadius: 8).fill()
        let border = NSBezierPath(roundedRect: sample.insetBy(dx: 0.5, dy: 0.5), xRadius: 7.5, yRadius: 7.5)
        NSColor(srgbRed: 128.0/255, green: 128.0/255, blue: 128.0/255, alpha: 0.18).setStroke()
        border.lineWidth = 1; border.stroke()
        var textY = sample.minY+10
        for lines in previewLines(width: max(1, sample.width-22)) {
            paint(lines, at: NSPoint(x: sample.minX+11, y: textY), lineHeight: 15.225)
            textY += CGFloat(lines.count)*15.225+3
        }
        let metadata = metaLayout(), top = sample.maxY+7
        let nameTop = top+(metadata.height-CGFloat(metadata.name.count)*metadata.nameLineHeight)/2
        paint(metadata.name, at: NSPoint(x: sample.minX+2, y: nameTop), lineHeight: metadata.nameLineHeight)
        if selected {
            hbIcon("check", size: 13, tint: colors[1]).draw(in:
                NSRect(x: sample.minX+2+metadata.nameWidth-13, y: top+(metadata.height-13)/2, width: 13, height: 13))
        }
        paint(metadata.tag, at: NSPoint(x: sample.maxX-2-metadata.tagWidth,
            y: top+(metadata.height-CGFloat(metadata.tag.count)*metadata.tagLineHeight)/2), lineHeight: metadata.tagLineHeight)
    }
}
