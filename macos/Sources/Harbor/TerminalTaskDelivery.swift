import Foundation
import HarborKit
import CHarbor

/// One owner-approved task. Never rebind or retry a paste after enqueue.
final class TerminalTaskDelivery {
    enum Result:Equatable { case waiting, pasted, submitted, stopped, limited, received(CollaborationEngine.Verdict) }
    private let receipt:UUID?
    private var submitted=false
    private let remoteClaude:Bool
    private let agy:Bool
    private let buddy:Bool
    private let kiro:Bool
    private let codex:Bool
    private let mimo:Bool
    private let openCode:Bool
    private var expanded=false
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
        if remote {
            process=nil
            codex = !session.isLocal && tool == .codex
            buddy = !session.isLocal && tool == .codebuddy
            mimo = !session.isLocal && tool == .mimocode
            openCode = !session.isLocal && (tool == .opencode || tool == .mimocode)
        }
        else {
            guard let agent=session.foregroundAgentProcess,
                  tool == .custom || agent.suggestedTool == tool else { return nil }
            process=agent.identity
            codex=agent.suggestedTool == .codex
            buddy=agent.suggestedTool == .codebuddy
            mimo=agent.suggestedTool == .mimocode
            openCode=agent.suggestedTool == .opencode || agent.suggestedTool == .mimocode
        }
        agy=remote && !session.isLocal && tool == .agy
        kiro=remote && !session.isLocal && tool == .kiro
        self.session=session
        remoteClaude=remote && !session.isLocal && tool == .claude
        self.now=now
        self.expires=expires ?? now().advanced(by:.seconds(3600))
        deadline=self.expires
        self.receipt=receipt
        self.text=text
        generation=hb_session_input_generation(session.sess)
    }

    // OpenCode folds three-line pastes. A whitespace-only paste can import the clipboard.
    static func openCodePaste(_ text:String)->String? {
        var chunks=[String]()
        var pending=""
        for (i,line) in text.components(separatedBy:"\n").enumerated() {
            if i>0 { pending+="\n" }
            guard !line.trimmingCharacters(in:.whitespaces).isEmpty else {
                if !line.isEmpty { return nil }
                continue
            }
            if pending=="\n\n",let last=chunks.last,!last.contains("\n") {
                chunks[chunks.count-1]+="\n"
                pending="\n"
            }
            guard pending.count<=1 else { return nil }
            chunks.append(pending+line)
            pending=""
        }
        guard !chunks.isEmpty,pending.isEmpty,chunks.joined().utf8.elementsEqual(text.utf8) else { return nil }
        return chunks.map { "\u{1b}[200~"+$0+"\u{1b}[201~" }.joined()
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
        let state=hb_session_input_state(handle).state
        switch state {
        case HB_INPUT_SENSITIVE:
            let group=current.foregroundProcesses
            guard let process,let agent=buddy ? current.foregroundAgentProcess : AgentProcessObservation.uniqueAgent(in:group),agent.identity==process,
                  let leader=group.first,
                  (codex || mimo) ? (leader.pid==agent.pid || leader.name=="node") : ((buddy || openCode || agent.suggestedTool == .claude) && leader.pid==agent.pid),
                  hb_session_raw_editor(handle,leader.pid) else { return .stopped }
        case HB_INPUT_CONNECTING,HB_INPUT_ENDED,HB_INPUT_IDLE: return .stopped
        default: break
        }
        var rows:Int32=0,cols:Int32=0,row:Int32=0,col:Int32=0
        hb_vt_size(vt,&rows,&cols)
        hb_vt_cursor(vt,&row,&col,nil,nil,nil)
        guard rows>0,cols>0,row>=0,row<rows,
              let screen=hb_vt_get_text(vt,0,0,rows-1,cols-1,false) else { return .stopped }
        defer { free(screen) }
        let page=String(cString:screen)
        func lineAt(_ r:Int32)->String {
            guard r>=0,r<rows,let p=hb_vt_get_text(vt,r,0,r,cols-1,false) else { return "" }
            defer { free(p) }
            return String(cString:p)
        }
        func editorLine(_ r:Int32,_ left:Int)->String {
            guard mimo,left>=0,cols>2*Int32(left),r>=0,r<rows,
                  let p=hb_vt_get_text(vt,r,Int32(left),r,cols-Int32(left)-1,false) else { return lineAt(r) }
            defer { free(p) }
            return String(repeating:" ",count:left)+String(cString:p)
        }
        func openFrame(_ start:Int32,_ left:Int)->Bool {
            guard left>=0,start>0,row+3<rows else { return false }
            let edge=String(repeating:" ",count:left)+"┃"
            return editorLine(start-1,left)==edge && editorLine(row+1,left)==edge &&
                editorLine(row+2,left).hasPrefix(edge+"  Build · ") &&
                editorLine(row+3,left).trimmingCharacters(in:.whitespaces).hasPrefix("╹▀▀▀▀")
        }
        func emptyCodexEditor()->Bool {
            guard codex,col==2,let p=hb_vt_get_text(vt,row,0,row,cols-1,false) else { return false }
            defer { free(p) }
            let label=String(cString:p)
            guard label=="› Ask Codex to do anything" else { return false }
            for index in 2..<label.count {
                var cell=hb_cell()
                guard hb_vt_get_cell(vt,row,Int32(index),&cell),cell.attrs & UInt16(HB_ATTR_DIM) != 0 else { return false }
            }
            return true
        }
        func divider(_ r:Int32)->Bool {
            guard r>=0,r<rows,let p=hb_vt_get_text(vt,r,0,r,cols-1,false) else { return false }
            defer { free(p) }
            let line=String(cString:p)
            return line.count>=20 && line.allSatisfy { $0=="─" }
        }
        func emptyKiroEditor()->Bool {
            var cursor=hb_cell()
            return kiro && col==2 && divider(row-3) && lineAt(row-2).hasPrefix("Default · ") &&
                lineAt(row)=="›  ask a question or describe a task ↵" &&
                hb_vt_get_cell(vt,row,col,&cursor) && cursor.attrs & UInt16(HB_ATTR_REVERSE) != 0
        }
        func agyReady()->Bool {
            let footer=lineAt(row+2)
            return col==2 && divider(row-1) && divider(row+1) &&
                footer.hasPrefix("? for shortcuts") && footer.contains("accept-edits · ")
        }
        if !submitted {
            guard ready || marker==nil else { return .stopped }
            if let receipt,page.contains("HB-"+receipt.uuidString+" ") { return .stopped }
            for line in page.split(whereSeparator: \.isNewline) {
                switch AgentScreenState.detect(String(line)) {
                case .limited,.permission,.contextFull,.working: return .stopped
                default: break
                }
            }
        }
        if buddy {
            let start=row-Int32(marker==nil || submitted ? 0 : text.filter { $0=="\n" }.count)
            let frame=divider(start-1) && divider(row+1) && lineAt(row+2).contains("← for agents")
            if !submitted {
                guard frame else { return .stopped }
                if marker==nil {
                    var cursor=hb_cell()
                    guard col==2,lineAt(row)==">",hb_vt_get_cell(vt,row,col,&cursor),
                          cursor.attrs & UInt16(HB_ATTR_REVERSE) != 0 else { return .stopped }
                    if !ready { finished=false;return .waiting }
                    guard let paste=Self.openCodePaste(text),paste.utf8.count<=4096,
                          hb_session_queue_notice(handle,generation,paste,paste.utf8.count) else { return .stopped }
                    marker=">"
                    deadline=min(expires,now().advanced(by:.seconds(5)))
                    generation &+= 1
                    finished=false
                    return .pasted
                }
            }
        }
        if agy && !submitted {
            if marker==nil {
                guard agyReady() else { return .stopped }
                if lineAt(row) != ">" {
                    guard lineAt(row)=="> Accept-edits mode: file edits auto-approved (shift+tab to cycle)" else { return .stopped }
                    for i in 2..<lineAt(row).count {
                        var cell=hb_cell()
                        guard hb_vt_get_cell(vt,row,Int32(i),&cell),cell.fg.type==HB_COLOR_INDEXED,cell.fg.idx==8 else { return .stopped }
                    }
                }
            } else {
                let start=row-Int32(text.filter { $0=="\n" }.count)
                guard divider(start-1),divider(row+1),lineAt(row+2).contains("accept-edits · ") else { return .stopped }
            }
        }
        if openCode && !submitted {
            let parts=text.components(separatedBy:"\n")
            if marker==nil {
                let left=Int(col)-3
                guard openFrame(row,left) else { return .stopped }
                let edge=String(repeating:" ",count:left)+"┃"
                let field=editorLine(row,left)
                guard mimo ? field==edge+"  输入消息...(输入/唤起命令)" :
                    field.hasPrefix(edge+"  Ask anything… \"") else { return .stopped }
                if !ready { finished=false;return .waiting }
                guard let paste=Self.openCodePaste(text) else { return .stopped }
                guard paste.utf8.count<=4096,hb_session_queue_notice(handle,generation,paste,paste.utf8.count) else { return .stopped }
                marker=edge
                deadline=min(expires,now().advanced(by:.seconds(5)))
                generation &+= 1
                finished=false
                return .pasted
            }
            let start=row-Int32(parts.count-1)
            guard let edge=marker,openFrame(start,edge.count-1),col>0,col<cols,
                  parts.enumerated().allSatisfy({ i,part in
                      editorLine(start+Int32(i),edge.count-1).utf8.elementsEqual((edge+(part.isEmpty ? "" : "  "+part)).utf8)
                  }),let tail=hb_vt_get_text(vt,row,col,row,cols-1,false) else { return .stopped }
            defer { free(tail) }
            guard String(cString:tail).isEmpty,hb_session_queue_notice(handle,generation,"\r",1) else { return .stopped }
            if receipt != nil { generation &+= 1;submitted=true;finished=false;deadline=expires }
            return .submitted
        }
        if !buddy && !codex && (state==HB_INPUT_SENSITIVE || remoteClaude) && !submitted {
            if !expanded,marker=="❯",divider(row-1),divider(row+1),page.contains("paste again to expand"),
               let folded=hb_vt_get_text(vt,row,0,row,cols-1,false) {
                defer { free(folded) }
                let label=String(cString:folded)
                let count=text.filter { $0=="\n" }.count
                let prefix="❯\u{a0}[Pasted text #",suffix=" +\(count) lines]"
                guard label.hasPrefix(prefix),label.hasSuffix(suffix),label.count==Int(col),
                      Int(label.dropFirst(prefix.count).dropLast(suffix.count)) != nil else { return .stopped }
                let paste="\u{1b}[200~"+text+"\u{1b}[201~"
                guard hb_session_queue_notice(handle,generation,paste,paste.utf8.count) else { return .stopped }
                expanded=true
                generation &+= 1
                finished=false
                return .waiting
            }
            let first=row-(marker==nil ? 0 : Int32(text.filter { $0=="\n" }.count))
            guard divider(first-1),divider(row+1) else { return .stopped }
        }
        if submitted,let receipt {
            let prefix="HB-"+receipt.uuidString+" "
            func outputLine(_ raw:String)->String {
                if mimo,raw.count==Int(cols)-2,raw.hasSuffix("  █") {
                    return raw.dropLast().trimmingCharacters(in:.whitespaces)
                }
                return raw.trimmingCharacters(in:.whitespaces)
            }
            let lines=page.components(separatedBy:.newlines).map(outputLine)
            let claude=marker=="❯" && divider(row-1) && divider(row+1)
            let matches=lines.filter { (buddy && $0.hasPrefix("● "+prefix)) || $0.hasPrefix(prefix) || (claude && $0.hasPrefix("⏺ "+prefix)) ||
                ((codex || kiro) && $0.hasPrefix("• "+prefix)) }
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
                let decorated=claude && line.hasPrefix("⏺ ")
                if (codex || kiro) && !line.hasPrefix("• ") { return .stopped }
                if buddy && !line.hasPrefix("● ") { return .stopped }
                let value=line.dropFirst(prefix.count+((buddy || decorated || codex || kiro) ? 2 : 0))
                guard let verdict=CollaborationEngine.Verdict(rawValue:String(value)) else { return .stopped }
                if agy {
                    if agyReady(),lineAt(row)==">" {
                        let recent=(0..<(row-1)).map { outputLine(lineAt($0)) }.filter { !$0.isEmpty }
                        if recent.last==line { return .received(verdict) }
                    }
                    finished=false
                    return .waiting
                }
                if buddy {
                    if col==2,lineAt(row)==">",divider(row-1),divider(row+1),lineAt(row+2).contains("← for agents") {
                        let recent=(0..<(row-1)).map { outputLine(lineAt($0)) }.filter { !$0.isEmpty }
                        if recent.last==line || (recent.last?.hasPrefix("✔ Worked for ")==true && recent.dropLast().last==line) {
                            return .received(verdict)
                        }
                    }
                    finished=false
                    return .waiting
                }
                if kiro {
                    if emptyKiroEditor() {
                        let output=(0..<(row-3)).map { lineAt($0).trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }
                        if output.last?.hasPrefix("▸ Credits: turn ")==true,output.last?.contains("| Time: ")==true,
                           output.dropLast().last==line { return .received(verdict) }
                    }
                    finished=false
                    return .waiting
                }
                if openCode {
                    let left=Int(col)-3
                    if openFrame(row,left),editorLine(row,left)==String(repeating:" ",count:left)+"┃" {
                        let recent=(0..<row-1).map { outputLine(lineAt($0)) }.filter { !$0.isEmpty }
                        if recent.last?.hasPrefix("▣  Build · ")==true,recent.dropLast().last==line { return .received(verdict) }
                    }
                    finished=false
                    return .waiting
                }
                if row>0,col==2,let recent=hb_vt_get_text(vt,0,0,row,cols-1,false) {
                    defer { free(recent) }
                    let visible=String(cString:recent).components(separatedBy:.newlines)
                        .map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }
                    if codex {
                        var output=visible.dropLast()
                        if let last=output.last,last.range(of:#"^Worked for (?:[0-9]+m )?<?[0-9]+s • [0-9]{2}:[0-9]{2}$"#,options:.regularExpression) != nil {
                            output=output.dropLast()
                        }
                        if emptyCodexEditor(),output.last==line { return .received(verdict) }
                    } else if decorated,visible.last==marker {
                        var output=visible.dropLast(2)
                        if let last=output.last,last.hasPrefix("✻ "),last.contains(" for "),last.hasSuffix("s") {
                            output=output.dropLast()
                        }
                        if output.last==line { return .received(verdict) }
                    } else if visible.last==marker,visible.dropLast().last==line { return .received(verdict) }
                }
            }
            finished=false
            return .waiting
        }
        func queue(_ value:String)->Bool {
            hb_session_queue_notice(handle,generation,value,value.utf8.count)
        }
        guard let marker else {
            guard let line=hb_vt_get_text(vt,row,0,row,cols-1,false) else { return .stopped }
            defer { free(line) }
            let raw=String(cString:line)
            if codex && !emptyCodexEditor() { return .stopped }
            if kiro && !emptyKiroEditor() { return .stopped }
            let prompt=agy ? ">" : (codex || kiro) ? "›" : raw=="❯\u{a0}" ? "❯" : raw
            guard agy || ["❯","›"].contains(prompt),col==2 else { return .stopped }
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
        let formattedEdit=(agy || buddy || codex || kiro || (marker=="❯" && divider(start-1) && divider(row+1))) &&
            text.components(separatedBy:"\n").enumerated().allSatisfy { index,part in
                let r=start+Int32(index)
                guard let p=hb_vt_get_text(vt,r,0,r,cols-1,false) else { return false }
                defer { free(p) }
                let expected=index==0 ? (agy || buddy ? "> " : (codex || kiro) ? "› " : "❯\u{a0}")+part : (part.isEmpty ? "" : "  "+part)
                return String(cString:p).utf8.elementsEqual(expected.utf8)
            }
        guard formattedEdit || (!agy && !buddy && !codex && !kiro && echoed.utf8.elementsEqual((marker+" "+text).utf8)),queue("\r") else { return .stopped }
        if receipt != nil {
            generation &+= 1
            submitted=true
            finished=false
            deadline=expires
        }
        return .submitted
    }
}
