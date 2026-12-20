;;; org-capture-dock.el --- Keep an Org capture input at the screen edge -*- lexical-binding: t; -*-

;; Author: kn66
;; Assisted-by: Codex:GPT-6
;; Maintainer: kn66
;; URL: https://github.com/kn66/org-capture-dock
;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1") (org "9.6"))
;; Keywords: outlines, convenience
;; SPDX-License-Identifier: GPL-3.0-or-later

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.
;;
;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Schedule tasks and save standalone notes from a small graphical frame.
;; Set `org-capture-dock-template-key' to the key of an Org entry template
;; containing %i, then run M-x org-capture-dock-start.  Press RET to pick
;; a date or S-RET to save without scheduling.  Use C-c C-m to switch
;; between task and note drafts and C-c C-c to save a note.
;;
;; See the project README for a sample template and desktop setup.

;;; Code:

(require 'org-capture)
(require 'cal-x)
(require 'cl-lib)
(require 'map)
(require 'seq)
(require 'subr-x)

(defvar org-time-was-given)
(defvar recentf-exclude)
(declare-function x-window-property "xfns.c")
(declare-function x-send-client-message "xfns.c")

(defgroup org-capture-dock nil
  "An always-visible input for Org capture."
  :group 'org-capture)

(defcustom org-capture-dock-template-key "t"
  "Key of an existing Org capture template containing a plain %i."
  :package-version '(org-capture-dock . "0.1.0")
  :type 'string)

(defcustom org-capture-dock-note-directory "notes"
  "Directory for standalone notes, absolute or relative to `org-directory'."
  :package-version '(org-capture-dock . "0.1.0")
  :type 'directory)

(defcustom org-capture-dock-width 42
  "Base width of the input frame in character columns.
Where the frame can be positioned, it grows within the monitor's work area.
Otherwise it keeps its base width and the input scrolls horizontally."
  :package-version '(org-capture-dock . "0.1.0")
  :type '(restricted-sexp :tag "Columns" :value 42
                          :match-alternatives
                          ((lambda (n) (and (integerp n) (> n 0))))
                          :type-error "Width must be a positive integer"))

(defcustom org-capture-dock-movable t
  "Whether to request a title bar and allow manual placement of the dock.
When non-nil, resizing the input keeps the edge nearest the side
of the monitor where the dock was placed.
Restart the dock after changing this option."
  :package-version '(org-capture-dock . "0.1.0")
  :type 'boolean)

(defcustom org-capture-dock-position 'bottom-right
  "Corner of the monitor work area to use when Emacs places the frame.
Set this in the compositor's window rule when placement is compositor-managed."
  :package-version '(org-capture-dock . "0.1.0")
  :type '(choice (const top-left) (const top-right)
                 (const bottom-left) (const bottom-right)))

