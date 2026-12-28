import Foundation

enum PlanTimeReportAction: ClipDumpAction {
    static let kind = "plan-time-report"
    static let aliases = ["goal-time-report", "plan-time", "goal-time"]
    static let group = "plans"
    static let isReadAction = true
    static let usage = "@@plan-time-report[: Title]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let query = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = PlanStore.shared.timeReportPayload(projectPath: ctx.root.path, titleQuery: query)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: query.isEmpty ? ctx.kind : query, detail: res.error)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: "time report copied")
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: res.title,
            detail: "copied to clipboard",
            clipboardOutput: res.payload,
            changes: [ActionChangeItem(label: "Time Report", before: "", after: clipSnippet(res.payload))]
        )
    }
}
