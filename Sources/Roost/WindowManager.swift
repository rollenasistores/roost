import AppKit
import ApplicationServices
import RoostCore

final class ManagedWindow {
    let id: WindowID
    let element: AXUIElement
    let app: AXUIElement
    let pid: pid_t
    let appName: String
    let bundleID: String
    var workspace: Int
    var floating: Bool
    /// False while the window is minimized, its app is hidden, or it is on another macOS Space.
    var present = true
    /// True while Roost has pushed the window off screen because its workspace is not showing.
    var parked = false
    /// The frame Roost last asked for.
    var target: CGRect?
    /// The frame the window took in answer, which differs when the app has a minimum size.
    var applied: CGRect?
    /// Where a floating window sits when its workspace is showing.
    var floatFrame: CGRect?

    init(id: WindowID, element: AXUIElement, app: AXUIElement, pid: pid_t, appName: String, bundleID: String, workspace: Int, floating: Bool) {
        self.id = id; self.element = element; self.app = app; self.pid = pid
        self.appName = appName; self.bundleID = bundleID; self.workspace = workspace; self.floating = floating
    }
}

/// Tracks every window, decides which workspace it belongs to and where it goes on screen.
/// Everything here runs on the main thread.
final class WindowManager {
    var config = Config() {
        didSet {
            guard running, config != oldValue else { return }
            applyLayout(force: true)
            refresh()
        }
    }
    /// Called after anything the menu bar item shows may have changed.
    var onChange: (() -> Void)?

    private(set) var running = false
    private(set) var windows: [WindowID: ManagedWindow] = [:]
    private(set) var workspaces: [Int: Workspace] = [:]
    private(set) var focusedWorkspace = 1
    private var visible: [CGDirectDisplayID: Int] = [:]
    private var previousWorkspace = 1
    private var activeFocus: WindowID?
    private var lastSystemFocus: WindowID?
    private var suppressFocusUntil = Date.distantPast
    /// Windows Roost itself focused a moment ago, and when.
    private var ownFocus: [WindowID: Date] = [:]
    private var ignored = Set<WindowID>()
    private var observers: [pid_t: AppObserver] = [:]
    private var pending: DispatchWorkItem?
    private var timer: Timer?
    private var dragging: WindowID?
    private var mouseMonitor: Any?
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var restored: [WindowID: (order: Int, saved: SavedWindow)] = [:]
    private var lastSaved = Data()
    private let border = BorderWindow()
    private let switcher = WindowSwitcherPanel()
    private var ipc: IPCServer?
    private var modDrag: ModMouseDrag?
    /// Windows currently held in the special scratchpad workspace (workspace 0).
    private var scratchpad: [WindowID] = []
    private var scratchpadVisible = false

    var visibleNumbers: Set<Int> { Set(visible.values) }
    var occupied: [Int] { workspaces.values.filter { !$0.isEmpty }.map(\.number).sorted() }

    // MARK: Starting and stopping

