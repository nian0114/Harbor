import Foundation
import HarborKit

/// Keep a successful empty result distinct from an unrequested list. Request
/// identities also prevent a late response from restoring a previous account.
final class AccountDeviceList {
    enum Phase { case idle, loading, loaded, failed }
    private(set) var phase: Phase = .idle
    private(set) var devices: [SyncKit.DeviceInfo] = []
    private(set) var error: String?
    private var account: String?
    private var request: UUID?

    func activate(account: String?) {
        guard self.account != account else { return }
        self.account = account
        devices = []; phase = .idle; error = nil; request = nil
    }
    func begin() -> UUID? {
        guard account != nil, phase == .idle else { return nil }
        let id = UUID(); request = id; phase = .loading; error = nil
        return id
    }
    @discardableResult
    func finish(_ id: UUID, devices: [SyncKit.DeviceInfo]?, error: String?) -> Bool {
        guard request == id else { return false }
        request = nil
        if let devices {
            self.devices = devices; phase = .loaded; self.error = nil
        } else {
            phase = .failed; self.error = error
        }
        return true
    }
    func reload() { request = nil; phase = .idle; error = nil }
    func remove(_ id: String) { devices.removeAll { $0.id == id } }
}
