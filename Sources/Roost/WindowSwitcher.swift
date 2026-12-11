import AppKit
import RoostCore

struct SwitcherEntry {
    let id: WindowID
    let appName: String
    let title: String
    let workspaceLabel: String
    let icon: NSImage?
}

/// Spotlight-style fuzzy window switcher across all workspaces.
final class WindowSwitcherPanel: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let searchField = NSTextField()
    private let tableView = NSTableView()
    private var allEntries: [SwitcherEntry] = []
    private var filtered: [SwitcherEntry] = []
    private var onSelect: ((WindowID) -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = true

        let container = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 520, height: 340))
        container.material = .hudWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 14
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        searchField.placeholderString = "Switch to window..."
        searchField.font = .systemFont(ofSize: 16, weight: .regular)
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.textColor = .labelColor
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("win"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.rowHeight = 36
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.doubleAction = #selector(confirmSelection)
        tableView.target = self

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(searchField)
        container.addSubview(divider)
        container.addSubview(scroll)
        contentView = container

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            searchField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            divider.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            divider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),

            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
    }

    override var canBecomeKey: Bool { true }

    func show(entries: [SwitcherEntry], onSelect: @escaping (WindowID) -> Void) {
        self.allEntries = entries
        self.filtered = entries
        self.onSelect = onSelect
        searchField.stringValue = ""
        tableView.reloadData()
        if !filtered.isEmpty { tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }

        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            let target = NSPoint(x: (f.midX - frame.width / 2).rounded(), y: (f.midY - frame.height / 2 + 60).rounded())
            setFrameOrigin(NSPoint(x: target.x, y: target.y - 10))
            alphaValue = 0
            makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            makeFirstResponder(searchField)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1
                animator().setFrameOrigin(target)
            }
        } else {
            makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            makeFirstResponder(searchField)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty {
            filtered = allEntries
        } else {
            filtered = allEntries.filter {
                $0.appName.lowercased().contains(q) || $0.title.lowercased().contains(q) || $0.workspaceLabel.lowercased().contains(q)
            }
        }
        tableView.reloadData()
        if !filtered.isEmpty { tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            let next = min(filtered.count - 1, max(0, tableView.selectedRow + 1))
            if !filtered.isEmpty { tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false); tableView.scrollRowToVisible(next) }
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            let prev = max(0, tableView.selectedRow - 1)
            if !filtered.isEmpty { tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false); tableView.scrollRowToVisible(prev) }
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            confirmSelection()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            orderOut(nil)
            return true
        }
        return false
    }

    @objc private func confirmSelection() {
        let row = tableView.selectedRow
        guard row >= 0, row < filtered.count else { orderOut(nil); return }
        let id = filtered[row].id
        orderOut(nil)
        onSelect?(id)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = filtered[row]
        let cell = NSView()
        let iconView = NSImageView(frame: NSRect(x: 8, y: 6, width: 22, height: 22))
        iconView.image = entry.icon
        let label = NSTextField(labelWithString: entry.title.isEmpty ? entry.appName : "\(entry.appName) — \(entry.title)")
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 38, y: 8, width: 370, height: 20)
        let badge = NSTextField(labelWithString: entry.workspaceLabel)
        badge.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        badge.textColor = .secondaryLabelColor
        badge.alignment = .right
        badge.frame = NSRect(x: 414, y: 9, width: 82, height: 18)
        cell.addSubview(iconView)
        cell.addSubview(label)
        cell.addSubview(badge)
        return cell
    }
}
