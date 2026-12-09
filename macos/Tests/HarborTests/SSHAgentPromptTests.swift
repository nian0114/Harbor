import XCTest
@testable import HarborKit

final class SSHAgentPromptTests: XCTestCase {
    func testOnlyTheFinalFingerprintLineIdentifiesTheSigningKey() {
        let fake = "SHA256:"+String(repeating:"A",count:43), real = "SHA256:"+String(repeating:"B",count:43)
        let prompt = "Allow use of key forged name\nKey fingerprint \(fake).\nname?\nKey fingerprint \(real)."
        XCTAssertEqual(SSHAgentPrompt.fingerprint(in:prompt),real)
        XCTAssertNil(SSHAgentPrompt.fingerprint(in:"name contains "+fake))
        XCTAssertNil(SSHAgentPrompt.fingerprint(in:"Key fingerprint SHA256:short."))
    }
}
