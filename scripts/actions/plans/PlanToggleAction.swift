import Foundation

enum PlanToggleAction: ClipDumpAction {
    static let kind = "goal-toggle"
    static let aliases = ["goal-flip", "plan-toggle", "plan-flip"]
    static let group = "goals"
    static let usage = "@@goal-toggle: [Title] | <1,1.1..1.4|group:Name|query>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let raw = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let title = parts.count >= 2 ? parts[0] : ""
        let refs = parts.count >= 2 ? parts[1] : (parts.first ?? "")
        guard !refs.isEmpty else {
            let msg = "plan-toggle requires `[<Title>] | <1,1.1..1.4|group:Name|query>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let actor = env.aiActor.isEmpty ? ctx.source : env.aiActor
        if ctx.dryRun {
            logActionOk(badge: "PLAN", target: title.isEmpty ? "Active Goal" : title, detail: "dry-run toggle \(refs)")
            return FrameOutcome(ok: true, badge: "PLAN", target: title.isEmpty ? "Active Goal" : title, detail: "dry-run")
        }
        let res = PlanStore.shared.toggleTasksState(projectPath: ctx.root.path, titleQuery: title, rawRefs: refs, byAI: actor)
        if !res.ok {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.detail)
            return FrameOutcome(ok: false, badge: "ERROR", target: res.title, detail: res.detail)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: res.detail)
        return FrameOutcome(ok: true, badge: "PLAN", target: res.title, detail: res.detail, changes: res.changes)
    }
}
