import Foundation

enum PlanMoveAction: ClipDumpAction {
    static let kind = "plan-move"
    static let aliases = ["plan-mv", "plan-rename", "plan-deplacer", "plan-renommer", "goal-move", "goal-mv", "goal-rename"]
    static let group = "plans"
    static let usage = "@@plan-move: <old> -> <new>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        var rawOld = ""
        var rawNew = ""
        if ctx.target.contains("->") {
            let parts = ctx.target.components(separatedBy: "->")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else if ctx.target.contains(" to ") {
            let parts = ctx.target.components(separatedBy: " to ")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else if ctx.target.contains(" vers ") {
            let parts = ctx.target.components(separatedBy: " vers ")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else {
            let msg = "plan-move requires '<old> -> <new>'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "MOVE", target: "\(rawOld) -> \(rawNew)", detail: "dry-run")
            return FrameOutcome(ok: true, badge: "MOVE", target: "\(rawOld) -> \(rawNew)", detail: "dry-run")
        }
        let res = PlanStore.shared.movePlan(projectPath: ctx.root.path, oldQuery: rawOld, newRaw: rawNew)
        if !res.ok {
            let msg = res.error ?? "plan move failed"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "\(rawOld) -> \(rawNew)", detail: msg)
        }
        logActionOk(badge: "MOVE", target: "\(res.oldRel) -> \(res.newRel)", detail: "plan moved")
        return FrameOutcome(
            ok: true,
            badge: "MOVE",
            target: "\(res.oldRel) -> \(res.newRel)",
            detail: "plan moved",
            changes: [ActionChangeItem(label: "Move Plan", before: res.oldRel, after: res.newRel)]
        )
    }
}
