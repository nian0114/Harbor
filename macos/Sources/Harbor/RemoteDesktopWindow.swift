import AppKit

/// Owns presentation only. Returning the existing view must never disconnect
/// the desktop, recreate the tunnel, or close a different selected tab.
final class RemoteDesktopWindow: NSWindow, NSWindowDelegate {
    var onReturn: (() -> Void)?
    var onEnterFullscreen: (() -> Void)?
    private var returning = false
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    init(screen:NSScreen?,title:String) {
        super.init(contentRect:screen?.visibleFrame ?? NSRect(x:0,y:0,width:1400,height:900),styleMask:[.titled,.closable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        self.title = title; isReleasedWhenClosed = false; delegate = self
        titleVisibility = .hidden; titlebarAppearsTransparent = true
        collectionBehavior = [.fullScreenPrimary]
        acceptsMouseMovedEvents = true
        if let screen { setFrame(screen.visibleFrame,display:false) }
    }
    func returnToTab() {
        guard !returning, attachedSheet == nil else { return }
        returning = true
        if styleMask.contains(.fullScreen) { toggleFullScreen(nil) }
        else { onReturn?() }
    }
    func windowDidExitFullScreen(_ notification:Notification) { onReturn?() }
    func windowDidEnterFullScreen(_ notification:Notification) { onEnterFullscreen?() }
    func windowDidFailToEnterFullScreen(_ window:NSWindow) { onReturn?() }
    func windowShouldClose(_ sender:NSWindow) -> Bool { returnToTab(); return false }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.keyCode == 53, event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty, attachedSheet == nil {
            if VMenu.isOpen(in:self) { VMenu.close() } else { returnToTab() }; return true
        }
        return super.performKeyEquivalent(with:event)
    }
}
