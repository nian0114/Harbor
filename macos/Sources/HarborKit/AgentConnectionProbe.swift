import Foundation

public enum AgentConnectionFailure:Error,Equatable {
    case unsupportedTool,remoteRequiresSSH,invalidEndpoint,missingCredential,invalidCredential
    case authentication,permission,quota,rateLimited(Date?),unsupportedCatalog,http(Int)
    case network,timeout,tls,cancelled,tooLarge,invalidResponse
}
public struct AgentModelCatalog:Equatable {
    public let models:[AgentConnectionProfile.Model],limited:Bool,usedCredential:Bool
}
/// Ephemeral HTTP metadata request. No CLI login files, conversation turns or
/// launch flags are read/generated; resolved headers are never encoded/logged.
public struct AgentConnectionRequest:CustomDebugStringConvertible {
    fileprivate let request:URLRequest,tool:CollaborationGraph.Tool,usedCredential:Bool
    public var debugDescription:String { "AgentConnectionRequest(metadata only, credentials redacted)" }
    public static func prepare(tool:CollaborationGraph.Tool,configuration:AgentLaunchConfiguration,
                               inherited:[String:String],profile:[AgentLaunchConfiguration.Variable]? = nil,
                               secret:(String)throws->String) throws -> Self {
        guard tool.capabilities(remote:false).connectionProbe else { throw AgentConnectionFailure.unsupportedTool }
        guard configuration.hostID==nil else { throw AgentConnectionFailure.remoteRequiresSSH }
        guard configuration.profileID==nil || profile != nil else { throw AgentLaunchError.missingProfile }
        let env=try configuration.environment(inherited:inherited,profile:profile ?? [],secret:secret)
        let base:String,key:String?,header:String,prefix:String
        switch tool {
        case .codex:base=env["OPENAI_BASE_URL"] ?? "https://api.openai.com/v1";key=env["OPENAI_API_KEY"];header="Authorization";prefix="Bearer "
        case .claude:
            base=env["ANTHROPIC_BASE_URL"] ?? "https://api.anthropic.com"
            if let token=env["ANTHROPIC_AUTH_TOKEN"],!token.isEmpty { key=token;header="Authorization";prefix="Bearer " }
            else { key=env["ANTHROPIC_API_KEY"];header="x-api-key";prefix="" }
        case .gemini:base=env["GOOGLE_GEMINI_BASE_URL"] ?? "https://generativelanguage.googleapis.com";key=env["GEMINI_API_KEY"].flatMap { $0.isEmpty ? nil : $0 } ?? env["GOOGLE_API_KEY"];header="x-goog-api-key";prefix=""
        default:throw AgentConnectionFailure.unsupportedTool
        }
        guard base.utf8.count<=4096,var url=URLComponents(string:base),let host=url.host,!host.isEmpty,
              url.user==nil,url.password==nil,url.query==nil,url.fragment==nil else { throw AgentConnectionFailure.invalidEndpoint }
        let loopback=["localhost","127.0.0.1","::1","[::1]"].contains(host.lowercased())
        let scheme=url.scheme?.lowercased()
        guard scheme=="https" || (scheme=="http" && loopback) else { throw AgentConnectionFailure.invalidEndpoint };url.scheme=scheme
        let credential=key.flatMap { $0.isEmpty ? nil : $0 }
        guard credential != nil || loopback else { throw AgentConnectionFailure.missingCredential }
        if let credential {
            guard credential.utf8.count<=16384,!credential.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) }) else { throw AgentConnectionFailure.invalidCredential }
        }
        var path=url.path;while path.hasSuffix("/") { path.removeLast() }
        if tool == .claude,!path.hasSuffix("/v1") { path += "/v1" }
        if tool == .gemini,!path.hasSuffix("/v1beta"),!path.hasSuffix("/v1") { path += "/v1beta" }
        url.path=path+"/models"
        guard let endpoint=url.url else { throw AgentConnectionFailure.invalidEndpoint }
        var request=URLRequest(url:endpoint,cachePolicy:.reloadIgnoringLocalCacheData);request.httpMethod="GET"
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        if let credential { request.setValue(prefix+credential,forHTTPHeaderField:header) }
        if tool == .claude { request.setValue("2023-06-01",forHTTPHeaderField:"anthropic-version") }
        return Self(request:request,tool:tool,usedCredential:credential != nil)
    }
}

