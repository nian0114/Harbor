import AppKit
import XCTest
@testable import Harbor

final class DesktopFocusTests: XCTestCase {
    func testDisablingPassthroughReleasesTheRemoteCommandAndLetterKeys() throws {
        let (window,_,canvas) = fixture(); defer { window.close() }
        window.makeFirstResponder(canvas); canvas.passthrough = true
        var down: [UInt32] = [], up: [UInt32] = []
        canvas.onInput = { if case let .key(symbol,_,pressed) = $0 { if pressed { down.append(symbol) } else { up.append(symbol) } } }
        let command = try XCTUnwrap(NSEvent.keyEvent(with:.flagsChanged,location:.zero,modifierFlags:.command,
            timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:0x37))
        canvas.flagsChanged(with:command)
        let key = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,
            timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"t",charactersIgnoringModifiers:"t",isARepeat:false,keyCode:17))
        XCTAssertTrue(window.performKeyEquivalent(with:key))
        XCTAssertEqual(down.count,2)
        canvas.passthrough = false
        XCTAssertEqual(Set(up),Set(down),"Turning off passthrough cannot leave Super or a letter held remotely")
    }
    func testPassthroughConsumesWindowShortcutsOnlyWhileTheCanvasOwnsFocus() throws {
        let (window,input,canvas) = fixture(); defer { window.close() }
        var keys: [(UInt32,Bool)] = []
        canvas.onInput = { if case let .key(symbol,_,down) = $0 { keys.append((symbol,down)) } }
        let event = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,
            timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"t",charactersIgnoringModifiers:"t",isARepeat:false,keyCode:17))
        XCTAssertTrue(window.makeFirstResponder(canvas))
        canvas.passthrough = true
        XCTAssertTrue(window.performKeyEquivalent(with:event),"Consume Cmd-T before Harbor opens a new tab")
        XCTAssertEqual(keys.map { $0.0 },[116]); XCTAssertEqual(keys.map { $0.1 },[true])
        let up = try XCTUnwrap(NSEvent.keyEvent(with:.keyUp,location:.zero,modifierFlags:.command,
            timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"t",charactersIgnoringModifiers:"t",isARepeat:false,keyCode:17))
        canvas.keyUp(with:up)
        XCTAssertEqual(keys.map { $0.1 },[true,false])
        window.makeFirstResponder(input)
        XCTAssertFalse(canvas.performKeyEquivalent(with:event),"A host field must retain its own shortcuts")
        window.makeFirstResponder(canvas); canvas.passthrough = false
        XCTAssertFalse(canvas.performKeyEquivalent(with:event))
    }
    private func fixture() -> (NSWindow, NSTextField, RdCanvasView) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let input = NSTextField(frame: NSRect(x: 0, y: 260, width: 200, height: 24))
        let canvas = RdCanvasView(frame: NSRect(x: 0, y: 0, width: 500, height: 250))
        window.contentView!.addSubview(input); window.contentView!.addSubview(canvas)
        input.nextKeyView = canvas; canvas.nextKeyView = input
        return (window, input, canvas)
    }
    func testNativeKeyViewLoopCanReachCanvasAndFirstKeyUsesItsInputHandler() throws {
        let (window, input, canvas) = fixture()
        defer { window.close() }
        window.makeFirstResponder(input)
        XCTAssertFalse(canvas.focusRingVisible)
        XCTAssertTrue(canvas.canBecomeKeyView)
        window.selectKeyView(following: input)
        XCTAssertTrue(window.firstResponder === canvas)
        XCTAssertTrue(canvas.focusRingVisible)
        var keys: [(UInt32, Bool)] = []
        canvas.onInput = { if case let .key(keysym, _, down) = $0 { keys.append((keysym, down)) } }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let key = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "a",
                charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
            if type == .keyDown { window.firstResponder?.keyDown(with: key) }
            else { window.firstResponder?.keyUp(with: key) }
        }
        XCTAssertEqual(keys.map { $0.0 }, [97, 97])
        XCTAssertEqual(keys.map { $0.1 }, [true, false])
        window.makeFirstResponder(input)
        XCTAssertFalse(canvas.focusRingVisible)
    }
    func testAXFocusIsNamedAndDoesNotClickTheRemoteDesktop() {
        let (window, input, canvas) = fixture()
        defer { window.close() }
        window.makeFirstResponder(input)
        var pointers = 0, releases = 0
        canvas.onInput = {
            if case .pointer = $0 { pointers += 1 }
            if case .releaseAll = $0 { releases += 1 }
        }
        XCTAssertEqual(canvas.accessibilityRole(), .image)
        XCTAssertFalse(canvas.accessibilityLabel()!.isEmpty)
        XCTAssertEqual(canvas.toolTip, canvas.accessibilityHelp())
        canvas.setAccessibilityFocused(true)
        XCTAssertTrue(canvas.isAccessibilityFocused())
        XCTAssertEqual(pointers, 0)
        window.makeFirstResponder(input)
        XCTAssertFalse(canvas.focusRingVisible)
        XCTAssertEqual(releases, 1)
    }
    func testPhysicalModifierFlagsAreReportedAndClearedOnBlur() throws {
        let (window, _, canvas) = fixture()
        defer { window.close() }
        window.makeFirstResponder(canvas)
        var states: [NSEvent.ModifierFlags] = []
        canvas.onModifiersChanged = { states.append($0) }
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero,
            modifierFlags: [.control, .option], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 0x3b))
        canvas.flagsChanged(with: event)
        window.makeFirstResponder(window.contentView)
        XCTAssertEqual(states, [[.control, .option], []])
    }

    func testReadOnlyTransitionReleasesHeldKeysAndModifiersWithoutLosingFocus() throws {
        let (window, _, canvas) = fixture(); defer { window.close() }
        XCTAssertTrue(window.makeFirstResponder(canvas))
        var keys: [(UInt32, Bool)] = [], releases = 0
        canvas.onInput = {
            if case let .key(sym, _, down) = $0 { keys.append((sym,down)) }
            if case .releaseAll = $0 { releases += 1 }
        }
        let a = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "a",
            charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        canvas.keyDown(with: a)
        let ctrl = try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: .control,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: false, keyCode: 0x3b))
        canvas.flagsChanged(with: ctrl)
        canvas.releasePressedInput()
        XCTAssertTrue(window.firstResponder === canvas)
        XCTAssertEqual(keys.filter { $0.1 }.count, 2)
        XCTAssertEqual(keys.filter { !$0.1 }.count, 2)
        XCTAssertEqual(releases, 1)
        canvas.releasePressedInput()
        XCTAssertEqual(keys.filter { !$0.1 }.count, 2)
    }

}
