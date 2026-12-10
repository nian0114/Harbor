import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class TerminalCommandKeyTests: XCTestCase {
    private func event(_ code: UInt16, _ text: String, window: NSWindow,
                       flags: NSEvent.ModifierFlags = [], unmodified: String? = nil) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: text, charactersIgnoringModifiers: unmodified ?? text,
            isARepeat: false, keyCode: code)!
    }
    private func window(_ terminal: TerminalView) -> NSWindow {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:480),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=terminal
        window.makeKeyAndOrderFront(nil);window.makeFirstResponder(terminal)
        return window
    }
    private func shellFixture(_ body: (TerminalView,NSWindow,URL) throws -> Void) throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let shell=directory.appendingPathComponent("shell")
        try "#!/bin/sh\nexec /usr/bin/env HISTFILE=/dev/null /bin/bash --noprofile --norc -i\n".write(to:shell,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:shell.path)
        let session=Session(shell:shell.path,rows:24,cols:80,scrollback:100)
        let terminal=TerminalView();terminal.session=session
        let host=window(terminal)
        defer { session.close();host.close() }
        XCTAssertTrue(session.alive)
        try body(terminal,host,directory)
    }
    private func waitForFile(_ file: URL) -> Bool {
        let deadline=ProcessInfo.processInfo.systemUptime+3
        while ProcessInfo.processInfo.systemUptime<deadline {
            if let bytes = try? Data(contentsOf:file), !bytes.isEmpty { return true }
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01))
        }
        return false
    }
    func testWindowReturnAndKeypadEnterActuallyExecuteShellCommands() throws {
        for code:UInt16 in [36,76] {
            try shellFixture { terminal,host,directory in
                let result=directory.appendingPathComponent("executed")
                terminal.insertText("printf 'executed' > '\(result.path)'",replacementRange:NSRange(location:NSNotFound,length:0))
                var enters=0
                terminal.inputMirror={ if case .key(let key,_)=$0,key==KeyMap.HB_KEY_ENTER { enters+=1 } }
                NSApplication.shared.sendEvent(event(code,"\r",window:host))
                XCTAssertTrue(waitForFile(result),"AppKit Return must execute, not merely echo the command")
                XCTAssertEqual(try? String(contentsOf:result,encoding:.utf8),"executed")
                XCTAssertEqual(enters,1,"One physical Return must emit one terminal key")
            }
        }
    }
    func testInputServiceNewlineDoesNotSubmitAnUncommittedComposition() throws {
        for selector in [#selector(NSResponder.insertNewline(_:)),#selector(NSResponder.insertLineBreak(_:)),
                         #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))] {
          try shellFixture { terminal,_,directory in
            let result=directory.appendingPathComponent("service-newline")
            terminal.insertText("printf 'service' > '\(result.path)'",replacementRange:NSRange(location:NSNotFound,length:0))
            terminal.setMarkedText("ni",selectedRange:NSRange(location:2,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
            terminal.doCommand(by:selector)
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.1))
            XCTAssertFalse(FileManager.default.fileExists(atPath:result.path))
            terminal.unmarkText()
            terminal.doCommand(by:selector)
            XCTAssertTrue(waitForFile(result))
            XCTAssertEqual(try? String(contentsOf:result,encoding:.utf8),"service")
          }
        }
    }
    func testWindowControlCInterruptsForegroundProgramAndReturnsToShell() throws {
        try shellFixture { terminal, host, directory in
            let started = directory.appendingPathComponent("started")
            let recovered = directory.appendingPathComponent("recovered")
            terminal.insertText("printf ready > '\(started.path)'; sleep 30",
                                replacementRange: NSRange(location: NSNotFound, length: 0))
            NSApplication.shared.sendEvent(event(36, "\r", window: host))
            XCTAssertTrue(waitForFile(started))
            NSApplication.shared.sendEvent(event(8, "\u{3}", window: host,
                                                 flags: .control, unmodified: "c"))
            terminal.insertText("printf recovered > '\(recovered.path)'",
                                replacementRange: NSRange(location: NSNotFound, length: 0))
            NSApplication.shared.sendEvent(event(36, "\r", window: host))
            XCTAssertTrue(waitForFile(recovered), "Ctrl-C must interrupt sleep and let the shell execute the next command")
            XCTAssertEqual(try? String(contentsOf: recovered, encoding: .utf8), "recovered")
        }
    }
    private final class Bytes { var data=Data() }
    func testControlShortcutsReachTheVTOnceBeforeTextServices() throws {
        let vt = try XCTUnwrap(hb_vt_new(24, 80, 100)), bytes = Bytes()
        hb_vt_set_output_fn(vt, { data, count, context in
            guard let data, let context else { return }
            Unmanaged<Bytes>.fromOpaque(context).takeUnretainedValue().data.append(Data(bytes: data, count: count))
        }, Unmanaged.passUnretained(bytes).toOpaque())
        let terminal = TerminalView(); terminal.extVt = vt; terminal.extWritable = true
        let host = window(terminal)
        defer { terminal.extVt = nil; host.close(); hb_vt_free(vt) }
        let cases: [(UInt16, String, UInt8)] = [(8,"c",3), (2,"d",4), (6,"z",26),
            (37,"l",12), (0,"a",1), (14,"e",5), (32,"u",21), (13,"w",23)]
        for (code, letter, byte) in cases {
            bytes.data.removeAll()
            NSApplication.shared.sendEvent(event(code, String(UnicodeScalar(byte)), window: host,
                flags: .control, unmodified: letter))
            XCTAssertEqual(bytes.data, Data([byte]), "Ctrl-\(letter) must reach the terminal exactly once")
        }
    }
    func testNonComposingSpecialKeysReachTheVTOnceWithTheirModifiers() throws {
        let vt=try XCTUnwrap(hb_vt_new(24,80,100)),bytes=Bytes()
        hb_vt_set_output_fn(vt,{ data,count,context in
            guard let data,let context else { return }
            Unmanaged<Bytes>.fromOpaque(context).takeUnretainedValue().data.append(Data(bytes:data,count:count))
        },Unmanaged.passUnretained(bytes).toOpaque())
        let terminal=TerminalView();terminal.extVt=vt;terminal.extWritable=true
        let host=window(terminal)
        defer { terminal.extVt=nil;host.close();hb_vt_free(vt) }
        let cases:[(UInt16,String,NSEvent.ModifierFlags,String)]=[
            (36,"\r",[],"\r"),(76,"\r",.numericPad,"\r"),
            (48,"\t",[],"\t"),(48,"\t",.shift,"\u{1b}[Z"),
            (126,"\u{f700}",[],"\u{1b}[A"),(125,"\u{f701}",[],"\u{1b}[B"),
            (123,"\u{f702}",[],"\u{1b}[D"),(124,"\u{f703}",[],"\u{1b}[C"),
            (51,"\u{7f}",[],"\u{7f}")]
        for (code,text,flags,expected) in cases {
            bytes.data.removeAll()
            terminal.keyDown(with:event(code,text,window:host,flags:flags))
            XCTAssertEqual(bytes.data,Data(expected.utf8),"Physical key \(code) must not disappear into text services")
        }
    }
}
