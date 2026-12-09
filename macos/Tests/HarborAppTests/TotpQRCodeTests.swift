import AppKit
import CoreImage
import Vision
import XCTest
@testable import Harbor

final class TotpQRCodeTests: XCTestCase {
    func testLocallyGeneratedQRCodeDecodesToTheExactAuthenticatorURI() throws {
        let uri = "otpauth://totp/Harbor:fixture%40example.invalid?secret=JBSWY3DPEHPK3PXP&issuer=Harbor"
        let image = try XCTUnwrap(TotpQRCode.image(uri:uri))
        let bitmap = try XCTUnwrap(image.cgImage(forProposedRect:nil,context:nil,hints:nil))
        let request = VNDetectBarcodesRequest(); request.symbologies = [.qr]
        request.usesCPUOnly = true
        try VNImageRequestHandler(cgImage:bitmap,options:[:]).perform([request])
        XCTAssertEqual(request.results?.first?.payloadStringValue,uri)
        XCTAssertLessThanOrEqual(bitmap.width,200)
        XCTAssertEqual(bitmap.width,bitmap.height)
        XCTAssertNil(TotpQRCode.image(uri:"https://example.invalid/"))
    }
}
