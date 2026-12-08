import Foundation
import CHarbor

extension Notification.Name { static let hbCompletionCandidates=Notification.Name("hb.terminal.completion-candidates") }

/// Cache local records away from the input/render path. A reset invalidates
/// in-flight snapshots so deleted history cannot reappear as a suggestion.
final class TerminalCompletionHistory {
    static let shared=TerminalCompletionHistory()
    private(set) var entries:[String]=[]
    private var revision:UInt64=0
    private var loading=false,again=false
    private var observer:NSObjectProtocol?
    private init() {
        observer=NotificationCenter.default.addObserver(forName:.hbVaultChanged,object:nil,queue:.main) { [weak self] note in
            guard let self,let type=note.userInfo?["type"] as? String,["history","reset"].contains(type) else { return }
            self.revision &+= 1;self.entries=[];NotificationCenter.default.post(name:.hbCompletionCandidates,object:nil);self.refresh()
        }
        refresh()
    }
    func refresh() {
        guard !loading else { again=true;return }
        guard let vault=Vault.shared.vault else { return }
        loading=true;let token=revision
        DispatchQueue.global(qos:.utility).async { [weak self] in
            var values:UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?,count=0
            let result=hb_vault_history_search(vault,"",1000,&values,&count)
            let entries=result == HB_OK ? (0..<count).compactMap { values?[$0].map { String(cString:$0) } } : []
            hb_strfreev(values,count)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return };self.loading=false
                if token == self.revision { self.entries=entries;NotificationCenter.default.post(name:.hbCompletionCandidates,object:nil) }
                if self.again { self.again=false;self.refresh() }
            }
        }
    }
}
