import Foundation

enum CalendarMoveAction: ClipDumpAction {
    static let kind = "calendar-move"
    static let aliases = ["cal-move", "cal-reschedule", "calendar-reschedule", "calendrier-deplacer"]
    static let group = "calendar"
    static let permission: AIPermissionCategory? = .calendarWrite
    static let usage = "@@calendar-move: <q|id:hex> | <new_start> [| dur] [| this|future]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarMove(spec: spec, tag: ctx.tag, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.detail, detail: "moved")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "moved")
    }
}
