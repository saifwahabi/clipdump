import Foundation

enum PlanUncheckAction: ClipDumpAction {
    static let kind = "plan-uncheck"
    static let aliases = ["plan-untick", "plan-todo", "plan-decocher"]
    static let group = "plans"
    static let usage = "@@plan-uncheck: [Title] | <T1,T2..T5|group:Name|all|query>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let raw = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let title = parts.count >= 2 ? parts[0] : ""
        let refs = parts.count >= 2 ? parts[1] : (parts.first ?? "")
        guard !refs.isEmpty else {
            let msg = "plan-uncheck requires `[<Title>] | <T1,T2..T5|group:Name|all|query>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if ctx.dryRun {
            logActionOk(badge: "PLAN", target: title.isEmpty ? "Active Plan" : title, detail: "dry-run uncheck \(refs)")
            return FrameOutcome(ok: true, badge: "PLAN", target: title.isEmpty ? "Active Plan" : title, detail: "dry-run")
        }
        let res = PlanStore.shared.setTasksState(projectPath: ctx.root.path, titleQuery: title, rawRefs: refs, done: false, byAI: actor)
        if !res.ok {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.detail)
            return FrameOutcome(ok: false, badge: "ERROR", target: res.title, detail: res.detail)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: res.detail)
        return FrameOutcome(ok: true, badge: "PLAN", target: res.title, detail: res.detail, changes: res.changes)
    }
}
