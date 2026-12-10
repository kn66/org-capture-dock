# org-capture-dock

Keep an Org capture field at the edge of your screen for tasks and notes. Saving clears the current draft. If saving fails, your draft stays in the field.

## Install and configure

Requires graphical Emacs 29.1 or later and Org 9.6 or later. Run `M-x package-install-file` and select `org-capture-dock.el` from this repository.

Run `M-x customize-group RET org-capture-dock RET` to set the capture template key. Use `%i` in the template body where the task text should go. You can add a separate template to keep your usual interactive capture workflow.

```elisp
(with-eval-after-load 'org-capture
  (add-to-list 'org-capture-templates
               '("d" "Dock task" entry
                 (file "~/org/inbox.org")
                 "* TODO %i\n%U")))
(setq org-capture-dock-template-key "d")
```

Create `~/org/` before using this example. Org handles the target, template expansion, prompts, and saving. The dock inserts your text literally at `%i`, so template Lisp expressions and prompts cannot use the draft as input. The dock requires a template that saves its target, so omit `:no-save`.

## Set up your desktop

### Windows 10 and 11

Run `M-x org-capture-dock-start` in native graphical Emacs. The dock requests always-on-top placement. To keep it visible across virtual desktops, open Task View with **Win+Tab**, right-click the dock window, and select **Show this window on all desktops**. Pin it again after stopping and restarting the dock.

### macOS

Run `M-x org-capture-dock-start` in the NS build of graphical Emacs. The dock uses the selected monitor's work area and requests a window level above ordinary windows. To show it across Spaces, Control-click the Emacs icon in the macOS Dock and choose **Options → Assign To → All Desktops**. This setting applies to all Emacs windows. Full-screen Spaces and Stage Manager are untested.

### X11

Use graphical Emacs where `(window-system)` returns `x`. The dock places the frame at the edge of the monitor's work area. It requests above-window stacking and visibility on every desktop when the window manager advertises `_NET_WM_STATE_ABOVE` and `_NET_WM_DESKTOP`, respectively. With a tiling window manager, add a floating rule. Under XWayland, the compositor decides which requests to honor.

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

### Sway and i3

These rules float the dock and keep it visible across workspaces on the same output. Adjust the top and left offsets to clear any panels.

```text
for_window [title="^org-capture-dock$"] floating enable, border pixel 1, sticky enable, move position 16 36
no_focus [title="^org-capture-dock$"]
for_window [title="^Org Capture Dock Calendar$"] floating enable
```

Use Wayland Emacs with Sway and X11 Emacs with i3. If Sway declines a focus request from Emacs, click the field or use Sway's `[title="^org-capture-dock$"] focus` command. If the i3 rule conflicts with the Emacs position settings, remove `move position` from the rule.

### Other Wayland compositors

Use graphical Emacs with the PGTK backend. Configure edge placement, floating, initial focus, and the target output through your compositor. Match the window titles `org-capture-dock` for the field and `Org Capture Dock Calendar` for the calendar.

In KWin, use Window Rules to set the position, screen, virtual desktops, and stacking. In niri, use `open-floating`, `open-focused`, `open-on-output`, and `default-floating-position`. A regular niri window belongs to a single workspace.

## Capture a task

Click the input field or run `M-x org-capture-dock-focus`. For keyboard-only use, switch to Emacs through your window manager and run the focus command.

On Windows, macOS, X11, and Hyprland, the dock grows toward the middle of the monitor. The edge nearest the side where you placed it stays fixed while you type or delete text. The input scrolls horizontally when the dock reaches its width limit. On other Wayland compositors, the dock uses a fixed width and scrolls horizontally.

- **Enter** opens the same Org date picker as `C-c C-s` in a separate frame, with today as the default. Type a date or use the calendar controls, then press **Enter** to save the entry with `SCHEDULED`.
- **Shift+Enter** saves without asking for a date. Use this shortcut for templates whose type is anything other than `entry`.
- **C-g** cancels the date picker and returns to the field with your draft.
- **C-c C-q** closes the field.

