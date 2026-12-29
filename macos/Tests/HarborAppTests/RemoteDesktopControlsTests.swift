import AppKit
import CHarbor
import HarborKit
import SQLite3
import XCTest
@testable import Harbor

final class RemoteDesktopControlsTests: XCTestCase {
    func testVideoModeMigrationAndControls() throws {
        let host = try XCTUnwrap(hb_obj_new("host"))
        defer { hb_obj_free(host) }
        XCTAssertEqual(RemoteDesktopSettings.read(host).videoMode,.native)
        hb_obj_set_str(host,"rd_video_mode_v1","future")
        XCTAssertEqual(RemoteDesktopSettings.read(host).videoMode,.native)
        for mode in RemoteDesktopSettings.VideoMode.allCases {
            var settings = RemoteDesktopSettings()
            settings.videoMode = mode
            settings.write(host)
            XCTAssertEqual(RemoteDesktopSettings.read(host),settings)
            let data = try JSONEncoder().encode(SessionLayout.RemoteDisplay(settings:settings))
            if mode == .native { XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("videoModeV1")) }
            XCTAssertEqual(try JSONDecoder().decode(SessionLayout.RemoteDisplay.self,from:data).settings,settings)
            for live in [true,false] {
                let editor = RemoteSettingsEditor(session:live)
                for vnc in [false,true] {
                    editor.fill(settings,vnc:vnc)
                    let height = editor.prepareLayout(width:370)
                    editor.frame.size = NSSize(width:370,height:height)
                    editor.layoutSubtreeIfNeeded()
                    XCTAssertEqual(editor.videoMode.isHiddenOrHasHiddenAncestor,vnc)
                    XCTAssertEqual(editor.value?.videoMode,mode)
                }
            }
        }
    }

    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    func testResolutionMenuReportsActualFramebufferUntilServerAppliesRequest() throws {
        let tab = DesktopTab(hostId:UUID().uuidString,title:"fixture")
        defer { tab.kill() }
        let canvas = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? RdCanvasView }.first)
        let button = try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == "rd-open-resolution" })
        var settings = RemoteDesktopSettings(); settings.resolution = "1920x1080"
        XCTAssertTrue(tab.applyRemoteSettings(settings))
        XCTAssertTrue(button.toolTip?.hasPrefix(String(format:L("请求 %@ · 待服务器确认"),"1920×1080")) == true)
        canvas.setSize(1280,720); XCTAssertTrue(tab.applyRemoteSettings(settings))
        XCTAssertTrue(button.toolTip?.hasPrefix(String(format:L("实际 %d×%d · 请求 %@"),1280,720,"1920×1080")) == true)
        XCTAssertEqual(tab.remoteMenuEntries(.display).first?.title,button.toolTip)
        settings.resolution = "custom"; settings.customWidth = 2560; settings.customHeight = 1440
        XCTAssertTrue(tab.applyRemoteSettings(settings))
        XCTAssertTrue(button.toolTip?.hasPrefix(String(format:L("实际 %d×%d · 请求 %@"),1280,720,"2560×1440")) == true)
        canvas.setSize(2560,1440); XCTAssertTrue(tab.applyRemoteSettings(settings))
        XCTAssertTrue(button.toolTip?.hasPrefix("2560×1440 · ") == true)
        settings.resolution = "auto"; XCTAssertTrue(tab.applyRemoteSettings(settings))
        XCTAssertTrue(button.toolTip?.contains("2560×1440") == true)
    }
    func testDockedToolbarKeepsItsBorderHeightAndTruncatesRoutesAtTheEnd() throws {
        let tab = DesktopTab(hostId: UUID().uuidString, title: "fixture")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        defer { tab.kill(); window.close() }
        let host = try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == "rd-fullscreen-host" })
        let labels = try XCTUnwrap(host.superview as? NSStackView)
        let route = try XCTUnwrap(labels.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
        let bar = try XCTUnwrap(labels.superview)
        route.stringValue = String(repeating: "long-route.example.invalid → ", count: 20)
        XCTAssertEqual(route.lineBreakMode, .byTruncatingTail)
        for width: CGFloat in [1400, 900, 560, 1400] {
            window.setContentSize(NSSize(width: width, height: 900)); tab.view.layoutSubtreeIfNeeded()
            XCTAssertEqual(bar.frame.height, 41, accuracy: 0.01)
            let settings = try XCTUnwrap(descendants(bar).first { $0.accessibilityIdentifier() == "rd-open-resolution" })
            let disconnect = try XCTUnwrap(descendants(bar).first { $0.accessibilityIdentifier() == "rd-disconnect" })
            let settingsRect = bar.convert(settings.bounds, from: settings), disconnectRect = bar.convert(disconnect.bounds, from: disconnect)
            XCTAssertGreaterThanOrEqual(settingsRect.minX, labels.frame.maxX + 8)
            var right = settingsRect.maxX
            for id in ["rd-open-clipboard","rd-open-view","rd-disconnect"] {
                let control = try XCTUnwrap(descendants(bar).first { $0.accessibilityIdentifier() == id })
                let rect = bar.convert(control.bounds,from:control)
                XCTAssertGreaterThanOrEqual(rect.minX,right + 6)
                XCTAssertGreaterThanOrEqual(rect.width,control.intrinsicContentSize.width - 1)
                right = rect.maxX
            }
            XCTAssertLessThanOrEqual(disconnectRect.maxX, bar.bounds.maxX - 14 + 0.01)
            // Native text metrics vary by label. Keep the actual controls
            // inside the padded content area, above the bottom border.
            XCTAssertGreaterThanOrEqual(disconnectRect.minY, 8)
            XCTAssertLessThanOrEqual(disconnectRect.maxY, bar.bounds.maxY - 7)
        }
    }
    func testHostEditorPreservesTheFullscreenToolbarPinPreference() {
        for session in [false,true] {
            let editor = RemoteSettingsEditor(session:session)
            var settings = RemoteDesktopSettings(); settings.toolbarPinned = false
            editor.fill(settings,vnc:false)
            editor.clipboard.selectItem(at:3)
            XCTAssertEqual(editor.value?.toolbarPinned,false)
            editor.setVNC(true); XCTAssertEqual(editor.value?.toolbarPinned,false)
        }
    }
    func testHiddenInvalidCustomDraftDoesNotBlockAutoOrPresetAndReturnsWhenShown() throws {
        for session in [false,true] {
            for (width,height,preset) in [("639","1080",0),("","1080",1),("1920","0",0),("1920","99999",1)] {
                let editor = RemoteSettingsEditor(session:session)
                var saved = RemoteDesktopSettings(); saved.resolution = "custom"
                saved.customWidth = 1920; saved.customHeight = 1080
                editor.fill(saved,vnc:false)
                var latest:RemoteDesktopSettings? = saved
                editor.onChange = { latest = $0 }
                editor.widthField.stringValue = width; editor.heightField.stringValue = height
                editor.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:editor.widthField))
                XCTAssertNil(editor.value); XCTAssertNil(latest)
                editor.resolution.selectItem(at:preset)
                editor.resolution.sendAction(editor.resolution.action,to:editor.resolution.target)
                XCTAssertEqual(editor.value?.resolution,RemoteDesktopSettings.resolutions[preset])
                XCTAssertEqual(latest?.customWidth,1920); XCTAssertEqual(latest?.customHeight,1080)
                XCTAssertEqual(latest?.isValid,true)
                XCTAssertEqual(editor.widthField.stringValue,width); XCTAssertEqual(editor.heightField.stringValue,height)
                editor.resolution.selectItem(at:5)
                editor.resolution.sendAction(editor.resolution.action,to:editor.resolution.target)
                XCTAssertNil(editor.value); XCTAssertNil(latest)
                XCTAssertEqual(editor.widthField.stringValue,width); XCTAssertEqual(editor.heightField.stringValue,height)
            }
        }
    }
    func testHostAndSessionFieldOrderKeepsSettingsAndAudioPreferenceThroughReflow() throws {
        for session in [false, true] {
            let editor = RemoteSettingsEditor(session: session)
            var settings = RemoteDesktopSettings(); settings.resolution = "custom"; settings.audio = false
            editor.fill(settings, vnc: false)
            var submissions = 0; editor.onChange = { _ in submissions += 1 }
            for width: CGFloat in [494, 274, 494] {
                editor.frame = NSRect(x: 0, y: 0, width: width, height: editor.prepareLayout(width: width))
                for _ in 0..<4 { editor.layoutSubtreeIfNeeded() }
                let resolution = try XCTUnwrap(editor.resolution.superview)
                let depth = try XCTUnwrap(editor.depth.superview)
                if session {
                    let audio = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "rd-audio-row" })
                    let clipboard = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "rd-clip-none" })
                    XCTAssertGreaterThan(audio.frame.minY, resolution.frame.maxY)
                    XCTAssertGreaterThan(clipboard.frame.minY, audio.frame.maxY)
                    XCTAssertGreaterThan(depth.frame.minY, clipboard.frame.maxY)
                } else {
                    let audio = try XCTUnwrap(editor.audio.superview)
                    XCTAssertEqual(audio.frame.minY, resolution.frame.minY, accuracy: 0.01)
                    XCTAssertGreaterThan(depth.frame.minY, audio.frame.maxY)
                }
                XCTAssertEqual(editor.value, settings)
            }
            XCTAssertEqual(submissions, 0)
        }
    }
    func testSessionSettingsEndsAtColorQualityAndOnlyAddsSpaceForVisibleErrors() throws {
        let editor = RemoteSettingsEditor(session:true)
        for resolution in ["auto","custom"] {
            var settings = RemoteDesktopSettings(); settings.resolution = resolution
            editor.fill(settings,vnc:true)
            func layout() {
                editor.frame = NSRect(x:0,y:0,width:476,height:editor.requiredHeight)
                editor.layoutSubtreeIfNeeded()
            }
            layout()
            let lastChoice = try XCTUnwrap(editor.depth.superview)
            XCTAssertEqual(editor.requiredHeight,lastChoice.frame.maxY,accuracy:0.1,
                           "The modal's 13px stack spacing must not include another blank editor tail")
            editor.resolution.selectItem(at:5)
            editor.widthField.stringValue = "639"
            editor.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:editor.widthField))
            layout()
            let error = try XCTUnwrap(descendants(editor).compactMap { $0 as? NSTextField }.first { $0.stringValue==L("宽度须为 640–5120，高度须为 480–2880 的整数") })
            XCTAssertFalse(error.isHidden)
            XCTAssertGreaterThanOrEqual(error.frame.minY,lastChoice.frame.maxY)
            XCTAssertLessThanOrEqual(error.frame.maxY,editor.bounds.maxY)
            editor.widthField.stringValue = "1600"
            editor.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:editor.widthField))
            layout()
            XCTAssertTrue(error.isHidden)
            XCTAssertEqual(editor.requiredHeight,lastChoice.frame.maxY,accuracy:0.1)
        }
    }
    func testPopoutShowsLoadedHostNameAndFallsBackToAddress() throws {
        for name in ["Fullscreen host fixture", ""] {
            let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
            hb_obj_set_str(object,"proto","vnc"); hb_obj_set_str(object,"name",name)
            hb_obj_set_str(object,"address","127.0.0.1")
            XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
            let id = hb_obj_id(object).str; defer { Vault.shared.delete(id) }
            let tab = DesktopTab(hostId:id,title:"Tab title is not the host name")
            defer { tab.kill() }
            tab.moveToPopout(present:false)
            let content = try XCTUnwrap(tab.popoutWindow?.contentView)
            let host = try XCTUnwrap(descendants(content).first { $0.accessibilityIdentifier()=="rd-fullscreen-host" } as? NSStackView)
            let label = try XCTUnwrap(host.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
            XCTAssertEqual(label.stringValue,name.isEmpty ? "127.0.0.1" : name)
            XCTAssertEqual(label.font?.pointSize,12)
            XCTAssertGreaterThan(label.intrinsicContentSize.width,0)
            tab.restoreFromPopout(activate:false)
            tab.moveToPopout(present:false)
            XCTAssertEqual(label.stringValue,name.isEmpty ? "127.0.0.1" : name)
        }
    }
    func testCustomDimensionsRejectBadInputWithoutChangingLiveSettings() throws {
        let editor = RemoteSettingsEditor()
        editor.resolution.selectItem(at:5)
        editor.widthField.stringValue = "639"
        var updates:[RemoteDesktopSettings?] = []; editor.onChange = { updates.append($0) }
        editor.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:editor.widthField))
        XCTAssertNil(editor.value); XCTAssertNil(updates.last!)
        editor.widthField.stringValue = "1920"; editor.heightField.stringValue = "1080"
        editor.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:editor.widthField))
        XCTAssertEqual(editor.value?.customWidth,1920)
        editor.setVNC(true); XCTAssertFalse(editor.audio.isEnabled)
        editor.setVNC(false); XCTAssertTrue(editor.audio.isEnabled)
    }
    func testLiveOptionsAreTransientUntilSaveAndFailedSaveDoesNotOverwriteDefaults() throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"proto","rdp"); hb_obj_set_str(object,"address","fixture.invalid")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let id = hb_obj_id(object).str; defer { Vault.shared.delete(id) }
        let tab = DesktopTab(hostId:id,title:"fixture"); defer { tab.kill() }
        var settings = tab.remoteSettings; settings.resolution = "1280x720"; settings.clipboard = .none; settings.audio = false
        XCTAssertTrue(tab.applyRemoteSettings(settings))
        let before = try XCTUnwrap(Vault.shared.get(id)); defer { hb_obj_free(before) }
        XCTAssertEqual(RemoteDesktopSettings.read(before),RemoteDesktopSettings())
        var db:OpaquePointer?; XCTAssertEqual(sqlite3_open(Vault.shared.dataDir.appendingPathComponent("vault.db").path,&db),SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db,"CREATE TRIGGER deny_remote BEFORE UPDATE ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",nil,nil,nil),SQLITE_OK)
        XCTAssertFalse(tab.saveRemoteDefaults()); XCTAssertEqual(tab.remoteSettings,settings)
        XCTAssertEqual(sqlite3_exec(db,"DROP TRIGGER deny_remote",nil,nil,nil),SQLITE_OK)
        XCTAssertTrue(tab.saveRemoteDefaults())
        let after = try XCTUnwrap(Vault.shared.get(id)); defer { hb_obj_free(after) }
        XCTAssertEqual(RemoteDesktopSettings.read(after),settings)
    }
    func testPopoutMovesOneCanvasAndReturningOrKillingRestoresOriginalView() throws {
        let tab = DesktopTab(hostId:UUID().uuidString,title:"fixture")
        let canvas = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? RdCanvasView }.first)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        defer { tab.kill(); window.close() }
        tab.moveToPopout(present:false)
        XCTAssertTrue(canvas.window === tab.popoutWindow)
        XCTAssertFalse(canvas.isDescendant(of:tab.view))
        let popout = try XCTUnwrap(tab.popoutWindow)
        // A presentation-only fixture has no connected remote desktop. Expose
        // its content solely to exercise the native fullscreen delegate event.
        popout.contentView?.isHidden = false
        popout.orderFrontRegardless()
        XCTAssertNil(popout.contentView?.layer?.animation(forKey:"harbor-remote-fullscreen"))
        popout.windowDidEnterFullScreen(Notification(name:NSWindow.didEnterFullScreenNotification,object:popout))
        let entrance = try XCTUnwrap(popout.contentView?.layer?.animation(forKey:"harbor-remote-fullscreen"))
        XCTAssertEqual(entrance.duration,0.24)
        let bar = try XCTUnwrap(descendants(popout.contentView!).first { $0.layer?.animation(forKey:"harbor-remote-bar") != nil })
        let delayed = try XCTUnwrap(bar.layer?.animation(forKey:"harbor-remote-bar") as? CAAnimationGroup)
        XCTAssertEqual(delayed.duration,0.32)
        XCTAssertEqual(delayed.animations?.first?.beginTime,0.04)
        let floating = try XCTUnwrap(bar as? RdFloatingToolbar)
        let controls = try XCTUnwrap(floating.scroll.documentView)
        controls.layoutSubtreeIfNeeded()
        let host = try XCTUnwrap(descendants(controls).first { $0.accessibilityIdentifier()=="rd-fullscreen-host" } as? NSStackView)
        let separator = try XCTUnwrap(descendants(controls).first { $0.accessibilityIdentifier()=="rd-fullscreen-separator" })
        XCTAssertFalse(host.isHidden);XCTAssertFalse(separator.isHidden)
        XCTAssertEqual(host.spacing,6);XCTAssertEqual(host.edgeInsets.left,4)
        let exit = try XCTUnwrap(descendants(controls).first { $0.accessibilityIdentifier()=="rd-disconnect" } as? TBtn)
        XCTAssertEqual(exit.mode,.fullscreenExit);XCTAssertEqual(exit.contentFont.pointSize,12)
        let exitFrame=exit.frame
        let hover = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:popout.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        exit.mouseEntered(with:hover)
        let hoverDeadline = Date(timeIntervalSinceNow:1)
        while abs((exit.layer?.backgroundColor?.alpha ?? 0)-0.3)>0.001 && Date()<hoverDeadline {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
        }
        XCTAssertEqual(exit.layer?.backgroundColor?.alpha ?? 0,0.3,accuracy:0.001)
        exit.mouseExited(with:hover)
        XCTAssertEqual(exit.frame,exitFrame)
        tab.restoreFromPopout(activate:false)
        XCTAssertEqual(controls.layer?.backgroundColor,Theme.color("rdBanner").cgColor)
        Theme.reapply()
        XCTAssertEqual(controls.layer?.backgroundColor,Theme.color("rdBanner").cgColor)
        XCTAssertNil(popout.onEnterFullscreen)
        XCTAssertNil(tab.popoutWindow); XCTAssertTrue(canvas.window === window)
        XCTAssertTrue(host.isHidden);XCTAssertTrue(separator.isHidden)
        XCTAssertEqual(exit.mode,.plain);XCTAssertEqual(exit.contentFont.pointSize,11.5)
        XCTAssertTrue(canvas.isDescendant(of:tab.view))
        // Returning must restore geometry as well as ownership. Removing the
        // toolbar from its floating scroll view can remove cross-view anchors.
        window.contentView?.layoutSubtreeIfNeeded()
        let viewport = try XCTUnwrap(canvas.enclosingScrollView)
        XCTAssertEqual(viewport.frame.width,1400,accuracy:1)
        XCTAssertEqual(viewport.frame.height,859,accuracy:0.1)
        XCTAssertEqual(canvas.frame.height,viewport.contentSize.height,accuracy:1)
        window.setContentSize(NSSize(width:1200,height:800))
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(viewport.frame.width,1200,accuracy:1)
        XCTAssertEqual(viewport.frame.height,759,accuracy:0.1)
        tab.moveToPopout(present:false)
        tab.connFailed(ConnCtl(mode:.forward,window:nil),code:0,title:"fixture failure",details:nil)
        XCTAssertNil(tab.popoutWindow); XCTAssertTrue(canvas.window === window)
        XCTAssertTrue(descendants(tab.view).contains { $0.accessibilityIdentifier() == "rd-onboarding-settings" && !$0.isHiddenOrHasHiddenAncestor })
        tab.moveToPopout(present:false); tab.kill()
        XCTAssertNil(tab.popoutWindow); XCTAssertTrue(canvas.window === window)
    }
    func testHostFormPreservesRemoteConfigurationAcrossProtocolAndLayoutChanges() throws {
        var host = HostRec(id:""); host.proto = "rdp"; host.address = "fixture.invalid"; host.port = 3389
        host.remote.resolution = "custom"; host.remote.customWidth = 1920; host.remote.customHeight = 1080; host.remote.colorDepth = 16; host.remote.clipboard = .b2a
        let form = HostForm(frame:NSRect(x:0,y:0,width:520,height:640)); form.fill(host)
        form.setFrameSize(NSSize(width:420,height:500))
        let editor = try XCTUnwrap(descendants(form).compactMap { $0 as? RemoteSettingsEditor }.first)
        XCTAssertEqual(editor.value,host.remote)
        var saved:HostRec?; form.onSave = { value,_ in saved = value }
        let save = try XCTUnwrap(descendants(form).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hf-save" })
        save.performClick(nil); XCTAssertEqual(saved?.remote,host.remote)
    }
}
