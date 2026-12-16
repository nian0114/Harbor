import Foundation
import HarborKit
import CHarbor

/// One owner-approved task. Never rebind or retry a paste after enqueue.
final class TerminalTaskDelivery {
    enum Result { case waiting, pasted, submitted, stopped }
    private weak var session:Session?
    private let process:UUID?
    private let text:String
    private var generation:UInt64
    private var marker:String?
    private var finished=false
    private var deadline=Double.infinity

    init?(session:Session,tool:CollaborationGraph.Tool,remote:Bool,text:String) {
        guard session.alive,!text.isEmpty,text.utf8.count<=4084,
              text.unicodeScalars.allSatisfy({ $0=="\n" || !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        if remote { process=nil }
        else {
            guard let agent=session.foregroundAgentProcess,
                  tool == .custom || agent.suggestedTool == tool else { return nil }
            process=agent.identity
        }
        self.session=session
        self.text=text
        generation=hb_session_input_generation(session.sess)
    }

    func advance(_ current:Session,ready:Bool=true) -> Result {
        guard !finished else { return .stopped }
        finished=true
        guard ProcessInfo.processInfo.systemUptime<deadline,session === current,current.alive,
              process == nil || current.foregroundAgentProcess?.identity == process,
              let vt=current.vt,let handle=current.sess else { return .stopped }
        hb_vt_lock(vt)
        defer { hb_vt_unlock(vt) }
        guard hb_session_input_generation(handle)==generation,hb_vt_bracketed_paste(vt) else { return .stopped }
        switch hb_session_input_state(handle).state {
        case HB_INPUT_SENSITIVE,HB_INPUT_CONNECTING,HB_INPUT_ENDED,HB_INPUT_IDLE: return .stopped
        default: break
        }
        var rows:Int32=0,cols:Int32=0,row:Int32=0,col:Int32=0
        hb_vt_size(vt,&rows,&cols)
        hb_vt_cursor(vt,&row,&col,nil,nil,nil)
        guard rows>0,cols>0,row>=0,row<rows,
              let screen=hb_vt_get_text(vt,0,0,rows-1,cols-1,false) else { return .stopped }
        defer { free(screen) }
        let page=String(cString:screen)
        for line in page.split(whereSeparator: \.isNewline) {
            switch AgentScreenState.detect(String(line)) {
            case .limited,.permission,.contextFull,.working: return .stopped
            default: break
            }
        }
        func queue(_ value:String)->Bool {
            hb_session_queue_notice(handle,generation,value,value.utf8.count)
        }
        guard let marker else {
            guard let line=hb_vt_get_text(vt,row,0,row,cols-1,false) else { return .stopped }
            defer { free(line) }
            let prompt=String(cString:line)
            guard ["❯","›"].contains(prompt),col==2 else { return .stopped }
            if !ready { finished=false;return .waiting }
            guard queue("\u{1b}[200~"+text+"\u{1b}[201~") else { return .stopped }
            self.marker=prompt
            deadline=ProcessInfo.processInfo.systemUptime+5
            generation &+= 1
            finished=false
            return .pasted
        }
        // Only submit when the entire edit is visible immediately before the cursor.
        guard ready,col>0,col<cols,
              let tail=hb_vt_get_text(vt,row,col,row,cols-1,false) else { return .stopped }
        defer { free(tail) }
        guard String(cString:tail).isEmpty else { return .stopped }
        let start=row-Int32(text.filter { $0=="\n" }.count)
        guard start>=0,let edit=hb_vt_get_text(vt,start,0,row,col,false) else { return .stopped }
        defer { free(edit) }
        let echoed=String(cString:edit)
        if echoed.hasSuffix("\n"+marker) || echoed==marker { finished=false; return .waiting }
        guard echoed.utf8.elementsEqual((marker+" "+text).utf8),queue("\r") else { return .stopped }
        return .submitted
    }
}
