# Display behavior and platform notes

## Desktop setup

The dock uses a regular Emacs window and leaves the desktop work area unchanged. Your desktop controls whether it stays above other windows and follows you across workspaces.

On Windows, macOS, X11, and Hyprland, the dock grows toward the middle of the monitor. The edge nearest the side where you placed it stays fixed while you type or delete text. The input scrolls horizontally when the dock reaches its width limit. On other Wayland compositors, the dock uses a fixed width and scrolls horizontally.

### Hyprland

Add this rule to your Lua configuration and reload Hyprland. If the dock is already open, stop it. Run `M-x org-capture-dock-start` to open it with the new rule.

```lua
hl.window_rule({
  match = { initial_title = "^org-capture-dock$" },
  float = true,
  pin = true,
  no_initial_focus = true,
  no_anim = true,
  border_size = 1,
  move = { 16, "monitor_h-window_h-16" },
})
```

This opens the field in the bottom-left corner, where it grows to the right. If you move it to the right half of the output, it grows to the left. Adjust the offsets in logical pixels to clear existing panels. To choose an output, add a rule entry such as `monitor = "eDP-1"`. For older Hyprland releases, use the syntax documented for your version. Pinning applies to ordinary workspaces on the same output. Floating and full-screen windows can cover the dock. [Hyprland window rules](https://wiki.hypr.land/configuring/core/rules/window-rules/)

With native Wayland Emacs, the dock uses Hyprland's Lua dispatchers through `hyprctl` to resize the floating frame. If you copied an older version of this rule, remove its `size` entry and recreate the dock.

If tiling leaves the calendar too narrow, float the calendar opened by the dock with this rule.

```lua
hl.window_rule({
  match = { initial_title = "^Org Capture Dock Calendar$" },
  float = true,
  center = true,
})
```

### Windows 10 and 11

Run `M-x org-capture-dock-start` in native graphical Emacs. The dock requests always-on-top placement. To keep it visible across virtual desktops, open Task View with **Win+Tab**, right-click the dock window, and select **Show this window on all desktops**. Pin it again after stopping and restarting the dock.

### Sway and i3

These rules float the dock and keep it visible across workspaces on the same output. Adjust the top and left offsets to clear any panels.

```text
for_window [title="^org-capture-dock$"] floating enable, border pixel 1, sticky enable, move position 16 36
no_focus [title="^org-capture-dock$"]
for_window [title="^Org Capture Dock Calendar$"] floating enable
```

Use Wayland Emacs with Sway and X11 Emacs with i3. If Sway declines a focus request from Emacs, click the field or use Sway's `[title="^org-capture-dock$"] focus` command. If the i3 rule conflicts with the Emacs position settings, remove `move position` from the rule.

### macOS

Run `M-x org-capture-dock-start` in the NS build of graphical Emacs. The dock uses the selected monitor's work area and requests a window level above ordinary windows. To show it across Spaces, Control-click the Emacs icon in the macOS Dock and choose **Options → Assign To → All Desktops**. This setting applies to all Emacs windows. Full-screen Spaces and Stage Manager are untested.

### X11

Use graphical Emacs where `(window-system)` returns `x`. The dock places the frame at the edge of the monitor's work area. It requests above-window stacking and visibility on every desktop when the window manager advertises `_NET_WM_STATE_ABOVE` and `_NET_WM_DESKTOP`, respectively. With a tiling window manager, add a floating rule. Under XWayland, the compositor decides which requests to honor.

### Other Wayland compositors

Use graphical Emacs with the PGTK backend. Configure edge placement, floating, initial focus, and the target output through your compositor. Match the window titles `org-capture-dock` for the field and `Org Capture Dock Calendar` for the calendar.

On GNOME and COSMIC, you may need to position the dock manually. In KWin, use Window Rules to set the position, screen, virtual desktops, and stacking. In niri, use `open-floating`, `open-focused`, `open-on-output`, and `default-floating-position`. A regular niri window belongs to a single workspace.

### Test on your desktop

1. Create a capture template that writes to a temporary file. With another application open, start the dock and check its placement and whether opening it steals focus. Focus the dock explicitly, then stop and restart it.
2. Switch ordinary workspaces and check how the dock stacks against floating and full-screen windows. The dock can be covered by full-screen or lock-screen windows.
3. Place a second monitor to the left or above your primary monitor and change the target monitor. Check placement after changing resolution or scale and after waking from sleep. If the display layout changes, restart the dock to refresh the work area.
4. Commit text using a Japanese IME. Press **Enter**, select a date, then cancel with **C-g** and confirm your draft remains. Select and confirm a date again. Check that Org saves `SCHEDULED` and clears the field. Repeat with **Shift+Enter**.
5. Quit Emacs with the dock open and confirm the window disappears. To check resource use, sample the same idle Emacs process before and after showing the dock.

Openbox and Xvfb tests covered edge placement, focus on startup, above-window stacking, workspace switching, capture, stopping the dock, and cleanup on Emacs exit. One four-second idle sample per state recorded 0 ms of Emacs CPU time before opening the dock and 10 ms after opening it. Resident memory increased by 2,400 KiB. The samples cover the Emacs process only.

Headless Sway tests covered focus on startup, workspace switching on one output, a scale change on a second output, full-screen application geometry, capture and cancellation through the calendar, and stopping and exiting. Nested Hyprland tests covered placement, workspace switching, and scheduled and unscheduled capture. Physical monitor hot-plugging, sleep and wake, and Japanese IME input remain untested.

## Related tools and package name

`org-capture-pop-frame` opens an Emacs frame for an individual capture. Yequake shows and hides dedicated Emacs frames. Org Protocol passes text from external applications to Org capture. `org-capture-dock` keeps its input field open between captures while Org expands templates and saves entries. [org-capture-pop-frame](https://github.com/tumashu/org-capture-pop-frame) · [Yequake](https://github.com/alphapapa/yequake) · [Org Protocol](https://orgmode.org/manual/The-capture-protocol.html)

On December 9, 2026, the locally cached GNU ELPA, NonGNU ELPA, and MELPA indexes contained no exact match for `org-capture-dock`. All three copies were dated December 6, 2026. The check covered those snapshots of the public indexes. [GNU ELPA](https://elpa.gnu.org/packages/) · [NonGNU ELPA](https://elpa.nongnu.org/nongnu/) · [MELPA](https://melpa.org/)

## Overlay and edge reservation

A separate graphical Emacs frame reuses Emacs buffers, themes, fonts, and input methods. The `z-group` parameter requests a stacking order, and `no-focus-on-map` requests that the frame open without taking focus. The window system decides whether to honor each request. Positioning a normal window at a screen edge leaves the desktop work area unchanged. [Emacs frame position parameters](https://www.gnu.org/software/emacs/manual/html_node/elisp/Position-Parameters.html) · [Emacs window management parameters](https://www.gnu.org/software/emacs/manual/html_node/elisp/Management-Parameters.html)

| Approach | Display and input behavior | Trade-off |
| --- | --- | --- |
| Graphical Emacs frame | A one-line overlay. Stacking and workspace pinning depend on the desktop environment | Used on all supported backends. Reuses Emacs input handling without adding a separate process or polling timer |
| Wayland Layer Shell | A supporting compositor anchors a surface to an output. A positive exclusive zone reserves space. Version 4 adds on-demand keyboard focus | Edge reservation would require creating a layer surface. An existing XDG toplevel cannot be converted into one. [Layer Shell protocol](https://github.com/swaywm/wlr-protocols/blob/master/unstable/wlr-layer-shell-unstable-v1.xml) |
| X11 Dock and Strut | EWMH identifies a dock with `_NET_WM_WINDOW_TYPE_DOCK` and describes its reserved edge with `_NET_WM_STRUT_PARTIAL` | A strut is relative to the whole X screen, so monitor layout can affect what space other windows lose. The package uses a regular window that requests stacking and desktop visibility. [EWMH window properties](https://specifications.freedesktop.org/wm/latest/ar01s05.html) |
| Windows AppBar | Registers with the Windows Shell, negotiates edge coordinates, and receives work-area change notifications | Reservation requires native notification handling and deregistration on exit. Emacs frame parameters cover the overlay. [Microsoft AppBar documentation](https://learn.microsoft.com/en-us/windows/win32/shell/application-desktop-toolbars) |
| macOS NSPanel | A nonactivating panel can appear without activating the app. Window collection behavior controls participation in Spaces | A possible native overlay. Full-screen Spaces and Stage Manager would require separate verification. [NSPanel style](https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/nonactivatingpanel) · [Window collection behavior](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct) |

## Desktop-specific behavior

The table lists capabilities documented by each desktop. See [Platform support](README.md#platform-support) for current testing.

| Environment | Persistent display options |
| --- | --- |
| Windows 10 and 11 | Native Emacs implements `(z-group . above)` with `HWND_TOPMOST` and `SWP_NOACTIVATE`. The Windows backend has no `sticky` implementation. Use Task View to pin the window across desktops, and check the pin after recreating the window. [Emacs Windows backend](https://github.com/emacs-mirror/emacs/blob/master/src/w32fns.c) · [Microsoft's Task View pinning instructions](https://blogs.windows.com/windows-insider/2016/04/06/announcing-windows-10-insider-preview-build-14316/) |
| macOS | NS Emacs uses `z-group` to request a level above ordinary windows. AppKit exposes `canJoinAllSpaces`. The package leaves Spaces assignment to the standard macOS controls. [AppKit Spaces behavior](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct/canjoinallspaces) · [Assign an app to Spaces](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac) |
| Hyprland | Match the frame with `match.initial_title` in `hl.window_rule`. Use `float`, `pin`, and `no_initial_focus` to control startup and visibility. `move` takes monitor-local coordinates. Pinning applies to floating windows, which can still overlap. [Hyprland window rules](https://wiki.hypr.land/configuring/core/rules/window-rules/) |
| Sway | `floating enable` and `sticky enable` keep a window visible across workspaces on the same output. Sway also implements Layer Shell for clients that need edge reservation. [sway(5)](https://github.com/swaywm/sway/blob/master/sway/sway.5.scd) · [Sway Layer Shell implementation](https://github.com/swaywm/sway/blob/master/sway/desktop/layer_shell.c) |
| COSMIC | COSMIC Panel implements its own edge panels and docks. A separate client could reserve space through Layer Shell, subject to coordination with existing panels and keyboard focus. [COSMIC Panel](https://github.com/pop-os/cosmic-panel) · [Layer Shell compositor support](https://wayland.app/protocols/wlr-layer-shell-unstable-v1) |
| niri | niri can place Layer Shell clients on an output. Layer rules match a surface namespace and are separate from regular window rules. Full-screen windows can hide the top layer. [niri layer rules](https://niri-wm.github.io/niri/Configuration%3A-Layer-Rules.html) · [niri window rules](https://niri-wm.github.io/niri/Configuration%3A-Window-Rules.html) |
| GNOME on Wayland | GTK Layer Shell lists GNOME Wayland as unsupported. A GNOME Shell extension could use Mutter's `make_above`, `stick`, and `move_frame` for additional window controls. [GTK Layer Shell compatibility](https://github.com/wmww/gtk-layer-shell) · [Mutter window API](https://mutter.gnome.org/meta/class.Window.html) |
| KDE Plasma | KWin rules set position, stacking, and virtual desktops. KDE's LayerShellQt is an option for Wayland clients that need to reserve space. [KWin window rule attributes](https://docs.kde.org/stable_kf6/en/kwin/kcontrol/windowspecific/attributes.html) · [LayerShellQt](https://github.com/KDE/layer-shell-qt) |
| i3 on X11 | A floating window with `sticky enable` stays visible across workspaces on its output. i3 places dock-type windows in a dock area. [i3 User's Guide](https://i3wm.org/docs/userguide.html) |
| Xfce on X11 | Xfwm can stick a window in the same position across workspaces. EWMH struts can reserve space. Under Wayland, the compositor determines the available controls. [Xfwm documentation](https://docs.xfce.org/xfce/xfwm4/start) · [Xfwm sticky window controls](https://mail.xfce.org/pipermail/xfce4-commits/2011-March/018055.html) |
| Cinnamon | Muffin uses EWMH on X11. Under Wayland, Muffin controls placement and focus. [Muffin source](https://github.com/linuxmint/muffin) |
| MATE | Marco implements EWMH and ICCCM. Its window manager settings take precedence over client requests for placement and focus. [Marco source](https://github.com/mate-desktop/marco) |
| LXQt | The selected X11 window manager or Wayland compositor determines the available controls. [LXQt window managers on X11](https://github.com/lxqt/lxqt/wiki/Window-managers-%28X11%29) · [LXQt Wayland sessions](https://github.com/lxqt/lxqt-wayland-session) |

## Backend behavior

- **X11.** The package reads `_NET_SUPPORTED` from the root window of the invoking frame's display. If it advertises `_NET_WM_STATE_ABOVE`, the package requests above-window stacking through `z-group`. If it advertises `_NET_WM_DESKTOP`, the package sends an EWMH message after mapping the window with the all-desktops value `0xffffffff`. The window manager controls tiling and focus. [EWMH root window properties](https://specifications.freedesktop.org/wm/latest/ar01s03.html) · [EWMH application window properties](https://specifications.freedesktop.org/wm/latest/ar01s05.html)
- **macOS and Windows.** The package uses Emacs's `z-group` parameter. On NS, Windows, and X11 backends where Emacs manages placement, the dock uses the current monitor's work area after a move. A dock fixed to a corner uses the work area selected at startup. Restart a fixed dock to refresh its work area after a monitor layout change. [Emacs frame position parameters](https://www.gnu.org/software/emacs/manual/html_node/elisp/Position-Parameters.html) · [Emacs NS backend](https://github.com/emacs-mirror/emacs/blob/master/src/nsterm.m)
- **Wayland.** The PGTK backend creates an XDG Shell toplevel. The compositor controls its placement, output, and stacking. On Hyprland, the dock uses `hyprctl` to read compositor coordinates and resize the floating window. On other PGTK backends, the dock keeps its base width and the input scrolls horizontally. [XDG Shell protocol](https://gitlab.freedesktop.org/wayland/wayland-protocols/-/blob/main/stable/xdg-shell/xdg-shell.xml) · [Hyprland dispatchers](https://wiki.hypr.land/configuring/core/dispatchers/)
