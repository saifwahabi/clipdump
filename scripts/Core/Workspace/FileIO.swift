import Foundation

func resolveProjectFile(root: URL, rawPath: String) -> (resolved: URL, rel: String)? {
    if rawPath.isEmpty || rawPath.contains("\t") || rawPath.contains("\n") { return nil }
    var clean = rawPath.trimmingCharacters(in: CharacterSet.whitespaces)
    if clean.hasPrefix("./") { clean = String(clean.dropFirst(2)) }
    let parts = clean.components(separatedBy: "/")
    if clean.hasPrefix("/") || parts.contains("..") { return nil }
    if parts.contains(where: { excludedParts.contains($0) }) { return nil }
    if let name = parts.last, neverOverwrite.contains(name) { return nil }

    let target = root.appendingPathComponent(clean).standardizedFileURL
    let rootStandard = root.standardizedFileURL
    if !target.path.hasPrefix(rootStandard.path) { return nil }
    return (target, clean)
}

func writeFile(target: URL, rel: String, content: String, info: String, dryRun: Bool) -> (ok: Bool, badge: String, detail: String, backupId: String, wasNew: Bool) {
    let exists = FileManager.default.fileExists(atPath: target.path)
    let action = exists ? "UPDATE" : "NEW"
    let dryTag = dryRun ? " · dry-run" : ""
    let detail = "\(content.count) chars · \(info)\(dryTag)".trimmingCharacters(in: CharacterSet(charactersIn: " ·"))

    if dryRun {
        logActionOk(badge: action, target: rel, detail: detail)
        return (true, action, detail, "", !exists)
    }

    // Shadow snapshot: backup original file bytes before overwriting
    let backupId = exists ? saveUndoSnapshot(for: target) : ""

    do {
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: target, atomically: true, encoding: .utf8)
        logActionOk(badge: action, target: rel, detail: detail)
        return (true, action, detail, backupId, !exists)
    } catch {
        let msg = "write failed (\(rel)): \(error)"
        logActionErr(index: 0, digest: "io", msg: msg)
        return (false, "ERROR", msg, "", !exists)
    }
}

func appendAuditLog(root: URL, file: String, title: String, body: String, source: String, dryRun: Bool) {
    if dryRun { return }
    let logURL = root.appendingPathComponent(".clipboard-router").appendingPathComponent(file)
    try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let now = ISO8601DateFormatter().string(from: Date())
    let record = "\n---\ntimestamp: \(now)\nsource: \(source.isEmpty ? "unknown" : source)\n\(title)\n---\n\(body)\n"
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile()
        handle.write(Data(record.utf8))
        handle.closeFile()
    } else {
        try? record.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

func buildFileTree(dir: URL, root: URL, prefix: String = "", maxDepth: Int = 6, currentDepth: Int = 1) -> String {
    if currentDepth > maxDepth { return "" }
    guard let contents = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: []) else { return "" }

    let sorted = contents.filter { url in
        let name = url.lastPathComponent
        return !prunedDirectories.contains(name) && !binaryExts.contains("." + url.pathExtension.lowercased())
    }.sorted {
        let d1 = (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let d2 = (try? $1.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if d1 != d2 { return d1 }
        return $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased()
    }

    var lines: [String] = []
    for (idx, item) in sorted.enumerated() {
        let isLast = idx == sorted.count - 1
        let pointer = isLast ? "└── " : "├── "
        let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let displayName = isDir ? item.lastPathComponent + "/" : item.lastPathComponent

        lines.append(prefix + pointer + displayName)
        if isDir {
            let subPrefix = prefix + (isLast ? "    " : "│   ")
            let sub = buildFileTree(dir: item, root: root, prefix: subPrefix, maxDepth: maxDepth, currentDepth: currentDepth + 1)
            if !sub.isEmpty { lines.append(sub) }
        }
    }
    return lines.joined(separator: "\n")
}
