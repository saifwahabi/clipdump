import Foundation
import AppKit
import QuartzCore

enum ChartPalette {
    static let indigo = NSColor(srgbRed: 0.25, green: 0.52, blue: 0.98, alpha: 1.0)
    static let emerald = NSColor(srgbRed: 0.16, green: 0.78, blue: 0.52, alpha: 1.0)
    static let violet = NSColor(srgbRed: 0.56, green: 0.36, blue: 0.96, alpha: 1.0)
    static let amber = NSColor(srgbRed: 0.96, green: 0.56, blue: 0.18, alpha: 1.0)
    static let teal = NSColor(srgbRed: 0.12, green: 0.74, blue: 0.82, alpha: 1.0)
    static let rose = NSColor(srgbRed: 0.94, green: 0.32, blue: 0.52, alpha: 1.0)
    static let sage = NSColor(srgbRed: 0.44, green: 0.76, blue: 0.26, alpha: 1.0)
    static let gold = NSColor(srgbRed: 0.88, green: 0.70, blue: 0.16, alpha: 1.0)

    static let series: [NSColor] = [indigo, emerald, violet, amber, teal, rose, sage, gold]

    static func color(named raw: String?, fallbackIndex: Int) -> NSColor {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty else {
            return series[abs(fallbackIndex) % series.count]
        }
        switch name {
        case "blue", "indigo":     return indigo
        case "green", "emerald":   return emerald
        case "purple", "violet":   return violet
        case "orange", "amber":    return amber
        case "teal", "cyan":       return teal
        case "red", "rose", "pink": return rose
        case "lime", "sage":       return sage
        case "yellow", "gold":     return gold
        default:                   return series[abs(fallbackIndex) % series.count]
        }
    }

