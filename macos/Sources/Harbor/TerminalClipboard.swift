import AppKit
import CHarbor

enum TerminalClipboard {
    @discardableResult
    static func receive(_ event:hb_sess_event,allowed:Bool,
                        write:(String)->Bool = { ClipboardCopy.write($0) }) -> Bool {
        guard allowed,event.type == HB_SESS_EV_CLIPBOARD,let text=event.text,
              strnlen(text,1_048_577) <= 1_048_576 else { return false }
        return write(String(cString:text))
    }
}
