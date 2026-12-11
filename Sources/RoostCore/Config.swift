import CoreGraphics
import Foundation

public struct Modifiers: OptionSet, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = Modifiers(rawValue: 1)
    public static let option = Modifiers(rawValue: 2)
    public static let control = Modifiers(rawValue: 4)
    public static let shift = Modifiers(rawValue: 8)
}

public struct Binding: Equatable {
    public var modifiers: Modifiers
    public var key: String
    public var keyCode: UInt32
    public var dispatcher: String
    public var argument: String
}

public struct RGBA: Equatable {
    public var red, green, blue, alpha: CGFloat
    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }
}

public struct WindowRule: Equatable {
    public enum Action: Equatable { case float, tile, ignore, workspace(Int) }
    public var action: Action
    /// An app name or bundle identifier, compared without regard to case.
    public var app: String

    public init(action: Action, app: String) { self.action = action; self.app = app }

    public func matches(appName: String, bundleID: String) -> Bool {
        let wanted = app.lowercased()
        return wanted == appName.lowercased() || wanted == bundleID.lowercased()
    }
}

public struct Config: Equatable {
    public static let workspaceCount = 10
    public static let dispatchers: Set<String> = [
        "movefocus", "movewindow", "swapwindow", "resizeactive", "workspace", "movetoworkspace",
        "movetoworkspacesilent", "togglefloating", "fullscreen", "togglesplit", "killactive", "cyclenext", "exec",
        "togglespecialworkspace", "movetospecialworkspace", "cyclelayout", "windowswitcher", "moveworkspacetomonitor", "spotlight",
    ]

    public var gapsIn: CGFloat = 5
    public var gapsOut: CGFloat = 10
    public var smartGaps: Bool = false
    public var borderSize: CGFloat = 3
    public var borderColors: [RGBA] = [RGBA(red: 0.2, green: 0.8, blue: 1, alpha: 0.93), RGBA(red: 0, green: 1, blue: 0.6, alpha: 0.93)]
    public var borderAngle: CGFloat = 45
    /// Corner radius of the border. Nil means "match this version of macOS".
    public var rounding: CGFloat?
    public var splitRatio: CGFloat = 0.5
    public var masterRatio: CGFloat = 0.6
    public var defaultLayout: LayoutMode = .dwindle
    public var workspaceMonitors: [Int: Int] = [:]
    public var bindings: [Binding] = []
    public var rules: [WindowRule] = []
    public var execOnce: [String] = []
    /// Problems found while reading the file, one per line that was skipped.
    public var errors: [String] = []

    public init() {}

    /// Reads Hyprland-style config text: `key = value` lines, `name { … }` blocks, `$variables` and `#` comments.
    /// A line that cannot be read is reported in `errors` and skipped; the rest of the file still applies.
    public static func parse(_ text: String) -> Config {
        var config = Config()
        var variables: [(name: String, value: String)] = []
        var blocks: [String] = []

        for (index, rawLine) in text.components(separatedBy: .newlines).enumerated() {
            let lineNo = index + 1
            var line = rawLine
            if let hash = line.firstIndex(of: "#") { line = String(line[..<hash]) }
            line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasSuffix("{") {
                blocks.append(line.dropLast().trimmingCharacters(in: .whitespaces).lowercased())
                continue
            }
            if line == "}" {
                if blocks.isEmpty { config.errors.append("line \(lineNo): } without a matching {") } else { blocks.removeLast() }
                continue
            }
            guard let equals = line.firstIndex(of: "=") else {
                config.errors.append("line \(lineNo): expected key = value")
                continue
            }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if key.hasPrefix("$") {
                variables.removeAll { $0.name == key }
                variables.append((key, value))
                variables.sort { $0.name.count > $1.name.count }
                continue
            }
            for variable in variables { value = value.replacingOccurrences(of: variable.name, with: variable.value) }

            func number(_ range: ClosedRange<CGFloat>) -> CGFloat? {
                guard let parsed = Double(value), range.contains(CGFloat(parsed)) else {
                    config.errors.append("line \(lineNo): \(key) needs a number from \(Int(range.lowerBound)) to \(Int(range.upperBound))")
                    return nil
                }
                return CGFloat(parsed)
            }

            switch key.lowercased() {
            case "gaps_in": if let n = number(0...200) { config.gapsIn = n }
            case "gaps_out": if let n = number(0...400) { config.gapsOut = n }
            case "smart_gaps":
                let v = value.lowercased()
                if v == "true" || v == "1" || v == "yes" { config.smartGaps = true }
                else if v == "false" || v == "0" || v == "no" { config.smartGaps = false }
                else { config.errors.append("line \(lineNo): smart_gaps needs true or false") }
            case "layout":
                if let mode = LayoutMode(rawValue: value.lowercased()) { config.defaultLayout = mode }
                else { config.errors.append("line \(lineNo): layout must be dwindle, master or monocle") }
            case "master_ratio":
                if let parsed = Double(value), (0.2...0.85).contains(parsed) { config.masterRatio = CGFloat(parsed) }
                else { config.errors.append("line \(lineNo): master_ratio needs a number from 0.2 to 0.85") }
            case "workspace_monitor":
                let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, let ws = Int(parts[0]), (1...workspaceCount).contains(ws), let mon = Int(parts[1]), mon >= 0 {
                    config.workspaceMonitors[ws] = mon
                } else {
                    config.errors.append("line \(lineNo): workspace_monitor needs \"workspace, monitor_index\" (e.g. 1, 0)")
                }
            case "border_size": if let n = number(0...40) { config.borderSize = n }
            case "rounding": if let n = number(0...60) { config.rounding = n }
            case "split_ratio":
                if let parsed = Double(value), (0.1...0.9).contains(parsed) { config.splitRatio = CGFloat(parsed) }
                else { config.errors.append("line \(lineNo): split_ratio needs a number from 0.1 to 0.9") }
            case "col.active_border":
                if let (colors, angle) = parseBorder(value) { config.borderColors = colors; config.borderAngle = angle }
                else { config.errors.append("line \(lineNo): could not read the colour \"\(value)\" (use rgba(rrggbbaa), rgb(rrggbb) or 0xaarrggbb)") }
            case "bind":
                switch parseBinding(value) {
                case .success(let binding): config.bindings.append(binding)
                case .failure(let problem): config.errors.append("line \(lineNo): \(problem.message)")
                }
            case "windowrule":
                if let rule = parseRule(value) { config.rules.append(rule) }
                else { config.errors.append("line \(lineNo): windowrule needs \"float\", \"tile\", \"ignore\" or \"workspace N\", then a comma and an app name or bundle id") }
            case "exec-once":
                config.execOnce.append(value)
            default:
                config.errors.append("line \(lineNo): unknown setting \"\(key)\"")
            }
        }
        if !blocks.isEmpty { config.errors.append("the block \"\(blocks.last!)\" is never closed") }
        return config
    }

