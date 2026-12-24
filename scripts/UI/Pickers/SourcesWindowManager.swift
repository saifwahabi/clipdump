import Foundation
import AppKit
import UniformTypeIdentifiers
import Carbon
import QuartzCore

// MARK: - 12. Sources Window Manager (Apple Settings Style)

final class SourcesWindowManager: NSObject {
    static let shared = SourcesWindowManager()
    private var window: NSWindow?
    private var store: ClipboardSourceStore?

    func show(store: ClipboardSourceStore) {
        self.store = store
        store.load()
        let items = store.sortedSources()

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: min(580, max(280, items.count * 56 + 160))),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "Clipboard Sources"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.backgroundColor = .clear
        w.center()

        let glass = NSVisualEffectView(frame: w.contentView!.bounds)
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 18
        glass.layer?.masksToBounds = true
        glass.autoresizingMask = [.width, .height]

        let container = NSStackView(frame: glass.bounds)
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 16
        container.edgeInsets = NSEdgeInsets(top: 42, left: 26, bottom: 22, right: 26)
        container.autoresizingMask = [.width, .height]

        let headerLabel = NSTextField(labelWithString: "Clipboard Sources")
        headerLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        container.addArrangedSubview(headerLabel)

        let subLabel = NSTextField(labelWithString: "Manage applications authorized to route clipboard actions.")
        subLabel.font = NSFont.systemFont(ofSize: 12)
        subLabel.textColor = NSColor.secondaryLabelColor
        container.addArrangedSubview(subLabel)

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 408, height: 320))
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = 12
        scrollView.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.4).cgColor
        scrollView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.3).cgColor
        scrollView.layer?.borderWidth = 1
        scrollView.autoresizingMask = [.width, .height]

        let listStack = NSStackView(frame: NSRect(x: 0, y: 0, width: 388, height: max(80, items.count * 52)))
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 0

        for (idx, item) in items.enumerated() {
            let name = item.0
            let enabled = (item.1["enabled"] as? Bool) ?? true
            let count = (item.1["count"] as? Int) ?? 0

            let row = NSStackView(frame: NSRect(x: 0, y: 0, width: 388, height: 50))
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            row.edgeInsets = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)

            let iconView = NSImageView(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
            if #available(macOS 12.0, *) {
                iconView.image = NSWorkspace.shared.icon(for: .application)
            } else {
                iconView.image = NSImage(named: NSImage.multipleDocumentsName)
            }
            row.addArrangedSubview(iconView)

            let labelStack = NSStackView()
            labelStack.orientation = .vertical
            labelStack.alignment = .leading
            labelStack.spacing = 2

            let nameLbl = NSTextField(labelWithString: name)
            nameLbl.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            labelStack.addArrangedSubview(nameLbl)

            let countLbl = NSTextField(labelWithString: "\(count) actions captured")
            countLbl.font = NSFont.systemFont(ofSize: 11)
            countLbl.textColor = NSColor.secondaryLabelColor
            labelStack.addArrangedSubview(countLbl)
            row.addArrangedSubview(labelStack)

            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(spacer)

            let sw = NSSwitch()
            sw.state = enabled ? .on : .off
            sw.identifier = NSUserInterfaceItemIdentifier(name)
            sw.target = self
            sw.action = #selector(toggleSwitch(_:))
            row.addArrangedSubview(sw)

            listStack.addArrangedSubview(row)

            if idx < items.count - 1 {
                let sep = NSBox()
                sep.boxType = .separator
                listStack.addArrangedSubview(sep)
            }
        }

        scrollView.documentView = listStack
        container.addArrangedSubview(scrollView)

        let bottomRow = NSStackView()
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 10

        let enableAllBtn = NSButton(title: "Enable All", target: self, action: #selector(enableAll))
        let disableAllBtn = NSButton(title: "Disable All", target: self, action: #selector(disableAll))

        let spacerBottom = NSView()
        spacerBottom.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let doneBtn = NSButton(title: "Done", target: self, action: #selector(closeWindow))
        doneBtn.bezelStyle = .rounded
        doneBtn.keyEquivalent = "\r"

        bottomRow.addArrangedSubview(enableAllBtn)
        bottomRow.addArrangedSubview(disableAllBtn)
        bottomRow.addArrangedSubview(spacerBottom)
        bottomRow.addArrangedSubview(doneBtn)
        container.addArrangedSubview(bottomRow)

        glass.addSubview(container)
        w.contentView = glass
        self.window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func toggleSwitch(_ sender: NSSwitch) {
        guard let name = sender.identifier?.rawValue, let st = store else { return }
        st.setEnabled(name, sender.state == .on)
    }

    @objc func enableAll() {
        guard let st = store else { return }
        for item in st.sources { st.setEnabled(item.key, true) }
        show(store: st)
    }

    @objc func disableAll() {
        guard let st = store else { return }
        for item in st.sources { st.setEnabled(item.key, false) }
        show(store: st)
    }

    @objc func closeWindow() {
        window?.close()
    }
}
