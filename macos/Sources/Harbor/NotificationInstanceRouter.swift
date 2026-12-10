import AppKit

/// UN notifications belong to a bundle identifier, while development copies
/// and independent Harbor processes may share that identifier. Forward an
/// activation to the exact live issuer and require its acknowledgement.
final class NotificationInstanceRouter: NSObject {
    static let activateName = Notification.Name("dev.harbor.Harbor.activate-notification")
    static let replyName = Notification.Name("dev.harbor.Harbor.notification-activated")
    let identity = UUID()
    private let processID = ProcessInfo.processInfo.processIdentifier
    private let launched = String(NSRunningApplication.current.launchDate?.timeIntervalSince1970 ?? 0)
    private let bus: DistributedNotificationCenter
    private var issued: [String:[String:String]] = [:]
    private var order: [String] = []
    private var pending: [String:(origin:String, done:(Bool)->Void)] = [:]
    var onActivate: (([String:String])->Void)?

    init(bus:DistributedNotificationCenter = .default()) {
        self.bus = bus; super.init()
        bus.addObserver(self,selector:#selector(receive(_:)),name:Self.activateName,
                        object:identity.uuidString,suspensionBehavior:.deliverImmediately)
        bus.addObserver(self,selector:#selector(reply(_:)),name:Self.replyName,
                        object:identity.uuidString,suspensionBehavior:.deliverImmediately)
    }
    deinit { bus.removeObserver(self) }

    func register(notification:UUID, target:UUID?) -> [String:String] {
        var info = ["instance":identity.uuidString,"pid":String(processID),"launched":launched,
                    "notification":notification.uuidString]
        if let target { info["target"] = target.uuidString }
        if issued[notification.uuidString] == nil { order.append(notification.uuidString) }
        issued[notification.uuidString] = info
        if order.count > 1000 { issued.removeValue(forKey:order.removeFirst()) }
        return info
    }
    private func owned(_ info:[String:String]) -> [String:String]? {
        guard info["instance"] == identity.uuidString, let id = info["notification"],
              let original = issued[id], original["target"] == info["target"] else { return nil }
        return original
    }
    /// Returns false for expired issuers, unknown notifications and forged or
    /// reused process identities; none may fall through to a different tab.
    func activate(_ info:[String:String], done:@escaping (Bool)->Void) {
        if info["instance"] == identity.uuidString {
            guard let original = owned(info), let onActivate else { done(false); return }
            onActivate(original); done(true); return
        }
        guard let origin = info["instance"], UUID(uuidString:origin) != nil,
              let pid = info["pid"].flatMap(Int32.init),
              let running = NSRunningApplication(processIdentifier:pid), !running.isTerminated,
              running.bundleIdentifier == NSRunningApplication.current.bundleIdentifier,
              info["launched"] == String(running.launchDate?.timeIntervalSince1970 ?? 0) else { done(false); return }
        let request = UUID().uuidString
        pending[request] = (origin,{ accepted in
            if accepted { running.activate(options:[.activateIgnoringOtherApps]) }
            done(accepted)
        })
        var message = info; message["request"] = request; message["replyTo"] = identity.uuidString
        bus.postNotificationName(Self.activateName,object:origin,userInfo:message,deliverImmediately:true)
        DispatchQueue.main.asyncAfter(deadline:.now()+1.5) { [weak self] in
            self?.pending.removeValue(forKey:request)?.done(false)
        }
    }
    @objc private func receive(_ notification:Notification) {
        guard let info = notification.userInfo as? [String:String], let original = owned(info),
              let onActivate, let request = info["request"], let replyTo = info["replyTo"],
              UUID(uuidString:replyTo) != nil else { return }
        onActivate(original)
        bus.postNotificationName(Self.replyName,object:replyTo,
            userInfo:["request":request,"origin":identity.uuidString],deliverImmediately:true)
    }
    @objc private func reply(_ notification:Notification) {
        guard let info = notification.userInfo as? [String:String], let request = info["request"],
              let item = pending[request], item.origin == info["origin"] else { return }
        pending.removeValue(forKey:request); item.done(true)
    }
}
