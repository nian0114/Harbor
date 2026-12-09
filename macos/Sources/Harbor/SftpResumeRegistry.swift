import Foundation
import HarborKit

/// Main-thread ownership with serialized disk work. A checkpoint belongs to
/// one queue at a time, even when several SFTP windows are open.
final class SftpResumeRegistry {
    static let shared = SftpResumeRegistry()
    let claims = TransferClaims()
    private let disk = DispatchQueue(label:"harbor.sftp.checkpoints",qos:.utility)
    private let file: SftpCheckpointFile
    private var records:[UUID:SftpCheckpoint]=[:], owners:[UUID:UUID]=[:]
    private var loaded=false, loadFailed=false
    private var pending:[()->Void]=[]
    init(file:SftpCheckpointFile?=nil) {
        self.file=file ?? SftpCheckpointFile(directory:Vault.shared.dataDir.appendingPathComponent("sftp-resume",isDirectory:true))
        disk.async { [self] in
            let result=Result { try self.file.read() }
            DispatchQueue.main.async { [self] in
                switch result {
                case .success(let values): records=Dictionary(uniqueKeysWithValues:values.map { ($0.id,$0) })
                case .failure: loadFailed=true
                }
                loaded=true;let work=pending;pending=[];work.forEach { $0() }
            }
        }
    }
    func restore(owner:UUID,completion:@escaping ([SftpCheckpoint],Bool)->Void) {
        guard loaded else { pending.append { [weak self] in self?.restore(owner:owner,completion:completion) };return }
        let available=records.values.filter { owners[$0.id]==nil }.sorted { $0.updated<$1.updated }
        for item in available { owners[item.id]=owner }
        completion(available,!loadFailed)
    }
    func update(_ record:SftpCheckpoint,owner:UUID,completion:((Bool)->Void)?=nil) {
        guard loaded else { pending.append { [weak self] in self?.update(record,owner:owner,completion:completion) };return }
        guard record.valid,records[record.id] != nil || records.count<500,
              owners[record.id]==nil || owners[record.id]==owner else { completion?(false);return }
        records[record.id]=record;owners[record.id]=owner;save(completion)
    }
    func remove(_ id:UUID,owner:UUID,completion:((Bool)->Void)?=nil) {
        guard owners[id]==owner else { return }
        records.removeValue(forKey:id);owners.removeValue(forKey:id);save(completion)
    }
    func release(owner:UUID) { owners=owners.filter { $0.value != owner } }
    private func save(_ completion:((Bool)->Void)?) {
        guard !loadFailed else { completion?(false);return }
        let snapshot=Array(records.values)
        disk.async { [self] in
            let ok=(try? file.write(snapshot)) != nil
            DispatchQueue.main.async { completion?(ok) }
        }
    }
}
