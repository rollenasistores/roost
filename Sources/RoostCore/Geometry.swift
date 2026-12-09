import CoreGraphics

public typealias WindowID = UInt32

public enum Direction: String, CaseIterable {
    case left, right, up, down

    /// Accepts Hyprland's one-letter form (`l`, `r`, `u`, `d`) and the full word.
    public init?(arg: String) {
        switch arg.trimmingCharacters(in: .whitespaces).lowercased() {
        case "l", "left": self = .left
        case "r", "right": self = .right
        case "u", "up": self = .up
        case "d", "down": self = .down
        default: return nil
        }
    }
}

/// Picks the window to go to from `origin` in `direction`. Rectangles use a top-left origin (y grows downwards).
/// Windows that share an edge span with the origin win over ones that are only diagonally in that direction.
public func neighbor(of origin: CGRect, direction: Direction, among candidates: [(id: WindowID, rect: CGRect)]) -> WindowID? {
    var best: (score: CGFloat, id: WindowID)?
    for (id, rect) in candidates {
        let distance: CGFloat
        let overlap: CGFloat
        let drift: CGFloat
        switch direction {
        case .left:
            guard rect.midX < origin.midX else { continue }
            distance = max(0, origin.minX - rect.maxX)
            overlap = min(origin.maxY, rect.maxY) - max(origin.minY, rect.minY)
            drift = abs(origin.midY - rect.midY)
        case .right:
            guard rect.midX > origin.midX else { continue }
            distance = max(0, rect.minX - origin.maxX)
            overlap = min(origin.maxY, rect.maxY) - max(origin.minY, rect.minY)
            drift = abs(origin.midY - rect.midY)
        case .up:
            guard rect.midY < origin.midY else { continue }
            distance = max(0, origin.minY - rect.maxY)
            overlap = min(origin.maxX, rect.maxX) - max(origin.minX, rect.minX)
            drift = abs(origin.midX - rect.midX)
        case .down:
            guard rect.midY > origin.midY else { continue }
            distance = max(0, rect.minY - origin.maxY)
            overlap = min(origin.maxX, rect.maxX) - max(origin.minX, rect.minX)
            drift = abs(origin.midX - rect.midX)
        }
        let score = distance + (overlap > 0 ? 0 : 100_000 - overlap) + drift * 0.001
        if best == nil || score < best!.score { best = (score, id) }
    }
    return best?.id
}
