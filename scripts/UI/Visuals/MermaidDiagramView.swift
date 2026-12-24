import Foundation
import AppKit
import QuartzCore

final class MermaidDiagramView: NSView {
    override var isFlipped: Bool { true }

    private enum DiagramKind {
        case flowchart(horizontal: Bool, nodes: [FlowNode], edges: [FlowEdge], subgraphs: [FlowSubgraph])
        case sequence(participants: [SeqParticipant], messages: [SeqMessage])
        case pie(title: String, slices: [(label: String, value: Double)])
        case xychart(title: String, xLabels: [String], bars: [Double], line: [Double])
        case gantt(title: String, tasks: [GanttTask])
        case quadrant(title: String, xLeft: String, xRight: String, yBottom: String, yTop: String, qLabels: [String], points: [QuadPoint])
        case mindmap(root: MindNode)
        case fallback(String)
    }

    private enum NodeShape { case rect, rounded, pill, diamond, circle, cylinder }
    private struct FlowNode {
        let id: String
        var label: String
        var shape: NodeShape
        var subgraphId: String? = nil
        var layer: Int = 0
        var frame: CGRect = .zero
    }
    private struct FlowSubgraph {
        let id: String
        let title: String
        var frame: CGRect = .zero
    }
    private enum EdgeStyle { case solid, dashed, thick }
    private struct FlowEdge {
        let from: String
        let to: String
        let label: String
        let style: EdgeStyle
    }
    private struct SeqParticipant {
        let id: String
        var label: String
        var x: CGFloat = 0
        var width: CGFloat = 100
    }
    private struct SeqMessage {
        let from: String
        let to: String
        let text: String
        let dashed: Bool
    }
    private struct GanttTask {
        let section: String
        let label: String
        let status: String
        let start: Double
        let duration: Double
    }
    private struct QuadPoint {
        let label: String
        let x: Double
        let y: Double
    }
    private final class MindNode {
        let label: String
        let indent: Int
        var children: [MindNode] = []
        var pos: CGPoint = .zero
        var size: CGSize = .zero
        init(label: String, indent: Int) {
            self.label = label
            self.indent = indent
        }
    }

    private let source: String
    private var diagram: DiagramKind = .fallback("")
    private var computedSize = NSSize(width: 460, height: 150)

    private(set) var kindBadge: String = "MERMAID"
    private(set) var diagramTitle: String = ""
    var fitToWidth: Bool = true {
        didSet { needsDisplay = true }
    }

    init(source: String) {
        self.source = source
        super.init(frame: NSRect(x: 0, y: 0, width: 460, height: 150))
        parseAndLayout()
    }

    required init?(coder: NSCoder) {
        self.source = ""
        super.init(coder: coder)
    }

