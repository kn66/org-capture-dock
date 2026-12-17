;;; org-capture-dock-test.el --- Capture integration tests -*- lexical-binding: t; -*-

;; Author: kn66
;; Assisted-by: Codex:GPT-6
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

(require 'ert)
(require 'cl-lib)
(require 'epa-file)
(require 'org-capture-dock)

(defmacro org-capture-dock-test--with-inbox (&rest body)
  "Run BODY in a dock buffer with a temporary Org file named INBOX."
  (declare (indent 0) (debug t))
  `(let* ((inbox (make-temp-file "org-capture-dock-" nil ".org"))
          (org-capture-dock-template-key "t")
          (org-capture-templates
           (list (list "t" "Inbox" 'entry (list 'file inbox) "* TODO %i")))
          (org-bookmark-names-plist nil)
          (make-backup-files nil))
     (unwind-protect
         (save-window-excursion
           (with-temp-buffer
             (switch-to-buffer (current-buffer))
             (org-capture-dock-mode)
             ,@body))
       (when-let* ((buffer (get-file-buffer inbox)))
         (with-current-buffer buffer (set-buffer-modified-p nil))
         (kill-buffer buffer))
       (delete-file inbox))))

(defun org-capture-dock-test--contents (file)
  (with-temp-buffer
    (insert-file-contents file)
    (buffer-string)))

(ert-deftest org-capture-dock-failed-task-preserves-clipboard ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let* ((kill-ring (list "Previous" "Older"))
           (kill-ring-yank-pointer (cdr kill-ring))
           clipboard-writes
           (interprogram-cut-function (lambda (text &rest _) (push text clipboard-writes)))
           (org-capture-before-finalize-hook
            (list (lambda () (error "Finalization failed")))))
      (should-error (org-capture-dock-submit) :type 'user-error)
      (should-not clipboard-writes)
      (should (equal kill-ring '("Previous" "Older")))
      (should (eq kill-ring-yank-pointer (cdr kill-ring))))))

(ert-deftest org-capture-dock-shift-return-saves-consecutive-tasks ()
  (org-capture-dock-test--with-inbox
    (let ((shift-return (key-binding (kbd "S-<return>"))))
      (dolist (task '("見積もりを確認" "記号 %? %^{例} %(+ 1 2) を記録"))
        (insert task)
        (call-interactively shift-return)
        (should (equal (buffer-string) ""))))
    (should (equal (org-capture-dock-test--contents inbox)
                   "* TODO 見積もりを確認\n* TODO 記号 %? %^{例} %(+ 1 2) を記録\n"))))

(ert-deftest org-capture-dock-return-saves-scheduled-entry ()
  (org-capture-dock-test--with-inbox
    (let ((org-read-date-popup-calendar nil)
          (org-overriding-default-time (encode-time 0 0 0 1 1 2000))
          (today (format-time-string "%Y-%m-%d")))
      (setf (nth 4 (car org-capture-templates)) "* TODO %i\nBody %?"
            (nthcdr 5 (car org-capture-templates)) '(:unnarrowed t))
      (insert "見積もりを確認")
      (cl-letf (((symbol-function 'read-string)
                 (lambda (prompt &rest _)
                   (should (string-match-p (regexp-quote today) prompt))
                   "2030-03-05 14:30")))
        (call-interactively (key-binding (kbd "RET"))))
      (should (equal (buffer-string) ""))
      (with-temp-buffer
        (insert-file-contents inbox)
        (org-mode)
        (goto-char (point-min))
        (should (looking-at-p "^\\* TODO 見積もりを確認$"))
        (should (equal (org-entry-get nil "SCHEDULED")
                       "<2030-03-05 Tue 14:30>"))))))

(ert-deftest org-capture-dock-date-cancellation-keeps-draft ()
  (org-capture-dock-test--with-inbox
    (let ((org-read-date-popup-calendar nil)
          (dock (current-buffer)))
      (insert "Call back")
      (cl-letf (((symbol-function 'read-string)
                 (lambda (&rest _) (signal 'quit nil))))
        (should (eq (condition-case nil
                        (call-interactively (key-binding (kbd "RET")))
                      (quit 'cancelled))
                    'cancelled)))
      (should (eq (window-buffer (selected-window)) dock))
      (should (equal (buffer-string) "Call back"))
      (should (equal (org-capture-dock-test--contents inbox) "")))))

(ert-deftest org-capture-dock-retry-after-target-failure ()
  (org-capture-dock-test--with-inbox
    (insert "資料を送る")
    (let ((org-capture-templates
           (list (list "t" "Missing section" 'entry
                       (list 'file+regexp inbox "^Missing$") "* TODO %i"))))
      (should-error (org-capture-dock-submit) :type 'user-error))
    (should (equal (buffer-string) "資料を送る"))
    (should (equal (org-capture-dock-test--contents inbox) ""))
    (org-capture-dock-submit)
    (should (equal (org-capture-dock-test--contents inbox) "* TODO 資料を送る\n"))
    (should (equal (buffer-string) ""))))

(ert-deftest org-capture-dock-after-finalize-error-keeps-saved-task ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let* (notified
           (org-capture-after-finalize-hook
            (list (lambda ()
                    (setq notified t)
                    (error "Notification failed")))))
      (org-capture-dock-submit)
      (should notified))
    (should (equal (buffer-string) ""))
    (should-error (org-capture-dock-submit) :type 'user-error)
    (should (equal (org-capture-dock-test--contents inbox) "* TODO Call back\n"))))

(ert-deftest org-capture-dock-keeps-edits-during-date-selection ()
  (org-capture-dock-test--with-inbox
    (insert "Call")
    (let ((dock (current-buffer))
          (org-read-date-popup-calendar nil))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (&rest _)
                   (with-current-buffer dock (insert " tomorrow"))
                   "2030-03-05")))
        (org-capture-dock-submit-scheduled)))
    (should (equal (buffer-string) "Call tomorrow"))
    (should (equal (org-capture-dock-test--contents inbox)
                   "* TODO Call\nSCHEDULED: <2030-03-05 Tue>\n"))))

(ert-deftest org-capture-dock-retry-after-finalize-failure ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let ((org-capture-before-finalize-hook
           (list (lambda () (error "Finalization failed")))))
      (should-error (org-capture-dock-submit) :type 'user-error))
    (should (equal (buffer-string) "Call back"))
    (should (equal (org-capture-dock-test--contents inbox) ""))
    (org-capture-dock-submit)
    (should (equal (org-capture-dock-test--contents inbox) "* TODO Call back\n"))))

(ert-deftest org-capture-dock-retry-after-save-failure ()
  (org-capture-dock-test--with-inbox
    (let ((target (find-file-noselect inbox))
          (failed-write (lambda () (error "Write refused")))
          (org-read-date-popup-calendar nil)
          (submit (key-binding (kbd "RET"))))
      (with-current-buffer target
        (add-hook 'write-contents-functions failed-write nil t))
      (insert "Reschedule meeting")
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "2030-03-05")))
        (should-error (call-interactively submit) :type 'user-error)
        (should (equal (buffer-string) "Reschedule meeting"))
        (should (equal (org-capture-dock-test--contents inbox) ""))
        (with-current-buffer target
          (remove-hook 'write-contents-functions failed-write t))
        (call-interactively submit))
      (should (equal (org-capture-dock-test--contents inbox)
                     "* TODO Reschedule meeting\nSCHEDULED: <2030-03-05 Tue>\n")))))

(ert-deftest org-capture-dock-rejects-invalid-drafts ()
  (org-capture-dock-test--with-inbox
    (dolist (draft '("" "   " "one\ntwo"))
      (erase-buffer)
      (insert draft)
      (should-error (org-capture-dock-submit) :type 'user-error)
      (should (equal (buffer-string) draft)))
    (should (equal (org-capture-dock-test--contents inbox) ""))))

(ert-deftest org-capture-dock-keeps-draft-for-unsuitable-templates ()
  (org-capture-dock-test--with-inbox
    (insert "Check logs")
    (dolist (spec '(("* TODO Fixed heading") ("* TODO %i" :no-save t)))
      (let ((org-capture-templates
             (list (append (list "t" "Invalid" 'entry (list 'file inbox)) spec))))
        (should-error (org-capture-dock-submit) :type 'user-error)
        (should (equal (buffer-string) "Check logs"))))
    (should (equal (org-capture-dock-test--contents inbox) ""))))

(ert-deftest org-capture-dock-note-keeps-both-drafts-and-saves-literally ()
  (org-capture-dock-test--with-inbox
    (let* ((org-directory (make-temp-file "org-capture-dock-notes-" t))
           (org-capture-dock-note-directory "notes")
           (notes (expand-file-name "notes" org-directory)))
      (unwind-protect
          (progn
            (insert "Pending task")
            (call-interactively (key-binding (kbd "C-c C-m")))
            (insert "GitLab デプロイ手順")
            (call-interactively (key-binding (kbd "RET")))
            (insert "1. git pull\n2. Keep %? and %^{value} literally")
            (call-interactively (key-binding (kbd "C-c C-m")))
            (should (equal (buffer-string) "Pending task"))
            (call-interactively (key-binding (kbd "C-c C-m")))
            (should (equal (buffer-string)
                           "GitLab デプロイ手順\n1. git pull\n2. Keep %? and %^{value} literally"))
            (call-interactively (key-binding (kbd "C-c C-c")))
            (should (equal (buffer-string) "Pending task"))
            (let* ((files (directory-files notes t "\\.org\\'"))
                   (contents (org-capture-dock-test--contents (car files))))
              (should (= (length files) 1))
              (should (string-match-p "\\`[0-9]\\{8\\}-[0-9]\\{6\\}--GitLab.*デプロイ手順\\.org\\'"
                                      (file-name-nondirectory (car files))))
              (should (string-prefix-p "#+title: GitLab デプロイ手順\n" contents))
              (should (string-match-p "^#\\+date: \\[[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\} "
                                      contents))
              (should (string-match-p (regexp-quote "1. git pull\n2. Keep %? and %^{value} literally")
                                      contents)))
            (call-interactively (key-binding (kbd "C-c C-m")))
            (should (equal (buffer-string) ""))
            (call-interactively (key-binding (kbd "C-c C-m")))
            (should (equal (buffer-string) "Pending task"))
            (call-interactively (key-binding (kbd "S-<return>")))
            (should (equal (org-capture-dock-test--contents inbox) "* TODO Pending task\n")))
        (delete-directory org-directory t)))))