/// State and URLSession delegates are confined to one serial queue. Completion
/// is delivered once on the main queue, including cancellation/response races.
public final class AgentConnectionProbe:NSObject,URLSessionDataDelegate,@unchecked Sendable {
    public static let maximumBytes=256*1024
    private let plan:AgentConnectionRequest,work=DispatchQueue(label:"harbor.agent-connection-probe")
    private var session:URLSession?,task:URLSessionDataTask?,response:HTTPURLResponse?,bytes=Data()
    private var completion:((Result<AgentModelCatalog,AgentConnectionFailure>)->Void)?
    private init(plan:AgentConnectionRequest,completion:@escaping (Result<AgentModelCatalog,AgentConnectionFailure>)->Void) {
        self.plan=plan;self.completion=completion;super.init()
    }
    public static func start(_ request:AgentConnectionRequest,timeout:TimeInterval=8,
                             completion:@escaping (Result<AgentModelCatalog,AgentConnectionFailure>)->Void) -> AgentConnectionProbe {
        let probe=Self(plan:request,completion:completion)
        probe.work.async { probe.begin(timeout:max(0.1,min(60,timeout.isFinite ? timeout : 8))) };return probe
    }
    private func begin(timeout:TimeInterval) {
        guard completion != nil else { return }
        let config=URLSessionConfiguration.ephemeral;config.urlCache=nil;config.httpCookieStorage=nil;config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false;config.timeoutIntervalForRequest=timeout;config.timeoutIntervalForResource=timeout
        let delegates=OperationQueue();delegates.maxConcurrentOperationCount=1;delegates.underlyingQueue=work
        let session=URLSession(configuration:config,delegate:self,delegateQueue:delegates);self.session=session
        var request=plan.request;request.timeoutInterval=timeout
        task=session.dataTask(with:request);task?.resume()
    }
    public func cancel() { work.async { self.finish(.failure(.cancelled)) } }
    private func finish(_ result:Result<AgentModelCatalog,AgentConnectionFailure>) {
        guard let completion else { return };self.completion=nil
        task?.cancel();task=nil;session?.invalidateAndCancel();session=nil
        bytes.resetBytes(in:0..<bytes.count);bytes.removeAll(keepingCapacity:false)
        DispatchQueue.main.async { completion(result) }
    }
    public func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                           newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        // Even same-host redirects can cross an account/provider path. A new
        // endpoint must be chosen explicitly, never inherit secret headers.
        completionHandler(nil)
    }
    public func urlSession(_ session:URLSession,didReceive challenge:URLAuthenticationChallenge,
                           completionHandler:@escaping (URLSession.AuthChallengeDisposition,URLCredential?)->Void) {
        if challenge.protectionSpace.authenticationMethod==NSURLAuthenticationMethodServerTrust { completionHandler(.performDefaultHandling,nil) }
        else { completionHandler(.cancelAuthenticationChallenge,nil) }
    }
    public func urlSession(_ session:URLSession,task:URLSessionTask,didReceive challenge:URLAuthenticationChallenge,
                           completionHandler:@escaping (URLSession.AuthChallengeDisposition,URLCredential?)->Void) {
        // HTTP authentication is a task challenge, unlike connection trust.
        // Never retry using URLSession's implicit credential negotiation.
        if challenge.protectionSpace.authenticationMethod==NSURLAuthenticationMethodServerTrust { completionHandler(.performDefaultHandling,nil) }
        else { completionHandler(.cancelAuthenticationChallenge,nil);finish(.failure(.authentication)) }
    }
    public func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive response:URLResponse,
                           completionHandler:@escaping (URLSession.ResponseDisposition)->Void) {
        guard completion != nil,let http=response as? HTTPURLResponse else { completionHandler(.cancel);finish(.failure(.invalidResponse));return }
        guard response.expectedContentLength<=Self.maximumBytes else { completionHandler(.cancel);finish(.failure(.tooLarge));return }
        self.response=http;completionHandler(.allow)
    }
    public func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive data:Data) {
        guard completion != nil else { return }
        guard data.count<=Self.maximumBytes-bytes.count else { finish(.failure(.tooLarge));return };bytes.append(data)
    }
    public func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
        guard completion != nil else { return }
        if let error=error as? URLError {
            let result:AgentConnectionFailure
            switch error.code {
            case .userAuthenticationRequired,.userCancelledAuthentication:result = .authentication
            case .cancelled:result = .cancelled
            case .timedOut:result = .timeout
            case .secureConnectionFailed,.serverCertificateHasBadDate,.serverCertificateUntrusted,.serverCertificateHasUnknownRoot,.serverCertificateNotYetValid,.clientCertificateRejected,.clientCertificateRequired:result = .tls
            default:result = .network
            }
            finish(.failure(result));return
        }
        guard error==nil,let response else { finish(.failure(.network));return }
        let object=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any]
        let status=response.statusCode
        if !(200...299).contains(status) {
            let failure:AgentConnectionFailure,detail=object?["error"] as? [String:Any]
            let code=(detail?["code"] as? String) ?? (detail?["type"] as? String) ?? ""
            if status==402 || ["insufficient_quota","billing_hard_limit_reached","credit_balance_too_low"].contains(code) { failure = .quota }
            else { switch status {
            case 401:failure = .authentication
            case 403:failure = .permission
            case 404,405:failure = .unsupportedCatalog
            case 429:failure = .rateLimited(Self.retryDate(response.value(forHTTPHeaderField:"Retry-After")))
            default:failure = .http(status)
            } }
            finish(.failure(failure));return
        }
        let array=object?[plan.tool == .gemini ? "models" : "data"] as? [[String:Any]]
        guard let object,let array,array.count<=4096 else { finish(.failure(.invalidResponse));return }
        var models:[AgentConnectionProfile.Model]=[],seen=Set<String>()
        for entry in array {
            guard var id=entry[plan.tool == .gemini ? "name" : "id"] as? String,!id.isEmpty,id.utf8.count<=512,
                  !id.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) }) else { finish(.failure(.invalidResponse));return }
            if plan.tool == .gemini,id.hasPrefix("models/") { id.removeFirst(7) }
            guard !id.isEmpty else { finish(.failure(.invalidResponse));return }
            let display=(entry["display_name"] as? String) ?? (entry["displayName"] as? String) ?? id
            guard !display.isEmpty,display.utf8.count<=512,!display.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) }) else { finish(.failure(.invalidResponse));return }
            if seen.insert(id).inserted,models.count<128 { models.append(.init(id:id,name:display)) }
        }
        finish(.success(.init(models:models,limited:seen.count>128 || object["has_more"] as? Bool==true || object["nextPageToken"] != nil,usedCredential:plan.usedCredential)))
    }
    private static func retryDate(_ raw:String?) -> Date? {
        guard let raw else { return nil }
        if let seconds=Double(raw),seconds.isFinite,(0...31_536_000).contains(seconds) { return Date(timeIntervalSinceNow:seconds) }
        let format=DateFormatter();format.locale=Locale(identifier:"en_US_POSIX");format.timeZone=TimeZone(secondsFromGMT:0);format.dateFormat="EEE, dd MMM yyyy HH:mm:ss z"
        return format.date(from:raw)
    }
}
