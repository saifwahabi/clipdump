import Foundation

enum PlanCheckAction: ClipDumpAction {
    static let kind = "plan-check"
    static let aliases = ["plan-tick", "plan-done", "plan-cocher", "goal-check", "goal-tick", "goal-done", "objectif-cocher"]
    static let group = "plans"
    static let usage = "@@plan-check: [Title] | <1,1.1..1.4|1.*|group:Name|all|query> [| note] [#cascade]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let raw = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let title = parts.count >= 2 ? parts[0] : ""
        let refs = parts.count >= 2 ? parts[1] : (parts.first ?? "")
        let note: String? = parts.count >= 3 ? parts[2] : nil
        let cascade = ctx.tag.lowercased().contains("cascade") || ctx.tag.lowercased().contains("tree")
        guard !refs.isEmpty else {
            let msg = "plan-check requires `[<Title>] | <1,1.1..1.4|1.*|group:Name|all|query>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if ctx.dryRun {
            logActionOk(badge: "PLAN", target: title.isEmpty ? "Active Goal" : title, detail: "dry-run check \(refs)")
            return FrameOutcome(ok: true, badge: "PLAN", target: title.isEmpty ? "Active Goal" : title, detail: "dry-run")
        }
        let res = PlanStore.shared.setTasksState(projectPath: ctx.root.path, titleQuery: title, rawRefs: refs, done: true, cascade: cascade, note: note, byAI: actor)
        if !res.ok {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.detail)
            return FrameOutcome(ok: false, badge: "ERROR", target: res.title, detail: res.detail)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: res.detail)
        return FrameOutcome(ok: true, badge: "PLAN", target: res.title, detail: res.detail, changes: res.changes)
    }
}
