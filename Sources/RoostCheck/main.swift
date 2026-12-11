import CoreGraphics
import Foundation
import RoostCore

// Checks for the layout and config logic. Run with: swift run RoostCheck
var failures = 0
func expect(_ condition: @autoclosure () -> Bool, _ what: String, line: Int = #line) {
    if condition() { print("ok    \(what)") } else { failures += 1; print("FAIL  \(what) (line \(line))") }
}

let area = CGRect(x: 0, y: 0, width: 1600, height: 1000)

// One window fills the area, inside the outer gap.
do {
    let tree = DwindleTree()
    tree.insert(1)
    let frames = tree.frames(in: area, gapsIn: 5, gapsOut: 10)
    expect(frames[1] == CGRect(x: 10, y: 10, width: 1580, height: 980), "one window fills the screen inside gaps_out")
}

// The dwindle spiral: wide space splits side by side, tall space splits stacked.
do {
    let tree = DwindleTree()
    _ = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    tree.insert(1)
    _ = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    tree.insert(2, beside: 1)
    _ = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    tree.insert(3, beside: 2)
    _ = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    tree.insert(4, beside: 3)
    let frames = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    expect(frames[1] == CGRect(x: 0, y: 0, width: 800, height: 1000), "first window keeps the left half")
    expect(frames[2] == CGRect(x: 800, y: 0, width: 800, height: 500), "second window takes the top right")
    expect(frames[3] == CGRect(x: 800, y: 500, width: 400, height: 500), "third window splits the bottom right side by side")
    expect(frames[4] == CGRect(x: 1200, y: 500, width: 400, height: 500), "fourth window takes the last quarter")
    expect(tree.windows == [1, 2, 3, 4], "windows are listed in layout order")

    // Windows never overlap and cover the whole area.
    let total = frames.values.reduce(0) { $0 + $1.width * $1.height }
    expect(total == area.width * area.height, "tiles cover the whole area")
    let list = Array(frames.values)
    var overlap = false
    for i in list.indices { for j in list.indices where j > i && list[i].intersects(list[j]) { overlap = true } }
    expect(!overlap, "tiles do not overlap")

    // Gaps: 2 x gaps_in between neighbours, gaps_out at the screen edge.
    let gapped = tree.frames(in: area, gapsIn: 5, gapsOut: 20)
    expect(gapped[1]!.minX == 20 && gapped[1]!.minY == 20 && gapped[1]!.maxY == 980, "gaps_out applies at the screen edge")
    expect(gapped[2]!.minX - gapped[1]!.maxX == 10, "neighbours are 2 x gaps_in apart")
    expect(gapped[3]!.minY - gapped[2]!.maxY == 10, "stacked neighbours are 2 x gaps_in apart")

    // Closing a window gives its space back to its sibling.
    tree.remove(4)
    let after = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    expect(after[3] == CGRect(x: 800, y: 500, width: 800, height: 500), "closing a window returns its space to the sibling")
    tree.remove(1)
    let two = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    expect(two[2] == CGRect(x: 0, y: 0, width: 1600, height: 500) && two[3] == CGRect(x: 0, y: 500, width: 1600, height: 500), "closing the first window promotes the other side")
}

// Inserting several windows before any layout still alternates the split direction.
do {
    let tree = DwindleTree()
    for id in 1...5 { tree.insert(WindowID(id)) }
    let frames = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    expect(frames.count == 5, "five windows inserted at once all get a frame")
    expect(frames[1]!.width == 800 && frames[2]!.height == 500, "batch insert without a layout still spirals")
}

// A minimized window keeps its place; its sibling uses the space meanwhile.
do {
    let tree = DwindleTree()
    tree.insert(1); _ = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    tree.insert(2); _ = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    tree.insert(3)
    let hidden = tree.frames(in: area, gapsIn: 0, gapsOut: 0, present: { $0 != 2 })
    expect(hidden[2] == nil && hidden[3] == CGRect(x: 800, y: 0, width: 800, height: 1000), "an absent window lends its space to its sibling")
    let back = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    expect(back[2] == CGRect(x: 800, y: 0, width: 800, height: 500), "the window gets its place back when it returns")
}

