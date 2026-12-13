import AppKit
import HarborKit

/// Shared by the host form and live-session sheet. Invalid dimensions remain
/// editable and never reach either the connection or the encrypted Vault.
final class RemoteSettingsEditor: NSView, NSTextFieldDelegate {
    let resolution = NSPopUpButton(), depth = NSPopUpButton(), audio = NSPopUpButton(), clipboard = NSPopUpButton()
    let widthField = NSTextField(), heightField = NSTextField()
    let videoMode = NSPopUpButton()
    private let error = NSTextField(wrappingLabelWithString:"")
    private var labels: [NSTextField] = [], boxes: [NSView] = []
    var onChange: ((RemoteDesktopSettings?) -> Void)?
    var onResize: (() -> Void)?
    private var vnc = false
    private var audioRequested = true
    private var rdpDepth = 32
    private var toolbarPinned = true
    private var lastValidCustomWidth = 1600, lastValidCustomHeight = 900
    private let sessionStyle: Bool
    private var clipButtons: [SSHFlowButton] = []
    private lazy var qualityTitle = modalSectionLabel(L("画质与带宽"))
    private let audioSwitch = VSwitch(frame:.zero)
    private lazy var audioRow = RemoteAudioSettingsRow(toggle: audioSwitch)
    private var previousHeight: CGFloat = 0
    private var preparingLayout = false, notifyingResize = false
    override var isFlipped: Bool { true }
    init(session:Bool = false) {
        sessionStyle = session
        super.init(frame:.zero)
        resolution.addItems(withTitles:RemoteDesktopSettings.resolutions.map { var s = RemoteDesktopSettings(); s.resolution = $0; return s.resolutionLabel })
        depth.addItems(withTitles:[L("真彩色 (32-bit)"),L("增强色 (24-bit)"),L("高彩色 (16-bit)"),L("低带宽 (8-bit)")])
        audio.addItems(withTitles:[L("转发声音"),L("不转发")])
        clipboard.addItems(withTitles:RemoteDesktopSettings.Clipboard.allCases.map(\.label))
        videoMode.addItems(withTitles:RemoteDesktopSettings.VideoMode.allCases.map(\.label))
        let titles = [L("默认分辨率"),L("颜色质量"),L("自定义宽度 (px)"),L("自定义高度 (px)"),L("剪贴板转发方向"),L("声音转发"),L("画面模式")]
        for (index,control) in ([resolution,depth,widthField,heightField,clipboard,audio,videoMode] as [NSControl]).enumerated() {
            let label = makeFormLabel(titles[index])
            labels.append(label); addSubview(label)
            let box = formField(control)
            boxes.append(box); addSubview(box)
            control.setAccessibilityIdentifier(["rd-resolution","rd-color","rd-custom-width","rd-custom-height","rd-clipboard","rd-audio","rd-video-mode"][index])
            control.target = self; control.action = #selector(changed)
        }
        widthField.delegate = self; heightField.delegate = self
        if session {
            addSubview(qualityTitle)
            labels[0].stringValue = L("显示分辨率")
            for (index,policy) in RemoteDesktopSettings.Clipboard.allCases.enumerated() {
                let button = SSHFlowButton(policy.label,kind:.clipboard)
                button.setAccessibilityIdentifier("rd-clip-"+policy.rawValue)
                button.fire = { [weak self] in self?.clipboard.selectItem(at:index); self?.changed() }
                clipButtons.append(button); addSubview(button)
            }
            audioSwitch.target = self; audioSwitch.action = #selector(audioChanged)
            audioSwitch.setAccessibilityIdentifier("rd-audio-switch"); addSubview(audioRow)
        }
        error.font = .systemFont(ofSize:11); error.hbText = "red"; addSubview(error)
        fill(RemoteDesktopSettings(),vnc:false)
    }
    required init?(coder:NSCoder) { nil }
    var custom: Bool { resolution.indexOfSelectedItem == 5 }
    var requiredHeight: CGFloat { geometry(width: bounds.width > 1 ? bounds.width : 474).height }

