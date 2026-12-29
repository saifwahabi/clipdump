import Foundation

enum CalendarAddAction: ClipDumpAction {
    static let kind = "calendar-add"
    static let aliases = ["cal-add", "calendar-create", "cal-create", "calendrier-ajouter"]
    static let group = "calendar"
    static let permission: AIPermissionCategory? = .calendarWrite
    static let usage = "@@calendar-add: <Title> | <YYYY-MM-DD HH:mm> [| min] [| cal] [| loc]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarAdd(spec: spec, notes: ctx.body, tag: ctx.tag, dryRun: ctx.dryRun, allowInteractive: env.allowInteractivePrompt, batch: env.batch)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.detail, detail: "added")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "added")
    }
}
