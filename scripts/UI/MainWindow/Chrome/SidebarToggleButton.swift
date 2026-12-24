import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

final class SidebarToggleButton: NSView {
    var onToggle: (() -> Void)?
    private let iconView = NSImageView()
    private var tracking: NSTrackingArea?
    private var isHovered = false
    private var isCollapsed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.image = makeSymbol("sidebar.left", pointSize: 13.5, weight: .medium, color: .secondaryLabelColor)
        addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 28),
            heightAnchor.constraint(equalToConstant: 24),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
        refreshAppearance()
    }

    private func refreshAppearance() {
        let col: NSColor = isHovered ? .labelColor : (isCollapsed ? .controlAccentColor : .secondaryLabelColor)
        iconView.image = makeSymbol("sidebar.left", pointSize: 13.5, weight: .medium, color: col)
        layer?.backgroundColor = isHovered
            ? NSColor.labelColor.withAlphaComponent(0.08).cgColor
            : NSColor.clear.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
    }

    override func mouseUp(with event: NSEvent) {
        refreshAppearance()
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onToggle?()
        }
    }
}
