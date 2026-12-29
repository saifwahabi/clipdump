import Foundation

enum CalendarCalDeleteAction: ClipDumpAction {
    static let kind = "calendar-cal-delete"
    static let aliases = ["cal-remove", "calendrier-supprimer-cal"]
    static let group = "calendar"
    static let permission: AIPermissionCategory? = .calendarDelete
    static let usage = "@@calendar-cal-delete: <Name>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarDeleteCalendar(
            spec: spec,
            dryRun: ctx.dryRun,
            allowInteractive: env.allowInteractivePrompt,
            batch: env.batch
        )
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.detail, detail: "calendar deleted")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "calendar deleted")
    }
}
