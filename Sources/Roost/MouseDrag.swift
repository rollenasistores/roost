import AppKit
import ApplicationServices
import RoostCore

/// Hyprland-style `ALT + Left-Drag` to move any window from anywhere, and `ALT + Right-Drag` to resize.
/// Runs its CGEventTap on a dedicated background run loop so normal mouse input never waits on the main thread.
final class ModMouseDrag {
    private weak var manager: WindowManager?
    private var tap: CFMachPort?
    private var tapRunLoop: CFRunLoop?
    private var tapThread: Thread?

    private enum Mode { case move, resize }
    private var activeMode: Mode?
    private var activeWindow: ManagedWindow?
    private var startMouse: CGPoint = .zero
    private var startFrame: CGRect = .zero
    private var lastUpdateTime: CFAbsoluteTime = 0

    init(manager: WindowManager) {
        self.manager = manager
    }

    func start() {
        guard tapThread == nil else { return }
        let thread = Thread { [weak self] in
            guard let self else { return }
            let mask: CGEventMask =
                (1 << CGEventType.leftMouseDown.rawValue) |
                (1 << CGEventType.leftMouseDragged.rawValue) |
                (1 << CGEventType.leftMouseUp.rawValue) |
                (1 << CGEventType.rightMouseDown.rawValue) |
                (1 << CGEventType.rightMouseDragged.rawValue) |
                (1 << CGEventType.rightMouseUp.rawValue)

            let refcon = Unmanaged.passUnretained(self).toOpaque()
            let callback: CGEventTapCallBack = { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let me = Unmanaged<ModMouseDrag>.fromOpaque(refcon).takeUnretainedValue()
                return me.handle(type: type, event: event)
            }

            guard let created = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: refcon
            ) else { return }

            self.tap = created
            let rl = CFRunLoopGetCurrent()
            self.tapRunLoop = rl
            let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
            CFRunLoopAddSource(rl, src, .commonModes)
            CGEvent.tapEnable(tap: created, enable: true)
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        tapThread = thread
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let rl = tapRunLoop { CFRunLoopStop(rl) }
        tap = nil
        tapRunLoop = nil
        tapThread = nil
        activeMode = nil
        activeWindow = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        // Fast path: if not dragging and Option is not held, pass through immediately on the background thread.
        let flags = event.flags
        let modHeld = flags.contains(.maskAlternate) && !flags.contains(.maskControl) && !flags.contains(.maskCommand)
        if activeMode == nil && !modHeld {
            return Unmanaged.passUnretained(event)
        }

        let loc = event.location
        switch type {
        case .leftMouseDown where modHeld:
            var started = false
            DispatchQueue.main.sync {
                guard let manager = self.manager, manager.running,
                      let window = manager.windowAt(point: loc),
                      let frame = window.element.frame else { return }
                self.activeMode = .move
                self.activeWindow = window
                self.startMouse = loc
                self.startFrame = frame
                manager.beginModDrag(window)
                started = true
            }
            return started ? nil : Unmanaged.passUnretained(event)

        case .rightMouseDown where modHeld:
            var started = false
            DispatchQueue.main.sync {
                guard let manager = self.manager, manager.running,
                      let window = manager.windowAt(point: loc),
                      let frame = window.element.frame else { return }
                self.activeMode = .resize
                self.activeWindow = window
                self.startMouse = loc
                self.startFrame = frame
                manager.beginModDrag(window)
                started = true
            }
            return started ? nil : Unmanaged.passUnretained(event)

        case .leftMouseDragged where activeMode == .move, .rightMouseDragged where activeMode == .resize:
            // Cap AX drag updates to ~60Hz so we never flood the target app with IPC.
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastUpdateTime >= 0.016 {
                lastUpdateTime = now
                DispatchQueue.main.async { [weak self] in self?.applyDrag(to: loc) }
            }
            return nil

        case .leftMouseUp where activeMode == .move, .rightMouseUp where activeMode == .resize:
            let mode = activeMode
            activeMode = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, let manager = self.manager, let window = self.activeWindow, let mode else { return }
                self.activeWindow = nil
                manager.endModDrag(window, wasResize: mode == .resize, dropPoint: loc)
            }
            return nil

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func applyDrag(to loc: CGPoint) {
        guard let manager, let window = activeWindow, let mode = activeMode else { return }
        let dx = loc.x - startMouse.x
        let dy = loc.y - startMouse.y

        switch mode {
        case .move:
            let nextOrigin = CGPoint(x: (startFrame.origin.x + dx).rounded(), y: (startFrame.origin.y + dy).rounded())
            window.element.setPosition(nextOrigin)
            let nextFrame = CGRect(origin: nextOrigin, size: startFrame.size)
            if window.floating { window.floatFrame = nextFrame }
            manager.updateBorderFrame(nextFrame)
        case .resize:
            let nextSize = CGSize(width: max(200, (startFrame.width + dx).rounded()), height: max(120, (startFrame.height + dy).rounded()))
            window.element.setSize(nextSize)
            let nextFrame = CGRect(origin: startFrame.origin, size: nextSize)
            if window.floating { window.floatFrame = nextFrame }
            manager.updateBorderFrame(nextFrame)
        }
    }
}