    func start() {
        guard !running else { return }
        running = true
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.15)
        workspaces = Dictionary(uniqueKeysWithValues: (1...Config.workspaceCount).map {
            let ws = Workspace(number: $0)
            ws.layout = config.defaultLayout
            ws.masterRatio = config.masterRatio
            return ($0, ws)
        })
        loadState()

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            tokens.append((workspaceCenter, workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.scheduleReconcile() }))
        }
        let center = NotificationCenter.default
        tokens.append((center, center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.scheduleReconcile() }))
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in self?.mouseUp() }
        // Notifications cover nearly everything; this rare fallback catches what an app forgot to announce.
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.reconcile() }
        ipc = IPCServer { [weak self] cmd in self?.handleIPC(cmd) ?? "error: stopped" }
        ipc?.start()
        modDrag = ModMouseDrag(manager: self)
        modDrag?.start()

        reconcile()
        restored = [:]
        Log.write("started: \(windows.count) windows on \(Display.all.count) display(s)")
    }

    /// Puts every hidden window back on screen and lets go of all of them.
    func stop() {
        guard running else { return }
        saveState()
        let displays = Display.all
        var offset: CGFloat = 0
        for window in windows.values where window.parked {
            if let frame = window.floatFrame, window.floating {
                window.element.setPosition(frame.origin)
            } else if let area = displays.first?.area {
                window.element.setPosition(CGPoint(x: area.minX + 40 + offset, y: area.minY + 40 + offset))
                offset += 28
            }
        }
        running = false
        border.hide()
        pending?.cancel()
        ipc?.stop()
        ipc = nil
        modDrag?.stop()
        modDrag = nil
        scratchpad = []
        scratchpadVisible = false
        timer?.invalidate()
        timer = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        for (center, token) in tokens { center.removeObserver(token) }
        tokens = []
        observers = [:]
        windows = [:]
        ignored = []
        activeFocus = nil
        dragging = nil
        onChange?()
        Log.write("stopped")
    }

    // MARK: Keeping up with the system

    func handle(_ notification: String, element: AXUIElement) {
        guard running else { return }
        if notification == kAXWindowMovedNotification || notification == kAXWindowResizedNotification {
            geometryChanged(element)
        } else {
            scheduleReconcile()
        }
    }

    func scheduleReconcile(after delay: TimeInterval = 0.08) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reconcile() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Compares what Roost knows with the windows that exist right now, then lays out what changed.
    func reconcile() {
        guard running, AXIsProcessTrusted() else { return }
        syncDisplays()
        let onScreen = windowIDs(.optionOnScreenOnly)
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != getpid()
        }
        let pids = Set(apps.map(\.processIdentifier))
        for pid in observers.keys where !pids.contains(pid) { observers[pid] = nil }

        var seen = Set<WindowID>()
        var fresh: [(element: AXUIElement, app: AXUIElement, id: WindowID, running: NSRunningApplication)] = []
        for app in apps {
            let pid = app.processIdentifier
            let axApp = AXUIElementCreateApplication(pid)
            if observers[pid] == nil { observers[pid] = AppObserver(pid: pid, app: axApp, manager: self) }
            for element in axApp.elements(kAXWindowsAttribute) {
                guard let id = element.windowID else { continue }
                seen.insert(id)
                if ignored.contains(id) { continue }
                if let window = windows[id] {
                    // A parked window keeps the state it had when its workspace was hidden.
                    if !window.parked {
                        window.present = onScreen.contains(id) && !app.isHidden && element.bool("AXFullScreen") != true
                    }
                } else if onScreen.contains(id) {
                    fresh.append((element, axApp, id, app))
                }
            }
        }

        let missing = windows.keys.filter { !seen.contains($0) }
        if !missing.isEmpty {
            // A window that still exists but is not listed is on another macOS Space; one that is gone was closed.
            let existing = windowIDs(.optionAll)
            for id in missing {
                guard let window = windows[id] else { continue }
                if existing.contains(id), pids.contains(window.pid) {
                    if !window.parked { window.present = false }
                } else {
                    forget(id)
                }
            }
        }
        ignored.formIntersection(seen)

        fresh.sort { (restored[$0.id]?.order ?? .max) < (restored[$1.id]?.order ?? .max) }
        var added: [WindowID] = []
        for item in fresh {
            let name = item.running.localizedName ?? ""
            let bundleID = item.running.bundleIdentifier ?? ""
            switch classify(item.element, appName: name, bundleID: bundleID) {
            case .ignore: ignored.insert(item.id)
            case .tile: adopt(item.element, app: item.app, id: item.id, pid: item.running.processIdentifier, appName: name, bundleID: bundleID, floating: false); added.append(item.id)
            case .float: adopt(item.element, app: item.app, id: item.id, pid: item.running.processIdentifier, appName: name, bundleID: bundleID, floating: true); added.append(item.id)
            }
        }

        syncFocus()
        applyLayout(force: false)
        refresh()

        if !added.isEmpty {
            // Many apps place their window themselves a moment after it opens, undoing the first layout.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.running else { return }
                for id in added { if let window = self.windows[id], !window.floating { window.target = nil } }
                self.applyLayout(force: false)
                self.refresh()
            }
        }
    }

    /// Gives every display a workspace to show, and hides the workspace of a display that was unplugged.
    private func syncDisplays() {
        let displays = Display.all
        let ids = Set(displays.map(\.id))
        for (id, number) in visible where !ids.contains(id) {
            visible[id] = nil
            if let first = displays.first { parkWorkspace(number, on: first) }
        }
        var used = Set<Int>()
        for display in displays {
            if let number = visible[display.id], workspaces[number] != nil, !used.contains(number) {
                used.insert(number)
            } else {
                visible[display.id] = nil
            }
        }
        for display in displays where visible[display.id] == nil {
            let candidates = [focusedWorkspace] + Array(1...Config.workspaceCount)
            guard let number = candidates.first(where: { !used.contains($0) && workspaces[$0] != nil }) else { continue }
            used.insert(number)
            visible[display.id] = number
            showWorkspace(number)
        }
        if !used.contains(focusedWorkspace), let first = displays.first, let number = visible[first.id] {
            focusedWorkspace = number
        }
    }

    private enum Kind { case tile, float, ignore }

    private func classify(_ element: AXUIElement, appName: String, bundleID: String) -> Kind {
        guard element.string(kAXRoleAttribute) == kAXWindowRole else { return .ignore }
        var ruled: WindowRule.Action?
        for rule in config.rules where rule.matches(appName: appName, bundleID: bundleID) {
            if case .workspace = rule.action { continue }
            ruled = rule.action
            break
        }
        if ruled == .ignore { return .ignore }
        switch element.string(kAXSubroleAttribute) {
        case kAXStandardWindowSubrole:
            if ruled == .float { return .float }
            if ruled == .tile { return .tile }
            guard element.isSettable(kAXSizeAttribute), element.isSettable(kAXPositionAttribute) else { return .float }
            // A zoom button that is there but greyed out marks a fixed-size window such as an About box.
            if let zoom = element.element(kAXZoomButtonAttribute), zoom.bool(kAXEnabledAttribute) == false { return .float }
            return .tile
        case kAXDialogSubrole, kAXFloatingWindowSubrole, kAXSystemDialogSubrole, kAXSystemFloatingWindowSubrole:
            return ruled == .tile ? .tile : .float
        default:
            return .ignore
        }
    }

    private func adopt(_ element: AXUIElement, app: AXUIElement, id: WindowID, pid: pid_t, appName: String, bundleID: String, floating: Bool) {
        let frame = element.frame
        var number = focusedWorkspace
        var isFloating = floating
        if let saved = restored[id]?.saved, saved.pid == pid, workspaces[saved.workspace] != nil {
            number = saved.workspace
            isFloating = saved.floating
        } else if let rule = config.rules.first(where: { rule in
            if case .workspace = rule.action { return rule.matches(appName: appName, bundleID: bundleID) }
            return false
        }), case .workspace(let wanted) = rule.action {
            number = wanted
        } else if let frame, let display = display(at: CGPoint(x: frame.midX, y: frame.midY)), let shown = visible[display.id] {
            number = shown
        }
        guard let workspace = workspaces[number] else { return }
        let window = ManagedWindow(id: id, element: element, app: app, pid: pid, appName: appName, bundleID: bundleID, workspace: number, floating: isFloating)
        windows[id] = window
        observers[pid]?.watchClose(of: element)
        if isFloating {
            workspace.floating.append(id)
            window.floatFrame = frame
        } else {
            workspace.tree.insert(id, beside: insertionTarget(in: workspace), ratio: config.splitRatio)
            workspace.fullscreen = nil
        }
        if !visibleNumbers.contains(number) { park(window, on: Display.all.first) }
        Log.write("adopted \(id) \(appName) \(isFloating ? "floating" : "tiled") on workspace \(number)")
    }

    private func forget(_ id: WindowID) {
        guard let window = windows.removeValue(forKey: id) else { return }
        workspaces[window.workspace]?.remove(id)
        scratchpad.removeAll { $0 == id }
        if activeFocus == id { activeFocus = nil }
        if dragging == id { dragging = nil }
        Log.write("forgot \(id) \(window.appName)")
    }

    /// New windows open beside the window that last had focus on that workspace.
    private func insertionTarget(in workspace: Workspace) -> WindowID? {
        guard let id = workspace.lastFocused, workspace.tree.contains(id), windows[id]?.present == true else { return nil }
        return id
    }

    private func display(at point: CGPoint) -> Display? { Display.all.first { $0.full.contains(point) } }
    private func display(showing number: Int) -> Display? { Display.all.first { visible[$0.id] == number } }

    // MARK: Focus

    /// Follows the focus the system reports. Switching to an app whose window is on a hidden workspace shows it.
    private func syncFocus() {
        guard Date() >= suppressFocusUntil, let app = NSWorkspace.shared.frontmostApplication else { return }
        let id = AXUIElementCreateApplication(app.processIdentifier).element(kAXFocusedWindowAttribute)?.windowID
        defer { lastSystemFocus = id }
        guard let id, let window = windows[id] else {
            // Something Roost does not manage has focus: a menu, Spotlight, another Space.
            if id != lastSystemFocus || id == nil { activeFocus = nil }
            return
        }
        if visibleNumbers.contains(window.workspace) {
            activeFocus = id
            workspaces[window.workspace]?.lastFocused = id
            focusedWorkspace = window.workspace
        } else if id != lastSystemFocus, !focusedByRoostRecently(id) {
            // The user switched to this window themselves, with Cmd-Tab or the Dock.
            workspaces[window.workspace]?.lastFocused = id
            switchTo(window.workspace, focusing: false)
            activeFocus = id
        }
    }

    /// Focus arrives a moment after it is asked for. When the workspace changes twice in quick succession, the
    /// focus requested for the first one lands after the second switch and must not pull the screen back.
    private func focusedByRoostRecently(_ id: WindowID) -> Bool {
        ownFocus = ownFocus.filter { $0.value.timeIntervalSinceNow > -1.5 }
        return ownFocus[id] != nil
    }

    private func focus(_ id: WindowID) {
        guard let window = windows[id] else { return }
        suppressFocusUntil = Date().addingTimeInterval(0.3)
        ownFocus[id] = Date()
        window.element.set(kAXMainAttribute, kCFBooleanTrue)
        window.element.perform(kAXRaiseAction)
        window.app.set(kAXFrontmostAttribute, kCFBooleanTrue)
        NSRunningApplication(processIdentifier: window.pid)?.activate(options: [])
        activeFocus = id
        workspaces[window.workspace]?.lastFocused = id
        focusedWorkspace = window.workspace
        scheduleReconcile(after: 0.35)
    }

    /// The window that commands act on.
    private var current: ManagedWindow? {
        if let id = activeFocus, let window = windows[id] { return window }
        if let id = workspaces[focusedWorkspace]?.lastFocused, let window = windows[id], window.present { return window }
        return nil
    }

    private func firstPresent(in workspace: Workspace) -> WindowID? {
        let candidates = [workspace.lastFocused, workspace.fullscreen].compactMap { $0 } + workspace.allWindows
        return candidates.first { windows[$0]?.present == true }
    }

    // MARK: Layout

    func applyLayout(force: Bool) {
        guard running else { return }
        for display in Display.all {
            guard let number = visible[display.id], let workspace = workspaces[number] else { continue }
            var frames = workspace.frames(in: display.area, gapsIn: config.gapsIn, gapsOut: config.gapsOut, smartGaps: config.smartGaps) { [windows] in
                windows[$0]?.present == true
            }
            if let full = workspace.fullscreen, frames[full] != nil { frames[full] = display.area }
            for (id, rect) in frames {
                guard let window = windows[id], id != dragging else { continue }
                if force || window.target != rect {
                    window.element.setFrame(rect, app: window.app, current: force ? nil : (window.target == nil ? nil : window.applied))
                    var actual = window.element.frame
                    // If an app enforces a minimum size larger than its tile, clamp it so it never hangs off-screen.
                    if let f = actual, f.maxX > display.area.maxX || f.maxY > display.area.maxY {
                        let clampedX = max(display.area.minX, min(f.minX, display.area.maxX - f.width))
                        let clampedY = max(display.area.minY, min(f.minY, display.area.maxY - f.height))
                        window.element.setPosition(CGPoint(x: clampedX, y: clampedY))
                        actual = window.element.frame
                    }
                    window.target = rect
                    window.applied = actual
                }
            }
            if workspace.layout == .monocle, let focused = activeFocus, frames[focused] != nil {
                windows[focused]?.element.perform(kAXRaiseAction)
            }
        }
    }

    private func showWorkspace(_ number: Int) {
        guard let workspace = workspaces[number] else { return }
        for id in workspace.allWindows {
            guard let window = windows[id], window.parked else { continue }
            window.parked = false
            window.target = nil
            if window.floating, let frame = window.floatFrame { window.element.setPosition(frame.origin) }
        }
    }

    private func parkWorkspace(_ number: Int, on display: Display) {
        guard let workspace = workspaces[number] else { return }
        for id in workspace.allWindows { if let window = windows[id] { park(window, on: display) } }
    }

    private func park(_ window: ManagedWindow, on display: Display?) {
        guard !window.parked, let display else { return }
        let frame = window.element.frame
        if window.floating, let frame { window.floatFrame = frame }
        window.element.setPosition(display.parkingPoint(for: frame?.size ?? CGSize(width: 800, height: 600), others: Display.all))
        window.parked = true
        window.target = nil
        window.applied = nil
    }

    private func refresh() {
        updateBorder()
        saveState()
        onChange?()
    }

    func updateBorderFrame(_ frame: CGRect) {
        guard running, config.borderSize > 0 else { return }
        border.show(around: frame, config: config, animated: false)
    }

    func updateBorderNow() { updateBorder() }

    func windowAt(point: CGPoint) -> ManagedWindow? {
        // Prefer floating/scratchpad windows on top, then visible tiled windows.
        let candidates = windows.values.filter {
            !$0.parked && $0.present && (visibleNumbers.contains($0.workspace) || ($0.workspace == 0 && scratchpadVisible))
        }
        if let hit = candidates.first(where: { $0.floating && ($0.element.frame ?? $0.floatFrame)?.contains(point) == true }) {
            return hit
        }
        return candidates.first(where: { !$0.floating && ($0.target ?? $0.applied ?? $0.element.frame)?.contains(point) == true })
    }

    func beginModDrag(_ window: ManagedWindow) {
        dragging = window.id
        focus(window.id)
    }

    func endModDrag(_ window: ManagedWindow, wasResize: Bool, dropPoint point: CGPoint) {
        if window.floating {
            dragging = nil
            window.floatFrame = window.element.frame
            if !wasResize, let targetDisplay = display(at: point),
               let number = visible[targetDisplay.id], number != window.workspace, window.workspace != 0 {
                workspaces[window.workspace]?.remove(window.id)
                window.workspace = number
                workspaces[number]?.floating.append(window.id)
                workspaces[number]?.lastFocused = window.id
                focusedWorkspace = number
            }
            refresh()
            return
        }

        if wasResize {
            finishDrag(window.id)
            return
        }

        // Move drag on a tiled window: never misclassify monitor-crossing size clamping as a resize.
        dragging = nil
        if let other = windows.values.first(where: {
            $0.id != window.id && !$0.floating && !$0.parked && $0.present && visibleNumbers.contains($0.workspace) && $0.target?.contains(point) == true
        }) {
            swap(window, other)
        } else if let targetDisplay = display(at: point),
                  let number = visible[targetDisplay.id], number != window.workspace {
            move(window, to: number, parkIfHidden: false)
            window.applied = nil
            focusedWorkspace = number
        }
        applyLayout(force: true)
        refresh()
    }

    private func updateBorder() {
        guard running, config.borderSize > 0, let id = activeFocus, let window = windows[id],
              !window.parked, window.present,
              (visibleNumbers.contains(window.workspace) || (window.workspace == 0 && scratchpadVisible)),
              workspaces[window.workspace]?.fullscreen != id else {
            border.hide()
            return
        }
        if config.smartGaps, !window.floating, let ws = workspaces[window.workspace] {
            let presentCount = ws.tree.windows.filter { windows[$0]?.present == true }.count
            if presentCount <= 1 { border.hide(); return }
        }
        guard let frame = window.element.frame ?? window.applied else {
            border.hide()
            return
        }
        border.show(around: frame, config: config, animated: dragging == nil)
    }

    // MARK: Dragging with the mouse

    private func geometryChanged(_ element: AXUIElement) {
        guard dragging == nil, let id = element.windowID, let window = windows[id], !window.parked else { return }
        if !window.floating, window.target != nil, NSEvent.pressedMouseButtons & 1 == 1,
           visibleNumbers.contains(window.workspace) {
            dragging = id
        }
        if id == activeFocus { updateBorder() }
    }

    private func mouseUp() {
        guard let id = dragging else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.finishDrag(id) }
    }

    /// Dropping a tiled window on another one swaps them; dragging one of its edges moves the split line.
    private func finishDrag(_ id: WindowID) {
        guard dragging == id else { return }
        dragging = nil
        guard running, let window = windows[id], let before = window.applied ?? window.target,
              let now = window.element.frame, let workspace = workspaces[window.workspace] else { return }
        let slack: CGFloat = 4
        let resized = abs(now.width - before.width) > slack || abs(now.height - before.height) > slack
        let moved = abs(now.minX - before.minX) > slack || abs(now.minY - before.minY) > slack
        guard resized || moved else { return }
        if resized {
            if workspace.layout == .master, let area = display(showing: window.workspace)?.area, area.width > 0 {
                let isMaster = workspace.tree.windows.first(where: { windows[$0]?.present == true }) == id
                let delta = isMaster ? (now.maxX - before.maxX) : (now.minX - before.minX)
                if abs(delta) > slack {
                    workspace.masterRatio = min(max(workspace.masterRatio + delta / area.width, 0.2), 0.85)
                }
            } else {
                let present: (WindowID) -> Bool = { [windows] in windows[$0]?.present == true }
                if abs(now.minX - before.minX) > slack { workspace.tree.moveEdge(of: id, edge: .left, by: now.minX - before.minX, present: present) }
                if abs(now.maxX - before.maxX) > slack { workspace.tree.moveEdge(of: id, edge: .right, by: now.maxX - before.maxX, present: present) }
                if abs(now.minY - before.minY) > slack { workspace.tree.moveEdge(of: id, edge: .up, by: now.minY - before.minY, present: present) }
                if abs(now.maxY - before.maxY) > slack { workspace.tree.moveEdge(of: id, edge: .down, by: now.maxY - before.maxY, present: present) }
            }
        } else {
            let mouse = NSEvent.mouseLocation
            let point = CGPoint(x: mouse.x, y: Display.primaryHeight - mouse.y)
            if let other = windows.values.first(where: {
                $0.id != id && !$0.floating && !$0.parked && $0.present && visibleNumbers.contains($0.workspace) && $0.target?.contains(point) == true
            }) {
                swap(window, other)
            } else if let display = display(at: point), let number = visible[display.id], number != window.workspace {
                move(window, to: number, parkIfHidden: true)
                focusedWorkspace = number
            }
        }
        applyLayout(force: true)
        refresh()
    }

    private func swap(_ a: ManagedWindow, _ b: ManagedWindow) {
        guard let first = workspaces[a.workspace], let second = workspaces[b.workspace] else { return }
        if first === second {
            first.tree.swap(a.id, b.id)
        } else {
            first.tree.replace(a.id, with: b.id)
            second.tree.replace(b.id, with: a.id)
            for workspace in [first, second] {
                workspace.fullscreen = nil
                if workspace.lastFocused == a.id || workspace.lastFocused == b.id { workspace.lastFocused = nil }
            }
            Swift.swap(&a.workspace, &b.workspace)
            second.lastFocused = a.id
            focusedWorkspace = a.workspace
        }
        a.target = nil
        b.target = nil
    }

    private func move(_ window: ManagedWindow, to number: Int, parkIfHidden: Bool) {
        guard let destination = workspaces[number], number != window.workspace else { return }
        let origin = display(showing: window.workspace)
        workspaces[window.workspace]?.remove(window.id)
        window.workspace = number
        window.target = nil
        if window.floating {
            destination.floating.append(window.id)
            if let display = display(showing: number), display.id != origin?.id, let frame = window.element.frame {
                let moved = CGRect(x: display.area.midX - frame.width / 2, y: display.area.midY - frame.height / 2, width: frame.width, height: frame.height)
                window.element.setPosition(moved.origin)
                window.floatFrame = moved
            }
        } else {
            destination.tree.insert(window.id, beside: insertionTarget(in: destination), ratio: config.splitRatio)
            destination.fullscreen = nil
        }
        destination.lastFocused = window.id
        if parkIfHidden, !visibleNumbers.contains(number) { park(window, on: origin ?? Display.all.first) }
    }

    // MARK: Commands

    func dispatch(_ name: String, _ argument: String) {
        guard running else { return }
        switch name {
        case "movefocus": if let direction = Direction(arg: argument) { moveFocus(direction) }
        case "movewindow", "swapwindow": if let direction = Direction(arg: argument) { moveWindow(direction) }
        case "resizeactive": resizeActive(argument)
        case "workspace": if let number = workspaceNumber(argument) { switchTo(number, focusing: true) }
        case "movetoworkspace": if let number = workspaceNumber(argument) { moveToWorkspace(number, follow: true) }
        case "movetoworkspacesilent": if let number = workspaceNumber(argument) { moveToWorkspace(number, follow: false) }
        case "togglefloating": toggleFloating()
        case "fullscreen": toggleFullscreen()
        case "togglesplit": toggleSplit()
        case "cyclelayout": cycleLayout()
        case "togglespecialworkspace": toggleSpecialWorkspace()
        case "movetospecialworkspace": moveToSpecialWorkspace()
        case "windowswitcher": openWindowSwitcher()
        case "spotlight": openSpotlight()
        case "moveworkspacetomonitor": moveWorkspaceToMonitor(argument)
        case "killactive": current?.element.element(kAXCloseButtonAttribute)?.perform(kAXPressAction)
        case "cyclenext": cycle(backwards: argument.lowercased().hasPrefix("prev"))
        case "exec": run(argument)
        default: break
        }
    }

    private func workspaceNumber(_ argument: String) -> Int? {
        let count = Config.workspaceCount
        switch argument.trimmingCharacters(in: .whitespaces).lowercased() {
        case "previous": return previousWorkspace
        case "next", "+1": return focusedWorkspace % count + 1
        case "prev", "-1": return (focusedWorkspace + count - 2) % count + 1
        case let text:
            guard let number = Int(text), (1...count).contains(number) else { return nil }
            return number
        }
    }

    private func rect(of window: ManagedWindow) -> CGRect? {
        window.floating ? window.element.frame : (window.target ?? window.applied)
    }

    private func moveFocus(_ direction: Direction) {
        let reachable = windows.values.filter { !$0.parked && $0.present && visibleNumbers.contains($0.workspace) }
        guard let origin = current, let from = rect(of: origin) else {
            if let workspace = workspaces[focusedWorkspace], let id = firstPresent(in: workspace) { focus(id) }
            return
        }
        let others = reachable.filter { $0.id != origin.id }.compactMap { window in rect(of: window).map { (id: window.id, rect: $0) } }
        guard let next = neighbor(of: from, direction: direction, among: others) else { return }
        if let workspace = workspaces[origin.workspace], workspace.fullscreen != nil, windows[next]?.workspace == origin.workspace {
            workspace.fullscreen = nil
            applyLayout(force: false)
        }
        focus(next)
        refresh()
    }

    private func moveWindow(_ direction: Direction) {
        guard let origin = current, !origin.floating, let from = origin.target else { return }
        let others = windows.values
            .filter { $0.id != origin.id && !$0.floating && !$0.parked && $0.present && visibleNumbers.contains($0.workspace) }
            .compactMap { window in window.target.map { (id: window.id, rect: $0) } }
        if let id = neighbor(of: from, direction: direction, among: others), let other = windows[id] {
            swap(origin, other)
        } else {
            // Nothing to swap with: carry the window over to the display on that side, if there is one.
            let displays = Display.all
            guard let here = display(showing: origin.workspace) else { return }
            let sides = displays.enumerated().filter { $0.element.id != here.id }.map { (id: WindowID($0.offset), rect: $0.element.full) }
            guard let index = neighbor(of: here.full, direction: direction, among: sides),
                  let number = visible[displays[Int(index)].id] else { return }
            move(origin, to: number, parkIfHidden: true)
            focusedWorkspace = number
        }
        applyLayout(force: false)
        refresh()
    }

    private func resizeActive(_ argument: String) {
        let parts = argument.split(separator: " ").compactMap { Double($0) }
        guard parts.count == 2, let window = current, let workspace = workspaces[window.workspace] else { return }
        let dx = CGFloat(parts[0]), dy = CGFloat(parts[1])
        if window.floating {
            guard let frame = window.element.frame else { return }
            window.element.setSize(CGSize(width: max(120, frame.width + dx), height: max(80, frame.height + dy)))
        } else if workspace.layout == .master, let area = display(showing: window.workspace)?.area, area.width > 0 {
            if dx != 0 {
                let isMaster = workspace.tree.windows.first(where: { windows[$0]?.present == true }) == window.id
                let signed = isMaster ? dx : -dx
                workspace.masterRatio = min(max(workspace.masterRatio + signed / area.width, 0.2), 0.85)
                applyLayout(force: false)
            }
        } else {
            let present: (WindowID) -> Bool = { [windows] in windows[$0]?.present == true }
            // Grow towards the right and bottom; a window against that edge grows the other way instead.
            if dx != 0, !workspace.tree.moveEdge(of: window.id, edge: .right, by: dx, present: present) {
                workspace.tree.moveEdge(of: window.id, edge: .left, by: -dx, present: present)
            }
            if dy != 0, !workspace.tree.moveEdge(of: window.id, edge: .down, by: dy, present: present) {
                workspace.tree.moveEdge(of: window.id, edge: .up, by: -dy, present: present)
            }
            applyLayout(force: false)
        }
        refresh()
    }

    func switchTo(_ number: Int, focusing: Bool) {
        guard let workspace = workspaces[number] else { return }
        if !visibleNumbers.contains(number) {
            let displays = Display.all
            let pinnedDisplay: Display? = config.workspaceMonitors[number].flatMap { idx in idx < displays.count ? displays[idx] : nil }
            let mouse = NSEvent.mouseLocation
            let mousePoint = CGPoint(x: mouse.x, y: Display.primaryHeight - mouse.y)
            let mouseDisplay = displays.first { $0.full.contains(mousePoint) }
            guard let display = pinnedDisplay ?? mouseDisplay ?? displays.first(where: { visible[$0.id] == focusedWorkspace }) ?? displays.first else { return }
            let old = visible[display.id]
            visible[display.id] = number
            suppressFocusUntil = Date().addingTimeInterval(0.3)
            // Bring the new windows in before pushing the old ones out, so the screen is never empty.
            showWorkspace(number)
            applyLayout(force: false)
            if let old { parkWorkspace(old, on: display) }
            scheduleReconcile(after: 0.35)
        }
        if number != focusedWorkspace {
            previousWorkspace = focusedWorkspace
        }
        focusedWorkspace = number
        if focusing {
            if let id = firstPresent(in: workspace) { focus(id) } else { activeFocus = nil }
        }
        refresh()
    }

    private func moveToWorkspace(_ number: Int, follow: Bool) {
        guard let window = current, number != window.workspace, let old = workspaces[window.workspace] else { return }
        if follow {
            move(window, to: number, parkIfHidden: false)
            switchTo(number, focusing: false)
            focus(window.id)
        } else {
            move(window, to: number, parkIfHidden: true)
            applyLayout(force: false)
            if let next = firstPresent(in: old) { focus(next) } else { activeFocus = nil }
        }
        refresh()
    }

    private func toggleFloating() {
        guard let window = current, let workspace = workspaces[window.workspace] else { return }
        if window.floating {
            workspace.floating.removeAll { $0 == window.id }
            window.floating = false
            window.target = nil
            window.applied = nil
            workspace.tree.insert(window.id, beside: insertionTarget(in: workspace), ratio: config.splitRatio)
            workspace.fullscreen = nil
        } else {
            workspace.tree.remove(window.id)
            if workspace.fullscreen == window.id { workspace.fullscreen = nil }
            window.floating = true
            window.target = nil
            window.applied = nil
            workspace.floating.append(window.id)
            if let area = display(showing: window.workspace)?.area {
                let frame = CGRect(x: area.minX + area.width * 0.2, y: area.minY + area.height * 0.15, width: area.width * 0.6, height: area.height * 0.7).integral
                window.element.setFrame(frame, app: window.app)
                window.floatFrame = frame
            }
            window.element.perform(kAXRaiseAction)
        }
        applyLayout(force: false)
        refresh()
    }

    private func toggleFullscreen() {
        guard let window = current, !window.floating, let workspace = workspaces[window.workspace] else { return }
        workspace.fullscreen = workspace.fullscreen == window.id ? nil : window.id
        applyLayout(force: false)
        if workspace.fullscreen != nil { window.element.perform(kAXRaiseAction) }
        refresh()
    }

    private func toggleSplit() {
        guard let window = current, !window.floating, let workspace = workspaces[window.workspace] else { return }
        workspace.tree.toggleSplit(of: window.id)
        applyLayout(force: false)
        refresh()
    }

    private func cycleLayout() {
        guard let workspace = workspaces[focusedWorkspace] else { return }
        workspace.layout = workspace.layout.next
        applyLayout(force: true)
        refresh()
        Log.write("workspace \(focusedWorkspace) layout -> \(workspace.layout.rawValue)")
    }

    private func toggleSpecialWorkspace() {
        let displays = Display.all
        guard let display = displays.first(where: { visible[$0.id] == focusedWorkspace }) ?? displays.first else { return }
        scratchpad.removeAll { windows[$0] == nil }
        guard !scratchpad.isEmpty else { return }
        scratchpadVisible.toggle()
        if scratchpadVisible {
            let area = display.area
            let frame = CGRect(x: area.minX + area.width * 0.15, y: area.minY + area.height * 0.12,
                               width: area.width * 0.70, height: area.height * 0.76).integral
            for id in scratchpad {
                guard let win = windows[id] else { continue }
                win.parked = false
                win.element.setFrame(frame, app: win.app)
                win.floatFrame = frame
            }
            if let top = scratchpad.last { focus(top) }
        } else {
            for id in scratchpad {
                if let win = windows[id] { park(win, on: display) }
            }
            if let ws = workspaces[focusedWorkspace], let next = firstPresent(in: ws) { focus(next) }
        }
        refresh()
    }

    private func moveToSpecialWorkspace() {
        guard let window = current else { return }
        if window.workspace == 0 {
            scratchpad.removeAll { $0 == window.id }
            window.workspace = focusedWorkspace
            window.floating = false
            window.target = nil
            if let ws = workspaces[focusedWorkspace] {
                ws.tree.insert(window.id, beside: insertionTarget(in: ws), ratio: config.splitRatio)
                ws.lastFocused = window.id
            }
            applyLayout(force: false)
            refresh()
            return
        }
        workspaces[window.workspace]?.remove(window.id)
        window.workspace = 0
        window.floating = true
        window.target = nil
        scratchpad.append(window.id)
        if !scratchpadVisible {
            park(window, on: display(showing: focusedWorkspace) ?? Display.all.first)
            if let ws = workspaces[focusedWorkspace], let next = firstPresent(in: ws) { focus(next) }
        }
        applyLayout(force: false)
        refresh()
    }

    private func openSpotlight() {
        let src = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 49, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: 49, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private func openWindowSwitcher() {
        let entries: [SwitcherEntry] = windows.values
            .sorted { ($0.workspace, $0.appName) < ($1.workspace, $1.appName) }
            .map { win in
                let title = win.element.string(kAXTitleAttribute) ?? ""
                let label = win.workspace == 0 ? "Scratchpad" : "WS \(win.workspace)"
                let icon = NSRunningApplication(processIdentifier: win.pid)?.icon
                return SwitcherEntry(id: win.id, appName: win.appName, title: title, workspaceLabel: label, icon: icon)
            }
        switcher.show(entries: entries) { [weak self] id in
            guard let self, let win = self.windows[id] else { return }
            if win.workspace == 0 {
                if !self.scratchpadVisible { self.toggleSpecialWorkspace() }
                self.focus(id)
            } else {
                self.switchTo(win.workspace, focusing: false)
                self.focus(id)
            }
            self.refresh()
        }
    }

    private func moveWorkspaceToMonitor(_ argument: String) {
        let displays = Display.all
        guard displays.count > 1,
              let currentDisplayIdx = displays.firstIndex(where: { visible[$0.id] == focusedWorkspace }) else { return }
        let targetIdx: Int
        if let idx = Int(argument.trimmingCharacters(in: .whitespaces)), idx >= 0, idx < displays.count {
            targetIdx = idx
        } else {
            targetIdx = (currentDisplayIdx + 1) % displays.count
        }
        guard targetIdx != currentDisplayIdx else { return }
        let curDisp = displays[currentDisplayIdx]
        let tgtDisp = displays[targetIdx]
        let curWs = focusedWorkspace
        let tgtWs = visible[tgtDisp.id]
        visible[tgtDisp.id] = curWs
        if let tgtWs { visible[curDisp.id] = tgtWs }
        applyLayout(force: true)
        refresh()
    }

    private func handleIPC(_ command: String) -> String {
        let parts = command.split(separator: " ", maxSplits: 1).map(String.init)
        guard let verb = parts.first?.lowercased() else { return "error: empty command" }
        let arg = parts.count > 1 ? parts[1] : ""
        switch verb {
        case "workspaces":
            return workspaces.keys.sorted().compactMap { n -> String? in
                guard let ws = workspaces[n], !ws.isEmpty || n == focusedWorkspace else { return nil }
                return "\(n == focusedWorkspace ? "*" : " ") \(n) [\(ws.layout.rawValue)] (\(ws.allWindows.count) windows)"
            }.joined(separator: "\n")
        case "windows":
            return windows.values.sorted { ($0.workspace, $0.id) < ($1.workspace, $1.id) }.map { win in
                let ws = win.workspace == 0 ? "scratchpad" : "ws:\(win.workspace)"
                return "\(win.id)\t\(ws)\t\(win.appName)\t\(win.element.string(kAXTitleAttribute) ?? "")"
            }.joined(separator: "\n")
        default:
            dispatch(verb, arg)
            return "ok"
        }
    }

    private func cycle(backwards: Bool) {
        guard let workspace = workspaces[focusedWorkspace] else { return }
        let order = workspace.allWindows.filter { windows[$0]?.present == true }
        guard !order.isEmpty else { return }
        let index = current.flatMap { order.firstIndex(of: $0.id) } ?? (backwards ? 0 : order.count - 1)
        focus(order[(index + (backwards ? order.count - 1 : 1)) % order.count])
        refresh()
    }

    private func run(_ command: String) {
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        do { try process.run() } catch { Log.write("exec failed: \(command): \(error.localizedDescription)") }
    }

    // MARK: Remembering workspaces between launches

    private struct SavedWindow: Codable { var id: WindowID; var pid: Int32; var workspace: Int; var floating: Bool }
    private struct SavedState: Codable { var windows: [SavedWindow]; var focused: Int; var visible: [String: Int] }

    private static let stateURL: URL = {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Roost")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("state.json")
    }()

    private func saveState() {
        guard running else { return }
        var saved: [SavedWindow] = []
        for number in workspaces.keys.sorted() {
            guard let workspace = workspaces[number] else { continue }
            for id in workspace.allWindows {
                guard let window = windows[id] else { continue }
                saved.append(SavedWindow(id: id, pid: window.pid, workspace: number, floating: window.floating))
            }
        }
        let state = SavedState(windows: saved, focused: focusedWorkspace,
                               visible: Dictionary(uniqueKeysWithValues: visible.map { (String($0.key), $0.value) }))
        guard let data = try? JSONEncoder().encode(state), data != lastSaved else { return }
        lastSaved = data
        try? data.write(to: Self.stateURL, options: .atomic)
    }

    /// Window numbers stay the same while a window is open, so windows return to their workspace after a restart
    /// of Roost. The process id guards against a number being reused after a reboot.
    private func loadState() {
        guard let data = try? Data(contentsOf: Self.stateURL),
              let state = try? JSONDecoder().decode(SavedState.self, from: data) else { return }
        for (order, saved) in state.windows.enumerated() { restored[saved.id] = (order, saved) }
        if workspaces[state.focused] != nil { focusedWorkspace = state.focused }
        visible = [:]
        for (key, number) in state.visible { if let id = CGDirectDisplayID(key) { visible[id] = number } }
    }

    // MARK: Diagnostics

    /// Writes what Roost believes about every window to the log. Sent by `kill -USR1`.
    func dump() {
        var lines = ["state: trusted=\(AXIsProcessTrusted()) running=\(running) focused workspace=\(focusedWorkspace) active window=\(activeFocus.map(String.init) ?? "none")"]
        for display in Display.all { lines.append("display \(display.id): area \(display.area) shows workspace \(visible[display.id] ?? 0)") }
        for number in workspaces.keys.sorted() {
            guard let workspace = workspaces[number], !workspace.isEmpty else { continue }
            lines.append("workspace \(number)\(workspace.fullscreen.map { " fullscreen=\($0)" } ?? "")")
            for id in workspace.allWindows {
                guard let window = windows[id] else { continue }
                let live = window.element.frame.map { "\($0)" } ?? "unknown"
                let wanted = window.target.map { "\($0)" } ?? "none"
                lines.append("  \(id) \(window.appName) \(window.floating ? "floating" : "tiled")\(window.present ? "" : " absent")\(window.parked ? " parked" : "") wanted=\(wanted) actual=\(live)")
            }
        }
        Log.write(lines.joined(separator: "\n  "))
    }
}
