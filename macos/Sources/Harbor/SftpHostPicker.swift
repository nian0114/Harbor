import AppKit
import CoreText
import HarborKit

private enum SftpPickerFonts {
    static let columns = make(size:11,weight:650)
    static let counter = make(size:11.5,weight:600)
    static let name = make(size:12.5,weight:600)
    static let group = make(size:10.5,weight:600)
    private static func make(size:CGFloat,weight:Int)->NSFont {
        // Named system weights round 650 to 700 and Latin semibold to 590.
        // Use explicit axes so text and CJK fallback retain the CSS weight.
        let descriptor = NSFont.systemFont(ofSize:size).fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue:kCTFontVariationAttribute as String):
                [NSNumber(value:0x77676874):weight]])
        return NSFont(descriptor:descriptor,size:size) ?? .systemFont(ofSize:size,weight:.semibold)
    }
}

/// The unconnected pane shares the browser's 54/40/25pt header slots and
/// 32pt row pitch. Filtering rebuilds only rows, never the native field editor.
final class SftpHostPicker: NSView, NSTextFieldDelegate {
    struct Target {
        let id: String?, name: String, subtitle: String, group: String, os: String
    }
    let search = NSTextField()
    let searchBox = SftpPickerSearch()
    let scroll = NSScrollView()
    private let document = FlippedView()
    private let heading: NSTextField
    private let slot = SftpPickerSlot()
    private let columns = NSView()
    private let hostLabel = NSTextField(labelWithString: L("主机"))
    private let groupLabel = NSTextField(labelWithString: L("分组"))
    private let hint = NSTextField(labelWithString: L("选择两端后可双栏互传 · 双击文件开始传输"))
    private let hintIcon = NSImageView()
    private let hintBox = NSView()
    private let empty = FlippedView()
    private let emptyTitle = NSTextField(labelWithString: L("没有匹配的主机"))
    private let emptyDetail = NSTextField(labelWithString: L("试试 IP、用户名或分组"))
    private let emptyIcon = NSImageView()
    private let emptyOutline = CAShapeLayer()
    private let hintLine = NSView()
    private let clearEmpty = HBtn(L("清除过滤"), sm: true)
    private var rows: [Int: SftpHostRow] = [:]
    private let rowStride: CGFloat = 32
    private var targets: [Target] = []
    private(set) var visibleTargets: [Target] = []
    private let side: Int
    var onPick: ((String?) -> Void)?
    override var isFlipped: Bool { true }

