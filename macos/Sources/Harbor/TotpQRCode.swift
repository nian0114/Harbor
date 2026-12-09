import AppKit
import CoreImage

enum TotpQRCode {
    /// Render locally with a four-module quiet zone and integral pixel scaling.
    /// The authenticator secret never leaves the app to generate this image.
    static func image(uri: String, maximumSize: Int = 200) -> NSImage? {
        guard uri.hasPrefix("otpauth://totp/"),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(uri.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let code = filter.outputImage else { return nil }
        let bounds = code.extent.insetBy(dx: -4, dy: -4)
        let quiet = code.composited(over: CIImage(color: CIColor.white)).cropped(to: bounds)
        let scale = max(1, maximumSize / Int(bounds.width))
        let scaled = quiet.transformed(by: CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
        let context = CIContext(options: [.useSoftwareRenderer: true])
        guard let bitmap = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: bitmap, size: NSSize(width: bitmap.width, height: bitmap.height))
    }
}
