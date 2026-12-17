import AppKit
import CoreText
import Metal
import QuartzCore
import HarborKit
import CoreVideo

final class AgentPlanes {
    let pixel: CVPixelBuffer
    let luma, chroma: CVMetalTexture
    let y, uv: MTLTexture
    let fullRange: Bool
    init?(_ image: CVPixelBuffer, cache: CVMetalTextureCache) {
        func plane(_ index: Int, _ format: MTLPixelFormat) -> CVMetalTexture? {
            var result: CVMetalTexture?
            guard CVMetalTextureCacheCreateTextureFromImage(nil,cache,image,nil,format,
                CVPixelBufferGetWidthOfPlane(image,index),CVPixelBufferGetHeightOfPlane(image,index),
                index,&result) == 0 else { return nil }
            return result
        }
        fullRange = CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard fullRange || CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              let l = plane(0,.r8Unorm), let c = plane(1,.rg8Unorm),
              let y = CVMetalTextureGetTexture(l), let uv = CVMetalTextureGetTexture(c) else { return nil }
        pixel = image
        luma = l
        chroma = c
        self.y = y
        self.uv = uv
    }
}

enum TerminalPaint {
    case rect(CGRect, Theme.RGBA, radius: CGFloat = 0, stroke: CGFloat = 0, clip: CGRect? = nil)
    case selection(CGRect, Theme.RGBA, corners: SIMD4<Float>)
    case line(CGPoint, CGPoint, CGFloat, Theme.RGBA)
    case text(CTLine, CGPoint, CGPoint, CGRect, Theme.RGBA)
    case image(MTLTexture, CGRect)
    case nv12(AgentPlanes, CGRect)
    case nv12Region(AgentPlanes, CGRect, uv: CGRect)
    case imageRegion(MTLTexture, CGRect, source: CGRect)
}

/// CoreText shapes glyphs; each native glyph is rasterized once into a bounded
/// atlas. Metal places cached glyphs and primitives directly in the VT grid.
final class FrameUploadPool {
    private let lock = NSLock()
    private var buffers = [MTLBuffer?](repeating:nil,count:2)
    private var available = [1,0]

    func acquire(_ bytes: Int, device: MTLDevice) -> (slot: Int, buffer: MTLBuffer)? {
        lock.lock()
        defer { lock.unlock() }
        guard bytes > 0, let slot = available.popLast() else { return nil }
        if let buffer = buffers[slot], buffer.length >= bytes { return (slot,buffer) }
        guard let buffer = device.makeBuffer(length:bytes,options:.storageModeShared) else {
            available.append(slot)
            return nil
        }
        // Avoid retaining a full 4K desktop allocation for every idle window.
        if bytes <= 1920*1080*4 { buffers[slot] = buffer }
        return (slot,buffer)
    }

    func release(_ slot: Int) {
        lock.lock()
        defer { lock.unlock() }
        assert(!available.contains(slot))
        available.append(slot)
    }
}