    init(side: Int) {
        self.side = side
        heading = InheritingTextField(labelWithString: L("选择主机") + " · " + (side == 0 ? L("左栏") : L("右栏")))
        super.init(frame: .zero)
        setAccessibilityIdentifier("sftp-picker-\(side)")
        wantsLayer = true; layer?.hbBg = "content"
        heading.font = .systemFont(ofSize: 13.5, weight: .bold); heading.hbText = "inherit"
        heading.lineBreakMode = .byTruncatingTail
        [slot, heading, searchBox, columns, scroll, hintBox].forEach { addSubview($0) }
        for label in [hostLabel, groupLabel] {
            label.font = SftpPickerFonts.columns
            label.attributedStringValue = NSAttributedString(string:label.stringValue, attributes:[
                .font:label.font!, .kern:0.22, .foregroundColor:Theme.dyn("text3")])
            columns.addSubview(label)
        }
        columns.setAccessibilityIdentifier("sftp-picker-columns-\(side)")
        searchBox.setAccessibilityIdentifier("sftp-selfilterbox-\(side)")
        search.isBordered = false; search.drawsBackground = false; search.focusRingType = .none
        search.font = .systemFont(ofSize: 13); search.hbText = "text"
        search.placeholderAttributedString = NSAttributedString(string: L("搜索主机 / 用户 / 分组…"),
            attributes: [.font: search.font!, .foregroundColor: Theme.dyn("text3")])
        search.setAccessibilityIdentifier("sftp-selfilter-\(side)")
        search.delegate = self; search.target = self; search.action = #selector(filterChanged)
        searchBox.addSubview(search); searchBox.entry = search
        searchBox.clear.setAccessibilityIdentifier("sftp-picker-clear-\(side)")
        searchBox.count.setAccessibilityIdentifier("sftp-picker-count-\(side)")
        searchBox.clear.target = self; searchBox.clear.action = #selector(clearFilter)
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.documentView = document; document.setAccessibilityIdentifier("sftp-hostlist-\(side)")
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateRows),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        emptyTitle.font = .systemFont(ofSize: 12); emptyTitle.hbText = "text3"; emptyTitle.alignment = .center
        emptyDetail.font = .systemFont(ofSize: 11.5); emptyDetail.hbText = "text3"; emptyDetail.alignment = .center
        emptyIcon.image = hbIcon("search", size: 13, tint: Theme.dyn("text3"))
        empty.wantsLayer = true; emptyOutline.fillColor = nil; emptyOutline.lineWidth = 1
        emptyOutline.lineDashPattern = [3,2]; empty.layer?.addSublayer(emptyOutline)
        empty.layer?.hbBgResolver = { [weak self] in
            self?.emptyOutline.strokeColor = Theme.c("line-strong").color.cgColor
            return NSColor.clear.cgColor
        }
        [emptyIcon,emptyTitle,emptyDetail,clearEmpty].forEach { empty.addSubview($0) }
        clearEmpty.style = .ghost; clearEmpty.usesMeasuredContent = true
        clearEmpty.contentFontOverride = NotificationTypography.buttonFont
        clearEmpty.usesGrayscaleText = true
        clearEmpty.setAccessibilityIdentifier("sftp-picker-empty-clear-\(side)")
        empty.setAccessibilityIdentifier("sftp-picker-empty-\(side)")
        clearEmpty.onTap = { [weak self] in self?.clearFilter() }
        document.addSubview(empty)
        hint.font = .systemFont(ofSize: 11.5); hint.hbText = "text3"
        hint.lineBreakMode = .byTruncatingTail; hint.toolTip = hint.stringValue
        hint.setAccessibilityIdentifier("sftp-selection-hint-\(side)")
        hintBox.wantsLayer = true
        hintBox.layer?.hbBg = "subtle"
        hintIcon.image = hbIcon("info", size: 13, tint: Theme.dyn("text3"))
        hintLine.wantsLayer = true; hintLine.layer?.hbBg = "line"
        hintBox.addSubview(hintIcon); hintBox.addSubview(hint); hintBox.addSubview(hintLine)
        reload()
    }
    required init?(coder: NSCoder) { nil }
    private lazy var hostRefresh = VisiblePageRefresh(isVisible: { [weak self] in
        self?.isHiddenOrHasHiddenAncestor == false
    }, refresh: { [weak self] in self?.reload() })
    func invalidateHosts() { hostRefresh.invalidate() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); hostRefresh.resume() }
    override func viewDidUnhide() { super.viewDidUnhide(); hostRefresh.resume() }
    override func viewDidHide() { super.viewDidHide(); hostRefresh.suspend() }
    func reload() {
        let store = HostStore(); store.reload()
        targets = [.init(id: nil, name: "Local · " + NSHomeDirectory(), subtitle: L("本机文件系统"), group: L("本地"), os: "local")]
        targets += store.hosts.filter { HostRoutes.isSSH($0) }.map {
            .init(id: $0.id, name: $0.label,
                  subtitle: "ssh · \($0.user.isEmpty ? "" : $0.user + "@")\($0.address):\($0.port > 0 ? $0.port : 22)" + ($0.user.isEmpty ? " · " + L("连接时输入") : ""),
                  group: $0.group, os: $0.os.isEmpty || $0.os == "auto" ? "generic" : $0.os)
        }
        filterChanged()
    }
    func reset() { search.stringValue = ""; reload() }
    @objc private func clearFilter() {
        search.stringValue = ""; filterChanged(); window?.makeFirstResponder(search)
    }
    @objc private func filterChanged() {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        visibleTargets = targets.filter { query.isEmpty || ($0.name + " " + $0.subtitle + " " + $0.group)
            .range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        rows.values.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        searchBox.count.stringValue = "\(visibleTargets.count)/\(targets.count)"
        searchBox.clear.isHidden = query.isEmpty
        empty.isHidden = !visibleTargets.isEmpty
        scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
        updateRows()
        needsLayout = true; searchBox.needsLayout = true
    }

    @objc private func updateRows() {
        let viewport = scroll.contentView.bounds
        let start = max(0, Int(floor(viewport.minY / rowStride)) - 2)
        let end = min(visibleTargets.count, Int(ceil(viewport.maxY / rowStride)) + 2)
        let range = start..<max(start, end)
        for index in rows.keys where !range.contains(index) {
            rows.removeValue(forKey: index)?.removeFromSuperview()
        }
        for index in range {
            let frame = NSRect(x: 6, y: CGFloat(index) * rowStride,
                               width: max(0, document.bounds.width - 12), height: 30)
            if let row = rows[index] {
                if row.frame != frame { row.frame = frame }
                continue
            }
            let target = visibleTargets[index]
            let row = SftpHostRow(target)
            row.setAccessibilityIdentifier(target.id == nil ? "sftp-local-\(side)" : "sftp-host-\(side)")
            row.identifier = target.id.map { NSUserInterfaceItemIdentifier($0) }
            row.onTap = { [weak self] in self?.onPick?(target.id) }
            row.frame = frame
            rows[index] = row
            document.addSubview(row)
        }
    }
    func controlTextDidChange(_ notification: Notification) { filterChanged() }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); needsLayout = true }
    override func layout() {
        super.layout()
        slot.frame = NSRect(x: 16, y: 12, width: 30, height: 30)
        layoutSingleLineField(heading, in: NSRect(x: 56, y: 0, width: max(0, bounds.width-72), height: 54))
        searchBox.frame = NSRect(x: 0, y: 54, width: bounds.width, height: 40)
        columns.frame = NSRect(x: 0, y: 94, width: bounds.width, height: 25)
        // The columns' CSS line box has 6pt above and 5pt below it. This
        // unflipped container measures its line's origin from the bottom.
        layoutSingleLineField(hostLabel, in: NSRect(x: 16, y: 5, width: 100, height: 14))
        let groupWidth = groupLabel.intrinsicContentSize.width
        layoutSingleLineField(groupLabel, in: NSRect(x: bounds.width-38-groupWidth, y: 5, width: groupWidth, height: 14))
        let footerHeight: CGFloat = 37
        hintBox.frame = NSRect(x: 0, y: max(119, bounds.height-footerHeight), width: bounds.width, height: footerHeight)
        hintLine.frame = NSRect(x:0,y:footerHeight-1,width:bounds.width,height:1)
        hintIcon.frame = NSRect(x: 16, y: 13.5, width: 13, height: 13)
        layoutSingleLineField(hint, in: NSRect(x: 35, y: 12, width: max(0, bounds.width-51), height: 16))
        scroll.frame = NSRect(x: 0, y: 119, width: bounds.width, height: max(0, hintBox.frame.minY-119))
        scroll.tile()
        // The overlay clip aligns its frame/bounds to backing pixels. Its
        // rounded contentSize must not widen one logical pane and shrink the
        // other when an even window gives both panes a half-point width.
        let width = scroll.bounds.width
        // Keep the prototype's 17/16pt CJK text slots. The small button uses
        // its resolved font's natural line box, including shorter Latin text.
        let titleHeight = max(17, ceil(emptyTitle.intrinsicContentSize.height))
        let detailHeight = max(16, ceil(emptyDetail.intrinsicContentSize.height))
        let buttonSize = clearEmpty.paddedContentSize
        let emptyHeight = 46+13+titleHeight+detailHeight+buttonSize.height+18
        let height = visibleTargets.isEmpty ? emptyHeight + 16 : CGFloat(visibleTargets.count) * rowStride + 6
        document.frame = NSRect(x: 0, y: 0, width: width, height: height)
        updateRows()
        empty.frame = NSRect(x: 12, y: 4, width: max(0,width-24), height: emptyHeight)
        emptyOutline.path = empty.bounds.width > 1 ? CGPath(roundedRect: empty.bounds.insetBy(dx:0.5,dy:0.5),cornerWidth:10,cornerHeight:10,transform:nil) : nil
        emptyOutline.strokeColor = Theme.c("line-strong").color.cgColor
        var y:CGFloat = 23
        emptyIcon.frame = NSRect(x:empty.bounds.midX-6.5,y:y,width:13,height:13); y += 19
        layoutSingleLineField(emptyTitle,in:NSRect(x:13,y:y,width:max(0,empty.bounds.width-26),height:titleHeight)); y += titleHeight+6
        layoutSingleLineField(emptyDetail,in:NSRect(x:13,y:y,width:max(0,empty.bounds.width-26),height:detailHeight)); y += detailHeight+6
        clearEmpty.frame = NSRect(x:(empty.bounds.width-buttonSize.width)/2,y:y,width:buttonSize.width,height:buttonSize.height)
    }
}

