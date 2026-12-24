import Foundation
import AppKit
import QuartzCore

final class TrayIconCache {
    static let shared = TrayIconCache()
    private var cache: [String: NSImage] = [:]
    private let queue = DispatchQueue(label: "clipdump.icon.cache")

    func entry(for color: NSColor, keyPrefix: String, canvasEdge: CGFloat = 18) -> (key: String, image: NSImage) {
        let edgeKey = Int(canvasEdge.rounded())
        let key: String
        if let rgb = color.usingColorSpace(.sRGB) {
            key = "\(keyPrefix)-\(edgeKey)-\(Int(rgb.redComponent * 1000))-\(Int(rgb.greenComponent * 1000))-\(Int(rgb.blueComponent * 1000))"
        } else {
            key = "\(keyPrefix)-\(edgeKey)"
        }
        let img = queue.sync { () -> NSImage in
            if let existing = cache[key] { return existing }
            let rendered = makeLuminousTrayIcon(color: color, canvasEdge: canvasEdge)
            cache[key] = rendered
            return rendered
        }
        return (key, img)
    }

    func entry(for state: RouterState, canvasEdge: CGFloat = 18) -> (key: String, image: NSImage) {
        return entry(for: colorForState(state), keyPrefix: state.rawValue, canvasEdge: canvasEdge)
    }

    func pulsePair(canvasEdge: CGFloat = 18) -> (low: (key: String, image: NSImage), high: (key: String, image: NSImage)) {
        let pair = thinkingPulseColors()
        return (
            entry(for: pair.low, keyPrefix: "pulse-low", canvasEdge: canvasEdge),
            entry(for: pair.high, keyPrefix: "pulse-high", canvasEdge: canvasEdge)
        )
    }

    func icon(for state: RouterState, canvasEdge: CGFloat = 18) -> NSImage {
        return entry(for: state, canvasEdge: canvasEdge).image
    }

    func clear() {
        queue.sync { cache.removeAll() }
    }
}

func makeLuminousTrayIcon(color: NSColor, canvasEdge: CGFloat = 18) -> NSImage {
    let canvasSize = NSSize(width: canvasEdge, height: canvasEdge)
    let img = NSImage(size: canvasSize, flipped: false) { rect in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        let s = rect.width / 18.0

        // Filled clipboard board
        let boardRect = CGRect(x: 3.5 * s, y: 1.8 * s, width: 11.0 * s, height: 12.6 * s)
        let board = CGPath(roundedRect: boardRect, cornerWidth: 2.0 * s, cornerHeight: 2.0 * s, transform: nil)

        // Cutout gap separating the top clip from the board
        let cutoutRect = CGRect(x: 5.3 * s, y: 12.6 * s, width: 7.4 * s, height: 3.2 * s)
        let cutout = CGPath(roundedRect: cutoutRect, cornerWidth: 1.4 * s, cornerHeight: 1.4 * s, transform: nil)

        // Top clipboard clip tab
        let clipRect = CGRect(x: 6.2 * s, y: 13.5 * s, width: 5.6 * s, height: 2.5 * s)
        let clipPath = CGPath(roundedRect: clipRect, cornerWidth: 1.1 * s, cornerHeight: 1.1 * s, transform: nil)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let topColor = color.blended(withFraction: 0.30, of: .white)?.cgColor ?? color.cgColor
        let bottomColor = color.blended(withFraction: 0.12, of: .black)?.cgColor ?? color.cgColor
        let grad = CGGradient(colorsSpace: colorSpace, colors: [topColor, bottomColor] as CFArray, locations: [0.0, 1.0])

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 2.4 * s, color: color.withAlphaComponent(0.55).cgColor)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)

        ctx.saveGState()
        ctx.addPath(board)
        ctx.clip()
        if let grad = grad {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 9 * s, y: 16.0 * s), end: CGPoint(x: 9 * s, y: 1.8 * s), options: [])
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setBlendMode(.destinationOut)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.addPath(cutout)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()
        if let grad = grad {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 9 * s, y: 16.0 * s), end: CGPoint(x: 9 * s, y: 1.8 * s), options: [])
        }
        ctx.restoreGState()

        ctx.endTransparencyLayer()
        ctx.restoreGState()
        return true
    }
    img.isTemplate = false
    return img
}
