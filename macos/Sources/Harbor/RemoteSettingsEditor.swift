import AppKit
import HarborKit

/// Shared by the host form and live-session sheet. Invalid dimensions remain
/// editable and never reach either the connection or the encrypted Vault.
final class RemoteSettingsEditor: NSView, NSTextFieldDelegate {
    let resolution = NSPopUpButton(), depth = NSPopUpButton(), audio = NSPopUpButton(), clipboard = NSPopUpButton()
    let widthField = NSTextField(), heightField = NSTextField()
    private let error = NSTextField(wrappingLabelWithString:"")
    private var labels: [NSTextField] = [], boxes: [NSView] = []
    var onChange: ((RemoteDesktopSettings?) -> Void)?
    var onResize: (() -> Void)?
    private var vnc = false
    private var audioRequested = true
    private var lastValidCustomWidth = 1600, lastValidCustomHeight = 900
    private let sessionStyle: Bool
    private var clipButtons: [SSHFlowButton] = []
    private let audioSwitch = VSwitch(frame:.zero)
    private var previousHeight: CGFloat = 146
    override var isFlipped: Bool { true }
    init(session:Bool = false) {
        sessionStyle = session
        super.init(frame:.zero)
        resolution.addItems(withTitles:RemoteDesktopSettings.resolutions.map { var s = RemoteDesktopSettings(); s.resolution = $0; return s.resolutionLabel })
        depth.addItems(withTitles:[L("真彩色 (32-bit)"),L("增强色 (24-bit)"),L("高彩色 (16-bit)"),L("低带宽 (8-bit)")])
        audio.addItems(withTitles:[L("转发声音"),L("不转发")])
        clipboard.addItems(withTitles:RemoteDesktopSettings.Clipboard.allCases.map(\.label))
        let titles = [L("默认分辨率"),L("颜色质量"),L("自定义宽度 (px)"),L("自定义高度 (px)"),L("剪贴板转发方向"),L("声音转发")]
        for (index,control) in ([resolution,depth,widthField,heightField,clipboard,audio] as [NSControl]).enumerated() {
            let label = makeFormLabel(titles[index])
            labels.append(label); addSubview(label)
            let box = formField(control)
            boxes.append(box); addSubview(box)
            control.setAccessibilityIdentifier(["rd-resolution","rd-color","rd-custom-width","rd-custom-height","rd-clipboard","rd-audio"][index])
            control.target = self; control.action = #selector(changed)
        }
        widthField.delegate = self; heightField.delegate = self
        if session {
            for (index,policy) in RemoteDesktopSettings.Clipboard.allCases.enumerated() {
                let button = SSHFlowButton(policy.label,kind:.clipboard)
                button.setAccessibilityIdentifier("rd-clip-"+policy.rawValue)
                button.fire = { [weak self] in self?.clipboard.selectItem(at:index); self?.changed() }
                clipButtons.append(button); addSubview(button)
            }
            audioSwitch.target = self; audioSwitch.action = #selector(audioChanged)
            audioSwitch.setAccessibilityIdentifier("rd-audio-switch"); addSubview(audioSwitch)
        }
        error.font = .systemFont(ofSize:11); error.hbText = "red"; addSubview(error)
        fill(RemoteDesktopSettings(),vnc:false)
    }
    required init?(coder:NSCoder) { nil }
    var custom: Bool { resolution.indexOfSelectedItem == 5 }
    var requiredHeight: CGFloat {
        if sessionStyle {
            // End at the clipboard rows; HModal supplies the 13px gap to the
            // hint below. A visible error needs its own 6px gap and 32px row.
            return (custom ? 370 : 300) + (error.stringValue.isEmpty ? 0 : 38)
        }
        return (custom ? 216 : 146) + (error.stringValue.isEmpty ? 0 : 32)
    }
    var value: RemoteDesktopSettings? {
        var s = RemoteDesktopSettings()
        s.resolution = RemoteDesktopSettings.resolutions[max(0,resolution.indexOfSelectedItem)]
        s.colorDepth = RemoteDesktopSettings.depths[max(0,depth.indexOfSelectedItem)]
        s.clipboard = RemoteDesktopSettings.Clipboard.allCases[max(0,clipboard.indexOfSelectedItem)]
        s.audio = vnc ? audioRequested : audio.indexOfSelectedItem == 0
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
        self.vnc = vnc
        resolution.selectItem(at:RemoteDesktopSettings.resolutions.firstIndex(of:s.resolution) ?? 0)
        depth.selectItem(at:RemoteDesktopSettings.depths.firstIndex(of:s.colorDepth) ?? 0)
        clipboard.selectItem(at:RemoteDesktopSettings.Clipboard.allCases.firstIndex(of:s.clipboard) ?? 0)
        audioRequested = s.audio
        lastValidCustomWidth = (640...5120).contains(s.customWidth) ? s.customWidth : 1600
        lastValidCustomHeight = (480...2880).contains(s.customHeight) ? s.customHeight : 900
        audio.selectItem(at:s.audio && !vnc ? 0 : 1); audio.isEnabled = !vnc
        audioSwitch.setOn(s.audio && !vnc); audioSwitch.isEnabled = !vnc
        labels[5].stringValue = vnc ? L("VNC 不支持音频转发") : L("声音转发")
        widthField.stringValue = String(s.customWidth); heightField.stringValue = String(s.customHeight)
        error.stringValue = ""; invalidateIntrinsicContentSize(); needsLayout = true
    }
    func setVNC(_ vnc:Bool) {
        if !self.vnc { audioRequested = audio.indexOfSelectedItem == 0 }
        self.vnc = vnc; audio.isEnabled = !vnc; audioSwitch.isEnabled = !vnc
        audio.selectItem(at:!vnc && audioRequested ? 0 : 1); audioSwitch.setOn(!vnc && audioRequested)
        labels[5].stringValue = vnc ? L("VNC 不支持音频转发") : L("声音转发")
    }
    @objc private func audioChanged() { audioRequested = audioSwitch.isOn; audio.selectItem(at:audioSwitch.isOn ? 0 : 1); changed() }
    @objc private func changed() {
        let oldHeight = previousHeight
        let settings = value
        if custom, let settings {
            lastValidCustomWidth = settings.customWidth; lastValidCustomHeight = settings.customHeight
        }
        error.stringValue = settings == nil ? L("宽度须为 640–5120，高度须为 480–2880 的整数") : ""
        invalidateIntrinsicContentSize(); needsLayout = true
        onChange?(settings)
        previousHeight = requiredHeight
        if oldHeight != requiredHeight { onResize?() }
    }
    func controlTextDidChange(_ obj:Notification) { changed() }
    override var intrinsicContentSize: NSSize { NSSize(width:NSView.noIntrinsicMetric,height:requiredHeight) }
    override func layout() {
        super.layout()
        let gap:CGFloat = 12, col = max(1,(bounds.width-gap)/2)
        if sessionStyle {
            for i in 0..<6 { labels[i].isHidden = false; boxes[i].isHidden = false }
            let firstHeight = layoutFormLabel(labels[0], x: 0, y: 0, width: bounds.width); boxes[0].frame = NSRect(x:0,y:firstHeight+5,width:bounds.width,height:boxes[0].fittingSize.height)
            for i in 2...3 {
                labels[i].isHidden = !custom; boxes[i].isHidden = !custom
                let height = layoutFormLabel(labels[i], x: CGFloat(i-2)*(col+gap), y: 70, width: col)
                boxes[i].frame = NSRect(x:CGFloat(i-2)*(col+gap),y:75+height,width:col,height:boxes[i].fittingSize.height)
            }
            let y:CGFloat = custom ? 140 : 70
            let depthHeight = layoutFormLabel(labels[1], x: 0, y: y, width: bounds.width); boxes[1].frame = NSRect(x:0,y:y+depthHeight+5,width:bounds.width,height:boxes[1].fittingSize.height)
            let audioHeight = labels[5].intrinsicContentSize.height
            layoutFormLabel(labels[5], x: 0, y: y+91-audioHeight/2, width: max(1,bounds.width-56))
            boxes[5].isHidden = true; audioSwitch.frame = NSRect(x:bounds.width-38,y:y+80,width:38,height:22)
            layoutFormLabel(labels[4], x: 0, y: y+126, width: bounds.width); boxes[4].isHidden = true
            let clipWidth = max(1,(bounds.width-8)/2)
            for (index,button) in clipButtons.enumerated() {
                button.frame = NSRect(x:CGFloat(index%2)*(clipWidth+8),y:y+150+CGFloat(index/2)*44,width:clipWidth,height:36)
                button.selected = index == clipboard.indexOfSelectedItem
            }
            error.frame = NSRect(x:0,y:y+236,width:bounds.width,height:32); error.isHidden = error.stringValue.isEmpty
            return
        }
        for i in 0..<6 {
            let hide = (i == 2 || i == 3) && !custom
            labels[i].isHidden = hide; boxes[i].isHidden = hide
            let row = i/2 - (!custom && i>=4 ? 1 : 0)
            let x = i%2 == 0 ? 0 : col+gap, y = CGFloat(row)*70
            let height = layoutFormLabel(labels[i], x: x, y: y, width: col)
            boxes[i].frame = NSRect(x:x,y:y+height+5,width:col,height:boxes[i].fittingSize.height)
        }
        error.frame = NSRect(x:0,y:custom ? 210 : 140,width:bounds.width,height:32)
        error.isHidden = error.stringValue.isEmpty
    }
}
