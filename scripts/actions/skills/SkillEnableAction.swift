import Foundation

enum SkillEnableAction: ClipDumpAction {
    static let kind = "skill-enable"
    static let aliases = ["skill-activate", "skill-activer", "competence-activer"]
    static let group = "skills"
    static let usage = "@@skill-enable: <target>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        return toggleSkillAction(ctx, enable: true)
    }
}

func toggleSkillAction(_ ctx: FrameContext, enable: Bool) -> FrameOutcome {
    SkillStore.shared.reload(notify: false)
    var q = ctx.target.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
    if q.hasPrefix("skills/") { q = String(q.dropFirst(7)) }
    let folderClean = q.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let badge = enable ? "SKILL+" : "SKILL-"

    if SkillStore.shared.folders.contains(where: { $0.lowercased() == folderClean.lowercased() }) || q.hasSuffix("/") {
        let folderMatches = SkillStore.shared.skills.filter { $0.folder.lowercased() == folderClean.lowercased() }
        if !ctx.dryRun {
            SkillStore.shared.setFolderActive(folderClean, enable)
        }
        let detail = "\(folderMatches.count) skill(s) \(enable ? "enabled" : "disabled")"
        logActionOk(badge: badge, target: "\(folderClean)/", detail: detail)
        return FrameOutcome(
            ok: true,
            badge: badge,
            target: "\(folderClean)/",
            detail: detail,
            changes: [ActionChangeItem(label: enable ? "Enabled Folder" : "Disabled Folder", before: "", after: folderMatches.map { $0.relPath }.joined(separator: "\n"))]
        )
    }

    let matched = SkillStore.shared.matchingSkills(for: q)
    guard !matched.isEmpty else {
        let msg = "no skill or folder matched '\(ctx.target)'"
        logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
        return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
    }
    if !ctx.dryRun {
        for s in matched {
            SkillStore.shared.setActive(s.relPath, enable)
        }
    }
    let targetLabel = matched.count == 1 ? matched[0].relPath : "\(matched.count) skills"
    let detail = enable ? "activated" : "deactivated"
    logActionOk(badge: badge, target: targetLabel, detail: detail)
    return FrameOutcome(
        ok: true,
        badge: badge,
        target: targetLabel,
        detail: detail,
        changes: [ActionChangeItem(label: detail, before: "", after: matched.map { $0.relPath }.joined(separator: "\n"))]
    )
}
