```
import Foundation

enum CalendarClearAction: ClipDumpAction {
    static let kind = "calendar-clear"
    static let aliases = ["cal-clear", "cal-wipe", "calendrier-vider"]
    static let group = "calendar"
    static let permission: AIPermissionCategory? = .calendarDelete
    static let usage = "@@calendar-clear: <date|range> [| <calendar>] [#preview]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let res = NativeLifeBridge.calendarClear(
            spec: spec,
            body: ctx.body,
            tag: ctx.tag,
            dryRun: ctx.dryRun,
            allowInteractive: env.allowInteractivePrompt,
            batch: env.batch
        )
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "CAL", target: res.summary, detail: res.copied ? "copied" : "cleared")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: res.copied ? "copied" : "cleared", clipboardOutput: res.payload)
    }
}
```
