import Foundation
import AppKit
import EventKit

func runClipDumpMain() {
    let args = CommandLine.arguments
    let isPopup = args.contains("--popup")
    let isOnce = args.contains("--once")
    let isStdin = args.contains("--stdin")
    let isSources = args.contains("--sources-popup")
    let isWindow = args.contains("--window")
    let isTray = args.contains("--tray")
    let dryRun = args.contains("--dry-run")

    var explicitRootPath = ""
    if let idx = args.firstIndex(of: "--root"), idx + 1 < args.count {
        explicitRootPath = args[idx + 1]
    }

    let isCLIFlag = args.contains("--cli")
    let isAppBundle = !isCLIFlag && Bundle.main.bundlePath.hasSuffix(".app")
    let cwd = FileManager.default.currentDirectoryPath
    let detectedCLIURL: URL? = {
        if !explicitRootPath.isEmpty {
            return URL(fileURLWithPath: explicitRootPath).standardizedFileURL
        }
        if !isAppBundle && cwd != "/" {
            return findGitRoot(from: URL(fileURLWithPath: cwd))
        }
        return nil
    }()

    if isSources {
        let rootURL = detectedCLIURL ?? WorkspaceStore.shared.activeWorkspace?.url ?? URL(fileURLWithPath: cwd)
        let store = ClipboardSourceStore(root: rootURL)
        SourcesWindowManager.shared.show(store: store)
        NSApp.run()
        exit(0)
    }

    if isStdin {
        let rootURL = detectedCLIURL ?? WorkspaceStore.shared.activeWorkspace?.url ?? URL(fileURLWithPath: cwd)
        let store = ClipboardSourceStore(root: rootURL)
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let text = String(data: input, encoding: .utf8) ?? ""
        exit(runPayload(root: rootURL, text: text, dryRun: dryRun, store: store, asyncCommands: false, allowInteractivePrompt: false) ? 0 : 1)
    }

    if isOnce {
        let rootURL = detectedCLIURL ?? WorkspaceStore.shared.activeWorkspace?.url ?? URL(fileURLWithPath: cwd)
        let store = ClipboardSourceStore(root: rootURL)
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        exit(runPayload(root: rootURL, text: text, dryRun: dryRun, store: store, asyncCommands: false, allowInteractivePrompt: false) ? 0 : 1)
    }

    if args.count > 1 && !isPopup && !isTray && !isWindow {
        let rawQuery = args.dropFirst().filter { !$0.hasPrefix("--") }.joined(separator: " ")
        if !rawQuery.isEmpty {
            let rootURL = detectedCLIURL ?? WorkspaceStore.shared.activeWorkspace?.url ?? URL(fileURLWithPath: cwd)
            let indexer = ProjectIndexer(root: rootURL)
            let items = indexer.filter(query: rawQuery)
            let paths = Array(Set(items.flatMap { $0.relPaths }))
            guard !paths.isEmpty else {
                FileHandle.standardError.write(Data("✖ no files matched '\(rawQuery)'\n".utf8))
                exit(1)
            }
            buildAndCopyPayload(paths: paths, root: rootURL)
            exit(0)
        }
    }

    let app = NSApplication.shared
    let openDashboardOnLaunch = isWindow || (isAppBundle && !isTray && !isPopup)
    app.setActivationPolicy(openDashboardOnLaunch ? .regular : .accessory)

    let delegate = MenuBarController(
        initialRoot: detectedCLIURL,
        dryRun: dryRun,
        openWindowOnLaunch: openDashboardOnLaunch
    )
    app.delegate = delegate

    if isPopup {
        delegate.onDumpSrc()
    } else {
        let activePath = delegate.root?.path ?? "(no project selected)"
        print("\(ui.bold(ui.cyan("◆ clip-dump active (Swift)"))))  \(ui.dim("root:")) \(activePath)")
        print("  \(ui.dim("color states:")) \(ui.cyan("Blue (Active)")) · \(ui.magenta("Purple (Copied)")) · \(ui.green("Green (Written)"))")
    }

    app.run()
}


@main
struct ClipDumpApp {
    static func main() {
        runClipDumpMain()
    }
}
