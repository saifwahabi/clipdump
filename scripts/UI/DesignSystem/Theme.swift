import Foundation
import AppKit
import QuartzCore

let iconDefaultColor = NSColor.white
let iconPausedColor  = NSColor.white.withAlphaComponent(0.35)

enum RouterState: String {
    case normal   // Blue: Active monitoring (Default state)
    case paused   // White: Not active / standby
    case running  // Teal-Cyan (between blue & green): Running shell command
    case success  // Green: Action executed successfully on disk
    case copied   // Purple: Content copied to clipboard (read, filetree, grep, dump-src)
    case error    // Red: Action error / rejected
    case ignored  // Yellow: Not accepted / denied source / unrouted text

    var displayTitle: String {
        switch self {
        case .normal:  return "Watching"
        case .paused:  return "Paused"
        case .running: return "Running"
        case .success: return "Written"
        case .copied:  return "Copied"
        case .error:   return "Error"
        case .ignored: return "Ignored"
        }
    }
}

enum ActionColorChoice: String, Codable, CaseIterable {
    case cyan = "cyan"
    case blue = "blue"
    case purple = "purple"
    case emerald = "emerald"
    case amber = "amber"
    case coral = "coral"

    var displayTitle: String {
        switch self {
        case .cyan:    return L10n.t("Luminous Cyan-Teal", "Cyan-Turquoise Lumineux")
        case .blue:    return L10n.t("Electric Gemini Blue", "Bleu Électrique Gemini")
        case .purple:  return L10n.t("Radiant Purple", "Violet Rayonnant")
        case .emerald: return L10n.t("Emerald Green", "Vert Émeraude")
        case .amber:   return L10n.t("Amber Gold", "Or Ambré")
        case .coral:   return L10n.t("Coral Pink", "Rose Corail")
        }
    }

    var color: NSColor {
        switch self {
        case .cyan:    return NSColor(srgbRed: 0.14, green: 0.80, blue: 0.76, alpha: 1.0)
        case .blue:    return NSColor(srgbRed: 0.28, green: 0.58, blue: 1.00, alpha: 1.0)
        case .purple:  return NSColor(srgbRed: 0.74, green: 0.38, blue: 1.00, alpha: 1.0)
        case .emerald: return NSColor(srgbRed: 0.22, green: 0.86, blue: 0.48, alpha: 1.0)
        case .amber:   return NSColor(srgbRed: 1.00, green: 0.72, blue: 0.18, alpha: 1.0)
        case .coral:   return NSColor(srgbRed: 1.00, green: 0.38, blue: 0.48, alpha: 1.0)
        }
    }
}

func colorForState(_ state: RouterState) -> NSColor {
    switch state {
    case .normal:
        return NSColor(srgbRed: 0.28, green: 0.58, blue: 1.0, alpha: 1.0)  // Electric Gemini Blue (Default)
    case .paused:
        return NSColor(srgbRed: 0.82, green: 0.85, blue: 0.92, alpha: 1.0) // Luminous Silver-White (Standby)
    case .running:
        return CommandSettingsStore.shared.settings.actionColor.color       // Configurable Action Color
    case .success:
        return NSColor(srgbRed: 0.22, green: 0.86, blue: 0.48, alpha: 1.0) // Luminous Emerald Green (Disk Write)
    case .copied:
        return NSColor(srgbRed: 0.74, green: 0.38, blue: 1.0, alpha: 1.0)  // Radiant Purple (In Clipboard)
    case .error:
        return NSColor(srgbRed: 1.00, green: 0.28, blue: 0.32, alpha: 1.0) // Soft Ruby Red (Error)
    case .ignored:
        return NSColor(srgbRed: 1.00, green: 0.80, blue: 0.18, alpha: 1.0) // Radiant Amber Yellow (Ignored)
    }
}

func thinkingPulseColors() -> (low: NSColor, high: NSColor) {
    // Unmistakable greenish-blue pulse (aqua-teal <-> bright mint-emerald)
    let low = NSColor(srgbRed: 0.05, green: 0.78, blue: 0.85, alpha: 1.0)
    let high = NSColor(srgbRed: 0.14, green: 0.96, blue: 0.54, alpha: 1.0)
    return (low, high)
}

func applyFadeTransition(to layer: CALayer, duration: TimeInterval = 0.28, key: String = "clipdump.colorFade") {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    let transition = CATransition()
    transition.type = .fade
    transition.duration = duration
    transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    transition.isRemovedOnCompletion = true
    layer.add(transition, forKey: key)
}

func animateLayerBackground(_ layer: CALayer, to color: NSColor, duration: TimeInterval = 0.30) {
    layer.removeAnimation(forKey: "clipdump.bgPulse")
    let target = color.cgColor
    let current = layer.presentation()?.backgroundColor ?? layer.backgroundColor
    if current == target { return }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let from = current {
        let anim = CABasicAnimation(keyPath: "backgroundColor")
        anim.fromValue = from
        anim.toValue = target
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(anim, forKey: "clipdump.bgColor")
    }
    layer.backgroundColor = target
    CATransaction.commit()
}

func startLayerThinkingPulse(_ layer: CALayer) {
    let pair = thinkingPulseColors()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.backgroundColor = pair.low.cgColor
    layer.removeAnimation(forKey: "clipdump.bgColor")
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        let pulse = CABasicAnimation(keyPath: "backgroundColor")
        pulse.fromValue = pair.low.cgColor
        pulse.toValue = pair.high.cgColor
        pulse.duration = 0.46
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(pulse, forKey: "clipdump.bgPulse")
    }
    CATransaction.commit()
}

enum AppTheme: String, Codable {
    case light = "light"
    case dark = "dark"
    case system = "system"

    var displayTitle: String {
        switch self {
        case .light:  return L10n.t("Light", "Clair")
        case .dark:   return L10n.t("Dark", "Sombre")
        case .system: return L10n.t("Automatic (macOS)", "Automatique (macOS)")
        }
    }
}

func isLightThemeActive() -> Bool {
    switch CommandSettingsStore.shared.settings.theme {
    case .light:  return true
    case .dark:   return false
    case .system:
        let match = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        return match != .darkAqua
    }
}

func applyAppTheme() {
    let theme = CommandSettingsStore.shared.settings.theme
    let applyBlock = {
        let appearance: NSAppearance? = {
            switch theme {
            case .light:  return NSAppearance(named: .aqua)
            case .dark:   return NSAppearance(named: .darkAqua)
            case .system: return nil
            }
        }()
        NSApp.appearance = appearance
        for win in NSApp.windows {
            win.appearance = appearance
        }
    }
    if Thread.isMainThread {
        applyBlock()
    } else {
        DispatchQueue.main.async { applyBlock() }
    }
}