    /// HostForm places fields manually. Measure at its new content width
    /// before advancing its cursor, without reentering the parent's rebuild.
    @discardableResult
    func prepareLayout(width: CGFloat) -> CGFloat {
        preparingLayout = true
        setFrameSize(NSSize(width: width, height: frame.height))
        preparingLayout = false
        refreshHeight(notify: false)
        return requiredHeight
    }
    var value: RemoteDesktopSettings? {
        var s = RemoteDesktopSettings()
        s.resolution = RemoteDesktopSettings.resolutions[max(0,resolution.indexOfSelectedItem)]
        s.colorDepth = depth.selectedItem?.representedObject as? Int ?? 32
        s.clipboard = RemoteDesktopSettings.Clipboard.allCases[max(0,clipboard.indexOfSelectedItem)]
        s.audio = vnc ? audioRequested : audio.indexOfSelectedItem == 0
        s.toolbarPinned = toolbarPinned
        s.videoMode = RemoteDesktopSettings.VideoMode.allCases[max(0,videoMode.indexOfSelectedItem)]
        if custom {
            guard let w = Int(widthField.stringValue), let h = Int(heightField.stringValue), (640...5120).contains(w), (480...2880).contains(h) else { return nil }
            s.customWidth = w; s.customHeight = h
        } else {
            // Hidden draft text is not part of the selected resolution. Keep
            // it editable when Custom returns, but never send/save it now.
            s.customWidth = lastValidCustomWidth; s.customHeight = lastValidCustomHeight
        }
        return s
    }
    func fill(_ s:RemoteDesktopSettings,vnc:Bool) {
        self.vnc = vnc; toolbarPinned = s.toolbarPinned
        videoMode.selectItem(at:RemoteDesktopSettings.VideoMode.allCases.firstIndex(of:s.videoMode) ?? 0)
        resolution.selectItem(at:RemoteDesktopSettings.resolutions.firstIndex(of:s.resolution) ?? 0)
        rdpDepth = s.colorDepth
        configureDepths(preferred: s.colorDepth)
        clipboard.selectItem(at:RemoteDesktopSettings.Clipboard.allCases.firstIndex(of:s.clipboard) ?? 0)
        audioRequested = s.audio
        lastValidCustomWidth = (640...5120).contains(s.customWidth) ? s.customWidth : 1600
        lastValidCustomHeight = (480...2880).contains(s.customHeight) ? s.customHeight : 900
        audio.selectItem(at:s.audio && !vnc ? 0 : 1); audio.isEnabled = !vnc
        audioSwitch.setOn(s.audio && !vnc); audioSwitch.isEnabled = !vnc
        labels[5].stringValue = vnc ? L("VNC 不支持音频转发") : L("声音转发")
        if sessionStyle { audioRow.configure(vnc: vnc) }
        widthField.stringValue = String(s.customWidth); heightField.stringValue = String(s.customHeight)
        error.stringValue = ""; refreshHeight(notify: false)
    }
    func setVNC(_ vnc:Bool, notifyResize: Bool = true) {
        if !self.vnc {
            audioRequested = audio.indexOfSelectedItem == 0
            rdpDepth = depth.selectedItem?.representedObject as? Int ?? 32
        }
        self.vnc = vnc; audio.isEnabled = !vnc; audioSwitch.isEnabled = !vnc
        configureDepths(preferred: rdpDepth)
        audio.selectItem(at:!vnc && audioRequested ? 0 : 1); audioSwitch.setOn(!vnc && audioRequested)
        labels[5].stringValue = vnc ? L("VNC 不支持音频转发") : L("声音转发")
        if sessionStyle { audioRow.configure(vnc: vnc) }
        refreshHeight(notify: notifyResize)
    }
    private func configureDepths(preferred: Int) {
        let titles = [L("真彩色 (32-bit)"),L("增强色 (24-bit)"),L("高彩色 (16-bit)"),L("低带宽 (8-bit)")]
        depth.removeAllItems()
        for (value,title) in zip(RemoteDesktopSettings.depths,titles) where !vnc || value != 24 {
            depth.addItem(withTitle:title); depth.lastItem?.representedObject = value
        }
        depth.selectItem(at: depth.itemArray.firstIndex { $0.representedObject as? Int == preferred } ?? 0)
    }
    @objc private func audioChanged() { audioRequested = audioSwitch.isOn; audio.selectItem(at:audioSwitch.isOn ? 0 : 1); changed() }
    @objc private func changed() {
        let settings = value
        if custom, let settings {
            lastValidCustomWidth = settings.customWidth; lastValidCustomHeight = settings.customHeight
        }
        error.stringValue = settings == nil ? L("宽度须为 640–5120，高度须为 480–2880 的整数") : ""
        onChange?(settings)
        refreshHeight()
    }
    func controlTextDidChange(_ obj:Notification) { changed() }
    override var intrinsicContentSize: NSSize { NSSize(width:NSView.noIntrinsicMetric,height:requiredHeight) }
    private func refreshHeight(notify: Bool = true) {
        let height = requiredHeight, changed = abs(height - previousHeight) > 0.01
        previousHeight = height
        invalidateIntrinsicContentSize(); needsLayout = true
        if notify, changed, !notifyingResize {
            notifyingResize = true; onResize?(); notifyingResize = false
        }
    }
    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.width) > 0.01
        super.setFrameSize(newSize)
        if widthChanged, !preparingLayout, labels.count == 7 { refreshHeight() }
    }

    private struct Geometry {
        var labels = Array(repeating: NSRect.zero, count: 7)
        var boxes = Array(repeating: NSRect.zero, count: 7)
        var clips: [NSRect] = []
        var audio = NSRect.zero, error = NSRect.zero, quality = NSRect.zero
        var height: CGFloat = 0
    }
    private func geometry(width: CGFloat) -> Geometry {
        let width = max(1, width), gap: CGFloat = 12, col = max(1, (width-gap)/2)
        var result = Geometry()
        func caption(_ index: Int, x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
            labels[index].preferredMaxLayoutWidth = max(1, width)
            let height = ceil(labels[index].intrinsicContentSize.height)
            result.labels[index] = NSRect(x: x, y: y, width: width, height: height)
            return height
        }
        func field(_ index: Int, x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
            let h = caption(index, x: x, y: y, width: width)
            result.boxes[index] = NSRect(x: x, y: y+h+5, width: width, height: boxes[index].fittingSize.height)
            return result.boxes[index].maxY
        }
        func pair(_ left: Int, _ right: Int, y: CGFloat) -> CGFloat {
            max(field(left, x: 0, y: y, width: col), field(right, x: col+gap, y: y, width: col))
        }
        var bottom: CGFloat
        if sessionStyle {
            bottom = field(0, x: 0, y: 0, width: width)
            if custom { bottom = pair(2, 3, y: bottom+ModalLayout.bodySpacing) }
            if !vnc {
                let audioTop = bottom+ModalLayout.bodySpacing
                let rowHeight = audioRow.requiredHeight(width: width)
                result.audio = NSRect(x: 0, y: audioTop, width: width, height: rowHeight)
                bottom = result.audio.maxY
            }
            let clipTop = bottom+ModalLayout.bodySpacing
            let clipHeight = caption(4, x: 0, y: clipTop, width: width)
            // Adjacent block margins collapse: the label's5px bottom margin
            // and grid's4px top margin produce5px, separate from the body gap.
            let gridTop = clipTop+clipHeight+5, clipWidth = max(1, (width-8)/2)
            result.clips = (0..<4).map { index in
                NSRect(x: CGFloat(index%2)*(clipWidth+8), y: gridTop+CGFloat(index/2)*44, width: clipWidth, height: 36)
            }
            bottom = result.clips.last!.maxY
            result.quality = NSRect(x: 0, y: bottom+ModalLayout.bodySpacing, width: width, height: 16)
            bottom = field(1, x: 0, y: result.quality.maxY+ModalLayout.bodySpacing, width: width)
        } else {
            // The host's modal-stack separates rows by11px, and prioritizes
            // display/audio over clipboard/color quality.
            bottom = vnc ? field(0, x: 0, y: 0, width: width) : pair(0, 5, y: 0)
            if custom { bottom = pair(2, 3, y: bottom+11) }
            bottom = pair(4, 1, y: bottom+11)
        }
        if !vnc { bottom = field(6,x:0,y:bottom+(sessionStyle ? ModalLayout.bodySpacing : 11),width:width) }
        if !error.stringValue.isEmpty {
            error.preferredMaxLayoutWidth = width
            result.error = NSRect(x: 0, y: bottom+6, width: width, height: max(32, ceil(error.intrinsicContentSize.height)))
            bottom = result.error.maxY
        }
        result.height = bottom
        return result
    }
    override func layout() {
        super.layout()
        let geometry = geometry(width: bounds.width)
        for i in labels.indices {
            let hide = ((i == 2 || i == 3) && !custom) || ((sessionStyle || vnc) && i == 5) || (vnc && i == 6)
            labels[i].isHidden = hide
            boxes[i].isHidden = hide || (sessionStyle && i == 4)
            if !hide {
                labels[i].frame = labels[i].frame(forAlignmentRect: geometry.labels[i])
                if !boxes[i].isHidden { boxes[i].frame = geometry.boxes[i] }
            }
        }
        if sessionStyle {
            qualityTitle.frame = geometry.quality
            audioRow.isHidden = vnc
            audioRow.frame = geometry.audio
            for (index, button) in clipButtons.enumerated() {
                button.frame = geometry.clips[index]; button.selected = index == clipboard.indexOfSelectedItem
            }
        }
        error.frame = geometry.error
        error.isHidden = error.stringValue.isEmpty
    }
}