final class SftpPickerSearch: ModalFieldBox {
    weak var entry: NSTextField?
    let count = NSTextField(labelWithString: "")
    let clear = SftpPickerClearButton()
    private let icon = NSImageView()
    private let countBox = NSView()
    private let line = NSView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        focusCornerRadius = 0; focusRingAlpha = 0; layer?.borderWidth = 0
        count.font = SftpPickerFonts.counter; count.hbText = "text2"; count.alignment = .center
        countBox.wantsLayer = true; countBox.layer?.cornerRadius = 10
        countBox.layer?.hbBg = "btn"
        countBox.addSubview(count)
        clear.toolTip = L("清除过滤"); clear.setAccessibilityLabel(L("清除过滤"))
        icon.image = hbIcon("search",size:18,tint:Theme.dyn("text3"))
        line.wantsLayer = true
        [icon,countBox,clear,line].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        layer?.hbBg = isInputFocused ? "card" : "content"
        line.layer?.hbBg = isInputFocused ? "blue" : "line"
        icon.image = hbIcon("search",size:18,tint:Theme.dyn(isInputFocused ? "blue" : "text3"))
        line.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        // Exclude the bottom 1pt rule when centering the search contents.
        // This wrapper is unflipped, so its content begins above y=1.
        let content = NSRect(x:0,y:1,width:bounds.width,height:max(0,bounds.height-1))
        icon.frame = NSRect(x: 16, y: content.midY-9, width: 18, height: 18)
        let trailing: CGFloat = clear.isHidden ? 16 : 46
        let width = count.attributedStringValue.size().width+16
        // The 11.5pt CSS counter has a 13pt line box and 2pt vertical padding.
        let countHeight: CGFloat = 17
        countBox.frame = NSRect(x: bounds.width-trailing-width, y: content.midY-countHeight/2, width: width, height: countHeight)
        layoutSingleLineField(count, in: countBox.bounds)
        clear.frame = NSRect(x: bounds.width-38, y: content.midY-11, width: 22, height: 22)
        if let entry {
            layoutSingleLineField(entry,in:NSRect(x:42,y:content.minY,width:max(0,countBox.frame.minX-50),height:content.height))
            // At 1x AppKit expands a fractional field-editor frame to whole
            // backing pixels. Align both edges to avoid a text baseline jump.
            let aligned = backingAlignedRect(entry.frame,options:.alignAllEdgesNearest)
            entry.frame.origin.y = aligned.minY
            entry.frame.size.height = aligned.height
        }
    }
}

