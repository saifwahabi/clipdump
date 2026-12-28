import Foundation

func saveUndoSnapshot(for fileURL: URL) -> String {
    guard FileManager.default.fileExists(atPath: fileURL.path),
          let data = try? Data(contentsOf: fileURL) else { return "" }
    let dir = appSupportDirectory().appendingPathComponent("undo", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let id = "\(UUID().uuidString)-\(String(sha256Hex(fileURL.path).prefix(8)))"
    let snapURL = dir.appendingPathComponent(id)
    try? data.write(to: snapURL, options: .atomic)
    return id
}

func revertActivityAction(event: RouterEvent, action: RouterEventAction) -> (ok: Bool, message: String) {
    let root = URL(fileURLWithPath: event.projectPath).standardizedFileURL
    switch action.badge {
    case "UPDATE", "DOCS", "GOAL", "PLAN":
        guard !action.backupId.isEmpty else {
            return (false, L10n.t("No snapshot saved for this edit", "Aucun instantané enregistré pour cette modification"))
        }
        let snapURL = appSupportDirectory().appendingPathComponent("undo", isDirectory: true).appendingPathComponent(action.backupId)
        guard let data = try? Data(contentsOf: snapURL),
              let (target, _) = resolveProjectFile(root: root, rawPath: action.target) else {
            return (false, L10n.t("Snapshot missing from disk", "Instantané introuvable sur le disque"))
        }
        do {
            try data.write(to: target, options: .atomic)
            return (true, L10n.t("Restored \(action.target)", "Restauré : \(action.target)"))
        } catch {
            return (false, error.localizedDescription)
        }

    case "NEW":
        guard let (target, _) = resolveProjectFile(root: root, rawPath: action.target),
              FileManager.default.fileExists(atPath: target.path) else {
            return (false, L10n.t("File already removed", "Le fichier n'existe plus"))
        }
        do {
            try FileManager.default.trashItem(at: target, resultingItemURL: nil)
            return (true, L10n.t("Moved new file \(action.target) to Trash", "Nouveau fichier \(action.target) mis à la corbeille"))
        } catch {
            return (false, error.localizedDescription)
        }

    case "DELETE":
        guard !action.backupId.isEmpty else {
            return (false, L10n.t("No snapshot saved for deleted file", "Aucun instantané pour le fichier supprimé"))
        }
        let snapURL = appSupportDirectory().appendingPathComponent("undo", isDirectory: true).appendingPathComponent(action.backupId)
        guard let data = try? Data(contentsOf: snapURL),
              let (target, _) = resolveProjectFile(root: root, rawPath: action.target) else {
            return (false, L10n.t("Snapshot missing from disk", "Instantané introuvable sur le disque"))
        }
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: .atomic)
            return (true, L10n.t("Restored deleted file \(action.target)", "Fichier supprimé restauré : \(action.target)"))
        } catch {
            return (false, error.localizedDescription)
        }

    case "MOVE":
        let parts = action.target.components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2,
              let (curURL, _) = resolveProjectFile(root: root, rawPath: parts[1]),
              let (origURL, _) = resolveProjectFile(root: root, rawPath: parts[0]) else {
            return (false, L10n.t("Cannot parse move target", "Impossible d'analyser le déplacement"))
        }
        do {
            try FileManager.default.moveItem(at: curURL, to: origURL)
            return (true, L10n.t("Moved back to \(parts[0])", "Déplacé vers \(parts[0])"))
        } catch {
            return (false, error.localizedDescription)
        }

    default:
        return (false, L10n.t("Action cannot be undone", "Cette action ne peut pas être annulée"))
    }
}

func revertEventBatch(event: RouterEvent) -> (ok: Bool, message: String) {
    var restoredCount = 0
    var errors: [String] = []
    let restorable = event.actions.filter { ["NEW", "UPDATE", "DELETE", "MOVE"].contains($0.badge) }
    guard !restorable.isEmpty else {
        return (false, L10n.t("No restorable file actions in this event", "Aucun fichier modifiable à restaurer dans cet événement"))
    }

    for action in restorable.reversed() {
        let res = revertActivityAction(event: event, action: action)
        if res.ok {
            restoredCount += 1
        } else {
            errors.append("\(action.target): \(res.message)")
        }
    }
    if errors.isEmpty {
        return (true, L10n.t("Restored all \(restoredCount) file(s)", "\(restoredCount) fichier(s) restauré(s)"))
    } else {
        return (false, L10n.t("Restored \(restoredCount), errors: \(errors.joined(separator: "; "))", "\(restoredCount) restauré(s), erreurs : \(errors.joined(separator: "; "))"))
    }
}