(defcustom org-capture-dock-margin 8
  "Distance in pixels from the work area edges when Emacs places the frame."
  :package-version '(org-capture-dock . "0.1.0")
  :type 'natnum)

(defcustom org-capture-dock-monitor nil
  "Name of the monitor, or nil for the invoking frame's monitor.
Use the name in `display-monitor-attributes-list'.  When placement is
compositor-managed, select the monitor in the compositor's window rule."
  :package-version '(org-capture-dock . "0.1.0")
  :type '(choice (const :tag "Invoking frame's monitor" nil) string))

(defface org-capture-dock-prompt '((t :inherit shadow))
  "Face of the input label.")

(defvar org-capture-dock--frame nil)
(defvar org-capture-dock--buffer nil)
(defvar-local org-capture-dock--prompt nil)
(defvar-local org-capture-dock--kind 'todo)
(defvar-local org-capture-dock--other-buffer nil)
(defvar org-capture-dock--resize-timer nil)
(defvar org-capture-dock--resize-process nil)
(defvar-local org-capture-dock--encrypt nil)
(defvar org-capture-dock--submitting nil)

(defun org-capture-dock--resize-plan (rect workarea requested-width state
                                          &optional fixed-edge)
  "Return (LEFT WIDTH STATE) for RECT in WORKAREA.
REQUESTED-WIDTH includes frame decorations.  FIXED-EDGE, when supplied,
pins that edge to the work area margin.  STATE is from the previous plan.
Remember positions on both sides of a request while a window manager can
still report the old position."
  (pcase-let* ((`(,left ,top ,width ,_) rect)
               (`(,area-left ,_ ,area-width ,_) workarea)
               (`(,edge ,anchor ,previous-area ,expected ,before ,_) state)
               (position (cons left top))
               (margin (min org-capture-dock-margin (/ (1- area-width) 2)))
               (min-left (+ area-left margin))
               (max-right (+ area-left area-width (- margin))))
    (cond
     (fixed-edge
      (setq edge fixed-edge
            anchor (if (eq edge 'right) max-right min-left)))
     ((and (equal workarea previous-area)
           (or (equal position expected) (equal position before))))
     (t
      (setq edge (if (>= (+ (* 2 (- left area-left)) width) area-width)
                     'right 'left)
            anchor (if (eq edge 'right) (+ left width) left))))
    (let* ((right (eq edge 'right))
           (anchor (if right
                       (min max-right (max (1+ min-left) anchor))
                     (max min-left (min (1- max-right) anchor))))
           (target-width (min requested-width
                              (if right (- anchor min-left) (- max-right anchor))))
           (target-left (if right (- anchor target-width) anchor)))
      (list target-left target-width
            (list edge anchor workarea (cons target-left top) position target-width)))))

(defun org-capture-dock--wanted-body-width (window limit)
  "Return the desired pixel width of WINDOW, measuring text up to LIMIT."
  (let* ((char-width (frame-char-width (window-frame window)))
         (text-width (car (window-text-pixel-size window nil nil limit))))
    (* char-width (max org-capture-dock-width
                       (1+ (ceiling text-width char-width))))))

(defun org-capture-dock--resized-top (top height target-height workarea)
  "Return the new top edge within WORKAREA for a change to TARGET-HEIGHT.
TOP and HEIGHT describe the original frame in pixels."
  (pcase-let ((`(,_ ,area-top ,_ ,area-height) workarea))
    (let ((bottom (if org-capture-dock-movable
                      (> (+ (* 2 (- top area-top)) height) area-height)
                    (memq org-capture-dock-position '(bottom-left bottom-right)))))
      (max area-top (min (+ area-top area-height (- target-height))
                         (if bottom (+ top height (- target-height)) top))))))

(defun org-capture-dock--resize-native (frame window &optional lines)
  "Fit FRAME to the text in WINDOW using native frame operations.
If LINES is non-nil, also request that many lines of height."
  (let* ((fixed-workarea (frame-parameter frame 'org-capture-dock-workarea))
         (monitor (frame-monitor-attributes frame))
         (workarea (or fixed-workarea (alist-get 'workarea monitor)
                       (alist-get 'geometry monitor)))
         (position (frame-position frame)))
    (when (and workarea (> (nth 2 workarea) 0) position)
      (pcase-let* ((`(,left . ,top) position)
                   (outer-width (frame-outer-width frame))
                   (overhead (- outer-width (window-body-width window t)))
                   (requested
                    (+ overhead (org-capture-dock--wanted-body-width
                                 window (max 1 (- (nth 2 workarea) overhead)))))
                   (rect (list left top outer-width (frame-outer-height frame)))
                   (previous-plan
                    (frame-parameter frame 'org-capture-dock-resize-state))
                   (fixed-edge
                    (when fixed-workarea
                      (if (memq org-capture-dock-position '(top-right bottom-right))
                          'right 'left)))
                   (`(,target-left ,target-width ,state)
                    (org-capture-dock--resize-plan
                     rect workarea requested previous-plan fixed-edge))
                   (`(,_ ,_ ,_ (,previous-left . ,_) ,_ ,previous-width)
                    previous-plan)
                   (frame-resize-pixelwise t)
                   (parameters nil))
        (set-frame-parameter frame 'org-capture-dock-resize-state state)
        (when (or (/= target-left left)
                  (and previous-plan (/= target-left previous-left)))
          (push `(top . (+ ,top)) parameters)
          (push `(left . (+ ,target-left)) parameters))
        (when (or (/= target-width outer-width)
                  (and previous-plan (/= target-width previous-width)))
          (push `(width . (text-pixels . ,(max 1 (+ (frame-text-width frame)
                                                   (- target-width outer-width)))))
                parameters))
        (when lines
          (let* ((height (frame-outer-height frame))
                 (new-height (+ height (- (* lines (frame-char-height frame))
                                          (frame-text-height frame))))
                 (new-top (org-capture-dock--resized-top top height
                                                         new-height workarea)))
            (setf (alist-get 'height parameters) lines
                  (alist-get 'top parameters) (list '+ new-top))))
        (when parameters
          (modify-frame-parameters frame parameters))))))

(defun org-capture-dock--hyprland-batch (hyprctl command window lines receive)
  "Run COMMAND through HYPRCTL and pass its output to RECEIVE.
If the command or RECEIVE fails, fall back to LINES for WINDOW."
  (let ((default-directory "/")
        (frame (window-frame window))
        (buffer (window-buffer window))
        chunks)
    (condition-case nil
        (progn
          (setq org-capture-dock--resize-process
                (make-process
                 :name "org-capture-dock-hyprctl"
                 :command (list hyprctl "--batch" command)
                 :connection-type 'pipe :noquery t :coding 'utf-8-unix
                 :filter (lambda (_ output) (push output chunks))
                 :sentinel
                 (lambda (process _event)
                   (when (and (eq process org-capture-dock--resize-process)
                              (memq (process-status process) '(exit signal)))
                     (setq org-capture-dock--resize-process nil)
                     (when (and (eq frame org-capture-dock--frame)
                                (window-live-p window)
                                (eq buffer (window-buffer window)))
                       (with-current-buffer buffer
                         (unless (and (zerop (process-exit-status process))
                                      (condition-case nil
                                          (funcall receive (apply #'concat (nreverse chunks)))
                                        (error nil)))
                           (when lines (set-frame-height frame lines)))))))))
          (process-put org-capture-dock--resize-process :lines lines)
          t)
      (file-error nil))))

(defun org-capture-dock--hyprland-workarea (monitor)
  "Return the usable rectangle of Hyprland MONITOR in logical pixels."
  (pcase-let (((map scale reserved transform width height x y) monitor))
    (when (and (numberp scale) (> scale 0))
      (pcase-let ((`(,left ,top ,right ,bottom) reserved))
        (when (cl-oddp transform)
          (cl-rotatef width height))
        (list (+ x left)
              (+ y top)
              (- (floor width scale) left right)
              (- (floor height scale) top bottom))))))

(defun org-capture-dock--resize-hyprland (frame window &optional lines)
  "Start fitting FRAME to WINDOW and optional height LINES via Hyprland."
  (when-let* ((hyprctl (executable-find "hyprctl"))
              (query (concat "j/clients;j/monitors"
                             (when (eq (window-system frame) 'x)
                               ";j/getoption xwayland.force_zero_scaling"))))
    (org-capture-dock--hyprland-batch
     hyprctl query window lines
     (lambda (output)
       (with-temp-buffer
         (insert output)
         (goto-char (point-min))
         (org-capture-dock--hyprland-apply hyprctl frame window lines))))))

(defun org-capture-dock--hyprland-apply (hyprctl frame window lines)
  "Read HYPRCTL query results and fit FRAME to WINDOW and LINES."
  (when-let*
      ((clients (json-parse-buffer :array-type 'list :object-type 'alist))
       (monitors (json-parse-buffer :array-type 'list :object-type 'alist))
       (client (seq-find
                (pcase-lambda ((map floating pid title))
                  (and (eq floating t)
                       (equal pid (emacs-pid))
                       (equal title (frame-parameter frame 'title))))
                clients))
       (address (alist-get 'address client))
       ((string-match-p "\\`0x[[:xdigit:]]+\\'" address))
       (monitor (seq-find
                 (lambda (entry) (equal (alist-get 'id entry) (alist-get 'monitor client)))
                 monitors))
       (workarea (org-capture-dock--hyprland-workarea monitor))
       ((> (nth 2 workarea) 0))
       (scale (alist-get 'scale monitor))
       (size-ratio
        (if (and (eq (window-system frame) 'x) (/= scale 1))
            (let ((option (json-parse-buffer :object-type 'alist)))
              (pcase (or (alist-get 'bool option) (alist-get 'int option))
                ((or :false 0) 1)
                ((or 't 1) (/ 1.0 scale))))
          1)))
    (pcase-let* ((`(,left ,top) (alist-get 'at client))
                 (`(,width ,height) (alist-get 'size client))
                 ;; Emacs can still report the old text area after a border
                 ;; change.  The root window spans the space between borders.
                 (border-delta (- (* 2 (frame-internal-border-width frame))
                                  (- (frame-pixel-width frame) (window-pixel-width window))))
                 (target-height (if lines
                                    (round (* size-ratio
                                              (+ border-delta
                                                 (- (frame-pixel-height frame)
                                                    (frame-text-height frame))
                                                 (* lines (frame-char-height frame)))))
                                  height))
                 (target-top (if lines
                                 (org-capture-dock--resized-top
                                  top height target-height workarea)
                               top))
                 (body-width (window-body-width window t))
                 (wanted (org-capture-dock--wanted-body-width
                          window (max 1 (ceiling (nth 2 workarea) size-ratio))))
                 (requested (round (* size-ratio
                                      (+ border-delta (frame-pixel-width frame)
                                         (- wanted body-width)))))
                 (`(,target-left ,target-width ,state)
                  (org-capture-dock--resize-plan
                   (list left top width height) workarea requested
                   (frame-parameter frame 'org-capture-dock-resize-state))))
      (if (and (= target-left left) (= target-width width) (= target-height height))
          (progn (set-frame-parameter frame 'org-capture-dock-resize-state state) t)
        (org-capture-dock--hyprland-batch
         hyprctl
         (format (concat "dispatch hl.dsp.window.resize({x=%d,y=%d,window=\"address:%s\"});"
                         "dispatch hl.dsp.window.move({x=%d,y=%d,window=\"address:%s\"})")
                 target-width target-height address target-left target-top address)
         window lines
         (lambda (output)
           (when (equal (split-string output) '("ok" "ok"))
             (set-frame-parameter frame 'org-capture-dock-resize-state state)
             t)))))))

(defun org-capture-dock--cancel-resize ()
  "Discard any pending resize of the dock."
  (when-let* ((process org-capture-dock--resize-process))
    (setq org-capture-dock--resize-process nil)
    (delete-process process))
  (when org-capture-dock--resize-timer
    (cancel-timer org-capture-dock--resize-timer)
    (setq org-capture-dock--resize-timer nil)))

(defun org-capture-dock--lines ()
  "Return the current draft's height in lines."
  (if (eq org-capture-dock--kind 'note) 7 1))

(defun org-capture-dock--border-changed-p (frame)
  "Return non-nil if FRAME's internal border changed since the last fit."
  (when-let* ((previous (frame-parameter frame 'org-capture-dock-border-width)))
    (/= previous (frame-internal-border-width frame))))

(defun org-capture-dock--check-border (window)
  "Queue a fit if WINDOW's frame border changed without a resize."
  (let ((frame org-capture-dock--frame))
    (when (and (eq frame (window-frame window))
               (not org-capture-dock--resize-timer)
               (org-capture-dock--border-changed-p frame))
      (setq org-capture-dock--resize-timer
            (run-at-time 0 nil #'org-capture-dock--resize-after-input
                         frame org-capture-dock--buffer)))))

(defun org-capture-dock--resize-after-input (frame buffer)
  "Resize FRAME if BUFFER is still visible and needs a new size."
  (setq org-capture-dock--resize-timer nil)
  (when (and (eq frame org-capture-dock--frame) (frame-live-p frame)
             (eq buffer (window-buffer (frame-root-window frame))))
    (with-current-buffer buffer
      (let* ((window (frame-root-window frame))
             (width (window-body-width window t)))
        (when (or (org-capture-dock--border-changed-p frame)
                  org-capture-dock--resize-process
                  (/= width (org-capture-dock--wanted-body-width window width)))
          (org-capture-dock--fit-width frame))))))

(defun org-capture-dock--queue-resize (&rest _)
  "Fit the visible draft once after a burst of edits."
  (when (and (not org-capture-dock--resize-timer)
             (frame-live-p org-capture-dock--frame)
             (eq (current-buffer) org-capture-dock--buffer))
    (setq org-capture-dock--resize-timer
          (run-with-idle-timer 0.08 nil #'org-capture-dock--resize-after-input
                               org-capture-dock--frame (current-buffer)))))

(defun org-capture-dock--fit-width (&optional frame lines)
  "Fit the dock FRAME to its contents, optionally setting its height to LINES."
  (let* ((frame (or frame org-capture-dock--frame))
         (window (and (frame-live-p frame) (frame-root-window frame))))
    (when (and window (eq (window-buffer window) (current-buffer)))
      (when (org-capture-dock--border-changed-p frame)
        (setq lines (org-capture-dock--lines)))
      (set-frame-parameter frame 'org-capture-dock-border-width
                           (frame-internal-border-width frame))
      (when (and (not lines) org-capture-dock--resize-process)
        (setq lines (process-get org-capture-dock--resize-process :lines)))
      (org-capture-dock--cancel-resize)
      (pcase (frame-parameter frame 'org-capture-dock-resize-backend)
        ('hyprland
         (unless (org-capture-dock--resize-hyprland frame window lines)
           (when lines (set-frame-height frame lines))))
        ('native (org-capture-dock--resize-native frame window lines))
        (_ (when lines (set-frame-height frame lines)))))))

(defun org-capture-dock--button (label command help &optional active)
  "Return LABEL as a button that runs COMMAND and displays HELP on hover.
If ACTIVE is non-nil, highlight the button as selected."
  (let* ((click (lambda (event)
                  (interactive "e")
                  (with-selected-window (posn-window (event-start event))
                    (funcall command))))
         (map (define-keymap "<mouse-1>" click "<header-line> <mouse-1>" click)))
    (propertize label 'keymap map 'local-map map 'mouse-face 'highlight
                'help-echo (lambda (window _object _position)
                             (with-current-buffer (window-buffer window)
                               (substitute-command-keys help)))
                'face (if active 'bold 'link))))

(defun org-capture-dock--status (&optional label face help lines)
  "Refresh dock controls and optionally show LABEL in FACE with tooltip HELP.
When LINES is non-nil, request that many lines of height."
  (let* ((note (eq org-capture-dock--kind 'note))
         (controls
          (concat
           (org-capture-dock--button (if note "TODO" "[TODO]")
                                     (lambda () (org-capture-dock--select-kind 'todo))
                                     "Write a TODO (\\[org-capture-dock-toggle-kind])" (not note))
           " "
           (org-capture-dock--button (if note "[Note]" "Note")
                                     (lambda () (org-capture-dock--select-kind 'note))
                                     "Write a standalone note (\\[org-capture-dock-toggle-kind])" note)
           (when note
             (concat " " (org-capture-dock--button
                          (if org-capture-dock--encrypt "[x] Encrypt" "[ ] Encrypt")
                          #'org-capture-dock-toggle-encryption
                          "Toggle encryption (\\[org-capture-dock-toggle-encryption])")
                     " " (org-capture-dock--button
                          "Save" #'org-capture-dock-submit "Save note (\\[org-capture-dock-submit])")))
           (when label (propertize (concat " · " label) 'face face 'help-echo help)))))
    (setq-local header-line-format (when note controls))
    (overlay-put org-capture-dock--prompt 'before-string
                 (if note
                     (propertize "Title: " 'face 'org-capture-dock-prompt)
                   (concat controls (propertize " › " 'face 'org-capture-dock-prompt))))
    (force-mode-line-update))
  (org-capture-dock--fit-width nil lines))

(defun org-capture-dock--other-draft-changed-mode-p ()
  "Return non-nil if the other draft has left the dock mode."
  (and (buffer-live-p org-capture-dock--other-buffer)
       (with-current-buffer org-capture-dock--other-buffer
         (not (derived-mode-p 'org-capture-dock-mode)))))

(defun org-capture-dock--select-kind (kind &optional label face)
  "Switch to the draft for KIND and display optional LABEL in FACE."
  (unless (eq kind org-capture-dock--kind)
    (when org-capture-dock--submitting (user-error "Capture is in progress"))
    (when (org-capture-dock--other-draft-changed-mode-p)
      (with-current-buffer org-capture-dock--other-buffer
        (user-error "Run %s in %s to resume the draft"
                    (substitute-command-keys "\\[org-capture-dock-mode]")
                    (buffer-name))))
    (let ((source (current-buffer))
          (window (selected-window)))
      (unless (buffer-live-p org-capture-dock--other-buffer)
        (setq org-capture-dock--other-buffer
              (generate-new-buffer (if (eq kind 'note)
                                       "*Org Capture Dock Note*"
                                     "*Org Capture Dock*")))
        (with-current-buffer org-capture-dock--other-buffer
          (setq org-capture-dock--kind kind
                org-capture-dock--other-buffer source)
          (org-capture-dock-mode)))
      (with-window-non-dedicated window
        (set-window-buffer window org-capture-dock--other-buffer))
      (set-buffer (window-buffer window))
      (when (eq source org-capture-dock--buffer)
        (setq org-capture-dock--buffer (current-buffer))))
    (org-capture-dock--status label face nil (org-capture-dock--lines))))

(defun org-capture-dock--check-mode ()
  "Reject draft commands outside the dock."
  (unless (derived-mode-p 'org-capture-dock-mode)
    (user-error "Use this command in the Org capture dock")))

(defun org-capture-dock-toggle-kind ()
  "Switch between the TODO and note drafts."
  (interactive nil org-capture-dock-mode)
  (org-capture-dock--check-mode)
  (org-capture-dock--select-kind (if (eq org-capture-dock--kind 'todo) 'note 'todo)))

(defun org-capture-dock-toggle-encryption ()
  "Toggle EasyPG encryption for notes."
  (interactive nil org-capture-dock-mode)
  (org-capture-dock--check-mode)
  (unless (eq org-capture-dock--kind 'note) (user-error "Switch to Note first"))
  (when org-capture-dock--submitting (user-error "Capture is in progress"))
  (setq org-capture-dock--encrypt (not org-capture-dock--encrypt))
  (org-capture-dock--status))

(defun org-capture-dock-return ()
  "Insert a newline in a note or schedule a TODO."
  (interactive nil org-capture-dock-mode)
  (org-capture-dock--check-mode)
  (if (eq org-capture-dock--kind 'note) (newline)
    (org-capture-dock-submit-scheduled)))

(defvar-keymap org-capture-dock-mode-map
  :doc "Keys for the Org capture dock input buffer."
  "RET" #'org-capture-dock-return
  "S-RET" #'org-capture-dock-submit
  "S-<return>" #'org-capture-dock-submit
  "C-c C-c" #'org-capture-dock-submit
  "C-c C-m" #'org-capture-dock-toggle-kind
  "C-c C-e" #'org-capture-dock-toggle-encryption
  "C-c C-q" #'org-capture-dock-stop)

(dolist (variable '(org-capture-dock--kind org-capture-dock--other-buffer
                    org-capture-dock--encrypt))
  (put variable 'permanent-local t))

(define-derived-mode org-capture-dock-mode text-mode "Capture Dock"
  "Edit a TODO or a standalone note for Org capture.

In a TODO draft, \\[org-capture-dock-return] prompts for a scheduled date.
In a note, it inserts a newline.

Use \\[org-capture-dock-submit] to save a TODO without a date or save a note.
Use \\[org-capture-dock-toggle-kind] to switch between drafts.
Use \\[org-capture-dock-stop] to close the dock and keep both drafts.

\\{org-capture-dock-mode-map}"
  :after-hook (when (eq org-capture-dock--kind 'todo) (auto-fill-mode -1))
  (setq-local mode-line-format nil
              header-line-format nil
              truncate-lines t
              hscroll-margin 0
              hscroll-step 1
              display-line-numbers nil
              show-trailing-whitespace nil)
  (unless (buffer-file-name (buffer-base-buffer))
    (auto-save-mode -1))
  (setq org-capture-dock--prompt (make-overlay (point-min) (point-min)))
  (add-hook 'change-major-mode-hook
            (lambda () (delete-overlay org-capture-dock--prompt)) nil t)
  (add-hook 'kill-buffer-hook
            (lambda ()
              (when (eq (current-buffer) org-capture-dock--buffer)
                (org-capture-dock--cancel-resize)
                (setq org-capture-dock--buffer org-capture-dock--other-buffer)))
            nil t)
  (add-hook 'pre-redisplay-functions #'org-capture-dock--check-border nil t)
  (add-hook 'window-size-change-functions #'org-capture-dock--place-after-resize nil t)
  (add-hook 'after-change-functions #'org-capture-dock--queue-resize nil t)
  (org-capture-dock--status))

(defun org-capture-dock--check-target (target)
  "Prevent saving another unfinished Org capture along with TARGET."
  (let ((base (or (buffer-base-buffer target) target)))
    (when (seq-some (lambda (buffer)
                      (and (eq (buffer-base-buffer buffer) base)
                           (buffer-local-value 'org-capture-mode buffer)))
                    (buffer-list))
      (user-error "Finish or cancel the active Org capture in %s first"
                  (buffer-name base)))))

(defun org-capture-dock--rollback ()
  "Remove the current capture before Org detaches its markers."
  (when-let* ((beg (org-capture-get :begin-marker 'local))
              (end (org-capture-get :end-marker 'local)))
    (org-with-wide-buffer
      (delete-region beg end))))

(defun org-capture-dock--headline-rollback (start)
  "Return a function to remove an unchanged heading Org appended at START.
Return nil if Org used an existing heading."
  (org-with-point-at start
    (save-match-data
      (when (and (looking-at "\n?\\(\\* [^\n]*\n\\)\\'")
                 (= (match-beginning 1) (org-capture-get :pos)))
        (let ((text (match-string-no-properties 0)))
          (lambda ()
            (goto-char start)
            (when (equal text (buffer-substring-no-properties (point) (point-max)))
              (delete-region (point) (point-max)))))))))

(defun org-capture-dock--datetree-rollback (original)
  "Return a function to restore ORIGINAL if the generated tree is unchanged."
  (let ((hash (buffer-hash))
        trimmed)
    (goto-char (org-capture-get :pos))
    (org-end-of-subtree t t)
    ;; Cancelling an entry can consume the blank before the next sibling.
    (when (and (not (eobp)) (org-previous-line-empty-p))
      (setq trimmed (concat (buffer-substring-no-properties (point-min) (1- (point)))
                            (buffer-substring-no-properties (point) (point-max)))))
    (lambda ()
      (when (or (equal hash (buffer-hash))
                (and trimmed
                     (equal trimmed (buffer-substring-no-properties (point-min) (point-max)))))
        (replace-region-contents (point-min) (point-max) (lambda () original))))))

(cl-defstruct org-capture-dock--target
  "State retained across Org capture setup, finalization and cleanup."
  buffer clean-hash restriction rollback)

(defun org-capture-dock--rollback-target (target)
  "Undo generated headings in TARGET and clear its modified flag if unchanged."
  (let ((buffer (org-capture-dock--target-buffer target))
        (rollback (org-capture-dock--target-rollback target))
        (clean-hash (org-capture-dock--target-clean-hash target)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (org-with-wide-buffer
          (when rollback (funcall rollback))
          (when (and clean-hash (equal clean-hash (buffer-hash)))
            (set-buffer-modified-p nil)))))))

(defun org-capture-dock--restore-restriction (target)
  "Restore TARGET's original narrowing and point after Org exits."
  (pcase (org-capture-dock--target-restriction target)
    (`(,start ,end ,position)
     (when (marker-buffer start)
       (with-current-buffer (marker-buffer start)
         (narrow-to-region start end)
         (goto-char position))))))

(defun org-capture-dock--start-capture (token target)
  "Start Org capture for TOKEN and record cleanup state in TARGET."
  ;; For ID targets Org widens before recording the target region.
  (let* ((kind (car-safe (nth 3 org-capture-entry)))
         (id-target (eq kind 'id))
         (probe (if id-target 'org-capture-target-buffer
                  'org-capture-put-target-region-and-position))
         snapshot
         (remember-target
          (lambda (&optional buffer)
            (with-current-buffer (or buffer (current-buffer))
              (when (equal (org-capture-get :initial) token)
                (org-capture-dock--check-target (current-buffer))
                (unless (org-capture-dock--target-buffer target)
                  (setf (org-capture-dock--target-buffer target) (current-buffer)
                        (org-capture-dock--target-clean-hash target)
                        (unless (buffer-modified-p) (buffer-hash)))
                  (setq snapshot
                        (org-with-wide-buffer
                          (pcase kind
                            ('file+headline (copy-marker (point-max)))
                            ('file+olp+datetree
                             (buffer-substring-no-properties (point-min) (point-max)))))))
                (when (buffer-narrowed-p)
                  (setf (org-capture-dock--target-restriction target)
                        (list (copy-marker (point-min)) (copy-marker (point-max) t)
                              (point-marker))))))
            buffer))
         (check-resolved
          (lambda (&rest _)
            (when (equal (org-capture-get :initial) token)
              (if snapshot
                  (with-current-buffer (org-capture-dock--target-buffer target)
                    (org-with-wide-buffer
                      (setf (org-capture-dock--target-rollback target)
                            (pcase kind
                              ('file+headline (org-capture-dock--headline-rollback snapshot))
                              ('file+olp+datetree (org-capture-dock--datetree-rollback snapshot))))))
                ;; Function targets can select a different buffer or skip the probe.
                (org-capture-dock--check-target (org-capture-get :buffer))))))
         (rollback
          (lambda ()
            (when (and (buffer-base-buffer)
                       (equal (org-capture-get :initial 'local) token))
              (org-capture-dock--rollback)))))
    (unwind-protect
        (progn
          (advice-add probe (if id-target :filter-return :before) remember-target)
          (when (memq kind '(function file+function here file+headline file+olp+datetree))
            (advice-add 'org-capture-set-target-location :after check-resolved))
          (add-hook 'kill-buffer-hook rollback)
          (org-capture))
      (advice-remove probe remember-target)
      (advice-remove 'org-capture-set-target-location check-resolved)
      (remove-hook 'kill-buffer-hook rollback))))

(defun org-capture-dock--check-template (entry date)
  "Signal a user error if template ENTRY cannot capture with DATE."
  (unless (and (consp entry) (nth 2 entry))
    (user-error "Choose an Org capture template key, not a group"))
  (when (and date (not (eq (nth 2 entry) 'entry)))
    (user-error "Scheduling requires an Org entry template.  Use %s to capture without a date"
                (with-current-buffer (or org-capture-dock--buffer (current-buffer))
                  (substitute-command-keys "\\[org-capture-dock-submit]"))))
  (when (plist-get (nthcdr 5 entry) :no-save)
    (user-error "The dock template must save its target"))
  (let ((template (nth 4 entry))
        (case-fold-search nil))
    (when (and (stringp template)
               (not (string-match-p
                     (rx (or string-start (not "\\"))
                         (* "\\\\") (or "%i" "%:initial" "%[" "%("))
                     template)))
      (user-error "The dock template must insert %%i"))))

(defun org-capture-dock--close-capture (capture-buffer saved)
  "Close CAPTURE-BUFFER if SAVED, otherwise cancel it without saving."
  (when (buffer-live-p capture-buffer)
    (with-current-buffer capture-buffer
      (when (and org-capture-mode (buffer-base-buffer))
        (if saved
            (kill-buffer capture-buffer)
          (let ((org-capture-prepare-finalize-hook nil)
                ;; Org uses kill-region when cancelling a capture.
                (kill-ring nil)
                (kill-ring-yank-pointer nil)
                (interprogram-cut-function nil))
            (setq-local org-capture-current-plist
                        (org-combine-plists org-capture-current-plist
                                            '(:prepare-finalize nil :no-save t)))
            (ignore-errors (org-capture-kill))))))))

(defun org-capture-dock--cleanup-capture
    (capture-buffer capture-base mark-saved target saved)
  "Clean up capture buffers and roll back TARGET unless SAVED."
  (when (buffer-live-p capture-base)
    (with-current-buffer capture-base
      (remove-hook 'after-save-hook mark-saved t)))
  (org-capture-dock--close-capture capture-buffer saved)
  (unless saved (org-capture-dock--rollback-target target))
  (org-capture-dock--restore-restriction target))

(defun org-capture-dock--capture (text date &optional template)
  "Capture TEXT using TEMPLATE or the configured template.
If DATE is non-nil, schedule the entry for that date."
  (let* ((entry (copy-tree
                 (or template (org-capture-select-template org-capture-dock-template-key))))
         (token (concat "ORG-CAPTURE-DOCK-" (org-id-uuid)))
         (org-capture-initial token)
         (org-store-link-plist nil)
         (org-capture-link-is-already-stored t)
         (org-note-abort nil)
         (display-buffer-overriding-action '(display-buffer-same-window))
         (last-stored org-capture-last-stored-marker)
         (bookmark (plist-get org-bookmark-names-plist :last-capture))
         capture-buffer capture-base saved
         (target (make-org-capture-dock--target))
         (mark-saved
          (lambda ()
            ;; Org can save a new target again after killing the capture.
            (when (and (buffer-live-p capture-buffer) (not saved) (not org-note-abort))
              (setq saved t)
              (move-marker last-stored org-capture-last-stored-marker)
              (when (and bookmark (or (not (boundp 'org-capture-bookmark))
                                      (with-no-warnings org-capture-bookmark)))
                (with-demoted-errors "Bookmark set error: %S"
                  (org-with-point-at last-stored (bookmark-set bookmark))))))))
    (org-capture-dock--check-template entry date)
    (setf (nthcdr 5 entry)
          (org-combine-plists (nthcdr 5 entry)
                              '(:immediate-finish nil :jump-to-captured nil)))
    (let ((org-capture-entry entry))
      (save-window-excursion
        (unwind-protect
            (progn
              (org-capture-dock--start-capture token target)
              (setq capture-buffer (current-buffer))
              (unless (and org-capture-mode (buffer-base-buffer))
                (error "Org did not open a capture buffer"))
              ;; Org expands prompts and %? after %i. Insert the draft literally.
              (unless (replace-string-in-region token text (point-min))
                (user-error "The dock template must insert %%i"))
              (when date
                (save-excursion
                  (goto-char (org-capture-get :position-for-last-stored 'local))
                  (org-schedule nil date)))
              (setf (plist-get org-capture-current-plist :immediate-finish) t)
              (setq capture-base (buffer-base-buffer))
              (with-current-buffer capture-base
                (add-hook 'after-save-hook mark-saved -100 t))
              (add-hook 'kill-buffer-hook
                        (lambda ()
                          (unless (or saved org-note-abort)
                            (org-capture-dock--rollback)
                            (org-capture-dock--rollback-target target)))
                        nil t)
              (condition-case err
                  ;; Org records the jump target before running before-finalize hooks.
                  (let ((org-capture-last-stored-marker (make-marker))
                        (org-bookmark-names-plist
                         (plist-put (copy-sequence org-bookmark-names-plist) :last-capture nil)))
                    (unless (org-capture-finalize)
                      (user-error "Org aborted the capture"))
                    (unless saved
                      (user-error "Org did not save the capture")))
                ((error quit)
                 (unless saved (signal (car err) (cdr err)))
                 (message "Capture saved, but finalization failed: %s"
                          (error-message-string err)))))
          (org-capture-dock--cleanup-capture
           capture-buffer capture-base mark-saved target saved))))))

(defvar epa-inhibit)
(declare-function epa-file-write-region "epa-file")

(defun org-capture-dock--publish-note (target destination)
  "Publish the temporary file TARGET without overwriting an existing DESTINATION."
  (condition-case err
      (add-name-to-file target destination)
    (file-already-exists (signal (car err) (cdr err)))
    (file-error
     ;; On filesystems without hard links, reserve the name exclusively.
     (let ((epa-inhibit t)
           (inhibit-quit t))
       (write-region "" nil destination nil 'silent nil 'excl)
       (condition-case rename-error
           (rename-file target destination t)
         (file-error
          (delete-file destination)
          (signal (car rename-error) (cdr rename-error))))))))

(defun org-capture-dock--save-note (text encrypt)
  "Save TEXT as a standalone note, encrypting it when ENCRYPT is non-nil."
  (let* ((newline (string-search "\n" text))
         (title (string-trim (substring text 0 newline)))
         (body (if newline (substring text (1+ newline)) ""))
         (slug (string-trim (replace-regexp-in-string
                             "[^[:alnum:]]+" "-" (truncate-string-to-width title 48))
                            "-" "-"))
         (time (current-time))
         (stem (concat (format-time-string "%Y%m%d-%H%M%S--" time)
                       (if (string-empty-p slug) "note" slug)))
         (extension (if encrypt ".org.gpg" ".org"))
         (directory (expand-file-name org-capture-dock-note-directory org-directory)))
    (when (string-empty-p title) (user-error "Enter a note title on the first line"))
    (when encrypt
      (require 'epa-file)
      (unless (and (not epa-inhibit)
                   (eq (find-file-name-handler (expand-file-name (concat stem extension) directory)
                                               'write-region)
                       'epa-file-handler))
        (user-error "Enable the EasyPG file handler to encrypt this note")))
    (make-directory directory t)
    (let* ((stage (make-temp-file (expand-file-name ".capture-" directory) t))
           (target (expand-file-name (concat "note" extension) stage))
           (recentf-exclude
            (cons (concat "/" (regexp-quote (file-name-nondirectory stage))
                          "/note" (regexp-quote extension) "\\'")
                  (bound-and-true-p recentf-exclude)))
           (auto-save-default nil)
           (make-backup-files nil)
           (org-bookmark-names-plist nil)
           (org-capture-last-stored-marker (make-marker))
           published)
      (unwind-protect
          (progn
            (with-current-buffer (find-file-noselect target)
              (auto-save-mode -1)
              (when encrypt
                ;; Write through EasyPG even when file-precious-flag would
                ;; otherwise substitute a temporary name without .gpg.
                (setq-local write-contents-functions
                            (list (lambda ()
                                    (epa-file-write-region nil nil target nil t)
                                    t)))))
            (org-capture-dock--capture
             (concat "#+title: " title "\n#+date: "
                     (format-time-string (org-time-stamp-format t t) time) "\n\n" body)
             nil (list "n" "Dock note" 'plain (list 'file target) "%i"))
            (cl-loop for counter from 1
                     for suffix = (if (= counter 1) "" (format "-%d" counter))
                     for name = (concat stem suffix extension)
                     until (ignore-error file-already-exists
                             (org-capture-dock--publish-note
                              target (expand-file-name name directory))
                             (setq published t))))
        (condition-case err
            (unwind-protect
                (when-let* ((buffer (get-file-buffer target)))
                  (with-current-buffer buffer (set-buffer-modified-p nil))
                  (kill-buffer buffer))
              (delete-directory stage t))
          ((error quit)
           (message "%s: %s"
                    (if published "Note saved, but cleanup failed" "Note cleanup failed")
                    (error-message-string err))))))))

(defun org-capture-dock-submit-scheduled ()
  "Choose a scheduled date and save the input through Org capture."
  (interactive nil org-capture-dock-mode)
  (org-capture-dock-submit t))

(defun org-capture-dock--read-date ()
  "Prompt for a scheduled date using the Org date picker."
  (let* ((dock (selected-frame))
         (gui (display-graphic-p dock))
         (windows (eq (window-system dock) 'w32))
         (calendar-setup (and gui 'calendar-only))
         (calendar-frame-parameters
          (append '((title . "Org Capture Dock Calendar")
                    (minibuffer . t)
                    (fullscreen . nil)
                    (no-focus-on-map . nil)
                    (menu-bar-lines . 0) (tool-bar-lines . 0))
                  calendar-frame-parameters))
         (org-overriding-default-time nil)
         (org-time-was-given nil))
    (if windows
        (let* (picker
               ;; Org deletes the picker before returning from `org-read-date'.
               (delete-frame-functions
                (cons (lambda (frame)
                        (when (and (eq frame picker) (frame-live-p dock))
                          (select-frame-set-input-focus dock)))
                      delete-frame-functions)))
          (minibuffer-with-setup-hook
              (lambda ()
                (setq picker (window-frame (minibuffer-window)))
                (select-frame-set-input-focus picker))
            (org-read-date nil nil nil "SCHEDULED" (current-time))))
      (org-read-date nil nil nil "SCHEDULED" (current-time)))))

(defun org-capture-dock--check-draft ()
  "Check that the current draft can be submitted and cleared."
  (org-capture-dock--check-mode)
  (when (buffer-file-name (buffer-base-buffer))
    (user-error "Cannot submit a draft from a file-visiting buffer"))
  (barf-if-buffer-read-only)
  (when (buffer-narrowed-p)
    (user-error "Run %s before saving the draft"
                (substitute-command-keys "\\[widen]"))))

(defun org-capture-dock--clear-saved-draft (tick)
  "Clear the unchanged draft saved at TICK and return non-nil if empty."
  (when (and (not (buffer-file-name (buffer-base-buffer)))
             (not buffer-read-only) (not (buffer-narrowed-p))
             (= tick (buffer-chars-modified-tick)))
    (condition-case err
        (erase-buffer)
      ((error quit)
       (message "Saved, but clearing the draft failed: %s" (error-message-string err))))
    ;; A change hook can fail either before or after deletion.
    (when (zerop (buffer-size))
      (set-buffer-modified-p nil)
      t)))

(defun org-capture-dock--finish-submit (tick)
  "Update the dock after saving the draft recorded at modification TICK."
  (cond
   ((not (derived-mode-p 'org-capture-dock-mode))
    (message "Saved (draft kept)"))
   ((not (org-capture-dock--clear-saved-draft tick))
    (org-capture-dock--status "Saved (draft kept)" 'success))
   ((eq org-capture-dock--kind 'note)
    (unless (eq buffer-undo-list t) (setq buffer-undo-list nil))
    (if (org-capture-dock--other-draft-changed-mode-p)
        (org-capture-dock--status "Saved (TODO unavailable)" 'success)
      (org-capture-dock--select-kind 'todo "Saved" 'success)))
   (t (org-capture-dock--status "Saved" 'success))))

(defun org-capture-dock-submit (&optional schedule)
  "Save the current draft through Org capture and clear it if unchanged.
For a TODO, prompt for a scheduled date if SCHEDULE is non-nil.
For a note, ignore SCHEDULE.  After clearing the note, return to the
TODO draft if available."
  (interactive nil org-capture-dock-mode)
  (org-capture-dock--check-draft)
  (when org-capture-dock--submitting
    (user-error "Org capture is already running"))
  (let* ((note (eq org-capture-dock--kind 'note))
         (encrypt org-capture-dock--encrypt)
         (dock (and (eq (selected-frame) org-capture-dock--frame)
                    org-capture-dock--frame))
         (host (and dock (window-frame (minibuffer-window dock))))
         (input (current-buffer))
         (tick (buffer-chars-modified-tick))
         (text (buffer-substring-no-properties (point-min) (point-max))))
    (condition-case-unless-debug err
        (progn
          (when (and (not note) (or (string-blank-p text) (string-match-p "[\r\n]" text)))
            (user-error "Enter one line of task text"))
          (let ((org-capture-dock--submitting t))
            (unwind-protect
                (let ((date (when (and schedule (not note)) (org-capture-dock--read-date))))
                  (when date
                    (with-current-buffer input (org-capture-dock--check-draft)))
                  (with-selected-frame (or host (selected-frame))
                    (if note (org-capture-dock--save-note text encrypt)
                      (org-capture-dock--capture text date))))
              (when (and (frame-live-p dock) (eq (window-system dock) 'w32))
                (condition-case focus-error
                    (select-frame-set-input-focus dock)
                  ((error quit)
                   (message "Could not restore dock focus: %s"
                            (error-message-string focus-error))))))))
      ((error quit)
       (when (buffer-live-p input)
         (with-current-buffer input
           (when (derived-mode-p 'org-capture-dock-mode)
             (if (eq (car err) 'quit)
                 (org-capture-dock--status "Cancelled" 'warning)
               (org-capture-dock--status "Failed" 'error (error-message-string err))))))
       (signal (car err) (cdr err))))
    (when (buffer-live-p input)
      (set-buffer input)
      (condition-case err
          (org-capture-dock--finish-submit tick)
        ((error quit)
         (message "Saved, but dock update failed: %s" (error-message-string err)))))))

(defun org-capture-dock--workarea (frame)
  "Return the work area for the configured monitor or that of FRAME."
  (let ((monitor
         (if org-capture-dock-monitor
             (or (seq-find (lambda (attributes)
                             (equal (alist-get 'name attributes)
                                    org-capture-dock-monitor))
                           (display-monitor-attributes-list frame))
                 (user-error "Unknown monitor %s" org-capture-dock-monitor))
           (frame-monitor-attributes frame))))
    (or (alist-get 'workarea monitor) (alist-get 'geometry monitor))))

(defun org-capture-dock--place (frame workarea)
  "Position FRAME in the configured corner of WORKAREA."
  (pcase-let ((`(,x ,y ,width ,height) workarea))
    (let* ((right (memq org-capture-dock-position '(top-right bottom-right)))
           (bottom (memq org-capture-dock-position '(bottom-left bottom-right)))
           (margin org-capture-dock-margin)
           (left (+ x (if right
                          (max margin (- width (frame-outer-width frame) margin))
                        margin)))
           (top (+ y (if bottom
                         (max margin (- height (frame-outer-height frame) margin))
                       margin))))
      (modify-frame-parameters frame
                               `((left . (+ ,left)) (top . (+ ,top)))))))

(defun org-capture-dock--place-after-resize (window)
  "Adjust horizontal scrolling and frame placement after WINDOW changes size."
  (let* ((frame (window-frame window))
         (workarea (frame-parameter frame 'org-capture-dock-workarea))
         (body-width (window-body-width window t)))
    (when (and (> (window-hscroll window) 0)
               (<= (+ (car (window-text-pixel-size window nil nil body-width))
                      (frame-char-width frame))
                   body-width))
      (set-window-hscroll window 0))
    (when workarea
      (org-capture-dock--place frame workarea))))

;;;###autoload
(defun org-capture-dock-start ()
  "Show the capture dock without requesting keyboard focus."
  (interactive)
  (unless (frame-live-p org-capture-dock--frame)
    (let* ((origin (selected-frame))
           (system (window-system origin))
           (hyprland (and (memq system '(pgtk x))
                          (getenv "HYPRLAND_INSTANCE_SIGNATURE")))
           (native-x (and (eq system 'x) (not hyprland)))
           (workarea (when (or native-x (memq system '(ns w32)))
                       (org-capture-dock--workarea origin)))
           (ewmh (when native-x
                   (let ((atoms (x-window-property "_NET_SUPPORTED" origin "ATOM" 0 nil t)))
                     (if (symbolp atoms) (list atoms) atoms))))
           frame)
      (unless (memq system '(w32 ns x pgtk))
        (user-error "Start the dock from a graphical Emacs frame"))
      (unless (and (integerp org-capture-dock-width) (> org-capture-dock-width 0))
        (user-error "Dock width must be a positive integer"))
      (unless (buffer-live-p org-capture-dock--buffer)
        (setq org-capture-dock--buffer (generate-new-buffer "*Org Capture Dock*"))
        (with-current-buffer org-capture-dock--buffer
          (org-capture-dock-mode)))
      (unwind-protect
          (save-selected-window
            (setq frame
                  (make-frame
                   `((name . "org-capture-dock")
                     (title . "org-capture-dock")
                     (visibility . nil)
                     (fullscreen . nil)
                     (minibuffer . ,(minibuffer-window origin))
                     (font . ,(frame-parameter origin 'font))
                     (width . ,org-capture-dock-width)
                     (height . ,(with-current-buffer org-capture-dock--buffer
                                  (org-capture-dock--lines)))
                     (min-height . 1)
                     (internal-border-width . 4)
                     (menu-bar-lines . 0)
                     (tool-bar-lines . 0)
                     (tab-bar-lines . 0)
                     (vertical-scroll-bars . nil)
                     (horizontal-scroll-bars . nil)
                     (undecorated . ,(not org-capture-dock-movable))
                     (unsplittable . t)
                     (no-focus-on-map . t)
                     (user-position . ,native-x)
                     (org-capture-dock-workarea . ,(unless org-capture-dock-movable
                                                     workarea))
                     (org-capture-dock-resize-backend . ,(cond (hyprland 'hyprland)
                                                               (workarea 'native)))
                     (skip-taskbar . ,(and hyprland t))
                     (z-group . ,(and (memq system '(ns w32)) 'above)))))
            (set-window-buffer (frame-root-window frame) org-capture-dock--buffer)
            (set-window-dedicated-p (frame-root-window frame) t)
            (when workarea
              (org-capture-dock--place frame workarea))
            (make-frame-visible frame)
            (with-current-buffer org-capture-dock--buffer
              (org-capture-dock--fit-width frame (org-capture-dock--lines)))
            (when (seq-contains-p ewmh '_NET_WM_DESKTOP)
              ;; EWMH uses 0xffffffff for every desktop and 1 for an application request.
              (x-send-client-message frame 0 frame "_NET_WM_DESKTOP" 32
                                     '((65535 . 65535) 1)))
            (when (seq-contains-p ewmh '_NET_WM_STATE_ABOVE)
              (set-frame-parameter frame 'z-group 'above))
            (when hyprland
              (add-hook 'delete-frame-functions #'org-capture-dock--frame-deleted))
            (setq org-capture-dock--frame frame))
        (when (and (frame-live-p frame) (not (eq frame org-capture-dock--frame)))
          (delete-frame frame))))))

(defun org-capture-dock--frame-deleted (frame)
  "Discard pending work when the compositor closes the dock FRAME."
  (when (eq frame org-capture-dock--frame)
    (remove-hook 'delete-frame-functions #'org-capture-dock--frame-deleted)
    (org-capture-dock--cancel-resize)))

;;;###autoload
(defun org-capture-dock-stop ()
  "Close the capture dock, retaining the unsent input in Emacs."
  (interactive)
  (org-capture-dock--cancel-resize)
  (when (frame-live-p org-capture-dock--frame)
    (delete-frame org-capture-dock--frame))
  (setq org-capture-dock--frame nil))

;;;###autoload
(defun org-capture-dock-toggle ()
  "Toggle visibility of the capture dock."
  (interactive)
  (if (frame-live-p org-capture-dock--frame)
      (org-capture-dock-stop)
    (org-capture-dock-start)))

;;;###autoload
(defun org-capture-dock-focus ()
  "Focus the capture dock for keyboard input, starting it if needed."
  (interactive)
  (org-capture-dock-start)
  (select-frame-set-input-focus org-capture-dock--frame))

(provide 'org-capture-dock)
;;; org-capture-dock.el ends here
