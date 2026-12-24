import Foundation

func runGit(root: URL, args: [String]) -> (code: Int32, out: String, err: String) {
    let p = Process()
    p.currentDirectoryURL = root
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = args
    let outPipe = Pipe()
    let errPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = errPipe

    do {
        try p.run()
        p.waitUntilExit()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let outStr = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) ?? ""
        let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) ?? ""
        return (p.terminationStatus, outStr, errStr)
    } catch {
        return (1, "", "\(error)")
    }
}

func listGitProjectFiles(root: URL) -> [String]? {
    guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) else {
        return nil
    }
    let p = Process()
    p.currentDirectoryURL = root
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = ["ls-files", "--cached", "--others", "--exclude-standard", "-z"]
    let outPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = Pipe()

    do {
        try p.run()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return data.split(separator: 0).compactMap { String(data: Data($0), encoding: .utf8) }
    } catch {
        return nil
    }
}

struct GitCommitNode {
    let hash: String
    let shortHash: String
    let parents: [String]
    let refs: [String]
    let author: String
    let relDate: String
    let subject: String
    let lane: Int
    let incomingTopLanes: [Int]
    let passingThroughLanes: [Int]
    let outgoingBottomLanes: [Int]
    let isHead: Bool
}

struct GitGraphSnapshot {
    let isGitRepo: Bool
    let currentBranch: String
    let dirtyCount: Int
    let commits: [GitCommitNode]
}

enum GitGraphService {
    static func loadSnapshot(root: URL, limit: Int = 90) -> GitGraphSnapshot {
        let gitDir = root.appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: gitDir.path) else {
            return GitGraphSnapshot(isGitRepo: false, currentBranch: "", dirtyCount: 0, commits: [])
        }

        let (_, branchOut, _) = runGit(root: root, args: ["branch", "--show-current"])
        let branch = branchOut.isEmpty ? "HEAD" : branchOut

        let (_, statusOut, _) = runGit(root: root, args: ["status", "--porcelain"])
        let dirtyLines = statusOut.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        let (code, logOut, _) = runGit(root: root, args: [
            "log", "--all", "--topo-order", "--date-order", "-n", "\(limit)",
            "--pretty=format:%H\u{001F}%P\u{001F}%D\u{001F}%an\u{001F}%ar\u{001F}%s"
        ])
        guard code == 0, !logOut.isEmpty else {
            return GitGraphSnapshot(isGitRepo: true, currentBranch: branch, dirtyCount: dirtyLines.count, commits: [])
        }

        struct RawCommit {
            let hash: String
            let parents: [String]
            let refs: [String]
            let author: String
            let relDate: String
            let subject: String
        }

        var rawCommits: [RawCommit] = []
        for line in logOut.components(separatedBy: "\n") where !line.isEmpty {
            let parts = line.components(separatedBy: "\u{001F}")
            guard parts.count >= 6 else { continue }
            let hash = parts[0]
            let parents = parts[1].split(separator: " ").map { String($0) }
            let refs = parts[2].components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            rawCommits.append(RawCommit(
                hash: hash,
                parents: parents,
                refs: refs,
                author: parts[3],
                relDate: parts[4],
                subject: parts[5]
            ))
        }

        var activeLanes: [String?] = []
        var nodes: [GitCommitNode] = []

        for c in rawCommits {
            let matchingIndices = activeLanes.enumerated().compactMap { $0.element == c.hash ? $0.offset : nil }
            let commitLane: Int
            if let first = matchingIndices.first {
                commitLane = first
                for idx in matchingIndices { activeLanes[idx] = nil }
            } else if let emptyIdx = activeLanes.firstIndex(where: { $0 == nil }) {
                commitLane = emptyIdx
            } else {
                commitLane = activeLanes.count
                activeLanes.append(nil)
            }

            let passingThrough = activeLanes.enumerated().compactMap { $0.element != nil ? $0.offset : nil }

            var outgoing: [Int] = []
            for (pIdx, parentHash) in c.parents.enumerated() {
                if let existingIdx = activeLanes.firstIndex(where: { $0 == parentHash }) {
                    outgoing.append(existingIdx)
                } else if pIdx == 0 && activeLanes[commitLane] == nil {
                    activeLanes[commitLane] = parentHash
                    outgoing.append(commitLane)
                } else if let emptyIdx = activeLanes.firstIndex(where: { $0 == nil }) {
                    activeLanes[emptyIdx] = parentHash
                    outgoing.append(emptyIdx)
                } else {
                    let newIdx = activeLanes.count
                    activeLanes.append(parentHash)
                    outgoing.append(newIdx)
                }
            }

            while activeLanes.last == Optional<String>.none && !activeLanes.isEmpty {
                activeLanes.removeLast()
            }

            let isHead = c.refs.contains { $0.contains("HEAD") }
            nodes.append(GitCommitNode(
                hash: c.hash,
                shortHash: String(c.hash.prefix(7)),
                parents: c.parents,
                refs: c.refs,
                author: c.author,
                relDate: c.relDate,
                subject: c.subject,
                lane: commitLane,
                incomingTopLanes: matchingIndices,
                passingThroughLanes: passingThrough,
                outgoingBottomLanes: outgoing,
                isHead: isHead
            ))
        }

        return GitGraphSnapshot(
            isGitRepo: true,
            currentBranch: branch,
            dirtyCount: dirtyLines.count,
            commits: nodes
        )
    }

    static func loadCommitDetails(root: URL, hash: String) -> String {
        let (code, out, err) = runGit(root: root, args: [
            "show", "--stat", "--patch", "--no-color", hash
        ])
        let text = code == 0 ? out : (err.isEmpty ? out : err)
        if text.count > 24_000 {
            return String(text.prefix(24_000)) + "\n\n... [truncated]"
        }
        return text
    }
}
