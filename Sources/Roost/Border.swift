import AppKit
import RoostCore

/// A click-through ring drawn around the focused window. macOS has no way to restyle another app's window,
/// so the border is a transparent window of Roost's own that follows it.
final class BorderWindow {
    private let window: NSWindow
    private let gradient = CAGradientLayer()
    private let ring = CAShapeLayer()
    private var isVisible = false
    private var gradientAnimating = false

    init() {
        window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView()
        view.wantsLayer = true
        window.contentView = view
        ring.fillRule = .evenOdd
        gradient.mask = ring
        view.layer?.addSublayer(gradient)
    }

    /// `frame` is the focused window's frame in accessibility (top-left) coordinates.
    func show(around frame: CGRect, config: Config, animated: Bool = true) {
        let width = config.borderSize
        // Window corners grew rounder in macOS 26.
        let radius = config.rounding ?? (ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? 16 : 10)
        let outer = frame.insetBy(dx: -width, dy: -width)
        let targetFrame = flipped(outer)

        let bounds = CGRect(origin: .zero, size: outer.size)
        let path = CGMutablePath()
        let outerRadius = min(radius + width, bounds.width / 2, bounds.height / 2)
        path.addRoundedRect(in: bounds, cornerWidth: outerRadius, cornerHeight: outerRadius)
        let inner = bounds.insetBy(dx: width, dy: width)
        if inner.width > 0, inner.height > 0 {
            let innerRadius = min(radius, inner.width / 2, inner.height / 2)
            path.addRoundedRect(in: inner, cornerWidth: innerRadius, cornerHeight: innerRadius)
        }

        var colors = config.borderColors.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha).cgColor }
        if colors.count == 1 { colors.append(colors[0]) }
        let angle = config.borderAngle * .pi / 180
        let dx = cos(angle) / 2, dy = sin(angle) / 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.colors = colors
        gradient.startPoint = CGPoint(x: 0.5 - dx, y: 0.5 - dy)
        gradient.endPoint = CGPoint(x: 0.5 + dx, y: 0.5 + dy)
        ring.frame = bounds
        ring.path = path
        CATransaction.commit()

        if colors.count >= 2 && !gradientAnimating {
            startGradientFlow(dx: dx, dy: dy)
        }

        if animated && isVisible && window.frame != targetFrame {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().setFrame(targetFrame, display: false)
            }
        } else {
            window.setFrame(targetFrame, display: false)
        }

        isVisible = true
        window.orderFrontRegardless()
    }

    private func startGradientFlow(dx: CGFloat, dy: CGFloat) {
        gradientAnimating = true
        let startAnim = CABasicAnimation(keyPath: "startPoint")
        startAnim.fromValue = CGPoint(x: 0.5 - dx, y: 0.5 - dy)
        startAnim.toValue = CGPoint(x: 0.5 + dx, y: 0.5 + dy)
        startAnim.duration = 3.5
        startAnim.autoreverses = true
        startAnim.repeatCount = .infinity
        startAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        let endAnim = CABasicAnimation(keyPath: "endPoint")
        endAnim.fromValue = CGPoint(x: 0.5 + dx, y: 0.5 + dy)
        endAnim.toValue = CGPoint(x: 0.5 - dx, y: 0.5 - dy)
        endAnim.duration = 3.5
        endAnim.autoreverses = true
        endAnim.repeatCount = .infinity
        endAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        gradient.add(startAnim, forKey: "flowStart")
        gradient.add(endAnim, forKey: "flowEnd")
    }

    func hide() {
        isVisible = false
        window.orderOut(nil)
    }
}
