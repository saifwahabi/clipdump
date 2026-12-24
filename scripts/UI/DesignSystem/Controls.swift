import Foundation
import AppKit
import QuartzCore

final class ActionButton: NSButton {
    var onAction: (() -> Void)?
    override var title: String {
        didSet {
            if image != nil && !title.isEmpty && imagePosition == .imageOnly {
                imagePosition = .imageLeading
            }
        }
    }
    @objc func triggerAction() { onAction?() }
}

func makeActionButton(
    _ title: String,
    symbol: String? = nil,
    style: NSButton.BezelStyle = .rounded,
    controlSize: NSControl.ControlSize = .regular,
    accent: Bool = false,
    onAction: @escaping () -> Void
) -> ActionButton {
    let btn = ActionButton(title: title, target: nil, action: nil)
    btn.bezelStyle = style
    btn.controlSize = controlSize
    btn.onAction = onAction
    btn.target = btn
    btn.action = #selector(ActionButton.triggerAction)
    if accent {
        btn.keyEquivalent = "\r"
    }
    if let sym = symbol, let img = makeSymbol(sym, pointSize: controlSize == .small ? 11 : 13, weight: .medium) {
        btn.image = img
        btn.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
    }
    return btn
}

final class ActionSwitch: NSSwitch {
    var onToggle: ((Bool) -> Void)?
    @objc func triggerToggle() { onToggle?(state == .on) }
}

func makeActionSwitch(isOn: Bool, onToggle: @escaping (Bool) -> Void) -> ActionSwitch {
    let sw = ActionSwitch()
    sw.state = isOn ? .on : .off
    sw.onToggle = onToggle
    sw.target = sw
    sw.action = #selector(ActionSwitch.triggerToggle)
    return sw
}

final class ActionSegmentedControl: NSSegmentedControl {
    var onSegmentChanged: ((Int) -> Void)?
    @objc func triggerSegment() { onSegmentChanged?(selectedSegment) }
}
