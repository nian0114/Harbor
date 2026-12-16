import Foundation
import HarborKit
import CHarbor

/// One owner-approved task. Never rebind or retry a paste after enqueue.
final class TerminalTaskDelivery {
    enum Result:Equatable { case waiting, pasted, submitted, stopped, limited, received(CollaborationEngine.Verdict) }
    private let receipt:UUID?
    private var submitted=false
    private weak var session:Session?
    private let process:UUID?
    private let text:String
    private var generation:UInt64
    private var marker:String?
    private var finished=false
    private let now:()->ContinuousClock.Instant
    let expires:ContinuousClock.Instant
    private var deadline:ContinuousClock.Instant

    init?(session:Session,tool:CollaborationGraph.Tool,remote:Bool,text:String,receipt:UUID?=nil,
          expires:ContinuousClock.Instant?=nil,now:@escaping ()->ContinuousClock.Instant = { .now }) {
        guard session.alive,!text.isEmpty,text.utf8.count<=4084,
              text.unicodeScalars.allSatisfy({ $0=="\n" || !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        if remote { process=nil }
        else {
            guard let agent=session.foregroundAgentProcess,
                  tool == .custom || agent.suggestedTool == tool else { return nil }
            process=agent.identity
        }
        self.session=session
        self.now=now
        self.expires=expires ?? now().advanced(by:.seconds(3600))
        deadline=self.expires
        self.receipt=receipt
        self.text=text
        generation=hb_session_input_generation(session.sess)
    }

    func stillBound(to current:Session)->Bool {
        now()<expires && session === current && current.alive && hb_session_input_generation(current.sess)==generation &&
            (process == nil || current.foregroundAgentProcess?.identity == process)
    }
    func advance(_ current:Session,ready:Bool=true) -> Result {
        guard !finished else { return .stopped }
        finished=true
        guard now()<deadline,session === current,current.alive,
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
        if submitted,let receipt {
            let prefix="HB-"+receipt.uuidString+" "
            let lines=page.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespaces) }
            let matches=lines.filter { $0.hasPrefix(prefix) }
            guard matches.count<=1,ready else { return .stopped }
            if matches.isEmpty,row>0,col==2,let last=hb_vt_get_text(vt,row-1,0,row,cols-1,false) {
                defer { free(last) }
                let pair=String(cString:last).components(separatedBy:"\n")
                if pair.count==2,pair.last==marker,
                   ["429 Too Many Requests","HTTP 429","Error: 429"].contains(pair[0]),
                   !lines.contains(where:{ [.permission,.working,.contextFull].contains(AgentScreenState.detect($0)) }) {
                    return .limited
                }
            }
            if let line=matches.first {
                for other in lines where !other.isEmpty {
                    switch AgentScreenState.detect(other) {
                    case .permission,.limited,.contextFull: return .stopped
                    case .working: finished=false;return .waiting
                    default: break
                    }
                }
                guard let verdict=CollaborationEngine.Verdict(rawValue:String(line.dropFirst(prefix.count))) else { return .stopped }
                if row>0,col==2,let recent=hb_vt_get_text(vt,0,0,row,cols-1,false) {
                    defer { free(recent) }
                    let visible=String(cString:recent).components(separatedBy:.newlines)
                        .map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }
                    if visible.last==marker,visible.dropLast().last==line { return .received(verdict) }
                }
            }
            finished=false
            return .waiting
        }
        if let receipt,page.contains("HB-"+receipt.uuidString+" ") { return .stopped }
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
            deadline=min(expires,now().advanced(by:.seconds(5)))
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
        if receipt != nil {
            generation &+= 1
            submitted=true
            finished=false
            deadline=expires
        }
        return .submitted
    }
}
