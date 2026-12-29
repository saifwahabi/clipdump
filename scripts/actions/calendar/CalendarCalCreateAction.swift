import Foundation

enum CalendarCalCreateAction: ClipDumpAction {
    static let kind = "calendar-cal-create"
    static let aliases = ["cal-new", "calendar-new", "calendrier-creer"]
    static let group = "calendar"
    static let permission: AIPermissionCategory? = .calendarWrite
    static let usage = "@@calendar-cal-create: <Name> [| <color>] [| <source>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarCreateCalendar(
            spec: spec,
            body: ctx.body,
            dryRun: ctx.dryRun,
            allowInteractive: env.allowInteractivePrompt,
            batch: env.batch
        )
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.detail, detail: "calendar created")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "calendar created")
    }
}
