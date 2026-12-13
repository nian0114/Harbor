import Foundation
import XCTest
@testable import HarborKit

final class SessionLayoutTests: XCTestCase {
    func testWorkspaceModelRestoresNestedRatiosFocusAndParentLinks() throws {
        let first = UUID(),second = UUID(),third = UUID()
        let model = WsModel(firstId:first)
        _ = model.split(target:try XCTUnwrap(model.leaf(first)),newLeaf:.init(leafId:second),horizontal:true,frac:0.37)
        _ = model.split(target:try XCTUnwrap(model.leaf(second)),newLeaf:.init(leafId:third),horizontal:false,frac:0.62)
        model.setFocus(try XCTUnwrap(model.leaf(third)))
        let restored = try WsModel(layout:model.layoutSnapshot,focusedPaneID:third)
        XCTAssertEqual(restored.layoutSnapshot,model.layoutSnapshot)
        XCTAssertEqual(restored.leaves.map(\.leafId),[first,second,third])
        XCTAssertEqual(restored.focused.leafId,third)
        XCTAssertTrue(restored.root.b?.parent === restored.root)
        XCTAssertTrue(restored.root.b?.b?.parent === restored.root.b)
        XCTAssertEqual(restored.leafCount,3)
        XCTAssertNotNil(restored.removeLeaf(try XCTUnwrap(restored.leaf(second))))
        XCTAssertEqual(restored.leaves.map(\.leafId),[first,third])
    }
    private func fixture() -> SessionLayout {
        let local = SessionLayout.Pane(kind:.local,cwd:"/tmp/a folder",title:"Local")
        let ssh = SessionLayout.Pane(kind:.ssh,hostID:UUID().uuidString,cwd:"/srv/project",title:"SSH")
        let split = SessionLayout.Split(horizontal:true,fraction:0.37,
            first:.init(paneID:local.id),second:.init(paneID:ssh.id))
        let tab = SessionLayout.Tab(kind:.workspace,title:"Workspace",customTitle:"Two panes",
            panes:[local,ssh],split:split,focusedPaneID:ssh.id)
        return SessionLayout(cleanExit:true,restoreOnLaunch:true,windows:[.init(x:-1200,y:70,width:1100,height:780,selectedTabID:tab.id,tabs:[tab])])
    }
    func testRecoveryRejectsInlinePasswordsBeforeReplacingSnapshot() throws {
        let store = SessionLayoutStore(directory:try directory())
        var layout = fixture()
        layout.windows[0].tabs[0].panes[1].hostID = nil
        layout.windows[0].tabs[0].panes[1].quickTarget = "demo@[fe80::1]:2222"
        try store.write(layout)
        let saved = try Data(contentsOf:store.file)
        XCTAssertEqual(try store.read(),layout)
        layout.windows[0].tabs[0].panes[1].quickTarget = "demo:example@host:22"
        XCTAssertThrowsError(try store.write(layout))
        XCTAssertEqual(try Data(contentsOf:store.file),saved)
        try JSONEncoder().encode(layout).write(to:store.file)
        XCTAssertThrowsError(try store.read())
    }

