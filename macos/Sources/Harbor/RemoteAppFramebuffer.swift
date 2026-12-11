import AppKit
import Metal

/// Main-thread, session-owned atlas for legacy GDI RemoteApp sessions. All
/// windows sample this texture; only coalesced framebuffer damage is uploaded.
/// GFX window surfaces require their own explicit map and must not use this.
final class RemoteAppFramebuffer {
    weak var session: RdSession?
    let renderer: TerminalMetalRenderer
    private(set) var texture: MTLTexture?
    private var dirty = CGRect.null
    private var full = true
    private(set) var uploads: UInt64 = 0
    private(set) var copiedBytes: UInt64 = 0
    private(set) var needsRetry = false

    init?(session: RdSession) {
        guard let renderer = TerminalMetalRenderer() else { return nil }
        self.session = session; self.renderer = renderer
    }
    func damage(_ rect: CGRect?) {
        if let rect, !rect.isNull, !rect.isInfinite { dirty = dirty.union(rect.integral) }
        else { full = true }
    }
    /// Returns the current atlas even when upload slots are temporarily busy;
    /// pending damage is retained and the caller schedules another display.
    var hasPendingDamage: Bool { full || !dirty.isNull }
    func prepare() -> MTLTexture? {
        needsRetry = false
        guard hasPendingDamage, let session, let frame = session.lockFb() else { return texture }
        defer { session.unlockFb() }
        if texture?.width != frame.w || texture?.height != frame.h {
            texture = renderer.makeFramebufferTexture(width:frame.w,height:frame.h); full = true
        }
        guard let texture else { return nil }
        let bounds = CGRect(x:0,y:0,width:frame.w,height:frame.h)
        let region = full ? bounds : dirty.intersection(bounds)
        if !region.isEmpty, !region.isNull {
            guard renderer.uploadFramebuffer(frame.px,stride:frame.stride,to:texture,region:region) else {
                needsRetry = true
                return full ? nil : texture
            }
            uploads += 1; copiedBytes += UInt64(region.width*region.height)*4
        }
        full = false; dirty = .null
        return texture
    }
    func detach() { session = nil; texture = nil; dirty = .null; full = true }
}
