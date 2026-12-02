import AppKit
import HarborKit

/// The dimmer covers the body below the titlebar; only the drawer moves. Its model frame stays
/// right-aligned so resizing and early dismissal never inherit an animated x.
final class HostDrawerOverlay: NSView {
    let drawer: HostDrawer
    let scrim = NSView()
    var onClose: (() -> Void)?
    private var closeObserver: NSObjectProtocol?

    init(drawer: HostDrawer, frame: NSRect) {
        self.drawer = drawer
        super.init(frame: frame)
        setAccessibilityIdentifier("host-drawer-overlay")
        autoresizingMask = [.width, .height]
        wantsLayer = true; layer?.masksToBounds = true
        scrim.setAccessibilityIdentifier("drawer-scrim")
        scrim.wantsLayer = true
        scrim.layer?.backgroundColor = Theme.RGBA(0x0f1626, 0.28).color.cgColor
        scrim.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(dismiss)))
        addSubview(scrim); addSubview(drawer)
        positionDrawer()
    }
    required init?(coder: NSCoder) { nil }
    deinit { if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) } }
    func startEntrance(reduceMotion: Bool = ViewEntrance.reduceMotion) {
        stopEntrance()
        if !reduceMotion {
            // The modal root fades as a whole, including the moving child.
            // .modal.drawer wins over the later, less-specific .drawer rule.
            ViewEntrance.show(self, duration: 0.18, key: "drawer-backdrop",
                timingFunction: CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1))
        }
        drawer.startEntrance(reduceMotion: reduceMotion)
    }
    func stopEntrance() {
        ViewEntrance.cancel(in: self)
        drawer.stopEntrance()
    }
    @objc private func dismiss() { onClose?() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        if let window {
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { [weak self] _ in self?.stopEntrance(); self?.onClose?() }
        } else { stopEntrance() }
    }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size); positionDrawer()
    }
    override func layout() { super.layout(); positionDrawer() }
    private func positionDrawer() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        scrim.frame = bounds
        let width = min(400, max(0, bounds.width * 0.92))
        drawer.frame = NSRect(x: bounds.maxX - width, y: bounds.minY, width: width, height: bounds.height)
        CATransaction.commit()
    }
}