// Resizing moves the split line and stops at the limits.
do {
    let tree = DwindleTree()
    tree.insert(1); _ = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    tree.insert(2); _ = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    expect(tree.moveEdge(of: 1, edge: .right, by: 160), "the left window has a split line on its right")
    expect(!tree.moveEdge(of: 1, edge: .left, by: 160), "the left window has no split line on its left")
    expect(!tree.moveEdge(of: 1, edge: .down, by: 160), "there is no stacked split to move")
    var frames = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    expect(frames[1]!.width == 960 && frames[2]!.minX == 960, "moving the line by 160 widens the left window to 960")
    tree.moveEdge(of: 2, edge: .left, by: -5000)
    frames = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    expect(frames[1]!.width == 160, "a split never gives a window less than a tenth")
    tree.toggleSplit(of: 1)
    frames = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    expect(frames[1]!.width == 1600 && frames[2]!.minY == frames[1]!.maxY, "togglesplit stacks the pair")
}

// Swapping and replacing.
do {
    let tree = DwindleTree()
    tree.insert(1); _ = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    tree.insert(2)
    tree.swap(1, 2)
    let frames = tree.frames(in: area, gapsIn: 0, gapsOut: 0)
    expect(frames[2]!.minX == 0 && frames[1]!.minX == 800, "swap exchanges two windows")
    tree.replace(1, with: 9)
    expect(tree.contains(9) && !tree.contains(1) && tree.windows == [2, 9], "replace puts another window in the same place")
    tree.remove(2); tree.remove(9)
    expect(tree.isEmpty, "removing every window empties the tree")
}

// Directional focus.
do {
    let left = CGRect(x: 0, y: 0, width: 800, height: 1000)
    let topRight = CGRect(x: 800, y: 0, width: 800, height: 500)
    let bottomRight = CGRect(x: 800, y: 500, width: 800, height: 500)
    let all: [(id: WindowID, rect: CGRect)] = [(1, left), (2, topRight), (3, bottomRight)]
    expect(neighbor(of: topRight, direction: .left, among: all.filter { $0.id != 2 }) == 1, "left of the top-right window is the left window")
    expect(neighbor(of: topRight, direction: .down, among: all.filter { $0.id != 2 }) == 3, "below the top-right window is the bottom-right window")
    expect(neighbor(of: bottomRight, direction: .up, among: all.filter { $0.id != 3 }) == 2, "above the bottom-right window is the top-right window")
    expect(neighbor(of: left, direction: .left, among: all.filter { $0.id != 1 }) == nil, "nothing is left of the leftmost window")
    expect(neighbor(of: left, direction: .right, among: all.filter { $0.id != 1 }) == 2, "right of the left window is the nearer of the two")
}

// Config.
do {
    let config = Config.parse(defaultConfigText)
    expect(config.errors.isEmpty, "the default config has no errors: \(config.errors)")
    expect(config.gapsIn == 5 && config.gapsOut == 10 && config.borderSize == 3, "general settings are read from a block")
    expect(config.borderColors.count == 2 && config.borderAngle == 45, "a gradient border has two colours and an angle")
    expect(config.bindings.count == 42, "the default config has 42 bindings (found \(config.bindings.count))")
    let first = config.bindings[0]
    expect(first.modifiers == .option && first.keyCode == 4 && first.dispatcher == "movefocus" && first.argument == "l", "$mod expands to ALT")
    expect(config.bindings.contains { $0.dispatcher == "exec" && $0.argument == "open -na Terminal" }, "exec keeps its whole command")
    expect(config.rules.count == 2 && config.rules[0].matches(appName: "system settings", bundleID: ""), "window rules match the app name without regard to case")

    let custom = Config.parse("""
    $mainMod = SUPER
    $mainModShift = SUPER SHIFT
    gaps_in = 8
    col.active_border = 0xff89b4fa
    bind = $mainModShift, Q, exec, echo a, b
    bind = $mainMod, nope, workspace, 1
    bind = HYPER, a, workspace, 1
    bind = ALT, a, teleport, 1
    windowrule = workspace 3, com.apple.Safari
    windowrule = sideways, Safari
    gaps_out = lots
    mystery = 1
    block {
    """)
    expect(custom.gapsIn == 8, "settings work outside a block too")
    expect(custom.borderColors == [RGBA(red: 0x89 / 255, green: 0xb4 / 255, blue: 0xfa / 255, alpha: 1)], "0xaarrggbb colours are read")
    expect(custom.bindings.count == 1 && custom.bindings[0].modifiers == [.command, .shift] && custom.bindings[0].argument == "echo a, b", "the longer variable name wins and commas stay in exec")
    expect(custom.rules == [WindowRule(action: .workspace(3), app: "com.apple.Safari")], "workspace rules are read")
    expect(custom.errors.count == 7, "each bad line is reported once (found \(custom.errors.count): \(custom.errors))")
    expect(custom.gapsOut == 10, "a bad value leaves the default in place")
}

print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
