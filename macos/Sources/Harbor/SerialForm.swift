import AppKit
import HarborKit

final class SerialForm: NSStackView {
    override var isFlipped: Bool { true }
    private let discover: () -> [String]
    private var paths: [String] = []
    private var available = Set<String>()
    let device = NSPopUpButton(), baud = NSPopUpButton(), bits = NSPopUpButton()
    let parity = NSPopUpButton(), stops = NSPopUpButton(), flow = NSPopUpButton()
    let errorLabel = NSTextField(wrappingLabelWithString:"")
    init(discover: @escaping () -> [String] = { SerialConfiguration.devices() }) {
        self.discover = discover
        super.init(frame:.zero)
        orientation = .vertical; alignment = .leading; spacing = 13
        func field(_ title: String, _ control: NSPopUpButton, _ id: String) -> NSView {
            control.setAccessibilityIdentifier(id)
            return formLabeledGroup(title,input:formField(control))
        }
        func append(_ row: NSView) {
            row.translatesAutoresizingMaskIntoConstraints = false
            addArrangedSubview(row); row.widthAnchor.constraint(equalTo:widthAnchor).isActive = true
        }
        append(field(L("串口设备"),device,"serial-device"))
        baud.addItems(withTitles:SerialConfiguration.baudRates.map(String.init)); baud.selectItem(withTitle:"115200")
        bits.addItems(withTitles:["5","6","7","8"]); bits.selectItem(withTitle:"8")
        stops.addItems(withTitles:["1","2"])
        parity.addItems(withTitles:[L("无校验"),L("偶校验"),L("奇校验")])
        flow.addItems(withTitles:[L("无流控"),"RTS/CTS","XON/XOFF"])
        append(formRow(field(L("波特率"),baud,"serial-baud"),field(L("数据位"),bits,"serial-bits")))
        append(formRow(field(L("校验位"),parity,"serial-parity"),field(L("停止位"),stops,"serial-stops")))
        append(field(L("流控"),flow,"serial-flow"))
        errorLabel.font = .systemFont(ofSize:12); errorLabel.hbText = "red"
        errorLabel.setAccessibilityIdentifier("serial-error"); append(errorLabel)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    var configuration: SerialConfiguration? {
        guard paths.indices.contains(device.indexOfSelectedItem),available.contains(paths[device.indexOfSelectedItem]),
              let baud = Int(baud.titleOfSelectedItem ?? ""),let bits = Int(bits.titleOfSelectedItem ?? ""),
              let stops = Int(stops.titleOfSelectedItem ?? "") else { return nil }
        var result = SerialConfiguration(device:paths[device.indexOfSelectedItem])
        result.baud = baud; result.dataBits = bits; result.stopBits = stops
        result.parity = parity.indexOfSelectedItem; result.flow = flow.indexOfSelectedItem
        return result.isValid ? result : nil
    }
    @objc func refresh() {
        let selected = paths.indices.contains(device.indexOfSelectedItem) ? paths[device.indexOfSelectedItem] : nil
        available = Set(discover()); paths = available.sorted()
        if let selected,!available.contains(selected) { paths.insert(selected,at:0) }
        device.removeAllItems()
        device.addItems(withTitles:paths.isEmpty ? [L("未发现串口设备")] : paths.map { available.contains($0) ? $0 : $0 + " · " + L("已断开") })
        if let selected,let index = paths.firstIndex(of:selected) { device.selectItem(at:index) }
        device.isEnabled = !paths.isEmpty
        errorLabel.stringValue = paths.isEmpty ? L("未发现串口设备") : ""
    }
    static func present(in window: MainWindow) {
        guard window.attachedSheet == nil else { return }
        let modal = HModal(title:L("串口终端"),icon:"plug")
        let form = SerialForm(); modal.addBody(form)
        modal.addFootBtn(L("刷新"),onClick:{ [weak modal] in form.refresh(); modal?.refitToContent() })
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("连接"),style:.primary,accept:true,onClick:{ [weak window,weak modal] in
            guard let window,let modal else { return }
            guard let config = form.configuration else {
                form.errorLabel.stringValue = L("请选择可用的串口设备"); return
            }
            if let error = window.openSerial(config) {
                form.errorLabel.stringValue = L("无法打开串口") + ": " + error
                modal.refitToContent(); return
            }
            modal.dismiss(true,afterDismiss:{ [weak window] in window?.restoreFocusToTab() })
        })
        modal.present(kind:"serial",in:window) { _ in }

    }
}
