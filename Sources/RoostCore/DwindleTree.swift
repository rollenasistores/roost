import CoreGraphics

public enum Orientation {
    /// Children sit side by side.
    case horizontal
    /// Children are stacked.
    case vertical

    var flipped: Orientation { self == .horizontal ? .vertical : .horizontal }
}

public final class Node {
    public internal(set) weak var parent: Node?
    /// Set on leaves only.
    public internal(set) var window: WindowID?
    public internal(set) var orientation: Orientation = .horizontal
    /// Share of the space given to `first`.
    public internal(set) var ratio: CGFloat = 0.5
    public internal(set) var first: Node?
    public internal(set) var second: Node?
    /// The space this node had in the last layout, before gaps.
    public internal(set) var rect: CGRect = .zero

    init(window: WindowID? = nil) { self.window = window }
}

/// Hyprland's dwindle layout: every new window splits the space of the window it opens beside.
public final class DwindleTree {
    public private(set) var root: Node?
    private var leaves: [WindowID: Node] = [:]

    public init() {}

    public var isEmpty: Bool { root == nil }
    public func contains(_ id: WindowID) -> Bool { leaves[id] != nil }

    /// Windows in layout order (left to right, top to bottom within each split).
    public var windows: [WindowID] {
        var out: [WindowID] = []
        func walk(_ node: Node?) {
            guard let node else { return }
            if let id = node.window { out.append(id) } else { walk(node.first); walk(node.second) }
        }
        walk(root)
        return out
    }

    /// Adds `id` by splitting the leaf of `target`, or the last leaf when `target` is not in the tree.
    /// The split runs along the longer side of the space being divided, and the new window takes the second half.
    public func insert(_ id: WindowID, beside target: WindowID? = nil, ratio: CGFloat = 0.5) {
        guard leaves[id] == nil else { return }
        let leaf = Node(window: id)
        leaves[id] = leaf
        guard let root else { self.root = leaf; return }
        var host = target.flatMap { leaves[$0] } ?? root
        while let last = host.second, host.window == nil { host = last }

        let split = Node()
        split.ratio = min(max(ratio, 0.1), 0.9)
        split.rect = host.rect
        if host.rect.width > 0, host.rect.height > 0 {
            split.orientation = host.rect.width >= host.rect.height ? .horizontal : .vertical
        } else {
            split.orientation = host.parent?.orientation.flipped ?? .horizontal
        }
        replace(host, with: split)
        split.first = host
        split.second = leaf
        host.parent = split
        leaf.parent = split
        let parts = divide(split.rect, split.orientation, split.ratio)
        host.rect = parts.0
        leaf.rect = parts.1
    }

    public func remove(_ id: WindowID) {
        guard let leaf = leaves.removeValue(forKey: id) else { return }
        guard let parent = leaf.parent else { root = nil; return }
        guard let sibling = parent.first === leaf ? parent.second : parent.first else { return }
        sibling.rect = parent.rect
        replace(parent, with: sibling)
    }

    /// Exchanges the places of two windows in this tree.
    public func swap(_ a: WindowID, _ b: WindowID) {
        guard let leafA = leaves[a], let leafB = leaves[b], a != b else { return }
        leafA.window = b
        leafB.window = a
        leaves[a] = leafB
        leaves[b] = leafA
    }

    /// Puts `new` in the place of `old`. Used when two windows in different trees trade places.
    public func replace(_ old: WindowID, with new: WindowID) {
        guard let leaf = leaves.removeValue(forKey: old), leaves[new] == nil else { return }
        leaf.window = new
        leaves[new] = leaf
    }

    /// Turns the split that holds `id` from side-by-side to stacked, or back.
    public func toggleSplit(of id: WindowID) {
        guard let parent = leaves[id]?.parent else { return }
        parent.orientation = parent.orientation.flipped
    }

    /// Frames for every window that `present` accepts, inside `area`. Windows that are not present (minimized,
    /// hidden) keep their place in the tree and their space goes to their sibling until they come back.
    /// As in Hyprland, `gapsOut` is the distance to the edge of `area` and each window is inset by `gapsIn`
    /// on the sides it shares with another window.
    public func frames(in area: CGRect, gapsIn: CGFloat, gapsOut: CGFloat, present: (WindowID) -> Bool = { _ in true }) -> [WindowID: CGRect] {
        var raw: [WindowID: CGRect] = [:]
        func walk(_ node: Node, _ rect: CGRect) {
            node.rect = rect
            if let id = node.window {
                if present(id) { raw[id] = rect }
                return
            }
            guard let first = node.first, let second = node.second else { return }
            switch (hasPresent(first, present), hasPresent(second, present)) {
            case (true, true):
                let parts = divide(rect, node.orientation, node.ratio)
                walk(first, parts.0)
                walk(second, parts.1)
            case (true, false): walk(first, rect)
            case (false, true): walk(second, rect)
            case (false, false): break
            }
        }
        if let root { walk(root, area) }

        var out: [WindowID: CGRect] = [:]
        for (id, r) in raw {
            let left = abs(r.minX - area.minX) < 1 ? gapsOut : gapsIn
            let right = abs(r.maxX - area.maxX) < 1 ? gapsOut : gapsIn
            let top = abs(r.minY - area.minY) < 1 ? gapsOut : gapsIn
            let bottom = abs(r.maxY - area.maxY) < 1 ? gapsOut : gapsIn
            out[id] = CGRect(x: r.minX + left, y: r.minY + top,
                             width: max(1, r.width - left - right), height: max(1, r.height - top - bottom))
        }
        return out
    }