/// The picker clear action has a different glyph and color role from navigation.
final class SftpPickerClearButton: FocusVisibleButton, TactileTarget {
    var tactileStyle: TactileStyle { .icon }
    private var hovered = false
    private lazy var colors = ControlColorMotion(in:self)
    init() {
        super.init(frame:.zero)
        title = ""; isBordered = false; wantsLayer = true
        layer?.cornerRadius = 6
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false); return NSColor.clear.cgColor }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
        restyle(animated:false)
    }
    required init?(coder:NSCoder) { nil }
    override func mouseEntered(with event:NSEvent) { hovered = true; restyle(animated:true) }
    override func mouseExited(with event:NSEvent) { hovered = false; restyle(animated:true) }
    private func restyle(animated:Bool) {
        let over = hovered && isEnabled
        colors.set([over ? Theme.btn.color : .clear,Theme.dyn(over ? "text" : "text3")],animated:animated)
    }
    override func draw(_ dirtyRect:NSRect) {
        let palette = colors.colors
        guard palette.count == 2 else { return }
        palette[0].setFill(); NSBezierPath(roundedRect:bounds,xRadius:6,yRadius:6).fill()
        hbIcon("x",size:13,tint:palette[1]).draw(in:NSRect(x:(bounds.width-13)/2,y:(bounds.height-13)/2,width:13,height:13))
    }
}

private final class SftpPickerSlot: NSView {
    override func draw(_ dirtyRect: NSRect) {
        Theme.dyn("tableHead").setFill()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5,dy: 0.5), xRadius: 8,yRadius: 8)
        path.fill(); Theme.c("line-strong").color.setStroke()
        path.setLineDash([3,2],count:2,phase:0); path.stroke()
        hbIcon("plus",size:13,tint:Theme.dyn("text3")).draw(in:NSRect(x:(bounds.width-13)/2,y:(bounds.height-13)/2,width:13,height:13))
    }
}

