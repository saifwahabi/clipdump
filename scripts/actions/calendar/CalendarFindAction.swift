import Foundation

enum CalendarFindAction: ClipDumpAction {
    static let kind = "calendar-find"
    static let aliases = ["cal-find", "cal-search", "calendar-search", "calendrier-chercher"]
    static let group = "calendar"
    static let isReadAction = true
    static let usage = "@@calendar-find: <q> [| range]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarFind(spec: spec)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: "copied", clipboardOutput: res.payload)
    }
}