    static func drawVerticalGradient(_ path: NSBezierPath, top: NSColor, bottom: NSColor, in rect: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else {
            top.setFill()
            path.fill()
            return
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        ctx.saveGState()
        path.addClip()
        if let grad = CGGradient(colorsSpace: cs, colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        ctx.restoreGState()
    }

    static func drawHorizontalGradient(_ path: NSBezierPath, left: NSColor, right: NSColor, in rect: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else {
            right.setFill()
            path.fill()
            return
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        ctx.saveGState()
        path.addClip()
        if let grad = CGGradient(colorsSpace: cs, colors: [left.cgColor, right.cgColor] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: rect.minX, y: rect.midY),
                end: CGPoint(x: rect.maxX, y: rect.midY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        ctx.restoreGState()
    }

    static func formatNumber(_ v: Double) -> String {
        if abs(v - round(v)) < 0.001 {
            return "\(Int(round(v)))"
        }
        return String(format: "%.1f", v)
    }
}

final class ChartBlockView: NSView {
    override var isFlipped: Bool { true }

    private struct Datum {
        let label: String
        let value: Double
        let maxValue: Double
        let valueText: String
        let delta: String
        let color: NSColor
    }

    private struct Series {
        let name: String
        let values: [Double]
        let color: NSColor
    }

    private enum ChartKind {
        case bar(horizontal: Bool, unit: String, labels: [String], series: [Series])
        case line(filled: Bool, unit: String, labels: [String], series: [Series])
        case pie(donut: Bool, unit: String, centerLabel: String, items: [Datum])
        case progress(unit: String, items: [Datum])
        case kpi(items: [Datum])
        case radar(labels: [String], maxValue: Double, series: [Series])
        case fallback(String)
    }

    private let source: String
    private var chart: ChartKind = .fallback("")
    private var computedSize = NSSize(width: 480, height: 200)

    private(set) var chartTitle: String = ""
    private(set) var kindBadge: String = "CHART"
    private(set) var symbolName: String = "chart.bar.xaxis"
    private(set) var accentColor: NSColor = ChartPalette.indigo

    init(source: String) {
        self.source = source
        super.init(frame: NSRect(x: 0, y: 0, width: 480, height: 200))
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
        switch chart {
        case .pie:
            return width < 400 ? max(computedSize.height, 260) : computedSize.height
        default:
            return computedSize.height
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    private func parseJSONObject(_ raw: String) -> [String: Any]? {
        let cleaned = raw.replacingOccurrences(of: #",\s*([}\]])"#, with: "$1", options: .regularExpression)
        if let data = cleaned.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] {
            return obj
        }
        return nil
    }

    private func asDouble(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String {
            let trimmed = s.trimmingCharacters(in: CharacterSet(charactersIn: "%$€ms "))
            return Double(trimmed)
        }
        return nil
    }

    private func parseAndLayout() {
        guard let obj = parseJSONObject(source) else {
            chart = .fallback(source)
            computedSize = NSSize(width: 460, height: max(90, CGFloat(source.components(separatedBy: "\n").count) * 18 + 26))
            return
        }

        let rawType = (obj["type"] as? String ?? "bar").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.chartTitle = (obj["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let unit = obj["unit"] as? String ?? ""
        let horizontalFlag = (obj["horizontal"] as? Bool) ?? false

        var parsedItems: [Datum] = []
        if let arr = obj["data"] as? [[String: Any]] ?? obj["items"] as? [[String: Any]] {
            for (idx, item) in arr.enumerated() {
                let lbl = (item["label"] as? String ?? item["name"] as? String ?? "Item \(idx + 1)")
                let rawVal = item["value"]
                let numVal = asDouble(rawVal) ?? 0
                let valStr = (rawVal as? String) ?? "\(ChartPalette.formatNumber(numVal))\(unit)"
                let maxVal = asDouble(item["max"]) ?? 100.0
                let delta = item["delta"] as? String ?? item["status"] as? String ?? ""
                let col = ChartPalette.color(named: item["color"] as? String, fallbackIndex: idx)
                parsedItems.append(Datum(label: lbl, value: numVal, maxValue: max(1, maxVal), valueText: valStr, delta: delta, color: col))
            }
        }

        var labels = (obj["labels"] as? [Any])?.map { "\($0)" } ?? []
        if parsedItems.isEmpty, let topVals = obj["values"] as? [Any], !topVals.isEmpty {
            for (idx, rawVal) in topVals.enumerated() {
                let lbl = idx < labels.count ? labels[idx] : "Item \(idx + 1)"
                let numVal = asDouble(rawVal) ?? 0
                let valStr = (rawVal as? String) ?? "\(ChartPalette.formatNumber(numVal))\(unit)"
                let col = ChartPalette.color(named: nil, fallbackIndex: idx)
                parsedItems.append(Datum(label: lbl, value: numVal, maxValue: 100.0, valueText: valStr, delta: "", color: col))
            }
        }

        var seriesList: [Series] = []
        if let sArr = obj["series"] as? [[String: Any]] {
            for (idx, sObj) in sArr.enumerated() {
                let sName = sObj["name"] as? String ?? "Series \(idx + 1)"
                let vals = (sObj["values"] as? [Any] ?? sObj["data"] as? [Any] ?? []).compactMap { asDouble($0) }
                let col = ChartPalette.color(named: sObj["color"] as? String, fallbackIndex: idx)
                if !vals.isEmpty {
                    seriesList.append(Series(name: sName, values: vals, color: col))
                }
            }
        }

        if seriesList.isEmpty && !parsedItems.isEmpty {
            labels = parsedItems.map { $0.label }
            seriesList = [Series(name: chartTitle.isEmpty ? "Value" : chartTitle, values: parsedItems.map { $0.value }, color: ChartPalette.indigo)]
        }

        switch rawType {
        case "kpi", "metrics", "stats":
            guard !parsedItems.isEmpty else { break }
            kindBadge = "KPI"
            symbolName = "gauge.with.dots.needle.67percent"
            accentColor = ChartPalette.emerald
            chart = .kpi(items: parsedItems)
            let cols = min(4, max(2, parsedItems.count))
            let rows = Int(ceil(Double(parsedItems.count) / Double(cols)))
            computedSize = NSSize(width: max(520, CGFloat(cols) * 155), height: CGFloat(rows) * 96 + 20)
            return

        case "progress", "bars", "readiness":
            guard !parsedItems.isEmpty else { break }
            kindBadge = "PROGRESS"
            symbolName = "chart.bar.fill"
            accentColor = ChartPalette.emerald
            chart = .progress(unit: unit, items: parsedItems)
            computedSize = NSSize(width: 520, height: CGFloat(parsedItems.count) * 48 + 24)
            return

        case "pie", "donut", "ring":
            guard !parsedItems.isEmpty else { break }
            let isDonut = (rawType != "pie")
            kindBadge = isDonut ? "DONUT" : "PIE"
            symbolName = "chart.pie.fill"
            accentColor = ChartPalette.violet
            let centerLbl = obj["center"] as? String ?? obj["centerLabel"] as? String ?? ""
            chart = .pie(donut: isDonut, unit: unit, centerLabel: centerLbl, items: parsedItems)
            computedSize = NSSize(width: 520, height: max(215, CGFloat(parsedItems.count) * 28 + 54))
            return

        case "line", "area", "trend":
            guard !seriesList.isEmpty, !labels.isEmpty else { break }
            let filled = (rawType == "area") || ((obj["fill"] as? Bool) ?? (rawType == "line"))
            kindBadge = rawType == "area" ? "AREA" : "LINE"
            symbolName = "chart.xyaxis.line"
            accentColor = ChartPalette.teal
            chart = .line(filled: filled, unit: unit, labels: labels, series: seriesList)
            let w = max(520, CGFloat(labels.count) * 86 + 96)
            computedSize = NSSize(width: w, height: seriesList.count > 1 ? 285 : 255)
            return

        case "radar", "spider":
            guard !seriesList.isEmpty, labels.count >= 3 else { break }
            kindBadge = "RADAR"
            symbolName = "hexagon.fill"
            accentColor = ChartPalette.violet
            let maxV = asDouble(obj["max"]) ?? max(1.0, seriesList.flatMap { $0.values }.max() ?? 10.0)
            chart = .radar(labels: labels, maxValue: maxV, series: seriesList)
            computedSize = NSSize(width: 520, height: 315)
            return

        case "bar", "hbar", "column":
            let isHoriz = horizontalFlag || (rawType == "hbar")
            guard !seriesList.isEmpty, !labels.isEmpty else { break }
            kindBadge = isHoriz ? "H-BAR" : "BAR"
            symbolName = "chart.bar.xaxis"
            accentColor = ChartPalette.indigo
            chart = .bar(horizontal: isHoriz, unit: unit, labels: labels, series: seriesList)
            if isHoriz {
                let rowH: CGFloat = 38
                computedSize = NSSize(width: 520, height: max(140, CGFloat(labels.count) * rowH + 30))
            } else {
                let groupCount = labels.count
                let w = max(520, CGFloat(groupCount) * CGFloat(max(96, seriesList.count * 34 + 36)) + 96)
                computedSize = NSSize(width: w, height: seriesList.count > 1 ? 285 : 255)
            }
            return

        default:
            break
        }

        chart = .fallback(source)
        computedSize = NSSize(width: 460, height: 110)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let light = isLightThemeActive()
        let gridCol = NSColor.labelColor.withAlphaComponent(light ? 0.09 : 0.14)
        let labelFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        let valFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)

        switch chart {
        case .kpi(let items):
            let cols = min(4, max(2, items.count))
            let gap: CGFloat = 14
            let pad: CGFloat = 10
            let cardW = (bounds.width - pad * 2 - CGFloat(cols - 1) * gap) / CGFloat(cols)
            let cardH: CGFloat = 82

            for (idx, item) in items.enumerated() {
                let c = idx % cols
                let r = idx / cols
                let rect = CGRect(
                    x: pad + CGFloat(c) * (cardW + gap),
                    y: pad + CGFloat(r) * (cardH + gap),
                    width: cardW,
                    height: cardH
                )
                let boxPath = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
                (light ? NSColor.white.withAlphaComponent(0.92) : NSColor.labelColor.withAlphaComponent(0.055)).setFill()
                boxPath.fill()
                item.color.withAlphaComponent(0.30).setStroke()
                boxPath.lineWidth = 1.0
                boxPath.stroke()

                // Left accent pill
                let barRect = CGRect(x: rect.minX + 10, y: rect.minY + 14, width: 4, height: rect.height - 28)
                item.color.setFill()
                NSBezierPath(roundedRect: barRect, xRadius: 2, yRadius: 2).fill()

                let lblAttr = NSAttributedString(string: item.label, attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor
                ])
                lblAttr.draw(at: CGPoint(x: rect.minX + 22, y: rect.minY + 13))

                let valAttr = NSAttributedString(string: item.valueText, attributes: [
                    .font: NSFont.systemFont(ofSize: 22, weight: .bold),
                    .foregroundColor: NSColor.labelColor
                ])
                valAttr.draw(at: CGPoint(x: rect.minX + 22, y: rect.minY + 36))

                if !item.delta.isEmpty {
                    let dAttr = NSAttributedString(string: item.delta, attributes: [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold),
                        .foregroundColor: item.color
                    ])
                    let dSz = dAttr.size()
                    let pillRect = CGRect(
                        x: rect.maxX - dSz.width - 24,
                        y: rect.minY + 41,
                        width: dSz.width + 12,
                        height: dSz.height + 5
                    )
                    item.color.withAlphaComponent(0.15).setFill()
                    NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6).fill()
                    dAttr.draw(at: CGPoint(x: pillRect.minX + 6, y: pillRect.minY + 2.5))
                }
            }

        case .progress(let unit, let items):
            let padX: CGFloat = 10
            let rowH: CGFloat = 42
            for (idx, item) in items.enumerated() {
                let y = 10 + CGFloat(idx) * rowH
                let pctRatio = max(0.0, min(1.0, item.value / item.maxValue))
                let lAttr = NSAttributedString(string: item.label, attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: NSColor.labelColor
                ])
                lAttr.draw(at: CGPoint(x: padX, y: y))

                let rightStr = item.delta.isEmpty
                    ? "\(ChartPalette.formatNumber(item.value))\(unit) / \(ChartPalette.formatNumber(item.maxValue))\(unit)"
                    : "\(ChartPalette.formatNumber(item.value))\(unit) · \(item.delta)"
                let rAttr = NSAttributedString(string: rightStr, attributes: [
                    .font: valFont,
                    .foregroundColor: item.color
                ])
                let rSz = rAttr.size()
                rAttr.draw(at: CGPoint(x: bounds.width - padX - rSz.width, y: y + 1))

                let trackRect = CGRect(x: padX, y: y + 20, width: bounds.width - padX * 2, height: 10)
                NSColor.labelColor.withAlphaComponent(light ? 0.07 : 0.12).setFill()
                NSBezierPath(roundedRect: trackRect, xRadius: 5, yRadius: 5).fill()

                let fillW = max(8, trackRect.width * CGFloat(pctRatio))
                let fillRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: fillW, height: trackRect.height)
                let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: 5, yRadius: 5)
                ChartPalette.drawHorizontalGradient(
                    fillPath,
                    left: item.color.withAlphaComponent(0.75),
                    right: item.color,
                    in: fillRect
                )
            }

        case .bar(let horizontal, let unit, let labels, let series):
            if horizontal {
                let values = series.first?.values ?? []
                let maxVal = max(1.0, values.max() ?? 1.0)
                let labelW: CGFloat = 120
                let rightPad: CGFloat = 58
                let trackW = max(100, bounds.width - labelW - rightPad - 18)
                let rowH: CGFloat = 32

                for (idx, lbl) in labels.enumerated() {
                    let val = idx < values.count ? values[idx] : 0
                    let col = series.count == 1 ? ChartPalette.series[idx % ChartPalette.series.count] : series[0].color
                    let y = 12 + CGFloat(idx) * rowH

                    let lAttr = NSAttributedString(string: lbl, attributes: [.font: labelFont, .foregroundColor: NSColor.labelColor])
                    lAttr.draw(in: CGRect(x: 10, y: y + 4, width: labelW - 8, height: 18))

                    let trackRect = CGRect(x: labelW, y: y + 5, width: trackW, height: 16)
                    NSColor.labelColor.withAlphaComponent(light ? 0.055 : 0.11).setFill()
                    NSBezierPath(roundedRect: trackRect, xRadius: 5, yRadius: 5).fill()

                    let bw = max(4, trackW * CGFloat(max(0, val) / maxVal))
                    let barRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: bw, height: trackRect.height)
                    let barPath = NSBezierPath(roundedRect: barRect, xRadius: 5, yRadius: 5)
                    ChartPalette.drawHorizontalGradient(barPath, left: col.withAlphaComponent(0.75), right: col, in: barRect)

                    let vAttr = NSAttributedString(string: "\(ChartPalette.formatNumber(val))\(unit)", attributes: [
                        .font: valFont,
                        .foregroundColor: NSColor.secondaryLabelColor
                    ])
                    vAttr.draw(at: CGPoint(x: trackRect.maxX + 8, y: y + 5))
                }
            } else {
                let topPad: CGFloat = series.count > 1 ? 34 : 18
                let leftPad: CGFloat = 46
                let rightPad: CGFloat = 18
                let botPad: CGFloat = 34
                let plotRect = CGRect(x: leftPad, y: topPad, width: max(100, bounds.width - leftPad - rightPad), height: max(80, bounds.height - topPad - botPad))

                if series.count > 1 {
                    drawSeriesLegend(series, y: 8)
                }

                let maxVal = max(1.0, series.flatMap { $0.values }.max() ?? 1.0)
                drawYGrid(in: plotRect, maxVal: maxVal, unit: unit, gridCol: gridCol)

                let groupCount = max(1, labels.count)
                let groupW = plotRect.width / CGFloat(groupCount)
                let sCount = max(1, series.count)
                let innerGap: CGFloat = 6
                let barW = min(56, max(14, (groupW * 0.56 - CGFloat(sCount - 1) * innerGap) / CGFloat(sCount)))

                for g in 0..<groupCount {
                    let totalGroupBarsW = CGFloat(sCount) * barW + CGFloat(sCount - 1) * innerGap
                    let groupStartX = plotRect.minX + CGFloat(g) * groupW + (groupW - totalGroupBarsW) / 2

                    for (sIdx, ser) in series.enumerated() {
                        let v = g < ser.values.count ? max(0, ser.values[g]) : 0
                        let bh = max(2, plotRect.height * CGFloat(v / maxVal))
                        let bx = groupStartX + CGFloat(sIdx) * (barW + innerGap)
                        let by = plotRect.maxY - bh
                        let bRect = CGRect(x: bx, y: by, width: barW, height: bh)
                        let col = series.count == 1 ? ChartPalette.series[g % ChartPalette.series.count] : ser.color

                        let path = NSBezierPath(roundedRect: bRect, xRadius: 6, yRadius: 6)
                        ChartPalette.drawVerticalGradient(path, top: col, bottom: col.withAlphaComponent(0.72), in: bRect)

                        if series.count == 1 || barW >= 18 {
                            let vAttr = NSAttributedString(string: "\(ChartPalette.formatNumber(v))\(unit)", attributes: [
                                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
                                .foregroundColor: NSColor.secondaryLabelColor
                            ])
                            let vSz = vAttr.size()
                            vAttr.draw(at: CGPoint(x: bRect.midX - vSz.width / 2, y: max(topPad - 14, by - vSz.height - 3)))
                        }
                    }

                    let xStyle = NSMutableParagraphStyle()
                    xStyle.alignment = .center
                    xStyle.lineBreakMode = .byTruncatingTail
                    let lAttr = NSAttributedString(string: labels[g], attributes: [
                        .font: labelFont,
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .paragraphStyle: xStyle
                    ])
                    let lRect = CGRect(
                        x: plotRect.minX + CGFloat(g) * groupW + 4,
                        y: plotRect.maxY + 8,
                        width: max(20, groupW - 8),
                        height: 18
                    )
                    lAttr.draw(in: lRect)
                }
            }

        case .line(let filled, let unit, let labels, let series):
            let topPad: CGFloat = series.count > 1 ? 34 : 18
            let leftPad: CGFloat = 46
            let rightPad: CGFloat = 22
            let botPad: CGFloat = 34
            let plotRect = CGRect(x: leftPad, y: topPad, width: max(100, bounds.width - leftPad - rightPad), height: max(80, bounds.height - topPad - botPad))

            if series.count > 1 {
                drawSeriesLegend(series, y: 8)
            }

            let allVals = series.flatMap { $0.values }
            let maxVal = max(1.0, allVals.max() ?? 1.0)
            drawYGrid(in: plotRect, maxVal: maxVal, unit: unit, gridCol: gridCol)

            let n = max(1, labels.count)
            let stepX = n > 1 ? plotRect.width / CGFloat(n - 1) : plotRect.width / 2

            for (idx, lbl) in labels.enumerated() {
                let x = n > 1 ? (plotRect.minX + CGFloat(idx) * stepX) : plotRect.midX
                let lAttr = NSAttributedString(string: lbl, attributes: [.font: labelFont, .foregroundColor: NSColor.secondaryLabelColor])
                let lSz = lAttr.size()
                lAttr.draw(at: CGPoint(x: x - lSz.width / 2, y: plotRect.maxY + 8))
            }

            for ser in series {
                var pts: [CGPoint] = []
                for idx in 0..<n {
                    let v = idx < ser.values.count ? max(0, ser.values[idx]) : 0
                    let x = n > 1 ? (plotRect.minX + CGFloat(idx) * stepX) : plotRect.midX
                    let y = plotRect.maxY - plotRect.height * CGFloat(v / maxVal)
                    pts.append(CGPoint(x: x, y: y))
                }
                guard !pts.isEmpty else { continue }

                let linePath = NSBezierPath()
                linePath.move(to: pts[0])
                for i in 1..<pts.count {
                    let midX = (pts[i - 1].x + pts[i].x) / 2
                    linePath.curve(
                        to: pts[i],
                        controlPoint1: CGPoint(x: midX, y: pts[i - 1].y),
                        controlPoint2: CGPoint(x: midX, y: pts[i].y)
                    )
                }

                if filled && pts.count >= 2 {
                    let areaPath = linePath.copy() as! NSBezierPath
                    areaPath.line(to: CGPoint(x: pts.last!.x, y: plotRect.maxY))
                    areaPath.line(to: CGPoint(x: pts.first!.x, y: plotRect.maxY))
                    areaPath.close()
                    ChartPalette.drawVerticalGradient(
                        areaPath,
                        top: ser.color.withAlphaComponent(light ? 0.24 : 0.30),
                        bottom: ser.color.withAlphaComponent(0.01),
                        in: plotRect
                    )
                }

                ser.color.setStroke()
                linePath.lineWidth = 2.4
                linePath.lineJoinStyle = .round
                linePath.stroke()

                for (idx, pt) in pts.enumerated() {
                    let outer = NSBezierPath(ovalIn: CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9))
                    (light ? NSColor.white : NSColor.windowBackgroundColor).setFill()
                    outer.fill()
                    ser.color.setStroke()
                    outer.lineWidth = 2.2
                    outer.stroke()

                    if series.count == 1 && idx < ser.values.count {
                        let vAttr = NSAttributedString(string: "\(ChartPalette.formatNumber(ser.values[idx]))\(unit)", attributes: [
                            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold),
                            .foregroundColor: NSColor.secondaryLabelColor
                        ])
                        let vSz = vAttr.size()
                        vAttr.draw(at: CGPoint(x: pt.x - vSz.width / 2, y: max(topPad - 12, pt.y - vSz.height - 6)))
                    }
                }
            }

