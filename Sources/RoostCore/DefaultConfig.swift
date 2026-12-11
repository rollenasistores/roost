/// Written to ~/.config/roost/roost.conf the first time Roost starts.
public let defaultConfigText = """
# Roost reads this file when it starts and again every time you save it.
# The syntax follows Hyprland: key = value, name { } blocks, $variables, and # for comments.

general {
    gaps_in = 5          # each window is inset by this much on the sides it shares with another window
    gaps_out = 10        # distance between the windows and the edge of the screen
    smart_gaps = true    # no gaps or border when only one window is open on a workspace
    layout = dwindle     # dwindle, master, or monocle
    border_size = 3      # 0 turns the border off
    col.active_border = rgba(33ccffee) rgba(00ff99ee) 45deg
}

decoration {
    # rounding = 12      # corner radius of the border; leave it out to match this version of macOS
}

dwindle {
    split_ratio = 0.5    # share of the space the existing window keeps when a new one opens beside it
}

# SUPER is Command, ALT is Option. ALT is the default because macOS and most apps already use Command.
$mod = ALT

bind = $mod, H, movefocus, l
bind = $mod, J, movefocus, d
bind = $mod, K, movefocus, u
bind = $mod, L, movefocus, r

# movewindow swaps the focused window with its neighbour in that direction.
bind = $mod SHIFT, H, movewindow, l
bind = $mod SHIFT, J, movewindow, d
bind = $mod SHIFT, K, movewindow, u
bind = $mod SHIFT, L, movewindow, r

# resizeactive takes "x y" in points: how far to grow (or shrink, when negative) the focused window.
bind = $mod CTRL, H, resizeactive, -40 0
bind = $mod CTRL, J, resizeactive, 0 40
bind = $mod CTRL, K, resizeactive, 0 -40
bind = $mod CTRL, L, resizeactive, 40 0

bind = $mod, F, fullscreen,
bind = $mod, V, togglefloating,
bind = $mod, S, togglesplit,
bind = $mod, M, cyclelayout,
bind = $mod, SPACE, windowswitcher,
bind = $mod, GRAVE, togglespecialworkspace,
bind = $mod SHIFT, GRAVE, movetospecialworkspace,
bind = $mod, Q, killactive,
bind = $mod, RETURN, exec, open -na Terminal

bind = $mod, 1, workspace, 1
bind = $mod, 2, workspace, 2
bind = $mod, 3, workspace, 3
bind = $mod, 4, workspace, 4
bind = $mod, 5, workspace, 5
bind = $mod, 6, workspace, 6
bind = $mod, 7, workspace, 7
bind = $mod, 8, workspace, 8
bind = $mod, 9, workspace, 9
bind = $mod, 0, workspace, 10
bind = $mod, TAB, workspace, previous

bind = $mod SHIFT, 1, movetoworkspace, 1
bind = $mod SHIFT, 2, movetoworkspace, 2
bind = $mod SHIFT, 3, movetoworkspace, 3
bind = $mod SHIFT, 4, movetoworkspace, 4
bind = $mod SHIFT, 5, movetoworkspace, 5
bind = $mod SHIFT, 6, movetoworkspace, 6
bind = $mod SHIFT, 7, movetoworkspace, 7
bind = $mod SHIFT, 8, movetoworkspace, 8
bind = $mod SHIFT, 9, movetoworkspace, 9
bind = $mod SHIFT, 0, movetoworkspace, 10

# Window rules take an app name or a bundle identifier.
windowrule = float, System Settings
windowrule = float, Calculator
# windowrule = workspace 2, Safari
# windowrule = ignore, com.example.app

# exec-once = open -a Terminal
"""