final class TerminalMetalRenderer {
    struct Vertex {
        var position: SIMD2<Float>, uv: SIMD2<Float>, local: SIMD2<Float>
        var color: SIMD4<Float>, box: SIMD4<Float>, clip: SIMD4<Float>
    }
    private struct GlyphKey: Hashable {
        let font: CTFont, glyph: CGGlyph, scaleX: CGFloat, scaleY: CGFloat, phaseX: Int, phaseY: Int
        static func == (a: Self, b: Self) -> Bool { a.glyph == b.glyph && a.scaleX == b.scaleX && a.scaleY == b.scaleY && a.phaseX == b.phaseX && a.phaseY == b.phaseY && CFEqual(a.font, b.font) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(font)); hasher.combine(glyph); hasher.combine(scaleX); hasher.combine(scaleY); hasher.combine(phaseX); hasher.combine(phaseY) }
    }
    private struct Glyph {
        let texture: MTLTexture, bounds: CGRect, uv: CGRect, colored: Bool
    }
    private enum GlyphEntry { case rendered(Glyph), empty }
    private final class Resources {
        let device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLRenderPipelineState
        let videoPipeline: MTLRenderPipelineState
        var texture: MTLTexture
        var glyphs: [GlyphKey: GlyphEntry] = [:]
        var glyphRasterizations = 0
        var x = 0, y = 0, shelfHeight = 0
        let side = 2048
        // Swift synchronizes the first access, including a concurrent first draw.
        static let initial = create()
        static var retry: Resources?
        static func create() -> Resources? {
            guard let device = MTLCreateSystemDefaultDevice() else { return nil }
            return try? Resources(device)
        }
        init(_ device: MTLDevice) throws {
            self.device = device
            guard let queue = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
            self.queue = queue
            let source = """
            #include <metal_stdlib>
            using namespace metal;
            struct V { float2 position; float2 uv; float2 local; float4 color; float4 box; float4 clip; };
            struct O { float4 position [[position]]; float2 uv; float2 local; float4 color; float4 box; float4 clip; float2 point; };
            vertex O terminal_vertex(uint id [[vertex_id]], const device V* vertices [[buffer(0)]], constant float2& size [[buffer(1)]]) {
                V v = vertices[id]; O o;
                o.position = float4(v.position.x / size.x * 2 - 1, 1 - v.position.y / size.y * 2, 0, 1);
                o.uv=v.uv; o.local=v.local; o.color=v.color; o.box=v.box; o.clip=v.clip; o.point=v.position; return o;
            }
            fragment float4 agent_fragment(O v [[stage_in]], texture2d<float> luma [[texture(0)]],
                                           texture2d<float> chroma [[texture(1)]],
                                           constant uint &fullRange [[buffer(0)]]) {
                constexpr sampler s(filter::linear, address::clamp_to_edge);
                float y = luma.sample(s,v.uv).r;
                if (!fullRange) y = (y*255.0-16.0)/219.0;
                float2 c = (chroma.sample(s,v.uv).rg*255.0-128.0)/(fullRange ? 255.0 : 224.0);
                return float4(y+1.5748*c.y, y-0.187324*c.x-0.468124*c.y, y+1.8556*c.x, 1);
            }
            fragment float4 terminal_fragment(O v [[stage_in]], texture2d<float> atlas [[texture(0)]]) {
                if (v.box.x > 0) {
                    // Square fills tile the VT grid. Fading their shared edges
                    // exposes the clear color at fractional row/column bounds.
                    float a = 1;
                    if (v.box.z < 0) {
                        // Selection reuses the clip payload for four corner
                        // radii. Only exposed corners fade; shared row edges
                        // keep full coverage at fractional grid positions.
                        bool right = v.local.x > v.box.x*.5;
                        bool bottom = v.local.y > v.box.y*.5;
                        float r = bottom ? (right ? v.clip.z : v.clip.w) : (right ? v.clip.y : v.clip.x);
                        float2 corner = float2(right ? v.box.x-r : r, bottom ? v.box.y-r : r);
                        float2 delta = abs(v.local-corner);
                        bool inCorner = (right ? v.local.x > corner.x : v.local.x < corner.x)
                            && (bottom ? v.local.y > corner.y : v.local.y < corner.y);
                        float d = length(delta)-r;
                        float aa = max(fwidth(d),.01);
                        if (r > 0 && inCorner) a = 1-smoothstep(-aa*.5,aa*.5,d);
                    } else if (v.box.z > 0 || v.box.w > 0) {
                        float2 q = abs(v.local - v.box.xy * .5) - (v.box.xy * .5 - v.box.z);
                        float d = length(max(q, float2(0))) + min(max(q.x,q.y),0.0) - v.box.z;
                        float aa = max(fwidth(d), .01);
                        a = 1 - smoothstep(-aa*.5, aa*.5, d);
                        if (v.box.w > 0) a *= smoothstep(-aa*.5, aa*.5, d + v.box.w);
                    }
                    if (v.box.z >= 0 && v.clip.z > 0) {
                        float2 cq=abs(v.point-v.clip.xy-v.clip.zw*.5)-(v.clip.zw*.5-3);
                        float cd=length(max(cq,float2(0)))+min(max(cq.x,cq.y),0.0)-3;
                        a *= 1-smoothstep(-fwidth(cd)*.5,fwidth(cd)*.5,cd);
                    }
                    return float4(v.color.rgb * v.color.a, v.color.a) * a;
                }
                constexpr sampler sample(filter::linear, address::clamp_to_edge);
                float2 uv = v.box.x < -1 ? clamp(v.uv,v.clip.xy,v.clip.zw) : v.uv;
                float4 pixel=atlas.sample(sample,uv);
                if (v.box.x < 0) return float4(pixel.rgb,1); // BGRX framebuffer: X is not alpha
                return float4(pixel.rgb * v.color.rgb * v.color.a, pixel.a * v.color.a);
            }
            """
            let library = try device.makeLibrary(source: source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "terminal_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "terminal_fragment")
            let target = descriptor.colorAttachments[0]!
            target.pixelFormat = .bgra8Unorm; target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one; target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.sourceAlphaBlendFactor = .one; target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            descriptor.fragmentFunction = library.makeFunction(name:"agent_fragment")
            videoPipeline = try device.makeRenderPipelineState(descriptor:descriptor)
            let atlas = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
            atlas.storageMode = device.hasUnifiedMemory ? .shared : .managed; atlas.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: atlas) else { throw CocoaError(.featureUnsupported) }
            self.texture = texture
        }
        func glyph(_ font: CTFont, _ glyph: CGGlyph, placement: TerminalGlyphRasterizer.Placement) -> Glyph? {
            let key = GlyphKey(font:font,glyph:glyph,scaleX:placement.pixelScale.x,scaleY:placement.pixelScale.y,
                phaseX:placement.phaseX,phaseY:placement.phaseY)
            if let found = glyphs[key] {
                if case .rendered(let glyph) = found { return glyph }
                return nil
            }
            glyphRasterizations += 1
            var outlineGlyph = glyph
            if CTFontGetBoundingRectsForGlyphs(font,.default,&outlineGlyph,nil,1).isEmpty {
                // Spaces have no ink. Cache that result too, instead of asking
                // CoreText for their bounds for every cell in every frame.
                if glyphs.count >= 16384 { glyphs.removeAll(keepingCapacity:true) }
                glyphs[key] = .empty
                return nil
            }
            // A failed allocation for an ordinary glyph is transient; only
            // a genuinely empty outline is a reusable negative cache entry.
            guard let raster = TerminalGlyphRasterizer.rasterize(font:font,glyph:glyph,placement:placement) else { return nil }
            let width = raster.width, height = raster.height
            if x + width > side { x = 0; y += shelfHeight; shelfHeight = 0 }
            if y + height > side {
                // Allocate a new page; submitted command buffers retain earlier
                // pages until presentation completes. Never overwrite an atlas in flight.
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
                descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed; descriptor.usage = .shaderRead
                guard let next = device.makeTexture(descriptor: descriptor) else { return nil }
                texture = next; glyphs.removeAll(); x = 0; y = 0; shelfHeight = 0
            }
            raster.pixels.withUnsafeBytes { bytes in
                texture.replace(region:MTLRegionMake2D(x,y,width,height),mipmapLevel:0,withBytes:bytes.baseAddress!,bytesPerRow:width*4)
            }
            let item = Glyph(texture:texture,bounds:raster.bounds,
                uv: CGRect(x: CGFloat(x) / CGFloat(side), y: CGFloat(y) / CGFloat(side), width: CGFloat(width) / CGFloat(side), height: CGFloat(height) / CGFloat(side)),
                colored: CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs))
            glyphs[key] = .rendered(item); x += width; shelfHeight = max(shelfHeight, height)
            return item
        }
    }
    private final class PresentationState {
        let lock = NSLock()
        var counters: [String:Int] = [:]
        var lastError: String?
        func record(_ key: String, error: String? = nil) {
            lock.lock(); defer { lock.unlock() }
            counters[key,default:0] += 1
            if let error { lastError = error }
        }
        var snapshot: [String:Any] {
            lock.lock(); defer { lock.unlock() }
            var values = counters.mapValues { $0 as Any }
            if let lastError { values["lastError"] = lastError }
            return values
        }
    }
    private let presentationState = PresentationState()
    var presentationDiagnostics: [String:Any] {
        var result = presentationState.snapshot
        result["glyphRasterizations"] = resources.glyphRasterizations
        return result
    }
    private let resources: Resources
    private let inFlight = DispatchSemaphore(value: 2)
    private let uploads = FrameUploadPool()
    private var videoCache: CVMetalTextureCache?
    func planes(_ image: CVPixelBuffer) -> AgentPlanes? {
        if videoCache == nil {
            CVMetalTextureCacheCreate(nil,nil,resources.device,nil,&videoCache)
        }
        return videoCache.flatMap { AgentPlanes(image,cache:$0) }
    }
    private var frameTextures: [MTLTexture] = []
    private var frameSlot = 0
    let statistics = TerminalFrameStatistics()
    /// Compositor outcome, delivered on the main queue.
    var onPresentation: ((Bool) -> Void)?
    var onFramePresented: ((UInt64, CFTimeInterval) -> Void)?
    #if DEBUG
    var inspectFrame: ((MTLCommandBuffer, MTLTexture) -> (CFTimeInterval) -> Void)?
    #endif
    var deviceName: String { resources.device.name }
    static func prepareForLaunch() {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Resources.initial
        }
    }
    init?() {
        if let shared = Resources.initial ?? Resources.retry {
            resources = shared
        } else {
            guard let created = Resources.create() else { return nil }
            Resources.retry = created
            resources = created
        }
    }
    func configure(_ layer: CAMetalLayer) {
        layer.device = resources.device; layer.pixelFormat = .bgra8Unorm
        // Leave a third drawable for the compositor while the next frame is
        // prepared. Two slots can block nextDrawable on the main thread until
        // scanout releases the previous surface, consuming the 120Hz budget.
        layer.framebufferOnly = true; layer.maximumDrawableCount = 3
        layer.displaySyncEnabled = true; layer.presentsWithTransaction = false
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }
    /// Uploads and all readers use this queue. CPU replace() on a shared live
    /// atlas would race previously submitted draws from other app windows.
    func makeFramebufferTexture(width: Int, height: Int) -> MTLTexture? {
        guard width > 0, height > 0, width <= 16384, height <= 16384 else { return nil }
        guard width*height <= 64*1024*1024 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
        descriptor.storageMode = .private; descriptor.usage = .shaderRead
        return resources.device.makeTexture(descriptor:descriptor)
    }
    func uploadFramebuffer(_ bytes: UnsafeRawPointer, stride: Int, to texture: MTLTexture, region: CGRect) -> Bool {
        let r = region.intersection(CGRect(x:0,y:0,width:texture.width,height:texture.height)).integral
        guard !r.isEmpty, !r.isNull else { return true }
        let x = Int(r.minX), y = Int(r.minY), width = Int(r.width), height = Int(r.height)
        guard stride >= texture.width*4,
              let (slot,staging) = uploads.acquire(width*height*4,device:resources.device) else { return false }
        var queued = false
        defer { if !queued { uploads.release(slot) } }
        guard let command = resources.queue.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() else { return false }
        for row in 0..<height {
            memcpy(staging.contents()+row*width*4,bytes+(y+row)*stride+x*4,width*4)
        }
        blit.copy(from:staging,sourceOffset:0,sourceBytesPerRow:width*4,sourceBytesPerImage:width*height*4,
                  sourceSize:MTLSize(width:width,height:height,depth:1),to:texture,destinationSlice:0,destinationLevel:0,
                  destinationOrigin:MTLOrigin(x:x,y:y,z:0))
        blit.endEncoding()
        command.addCompletedHandler { [uploads] _ in uploads.release(slot) }
        queued = true; command.commit()
        return true
    }
    @discardableResult func draw(_ paints: [TerminalPaint], background: Theme.RGBA, size: CGSize,
        scale: CGFloat, layer: CAMetalLayer, serial: UInt64 = 0, switchSequence: UInt64 = 0) -> Bool {
        presentationState.record("drawRequests")
        guard size.width > 0, size.height > 0, inFlight.wait(timeout: .now()) == .success else { presentationState.record("backpressure"); return false }
        return submit(paints, background:background, size:size, scale:scale, layer:layer, serial:serial, switchSequence:switchSequence)
    }
    private func submit(_ paints: [TerminalPaint], background: Theme.RGBA, size: CGSize, scale: CGFloat, layer: CAMetalLayer, serial: UInt64 = 0, switchSequence: UInt64 = 0) -> Bool {
        layer.contentsScale = scale; layer.drawableSize = CGSize(width: ceil(size.width * scale), height: ceil(size.height * scale))
        guard let drawable = PageSwitchTrace.measure("NextDrawable", { layer.nextDrawable() }), let command = resources.queue.makeCommandBuffer() else { presentationState.record("drawableUnavailable"); inFlight.signal(); return false }
        encode(paints, background: background, size: size, scale: scale, texture: drawable.texture, command: command)
        let statistics = statistics, semaphore = inFlight, state = presentationState, callback = onPresentation
        let presented = onFramePresented
        #if DEBUG
        let inspect = inspectFrame?(command,drawable.texture)
        #endif
        state.record("submitted")
        drawable.addPresentedHandler { frame in
            PageSwitchTrace.presented(switchSequence:switchSequence,frame:serial,time:frame.presentedTime)
            state.record(frame.presentedTime > 0 ? "presented" : "skipped")
            statistics.presented(at:frame.presentedTime,serial:serial)
            #if DEBUG
            if let inspect {
                let time = frame.presentedTime
                DispatchQueue.main.async { inspect(time) }
            }
            #endif
            if let presented {
                let time = frame.presentedTime
                DispatchQueue.main.async { presented(serial,time) }
            }
            if let callback {
                let shown = frame.presentedTime > 0
                DispatchQueue.main.async { callback(shown) }
            }
        }
        command.addCompletedHandler { buffer in
            state.record("completed",error:buffer.error.map { String(describing:$0) })
            semaphore.signal()
        }
        command.present(drawable); command.commit()
        return true
    }
    /// Two textures rotate behind the same two-frame semaphore as presentation.
    /// A frame's BGRX bytes cannot be overwritten while the GPU samples them.
    func drawFramebuffer(_ bytes: UnsafeRawPointer, width: Int, height: Int, size: CGSize, scale: CGFloat, layer: CAMetalLayer) -> Bool {
        guard width > 0, height > 0, size.width > 0, size.height > 0,
              inFlight.wait(timeout:.now()) == .success else { return false }
        if frameTextures.first?.width != width || frameTextures.first?.height != height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
            descriptor.storageMode = resources.device.hasUnifiedMemory ? .shared : .managed; descriptor.usage = .shaderRead
            let textures = (0..<2).compactMap { _ in resources.device.makeTexture(descriptor:descriptor) }
            guard textures.count == 2 else { inFlight.signal(); return false }
            frameTextures = textures; frameSlot = 0
        }
        let texture = frameTextures[frameSlot]
        texture.replace(region:MTLRegionMake2D(0,0,width,height),mipmapLevel:0,withBytes:bytes,bytesPerRow:width*4)
        let submitted = submit([.image(texture,CGRect(origin:.zero,size:size))],background:Theme.RGBA(0),size:size,scale:scale,layer:layer)
        if submitted { frameSlot = (frameSlot+1)%2 }
        return submitted
    }
    /// Used by pixel regression tests and the standalone performance collector.
    func image(_ paints: [TerminalPaint], background: Theme.RGBA, size: CGSize, scale: CGFloat = 1) -> CGImage? {
        let width = Int(ceil(size.width * scale)), height = Int(ceil(size.height * scale))
        guard width > 0, height > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.storageMode = resources.device.hasUnifiedMemory ? .shared : .managed; descriptor.usage = [.renderTarget]
        guard let texture = resources.device.makeTexture(descriptor: descriptor), let command = resources.queue.makeCommandBuffer() else { return nil }
        encode(paints, background: background, size: size, scale: scale, texture: texture, command: command)
        if !resources.device.hasUnifiedMemory, let blit = command.makeBlitCommandEncoder() {
            blit.synchronize(texture:texture,slice:0,level:0); blit.endEncoding()
        }
        command.commit(); command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
    private func encode(_ paints: [TerminalPaint], background: Theme.RGBA, size: CGSize, scale: CGFloat,
        texture: MTLTexture, command: MTLCommandBuffer) {
        struct Batch { let texture: MTLTexture; var vertices: [Vertex]; var video: AgentPlanes? }
        var batches: [Batch] = []
        func append(_ vertices: [Vertex], texture: MTLTexture) {
            if batches.last?.texture === texture { batches[batches.count - 1].vertices += vertices }
            else { batches.append(Batch(texture: texture, vertices: vertices)) }
        }
        func quad(_ rect: CGRect, uv: CGRect, color: Theme.RGBA, radius: CGFloat = 0, stroke: CGFloat = 0, glyph: Bool = false, opaque: Bool = false, texture: MTLTexture? = nil, clip: CGRect? = nil, selectionCorners: SIMD4<Float>? = nil, sampleLimits: SIMD4<Float>? = nil) {
            guard !rect.isEmpty else { return }
            let c = SIMD4<Float>(Float(color.r), Float(color.g), Float(color.b), Float(color.a))
            let box = opaque ? SIMD4<Float>(sampleLimits == nil ? -1 : -2,0,0,0) : glyph ? SIMD4<Float>.zero : SIMD4(Float(rect.width), Float(rect.height), selectionCorners == nil ? Float(radius) : -1, Float(stroke))
            func vertex(_ x: CGFloat, _ y: CGFloat) -> Vertex {
                Vertex(position: SIMD2(Float(rect.minX + x * rect.width), Float(rect.minY + y * rect.height)),
                    uv: SIMD2(Float(uv.minX + x * uv.width), Float(uv.minY + y * uv.height)),
                    local: SIMD2(Float(x * rect.width), Float(y * rect.height)), color: c, box: box,
                    clip: sampleLimits ?? selectionCorners ?? clip.map { SIMD4(Float($0.minX),Float($0.minY),Float($0.width),Float($0.height)) } ?? .zero)
            }
            append([vertex(0,0),vertex(1,0),vertex(0,1),vertex(0,1),vertex(1,0),vertex(1,1)], texture: texture ?? resources.texture)
        }
        for paint in paints {
            switch paint {
            case .rect(let rect, let color, let radius, let stroke, let clip): quad(rect, uv: .zero, color: color, radius: radius, stroke: stroke, clip:clip)
            case .selection(let rect,let color,let corners): quad(rect,uv:.zero,color:color,selectionCorners:corners)
            case .line(let a, let b, let width, let color):
                let length = hypot(b.x-a.x,b.y-a.y)
                guard length > 0 else { continue }
                let nx = -(b.y-a.y) / length * width / 2, ny = (b.x-a.x) / length * width / 2
                let c = SIMD4<Float>(Float(color.r),Float(color.g),Float(color.b),Float(color.a))
                func v(_ point: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> Vertex {
                    Vertex(position: SIMD2(Float(point.x+dx),Float(point.y+dy)),uv:.zero,local:SIMD2(0.5,0.5),color:c,box:SIMD4(1,1,0,0),clip:.zero)
                }
                append([v(a,nx,ny),v(b,nx,ny),v(a,-nx,-ny),v(a,-nx,-ny),v(b,nx,ny),v(b,-nx,-ny)],texture:resources.texture)
            case .nv12(let planes, let rect):
                guard !rect.isEmpty else { continue }
                quad(rect,uv:CGRect(x:0,y:0,width:1,height:1),color:Theme.RGBA(0xffffff),opaque:true,texture:planes.y)
                batches[batches.count-1].video = planes
            case .nv12Region(let planes, let rect, let uv):
                guard !rect.isEmpty, !uv.isEmpty else { continue }
                quad(rect,uv:uv,color:Theme.RGBA(0xffffff),opaque:true,texture:planes.y)
                batches[batches.count-1].video = planes
            case .image(let texture, let rect):
                quad(rect,uv:CGRect(x:0,y:0,width:1,height:1),color:Theme.RGBA(0xffffff),opaque:true,texture:texture)
            case .imageRegion(let texture, let rect, let source):
                let full = CGRect(x:0,y:0,width:texture.width,height:texture.height)
                guard !source.isEmpty, full.contains(source) else { continue }
                let w = CGFloat(texture.width), h = CGFloat(texture.height)
                let uv = CGRect(x:source.minX/w,y:source.minY/h,width:source.width/w,height:source.height/h)
                let limits = SIMD4<Float>(Float((source.minX+0.5)/w),Float((source.minY+0.5)/h),Float((source.maxX-0.5)/w),Float((source.maxY-0.5)/h))
                quad(rect,uv:uv,color:Theme.RGBA(0xffffff),opaque:true,texture:texture,sampleLimits:limits)
            case .text(let line, let baseline, let fitting, let clip, let color):
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    let attributes = CTRunGetAttributes(run) as NSDictionary
                    guard let font = attributes[kCTFontAttributeName] else { continue }
                    let actualFont = font as! CTFont, count = CTRunGetGlyphCount(run)
                    var glyphs = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count)
                    CTRunGetGlyphs(run, CFRange(location:0,length:count), &glyphs)
                    CTRunGetPositions(run, CFRange(location:0,length:count), &positions)
                    for index in 0..<count {
                        let origin = CGPoint(x:baseline.x+positions[index].x*fitting.x,y:baseline.y-positions[index].y*fitting.y)
                        let placement = TerminalGlyphRasterizer.Placement(baseline:origin,fitting:fitting,backingScale:scale)
                        guard let glyph = resources.glyph(actualFont,glyphs[index],placement:placement) else { continue }
                        let rect = placement.rectangle(for:glyph.bounds)
                        let clipped = rect.intersection(clip)
                        guard !clipped.isEmpty, !clipped.isNull else { continue }
                        let uv = CGRect(x:glyph.uv.minX+(clipped.minX-rect.minX)/rect.width*glyph.uv.width,
                            y:glyph.uv.minY+(clipped.minY-rect.minY)/rect.height*glyph.uv.height,
                            width:clipped.width/rect.width*glyph.uv.width,height:clipped.height/rect.height*glyph.uv.height)
                        quad(clipped,uv:uv,color:glyph.colored ? Theme.RGBA(0xffffff) : color,glyph:true,texture:glyph.texture)
                    }
                }
            }
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(background.r*background.a,background.g*background.a,background.b*background.a,background.a)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        var viewport = SIMD2<Float>(Float(size.width),Float(size.height))
        encoder.setVertexBytes(&viewport,length:MemoryLayout.size(ofValue:viewport),index:1)
        for batch in batches {
            if let planes = batch.video {
                encoder.setRenderPipelineState(resources.videoPipeline)
                var fullRange: UInt32 = planes.fullRange ? 1 : 0
                encoder.setFragmentBytes(&fullRange,length:MemoryLayout<UInt32>.size,index:0)
                encoder.setFragmentTexture(planes.uv,index:1)
                command.addCompletedHandler { _ in withExtendedLifetime(planes) {} }
            } else {
                encoder.setRenderPipelineState(resources.pipeline)
            }
            let length = batch.vertices.count * MemoryLayout<Vertex>.stride
            guard let buffer = resources.device.makeBuffer(bytes:batch.vertices,length:length,options:.storageModeShared) else { continue }
            encoder.setVertexBuffer(buffer,offset:0,index:0); encoder.setFragmentTexture(batch.texture,index:0)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:batch.vertices.count)
        }
        encoder.endEncoding()
    }
}