    struct Problem: Error { let message: String }

    static func parseBinding(_ value: String) -> Result<Binding, Problem> {
        let parts = value.split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 3 else { return .failure(Problem(message: "bind needs modifiers, a key and an action, separated by commas")) }
        var modifiers: Modifiers = []
        for word in parts[0].split(whereSeparator: { $0 == " " || $0 == "+" || $0 == "_" }) {
            switch word.uppercased() {
            case "SUPER", "CMD", "COMMAND", "WIN": modifiers.insert(.command)
            case "ALT", "OPT", "OPTION": modifiers.insert(.option)
            case "CTRL", "CONTROL": modifiers.insert(.control)
            case "SHIFT": modifiers.insert(.shift)
            default: return .failure(Problem(message: "unknown modifier \"\(word)\" (use SUPER, ALT, CTRL or SHIFT)"))
            }
        }
        guard let code = KeyCodes.code(for: parts[1]) else { return .failure(Problem(message: "unknown key \"\(parts[1])\"")) }
        let dispatcher = parts[2].lowercased()
        guard dispatchers.contains(dispatcher) else { return .failure(Problem(message: "unknown action \"\(parts[2])\"")) }
        return .success(Binding(modifiers: modifiers, key: parts[1], keyCode: code, dispatcher: dispatcher, argument: parts.count > 3 ? parts[3] : ""))
    }

    static func parseRule(_ value: String) -> WindowRule? {
        let parts = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[1].isEmpty else { return nil }
        let words = parts[0].lowercased().split(separator: " ")
        switch words.first {
        case "float" where words.count == 1: return WindowRule(action: .float, app: parts[1])
        case "tile" where words.count == 1: return WindowRule(action: .tile, app: parts[1])
        case "ignore" where words.count == 1: return WindowRule(action: .ignore, app: parts[1])
        case "workspace" where words.count == 2:
            guard let n = Int(words[1]), (1...workspaceCount).contains(n) else { return nil }
            return WindowRule(action: .workspace(n), app: parts[1])
        default: return nil
        }
    }

    /// One colour, or several followed by an optional angle such as `45deg`, for a gradient.
    static func parseBorder(_ value: String) -> ([RGBA], CGFloat)? {
        var colors: [RGBA] = []
        var angle: CGFloat = 0
        for word in value.split(separator: " ") {
            let token = word.lowercased()
            if token.hasSuffix("deg"), let degrees = Double(token.dropLast(3)) { angle = CGFloat(degrees); continue }
            guard let color = parseColor(token) else { return nil }
            colors.append(color)
        }
        return colors.isEmpty ? nil : (colors, angle)
    }

    static func parseColor(_ token: String) -> RGBA? {
        func channels(_ hex: Substring) -> [CGFloat]? {
            guard hex.count == 6 || hex.count == 8, let value = UInt64(hex, radix: 16) else { return nil }
            return stride(from: (hex.count / 2 - 1) * 8, through: 0, by: -8).map { CGFloat((value >> UInt64($0)) & 0xff) / 255 }
        }
        if token.hasPrefix("rgba("), token.hasSuffix(")"), let c = channels(token.dropFirst(5).dropLast()), c.count == 4 {
            return RGBA(red: c[0], green: c[1], blue: c[2], alpha: c[3])
        }
        if token.hasPrefix("rgb("), token.hasSuffix(")"), let c = channels(token.dropFirst(4).dropLast()), c.count == 3 {
            return RGBA(red: c[0], green: c[1], blue: c[2], alpha: 1)
        }
        if token.hasPrefix("0x"), let c = channels(token.dropFirst(2)), c.count == 4 {
            return RGBA(red: c[1], green: c[2], blue: c[3], alpha: c[0])
        }
        return nil
    }
}

public enum KeyCodes {
    /// Virtual key codes of the ANSI layout, by the name used in the config file.
    static let table: [String: UInt32] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "equal": 24,
        "9": 25, "7": 26, "minus": 27, "8": 28, "0": 29, "bracketright": 30, "o": 31, "u": 32, "bracketleft": 33,
        "i": 34, "p": 35, "return": 36, "enter": 36, "l": 37, "j": 38, "apostrophe": 39, "k": 40, "semicolon": 41,
        "backslash": 42, "comma": 43, "slash": 44, "n": 45, "m": 46, "period": 47, "tab": 48, "space": 49,
        "grave": 50, "backspace": 51, "delete": 51, "escape": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
        "f10": 109, "f11": 103, "f12": 111, "left": 123, "right": 124, "down": 125, "up": 126,
    ]

    public static func code(for name: String) -> UInt32? { table[name.lowercased()] }
}
