import Foundation

enum CalendarEditAction: ClipDumpAction {
    static let kind = "calendar-edit"
    static let aliases = ["cal-edit", "calendar-update", "cal-update", "calendrier-modifier"]
    static let group = "calendar"
    static let permission: AIPermissionCategory? = .calendarWrite
    static let usage = "@@calendar-edit: <q> [| scope] (key: value body)"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarEdit(spec: spec, body: ctx.body, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.detail, detail: "updated")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "updated")
    }
}