    func testRestoredWindowAfterDisplayRemovalAndScaleChanges() {
        let screen = CGRect(x:0,y:60,width:1512,height:889)
        let other = CGRect(x:-1920,y:0,width:1920,height:1080)
        let minimum = CGSize(width:800,height:500)
        var window = fixture().windows[0]
        XCTAssertEqual(window.restoredFrame(minimum:minimum,visibleFrames:[screen,other]),
                       CGRect(x:-1200,y:70,width:1100,height:780))
        XCTAssertEqual(window.restoredFrame(minimum:minimum,visibleFrames:[screen]),
                       CGRect(x:206,y:114.5,width:1100,height:780))
        window.x = -150
        window.y = 700
        XCTAssertEqual(window.restoredFrame(minimum:minimum,visibleFrames:[other,screen]),
                       CGRect(x:0,y:169,width:1100,height:780))
        window.width = 2000
        window.height = 1200
        XCTAssertEqual(window.restoredFrame(minimum:minimum,visibleFrames:[screen]),screen)
        let tiny = CGRect(x:0,y:0,width:600,height:400)
        XCTAssertEqual(window.restoredFrame(minimum:minimum,visibleFrames:[tiny]),
                       CGRect(x:0,y:-100,width:800,height:500))
    }
    func testSpanningWindowsRequireContinuousVisibleArea() {
        let screen = CGRect(x:0,y:0,width:1200,height:900)
        let window = SessionLayout.Window(x:500,y:300,width:1000,height:800,tabs:[])
        let original = CGRect(x:500,y:300,width:1000,height:800)
        let right = screen.offsetBy(dx:1200,dy:0)
        let above = screen.offsetBy(dx:0,dy:900)
        let corner = above.offsetBy(dx:1200,dy:0)
        XCTAssertEqual(window.restoredFrame(minimum:.zero,visibleFrames:[screen,right,above,corner]),original)
        for frames in [[screen,right,above],[screen,right,above,corner.offsetBy(dx:1,dy:0)]] {
            XCTAssertEqual(window.restoredFrame(minimum:.zero,visibleFrames:frames),
                           CGRect(x:200,y:100,width:1000,height:800))
        }
    }
    func testNativeFullScreenFlagIsOptionalForLegacyLayouts() throws {
        var layout = fixture()
        let legacy = try JSONEncoder().encode(layout)
        XCTAssertFalse(String(decoding:legacy,as:UTF8.self).contains("fullScreen"))
        XCTAssertNil(try JSONDecoder().decode(SessionLayout.self,from:legacy).windows.first?.fullScreen)
        layout.windows[0].fullScreen = true
        let data = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(SessionLayout.self,from:data),layout)
    }
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
        addTeardownBlock { try? FileManager.default.removeItem(at:url) }
        return url
    }
    func testLegacyDesktopSnapshotsDefaultNewReadOnlyAndOriginalSizeFlags() throws {
        let remote = SessionLayout.RemoteDisplay(settings:RemoteDesktopSettings())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(remote)) as? [String:Any])
        json.removeValue(forKey:"viewOnly"); json.removeValue(forKey:"originalSize")
        let decoded = try JSONDecoder().decode(SessionLayout.RemoteDisplay.self,from:JSONSerialization.data(withJSONObject:json))
        XCTAssertNil(decoded.viewOnly); XCTAssertNil(decoded.originalSize)
        XCTAssertEqual(decoded.settings,RemoteDesktopSettings())
    }
    func testPersistentReferenceIsSSHOnlyAndLegacyPanesDecodeWithoutIt() throws {
        var layout = fixture()
        let reference = PersistentSessionReference(id:"existing-session",targetIdentity:"host\u{0}22\u{0}user",endpoint:String(repeating:"a",count:64))
        layout.windows[0].tabs[0].panes[1].persistent = reference
        try layout.validate()
        XCTAssertEqual(try JSONDecoder().decode(SessionLayout.self,from:JSONEncoder().encode(layout)),layout)
        layout.windows[0].tabs[0].panes[0].persistent = reference
        XCTAssertThrowsError(try layout.validate())
        let old = try JSONDecoder().decode(SessionLayout.Pane.self,from:JSONEncoder().encode(fixture().windows[0].tabs[0].panes[1]))
        XCTAssertNil(old.persistent)
    }
    func testAtomicRoundTripRetainsSplitFocusAndMarksLaunchDirty() throws {
        let store = SessionLayoutStore(directory:try directory()), original = fixture()
        XCTAssertNil(try store.read())
        try store.write(original)
        XCTAssertEqual(try store.read(),original)
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath:store.file.path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(mode.intValue & 0o777,0o600)
        XCTAssertEqual(try store.beginRun(),original)
        var dirty = original; dirty.cleanExit = false
        XCTAssertEqual(try store.read(),dirty)
        XCTAssertEqual(try store.beginRun(),dirty,"A second dirty launch must preserve the recoverable layout")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:store.file)) as? [String:Any])
        XCTAssertEqual(json["clean_exit"] as? Bool,false)
        XCTAssertNil(json["cleanExit"])
    }
    func testInvalidSnapshotsNeverReplaceThePreviousFile() throws {
        let store = SessionLayoutStore(directory:try directory()), original = fixture()
        try store.write(original)
        var invalid = original; invalid.schema = 99
        XCTAssertThrowsError(try store.write(invalid))
        invalid = original; invalid.windows[0].tabs[0].split?.children.removeLast()
        XCTAssertThrowsError(try store.write(invalid))
        invalid = original
        let first = invalid.windows[0].tabs[0].split!.children[0]
        invalid.windows[0].tabs[0].split?.children[1] = first
        XCTAssertThrowsError(try store.write(invalid))
        invalid = original; invalid.windows[0].width = .infinity
        XCTAssertThrowsError(try store.write(invalid))
        invalid = original; invalid.windows[0].tabs[0].panes[0].cwd = "/tmp/line\nbreak"
        XCTAssertThrowsError(try store.write(invalid))
        XCTAssertEqual(try store.read(),original)
    }
    func testUnknownSensitiveFieldsCannotSurviveDecodeAndRewrite() throws {
        let store = SessionLayoutStore(directory:try directory())
        let original = fixture()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(original)) as? [String:Any])
        object["password"] = "fixture-private-password"
        object["private_key"] = "fixture-private-key"
        object["scrollback"] = "fixture-private-output"
        try JSONSerialization.data(withJSONObject:object).write(to:store.file)
        let decoded = try XCTUnwrap(store.read()); try store.write(decoded)
        let bytes = try String(contentsOf:store.file,encoding:.utf8)
        for text in ["fixture-private-password","fixture-private-key","fixture-private-output"] { XCTAssertFalse(bytes.contains(text)) }
        XCTAssertEqual(decoded,original)
    }
    func testOversizeAndSymlinkFilesAreRejected() throws {
        let root = try directory(),store = SessionLayoutStore(directory:root)
        try Data(repeating:32,count:SessionLayoutStore.maximumBytes+1).write(to:store.file)
        XCTAssertThrowsError(try store.read()) { guard case SessionLayoutError.tooLarge = $0 else { return XCTFail("Expected a bounded read") } }
        try FileManager.default.removeItem(at:store.file)
        let other = root.appendingPathComponent("other.json")
        let original = try JSONEncoder().encode(fixture())
        try original.write(to:other)
        try FileManager.default.createSymbolicLink(at:store.file,withDestinationURL:other)
        XCTAssertThrowsError(try store.read())
        try store.write(fixture())
        XCTAssertNotNil(try store.read(),"Atomic replacement must replace the symlink, not follow it")
        XCTAssertEqual(try Data(contentsOf:other),original)
    }
    func testClosedStackIsBoundedLIFOAndFailedPushPreservesTheLatest() throws {
        let stack = ClosedSessionStack(),id = UUID()
        for index in 0..<25 {
            var tab = fixture().windows[0].tabs[0]; tab.title = String(index)
            try stack.push(.init(windowID:id,index:index,tab:tab))
        }
        XCTAssertEqual(stack.count,20)
        XCTAssertEqual(stack.latest?.tab.title,"24")
        var invalid = fixture().windows[0].tabs[0]; invalid.panes = []
        XCTAssertThrowsError(try stack.push(.init(windowID:id,index:0,tab:invalid)))
        XCTAssertEqual(stack.latest?.tab.title,"24")
        for index in (5..<25).reversed() { XCTAssertEqual(stack.consumeLatest()?.tab.title,String(index)) }
        XCTAssertNil(stack.latest)
    }
    func testInvalidMetadataIsQuarantinedAndFutureCheckpointsRemainUsable() throws {
        var future = fixture(); future.schema = 99
        let cases = [Data("{truncated".utf8),try JSONEncoder().encode(future),Data("{}".utf8),Data(repeating:32,count:SessionLayoutStore.maximumBytes+1)]
        for bytes in cases {
            let store = SessionLayoutStore(directory:try directory())
            try bytes.write(to:store.file)
            let launch = try store.beginRecoverableRun(),rejected = try XCTUnwrap(launch.rejectedFile)
            XCTAssertNil(launch.previous); XCTAssertEqual(try Data(contentsOf:rejected),bytes)
            let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath:rejected.path)[.posixPermissions] as? NSNumber)
            XCTAssertEqual(mode.intValue & 0o777,0o600)
            XCTAssertEqual(try store.read(),SessionLayout())
            let current = fixture(); try store.write(current); XCTAssertEqual(try store.read(),current)
        }
    }
    func testRecoverableLaunchNeverQuarantinesSymlinksOrDirectories() throws {
        let root = try directory(),store = SessionLayoutStore(directory:root),target = root.appendingPathComponent("external")
        let bytes = Data("invalid but must remain untouched".utf8)
        try bytes.write(to:target)
        try FileManager.default.createSymbolicLink(at:store.file,withDestinationURL:target)
        XCTAssertThrowsError(try store.beginRecoverableRun())
        XCTAssertEqual(try Data(contentsOf:target),bytes)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath:store.file.path),target.path)
        try FileManager.default.removeItem(at:store.file)
        try FileManager.default.createDirectory(at:store.file,withIntermediateDirectories:false)
        XCTAssertThrowsError(try store.beginRecoverableRun())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path).sorted(),["external","session-state.json"])
    }
}
