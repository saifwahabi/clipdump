```
import Foundation

enum CalendarPlaceAction: ClipDumpAction {
    static let kind = "calendar-place"
    static let aliases = ["cal-place", "calendar-fit", "cal-fit", "calendrier-placer"]
    static let group = "calendar"
    static let permission: AIPermissionCategory? = .calendarWrite
    static let usage = "@@calendar-place: <Title> | <dur> [| <range>] [| <HH:mm-HH:mm>]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarPlace(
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
        logActionOk(badge: "CAL", target: res.detail, detail: "placed")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "placed")
    }
}
```
