import Foundation

enum PlanSyncAction: ClipDumpAction {
    static let kind = "plan-sync"
    static let aliases = ["plan-refresh", "plan-sync-reminders", "goal-sync", "goal-refresh", "goal-sync-reminders"]
    static let group = "plans"
    static let isReadAction = true
    static let usage = "@@plan-sync[: Title] [#cal]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let query = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.planSync(projectPath: ctx.root.path, titleQuery: query, tag: ctx.tag, dryRun: ctx.dryRun)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "PLAN", target: res.summary, detail: "synced")
        return FrameOutcome(ok: true, badge: "PLAN", target: res.summary, detail: "synced", clipboardOutput: res.payload)
    }
}
