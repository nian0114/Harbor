import HarborKit

extension CollaborationEngine.Phase {
    var localizedTitle:String { switch self {
    case .waiting:return L("等待调度");case .running:return L("已分配");case .blocked:return L("检查受阻")
    case .adjudication:return L("待裁决");case .human:return L("等待人工判定");case .passed:return L("已通过")
    } }
}
extension CollaborationEngine.HumanReason {
    var localizedTitle:String { switch self {
    case .missingMembers:return L("未配置执行成员");case .missingTarget:return L("未指定返工目标");case .missingJudges:return L("未配置按需裁决成员")
    case .tie:return L("裁决票数相同");case .disagreement:return L("一致规则下仍存在分歧");case .roundLimit:return L("讨论轮数已达上限")
    case .allFailed:return L("全部候选成员已达到失败上限");case .exhaustedParticipant:return L("检查或讨论成员已达到失败上限")
    case .policy:return L("等待人工按规则判定");case .blocker:return L("存在需要人工处理的阻塞证据");case .changedConfiguration:return L("工作配置已变化")
    } }
}
extension BoardWorkAction.Kind {
    var localizedTitle:String { switch self { case .approve:return L("人工通过");case .repair:return L("人工退回");case .invite:return L("人工邀请") } }
}

extension CollaborationGraph.Scenario {
    var localizedTitle:String { switch self { case .discussion:return L("方案研讨"); case .parallel:return L("并行交付"); case .development:return L("完整研发流程"); case .custom:return L("自定义编排") } }
}
extension CollaborationGraph.WorkKind {
    var localizedTitle:String { switch self { case .execution:return L("执行任务"); case .discussion:return L("共同讨论"); case .review:return L("交叉检查"); case .audit:return L("审计验收") } }
}
extension CollaborationGraph.Policy {
    var localizedTitle:String { switch self { case .majority:return L("多数票通过"); case .unanimous:return L("一致通过"); case .human:return L("人工判定") } }
}
extension CollaborationGraph.Role {
    var defaultGoal:String {
        switch self {
        case .requirements:return L("澄清目标、范围与验收条件。")
        case .prd:return L("形成可执行的 PRD，并记录关键分歧。")
        case .leader:return L("组织有限轮讨论并记录共识与分歧。")
        case .planning:return L("拆分研发工作，明确接口与依赖。")
        case .frontend:return L("完成页面交互并提供验证结果。")
        case .backend:return L("完成服务接口与业务规则并验证。")
        case .engine:return L("交付可复用引擎及兼容性说明。")
        case .integration:return L("验证端到端链路并定位接口问题。")
        case .testing:return L("独立验证需求，提交检查结论与证据。")
        case .adjudication:return L("比较检查分歧与证据并给出裁决。")
        case .audit:return L("核对实现是否符合用户原始要求与 PRD。")
        case .discussion:return L("讨论可执行方案，保留共识与分歧。")
        }
    }
    var localizedTitle:String {
        switch self {
        case .requirements:return L("需求澄清"); case .prd:return L("PRD 设计"); case .leader:return L("圆桌主持")
        case .planning:return L("研发拆分"); case .frontend:return L("前端开发"); case .backend:return L("后端开发")
        case .engine:return L("核心引擎"); case .integration:return L("联调"); case .testing:return L("交叉测试")
        case .adjudication:return L("测试裁决"); case .audit:return L("需求审计"); case .discussion:return L("圆桌讨论")
        }
    }
    var defaultPrompt:String {
        switch self {
        case .requirements:return L("梳理用户目标、范围、约束和验收条件。区分已确认事实与假设，对关键缺口提出问题，输出需求说明。")
        case .prd:return L("独立提出用户流程、功能规则、边界与验收用例。比较其他方案并记录分歧，输出可执行 PRD。")
        case .leader:return L("组织有限轮讨论，汇总共识、分歧及证据。按节点所选策略提交结论，不替其他成员投票。")
        case .planning:return L("将 PRD 拆成可交付工作，明确接口、依赖、职责与验收标准，标出可并行项和联调条件。")
        case .frontend:return L("按 PRD 与接口约定实现交互、状态和异常处理，给出验证结果，及时报告接口依赖与阻塞。")
        case .backend:return L("实现接口与业务规则，明确数据契约、错误处理和兼容性，提供验证结果与联调说明。")
        case .engine:return L("设计可复用边界与公开接口，隔离项目特有逻辑，交付版本、兼容说明及独立验证结果。")
        case .integration:return L("对照接口契约验证端到端链路，将问题定位到具体工作，汇总复现条件和修复验证结果。")
        case .testing:return L("独立依据需求和 PRD 验证，提交通过或不通过、复现步骤与证据。先独立检查，再比较其他成员的结论。")
        case .adjudication:return L("比较全部检查记录与证据，协助排查阻塞并给出裁决理由。不替代检查成员，不把尚未提交当作通过，不擅自放行全部不通过的检查。")
        case .audit:return L("对照用户原始要求与 PRD 检查偏差，引用具体依据并建议退回目标，不以实现完成替代需求符合性。")
        case .discussion:return L("独立提出可执行方案，说明依据与权衡，回应其他成员的分歧，按所选投票规则提交意见。")
        }
    }
}
