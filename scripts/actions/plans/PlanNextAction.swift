import Foundation

enum PlanNextAction: ClipDumpAction {
    static let kind = "goal-next"
    static let aliases = ["goal-whats-next", "plan-next", "plan-whats-next"]
    static let group = "goals"
    static let isReadAction = true
    static let usage = "@@goal-next[: Title] [| count]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let raw = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let titleQuery: String
        let count: Int
        if parts.count >= 2 {
            titleQuery = parts[0]
            count = Int(parts[1]) ?? 5
        } else if let n = Int(parts.first ?? "") {
            titleQuery = ""
            count = n
        } else {
            titleQuery = parts.first ?? ""
            count = 5
        }

        let res = PlanStore.shared.nextTasksPayload(projectPath: ctx.root.path, titleQuery: titleQuery, count: count)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: titleQuery.isEmpty ? ctx.kind : titleQuery, detail: res.error)
        }
        logActionOk(badge: "PLAN", target: res.title, detail: "next steps copied")
        return FrameOutcome(
            ok: true,
            badge: "PLAN",
            target: res.title,
            detail: "copied to clipboard",
            clipboardOutput: res.payload,
            changes: [ActionChangeItem(label: "Next Steps", before: "", after: clipSnippet(res.payload))]
        )
    }
}
