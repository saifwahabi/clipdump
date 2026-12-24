import Foundation
import AppKit
import QuartzCore

final class TrayIconView: NSView {
    private let iconLayer = CALayer()
    private let pulseLayer = CALayer()
    private var lastKey: String = ""
    private var isPulsing = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        iconLayer.contentsGravity = .resizeAspect
        iconLayer.isOpaque = false
        pulseLayer.contentsGravity = .resizeAspect
        pulseLayer.isOpaque = false
        pulseLayer.opacity = 0
        layer?.addSublayer(iconLayer)
        layer?.addSublayer(pulseLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { return nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.frame = bounds
        pulseLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        iconLayer.contentsScale = scale
        pulseLayer.contentsScale = scale
    }

    func setThinkingPulse(canvasEdge: CGFloat) {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let pair = TrayIconCache.shared.pulsePair(canvasEdge: canvasEdge)
        let pulseKey = "thinking-pulse-\(Int(canvasEdge.rounded()))"
        guard !isPulsing || lastKey != pulseKey else { return }
        isPulsing = true
        lastKey = pulseKey

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if iconLayer.contents != nil {
            applyFadeTransition(to: iconLayer, duration: 0.22, key: "clipdump.iconFade")
        }
        iconLayer.contentsScale = scale
        iconLayer.contents = pair.low.image.layerContents(forContentsScale: scale)
        pulseLayer.contentsScale = scale
        pulseLayer.contents = pair.high.image.layerContents(forContentsScale: scale)
        pulseLayer.removeAnimation(forKey: "clipdump.thinkingOpacity")
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pulseLayer.opacity = 0.5
        } else {
            pulseLayer.opacity = 0.25
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = 0.25
            anim.toValue = 1.0
            anim.duration = 0.46
            anim.autoreverses = true
            anim.repeatCount = .infinity
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulseLayer.add(anim, forKey: "clipdump.thinkingOpacity")
        }
        CATransaction.commit()
    }

    func setIcon(_ image: NSImage, cacheKey: String, animated: Bool = true, duration: TimeInterval = 0.28) {
        let wasPulsing = isPulsing
        if isPulsing {
            isPulsing = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pulseLayer.removeAnimation(forKey: "clipdump.thinkingOpacity")
            pulseLayer.opacity = 0.0
            CATransaction.commit()
        }
        guard wasPulsing || cacheKey != lastKey || iconLayer.contents == nil else { return }
        let hadPrevious = iconLayer.contents != nil
        lastKey = cacheKey
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let newContents = image.layerContents(forContentsScale: scale)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animated && hadPrevious {
            applyFadeTransition(to: iconLayer, duration: duration, key: "clipdump.iconFade")
        }
        iconLayer.contentsScale = scale
        iconLayer.contents = newContents
        CATransaction.commit()
    }
}