    /// Moves the split line on the given side of `id` by `delta` points (positive is right or down).
    /// Returns false when there is no split line on that side, as for a window against the screen edge.
    /// Uses the rectangles of the last `frames` call.
    @discardableResult
    public func moveEdge(of id: WindowID, edge: Direction, by delta: CGFloat, present: (WindowID) -> Bool = { _ in true }) -> Bool {
        guard var node = leaves[id] else { return false }
        let wanted: Orientation = (edge == .left || edge == .right) ? .horizontal : .vertical
        let lineIsAfter = edge == .right || edge == .down
        while let parent = node.parent {
            let inFirst = parent.first === node
            if parent.orientation == wanted, inFirst == lineIsAfter,
               let first = parent.first, let second = parent.second,
               hasPresent(first, present), hasPresent(second, present) {
                let extent = wanted == .horizontal ? parent.rect.width : parent.rect.height
                guard extent > 0 else { return false }
                parent.ratio = min(max(parent.ratio + delta / extent, 0.1), 0.9)
                return true
            }
            node = parent
        }
        return false
    }

    private func hasPresent(_ node: Node, _ present: (WindowID) -> Bool) -> Bool {
        if let id = node.window { return present(id) }
        return (node.first.map { hasPresent($0, present) } ?? false) || (node.second.map { hasPresent($0, present) } ?? false)
    }

    private func divide(_ rect: CGRect, _ orientation: Orientation, _ ratio: CGFloat) -> (CGRect, CGRect) {
        switch orientation {
        case .horizontal:
            let w = (rect.width * ratio).rounded()
            return (CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height),
                    CGRect(x: rect.minX + w, y: rect.minY, width: rect.width - w, height: rect.height))
        case .vertical:
            let h = (rect.height * ratio).rounded()
            return (CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h),
                    CGRect(x: rect.minX, y: rect.minY + h, width: rect.width, height: rect.height - h))
        }
    }

    private func replace(_ node: Node, with other: Node) {
        let parent = node.parent
        other.parent = parent
        if let parent {
            if parent.first === node { parent.first = other } else { parent.second = other }
        } else {
            root = other
        }
    }
}

public enum LayoutMode: String, Codable, Equatable {
    case dwindle
    case master
    case monocle

    public var next: LayoutMode {
        switch self {
        case .dwindle: return .master
        case .master: return .monocle
        case .monocle: return .dwindle
        }
    }
}

public final class Workspace {
    public let number: Int
    public let tree = DwindleTree()
    public var floating: [WindowID] = []
    public var layout: LayoutMode = .dwindle
    public var masterRatio: CGFloat = 0.6
    /// The window that currently fills the whole screen area, if any.
    public var fullscreen: WindowID?
    public var lastFocused: WindowID?

    public init(number: Int) { self.number = number }

    public var isEmpty: Bool { tree.isEmpty && floating.isEmpty }
    public var allWindows: [WindowID] { tree.windows + floating }

    public func remove(_ id: WindowID) {
        tree.remove(id)
        floating.removeAll { $0 == id }
        if fullscreen == id { fullscreen = nil }
        if lastFocused == id { lastFocused = nil }
    }

    /// Computes tiled frames according to the workspace's active layout mode and smartGaps setting.
    public func frames(in area: CGRect, gapsIn: CGFloat, gapsOut: CGFloat, smartGaps: Bool = false, present: (WindowID) -> Bool = { _ in true }) -> [WindowID: CGRect] {
        let visibleTiled = tree.windows.filter(present)
        guard !visibleTiled.isEmpty else { return [:] }
        let single = visibleTiled.count == 1
        let gIn: CGFloat = (smartGaps && single) ? 0 : gapsIn
        let gOut: CGFloat = (smartGaps && single) ? 0 : gapsOut

        switch layout {
        case .dwindle:
            return tree.frames(in: area, gapsIn: gIn, gapsOut: gOut, present: present)
        case .monocle:
            let inset = CGRect(x: area.minX + gOut, y: area.minY + gOut,
                               width: max(1, area.width - gOut * 2), height: max(1, area.height - gOut * 2))
            return Dictionary(uniqueKeysWithValues: visibleTiled.map { ($0, inset) })
        case .master:
            if single {
                let inset = CGRect(x: area.minX + gOut, y: area.minY + gOut,
                                   width: max(1, area.width - gOut * 2), height: max(1, area.height - gOut * 2))
                return [visibleTiled[0]: inset]
            }
            let ratio = min(max(masterRatio, 0.2), 0.85)
            let masterW = (area.width * ratio).rounded()
            let stackW = area.width - masterW
            var out: [WindowID: CGRect] = [:]
            out[visibleTiled[0]] = CGRect(
                x: area.minX + gOut,
                y: area.minY + gOut,
                width: max(1, masterW - gOut - gIn),
                height: max(1, area.height - gOut * 2)
            )
            let stack = Array(visibleTiled.dropFirst())
            let count = CGFloat(stack.count)
            let slotH = (area.height / count).rounded()
            for (i, id) in stack.enumerated() {
                let y = area.minY + CGFloat(i) * slotH
                let h = (i == stack.count - 1) ? (area.maxY - y) : slotH
                let top = i == 0 ? gOut : gIn
                let bottom = i == stack.count - 1 ? gOut : gIn
                out[id] = CGRect(
                    x: area.minX + masterW + gIn,
                    y: y + top,
                    width: max(1, stackW - gIn - gOut),
                    height: max(1, h - top - bottom)
                )
            }
            return out
        }
    }
}
