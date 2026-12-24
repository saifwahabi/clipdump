import Foundation
import AppKit
import QuartzCore
import UniformTypeIdentifiers

final class SidebarNavButton: NSView {
    private let bgBox = NSBox()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")

    var isSelected: Bool = false { didSet { updateAppearance() } }
    var onSelect: (() -> Void)?

    init(title: String, symbol: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
        heightAnchor.constraint(equalToConstant: 36).isActive = true

        bgBox.boxType = .custom
        bgBox.cornerRadius = 8
        bgBox.borderWidth = 0
        bgBox.contentViewMargins = .zero
        bgBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgBox)

        let row = NSStackView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.orientation = .horizontal
        row.spacing = 9
        row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 17).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 17).isActive = true
        iconView.image = makeSymbol(symbol, pointSize: 13.5, weight: .medium)
        row.addArrangedSubview(iconView)

        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        row.addArrangedSubview(titleLabel)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(spacer)

        badgeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        badgeLabel.textColor = .secondaryLabelColor
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeLabel.isHidden = true
        row.addArrangedSubview(badgeLabel)

        if let content = bgBox.contentView {
            content.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: content.topAnchor),
                row.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                row.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
        }

        NSLayoutConstraint.activate([
            bgBox.topAnchor.constraint(equalTo: topAnchor),
            bgBox.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgBox.trailingAnchor.constraint(equalTo: trailingAnchor),
            bgBox.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func mouseDown(with event: NSEvent) {
        onSelect?()
    }

    func setTitle(_ title: String) {
        titleLabel.stringValue = title
    }

    func setBadge(_ text: String?) {
        if let t = text, !t.isEmpty {
            badgeLabel.stringValue = t
            badgeLabel.isHidden = false
        } else {
            badgeLabel.isHidden = true
        }
    }

    private func updateAppearance() {
        if isSelected {
            bgBox.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.18)
            titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
            titleLabel.textColor = NSColor.labelColor
            if #available(macOS 11.0, *) {
                iconView.contentTintColor = NSColor.controlAccentColor
            }
        } else {
            bgBox.fillColor = .clear
            titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
            titleLabel.textColor = NSColor.secondaryLabelColor
            if #available(macOS 11.0, *) {
                iconView.contentTintColor = NSColor.secondaryLabelColor
            }
        }
    }

}
