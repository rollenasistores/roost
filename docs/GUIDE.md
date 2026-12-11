# Roost User Guide & Tutorials

Welcome to **Roost** — a native, Hyprland-inspired dynamic tiling window manager for macOS.

This guide walks you through setup, everyday workflows, layouts, mouse controls, `roostctl` scripting, and a ready-to-use **JaKooLit-style** config preset.

---

## 1. Installation & First Launch

### Option A: Download a signed & notarized release (Recommended)
1. Download `Roost-<version>.zip` from [GitHub Releases](https://github.com/rollenasistores/roost/releases/latest).
2. Unzip and drag **Roost.app** into `/Applications`.
3. Open **Roost.app**.
4. Grant **Accessibility** access when prompted (**System Settings → Privacy & Security → Accessibility → enable Roost**).

Roost starts tiling the moment Accessibility is turned on.

### Option B: Build from source
```bash
git clone https://github.com/rollenasistores/roost.git
cd roost
scripts/build.sh --run
```

---

## 2. Core Workflow Tutorial (5 Minutes)

### Step 1: Workspaces (Instant, Zero Slide Delay)
Roost gives you **10 virtual workspaces** (`1` through `0`) on a single macOS Space.
- Press **`⌥ + 1` … `⌥ + 0`** to switch workspaces instantly.
- Press **`⌥ + Shift + 1` … `⌥ + Shift + 0`** to move the focused window to another workspace and follow it.
- Press **`⌥ + Ctrl + 1` … `⌥ + Ctrl + 0`** to send a window silently to another workspace without leaving your current one.
- Press **`⌥ + Tab`** to jump back to your previous workspace, or **`⌥ + [` / `⌥ + ]`** for previous/next workspace.

**Pro tip:** Assign each role its own workspace so windows never get cramped:
- **Workspace 1:** Code editor / IDE
- **Workspace 2:** Browser
- **Workspace 3:** Terminals
- **Workspace 4:** Chat / Notes

### Step 2: Layouts (`⌥ + M`)
Press **`⌥ + M`** to cycle layouts on the current workspace (an animated HUD pill confirms the active layout):
- **Master-Stack (`master`)**: One large main window on the left (default 60%), with secondary windows stacked neatly on the right. Best for coding on a laptop screen.
- **Dwindle (`dwindle`)**: Classic Hyprland spiral — each new window splits the focused window along its longer side.
- **Monocle (`monocle`)**: Every tiled window fills the workspace; use **`⌥ + C`** / **`⌥ + Shift + C`** to flip through them.

### Step 3: Focus, Swap & Resize
- **Focus:** `⌥ + H / J / K / L` (or `⌥ + Arrow keys`)
- **Swap:** `⌥ + Shift + H / J / K / L` (or `⌥ + Shift + Arrow keys`)
- **Resize:** `⌥ + Ctrl + H / J / K / L` (or `⌥ + Ctrl + Arrow keys`)
- **Fullscreen:** `⌥ + F` (fills the screen area without triggering macOS's slow native fullscreen Space)
- **Floating (Window Mode):** `⌥ + Space` (or `⌥ + V`) toggles a window between floating and tiled.

### Step 4: Hyprland-Style Mouse Controls
You don't need to aim for tiny titlebars or window edges:
- **Hold `⌥` + Left-Click Drag** anywhere inside a window to **move** it (drop a tiled window onto another to **swap** them).
- **Hold `⌥` + Right-Click Drag** anywhere inside a window to **resize** it (in Master-Stack and Dwindle, neighboring windows automatically resize to follow!).

### Step 5: Scratchpad (Special Workspace)
Keep a floating Terminal, Notes, or Chat window one keystroke away from any workspace:
- **`⌥ + Shift + U`** (or `⌥ + Shift + \``): Move the active window into/out of the scratchpad.
- **`⌥ + U`** (or `⌥ + \``): Pop up or hide your scratchpad over whichever workspace you're currently on.

### Step 6: Fuzzy Window Switcher
- **`⌥ + Shift + D`** (or `windowswitcher`): Opens a Spotlight-style search palette listing every open window across all 10 workspaces + Scratchpad. Type an app name or window title and press `Enter` to jump straight to it.

---

## 3. Configuration (`~/.config/roost/roost.conf`)

Roost creates `~/.config/roost/roost.conf` on first launch and **auto-reloads** every time you save it. Any syntax errors are shown in the menu bar menu without breaking the rest of your config.

### Key Settings
| Setting | Example | Description |
| :--- | :--- | :--- |
| `gaps_in` | `4` | Inner gap between adjacent tiled windows |
| `gaps_out` | `6` | Outer gap from screen edges |
| `smart_gaps` | `true` | Hides gaps and border when only 1 window is open |
| `layout` | `master` | Default layout: `dwindle`, `master`, or `monocle` |
| `master_ratio` | `0.6` | Width share of the master window (`0.2` to `0.85`) |
| `border_size` | `1` | Active window border thickness (`0` disables it) |
| `col.active_border` | `rgba(33ccffee) rgba(00ff99ee) 45deg` | Flowing gradient border colors & angle |
| `rounding` | `10` | Border corner radius (omit to match macOS) |
| `workspace_monitor` | `1, 0` | Pin workspace `1` to monitor index `0` |
| `windowrule` | `workspace 2, Google Chrome` | Auto-route, `float`, `tile`, or `ignore` apps |

### Ready-to-Use JaKooLit Preset
Paste this into `~/.config/roost/roost.conf` for a clean Arch/Hyprland JaKooLit workflow with zero macOS `⌘` shortcut conflicts:

```ini
general {
    gaps_in = 4
    gaps_out = 6
    smart_gaps = true
    layout = master
    border_size = 1
    col.active_border = rgba(33ccffee) rgba(00ff99ee) 45deg
}

decoration {
    rounding = 10
}

$mod = ALT

# Apps & Tools
bind = $mod, RETURN, exec, open -na Terminal
bind = $mod, E, exec, open -a Finder
bind = $mod, B, exec, open -a "Google Chrome"
bind = $mod, D, spotlight,
bind = $mod SHIFT, D, windowswitcher,
bind = $mod SHIFT, S, exec, screencapture -i -c

# Window actions
bind = $mod, Q, killactive,
bind = $mod, F, fullscreen,
bind = $mod, SPACE, togglefloating,
bind = $mod, M, cyclelayout,
bind = $mod, U, togglespecialworkspace,
bind = $mod SHIFT, U, movetospecialworkspace,
bind = $mod, C, cyclenext,
bind = $mod SHIFT, C, cyclenext, prev
bind = $mod, O, moveworkspacetomonitor,

# Workspaces
bind = $mod, BRACKETLEFT, workspace, prev
bind = $mod, BRACKETRIGHT, workspace, next
bind = $mod, TAB, workspace, previous
bind = $mod, 1, workspace, 1
bind = $mod, 2, workspace, 2
bind = $mod, 3, workspace, 3
# ... up to 0 (workspace 10)

# Window rules
windowrule = float, System Settings
windowrule = float, Calculator
windowrule = workspace 2, Google Chrome
windowrule = workspace 3, Terminal
```

---

## 4. Scripting with `roostctl`

Roost exposes a local Unix socket (`/tmp/roost.sock`) so you can control it from the terminal, shell scripts, or Raycast:

```bash
# List occupied workspaces and their active layout
roostctl workspaces

# List all managed windows
roostctl windows

# Dispatch any Roost action
roostctl workspace 2
roostctl cyclelayout
roostctl togglespecialworkspace
```

---

## 5. Troubleshooting

- **Roost says "waiting for Accessibility access" even though it's toggled ON:**
  If you rebuilt Roost with a different code signature, reset the stale TCC entry once:
  ```bash
  tccutil reset Accessibility dev.roost.app
  ```
  Then re-enable Roost in **System Settings → Privacy & Security → Accessibility**.
- **An app refuses to shrink into a small tile:**
  Some apps (like System Settings or fixed-size utilities) enforce a minimum window width. Roost clamps them so they never hang off-screen, or you can float them permanently with:
  ```ini
  windowrule = float, App Name
  ```
- **Inspect live window state:**
  Send `USR1` to write a full diagnostic dump to `~/Library/Logs/Roost/roost.log`:
  ```bash
  kill -USR1 $(pgrep -x Roost)
  ```
