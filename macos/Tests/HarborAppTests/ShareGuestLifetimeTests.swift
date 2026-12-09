import CHarbor
import Foundation
import HarborKit
import XCTest
@testable import Harbor

final class ShareGuestLifetimeTests:XCTestCase {
    func testCreationSendsTheConfiguredGuestLifetimeAndClampsItToTheProtocolLimit() throws {
        let vault = Vault.shared, original = vault.settingsInt("share_guest_ttl",1800)
        defer { vault.setSettingsInt("share_guest_ttl",original) }
        for (configured,expected): (Int64,Int) in [(300,300),(3600,3600),(100000,86400)] {
            vault.setSettingsInt("share_guest_ttl",configured)
            var body:String?, reply:((Int,String?) -> Void)?
            let account = ShareService.Account(signedIn:{ true },server:{ "http://127.0.0.1:1" },token:{ "test-token" },
                copyKey:{ $0 = [UInt8](repeating:7,count:32); return true },deviceId:{ "fixture" },deviceName:{ "Fixture" })
            let service = ShareService(account:account) { method,path,payload,_,callback in
                if method == "POST",path == "/v1/shares" { body = payload; reply = callback }
            }
            let session = Session(shell:"/bin/sh",rows:24,cols:80,scrollback:100)
            defer { session.close(); session.free_() }
            service.start(sess:session,title:"Fixture",host:"localhost",mode:HB_SHARE_VIEW)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(try XCTUnwrap(body).utf8)) as? [String:Any])
            XCTAssertEqual(json["guest_ttl"] as? Int,expected)
            let id = try XCTUnwrap(service.shareForSession(session))
            service.stop(id); reply?(500,nil)
        }
    }
    func testRegeneratingAnEndedShareReportsFailure() {
        var error:String?
        ShareService.shared.regen("missing-guest-lifetime-fixture",ttl:300) { error = $0 }
        XCTAssertNotNil(error)
    }
}
