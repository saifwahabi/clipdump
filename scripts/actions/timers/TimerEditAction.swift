import Foundation

enum TimerEditAction: ClipDumpAction {
    static let kind = "timer-edit"
    static let aliases = ["timer-add-time", "minuteur-modifier"]
    static let group = "timers"
    static let usage = "@@timer-edit: <q> | <+5m|-2m|dur> [| new_label]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = TimerManager.shared.edit(spec: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "TIMER", target: res.detail, detail: "updated")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.detail, detail: "updated")
    }
}
