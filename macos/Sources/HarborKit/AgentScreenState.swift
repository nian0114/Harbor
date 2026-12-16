import Foundation

/// Advisory only. Never persist the screen or convert a hint into input authority.
public enum AgentScreenState:Equatable {
    case disconnected, paused, unknown, working, permission, prompt, limited, contextFull, completed

    public static func detect(_ text:String) -> Self {
        let rows=text.suffix(8192).split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        }.filter { !$0.isEmpty }.suffix(12)
        for row in rows.reversed() {
            if ["❯","›",">","type your message"].contains(row) { return .prompt }
            if ["allow this", "do you want to proceed", "would you like to run", "permission required",
                "approve this", "是否允许", "是否执行", "需要权限"].contains(where:row.hasPrefix)
                || row.hasSuffix("[y/n]") || row.hasSuffix("(y/n)") || row.contains("yes, allow once") {
                return .permission
            }
            if ["rate limit exceeded","you've hit your limit","429 too many requests","error: 429",
                "http 429","请求过于频繁","已达到速率限制"].contains(where:row.hasPrefix) { return .limited }
            if ["context window exceeded","context length exceeded","context limit reached","上下文已满"].contains(where:row.hasPrefix) { return .contextFull }
            if row.contains("esc to interrupt") || row.contains("esc to cancel") ||
                ["thinking…","working…","running…","正在思考","正在执行"].contains(where:row.hasPrefix) { return .working }
            if ["task completed","task complete","任务已完成"].contains(row) { return .completed }
        }
        return .unknown
    }
}

extension CollaborationGraph {
    public func manualPrompt(workID:UUID,memberID:UUID) -> String? {
        guard let work=works.first(where:{ $0.id == workID }),
              let assignment=work.assignments.first(where:{ $0.memberID == memberID }),
              members.contains(where:{ $0.id == memberID }) else { return nil }
        return [goal,work.name,work.goal,assignment.prompt,work.deliverable,work.acceptance]
            .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator:"\n\n")
    }
}
