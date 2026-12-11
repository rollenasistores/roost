import AppKit
import ApplicationServices
import RoostCore

/// Hyprland-style `CMD + Left-Drag` to move any window from anywhere, and `CMD + Right-Drag` to resize.
final class ModMouseDrag {
    private weak var manager: WindowManager?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    private enum Mode { case move, resize }
    private var activeMode: Mode?
    private var activeWindow: ManagedWindow?
    private var startMouse: CGPoint = .zero
    private var startFrame: CGRect = .zero

    init(manager: WindowManager) {
        self.manager = manager
    }

    func start() {
        guard tap == nil else { return }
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

        tap = created
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        source = src
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        source = nil
        tap = nil
        activeMode = nil
        activeWindow = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        guard let manager, manager.running else { return Unmanaged.passUnretained(event) }
        let flags = event.flags
        let modHeld = flags.contains(.maskAlternate) && !flags.contains(.maskControl) && !flags.contains(.maskCommand)

        switch type {
        case .leftMouseDown where modHeld:
            return beginDrag(mode: .move, event: event, manager: manager)
        case .rightMouseDown where modHeld:
            return beginDrag(mode: .resize, event: event, manager: manager)
        case .leftMouseDragged where activeMode == .move:
            continueDrag(event: event, manager: manager)
            return nil
        case .rightMouseDragged where activeMode == .resize:
            continueDrag(event: event, manager: manager)
            return nil
        case .leftMouseUp where activeMode == .move, .rightMouseUp where activeMode == .resize:
            endDrag(event: event, manager: manager)
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func beginDrag(mode: Mode, event: CGEvent, manager: WindowManager) -> Unmanaged<CGEvent>? {
        let loc = event.location
        guard let window = manager.windowAt(point: loc), let frame = window.element.frame else {
            return Unmanaged.passUnretained(event)
        }
        activeMode = mode
        activeWindow = window
        startMouse = loc
        startFrame = frame
        manager.beginModDrag(window)
        return nil
    }

    private func continueDrag(event: CGEvent, manager: WindowManager) {
        guard let window = activeWindow, let mode = activeMode else { return }
        let loc = event.location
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

    private func endDrag(event: CGEvent, manager: WindowManager) {
        let window = activeWindow
        let mode = activeMode
        activeWindow = nil
        activeMode = nil
        if let window, let mode {
            manager.endModDrag(window, wasResize: mode == .resize)
        }
    }
}
