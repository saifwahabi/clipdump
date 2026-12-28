import Foundation

enum PlanGroupAction: ClipDumpAction {
    static let kind = "plan-group"
    static let aliases = ["plan-section", "plan-groupe", "goal-group", "goal-section", "goal-groupe"]
    static let group = "plans"
    static let usage = "@@plan-group: [Title] | <Group Name>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let raw = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let title = parts.count >= 2 ? parts[0] : ""
        let groupName = parts.count >= 2 ? parts[1] : (parts.first ?? "")
        guard !groupName.isEmpty else {
            let msg = "plan-group requires `[<Title>] | <Group Name>` with task lines below"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if ctx.dryRun {
            logActionOk(badge: "PLAN", target: title.isEmpty ? "Active Plan" : title, detail: "dry-run group \(groupName)")
            return FrameOutcome(ok: true, badge: "PLAN", target: title.isEmpty ? "Active Plan" : title, detail: "dry-run")
        }
        let res = PlanStore.shared.addTaskGroup(projectPath: ctx.root.path, titleQuery: title, groupName: groupName, body: ctx.body, byAI: actor)
        if !res.ok {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.detail)
            return FrameOutcome(ok: false, badge: "ERROR", target: res.title, detail: res.detail)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: res.detail)
        return FrameOutcome(ok: true, badge: "PLAN", target: res.title, detail: res.detail, changes: res.changes)
    }
}