If you use an input method editor (IME), commit the composition before using a capture shortcut. Composition behavior depends on the IME and the Emacs GUI backend. The field shows **Saved** and clears after a successful capture. It shows **Failed** and keeps your draft if an error occurs. See `*Messages*` for details. If a custom Org hook fails after saving, check the target before retrying.

| Command | Action |
| --- | --- |
| `org-capture-dock-start` | Show the field |
| `org-capture-dock-stop` | Close the field and keep any draft for the current Emacs session |
| `org-capture-dock-toggle` | Toggle the field's visibility |
| `org-capture-dock-focus` | Focus the field, opening it if needed |

## Capture and find a note

Click **Note** to open the multiline field and **TODO** to return to tasks. You can also switch with **C-c C-m**. Write a title on the first line and the note on the following lines. Press **Enter** to add a line. Click **Save** or press **C-c C-c** to save. After saving a note, the dock returns to **TODO** and restores any task draft. Each mode keeps its own draft when you switch manually.

The dock saves each note through Org capture in a separate file. By default it creates `notes/` inside `org-directory`. For example, a note titled `GitLab deployment` might be saved as `~/org/notes/20261210-143205--GitLab-deployment.org`. The file records the full title and creation time.

For a note containing a password, select **Encrypt** before saving. **C-c C-e** also toggles encryption in Note mode. Emacs uses its built-in EasyPG integration with GnuPG to save the note as `.org.gpg`. Use a title you can search for, such as the service name, and put account details in the encrypted body. The filename stays visible. If encryption fails or you cancel it, the draft stays in the dock.

To find a note by title, run `M-x find-name-dired` in the notes directory and enter a pattern such as `*GitLab*`. To search the contents of ordinary notes, run `M-x rgrep` there with `*.org` as the file pattern. Open an encrypted note in Emacs and use **C-s** after decrypting it.

## Customize

| Option | Description |
| --- | --- |
| `org-capture-dock-template-key` | Org capture template key |
| `org-capture-dock-note-directory` | Directory for note files. Relative paths start in `org-directory`. The default is `notes` |
| `org-capture-dock-width` | Base width in character columns. On backends with automatic resizing, the available space limits growth. On other backends, this is the requested fixed width |
| `org-capture-dock-display-style` | `auto` or `overlay`. Both use an overlay in the current implementation |
| `org-capture-dock-movable` | Defaults to `t` to request a title bar and keep the dock where you drag it. Set to `nil` for a borderless dock that returns to its configured corner when Emacs manages placement. Reopen the dock to apply. On Wayland, the compositor controls window decorations and movement |
| `org-capture-dock-position` | Work-area corner when Emacs places the frame |
| `org-capture-dock-margin` | Work-area margin in pixels when Emacs places the frame |
| `org-capture-dock-monitor` | Monitor name when Emacs places the frame. Defaults to the invoking frame's monitor |
| `org-capture-dock-prompt` | Face used for the field label |

The dock uses the Emacs theme and inherits the invoking frame's font. Stop and restart the dock after changing its size or position. Where the Wayland compositor manages placement, use its rules to set the position and output.

## Platform support

Status describes dock visibility across ordinary workspaces. **Verified** applies to the test environment listed. **Partial** means the field opens, with limits on placement or visibility across workspaces. All display modes use ordinary windows or overlays. Reserving space at the screen edge is unsupported.

