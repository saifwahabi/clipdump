import Foundation

struct Ansi {
    let enabled: Bool
    private func wrap(_ code: String, _ text: String) -> String {
        guard enabled else { return text }
        return "\u{001B}[\(code)m\(text)\u{001B}[0m"
    }
    func dim(_ t: String) -> String { wrap("2", t) }
    func bold(_ t: String) -> String { wrap("1", t) }
    func cyan(_ t: String) -> String { wrap("36", t) }
    func green(_ t: String) -> String { wrap("32", t) }
    func yellow(_ t: String) -> String { wrap("33", t) }
    func red(_ t: String) -> String { wrap("31", t) }
    func magenta(_ t: String) -> String { wrap("35", t) }
    func blue(_ t: String) -> String { wrap("34", t) }
}

var ui = Ansi(enabled: ProcessInfo.processInfo.environment["NO_COLOR"] == nil && isatty(STDOUT_FILENO) != 0)

func timestamp() -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f.string(from: Date())
}

func logBanner(_ title: String, subtitle: String = "") {
    let sub = subtitle.isEmpty ? "" : "  \(ui.dim(subtitle))"
    print("\n\(ui.cyan("╭─")) \(ui.bold(ui.cyan(title)))\(sub)")
}

func logFooter(ok: Int, err: Int, dryRun: Bool) {
    let mode = dryRun ? ui.yellow(" [dry-run]") : ""
    let okPart = ui.green("✓ \(ok) ok")
    let errPart = err > 0 ? ui.red("✖ \(err) err") : ui.dim("0 err")
    print("\(ui.cyan("╰─")) \(okPart)  \(ui.dim("·"))  \(errPart)\(mode)")
}

func logActionOk(badge: String, target: String, detail: String = "") {
    let color = ["NEW", "UPDATE", "OK", "GIT", "MOVE"].contains(badge) ? ui.green : (badge == "DELETE" ? ui.yellow : ui.blue)
    let pill = color("[\(badge.padding(toLength: 6, withPad: " ", startingAt: 0))]")
    let det = detail.isEmpty ? "" : "  \(ui.dim(detail))"
    print("\(ui.cyan("│"))  \(pill) \(ui.bold(target))\(det)")
}

func logActionErr(index: Int, digest: String, msg: String) {
    let tag = ui.dim("#\(index)·\(digest)")
    FileHandle.standardError.write(Data("\(ui.cyan("│"))  \(ui.red("[ERROR ]")) \(tag) \(ui.red(msg))\n".utf8))
}

func logIgnored(preview: String, source: String = "", reason: String = "no `@@<action>` frames found") {
    let srcPart = source.isEmpty ? "" : "  \(ui.magenta("src=\(source)"))"
    FileHandle.standardError.write(Data("\(ui.yellow("∅ ignored")) \(ui.dim(reason))\(srcPart)  \(ui.dim("head=\(preview)"))\n".utf8))
}
