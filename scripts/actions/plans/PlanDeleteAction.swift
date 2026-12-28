import Foundation

enum PlanDeleteAction: ClipDumpAction {
    static let kind = "goal-delete"
    static let aliases = ["goal-rm", "goal-remove", "plan-delete", "plan-rm", "plan-remove", "plan-supprimer", "plan-effacer"]
    static let group = "goals"
    static let usage = "@@goal-delete: <Title>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        if ctx.dryRun {
            logActionOk(badge: "DELETE", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run (macOS Trash)")
            return FrameOutcome(ok: true, badge: "DELETE", target: ctx.target.isEmpty ? "Active Plan" : ctx.target, detail: "dry-run")
        }
        let res = PlanStore.shared.deletePlanByQuery(projectPath: ctx.root.path, query: ctx.target)
        if !res.ok {
            let msg = res.error ?? "plan delete failed"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        logActionOk(badge: "DELETE", target: res.rel, detail: "moved to macOS Trash")
        return FrameOutcome(
            ok: true,
            badge: "DELETE",
            target: res.rel,
            detail: "moved to macOS Trash",
            changes: [ActionChangeItem(label: "Trash Plan", before: "\(res.title) (\(res.rel))", after: "")]
        )
    }
}
