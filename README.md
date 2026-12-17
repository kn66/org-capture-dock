# org-capture-dock

Schedule Org tasks and save notes from a small Emacs window that stays at the edge of your screen.

![Scheduling a task and saving a note with org-capture-dock.](assets/org-capture-dock-demo.gif)

## Why I built it

I use `org-capture` to add tasks to a file I track in `org-agenda`. For each task, I had to switch to Emacs, press `C-c c`, type the task, schedule it with `C-c C-s`, and save with `C-c C-c`. As work piled up, I often put off recording a task and then forgot about it.

Most of my tasks fit on one line and need a date. So I built a dock I could leave open, with **Enter** bound to the date picker. When I just want to jot something down, I switch to **Note**.

## Quick start

Requires graphical Emacs 29.1 or later and Org 9.6 or later. The installation step uses Git.

1. Run `M-x package-vc-install RET` and enter the repository URL:

   ```text
   https://github.com/kn66/org-capture-dock.git
   ```

2. Choose a file for your tasks. This example uses `~/org/inbox.org`. Create the directory and file if needed, or replace both paths below with your own. If you already use `d`, choose an unused key in both places.

   The capture template tells `org-capture` where to save tasks. The first block tells `org-agenda` to read that same file. Skip it if your agenda already includes the file or its directory. If you keep your agenda file list in a separate text file, add the path there instead.

   Add the following to your Emacs configuration and evaluate it.

   ```elisp
   (with-eval-after-load 'org
     (add-to-list 'org-agenda-files "~/org/inbox.org"))

   (with-eval-after-load 'org-capture
     (add-to-list 'org-capture-templates
                  '("d" "Dock task" entry
                    (file "~/org/inbox.org")
                    "* TODO %i\n%U")))
   (setq org-capture-dock-template-key "d")
   ```

3. On tiling desktops, apply the window rules for [Hyprland](PLATFORM.md#hyprland) or [Sway and i3](PLATFORM.md#sway-and-i3).
4. Run `M-x org-capture-dock-start`. Click in the dock to start typing.

## Schedule a task

1. In **TODO** mode, type a task on one line, such as `Send the invoice`.
2. Press **Enter** to open the date picker. Choose a date or keep today's date.
3. Press **Enter** to save. The dock clears the input and Org adds a `TODO` entry with a `SCHEDULED` date to your file.

To check the setup, schedule a task for today and run `M-x org-agenda RET a`. If the agenda is already open, press `g` there to refresh it.

To save without a date, press **Shift+Enter** instead of opening the date picker.

## Save a note

Click **Note** or press `C-c C-m`. Type the title on the first line. Press **Enter** to add a body, then click **Save** or press `C-c C-c`.

The dock saves each note as a separate file and switches back to **TODO**. By default, notes go in the `notes/` subdirectory of `org-directory`.

### Encrypt a note

You can save sensitive information, such as passwords and recovery codes, in encrypted notes.

Before saving, make sure **Encrypt** is checked. Click **Encrypt** or press `C-c C-e` to toggle it. When enabled, the dock uses GnuPG to encrypt the note and saves it as an `.org.gpg` file.

> [!WARNING]
> The filename is derived from the note title and remains visible. Keep sensitive information in the body.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| **Enter** | Open the date picker in **TODO** or insert a newline in **Note** |
| **Shift+Enter** or `C-c C-c` | Save an unscheduled task or a note |
| `C-c C-m` | Switch drafts and keep each draft’s cursor position and undo history |
| `C-g` | Cancel the date picker and keep the draft |
| `C-c C-e` | Toggle note encryption with GnuPG. The filename stays visible |
| `C-c C-q` | Close the dock |

If saving fails, the dock keeps your draft. Check `*Messages*` for details.

## Customize

Run `M-x customize-group RET org-capture-dock RET` to change the template key, note directory, size, or position.

To use your own task template, choose an `entry` template with `%i` for the task text. Omit `:no-save`.

## Test environments

I currently test on [Omarchy with Hyprland](PLATFORM.md#hyprland) and [Windows](PLATFORM.md#windows-10-and-11).

See [desktop setup](PLATFORM.md#desktop-setup) for other window managers and [test results](PLATFORM.md#test-on-your-desktop) for details.

## Run tests

```sh
emacs -Q --batch -L . -l test/org-capture-dock-test.el -f ert-run-tests-batch-and-exit
```