| Environment | Status | Display and setup | Additional dependencies | Limits | Verification |
| --- | --- | --- | --- | --- | --- |
| Windows 10 and 11 | Implemented, unverified | Overlay. Pin in Task View | None | Pin again after recreating the window | No hardware testing |
| macOS | Partial | Overlay. Assign Emacs to all desktops if needed | None | Spaces assignment applies to all Emacs windows | No hardware testing |
| Linux X11 with EWMH | Verified | Overlay. Uses features advertised by the window manager | None | Placement, stacking, and pinning depend on the window manager | Openbox and Xvfb. No physical display testing |
| Hyprland on Wayland | Verified | Floating window with the Lua rule above | None | Ordinary workspaces on the same output | Nested Hyprland |
| Sway on Wayland | Verified | Floating window with the Sway rule above | None | Ordinary workspaces on the same output | Headless Sway. No physical display testing |
| COSMIC on Wayland | Partial | Regular window. Position manually as needed | None | Automatic placement, above-window stacking, and workspace pinning are unavailable through the package | No hardware testing |
| niri on Wayland | Partial | Floating window with niri window rules | None | A regular window belongs to a single workspace | No hardware testing |
| KDE Plasma on Wayland | Implemented, unverified | Overlay. Set position, stacking, and desktops in KWin rules | None | Depends on KWin rules and focus settings | No hardware testing |
| KDE Plasma on X11 | Implemented, unverified | EWMH overlay. Add KWin rules if needed | None | Depends on KWin settings | No hardware testing |
| GNOME on Wayland | Partial | Regular window. Use window-menu controls where available | None | No automatic placement | No hardware testing |
| GNOME on X11, where available | Implemented, unverified | EWMH overlay | None | Depends on Mutter settings | No hardware testing |
| i3 on X11 | Implemented, unverified | Floating window with the i3 rule above | None | Pinning applies on the same output | No hardware testing |
| Xfce on X11 | Implemented, unverified | EWMH overlay | None | Depends on Xfwm settings | No hardware testing |
| Cinnamon on X11 | Implemented, unverified | EWMH overlay | None | Depends on Muffin settings | No hardware testing |
| MATE on X11 | Implemented, unverified | EWMH overlay | None | Depends on Marco settings | No hardware testing |
| LXQt on X11 | Implemented, unverified | EWMH overlay with a compatible window manager | None | Depends on the selected window manager | Openbox tested separately. LXQt untested |
| Xfce, Cinnamon, MATE, and LXQt with a Wayland session | Partial | Regular window. Set placement through compositor rules | None | Depends on the selected compositor | No hardware testing |
| Terminal Emacs | Unsupported | Requires a graphical frame | N/A | Cannot create a desktop window | N/A |

See the platform notes for the design rationale and protocol references. [Display behavior and platform notes](PLATFORM.md)

## Test on your desktop

1. Create a capture template that writes to a temporary file. With another application open, start the dock and check its placement and whether opening it steals focus. Focus the dock explicitly, then stop and restart it.
2. Switch ordinary workspaces and check how the dock stacks against floating and full-screen windows. The dock can be covered by full-screen or lock-screen windows.
3. Place a second monitor to the left or above your primary monitor and change the target monitor. Check placement after changing resolution or scale and after waking from sleep. If the display layout changes, restart the dock to refresh the work area.
4. Commit text using a Japanese IME. Press **Enter**, select a date, then cancel with **C-g** and confirm your draft remains. Select and confirm a date again. Check that Org saves `SCHEDULED` and clears the field. Repeat with **Shift+Enter**.
5. Quit Emacs with the dock open and confirm the window disappears. To check resource use, sample the same idle Emacs process before and after showing the dock.

Openbox and Xvfb tests covered edge placement, focus on startup, above-window stacking, workspace switching, capture, stopping the dock, and cleanup on Emacs exit. One four-second idle sample per state recorded 0 ms of Emacs CPU time before opening the dock and 10 ms after opening it. Resident memory increased by 2,400 KiB. The samples cover the Emacs process only.

Headless Sway tests covered focus on startup, workspace switching on one output, a scale change on a second output, full-screen application geometry, capture and cancellation through the calendar, and stopping and exiting. Nested Hyprland tests covered placement, workspace switching, and scheduled and unscheduled capture. Physical monitor hot-plugging, sleep and wake, and Japanese IME input remain untested.

## Run the automated tests

The ERT suite exercises Org capture, draft retention on failure, monitor selection, and dock placement and resizing on monitors with negative coordinates.

```sh
emacs -Q --batch -L . -l test/org-capture-dock-test.el -f ert-run-tests-batch-and-exit
```