(ert-deftest org-capture-dock-note-save-failure-keeps-draft ()
  (org-capture-dock-test--with-inbox
    (let ((org-capture-dock-note-directory inbox))
      (call-interactively (key-binding (kbd "C-c C-m")))
      (insert "GitLab\n1. Check status")
      (should-error (call-interactively (key-binding (kbd "C-c C-c"))) :type 'user-error)
      (should (equal (buffer-string) "GitLab\n1. Check status"))
      (should (equal (org-capture-dock-test--contents inbox) "")))))

(ert-deftest org-capture-dock-encrypted-note-round-trip ()
  (skip-unless (and (executable-find "gpg") (executable-find "gpgconf")))
  (org-capture-dock-test--with-inbox
    (let* ((process-environment (copy-sequence process-environment))
           (home (make-temp-file "dock-gpg-" t))
           (org-capture-dock-note-directory (expand-file-name "notes" home))
           (epg-gpg-home-directory home)
           (epa-file-encrypt-to nil)
           (epg-pinentry-mode 'loopback)
           (epa-file-select-keys 'never)
           (body "Dummy secret token\nKeep %? and %^{value} literally"))
      (unwind-protect
          (cl-letf (((symbol-function 'epa-file-passphrase-callback-function)
                     (lambda (&rest _) (copy-sequence "test passphrase"))))
            (setenv "GNUPGHOME" home)
            (insert "Pending task")
            (call-interactively (key-binding (kbd "C-c C-m")))
            (call-interactively (key-binding (kbd "C-c C-e")))
            (insert "Private note\n" body)
            (call-interactively (key-binding (kbd "C-c C-c")))
            (should (equal (buffer-string) "Pending task"))
            (let* ((files (directory-files org-capture-dock-note-directory t
                                           directory-files-no-dot-files-regexp))
                   (file (car files)))
              (should (= (length files) 1))
              (should (string-suffix-p ".org.gpg" file))
              (with-temp-buffer
                (let ((epa-inhibit t))
                  (insert-file-contents-literally file))
                (should-not (string-search "Dummy secret token" (buffer-string))))
              (let ((contents (org-capture-dock-test--contents file)))
                (should (string-prefix-p "#+title: Private note\n" contents))
                (should (string-suffix-p (concat "\n\n" body "\n") contents)))))
        (call-process "gpgconf" nil nil nil "--homedir" home "--kill" "gpg-agent")
        (delete-directory home t)))))

(ert-deftest org-capture-dock-cancelled-encryption-keeps-draft-without-saving ()
  (org-capture-dock-test--with-inbox
    (let* ((org-capture-dock-note-directory (make-temp-file "org-capture-dock-notes-" t))
           (epa-file-select-keys 'never)
           (draft "GitLab login\nDummy secret"))
      (unwind-protect
          (progn
            (call-interactively (key-binding (kbd "C-c C-m")))
            (call-interactively (key-binding (kbd "C-c C-e")))
            (insert draft)
            (cl-letf (((symbol-function 'epg-encrypt-string)
                       (lambda (&rest _) (signal 'quit nil))))
              (should (eq (condition-case nil
                              (call-interactively (key-binding (kbd "C-c C-c")))
                            (quit 'cancelled))
                          'cancelled)))
            (should (equal (buffer-string) draft))
            (should-not (directory-files org-capture-dock-note-directory nil
                                         directory-files-no-dot-files-regexp)))
        (delete-directory org-capture-dock-note-directory t)))))

(ert-deftest org-capture-dock-places-at-monitor-workarea-corners ()
  (let ((org-capture-dock-margin 8)
        (workarea '(-1920 24 1920 1056))
        placement)
    (cl-letf (((symbol-function 'frame-outer-width) (lambda (_) 400))
              ((symbol-function 'frame-outer-height) (lambda (_) 32))
              ((symbol-function 'modify-frame-parameters)
               (lambda (_ parameters) (setq placement parameters))))
      (dolist (example '((top-left -1912 32)
                         (top-right -408 32)
                         (bottom-left -1912 1040)
                         (bottom-right -408 1040)))
        (pcase-let ((`(,org-capture-dock-position ,left ,top) example))
          (org-capture-dock--place nil workarea)
          (should (equal placement `((left . (+ ,left)) (top . (+ ,top))))))))))

(ert-deftest org-capture-dock-hyprland-groups-edits-and-skips-unchanged-width ()
  (org-capture-dock-test--with-inbox
    (let* ((org-capture-dock--frame (selected-frame))
           (org-capture-dock--buffer (current-buffer))
           (org-capture-dock--resize-timer nil)
           (key 'org-capture-dock-resize-backend)
           (backend (frame-parameter nil key))
           (width (window-body-width nil t))
           requests)
      (unwind-protect
          (progn
            (set-frame-parameter nil key 'hyprland)
            (cl-letf (((symbol-function 'org-capture-dock--wanted-body-width)
                       (lambda (&rest _) (if (< (buffer-size) 4) width (+ width 10))))
                      ((symbol-function 'org-capture-dock--resize-hyprland)
                       (lambda (&rest _) (push (buffer-string) requests))))
              (insert "abc")
              (timer-event-handler org-capture-dock--resize-timer)
              (should-not requests)
              (insert "d")
              (let ((pending org-capture-dock--resize-timer))
                (insert "e")
                (should (eq pending org-capture-dock--resize-timer)))
              (should-not requests)
              (timer-event-handler org-capture-dock--resize-timer)
              (should (equal requests '("abcde")))
              (insert "f")
              (erase-buffer)
              (timer-event-handler org-capture-dock--resize-timer)
              (should (equal requests '("abcde")))))
        (when org-capture-dock--resize-timer
          (cancel-timer org-capture-dock--resize-timer))
        (set-frame-parameter nil key backend)))))

(ert-deftest org-capture-dock-resizes-from-the-placed-edge ()
  (let ((org-capture-dock-margin 8)
        (workarea '(-1920 24 1920 1056)))
    (dolist (example '((-1880 -1880 -1880 1872)
                       (-440 -1290 -1912 1872)))
      (pcase-let* ((`(,initial-left ,grown-left ,max-left ,max-width) example)
                   (`(,x ,width ,state)
                    (org-capture-dock--resize-plan
                     (list initial-left 900 400 40) workarea 1250 nil)))
        (should (equal (list x width) (list grown-left 1250)))
        (pcase-let ((`(,x ,width ,state)
                     (org-capture-dock--resize-plan
                      (list x 900 width 40) workarea 4000 state)))
          (should (equal (list x width) (list max-left max-width)))
          (should (equal (seq-take (org-capture-dock--resize-plan
                                    (list x 900 width 40) workarea 400 state)
                                   2)
                         (list initial-left 400))))))))

(ert-deftest org-capture-dock-changes-direction-after-moving ()
  (let* ((org-capture-dock-margin 8)
         (workarea '(0 0 1920 1080))
         (state (nth 2 (org-capture-dock--resize-plan
                        '(40 900 400 40) workarea 600 nil))))
    (should (equal (seq-take (org-capture-dock--resize-plan
                              '(1280 800 600 40) workarea 800 state)
                             2)
                   '(1080 800)))))

(ert-deftest org-capture-dock-selects-named-monitor-on-invoking-display ()
  (let ((org-capture-dock-monitor "external"))
    (cl-letf (((symbol-function 'display-monitor-attributes-list)
               (lambda (frame)
                 (should (eq frame 'origin))
                 '(((name . "internal") (geometry 0 0 1920 1080))
                   ((name . "external") (geometry -1920 0 1920 1080)
                    (workarea -1920 30 1920 1050))))))
      (should (equal (org-capture-dock--workarea 'origin) '(-1920 30 1920 1050)))
      (let ((org-capture-dock-monitor "missing"))
        (should-error (org-capture-dock--workarea 'origin) :type 'user-error)))))

;;; org-capture-dock-test.el ends here