        case .pie(let donut, let unit, let centerLabel, let items):
            let total = items.reduce(0.0) { $0 + max(0, $1.value) }
            guard total > 0 else { return }
            let stacked = bounds.width < 400
            let groupW = min(bounds.width - 24, 620)
            let groupX = (bounds.width - groupW) / 2
            let radius: CGFloat = stacked
                ? min(64, max(38, (bounds.width - 60) / 3.4))
                : min(82, max(44, (bounds.height - 30) / 2))
            let center = stacked
                ? CGPoint(x: bounds.width / 2, y: radius + 16)
                : CGPoint(x: groupX + radius + 12, y: bounds.height / 2)
            var startAngle: CGFloat = -90

            for item in items {
                let val = max(0, item.value)
                let sweep = CGFloat(val / total) * 360.0
                let wedge = NSBezierPath()
                wedge.move(to: center)
                wedge.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: startAngle + sweep, clockwise: false)
                wedge.close()
                item.color.setFill()
                wedge.fill()
                (light ? NSColor.white : NSColor.windowBackgroundColor).setStroke()
                wedge.lineWidth = 1.8
                wedge.stroke()
                startAngle += sweep
            }

            if donut {
                let innerR = radius * 0.58
                let hole = NSBezierPath(ovalIn: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))
                (light ? NSColor.white.withAlphaComponent(0.95) : NSColor.controlBackgroundColor).setFill()
                hole.fill()

                let cText = centerLabel.isEmpty ? "\(ChartPalette.formatNumber(total))\(unit)" : centerLabel
                let cAttr = NSAttributedString(string: cText, attributes: [
                    .font: NSFont.systemFont(ofSize: radius < 56 ? 12.5 : 15, weight: .bold),
                    .foregroundColor: NSColor.labelColor
                ])
                let cSz = cAttr.size()
                cAttr.draw(at: CGPoint(x: center.x - cSz.width / 2, y: center.y - cSz.height / 2))
            }

            let legendX = stacked ? max(16, groupX + 8) : (center.x + radius + 28)
            let legendRight = groupX + groupW - 8
            let rowStep: CGFloat = stacked ? 22 : 26
            let startY = stacked
                ? (center.y + radius + 18)
                : max(14, (bounds.height - CGFloat(items.count) * rowStep) / 2)
            for (idx, item) in items.enumerated() {
                let ly = startY + CGFloat(idx) * rowStep
                if ly + 18 > bounds.height { break }
                item.color.setFill()
                NSBezierPath(roundedRect: CGRect(x: legendX, y: ly + 3, width: 11, height: 11), xRadius: 3.5, yRadius: 3.5).fill()

                let pct = Int(round((max(0, item.value) / total) * 100))
                let valStr = "\(ChartPalette.formatNumber(item.value))\(unit) (\(pct)%)"
                let vAttr = NSAttributedString(string: valStr, attributes: [
                    .font: valFont,
                    .foregroundColor: NSColor.secondaryLabelColor
                ])
                let vSz = vAttr.size()
                vAttr.draw(at: CGPoint(x: max(legendX + 100, legendRight - vSz.width), y: ly + 1))

                let maxLblW = max(50, (max(legendX + 100, legendRight - vSz.width)) - (legendX + 24))
                let lblStyle = NSMutableParagraphStyle()
                lblStyle.lineBreakMode = .byTruncatingTail
                let lblAttr = NSAttributedString(string: item.label, attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: lblStyle
                ])
                lblAttr.draw(in: CGRect(x: legendX + 20, y: ly, width: maxLblW, height: 18))
            }

        case .radar(let labels, let maxValue, let series):
            let topPad: CGFloat = series.count > 1 ? 32 : 14
            if series.count > 1 {
                drawSeriesLegend(series, y: 8)
            }
            let n = labels.count
            let radius = min(104, (bounds.height - topPad - 38) / 2)
            let center = CGPoint(x: bounds.width / 2, y: topPad + (bounds.height - topPad) / 2 + 4)

            // Concentric webs (4 rings)
            for ring in 1...4 {
                let rr = radius * CGFloat(ring) / 4.0
                let poly = NSBezierPath()
                for i in 0..<n {
                    let ang = -CGFloat.pi / 2 + (2 * .pi * CGFloat(i)) / CGFloat(n)
                    let pt = CGPoint(x: center.x + cos(ang) * rr, y: center.y + sin(ang) * rr)
                    if i == 0 { poly.move(to: pt) } else { poly.line(to: pt) }
                }
                poly.close()
                gridCol.setStroke()
                poly.lineWidth = 1.0
                poly.stroke()
            }

            // Axis spokes + labels
            for i in 0..<n {
                let ang = -CGFloat.pi / 2 + (2 * .pi * CGFloat(i)) / CGFloat(n)
                let edgePt = CGPoint(x: center.x + cos(ang) * radius, y: center.y + sin(ang) * radius)
                let spoke = NSBezierPath()
                spoke.move(to: center)
                spoke.line(to: edgePt)
                gridCol.setStroke()
                spoke.lineWidth = 1.0
                spoke.stroke()

                let lblPt = CGPoint(x: center.x + cos(ang) * (radius + 18), y: center.y + sin(ang) * (radius + 16))
                let attr = NSAttributedString(string: labels[i], attributes: [.font: labelFont, .foregroundColor: NSColor.labelColor])
                let sz = attr.size()
                attr.draw(at: CGPoint(x: lblPt.x - sz.width / 2, y: lblPt.y - sz.height / 2))
            }

            // Series polygons
            for ser in series {
                let poly = NSBezierPath()
                var pts: [CGPoint] = []
                for i in 0..<n {
                    let v = i < ser.values.count ? max(0, min(maxValue, ser.values[i])) : 0
                    let r = radius * CGFloat(v / maxValue)
                    let ang = -CGFloat.pi / 2 + (2 * .pi * CGFloat(i)) / CGFloat(n)
                    let pt = CGPoint(x: center.x + cos(ang) * r, y: center.y + sin(ang) * r)
                    pts.append(pt)
                    if i == 0 { poly.move(to: pt) } else { poly.line(to: pt) }
                }
                poly.close()
                ser.color.withAlphaComponent(0.18).setFill()
                poly.fill()
                ser.color.setStroke()
                poly.lineWidth = 2.0
                poly.stroke()

                for pt in pts {
                    ser.color.setFill()
                    NSBezierPath(ovalIn: CGRect(x: pt.x - 3.2, y: pt.y - 3.2, width: 6.4, height: 6.4)).fill()
                }
            }

        case .fallback(let raw):
            let attr = NSAttributedString(string: raw, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ])
            attr.draw(in: bounds.insetBy(dx: 12, dy: 10))
        }
    }

    private func drawSeriesLegend(_ series: [Series], y: CGFloat) {
        var x: CGFloat = 14
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        for ser in series {
            ser.color.setFill()
            NSBezierPath(roundedRect: CGRect(x: x, y: y + 3, width: 9, height: 9), xRadius: 3, yRadius: 3).fill()
            let attr = NSAttributedString(string: ser.name, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
            attr.draw(at: CGPoint(x: x + 14, y: y))
            x += 14 + attr.size().width + 14
        }
    }

    private func drawYGrid(in plotRect: CGRect, maxVal: Double, unit: String, gridCol: NSColor) {
        let tickFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        let steps = 4
        for s in 0...steps {
            let frac = CGFloat(s) / CGFloat(steps)
            let y = plotRect.maxY - plotRect.height * frac
            let line = NSBezierPath()
            line.move(to: CGPoint(x: plotRect.minX, y: y))
            line.line(to: CGPoint(x: plotRect.maxX, y: y))
            if s > 0 { line.setLineDash([3, 3], count: 2, phase: 0) }
            gridCol.setStroke()
            line.lineWidth = s == 0 ? 1.2 : 0.8
            line.stroke()

            let val = maxVal * Double(frac)
            let attr = NSAttributedString(string: "\(ChartPalette.formatNumber(val))\(unit)", attributes: [
                .font: tickFont,
                .foregroundColor: NSColor.tertiaryLabelColor
            ])
            let sz = attr.size()
            attr.draw(at: CGPoint(x: plotRect.minX - sz.width - 6, y: y - sz.height / 2))
        }
    }
}
