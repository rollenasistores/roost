import AppKit
import RoostCore
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let manager = WindowManager()
    private let hotKeys = HotKeys()
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var configDate: Date?
    private var configErrors: [String] = []
    private var refusedKeys: [Binding] = []
    private var paused = false
    private var ranExecOnce = false
    private var signals: [DispatchSourceSignal] = []

    static let configURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/roost/roost.conf")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        manager.onChange = { [weak self] in self?.updateTitle() }

        loadConfig()
        if !AXIsProcessTrusted() {
            // Shows the system dialog that leads to Privacy & Security > Accessibility.
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            Log.write("waiting for Accessibility access")
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        tick()

        // Quit cleanly on kill and Ctrl-C too, so hidden windows always come back on screen.
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
        signal(SIGUSR1, SIG_IGN)
        let dump = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        dump.setEventHandler { [weak self] in self?.manager.dump() }
        dump.resume()
        signals.append(dump)
    }

    func applicationWillTerminate(_ notification: Notification) {
        manager.stop()
    }

    /// Starts tiling as soon as Accessibility access is granted, and reloads the config when the file changes.
    private func tick() {
        if !paused, !manager.running, AXIsProcessTrusted() {
            manager.start()
            registerKeys()
            if !ranExecOnce {
                ranExecOnce = true
                for command in manager.config.execOnce { manager.dispatch("exec", command) }
            }
        }
        let date = (try? FileManager.default.attributesOfItem(atPath: Self.configURL.path))?[.modificationDate] as? Date
        if date != configDate { loadConfig() }
        updateTitle()
    }

    private func loadConfig() {
        let url = Self.configURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? defaultConfigText.write(to: url, atomically: true, encoding: .utf8)
        }
        configDate = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let config = Config.parse((try? String(contentsOf: url, encoding: .utf8)) ?? defaultConfigText)
        configErrors = config.errors
        manager.config = config
        registerKeys()
        Log.write("config loaded: \(config.bindings.count) bindings, \(config.rules.count) rules, \(config.errors.count) problem(s)")
        for problem in config.errors { Log.write("config: \(problem)") }
    }

    /// Shortcuts are only held while Roost is tiling, so they keep working in other apps until then.
    private func registerKeys() {
        guard manager.running else { return }
        refusedKeys = hotKeys.register(manager.config.bindings) { [weak self] binding in
            self?.manager.dispatch(binding.dispatcher, binding.argument)
        }
        if !refusedKeys.isEmpty { Log.write("shortcuts refused: \(refusedKeys.map { $0.key }.joined(separator: " "))") }
    }

    /// The menu bar shows the workspaces that have windows, with the current one in full strength.
    private func updateTitle() {
        guard let button = statusItem?.button else { return }
        guard manager.running else {
            button.attributedTitle = NSAttributedString(string: paused ? "Roost ⏸" : "Roost ⚠︎", attributes: [.font: NSFont.menuBarFont(ofSize: 0)])
            return
        }
        let title = NSMutableAttributedString()
        let numbers = Set(manager.occupied).union([manager.focusedWorkspace]).sorted()
        for (index, number) in numbers.enumerated() {
            let current = number == manager.focusedWorkspace
            let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: current ? .bold : .regular)
            let color = current ? NSColor.labelColor : NSColor.labelColor.withAlphaComponent(0.45)
            title.append(NSAttributedString(string: (index == 0 ? "" : "  ") + String(number), attributes: [.font: font, .foregroundColor: color]))
        }
        button.attributedTitle = title
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, key: String = "", on: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        if !AXIsProcessTrusted() {
            add("Roost needs Accessibility access to move windows", nil)
            add("Open Accessibility Settings…", #selector(openAccessibility))
        } else if manager.running {
            add("Workspace \(manager.focusedWorkspace) · \(manager.windows.count) window\(manager.windows.count == 1 ? "" : "s")", nil)
        }
        menu.addItem(.separator())
        add("Pause Tiling", #selector(togglePause), on: paused)
        add("Edit Config…", #selector(editConfig))
        add("Reload Config", #selector(reloadConfig))
        if !configErrors.isEmpty {
            menu.addItem(.separator())
            add("\(configErrors.count) problem\(configErrors.count == 1 ? "" : "s") in roost.conf:", nil)
            for problem in configErrors.prefix(6) { add("   " + problem, nil) }
        }
        if !refusedKeys.isEmpty {
            menu.addItem(.separator())
            add("Shortcuts another app already uses:", nil)
            for binding in refusedKeys.prefix(6) { add("   \(binding.key) → \(binding.dispatcher) \(binding.argument)", nil) }
        }
        menu.addItem(.separator())
        add("Launch at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        add("Show Log", #selector(showLog))
        menu.addItem(.separator())
        add("Quit Roost", #selector(quit), key: "q")
    }

    @objc private func openAccessibility() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }

    @objc private func togglePause() {
        paused.toggle()
        if paused {
            manager.stop()
            // Give the keys back to other apps while Roost is not acting on them.
            refusedKeys = hotKeys.register([]) { _ in }
        } else {
            loadConfig()
        }
        tick()
    }

    @objc private func editConfig() { NSWorkspace.shared.open(Self.configURL) }
    @objc private func reloadConfig() { loadConfig() }
    @objc private func showLog() { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            Log.write("launch at login failed: \(error.localizedDescription)")
        }
    }
}
