```
import Foundation

enum CalendarBatchAction: ClipDumpAction {
    static let kind = "calendar-batch"
    static let aliases = ["cal-batch", "calendrier-lot"]
    static let group = "calendar"
    static let permission: AIPermissionCategory? = .calendarWrite
    static let usage = "@@calendar-batch (add/move/delete lines)"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let res = NativeLifeBridge.calendarBatch(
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
        logActionOk(badge: "CAL", target: res.summary, detail: res.copied ? "copied" : "batch")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: res.copied ? "copied" : "batch", clipboardOutput: res.payload)
    }
}
```