final class SftpHostRow: FocusVisibleButton {
    let name = InheritingTextField(labelWithString: ""), subtitle = NSTextField(labelWithString: "")
    private let groupBadge = NSTextField(labelWithString: "")
    private let tile = NSView()
    private let tagBox = NSView()
    private var arrowFrame = NSRect.zero
    private var hovered = false
    private var inputFocused = false
    private let focusHalo = CALayer()
    private lazy var colors = ControlColorMotion(in:self)
    private lazy var focusColors: ControlColorMotion = {
        let motion = ControlColorMotion(in:self,duration:0.2)
        motion.onUpdate = { [weak self] in self?.paintFocusHalo() }
        return motion
    }()
    override var isFlipped: Bool { true }
    init(_ target: SftpHostPicker.Target) {
        super.init(frame: .zero)
        let style = osTile(target.os)
        tile.wantsLayer = true; tile.layer?.cornerRadius = 5; tile.layer?.backgroundColor = style.bg.color.cgColor
        // The later .os-ico .ic rule wins over the compact selector's 11pt
        // declaration: the effective prototype glyph is 20pt, centered in18pt.
        let glyph = NSImageView(frame: NSRect(x: -1,y: -1,width: 20,height: 20))
        glyph.image = hbIcon(style.icon,size:20,tint:.white); tile.addSubview(glyph)
        title = ""; isBordered = false; wantsLayer = true; focusRingType = .none
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        focusHalo.name = "sftp-target-focus-halo"; focusHalo.borderWidth = 3; focusHalo.cornerRadius = 10
        layer?.addSublayer(focusHalo)
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false); return NSColor.clear.cgColor }
        name.stringValue = target.name; subtitle.stringValue = target.subtitle; groupBadge.stringValue = target.group
        name.toolTip = target.name; subtitle.toolTip = target.subtitle; groupBadge.toolTip = target.group
        name.font = SftpPickerFonts.name; name.hbText = "inherit"
        subtitle.font = .systemFont(ofSize:11); subtitle.hbText = "text3"
        for label in [name,subtitle,groupBadge] { label.lineBreakMode = .byTruncatingTail; label.maximumNumberOfLines = 1 }
        groupBadge.font = SftpPickerFonts.group; groupBadge.alignment = .center
        groupBadge.attributedStringValue = Self.badgeTitle(target.group, font: groupBadge.font!)
        groupBadge.hbText = "bluePillFg"; tagBox.wantsLayer = true; tagBox.layer?.cornerRadius = 6
        tagBox.layer?.hbBg = "bluePillBg"
        tagBox.isHidden = target.group.isEmpty; tagBox.addSubview(groupBadge)
        [tile,name,subtitle,tagBox].forEach { addSubview($0) }
        setAccessibilityLabel([target.name,target.subtitle,target.group].filter { !$0.isEmpty }.joined(separator:" · "))
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
        restyle(animated:false)
    }
    required init?(coder: NSCoder) { nil }
    private static func badgeTitle(_ text: String, font: NSFont) -> NSAttributedString {
        let title = NSMutableAttributedString(string: text, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(title)
        for item in CTLineGetGlyphRuns(line) as NSArray {
            let run = item as! CTRun
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let fallback = attrs[kCTFontAttributeName] as! CTFont
            let name = CTFontCopyPostScriptName(fallback) as String
            // The prototype names PingFang in its body font stack. AppKit's
            // compact UI variant uses shorter line metrics for the same text.
            let named = name.replacingOccurrences(of: ".PingFangUIText", with: "PingFang")
                .replacingOccurrences(of: ".PingFangUIDisplay", with: "PingFang")
            guard named != name, let face = NSFont(name: named, size: font.pointSize) else { continue }
            let range = CTRunGetStringRange(run)
            title.addAttribute(.font, value: face, range: NSRange(location: range.location, length: range.length))
        }
        return title
    }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { inputFocused = true; restyle(animated:true) }
        return accepted
    }
    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { inputFocused = false; restyle(animated:true) }
        return accepted
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { inputFocused = false; restyle(animated:false); ViewEntrance.cancel(in:self) }
    }
    override func keyDown(with event: NSEvent) {
        if [36,76,49].contains(event.keyCode) { performClick(nil) } else { super.keyDown(with:event) }
    }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); needsLayout = true }
    override func layout() {
        super.layout()
        tile.frame = NSRect(x:9,y:6,width:18,height:18)
        arrowFrame = NSRect(x:bounds.width-22,y:8.5,width:13,height:13)
        layer?.shadowPath = CGPath(roundedRect:bounds,cornerWidth:7,cornerHeight:7,transform:nil)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        focusHalo.frame = bounds.insetBy(dx:-3,dy:-3)
        CATransaction.commit()
        let line = CTLineCreateWithAttributedString(groupBadge.attributedStringValue)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let tagHeight = ascent.rounded() + descent.rounded() + 4
        // Keep a fitting tag at its natural width. Only an extreme value that
        // exceeds the whole remaining row is clipped; its full text stays in AX.
        let tagWidth = tagBox.isHidden ? 0 : min(max(0,bounds.width-65),groupBadge.attributedStringValue.size().width+14)
        tagBox.frame = NSRect(x:arrowFrame.minX-8-tagWidth,y:(bounds.height-tagHeight)/2,width:tagWidth,height:tagHeight)
        layoutSingleLineField(groupBadge,in:NSRect(x:7,y:0,width:max(0,tagBox.bounds.width-14),height:tagBox.bounds.height))
        // Attributed labels retain NSTextFieldCell's text-container padding in
        // addition to their alignment-rect bearings. Keep that drawing space
        // inside the pill, without adding it to the pill's visual width.
        let textWidth = groupBadge.attributedStringValue.size().width
        let cellPadding = max(0,(groupBadge.cell?.cellSize.width ?? textWidth)-textWidth)
        let labelWidth = max(0,tagWidth-14)+cellPadding
        groupBadge.frame.origin.x = (tagWidth-labelWidth)/2
        groupBadge.frame.size.width = labelWidth
        let end = tagBox.isHidden ? arrowFrame.minX-8 : tagBox.frame.minX-8
        let metaWidth = max(0,end-35)
        let nameWidth = min(name.attributedStringValue.size().width,metaWidth*0.62)
        layoutSingleLineField(name,in:NSRect(x:35,y:0,width:nameWidth,height:30))
        let nameRect = name.alignmentRect(forFrame:name.frame)
        let baseline = nameRect.minY + name.firstBaselineOffsetFromTop
        let subHeight = subtitle.intrinsicContentSize.height
        subtitle.frame = subtitle.frame(forAlignmentRect:NSRect(x:35+nameWidth+8,y:baseline-subtitle.firstBaselineOffsetFromTop,
            width:max(0,metaWidth-nameWidth-8),height:subHeight))
    }
    override func mouseEntered(with event:NSEvent) {
        hovered = true; restyle(animated:true)
    }
    override func mouseExited(with event:NSEvent) {
        hovered = false; restyle(animated:true)
    }
    private func restyle(animated:Bool) {
        let focused = inputFocused && isEnabled
        colors.set([hovered ? Theme.dyn("card") : .clear,
                    focused ? Theme.blue.color : hovered ? Theme.c("line-strong").color : .clear],animated:animated)
        let ring = Theme.c("accent-ring")
        focusColors.set([ring.color.withAlphaComponent(focused ? ring.a : 0)],animated:animated)
        paintFocusHalo()
        guard let layer else { return }
        let from = (layer.presentation() ?? layer).shadowColor
        let shadow = vSurfaceShadow(flipped: isFlipped)
        if !hovered || focused { shadow.shadowColor = (shadow.shadowColor as? NSColor)?.withAlphaComponent(0) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        self.shadow = shadow
        layer.shadowColor = (shadow.shadowColor as? NSColor)?.cgColor
        layer.shadowOpacity = 1; layer.shadowRadius = shadow.shadowBlurRadius; layer.shadowOffset = shadow.shadowOffset
        CATransaction.commit()
        if animated,window?.isVisible == true,!ViewEntrance.reduceMotion {
            let fade = CABasicAnimation(keyPath:"shadowColor"); fade.fromValue = from; fade.toValue = layer.shadowColor
            fade.duration = 0.2; fade.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(fade,to:layer,key:"harbor-sftp-target-shadow")
        } else { layer.removeAnimation(forKey:"harbor-sftp-target-shadow") }
        needsDisplay = true
    }
    private func paintFocusHalo() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        focusHalo.borderColor = focusColors.colors.first?.cgColor
        CATransaction.commit()
    }
    override func draw(_ dirtyRect:NSRect) {
        let path = NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),xRadius:6.5,yRadius:6.5)
        let palette = colors.colors
        guard palette.count == 2 else { return }
        palette[0].setFill(); path.fill(); palette[1].setStroke(); path.stroke()
        // The child arrow has no CSS color transition; only its container
        // interpolates background and border colors.
        hbIcon("chev",size:13,tint:Theme.dyn(hovered ? "blue" : "text3")).draw(in:arrowFrame)
    }
}