    override var intrinsicContentSize: NSSize {
        return computedSize
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        guard fitToWidth, computedSize.width > 0, width > 40 else { return computedSize.height }
        let scale = min(1.0, width / computedSize.width)
        return max(92, ceil(computedSize.height * scale))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    private func parseAndLayout() {
        let rawLinesPreserveIndent = source.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { line -> String in
                if let r = line.range(of: "%%") { return String(line[..<r.lowerBound]) }
                return line
            }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        let rawLines = rawLinesPreserveIndent.map { $0.trimmingCharacters(in: .whitespaces) }

        guard let first = rawLines.first else {
            diagram = .fallback("(empty mermaid diagram)")
            computedSize = NSSize(width: 340, height: 80)
            return
        }

        let lowFirst = first.lowercased()
        if lowFirst.hasPrefix("sequencediagram") {
            kindBadge = "SEQUENCE"
            parseSequence(Array(rawLines.dropFirst()))
        } else if lowFirst.hasPrefix("pie") {
            kindBadge = "PIE"
            parsePie(rawLines)
        } else if lowFirst.hasPrefix("xychart") {
            kindBadge = "XY CHART"
            parseXYChart(Array(rawLines.dropFirst()))
        } else if lowFirst.hasPrefix("gantt") {
            kindBadge = "GANTT"
            parseGantt(Array(rawLines.dropFirst()))
        } else if lowFirst.hasPrefix("quadrantchart") {
            kindBadge = "QUADRANT"
            parseQuadrant(Array(rawLines.dropFirst()))
        } else if lowFirst.hasPrefix("mindmap") {
            kindBadge = "MINDMAP"
            parseMindmap(Array(rawLinesPreserveIndent.dropFirst()))
        } else if lowFirst.hasPrefix("graph") || lowFirst.hasPrefix("flowchart") {
            kindBadge = "FLOWCHART"
            let horizontal = lowFirst.contains(" lr") || lowFirst.contains(" rl")
            parseFlowchart(Array(rawLines.dropFirst()), horizontal: horizontal)
        } else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 460, height: max(90, CGFloat(rawLines.count) * 18 + 30))
        }
    }

    private func parseNodeToken(_ raw: String) -> (id: String, label: String?, shape: NodeShape) {
        let s = raw.trimmingCharacters(in: .whitespaces)
        let patterns: [(String, NodeShape)] = [
            (#"^([A-Za-z0-9_.-]+)\[\((.+)\)\]$"#, .cylinder),
            (#"^([A-Za-z0-9_.-]+)\(\((.+)\)\)$"#, .circle),
            (#"^([A-Za-z0-9_.-]+)\(\[(.+)\]\)$"#, .pill),
            (#"^([A-Za-z0-9_.-]+)\{(.+)\}$"#, .diamond),
            (#"^([A-Za-z0-9_.-]+)\((.+)\)$"#, .rounded),
            (#"^([A-Za-z0-9_.-]+)\[(.+)\]$"#, .rect)
        ]
        let ns = s as NSString
        for (pat, shape) in patterns {
            if let rx = try? NSRegularExpression(pattern: pat),
               let m = rx.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                let id = ns.substring(with: m.range(at: 1))
                let lbl = ns.substring(with: m.range(at: 2))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    .replacingOccurrences(of: "<br/>", with: "\n")
                    .replacingOccurrences(of: "<br>", with: "\n")
                return (id, lbl.isEmpty ? id : lbl, shape)
            }
        }
        return (s, nil, .rect)
    }

    private func parseFlowchart(_ lines: [String], horizontal: Bool) {
        var nodeOrder: [String] = []
        var nodeMap: [String: FlowNode] = [:]
        var edges: [FlowEdge] = []
        var subgraphs: [FlowSubgraph] = []
        var subgraphStack: [String] = []

        func ensureNode(_ rawTok: String) -> String {
            let parsed = parseNodeToken(rawTok)
            guard !parsed.id.isEmpty else { return "" }
            if var existing = nodeMap[parsed.id] {
                if let newLbl = parsed.label {
                    existing.label = newLbl
                    existing.shape = parsed.shape
                }
                if existing.subgraphId == nil, let sg = subgraphStack.last {
                    existing.subgraphId = sg
                }
                nodeMap[parsed.id] = existing
            } else {
                nodeOrder.append(parsed.id)
                nodeMap[parsed.id] = FlowNode(
                    id: parsed.id,
                    label: parsed.label ?? parsed.id,
                    shape: parsed.shape,
                    subgraphId: subgraphStack.last
                )
            }
            return parsed.id
        }

        let inlineSolidRx = try! NSRegularExpression(pattern: #"\s+--\s+([^->]+?)\s+-->\s+"#)
        let inlineDashRx = try! NSRegularExpression(pattern: #"\s+-\.\s+([^->]+?)\s+\.->\s+"#)
        let inlineThickRx = try! NSRegularExpression(pattern: #"\s+==\s+([^=>]+?)\s+==>\s+"#)
        let edgeSplitterRx = try! NSRegularExpression(pattern: #"\s*(-\.->|-->|==>|---|->)(?:\|([^|]+)\|)?\s*"#)

        for rawLine in lines {
            let low = rawLine.lowercased()
            if low.hasPrefix("subgraph ") {
                let rest = String(rawLine.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                let sgTitle: String
                let sgId: String
                if let brOpen = rest.firstIndex(of: "["), let brClose = rest.lastIndex(of: "]"), brOpen < brClose {
                    sgId = String(rest[..<brOpen]).trimmingCharacters(in: .whitespaces)
                    sgTitle = String(rest[rest.index(after: brOpen)..<brClose]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                } else {
                    sgId = rest
                    sgTitle = rest
                }
                if !sgId.isEmpty {
                    subgraphStack.append(sgId)
                    if !subgraphs.contains(where: { $0.id == sgId }) {
                        subgraphs.append(FlowSubgraph(id: sgId, title: sgTitle))
                    }
                }
                continue
            }
            if low == "end" {
                if !subgraphStack.isEmpty { subgraphStack.removeLast() }
                continue
            }
            if low.hasPrefix("classdef") || low.hasPrefix("class ") || low.hasPrefix("style ") || low.hasPrefix("linkstyle") || low.hasPrefix("direction ") {
                continue
            }

            var line = rawLine
            for (rx, repl) in [
                (inlineSolidRx, " -->|$1| "),
                (inlineDashRx, " -.->|$1| "),
                (inlineThickRx, " ==>|$1| ")
            ] {
                line = rx.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: (line as NSString).length), withTemplate: repl)
            }

            let ns = line as NSString
            let matches = edgeSplitterRx.matches(in: line, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty {
                for part in line.components(separatedBy: ";") where !part.trimmingCharacters(in: .whitespaces).isEmpty {
                    _ = ensureNode(part)
                }
                continue
            }

            var cursor = 0
            var prevToken: String? = nil
            for m in matches {
                let leftRaw = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                let leftId = leftRaw.trimmingCharacters(in: .whitespaces).isEmpty ? (prevToken ?? "") : ensureNode(leftRaw)
                let arrow = ns.substring(with: m.range(at: 1))
                let label = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces) : ""
                let style: EdgeStyle = arrow.contains(".") ? .dashed : (arrow.contains("=") ? .thick : .solid)

                cursor = NSMaxRange(m.range)
                let nextLoc = (matches.first(where: { $0.range.location > m.range.location })?.range.location) ?? ns.length
                let rightRaw = ns.substring(with: NSRange(location: cursor, length: nextLoc - cursor))
                let rightTargets = rightRaw.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                for rTok in rightTargets {
                    let rId = ensureNode(rTok)
                    if !leftId.isEmpty && !rId.isEmpty {
                        edges.append(FlowEdge(from: leftId, to: rId, label: label, style: style))
                        prevToken = rId
                    }
                }
            }
        }

        var nodes = nodeOrder.compactMap { nodeMap[$0] }
        guard !nodes.isEmpty else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 360, height: 100)
            return
        }

        var layerOf: [String: Int] = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, 0) })
        let maxIter = max(1, nodes.count)
        for _ in 0..<maxIter {
            var changed = false
            for e in edges {
                let u = layerOf[e.from] ?? 0
                let v = layerOf[e.to] ?? 0
                if u + 1 > v && u + 1 < nodes.count {
                    layerOf[e.to] = u + 1
                    changed = true
                }
            }
            if !changed { break }
        }

        for i in nodes.indices {
            nodes[i].layer = layerOf[nodes[i].id] ?? 0
        }

        let maxLayer = nodes.map { $0.layer }.max() ?? 0
        let labelFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        var nodeSizes: [String: CGSize] = [:]
        for n in nodes {
            let txtSize = (n.label as NSString).size(withAttributes: [.font: labelFont])
            var w = max(84, ceil(txtSize.width + 28))
            var h = max(38, ceil(txtSize.height + 18))
            if n.shape == .diamond {
                w = max(98, ceil(txtSize.width + 48))
                h = max(50, ceil(txtSize.height + 28))
            } else if n.shape == .circle {
                let side = max(w, h, 54)
                w = side; h = side
            }
            nodeSizes[n.id] = CGSize(width: w, height: h)
        }

        let pad: CGFloat = subgraphs.isEmpty ? 24 : 36
        let gapMain: CGFloat = 54
        let gapCross: CGFloat = 28

        var layerBuckets: [[Int]] = Array(repeating: [], count: maxLayer + 1)
        for i in nodes.indices {
            layerBuckets[nodes[i].layer].append(i)
        }

        if horizontal {
            var xCursor = pad
            var maxTotalH: CGFloat = 0
            for l in 0...maxLayer {
                let indices = layerBuckets[l]
                let colW = indices.map { nodeSizes[nodes[$0].id]?.width ?? 90 }.max() ?? 90
                let colH = indices.reduce(0) { $0 + (nodeSizes[nodes[$1].id]?.height ?? 40) } + CGFloat(max(0, indices.count - 1)) * gapCross
                maxTotalH = max(maxTotalH, colH + pad * 2)
                var yCursor = pad
                for idx in indices {
                    let sz = nodeSizes[nodes[idx].id] ?? CGSize(width: 90, height: 40)
                    nodes[idx].frame = CGRect(x: xCursor + (colW - sz.width) / 2, y: yCursor, width: sz.width, height: sz.height)
                    yCursor += sz.height + gapCross
                }
                xCursor += colW + gapMain
            }
            let totalW = max(340, xCursor - gapMain + pad)
            let totalH = max(130, maxTotalH)
            for l in 0...maxLayer {
                let indices = layerBuckets[l]
                let colH = indices.reduce(0) { $0 + nodes[$1].frame.height } + CGFloat(max(0, indices.count - 1)) * gapCross
                let offset = (totalH - colH) / 2 - pad
                for idx in indices { nodes[idx].frame.origin.y += offset }
            }
            computedSize = NSSize(width: totalW, height: totalH)
        } else {
            var yCursor = pad
            var maxTotalW: CGFloat = 0
            for l in 0...maxLayer {
                let indices = layerBuckets[l]
                let rowH = indices.map { nodeSizes[nodes[$0].id]?.height ?? 40 }.max() ?? 40
                let rowW = indices.reduce(0) { $0 + (nodeSizes[nodes[$1].id]?.width ?? 90) } + CGFloat(max(0, indices.count - 1)) * gapCross
                maxTotalW = max(maxTotalW, rowW + pad * 2)
                var xCursor = pad
                for idx in indices {
                    let sz = nodeSizes[nodes[idx].id] ?? CGSize(width: 90, height: 40)
                    nodes[idx].frame = CGRect(x: xCursor, y: yCursor + (rowH - sz.height) / 2, width: sz.width, height: sz.height)
                    xCursor += sz.width + gapCross
                }
                yCursor += rowH + gapMain
            }
            let totalW = max(360, maxTotalW)
            let totalH = max(130, yCursor - gapMain + pad)
            for l in 0...maxLayer {
                let indices = layerBuckets[l]
                let rowW = indices.reduce(0) { $0 + nodes[$1].frame.width } + CGFloat(max(0, indices.count - 1)) * gapCross
                let offset = (totalW - rowW) / 2 - pad
                for idx in indices { nodes[idx].frame.origin.x += offset }
            }
            computedSize = NSSize(width: totalW, height: totalH)
        }

        for i in subgraphs.indices {
            let members = nodes.filter { $0.subgraphId == subgraphs[i].id }
            guard !members.isEmpty else { continue }
            var unionRect = members[0].frame
            for m in members.dropFirst() {
                unionRect = unionRect.union(m.frame)
            }
            subgraphs[i].frame = CGRect(
                x: unionRect.minX - 14,
                y: unionRect.minY - 26,
                width: unionRect.width + 28,
                height: unionRect.height + 38
            )
        }

        diagram = .flowchart(horizontal: horizontal, nodes: nodes, edges: edges, subgraphs: subgraphs)
    }

    private func parseSequence(_ lines: [String]) {
        var partOrder: [String] = []
        var partMap: [String: SeqParticipant] = [:]
        var msgs: [SeqMessage] = []

        func ensurePart(_ id: String, label: String? = nil) {
            let clean = id.trimmingCharacters(in: .whitespaces)
            guard !clean.isEmpty else { return }
            if var ex = partMap[clean] {
                if let l = label { ex.label = l; partMap[clean] = ex }
            } else {
                partOrder.append(clean)
                partMap[clean] = SeqParticipant(id: clean, label: label ?? clean)
            }
        }

        let partRx = try! NSRegularExpression(pattern: #"^(?:participant|actor)\s+([A-Za-z0-9_.-]+)(?:\s+as\s+(.+))?$"#, options: .caseInsensitive)
        let msgRx = try! NSRegularExpression(pattern: #"^([A-Za-z0-9_.-]+)\s*(-->>|->>|-->|->)\s*([A-Za-z0-9_.-]+)\s*:\s*(.*)$"#)

        for line in lines {
            let ns = line as NSString
            if let m = partRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let id = ns.substring(with: m.range(at: 1))
                let lbl = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces) : id
                ensurePart(id, label: lbl)
            } else if let m = msgRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let from = ns.substring(with: m.range(at: 1))
                let arrow = ns.substring(with: m.range(at: 2))
                let to = ns.substring(with: m.range(at: 3))
                let text = ns.substring(with: m.range(at: 4)).trimmingCharacters(in: .whitespaces)
                ensurePart(from)
                ensurePart(to)
                msgs.append(SeqMessage(from: from, to: to, text: text, dashed: arrow.contains("--")))
            }
        }

        var parts = partOrder.compactMap { partMap[$0] }
        guard !parts.isEmpty else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 360, height: 100)
            return
        }

        let colGap: CGFloat = 148
        let pad: CGFloat = 24
        let headerFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        var xCursor = pad
        for i in parts.indices {
            let w = max(94, (parts[i].label as NSString).size(withAttributes: [.font: headerFont]).width + 26)
            parts[i].width = w
            parts[i].x = xCursor + w / 2
            xCursor += max(colGap, w + 38)
        }
        let totalW = max(360, xCursor - 18)
        let totalH = max(150, 74 + CGFloat(msgs.count) * 42 + 44)
        diagram = .sequence(participants: parts, messages: msgs)
        computedSize = NSSize(width: totalW, height: totalH)
    }

    private func parsePie(_ lines: [String]) {
        var title = ""
        var slices: [(String, Double)] = []
        let sliceRx = try! NSRegularExpression(pattern: #"^"([^"]+)"\s*:\s*([0-9]+(?:\.[0-9]+)?)"#)

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("pie") {
                if let r = low.range(of: "title ") {
                    title = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            if low.hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                continue
            }
            let ns = line as NSString
            if let m = sliceRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
               let val = Double(ns.substring(with: m.range(at: 2))), val > 0 {
                slices.append((ns.substring(with: m.range(at: 1)), val))
            }
        }
        guard !slices.isEmpty else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 340, height: 100)
            return
        }
        diagramTitle = title
        diagram = .pie(title: title, slices: slices)
        computedSize = NSSize(width: 440, height: max(165, CGFloat(slices.count) * 24 + 44))
    }

    private func parseBracketList(_ raw: String) -> [String] {
        guard let open = raw.firstIndex(of: "["), let close = raw.lastIndex(of: "]"), open < close else {
            return []
        }
        let inner = String(raw[raw.index(after: open)..<close])
        return inner.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) }
            .filter { !$0.isEmpty }
    }

    private func parseXYChart(_ lines: [String]) {
        var title = ""
        var xLabels: [String] = []
        var bars: [Double] = []
        var lineVals: [Double] = []

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            } else if low.hasPrefix("x-axis") {
                xLabels = parseBracketList(line)
            } else if low.hasPrefix("bar") {
                bars = parseBracketList(line).compactMap { Double($0) }
            } else if low.hasPrefix("line") {
                lineVals = parseBracketList(line).compactMap { Double($0) }
            }
        }

        let count = max(xLabels.count, max(bars.count, lineVals.count))
        guard count > 0, (!bars.isEmpty || !lineVals.isEmpty) else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 440, height: 110)
            return
        }
        if xLabels.isEmpty {
            xLabels = (1...count).map { "\($0)" }
        }
        diagramTitle = title
        diagram = .xychart(title: title, xLabels: xLabels, bars: bars, line: lineVals)
        computedSize = NSSize(width: max(520, CGFloat(count) * 78 + 90), height: 265)
    }

    private func parseGantt(_ lines: [String]) {
        var title = ""
        var currentSection = "Phase"
        var tasks: [GanttTask] = []
        var cursorStart: Double = 0

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if low.hasPrefix("section ") {
                currentSection = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if low.hasPrefix("dateformat") || low.hasPrefix("axisformat") || low.hasPrefix("excludes") {
                continue
            }
            guard let colonIdx = line.firstIndex(of: ":") else { continue }
            let taskName = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            let metaParts = String(line[line.index(after: colonIdx)...])
                .components(separatedBy: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }

            var status = "normal"
            var nums: [Double] = []
            for p in metaParts {
                let lp = p.lowercased()
                if ["done", "active", "crit", "milestone"].contains(lp) {
                    status = lp
                } else {
                    let stripped = lp.replacingOccurrences(of: #"[^0-9.]"#, with: "", options: .regularExpression)
                    if let d = Double(stripped) { nums.append(d) }
                }
            }

            let start: Double
            let dur: Double
            if nums.count >= 2 {
                start = max(0, nums[nums.count - 2])
                dur = max(0.5, nums[nums.count - 1])
            } else if nums.count == 1 {
                start = cursorStart
                dur = max(0.5, nums[0])
            } else {
                start = cursorStart
                dur = 2.0
            }
            cursorStart = start + dur
            tasks.append(GanttTask(section: currentSection, label: taskName, status: status, start: start, duration: dur))
        }

        guard !tasks.isEmpty else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 440, height: 110)
            return
        }
        diagramTitle = title
        diagram = .gantt(title: title, tasks: tasks)
        computedSize = NSSize(width: 560, height: max(145, CGFloat(tasks.count) * 38 + 44))
    }

    private func parseQuadrant(_ lines: [String]) {
        var title = ""
        var xLeft = "Low"
        var xRight = "High"
        var yBottom = "Low"
        var yTop = "High"
        var qLabels = ["Q1", "Q2", "Q3", "Q4"]
        var points: [QuadPoint] = []
        let ptRx = try! NSRegularExpression(pattern: #"^(.+?)\s*:\s*\[\s*([0-9.]+)\s*,\s*([0-9.]+)\s*\]"#)

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if low.hasPrefix("x-axis ") {
                let parts = String(line.dropFirst(7)).components(separatedBy: "-->")
                if parts.count == 2 {
                    xLeft = parts[0].trimmingCharacters(in: .whitespaces)
                    xRight = parts[1].trimmingCharacters(in: .whitespaces)
                }
            } else if low.hasPrefix("y-axis ") {
                let parts = String(line.dropFirst(7)).components(separatedBy: "-->")
                if parts.count == 2 {
                    yBottom = parts[0].trimmingCharacters(in: .whitespaces)
                    yTop = parts[1].trimmingCharacters(in: .whitespaces)
                }
            } else if low.hasPrefix("quadrant-1 ") {
                qLabels[0] = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else if low.hasPrefix("quadrant-2 ") {
                qLabels[1] = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else if low.hasPrefix("quadrant-3 ") {
                qLabels[2] = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else if low.hasPrefix("quadrant-4 ") {
                qLabels[3] = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else {
                let ns = line as NSString
                if let m = ptRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
                   let px = Double(ns.substring(with: m.range(at: 2))),
                   let py = Double(ns.substring(with: m.range(at: 3))) {
                    let lbl = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                    points.append(QuadPoint(label: lbl, x: max(0.03, min(0.97, px)), y: max(0.03, min(0.97, py))))
                }
            }
        }

        diagramTitle = title
        diagram = .quadrant(title: title, xLeft: xLeft, xRight: xRight, yBottom: yBottom, yTop: yTop, qLabels: qLabels, points: points)
        computedSize = NSSize(width: 560, height: 335)
    }

    private func parseMindmap(_ lines: [String]) {
        var stack: [MindNode] = []
        var root: MindNode?

        func cleanMindLabel(_ raw: String) -> String {
            var s = raw.trimmingCharacters(in: .whitespaces)
            for (open, close) in [("((", "))"), ("(", ")"), ("[", "]"), ("{{", "}}"), ("{", "}")] {
                if s.hasPrefix(open) && s.hasSuffix(close) && s.count > open.count + close.count {
                    s = String(s.dropFirst(open.count).dropLast(close.count))
                    break
                }
            }
            if s.hasPrefix("root") && s.count > 4 {
                let tail = String(s.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                return cleanMindLabel(tail)
            }
            return s.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        }

        for line in lines {
            let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
            let label = cleanMindLabel(line)
            guard !label.isEmpty else { continue }
            let node = MindNode(label: label, indent: indent)
            if root == nil {
                root = node
                stack = [node]
            } else {
                while stack.count > 1 && stack.last!.indent >= indent {
                    stack.removeLast()
                }
                stack.last?.children.append(node)
                stack.append(node)
            }
        }

        guard let r = root else {
            diagram = .fallback(source)
            computedSize = NSSize(width: 360, height: 100)
            return
        }

        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        func computeSizes(_ n: MindNode) {
            let sz = (n.label as NSString).size(withAttributes: [.font: font])
            n.size = CGSize(width: max(76, ceil(sz.width + 24)), height: 30)
            for c in n.children { computeSizes(c) }
        }
        computeSizes(r)

        let leafGapY: CGFloat = 14
        let colGapX: CGFloat = 42
        var leafY: CGFloat = 20
        var maxX: CGFloat = 0

        func layoutNode(_ n: MindNode, x: CGFloat) -> CGFloat {
            maxX = max(maxX, x + n.size.width)
            if n.children.isEmpty {
                let cy = leafY + n.size.height / 2
                n.pos = CGPoint(x: x, y: cy)
                leafY += n.size.height + leafGapY
                return cy
            }
            var childYs: [CGFloat] = []
            for c in n.children {
                childYs.append(layoutNode(c, x: x + n.size.width + colGapX))
            }
            let cy = (childYs.first! + childYs.last!) / 2
            n.pos = CGPoint(x: x, y: cy)
            return cy
        }

        _ = layoutNode(r, x: 20)
        diagram = .mindmap(root: r)
        computedSize = NSSize(width: max(420, maxX + 24), height: max(140, leafY + 8))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let light = isLightThemeActive()

        let shouldCenterHorizontally: Bool = {
            switch diagram {
            case .flowchart, .sequence, .pie, .mindmap: return true
            default: return false
            }
        }()
        let fitScale: CGFloat = (fitToWidth && computedSize.width > 0 && bounds.width > 0)
            ? min(1.0, bounds.width / computedSize.width)
            : 1.0
        let scaledCanvasW = bounds.width / max(0.01, fitScale)
        let centerDx = shouldCenterHorizontally ? max(0, (scaledCanvasW - computedSize.width) / 2) : 0
        let needsTransform = (fitScale < 0.999 || centerDx > 0.5)
        if needsTransform, let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            if fitScale < 0.999 {
                ctx.scaleBy(x: fitScale, y: fitScale)
            }
            if centerDx > 0.5 {
                ctx.translateBy(x: centerDx, y: 0)
            }
        }
        defer {
            if needsTransform, let ctx = NSGraphicsContext.current?.cgContext {
                ctx.restoreGState()
            }
        }

        switch diagram {
        case .flowchart(let horizontal, let nodes, let edges, let subgraphs):
            let byId = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
            let edgeColor = light ? NSColor.black.withAlphaComponent(0.42) : NSColor.white.withAlphaComponent(0.55)
            let edgeFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)

            // 1. Subgraph containers
            let sgFont = NSFont.systemFont(ofSize: 11, weight: .bold)
            for (idx, sg) in subgraphs.enumerated() where sg.frame.width > 0 {
                let sgCol = ChartPalette.series[idx % ChartPalette.series.count]
                let sgPath = NSBezierPath(roundedRect: sg.frame, xRadius: 12, yRadius: 12)
                sgCol.withAlphaComponent(light ? 0.055 : 0.10).setFill()
                sgPath.fill()
                sgCol.withAlphaComponent(0.35).setStroke()
                sgPath.lineWidth = 1.2
                sgPath.setLineDash([5, 3], count: 2, phase: 0)
                sgPath.stroke()

                let tAttr = NSAttributedString(string: sg.title, attributes: [.font: sgFont, .foregroundColor: sgCol])
                tAttr.draw(at: CGPoint(x: sg.frame.minX + 12, y: sg.frame.minY + 6))
            }

            // 2. Edges (including smooth loop/back-edge arcs)
            for e in edges {
                guard let u = byId[e.from], let v = byId[e.to] else { continue }
                let isBackEdge = u.layer >= v.layer && u.id != v.id
                let start: CGPoint
                let end: CGPoint
                let path = NSBezierPath()
                var labelMid = CGPoint.zero

                if isBackEdge {
                    if horizontal {
                        start = CGPoint(x: u.frame.midX, y: u.frame.maxY)
                        end = CGPoint(x: v.frame.midX, y: v.frame.maxY)
                        let loopY = max(start.y, end.y) + 34
                        path.move(to: start)
                        path.curve(to: end, controlPoint1: CGPoint(x: start.x, y: loopY), controlPoint2: CGPoint(x: end.x, y: loopY))
                        labelMid = CGPoint(x: (start.x + end.x) / 2, y: loopY - 8)
                    } else {
                        start = CGPoint(x: u.frame.maxX, y: u.frame.midY)
                        end = CGPoint(x: v.frame.maxX, y: v.frame.midY)
                        let loopX = max(start.x, end.x) + 36
                        path.move(to: start)
                        path.curve(to: end, controlPoint1: CGPoint(x: loopX, y: start.y), controlPoint2: CGPoint(x: loopX, y: end.y))
                        labelMid = CGPoint(x: loopX - 10, y: (start.y + end.y) / 2)
                    }
                } else if horizontal {
                    start = CGPoint(x: u.frame.maxX, y: u.frame.midY)
                    end = CGPoint(x: v.frame.minX, y: v.frame.midY)
                    let midX = (start.x + end.x) / 2
                    path.move(to: start)
                    path.curve(to: end, controlPoint1: CGPoint(x: midX, y: start.y), controlPoint2: CGPoint(x: midX, y: end.y))
                    labelMid = CGPoint(x: midX, y: (start.y + end.y) / 2)
                } else {
                    start = CGPoint(x: u.frame.midX, y: u.frame.maxY)
                    end = CGPoint(x: v.frame.midX, y: v.frame.minY)
                    let midY = (start.y + end.y) / 2
                    path.move(to: start)
                    path.curve(to: end, controlPoint1: CGPoint(x: start.x, y: midY), controlPoint2: CGPoint(x: end.x, y: midY))
                    labelMid = CGPoint(x: (start.x + end.x) / 2, y: midY)
                }

                path.lineWidth = e.style == .thick ? 2.6 : 1.7
                if e.style == .dashed {
                    path.setLineDash([5, 4], count: 2, phase: 0)
                }
                edgeColor.setStroke()
                path.stroke()

                let angle: CGFloat = isBackEdge
                    ? (horizontal ? -.pi / 2 : .pi)
                    : (horizontal ? (end.x >= start.x ? 0 : .pi) : (end.y >= start.y ? .pi / 2 : -.pi / 2))
                let arrLen: CGFloat = 7.5
                let arr = NSBezierPath()
                arr.move(to: end)
                arr.line(to: CGPoint(x: end.x - arrLen * cos(angle - 0.45), y: end.y - arrLen * sin(angle - 0.45)))
                arr.line(to: CGPoint(x: end.x - arrLen * cos(angle + 0.45), y: end.y - arrLen * sin(angle + 0.45)))
                arr.close()
                edgeColor.setFill()
                arr.fill()

                if !e.label.isEmpty {
                    let attr = NSAttributedString(string: e.label, attributes: [.font: edgeFont, .foregroundColor: NSColor.labelColor])
                    let sz = attr.size()
                    let pill = NSRect(x: labelMid.x - sz.width / 2 - 5, y: labelMid.y - sz.height / 2 - 2, width: sz.width + 10, height: sz.height + 4)
                    (light ? NSColor.white.withAlphaComponent(0.96) : NSColor.windowBackgroundColor.withAlphaComponent(0.96)).setFill()
                    NSBezierPath(roundedRect: pill, xRadius: 5, yRadius: 5).fill()
                    attr.draw(at: CGPoint(x: labelMid.x - sz.width / 2, y: labelMid.y - sz.height / 2))
                }
            }

            // 3. Nodes
            let lblFont = NSFont.systemFont(ofSize: 12, weight: .medium)
            for n in nodes {
                let accent: NSColor = n.shape == .diamond ? ChartPalette.amber : ChartPalette.series[n.layer % ChartPalette.series.count]
                let fillTop = accent.withAlphaComponent(light ? 0.15 : 0.25)
                let fillBot = accent.withAlphaComponent(light ? 0.08 : 0.16)
                let strokeCol = accent.withAlphaComponent(0.8)

                let path: NSBezierPath
                switch n.shape {
                case .rect, .cylinder:
                    path = NSBezierPath(roundedRect: n.frame, xRadius: 9, yRadius: 9)
                case .rounded, .pill:
                    path = NSBezierPath(roundedRect: n.frame, xRadius: n.frame.height / 2, yRadius: n.frame.height / 2)
                case .circle:
                    path = NSBezierPath(ovalIn: n.frame)
                case .diamond:
                    let d = NSBezierPath()
                    d.move(to: CGPoint(x: n.frame.midX, y: n.frame.minY))
                    d.line(to: CGPoint(x: n.frame.maxX, y: n.frame.midY))
                    d.line(to: CGPoint(x: n.frame.midX, y: n.frame.maxY))
                    d.line(to: CGPoint(x: n.frame.minX, y: n.frame.midY))
                    d.close()
                    path = d
                }

                ChartPalette.drawVerticalGradient(path, top: fillTop, bottom: fillBot, in: n.frame)
                strokeCol.setStroke()
                path.lineWidth = 1.4
                path.stroke()

                let pStyle = NSMutableParagraphStyle()
                pStyle.alignment = .center
                let attr = NSAttributedString(string: n.label, attributes: [
                    .font: lblFont,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: pStyle
                ])
                let sz = attr.size()
                attr.draw(at: CGPoint(x: n.frame.midX - sz.width / 2, y: n.frame.midY - sz.height / 2))
            }

        case .sequence(let participants, let messages):
            let xById = Dictionary(uniqueKeysWithValues: participants.map { ($0.id, $0.x) })
            let hdrFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
            let msgFont = NSFont.systemFont(ofSize: 11, weight: .medium)
            let lineColor = NSColor.labelColor.withAlphaComponent(0.22)

            for (idx, p) in participants.enumerated() {
                let col = ChartPalette.series[idx % ChartPalette.series.count]
                let topBox = NSRect(x: p.x - p.width / 2, y: 14, width: p.width, height: 30)
                let boxPath = NSBezierPath(roundedRect: topBox, xRadius: 8, yRadius: 8)
                col.withAlphaComponent(light ? 0.13 : 0.23).setFill()
                boxPath.fill()
                col.withAlphaComponent(0.75).setStroke()
                boxPath.lineWidth = 1.3
                boxPath.stroke()

                let attr = NSAttributedString(string: p.label, attributes: [.font: hdrFont, .foregroundColor: NSColor.labelColor])
                let sz = attr.size()
                attr.draw(at: CGPoint(x: topBox.midX - sz.width / 2, y: topBox.midY - sz.height / 2))

                let life = NSBezierPath()
                life.move(to: CGPoint(x: p.x, y: 44))
                life.line(to: CGPoint(x: p.x, y: bounds.height - 14))
                life.setLineDash([4, 4], count: 2, phase: 0)
                lineColor.setStroke()
                life.stroke()
            }

            let arrowColor = NSColor.labelColor.withAlphaComponent(0.75)
            for (idx, m) in messages.enumerated() {
                guard let x1 = xById[m.from], let x2 = xById[m.to] else { continue }
                let y = 76 + CGFloat(idx) * 42
                let line = NSBezierPath()
                line.move(to: CGPoint(x: x1, y: y))
                line.line(to: CGPoint(x: x2, y: y))
                line.lineWidth = 1.6
                if m.dashed { line.setLineDash([5, 3], count: 2, phase: 0) }
                arrowColor.setStroke()
                line.stroke()

                let dir: CGFloat = x2 >= x1 ? 1 : -1
                let arr = NSBezierPath()
                arr.move(to: CGPoint(x: x2, y: y))
                arr.line(to: CGPoint(x: x2 - 7.5 * dir, y: y - 4.2))
                arr.line(to: CGPoint(x: x2 - 7.5 * dir, y: y + 4.2))
                arr.close()
                arrowColor.setFill()
                arr.fill()

                let attr = NSAttributedString(string: m.text, attributes: [.font: msgFont, .foregroundColor: NSColor.labelColor])
                let sz = attr.size()
                let pill = NSRect(x: (x1 + x2) / 2 - sz.width / 2 - 5, y: y - sz.height - 7, width: sz.width + 10, height: sz.height + 3)
                (light ? NSColor.white.withAlphaComponent(0.92) : NSColor.windowBackgroundColor.withAlphaComponent(0.92)).setFill()
                NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
                attr.draw(at: CGPoint(x: (x1 + x2) / 2 - sz.width / 2, y: y - sz.height - 5))
            }

        case .pie(_, let slices):
            let total = slices.reduce(0) { $0 + $1.value }
            guard total > 0 else { return }
            let radius: CGFloat = min(68, (bounds.height - 28) / 2)
            let center = CGPoint(x: 42 + radius, y: bounds.height / 2)
            var startAngle: CGFloat = -90

            for (idx, s) in slices.enumerated() {
                let sweep = CGFloat(s.value / total) * 360.0
                let col = ChartPalette.series[idx % ChartPalette.series.count]
                let wedge = NSBezierPath()
                wedge.move(to: center)
                wedge.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: startAngle + sweep, clockwise: false)
                wedge.close()
                col.setFill()
                wedge.fill()
                (light ? NSColor.white : NSColor.windowBackgroundColor).setStroke()
                wedge.lineWidth = 1.6
                wedge.stroke()
                startAngle += sweep
            }

            let innerR = radius * 0.52
            let hole = NSBezierPath(ovalIn: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))
            (light ? NSColor.white.withAlphaComponent(0.95) : NSColor.controlBackgroundColor).setFill()
            hole.fill()

            let legendX = center.x + radius + 28
            let startY = max(14, (bounds.height - CGFloat(slices.count) * 24) / 2)
            for (idx, s) in slices.enumerated() {
                let ly = startY + CGFloat(idx) * 24
                let col = ChartPalette.series[idx % ChartPalette.series.count]
                col.setFill()
                NSBezierPath(roundedRect: CGRect(x: legendX, y: ly + 3, width: 10, height: 10), xRadius: 3, yRadius: 3).fill()
                let pct = Int(round((s.value / total) * 100))
                let lAttr = NSAttributedString(string: "\(s.label) (\(pct)%)", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor])
                lAttr.draw(at: CGPoint(x: legendX + 18, y: ly))
            }

        case .xychart(_, let xLabels, let bars, let lineVals):
            let leftPad: CGFloat = 46
            let topPad: CGFloat = 20
            let botPad: CGFloat = 34
            let rightPad: CGFloat = 20
            let plotRect = CGRect(x: leftPad, y: topPad, width: max(100, bounds.width - leftPad - rightPad), height: max(80, bounds.height - topPad - botPad))
            let maxVal = max(1.0, max(bars.max() ?? 1.0, lineVals.max() ?? 1.0))
            let gridCol = NSColor.labelColor.withAlphaComponent(light ? 0.09 : 0.14)
            let tickFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)

            for s in 0...4 {
                let frac = CGFloat(s) / 4.0
                let y = plotRect.maxY - plotRect.height * frac
                let line = NSBezierPath()
                line.move(to: CGPoint(x: plotRect.minX, y: y))
                line.line(to: CGPoint(x: plotRect.maxX, y: y))
                if s > 0 { line.setLineDash([3, 3], count: 2, phase: 0) }
                gridCol.setStroke()
                line.lineWidth = s == 0 ? 1.2 : 0.8
                line.stroke()

                let attr = NSAttributedString(string: ChartPalette.formatNumber(maxVal * Double(frac)), attributes: [.font: tickFont, .foregroundColor: NSColor.tertiaryLabelColor])
                let sz = attr.size()
                attr.draw(at: CGPoint(x: plotRect.minX - sz.width - 6, y: y - sz.height / 2))
            }

            let n = max(1, xLabels.count)
            let groupW = plotRect.width / CGFloat(n)
            let barW = min(34, groupW * 0.56)

            for i in 0..<n {
                let cx = plotRect.minX + CGFloat(i) * groupW + groupW / 2
                if i < bars.count {
                    let bh = max(2, plotRect.height * CGFloat(max(0, bars[i]) / maxVal))
                    let bRect = CGRect(x: cx - barW / 2, y: plotRect.maxY - bh, width: barW, height: bh)
                    let bp = NSBezierPath(roundedRect: bRect, xRadius: 5, yRadius: 5)
                    ChartPalette.drawVerticalGradient(bp, top: ChartPalette.indigo, bottom: ChartPalette.indigo.withAlphaComponent(0.68), in: bRect)
                }
                let lAttr = NSAttributedString(string: xLabels[i], attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor])
                let lSz = lAttr.size()
                lAttr.draw(at: CGPoint(x: cx - lSz.width / 2, y: plotRect.maxY + 8))
            }

            if !lineVals.isEmpty {
                var pts: [CGPoint] = []
                for i in 0..<min(n, lineVals.count) {
                    let cx = plotRect.minX + CGFloat(i) * groupW + groupW / 2
                    let cy = plotRect.maxY - plotRect.height * CGFloat(max(0, lineVals[i]) / maxVal)
                    pts.append(CGPoint(x: cx, y: cy))
                }
                if !pts.isEmpty {
                    let lp = NSBezierPath()
                    lp.move(to: pts[0])
                    for i in 1..<pts.count {
                        let midX = (pts[i - 1].x + pts[i].x) / 2
                        lp.curve(to: pts[i], controlPoint1: CGPoint(x: midX, y: pts[i - 1].y), controlPoint2: CGPoint(x: midX, y: pts[i].y))
                    }
                    ChartPalette.emerald.setStroke()
                    lp.lineWidth = 2.4
                    lp.stroke()
                    for pt in pts {
                        let dot = NSBezierPath(ovalIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8))
                        (light ? NSColor.white : NSColor.windowBackgroundColor).setFill()
                        dot.fill()
                        ChartPalette.emerald.setStroke()
                        dot.lineWidth = 2
                        dot.stroke()
                    }
                }
            }

        case .gantt(_, let tasks):
            let labelW: CGFloat = min(230, max(165, bounds.width * 0.25))
            let rightPad: CGFloat = 22
            let trackW = max(140, bounds.width - labelW - rightPad)
            let maxEnd = max(1.0, tasks.map { $0.start + $0.duration }.max() ?? 1.0)
            let rowH: CGFloat = 36
            let gridCol = NSColor.labelColor.withAlphaComponent(light ? 0.08 : 0.13)

            // Vertical timeline gridlines
            for s in 0...4 {
                let x = labelW + trackW * CGFloat(s) / 4.0
                let gl = NSBezierPath()
                gl.move(to: CGPoint(x: x, y: 12))
                gl.line(to: CGPoint(x: x, y: bounds.height - 16))
                gl.setLineDash([3, 3], count: 2, phase: 0)
                gridCol.setStroke()
                gl.stroke()
            }

            for (idx, t) in tasks.enumerated() {
                let y = 16 + CGFloat(idx) * rowH
                let col: NSColor = {
                    switch t.status {
                    case "done":   return ChartPalette.emerald
                    case "active": return ChartPalette.indigo
                    case "crit":   return ChartPalette.rose
                    default:       return ChartPalette.violet
                    }
                }()

                let lAttr = NSAttributedString(string: t.label, attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.labelColor])
                lAttr.draw(in: CGRect(x: 12, y: y + 4, width: labelW - 18, height: 18))

                let bx = labelW + trackW * CGFloat(t.start / maxEnd)
                let bw = max(16, trackW * CGFloat(t.duration / maxEnd))
                let barRect = CGRect(x: bx, y: y + 3, width: bw, height: 20)
                let bp = NSBezierPath(roundedRect: barRect, xRadius: 6, yRadius: 6)
                ChartPalette.drawHorizontalGradient(bp, left: col.withAlphaComponent(0.75), right: col, in: barRect)

                let tagStr = t.status == "normal" ? t.section : t.status.uppercased()
                let tAttr = NSAttributedString(string: tagStr, attributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .bold), .foregroundColor: NSColor.white])
                let tSz = tAttr.size()
                if bw >= tSz.width + 10 {
                    tAttr.draw(at: CGPoint(x: barRect.midX - tSz.width / 2, y: barRect.midY - tSz.height / 2))
                }
            }

        case .quadrant(_, let xLeft, let xRight, let yBottom, let yTop, let qLabels, let points):
            let padX: CGFloat = 46
            let padTop: CGFloat = 24
            let padBot: CGFloat = 28
            let box = CGRect(x: padX, y: padTop, width: bounds.width - padX * 2, height: bounds.height - padTop - padBot)
            let halfW = box.width / 2
            let halfH = box.height / 2

            // Q2 (top-left), Q1 (top-right), Q3 (bottom-left), Q4 (bottom-right)
            let qRects: [(CGRect, String, NSColor)] = [
                (CGRect(x: box.minX + halfW, y: box.minY, width: halfW, height: halfH), qLabels[0], ChartPalette.indigo),
                (CGRect(x: box.minX, y: box.minY, width: halfW, height: halfH), qLabels[1], ChartPalette.emerald),
                (CGRect(x: box.minX, y: box.minY + halfH, width: halfW, height: halfH), qLabels[2], ChartPalette.amber),
                (CGRect(x: box.minX + halfW, y: box.minY + halfH, width: halfW, height: halfH), qLabels[3], ChartPalette.rose)
            ]

            for (r, lbl, col) in qRects {
                col.withAlphaComponent(light ? 0.065 : 0.11).setFill()
                NSBezierPath(rect: r).fill()
                let qAttr = NSAttributedString(string: lbl, attributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .bold), .foregroundColor: col.withAlphaComponent(0.85)])
                let qSz = qAttr.size()
                qAttr.draw(at: CGPoint(x: r.midX - qSz.width / 2, y: r.minY + 6))
            }

            let borderCol = NSColor.labelColor.withAlphaComponent(0.18)
            borderCol.setStroke()
            let outer = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
            outer.lineWidth = 1.2
            outer.stroke()

            let cross = NSBezierPath()
            cross.move(to: CGPoint(x: box.midX, y: box.minY))
            cross.line(to: CGPoint(x: box.midX, y: box.maxY))
            cross.move(to: CGPoint(x: box.minX, y: box.midY))
            cross.line(to: CGPoint(x: box.maxX, y: box.midY))
            cross.setLineDash([4, 3], count: 2, phase: 0)
            cross.stroke()

            let axisFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
            let ytAttr = NSAttributedString(string: "↑ \(yTop)", attributes: [.font: axisFont, .foregroundColor: NSColor.secondaryLabelColor])
            ytAttr.draw(at: CGPoint(x: box.midX - ytAttr.size().width / 2, y: 4))
            let ybAttr = NSAttributedString(string: "↓ \(yBottom)", attributes: [.font: axisFont, .foregroundColor: NSColor.secondaryLabelColor])
            ybAttr.draw(at: CGPoint(x: box.midX - ybAttr.size().width / 2, y: box.maxY + 6))

            let xlAttr = NSAttributedString(string: xLeft, attributes: [.font: axisFont, .foregroundColor: NSColor.secondaryLabelColor])
            xlAttr.draw(at: CGPoint(x: box.minX, y: box.maxY + 6))
            let xrAttr = NSAttributedString(string: xRight, attributes: [.font: axisFont, .foregroundColor: NSColor.secondaryLabelColor])
            xrAttr.draw(at: CGPoint(x: box.maxX - xrAttr.size().width, y: box.maxY + 6))

            for (idx, pt) in points.enumerated() {
                let px = box.minX + box.width * CGFloat(pt.x)
                let py = box.maxY - box.height * CGFloat(pt.y)
                let col = ChartPalette.series[idx % ChartPalette.series.count]

                col.withAlphaComponent(0.22).setFill()
                NSBezierPath(ovalIn: CGRect(x: px - 9, y: py - 9, width: 18, height: 18)).fill()
                col.setFill()
                NSBezierPath(ovalIn: CGRect(x: px - 5, y: py - 5, width: 10, height: 10)).fill()

                let pAttr = NSAttributedString(string: pt.label, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.labelColor])
                let pSz = pAttr.size()
                pAttr.draw(at: CGPoint(x: px - pSz.width / 2, y: max(box.minY + 18, py - pSz.height - 7)))
            }

        case .mindmap(let root):
            func drawSubtree(_ n: MindNode, depth: Int, branchColor: NSColor) {
                for (idx, c) in n.children.enumerated() {
                    let col = depth == 0 ? ChartPalette.series[idx % ChartPalette.series.count] : branchColor
                    let start = CGPoint(x: n.pos.x + n.size.width, y: n.pos.y)
                    let end = CGPoint(x: c.pos.x, y: c.pos.y)
                    let midX = (start.x + end.x) / 2
                    let curve = NSBezierPath()
                    curve.move(to: start)
                    curve.curve(to: end, controlPoint1: CGPoint(x: midX, y: start.y), controlPoint2: CGPoint(x: midX, y: end.y))
                    col.withAlphaComponent(0.65).setStroke()
                    curve.lineWidth = max(1.3, 2.4 - CGFloat(depth) * 0.4)
                    curve.stroke()
                    drawSubtree(c, depth: depth + 1, branchColor: col)
                }

                let rect = CGRect(x: n.pos.x, y: n.pos.y - n.size.height / 2, width: n.size.width, height: n.size.height)
                let col = depth == 0 ? ChartPalette.indigo : branchColor
                let path = NSBezierPath(roundedRect: rect, xRadius: depth == 0 ? rect.height / 2 : 8, yRadius: depth == 0 ? rect.height / 2 : 8)
                col.withAlphaComponent(depth == 0 ? 0.9 : (light ? 0.12 : 0.22)).setFill()
                path.fill()
                if depth > 0 {
                    col.withAlphaComponent(0.7).setStroke()
                    path.lineWidth = 1.2
                    path.stroke()
                }
                let attr = NSAttributedString(string: n.label, attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: depth == 0 ? .bold : .medium),
                    .foregroundColor: depth == 0 ? NSColor.white : NSColor.labelColor
                ])
                let sz = attr.size()
                attr.draw(at: CGPoint(x: rect.midX - sz.width / 2, y: rect.midY - sz.height / 2))
            }
            drawSubtree(root, depth: 0, branchColor: ChartPalette.indigo)

        case .fallback(let raw):
            let attr = NSAttributedString(string: raw, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ])
            attr.draw(in: bounds.insetBy(dx: 12, dy: 10))
        }
    }
}

final class ResponsiveVisualScrollView: NSScrollView {
    var onWidthChanged: ((CGFloat) -> Void)?
    private var lastReportedWidth: CGFloat = 0

    override func layout() {
        super.layout()
        let w = contentView.bounds.width
        if abs(w - lastReportedWidth) > 1.0 && w > 40 {
            lastReportedWidth = w
            onWidthChanged?(w)
        }
    }
}
