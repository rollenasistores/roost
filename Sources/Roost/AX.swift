import AppKit
import ApplicationServices

/// Private, but the only way to tell which window an accessibility element is. Every Mac window manager uses it.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

extension AXUIElement {
    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success ? value : nil
    }

    func string(_ attribute: String) -> String? { value(attribute) as? String }
    func bool(_ attribute: String) -> Bool? { value(attribute) as? Bool }

    func element(_ attribute: String) -> AXUIElement? {
        guard let value = value(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func elements(_ attribute: String) -> [AXUIElement] { (value(attribute) as? [AXUIElement]) ?? [] }

    var windowID: CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(self, &id) == .success && id != 0 ? id : nil
    }

    var position: CGPoint? {
        guard let value = value(kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    var size: CGSize? {
        guard let value = value(kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    /// Top-left origin, y grows downwards, as the accessibility API reports it.
    var frame: CGRect? {
        guard let position, let size else { return nil }
        return CGRect(origin: position, size: size)
    }

    @discardableResult
    func set(_ attribute: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(self, attribute as CFString, value) == .success
    }

    func setPosition(_ point: CGPoint) {
        var point = point
        if let value = AXValueCreate(.cgPoint, &point) { set(kAXPositionAttribute, value) }
    }

    func setSize(_ size: CGSize) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) { set(kAXSizeAttribute, value) }
    }

    /// Moves and/or resizes only what actually changed, avoiding redundant synchronous AX IPC calls.
    func setFrame(_ rect: CGRect, app: AXUIElement, current: CGRect? = nil) {
        let cur = current ?? frame
        let posChanged = cur.map { abs($0.origin.x - rect.origin.x) > 1 || abs($0.origin.y - rect.origin.y) > 1 } ?? true
        let sizeChanged = cur.map { abs($0.width - rect.width) > 1 || abs($0.height - rect.height) > 1 } ?? true
        guard posChanged || sizeChanged else { return }

        // Apps with this flag on (it is set for assistive tools) animate every change, which makes tiling crawl.
        let enhanced = app.bool("AXEnhancedUserInterface") == true
        if enhanced { app.set("AXEnhancedUserInterface", kCFBooleanFalse) }
        if sizeChanged && posChanged {
            setSize(rect.size)
            setPosition(rect.origin)
            setSize(rect.size)
        } else if posChanged {
            setPosition(rect.origin)
        } else if sizeChanged {
            setSize(rect.size)
        }
        if enhanced { app.set("AXEnhancedUserInterface", kCFBooleanTrue) }
    }

    func isSettable(_ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, attribute as CFString, &settable) == .success && settable.boolValue
    }

    func perform(_ action: String) { AXUIElementPerformAction(self, action as CFString) }

    var pid: pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(self, &pid)
        return pid
    }
}

/// Listens to one app's window notifications and passes them to the window manager.
final class AppObserver {
    private let observer: AXObserver
    private let refcon: UnsafeMutableRawPointer

    static let appNotifications = [
        kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
        kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification, kAXUIElementDestroyedNotification,
        kAXApplicationHiddenNotification, kAXApplicationShownNotification,
    ]

    init?(pid: pid_t, app: AXUIElement, manager: WindowManager) {
        var created: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon else { return }
            Unmanaged<WindowManager>.fromOpaque(refcon).takeUnretainedValue().handle(notification as String, element: element)
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return nil }
        observer = created
        refcon = Unmanaged.passUnretained(manager).toOpaque()
        var registered = false
        for name in Self.appNotifications where AXObserverAddNotification(observer, app, name as CFString, refcon) == .success {
            registered = true
        }
        // An app that has only just launched refuses everything; the manager tries again on its next pass.
        guard registered else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    /// Windows do not always report being closed through their app, so each one is watched as well.
    func watchClose(of window: AXUIElement) {
        AXObserverAddNotification(observer, window, kAXUIElementDestroyedNotification as CFString, refcon)
    }

    deinit {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

/// A screen, with its usable area in the same top-left coordinates the accessibility API uses.
struct Display {
    let id: CGDirectDisplayID
    /// The area windows may use: the screen without the menu bar and the Dock.
    let area: CGRect
    let full: CGRect

    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static var all: [Display] {
        let height = primaryHeight
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) }
        return NSScreen.screens.map { screen in
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            return Display(id: id, area: flip(screen.visibleFrame), full: flip(screen.frame))
        }
    }

    /// Where a window's top-left corner goes when its workspace is hidden: just inside a bottom corner of the
    /// screen, so that all but one point of it is off screen. macOS does not let apps hide each other's windows.
    func parkingPoint(for size: CGSize, others: [Display]) -> CGPoint {
        let right = CGPoint(x: full.maxX - 1, y: full.maxY - 1)
        let neighbourOnRight = others.contains { $0.id != id && $0.full.minX >= full.maxX - 4 && $0.full.minX <= full.maxX + 4 }
        let neighbourBelow = others.contains { $0.id != id && $0.full.minY >= full.maxY - 4 && $0.full.minY <= full.maxY + 4 }
        if !neighbourOnRight && !neighbourBelow { return right }
        let neighbourOnLeft = others.contains { $0.id != id && $0.full.maxX >= full.minX - 4 && $0.full.maxX <= full.minX + 4 }
        if !neighbourOnLeft && !neighbourBelow {
            return CGPoint(x: full.minX - size.width + 1, y: full.maxY - 1)
        }
        return CGPoint(x: full.maxX - 1, y: full.maxY - 1)
    }
}

/// Converts a rectangle in accessibility coordinates to AppKit's bottom-left coordinates, and back.
func flipped(_ rect: CGRect) -> CGRect {
    CGRect(x: rect.minX, y: Display.primaryHeight - rect.maxY, width: rect.width, height: rect.height)
}

func windowIDs(_ option: CGWindowListOption) -> Set<CGWindowID> {
    guard let list = CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
    return Set(list.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value })
}
