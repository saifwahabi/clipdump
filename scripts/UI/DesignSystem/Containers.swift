import Foundation
import AppKit
import QuartzCore

final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

func makeScrollableStackPane() -> (scroll: NSScrollView, stack: NSStackView) {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.wantsLayer = true
    scroll.contentView.wantsLayer = true

    let doc = FlippedDocumentView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    doc.wantsLayer = true
    scroll.documentView = doc

    let stack = NSStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 14
    stack.edgeInsets = NSEdgeInsets(top: 18, left: 28, bottom: 28, right: 28)
    doc.addSubview(stack)

    NSLayoutConstraint.activate([
        doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
        doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),

        stack.topAnchor.constraint(equalTo: doc.topAnchor),
        stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
        stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
        stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor)
    ])

    return (scroll, stack)
}

func makeGlassCardBox(highlighted: Bool = false, innerStack: NSStackView) -> NSBox {
    let light = isLightThemeActive()
    let box = NSBox()
    box.boxType = .custom
    box.cornerRadius = 13
    box.contentViewMargins = .zero
    if light {
        box.fillColor = highlighted
            ? NSColor(srgbRed: 0.94, green: 0.99, blue: 0.96, alpha: 0.96)
            : NSColor.white.withAlphaComponent(0.88)
        box.borderColor = highlighted
            ? NSColor.systemGreen.withAlphaComponent(0.38)
            : NSColor.black.withAlphaComponent(0.08)
    } else {
        box.fillColor = highlighted
            ? NSColor.systemGreen.withAlphaComponent(0.045)
            : NSColor.controlBackgroundColor.withAlphaComponent(0.52)
        box.borderColor = highlighted
            ? NSColor.systemGreen.withAlphaComponent(0.32)
            : NSColor.labelColor.withAlphaComponent(0.09)
    }
    box.borderWidth = highlighted ? 1.0 : 0.75
    box.wantsLayer = true
    box.canDrawConcurrently = true
    box.translatesAutoresizingMaskIntoConstraints = false

    innerStack.translatesAutoresizingMaskIntoConstraints = false
    if let content = box.contentView {
        content.addSubview(innerStack)
        NSLayoutConstraint.activate([
            innerStack.topAnchor.constraint(equalTo: content.topAnchor),
            innerStack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            innerStack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            innerStack.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
    }
    return box
}
