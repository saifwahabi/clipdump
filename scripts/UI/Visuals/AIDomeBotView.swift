import Foundation
import AppKit
import QuartzCore

final class AIDomeBotView: NSView {
    var routerState: RouterState = .normal {
        didSet {
            if oldValue != routerState {
                if routerState == .copied || routerState == .success {
                    triggerBlink()
                    bounceAmount = 1.0
                } else if routerState == .error {
                    shakeAmount = 1.0
                }
                needsDisplay = true
            }
        }
    }
    var onTap: (() -> Void)?

    private var animTimer: Timer?
    private var eyeOffset: CGPoint = .zero
    private var domeShift: CGPoint = .zero
    private var blinkProgress: CGFloat = 0.0
    private var isBlinking: Bool = false
    private var nextBlinkAt: TimeInterval = CACurrentMediaTime() + 2.8
    private var startTime: TimeInterval = CACurrentMediaTime()
    private var lastTickTime: TimeInterval = 0

    private var currentR: CGFloat = 0.28
    private var currentG: CGFloat = 0.58
    private var currentB: CGFloat = 1.0
    private var currentEyeR: CGFloat = 1.0
    private var currentEyeG: CGFloat = 1.0
    private var currentEyeB: CGFloat = 1.0
    private var bounceAmount: CGFloat = 0.0
    private var shakeAmount: CGFloat = 0.0
    private var isHovered: Bool = false
    private var hoverBoost: CGFloat = 0.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        syncInitialColors()
        startAnimationLoop()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.masksToBounds = true
        syncInitialColors()
        startAnimationLoop()
    }

    deinit {
        animTimer?.invalidate()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        triggerBlink()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    private func targetDomeColor(for state: RouterState) -> NSColor {
        if state == .paused {
            return NSColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1.0)
        }
        if state == .running {
            let pair = thinkingPulseColors()
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                return pair.low.blended(withFraction: 0.5, of: pair.high) ?? pair.low
            }
            let wave = CGFloat(0.5 + 0.5 * sin((CACurrentMediaTime() - startTime) * 4.0))
            return pair.low.blended(withFraction: wave, of: pair.high) ?? pair.low
        }
        return colorForState(state)
    }

    private func syncInitialColors() {
        if let c = targetDomeColor(for: routerState).usingColorSpace(.sRGB) {
            currentR = c.redComponent
            currentG = c.greenComponent
            currentB = c.blueComponent
        }
        let isWhite = (routerState == .paused)
        currentEyeR = isWhite ? 0.08 : 1.0
        currentEyeG = isWhite ? 0.10 : 1.0
        currentEyeB = isWhite ? 0.14 : 1.0
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        lastTickTime = 0
        if window == nil {
            animTimer?.invalidate()
            animTimer = nil
        } else if animTimer == nil {
            startAnimationLoop()
        }
    }

    func triggerBlink() {
        isBlinking = true
        blinkProgress = 0.0
    }

    override func mouseDown(with event: NSEvent) {
        triggerBlink()
        bounceAmount = 0.75
        onTap?()
    }

    private func startAnimationLoop() {
        animTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        animTimer = t
    }

    private func tick() {
        guard let win = window, win.isVisible, !isHiddenOrHasHiddenAncestor else { return }

        let now = CACurrentMediaTime()
        let rawDt = lastTickTime > 0 ? (now - lastTickTime) : (1.0 / 30.0)
        lastTickTime = now
        let dt = min(0.05, max(0.001, rawDt))

        let tc = targetDomeColor(for: routerState).usingColorSpace(.sRGB)
        let targetEyeVal: (CGFloat, CGFloat, CGFloat) = (routerState == .paused) ? (0.08, 0.10, 0.14) : (1.0, 1.0, 1.0)
        let domeColorDiff: CGFloat = tc.map {
            abs($0.redComponent - currentR) + abs($0.greenComponent - currentG) + abs($0.blueComponent - currentB)
        } ?? 0
        let eyeColorDiff: CGFloat =
            abs(targetEyeVal.0 - currentEyeR) + abs(targetEyeVal.1 - currentEyeG) + abs(targetEyeVal.2 - currentEyeB)
        let isColorAnimating = domeColorDiff > 0.003 || eyeColorDiff > 0.003

        // CPU load reduction: stay idle when window is in background unless easing color or running
        if !win.isKeyWindow && !isHovered && bounceAmount == 0 && shakeAmount == 0 && routerState != .running && !isColorAnimating {
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        // Frame-rate independent soft color easing
        if let tc = tc {
            if !reduceMotion && domeColorDiff > 0.003 {
                let colorEase = CGFloat(1.0 - exp(-dt * 5.0))
                currentR += (tc.redComponent - currentR) * colorEase
                currentG += (tc.greenComponent - currentG) * colorEase
                currentB += (tc.blueComponent - currentB) * colorEase
            } else {
                currentR = tc.redComponent
                currentG = tc.greenComponent
                currentB = tc.blueComponent
            }
        }

        if !reduceMotion && eyeColorDiff > 0.003 {
            let eyeEase = CGFloat(1.0 - exp(-dt * 6.0))
            currentEyeR += (targetEyeVal.0 - currentEyeR) * eyeEase
            currentEyeG += (targetEyeVal.1 - currentEyeG) * eyeEase
            currentEyeB += (targetEyeVal.2 - currentEyeB) * eyeEase
        } else {
            currentEyeR = targetEyeVal.0
            currentEyeG = targetEyeVal.1
            currentEyeB = targetEyeVal.2
        }

        bounceAmount *= 0.88
        if bounceAmount < 0.005 { bounceAmount = 0 }
        shakeAmount *= 0.86
        if shakeAmount < 0.005 { shakeAmount = 0 }
        hoverBoost += ((isHovered ? 1.0 : 0.0) - hoverBoost) * 0.16

        if isBlinking {
            blinkProgress += 0.16
            if blinkProgress >= 1.0 {
                isBlinking = false
                blinkProgress = 0.0
                let doubleBlink = Int.random(in: 0...4) == 0
                nextBlinkAt = now + (doubleBlink ? 0.22 : Double.random(in: 2.4...5.2))
            }
        } else if now >= nextBlinkAt {
            isBlinking = true
            blinkProgress = 0.0
        }

        var dirX: CGFloat = 0
        var dirY: CGFloat = 0
        let s = max(0.75, bounds.height / 84.0)
        if routerState == .running {
            let t = now - startTime
            dirX = CGFloat(sin(t * 2.6)) * 0.65
            dirY = 0.25
        } else if routerState != .paused {
            let mouseScreen = NSEvent.mouseLocation
            let localCenter = CGPoint(x: bounds.width - 48.0 * s, y: 26.0 * s)
            let winCenter = convert(localCenter, to: nil)
            let screenCenter = win.convertPoint(toScreen: winCenter)

            let dx = mouseScreen.x - screenCenter.x
            let dy = mouseScreen.y - screenCenter.y
            let dist = hypot(dx, dy)
            if dist > 0.001 {
                let norm = min(1.0, dist / (dist + 180.0))
                dirX = (dx / dist) * norm
                dirY = (dy / dist) * norm
            }
        }

        let targetEye = CGPoint(x: dirX * 8.5 * s, y: dirY * 5.5 * s)
        let targetShift = CGPoint(x: dirX * 2.6 * s, y: dirY * 1.8 * s)

        eyeOffset.x += (targetEye.x - eyeOffset.x) * 0.20
        eyeOffset.y += (targetEye.y - eyeOffset.y) * 0.20
        domeShift.x += (targetShift.x - domeShift.x) * 0.14
        domeShift.y += (targetShift.y - domeShift.y) * 0.14

        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let w = bounds.width
        let h = bounds.height
        let s = h / 84.0
        let now = CACurrentMediaTime()
        let breath = CGFloat(sin((now - startTime) * 2.0)) * 1.2 * s
        let bounceY = sin(bounceAmount * .pi) * 5.0 * s
        let shakeX = sin((now - startTime) * 44.0) * 4.0 * s * shakeAmount

        let baseColor = NSColor(srgbRed: currentR, green: currentG, blue: currentB, alpha: 1.0)
        let eyeFillColor = NSColor(srgbRed: currentEyeR, green: currentEyeG, blue: currentEyeB, alpha: 1.0)
        let cs = CGColorSpaceCreateDeviceRGB()

        // Dome rising smoothly from under the bottom edge (unclipped on the left)
        let cx = w - 42.0 * s + domeShift.x * 0.4 + shakeX
        let cy = -30.0 * s + domeShift.y * 0.4 + breath + bounceY + hoverBoost * 2.2 * s
        let r = 92.0 * s + hoverBoost * 1.2 * s
        let domeCenter = CGPoint(x: cx, y: cy)
        let domeRect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
        let domePath = NSBezierPath(ovalIn: domeRect)

        // Soft outer state aura (fits cleanly inside left edge)
        ctx.saveGState()
        let auraCols = [
            baseColor.withAlphaComponent(routerState == .paused ? 0.16 : 0.28).cgColor,
            baseColor.withAlphaComponent(0.0).cgColor
        ] as CFArray
        if let aura = CGGradient(colorsSpace: cs, colors: auraCols, locations: [0.0, 1.0]) {
            ctx.drawRadialGradient(aura, startCenter: domeCenter, startRadius: r * 0.85, endCenter: domeCenter, endRadius: r + 12 * s, options: [])
        }
        ctx.restoreGState()

        // Main vibrant dome gradient fill
        ctx.saveGState()
        domePath.addClip()

        let topBright = baseColor.blended(withFraction: routerState == .paused ? 0.55 : 0.34, of: .white)?.cgColor ?? baseColor.cgColor
        let midCol = baseColor.cgColor
        let deepCol = baseColor.blended(withFraction: routerState == .paused ? 0.10 : 0.22, of: .black)?.cgColor ?? baseColor.cgColor
        if let grad = CGGradient(colorsSpace: cs, colors: [topBright, midCol, deepCol] as CFArray, locations: [0.0, 0.55, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: cx - 22 * s, y: cy + r),
                end: CGPoint(x: cx + 36 * s, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // Translucent glossy sheen (startRadius: 0 avoids center pinhole dot)
        let sheenCols = [
            NSColor.white.withAlphaComponent(0.28).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor
        ] as CFArray
        if let sheen = CGGradient(colorsSpace: cs, colors: sheenCols, locations: [0.0, 1.0]) {
            ctx.drawRadialGradient(
                sheen,
                startCenter: CGPoint(x: cx - 10 * s, y: cy + r * 0.72),
                startRadius: 0,
                endCenter: CGPoint(x: cx - 10 * s, y: cy + r * 0.65),
                endRadius: r * 0.68,
                options: []
            )
        }

        // Crisp subtle rim highlight
        if routerState == .paused {
            NSColor.black.withAlphaComponent(0.14).setStroke()
        } else {
            NSColor.white.withAlphaComponent(0.28).setStroke()
        }
        domePath.lineWidth = 1.8 * s
        domePath.stroke()

        // Expressive eyes on the dome
        let rawOpenness: CGFloat = isBlinking ? max(0.08, 1.0 - 0.92 * sin(blinkProgress * .pi)) : 1.0
        let openness = routerState == .paused ? min(rawOpenness, 0.78) : rawOpenness

        let faceX = cx - 10.0 * s + domeShift.x * 0.55 + shakeX
        let faceY = 25.0 * s + domeShift.y * 0.55 + breath * 0.8 + bounceY + hoverBoost * 1.6 * s

        let leftCenter = CGPoint(x: faceX - 13.0 * s + eyeOffset.x, y: faceY + 3.2 * s + eyeOffset.y)
        let rightCenter = CGPoint(x: faceX + 13.5 * s + eyeOffset.x, y: faceY - 2.0 * s + eyeOffset.y)

        let eyeW: CGFloat = 8.4 * s
        let eyeH: CGFloat = max(2.4 * s, 21.5 * s * openness)
        let tilt = 0.24 - (eyeOffset.x / (22.0 * s)) * 0.14

        let rightTilt = -tilt
        ctx.setShadow(
            offset: CGSize(width: 0, height: -1 * s),
            blur: 5.0 * s,
            color: (routerState == .paused ? NSColor.clear : NSColor.black.withAlphaComponent(0.16)).cgColor
        )
        eyeFillColor.setFill()
        eyeFillColor.setStroke()

        for (idx, ec) in [leftCenter, rightCenter].enumerated() {
            let scaleFactor: CGFloat = idx == 0 ? 0.94 : 1.0
            let wScaled = eyeW * scaleFactor
            let hScaled = eyeH * scaleFactor
            let rScaled = min(wScaled, hScaled) / 2.0

            ctx.saveGState()
            ctx.translateBy(x: ec.x, y: ec.y)
            ctx.rotate(by: rightTilt)

            switch routerState {
            case .success:
                // Happy smiling arches
                if isBlinking {
                    let pillRect = CGRect(x: -wScaled / 2, y: -hScaled / 2, width: wScaled, height: hScaled)
                    NSBezierPath(roundedRect: pillRect, xRadius: rScaled, yRadius: rScaled).fill()
                } else {
                    let arc = NSBezierPath()
                    arc.lineWidth = 5.4 * s * scaleFactor
                    arc.lineCapStyle = .round
                    let span = 6.8 * s * scaleFactor
                    let lift = 7.4 * s * scaleFactor
                    arc.move(to: CGPoint(x: -span, y: -2.2 * s))
                    arc.curve(
                        to: CGPoint(x: span, y: -2.2 * s),
                        controlPoint1: CGPoint(x: -span * 0.45, y: lift),
                        controlPoint2: CGPoint(x: span * 0.45, y: lift)
                    )
                    arc.stroke()
                }

            case .error:
                // Angry inward-slanted brow eyes (\ /)
                let aw = 10.6 * s * scaleFactor
                let ah = max(2.4 * s, 14.5 * s * openness * scaleFactor)
                let br = min(aw, ah) * 0.45
                let outerTopY = ah * 0.52
                let innerTopY = isBlinking ? ah * 0.15 : ah * 0.05
                let leftTopY = (idx == 0) ? outerTopY : innerTopY
                let rightTopY = (idx == 0) ? innerTopY : outerTopY
                let botY = -ah * 0.48

                let angry = NSBezierPath()
                angry.move(to: CGPoint(x: -aw / 2, y: leftTopY))
                angry.line(to: CGPoint(x: aw / 2, y: rightTopY))
                angry.line(to: CGPoint(x: aw / 2, y: botY + br))
                angry.appendArc(withCenter: CGPoint(x: aw / 2 - br, y: botY + br), radius: br, startAngle: 0, endAngle: -90, clockwise: true)
                angry.line(to: CGPoint(x: -aw / 2 + br, y: botY))
                angry.appendArc(withCenter: CGPoint(x: -aw / 2 + br, y: botY + br), radius: br, startAngle: -90, endAngle: -180, clockwise: true)
                angry.close()
                angry.fill()

            case .running:
                // Focused cyan-teal pill eyes pulsing gently while command runs
                let pulse = 0.72 + 0.28 * CGFloat(0.5 + 0.5 * sin((now - startTime) * 5.2))
                let rw = wScaled * 1.06
                let rh = max(2.4 * s, hScaled * 0.78 * pulse)
                let rr = min(rw, rh) / 2.0
                let pillRect = CGRect(x: -rw / 2, y: -rh / 2, width: rw, height: rh)
                NSBezierPath(roundedRect: pillRect, xRadius: rr, yRadius: rr).fill()

            case .ignored:
                // Deadpan "whatever" flat-top half-lidded eyes
                let mw = 11.2 * s * scaleFactor
                let mh = max(2.2 * s, 10.5 * s * openness * scaleFactor)
                let br = min(mw, mh) * 0.48
                let topY = mh * 0.22
                let botY = -mh * 0.65

                let meh = NSBezierPath()
                meh.move(to: CGPoint(x: -mw / 2, y: topY))
                meh.line(to: CGPoint(x: mw / 2, y: topY))
                meh.line(to: CGPoint(x: mw / 2, y: botY + br))
                meh.appendArc(withCenter: CGPoint(x: mw / 2 - br, y: botY + br), radius: br, startAngle: 0, endAngle: -90, clockwise: true)
                meh.line(to: CGPoint(x: -mw / 2 + br, y: botY))
                meh.appendArc(withCenter: CGPoint(x: -mw / 2 + br, y: botY + br), radius: br, startAngle: -90, endAngle: -180, clockwise: true)
                meh.close()
                meh.fill()

            default:
                // Normal / Copied / Paused (black eyes on white dome)
                let pillRect = CGRect(x: -wScaled / 2, y: -hScaled / 2, width: wScaled, height: hScaled)
                NSBezierPath(roundedRect: pillRect, xRadius: rScaled, yRadius: rScaled).fill()
            }

            ctx.restoreGState()
        }

        ctx.restoreGState()
    }
}
