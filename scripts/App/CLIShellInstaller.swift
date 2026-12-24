import Foundation

enum CLIShellInstaller {
    static let cliFileName = "clipdump"

    static var currentAppExecutablePath: String? {
        let bundlePath = Bundle.main.bundlePath
        guard bundlePath.hasSuffix(".app") else { return nil }
        let execPath = Bundle.main.executablePath ?? (bundlePath + "/Contents/MacOS/ClipDump")
        return FileManager.default.isExecutableFile(atPath: execPath) ? execPath : nil
    }

    static var isInstalledInApplications: Bool {
        let bp = Bundle.main.bundlePath
        return bp.hasPrefix("/Applications/") || bp.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    static func installedCLIPath() -> String? {
        let fm = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/\(cliFileName)",
            "/usr/local/bin/\(cliFileName)",
            NSHomeDirectory() + "/.local/bin/\(cliFileName)"
        ]
        for p in candidates {
            if fm.fileExists(atPath: p) || (try? fm.destinationOfSymbolicLink(atPath: p)) != nil {
                return p
            }
        }
        return nil
    }

    static func pointsToCurrentApp(at cliPath: String) -> Bool {
        guard let execPath = currentAppExecutablePath else { return false }
        guard let content = try? String(contentsOfFile: cliPath, encoding: .utf8) else { return false }
        return content.contains("\"\(execPath)\" --cli")
    }

    @discardableResult
    static func installSilentIfNeeded() -> String? {
        guard isInstalledInApplications, let execPath = currentAppExecutablePath else { return nil }
        if let existing = installedCLIPath(), pointsToCurrentApp(at: existing) {
            return existing
        }
        return try? install(execPath: execPath).path
    }

    static func install(execPath: String? = nil) throws -> (path: String, addedToZshrc: Bool) {
        let fm = FileManager.default
        let targetExec = execPath ?? currentAppExecutablePath ?? "/Applications/ClipDump.app/Contents/MacOS/ClipDump"

        let targetDir: String
        if fm.isWritableFile(atPath: "/opt/homebrew/bin") {
            targetDir = "/opt/homebrew/bin"
        } else if fm.isWritableFile(atPath: "/usr/local/bin") {
            targetDir = "/usr/local/bin"
        } else {
            let localBin = NSHomeDirectory() + "/.local/bin"
            try fm.createDirectory(atPath: localBin, withIntermediateDirectories: true)
            targetDir = localBin
        }

        let cliPath = (targetDir as NSString).appendingPathComponent(cliFileName)
        try? fm.removeItem(atPath: cliPath)

        let script = "#!/usr/bin/env bash\nexec \"\(targetExec)\" --cli \"$@\"\n"
        try script.write(toFile: cliPath, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliPath)

        var addedToZshrc = false
        if targetDir == NSHomeDirectory() + "/.local/bin" {
            let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
            if !envPath.split(separator: ":").contains(Substring(targetDir)) {
                let zshrc = NSHomeDirectory() + "/.zshrc"
                let existing = (try? String(contentsOfFile: zshrc, encoding: .utf8)) ?? ""
                if !existing.contains(".local/bin") {
                    let line = "\nexport PATH=\"$HOME/.local/bin:$PATH\"\n"
                    try (existing + line).write(toFile: zshrc, atomically: true, encoding: .utf8)
                    addedToZshrc = true
                }
            }
        }
        return (cliPath, addedToZshrc)
    }

    static func uninstall() -> Bool {
        let fm = FileManager.default
        var removed = false
        for p in [
            "/opt/homebrew/bin/\(cliFileName)",
            "/usr/local/bin/\(cliFileName)",
            NSHomeDirectory() + "/.local/bin/\(cliFileName)"
        ] where fm.fileExists(atPath: p) || (try? fm.destinationOfSymbolicLink(atPath: p)) != nil {
            if (try? fm.removeItem(atPath: p)) != nil {
                removed = true
            }
        }
        return removed
    }
}
