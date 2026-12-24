import Foundation

enum GitAction: ClipDumpAction {
    static let kind = "git"
    static let aliases: [String] = []
    static let group = "shell"
    static let usage = "@@git: <status|diff|log|branch|add|commit|checkpoint>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        guard FileManager.default.fileExists(atPath: ctx.root.appendingPathComponent(".git").path) else {
            let msg = "not a git repository: \(ctx.root.path)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.rawRest, detail: msg)
        }
        let raw = ctx.rawRest.trimmingCharacters(in: CharacterSet.whitespaces)

        if raw.lowercased().hasPrefix("checkpoint") {
            let msg = raw.replacingOccurrences(of: #"(?i)^checkpoint\s*"#, with: "", options: NSString.CompareOptions.regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            let commitMsg = msg.isEmpty ? "chore(router): checkpoint [\(ctx.stamp)]" : msg

            if ctx.dryRun {
                logActionOk(badge: "GIT", target: "git add -A && git commit -m \(commitMsg)", detail: "dry-run")
                return FrameOutcome(ok: true, badge: "GIT", target: "checkpoint '\(commitMsg)'", detail: "dry-run")
            }

            let (addCode, _, addErr) = runGit(root: ctx.root, args: ["add", "-A"])
            if addCode != 0 {
                let errMsg = "git add -A failed: \(addErr)"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: errMsg)
                return FrameOutcome(ok: false, badge: "ERROR", target: "checkpoint", detail: errMsg)
            }

            let (_, statusOut, _) = runGit(root: ctx.root, args: ["status", "--porcelain"])
            if statusOut.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).isEmpty {
                logActionOk(badge: "GIT", target: "checkpoint", detail: "clean working tree · nothing to commit")
                return FrameOutcome(ok: true, badge: "GIT", target: "checkpoint", detail: "clean working tree")
            }

            let (cCode, cOut, cErr) = runGit(root: ctx.root, args: ["commit", "-m", commitMsg])
            if cCode != 0 {
                let errMsg = "git commit failed: \(cErr.isEmpty ? cOut : cErr)"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: errMsg)
                return FrameOutcome(ok: false, badge: "ERROR", target: "checkpoint", detail: errMsg)
            }
            logActionOk(badge: "GIT", target: "checkpoint '\(commitMsg)'", detail: "committed")
            return FrameOutcome(ok: true, badge: "GIT", target: "checkpoint '\(commitMsg)'", detail: "committed")
        }

        var parsedArgs = parseShellArgs(raw)
        if let first = parsedArgs.first?.lowercased() {
            switch first {
            case "statut": parsedArgs[0] = "status"
            case "journal": parsedArgs[0] = "log"
            case "ajouter": parsedArgs[0] = "add"
            case "branche": parsedArgs[0] = "branch"
            case "sauvegarde": parsedArgs[0] = "checkpoint"
            default: break
            }
        }
        let args = parsedArgs.isEmpty ? ["status", "--short"] : parsedArgs
        guard let sub = args.first?.lowercased(), allowedGitSubcommands.contains(sub) else {
            let msg = "disallowed git subcommand '\(args.first ?? "")'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: raw, detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "GIT", target: "git " + args.joined(separator: " "), detail: "dry-run")
            return FrameOutcome(ok: true, badge: "GIT", target: "git " + args.joined(separator: " "), detail: "dry-run")
        }
        let (code, out, err) = runGit(root: ctx.root, args: args)
        if code != 0 {
            let msg = "git \(args.joined(separator: " ")) failed: \(err.isEmpty ? out : err)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "git \(sub)", detail: msg)
        }
        let summary = out.components(separatedBy: "\n").first?.trimmingCharacters(in: CharacterSet.whitespaces) ?? "ok"
        logActionOk(badge: "GIT", target: "git " + args.joined(separator: " "), detail: summary)
        return FrameOutcome(ok: true, badge: "GIT", target: "git " + args.joined(separator: " "), detail: summary.isEmpty ? "ok" : summary)
    }
}
