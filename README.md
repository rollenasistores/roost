<p align="center"><img src="docs/icon.png" width="128" alt="Roost icon"></p>
<h1 align="center">Roost</h1>
<p align="center">Dynamic tiling for macOS, in the manner of Hyprland.</p>

<p align="center"><img src="docs/roost.svg" width="100%" alt="Four windows opening one after another. Each new window splits the space of the one before it, and the newest has a gradient border."></p>

Roost arranges your windows for you. Open a window and it takes half of the space of the one you were in; close it and the space goes back. You move between windows and workspaces from the keyboard, and the config file reads like `hyprland.conf`.

- **Three layouts (`ALT + M`).** Dwindle, Master-Stack, and Monocle — with smart gaps when only one window is open.
- **Ten workspaces + Scratchpad.** Switching is instant with an animated HUD, plus a floating scratchpad (`ALT + U`) accessible from anywhere.
- **Keyboard & mouse first.** Focus, swap, resize, float, fullscreen, fuzzy window switcher, and Hyprland-style **`ALT` + Left/Right Drag** anywhere on a window to move or resize.
- **Animated flowing gradient border** that slides smoothly to the focused window.
- **Plain text config + `roostctl` CLI** that reloads on save and scripts over a local Unix socket.

👉 **New to Roost?** Read the full [User Guide & Tutorials](docs/GUIDE.md) (including a ready-to-use JaKooLit preset, `roostctl` examples, and troubleshooting).

## What it cannot do

macOS does not let anything replace its compositor, so Roost moves and resizes windows through the Accessibility API, the same way yabai, AeroSpace and Amethyst do. That sets some limits:

- No window animations, blur or opacity. Those need System Integrity Protection turned off, which Roost never asks for.
- The border is a separate transparent window that follows the focused one. It cannot restyle the window itself.
- Some apps refuse to go below a minimum size and will overlap their neighbours in a small tile. Float them with a window rule.
- Workspaces are Roost's own. Windows on a hidden workspace are pushed just past a corner of the screen, where one point of them stays visible. Use a single macOS Space per display.
- Multiple displays are supported in the code but have not been run on more than one yet.

Roost is new (0.1.0). The layout and the config parser have automated checks; the window handling has had little real-world use so far, so expect rough edges.

## Install

Download the signed and notarized **Roost.zip** from [GitHub Releases](https://github.com/rollenasistores/roost/releases/latest), unzip it into `/Applications`, and open **Roost.app**.

Or build from source (macOS 13+ and Xcode Command Line Tools):

```bash
git clone https://github.com/rollenasistores/roost.git
cd roost
scripts/build.sh --run
```

On first launch macOS asks for **Accessibility** access (System Settings › Privacy & Security › Accessibility). Roost starts tiling the moment you turn it on.

## Shortcuts

`ALT` is the Option key. These are the defaults; change them in the config.

| Keys | Action |
| --- | --- |
| `ALT` + `H` `J` `K` `L` | Focus the window to the left, below, above, right |
| `ALT` `SHIFT` + `H` `J` `K` `L` | Swap the window with its neighbour in that direction |
| `ALT` `CTRL` + `H` `J` `K` `L` | Resize the window |
| `ALT` + `1` … `0` | Go to workspace 1 … 10 |
| `ALT` `SHIFT` + `1` … `0` | Move the window to that workspace and follow it |
| `ALT` + `TAB` | Go back to the previous workspace |
| `ALT` + `F` | Let the window fill the screen, and back |
| `ALT` + `V` | Float the window, or tile it again |
| `ALT` + `S` | Turn a side-by-side split into a stacked one, and back |
| `ALT` + `Q` | Close the window |
| `ALT` + `RETURN` | Open a new Terminal window |

Holding Option normally types special characters, so a bound combination no longer types its character. If you need one (Option-N for ñ is not bound by default), remove or change that binding.

## Config

Roost writes `~/.config/roost/roost.conf` on first launch and reloads it whenever the file changes. Problems are listed in the menu bar menu, and the lines without problems still apply.

```ini
general {
    gaps_in = 5
    gaps_out = 10
    border_size = 3
    col.active_border = rgba(33ccffee) rgba(00ff99ee) 45deg
}

$mod = ALT
bind = $mod, H, movefocus, l
bind = $mod SHIFT, 2, movetoworkspace, 2
bind = $mod, RETURN, exec, open -na Terminal

windowrule = float, Calculator
windowrule = workspace 2, Safari
exec-once = open -a Terminal
```

| Setting | Meaning |
| --- | --- |
| `gaps_in` | Inset of each window on the sides it shares with another window. Neighbours end up twice this far apart. |
| `gaps_out` | Distance between the windows and the edge of the screen. |
| `border_size` | Thickness of the border. `0` turns it off. |
| `col.active_border` | One colour, or several and an angle for a gradient. `rgba(rrggbbaa)`, `rgb(rrggbb)` or `0xaarrggbb`. |
| `rounding` | Corner radius of the border. Leave it out to match your version of macOS. |
| `split_ratio` | Share of the space the existing window keeps when a new one opens beside it (`0.1` to `0.9`). |
| `windowrule` | `float`, `tile`, `ignore` or `workspace N`, then an app name or bundle identifier. |
| `exec-once` | A shell command to run when Roost starts. |

`bind = MODIFIERS, key, action, argument`. Modifiers are `SUPER` (Command), `ALT` (Option), `CTRL` and `SHIFT`.

| Action | Argument |
| --- | --- |
| `movefocus` | `l`, `r`, `u` or `d` |
| `movewindow` (or `swapwindow`) | `l`, `r`, `u` or `d` |
| `resizeactive` | `x y` in points, such as `40 0` or `0 -40` |
| `workspace` | `1` to `10`, `next`, `prev` or `previous` |
| `movetoworkspace` | A workspace number. The view follows the window. |
| `movetoworkspacesilent` | A workspace number. The view stays where it is. |
| `togglefloating`, `fullscreen`, `togglesplit`, `killactive` | None |
| `cyclenext` | Nothing, or `prev` |
| `exec` | A shell command |

## Menu bar

The menu bar item shows the workspaces that have windows, with the current one in bold. Its menu pauses tiling (which also brings every hidden window back), opens the config, turns on launch at login and shows the log at `~/Library/Logs/Roost/roost.log`.

Quitting Roost puts every hidden window back on screen. If it is ever killed without the chance to do that, start it again and the windows return.

## Development

```bash
swift run RoostCheck     # checks for the layout and the config parser
scripts/build.sh --run   # build the app and start it
kill -USR1 $(pgrep -x Roost)   # write what Roost believes about every window to the log
```

`Sources/RoostCore` holds the layout tree and the config parser and has no dependency on the window server. `Sources/Roost` is the app: the Accessibility calls, shortcuts, border and menu bar item.
