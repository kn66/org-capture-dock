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
(require 'ert-x)
(require 'bookmark)
(require 'cl-lib)
(require 'epa-file)
(require 'org-capture-dock)
(require 'org-id)
(require 'recentf)
(defvar epa-file-select-keys)

(defmacro org-capture-dock-test--with-inbox (&rest body)
  "Run BODY in the TODO dock buffer with a temporary Org file named INBOX."
  (declare (indent 0) (debug t))
  `(ert-with-temp-file inbox :suffix ".org"
     (let ((org-capture-dock-template-key "t")
           (org-capture-templates
            (list (list "t" "Inbox" 'entry (list 'file inbox) "* TODO %i")))
           (org-bookmark-names-plist nil)
           (make-backup-files nil))
       (unwind-protect
           (save-window-excursion
             (with-temp-buffer
               (let* ((todo (current-buffer))
                      (org-capture-dock--buffer todo)
                      (org-capture-dock--frame nil))
                 (switch-to-buffer todo)
                 (org-capture-dock-mode)
                 (unwind-protect
                     (progn ,@body)
                   (when-let* ((note (buffer-local-value 'org-capture-dock--other-buffer todo)))
                     (when (buffer-live-p note) (kill-buffer note)))))))
         (when-let* ((buffer (get-file-buffer inbox)))
           (with-current-buffer buffer (set-buffer-modified-p nil))
           (kill-buffer buffer))))))

(ert-deftest org-capture-dock-auto-fill-only-in-notes ()
  (let ((text-mode-hook '(turn-on-auto-fill))
        (fill-column 12))
    (org-capture-dock-test--with-inbox
      (cl-flet ((type-draft ()
                  (mapc (lambda (char)
                          (let ((last-command-event char)) (self-insert-command 1)))
                        "Buy apples and bread")))
        (type-draft)
        (should (equal (buffer-string) "Buy apples and bread"))
        (org-capture-dock-toggle-kind)
        (type-draft)
        (should (string-match-p "\n" (buffer-string)))))))

(ert-deftest org-capture-dock-button-help-follows-local-bindings ()
  (org-capture-dock-test--with-inbox
    (org-capture-dock-toggle-kind)
    (use-local-map (copy-keymap (current-local-map)))
    (keymap-local-unset "C-c C-m")
    (keymap-local-set "C-c C-z" #'org-capture-dock-toggle-kind)
    (let ((help (get-text-property 0 'help-echo header-line-format)))
      (should (string-match-p "C-c C-z"
                              (if (functionp help)
                                  (funcall help (selected-window) header-line-format 0)
                                help))))))

(ert-deftest org-capture-dock-rejects-switch-outside-dock ()
  (with-temp-buffer
    (buffer-enable-undo)
    (insert "Unsaved text")
    (let ((history buffer-undo-list))
      (should-error (call-interactively #'org-capture-dock-toggle-kind)
                    :type 'user-error)
      (should (equal (buffer-string) "Unsaved text"))
      (should (equal buffer-undo-list history)))))

(ert-deftest org-capture-dock-rejects-note-commands-after-mode-change ()
  (org-capture-dock-test--with-inbox
    (org-capture-dock-toggle-kind)
    (text-mode)
    (insert "Unsaved note")
    (dolist (command '(org-capture-dock-return org-capture-dock-toggle-encryption
                       org-capture-dock-submit org-capture-dock-submit-scheduled))
      (should-error (call-interactively command) :type 'user-error)
      (should (equal (buffer-string) "Unsaved note")))))

(ert-deftest org-capture-dock-rejects-switch-to-draft-after-mode-change ()
  (org-capture-dock-test--with-inbox
    (insert "Pending task")
    (org-capture-dock-toggle-kind)
    (let ((note (current-buffer)))
      (insert "Unsaved note")
      (org-capture-dock-toggle-kind)
      (with-current-buffer note (text-mode))
      (should-error (org-capture-dock-toggle-kind) :type 'user-error)
      (should (eq (window-buffer) todo))
      (should (eq (current-buffer) todo))
      (should (equal (buffer-string) "Pending task"))
      (with-current-buffer note
        (should (eq major-mode 'text-mode))
        (should (equal (buffer-string) "Unsaved note"))
        (org-capture-dock-mode))
      (org-capture-dock-toggle-kind)
      (should (eq (window-buffer) note))
      (should (equal (buffer-string) "Unsaved note")))))

(ert-deftest org-capture-dock-keeps-saved-note-when-todo-mode-changed ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-capture-dock-note-directory :suffix ""
      (insert "Pending task")
      (org-capture-dock-toggle-kind)
      (let ((note (current-buffer)))
        (insert "Meeting\nAgenda")
        (with-current-buffer todo (text-mode))
        (org-capture-dock-submit)
        (should (eq (window-buffer) note))
        (should (equal (buffer-string) ""))
        (should (string-match-p "Saved" header-line-format))
        (with-current-buffer todo
          (should (eq major-mode 'text-mode))
          (should (equal (buffer-string) "Pending task")))
        (let ((files (directory-files org-capture-dock-note-directory t "\\.org\\'")))
          (should (= (length files) 1))
          (should (string-suffix-p "\n\nAgenda\n" (org-file-contents (car files)))))))))

(ert-deftest org-capture-dock-failed-task-preserves-clipboard ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let* ((kill-ring (list "Previous" "Older"))
           (kill-ring-yank-pointer (cdr kill-ring))
           clipboard-writes
           (interprogram-cut-function (lambda (text &rest _) (push text clipboard-writes)))
           (org-capture-before-finalize-hook
            (list (lambda () (error "Finalization failed")))))
      (should-error (org-capture-dock-submit) :type 'error :exclude-subtypes t)
      (should-not clipboard-writes)
      (should (equal kill-ring '("Previous" "Older")))
      (should (eq kill-ring-yank-pointer (cdr kill-ring))))))

(ert-deftest org-capture-dock-return-follows-ret-rebinding ()
  (org-capture-dock-test--with-inbox
    (use-local-map (copy-keymap (current-local-map)))
    (local-set-key (kbd "RET") #'newline)
    (execute-kbd-macro [return])
    (should (equal (buffer-string) "\n"))))

(ert-deftest org-capture-dock-respects-popup-calendar-setting ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (dolist (setting '(nil t))
      (let ((org-read-date-popup-calendar setting))
        (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
                  ((symbol-function 'org-read-date)
                   (lambda (&rest _) (throw 'popup org-read-date-popup-calendar))))
          (should (eq setting (catch 'popup
                                (org-capture-dock-submit-scheduled)
                                (ert-fail "No date prompt")))))))))

(ert-deftest org-capture-dock-shift-return-saves-consecutive-tasks ()
  (org-capture-dock-test--with-inbox
    (let ((shift-return (key-binding (kbd "S-<return>"))))
      (dolist (task '("見積もりを確認" "記号 %? %^{例} %(+ 1 2) を記録"))
        (insert task)
        (call-interactively shift-return)
        (should (equal (buffer-string) ""))
        (should-not (buffer-modified-p))))
    (should (equal (org-file-contents inbox)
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
      (should (equal (org-file-contents inbox) "")))))

(ert-deftest org-capture-dock-retry-after-capture-mode-hook-failure ()
  (org-capture-dock-test--with-inbox
    (let ((target (find-file-noselect inbox)))
      (with-current-buffer target
        (insert "* Existing draft\n"))
      (insert "Call back")
      (let ((org-capture-mode-hook (list (lambda () (error "Setup failed")))))
        (should-error (org-capture-dock-submit)))
      (should (equal (buffer-string) "Call back"))
      (should (equal (org-file-contents inbox) ""))
      (with-current-buffer target
        (should (equal (buffer-string) "* Existing draft\n")))
      (org-capture-dock-submit)
      (should (equal (org-file-contents inbox)
                     "* Existing draft\n* TODO Call back\n")))))

(ert-deftest org-capture-dock-preserves-target-narrowing ()
  (dolist (phase '(setup before-save after-save missing-target success))
    (dolist (prepend '(nil t))
      (ert-info ((format "Phase %s, prepend %s" phase prepend))
        (org-capture-dock-test--with-inbox
          (let* ((target (find-file-noselect inbox))
                 (original "* First\n* Second\n* Third\n")
                 (entry "* TODO Call back\n")
                 (location (if (eq phase 'missing-target)
                               (list 'file+regexp inbox "^Missing$")
                             (list 'file inbox)))
                 (org-capture-templates
                  (list (list "t" "Task" 'entry location "* TODO %i" :prepend prepend)))
                 failed
                 (fail (lambda () (setq failed t) (error "Hook failed")))
                 (org-capture-mode-hook (when (eq phase 'setup) (list fail)))
                 (org-capture-before-finalize-hook (when (eq phase 'before-save) (list fail))))
            (with-current-buffer target
              (insert original)
              (save-buffer)
              (goto-char (point-min))
              (forward-line 1)
              (narrow-to-region (point) (line-beginning-position 2))
              (forward-char 2)
              (when (eq phase 'after-save) (add-hook 'after-save-hook fail nil t)))
            (insert "Call back")
            (if (memq phase '(success after-save))
                (progn
                  (org-capture-dock-submit)
                  (should (equal (buffer-string) ""))
                  (should (equal (org-file-contents inbox)
                                 (if prepend (concat entry original) (concat original entry)))))
              (should-error (org-capture-dock-submit) :type 'error)
              (should (equal (buffer-string) "Call back"))
              (should (equal (org-file-contents inbox) original)))
            (when (memq phase '(setup before-save after-save)) (should failed))
            (with-current-buffer target
              (should (buffer-narrowed-p))
              (should (equal (buffer-string) "* Second\n"))
              (should (looking-at-p "Second"))
              (widen)
              (should (equal (buffer-string) (org-file-contents inbox))))))))))

(ert-deftest org-capture-dock-preserves-narrowing-for-id-target ()
  (org-capture-dock-test--with-inbox
    (let ((target (find-file-noselect inbox))
          (org-id-locations (make-hash-table :test 'equal))
          (org-id-track-globally t)
          (org-capture-templates '(("t" "Task" entry (id "dock-test") "* TODO %i"))))
      (with-current-buffer target
        (insert "* First\n* Tasks\n:PROPERTIES:\n:ID: dock-test\n:END:\n")
        (save-buffer)
        (puthash "dock-test" inbox org-id-locations)
        (goto-char (point-min))
        (narrow-to-region (point) (line-beginning-position 2))
        (forward-char 2))
      (insert "Call back")
      (org-capture-dock-submit)
      (should (string-suffix-p "** TODO Call back\n" (org-file-contents inbox)))
      (with-current-buffer target
        (should (equal (buffer-string) "* First\n"))
        (should (looking-at-p "First"))))))

(ert-deftest org-capture-dock-retry-after-active-capture ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let ((org-capture-initial "Unfinished"))
      (org-capture nil "t"))
    (let ((capture (current-buffer)))
      (unwind-protect
          (progn
            (switch-to-buffer todo)
            (should-error (org-capture-dock-submit) :type 'user-error)
            (let* ((target (list 'function (lambda ()
                                             (set-buffer (find-file-noselect inbox))
                                             (goto-char (point-max)))))
                   (org-capture-templates
                    (list (list "t" "Dynamic" 'entry target "* TODO %i"))))
              (should-error (org-capture-dock-submit) :type 'user-error))
            (should (equal (buffer-string) "Call back"))
            (should (equal (org-file-contents inbox) ""))
            (with-current-buffer capture
              (should (equal (buffer-string) "* TODO Unfinished\n"))))
        (switch-to-buffer capture)
        (org-capture-kill)))
    (switch-to-buffer todo)
    (org-capture-dock-submit)
    (should (equal (buffer-string) ""))
    (should (equal (org-file-contents inbox) "* TODO Call back\n"))))

(ert-deftest org-capture-dock-allows-active-capture-in-another-file ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-file other :suffix ".org" :buffer target
      (with-current-buffer target (org-mode))
      (switch-to-buffer todo)
      (insert "Call back")
      (let ((org-capture-templates
             (list (list "o" "Other" 'entry (list 'file other) "* TODO Unfinished"))))
        (org-capture nil "o"))
      (let ((capture (current-buffer)))
        (unwind-protect
            (progn
              (switch-to-buffer todo)
              (org-capture-dock-submit)
              (should (equal (buffer-string) "")))
          (switch-to-buffer capture)
          (org-capture-kill)))
      (should (equal (org-file-contents inbox) "* TODO Call back\n"))
      (should (equal (org-file-contents other) "")))))

(ert-deftest org-capture-dock-retry-after-target-failure ()
  (org-capture-dock-test--with-inbox
    (insert "資料を送る")
    (let ((org-capture-templates
           (list (list "t" "Missing section" 'entry
                       (list 'file+regexp inbox "^Missing$") "* TODO %i"))))
      (should-error (org-capture-dock-submit) :type 'error))
    (should (equal (buffer-string) "資料を送る"))
    (should (equal (org-file-contents inbox) ""))
    (org-capture-dock-submit)
    (should (equal (org-file-contents inbox) "* TODO 資料を送る\n"))
    (should (equal (buffer-string) ""))))

(ert-deftest org-capture-dock-after-save-error-keeps-saved-task ()
  (org-capture-dock-test--with-inbox
    (let* ((target (find-file-noselect inbox))
           (expected "* TODO Call back\n")
           notified
           (notify (lambda ()
                     (setq notified t)
                     (error "Notification failed"))))
      (with-current-buffer target
        (add-hook 'after-save-hook notify nil t))
      (insert "Call back")
      (org-capture-dock-submit)
      (should notified)
      (should (equal (buffer-string) ""))
      (should (equal (org-file-contents inbox) expected))
      (should-not (cl-some (lambda (buffer) (eq (buffer-base-buffer buffer) target))
                           (buffer-list)))
      (with-current-buffer target
        (remove-hook 'after-save-hook notify t)
        (should (equal (buffer-string) expected))
        (save-buffer))
      (should (equal (org-file-contents inbox) expected)))))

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
    (should (equal (org-file-contents inbox) "* TODO Call back\n"))))

(ert-deftest org-capture-dock-after-finalize-quit-keeps-saved-task ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let* (notified
           (org-capture-after-finalize-hook
            (list (lambda ()
                    (setq notified t)
                    (signal 'quit nil)))))
      (should (condition-case nil
                  (progn (org-capture-dock-submit) t)
                (quit nil)))
      (should notified))
    (should (equal (buffer-string) ""))
    (should-error (org-capture-dock-submit) :type 'user-error)
    (should (equal (org-file-contents inbox) "* TODO Call back\n"))))

(ert-deftest org-capture-dock-before-finalize-quit-keeps-draft ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let ((org-capture-before-finalize-hook
           (list (lambda () (signal 'quit nil)))))
      (should (eq (condition-case nil
                      (org-capture-dock-submit)
                    (quit 'cancelled))
                  'cancelled)))
    (should (equal (buffer-string) "Call back"))
    (should (equal (org-file-contents inbox) ""))
    (org-capture-dock-submit)
    (should (equal (org-file-contents inbox) "* TODO Call back\n"))))

(ert-deftest org-capture-dock-template-after-finalize-error-keeps-saved-task ()
  (org-capture-dock-test--with-inbox
    (insert "Send invoice")
    (let* (notified
           (org-capture-templates
            (list (append (car org-capture-templates)
                          (list :after-finalize
                                (lambda ()
                                  (setq notified t)
                                  (error "Notification failed")))))))
      (org-capture-dock-submit)
      (should notified))
    (should (equal (buffer-string) ""))
    (should (equal (org-file-contents inbox) "* TODO Send invoice\n"))))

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
    (should (buffer-modified-p))
    (should (equal (org-file-contents inbox)
                   "* TODO Call\nSCHEDULED: <2030-03-05 Tue>\n"))))

(ert-deftest org-capture-dock-mode-change-during-date-selection-aborts-save ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let ((org-read-date-popup-calendar nil))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (&rest _)
                   (with-current-buffer todo (text-mode))
                   "2030-03-05")))
        (should-error (org-capture-dock-submit-scheduled) :type 'user-error)))
    (should (eq major-mode 'text-mode))
    (should (equal (buffer-string) "Call back"))
    (should (equal (org-file-contents inbox) ""))))

(ert-deftest org-capture-dock-rejects-read-only-task-before-saving ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (read-only-mode 1)
    (should-error (org-capture-dock-submit) :type 'buffer-read-only)
    (should (equal (buffer-string) "Call back"))
    (should (equal (org-file-contents inbox) ""))
    (read-only-mode -1)
    (org-capture-dock-submit)
    (should (equal (org-file-contents inbox) "* TODO Call back\n"))))

(ert-deftest org-capture-dock-rejects-read-only-note-before-saving ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-capture-dock-note-directory :suffix ""
      (org-capture-dock-toggle-kind)
      (insert "Meeting\nAgenda")
      (read-only-mode 1)
      (should-error (org-capture-dock-submit) :type 'buffer-read-only)
      (should (equal (buffer-string) "Meeting\nAgenda"))
      (should-not (directory-files org-capture-dock-note-directory nil
                                   directory-files-no-dot-files-regexp))
      (read-only-mode -1)
      (org-capture-dock-submit)
      (should (= 1 (length (directory-files org-capture-dock-note-directory nil "\\.org\\'")))))))

(ert-deftest org-capture-dock-keeps-read-only-draft-after-save ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-capture-dock-note-directory :suffix ""
      (org-capture-dock-toggle-kind)
      (insert "Meeting\nAgenda")
      (let* ((note (current-buffer))
             (org-capture-after-finalize-hook
              (list (lambda () (with-current-buffer note (read-only-mode 1))))))
        (org-capture-dock-submit))
      (should buffer-read-only)
      (should (equal (buffer-string) "Meeting\nAgenda"))
      (should (string-search "Saved (draft kept)" header-line-format))
      (should (= 1 (length (directory-files org-capture-dock-note-directory nil "\\.org\\'")))))))

(ert-deftest org-capture-dock-keeps-draft-on-mode-change-after-save ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let ((org-capture-after-finalize-hook
           (list (lambda () (with-current-buffer todo (text-mode))))))
      (org-capture-dock-submit))
    (should (eq major-mode 'text-mode))
    (should (equal (buffer-string) "Call back"))
    (should (equal (org-file-contents inbox) "* TODO Call back\n"))))

(ert-deftest org-capture-dock-erase-error-after-save-reports-remaining-draft ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-capture-dock-note-directory :suffix ""
      (org-capture-dock-toggle-kind)
      (insert "Meeting\nAgenda")
      (add-hook 'before-change-functions (lambda (&rest _) (error "Erase blocked")) nil t)
      (org-capture-dock-submit)
      (should (equal (buffer-string) "Meeting\nAgenda"))
      (should (string-search "Saved (draft kept)" header-line-format))
      (should (= 1 (length (directory-files org-capture-dock-note-directory nil "\\.org\\'")))))))

(ert-deftest org-capture-dock-erase-error-after-change-finishes-note ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-capture-dock-note-directory :suffix ""
      (insert "Pending task")
      (org-capture-dock-toggle-kind)
      (insert "Meeting\nAgenda")
      (add-hook 'after-change-functions (lambda (&rest _) (error "After erase")) nil t)
      (org-capture-dock-submit)
      (should (equal (buffer-string) "Pending task"))
      (org-capture-dock-toggle-kind)
      (should (equal (buffer-string) ""))
      (should (= 1 (length (directory-files org-capture-dock-note-directory nil "\\.org\\'")))))))

(ert-deftest org-capture-dock-failed-capture-preserves-last-stored-task ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-file other :suffix ".org"
      (let ((org-capture-last-stored-marker (make-marker))
            (org-bookmark-names-plist '(:last-capture "dock-test"))
            (bookmark-default-file (concat inbox ".bookmarks"))
            (bookmark-alist nil)
            (bookmark-alist-modification-count 0)
            (bookmark-save-flag nil))
        (write-region "* Existing\n" nil inbox nil 'silent)
        (insert "First")
        (org-capture-dock-submit)
        (insert "Second")
        (let ((org-capture-templates
               (list (list "t" "Other" 'entry (list 'file other) "* TODO %i")))
              (org-capture-before-finalize-hook
               (list (lambda () (error "Finalization failed")))))
          (unwind-protect
              (progn
                (should-error (org-capture-dock-submit) :type 'error :exclude-subtypes t)
                (should (equal (buffer-string) "Second"))
                (should (equal (org-file-contents other) ""))
                (save-window-excursion
                  (let ((org-bookmark-names-plist nil))
                    (org-capture-goto-last-stored))
                  (should (equal buffer-file-name inbox))
                  (should (looking-at-p (regexp-quote "* TODO First")))
                  ;; Closing the target forces Org to use its bookmark.
                  (kill-buffer (current-buffer))
                  (org-capture-goto-last-stored)
                  (should (equal buffer-file-name inbox))
                  (should (looking-at-p (regexp-quote "* TODO First")))))
            (when-let* ((buffer (get-file-buffer other)))
              (with-current-buffer buffer (set-buffer-modified-p nil))
              (kill-buffer buffer))))))))

(ert-deftest org-capture-dock-removes-generated-headline-for-invalid-template ()
  (org-capture-dock-test--with-inbox
    (let ((target (find-file-noselect inbox)))
      (insert "Call back")
      (let ((org-capture-templates
             (list (list "t" "Task" 'entry (list 'file+headline inbox "Tasks")
                         (list 'function (lambda () "* TODO Fixed heading"))))))
        (should-error (org-capture-dock-submit) :type 'user-error))
      (should (equal (buffer-string) "Call back"))
      (with-current-buffer target
        (should (equal (buffer-string) "")))
      (org-capture-dock-submit)
      (should (equal (org-file-contents inbox) "* TODO Call back\n")))))

(ert-deftest org-capture-dock-rolls-back-only-generated-headline-on-write-error ()
  (dolist (original '("* Unsaved edit" "* Unsaved edit\n* Tasks\n"))
    (org-capture-dock-test--with-inbox
      (let* ((target (find-file-noselect inbox))
             (org-capture-templates
              (list (list "t" "Task" 'entry (list 'file+headline inbox "Tasks")
                          "* TODO %i")))
             (fail (lambda () (signal 'file-error (list "Write refused" inbox)))))
        (with-current-buffer target
          (insert original)
          (add-hook 'write-contents-functions fail nil t))
        (insert "Call back")
        (should-error (org-capture-dock-submit) :type 'file-error)
        (should (equal (buffer-string) "Call back"))
        (should (equal (org-file-contents inbox) ""))
        (with-current-buffer target
          (remove-hook 'write-contents-functions fail t)
          (should (buffer-modified-p))
          (should (equal (buffer-string) original)))
        (org-capture-dock-submit)
        (should (equal (org-file-contents inbox)
                       "* Unsaved edit\n* Tasks\n** TODO Call back\n"))))))

(ert-deftest org-capture-dock-keeps-edits-to-generated-headline ()
  (org-capture-dock-test--with-inbox
    (let* ((target (find-file-noselect inbox))
           (org-capture-templates
            (list (list "t" "Task" 'entry (list 'file+headline inbox "Tasks")
                        "* TODO %i")))
           (org-capture-before-finalize-hook
            (list (lambda ()
                    (with-current-buffer target
                      (goto-char (point-min))
                      (end-of-line)
                      (insert " for today"))
                    (error "Finalization failed")))))
      (insert "Call back")
      (should-error (org-capture-dock-submit))
      (with-current-buffer target
        (should (equal (buffer-string) "* Tasks for today\n"))))))

(ert-deftest org-capture-dock-removes-generated-headline-before-cleanup-save ()
  (org-capture-dock-test--with-inbox
    (let ((org-capture-templates
           (list (list "t" "Task" 'entry (list 'file+headline inbox "Tasks")
                       "* TODO %i" :kill-buffer t)))
          (org-capture-before-finalize-hook
           (list (lambda () (org-capture-put :no-save t)))))
      (insert "Call back")
      (should-error (org-capture-dock-submit) :type 'user-error)
      (should (equal (buffer-string) "Call back"))
      (should (equal (org-file-contents inbox) "")))))

(ert-deftest org-capture-dock-failed-capture-removes-generated-datetree ()
  (dolist (original '("" "* 2000\n* 2999\n"))
    (org-capture-dock-test--with-inbox
      (let* ((target (find-file-noselect inbox))
             (org-capture-templates
              (list (list "t" "Task" 'entry (list 'file+olp+datetree inbox)
                          "* TODO %i")))
             (fail (lambda () (error "Finalization failed"))))
        (with-current-buffer target (insert original))
        (insert "Call back")
        (let ((org-capture-before-finalize-hook (list fail)))
          (should-error (org-capture-dock-submit) :type 'error :exclude-subtypes t))
        (should (equal (buffer-string) "Call back"))
        (should (equal (org-file-contents inbox) ""))
        (with-current-buffer target
          (should (equal (buffer-string) original))
          (should (eq (buffer-modified-p) (not (string-empty-p original)))))
        (org-capture-dock-submit)
        (should (string-search "TODO Call back" (org-file-contents inbox)))))))

(ert-deftest org-capture-dock-cancelled-template-removes-generated-datetree ()
  (org-capture-dock-test--with-inbox
    (let* ((target (find-file-noselect inbox))
           (org-capture-templates
            (list (list "t" "Task" 'entry (list 'file+olp+datetree inbox)
                        "* TODO %i %^{Project}"))))
      (insert "Call back")
      (cl-letf (((symbol-function 'org-completing-read) (lambda (&rest _) (signal 'quit nil))))
        (should-error (org-capture-dock-submit)))
      (should (equal (buffer-string) "Call back"))
      (with-current-buffer target
        (should (equal (buffer-string) ""))
        (should-not (buffer-modified-p))))))

(ert-deftest org-capture-dock-failed-capture-keeps-datetree-edits ()
  (org-capture-dock-test--with-inbox
    (let* ((target (find-file-noselect inbox))
           (org-capture-templates
            (list (list "t" "Task" 'entry (list 'file+olp+datetree inbox)
                        "* TODO %i")))
           (org-capture-before-finalize-hook
            (list (lambda ()
                    (with-current-buffer target
                      (goto-char (point-min))
                      (re-search-forward "^\\* .*$")
                      (insert " edited"))
                    (error "Finalization failed")))))
      (insert "Call back")
      (should-error (org-capture-dock-submit) :type 'error :exclude-subtypes t)
      (with-current-buffer target
        (should (buffer-modified-p))
        (should (string-search " edited" (buffer-string)))
        (should-not (string-search "Call back" (buffer-string)))))))

(ert-deftest org-capture-dock-failed-capture-restores-clean-target ()
  (org-capture-dock-test--with-inbox
    (let ((target (find-file-noselect inbox))
          (org-capture-before-finalize-hook
           (list (lambda () (error "Finalization failed")))))
      (insert "Call back")
      (should-error (org-capture-dock-submit) :type 'error :exclude-subtypes t)
      (with-current-buffer target
        (should (equal (buffer-string) ""))
        (should-not (buffer-modified-p))))))

(ert-deftest org-capture-dock-retry-after-finalize-failure ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let ((org-capture-before-finalize-hook
           (list (lambda () (error "Finalization failed")))))
      (should-error (org-capture-dock-submit) :type 'error :exclude-subtypes t))
    (should (equal (buffer-string) "Call back"))
    (should (equal (org-file-contents inbox) ""))
    (org-capture-dock-submit)
    (should (equal (org-file-contents inbox) "* TODO Call back\n"))))

(ert-deftest org-capture-dock-retry-after-hook-skips-save ()
  (org-capture-dock-test--with-inbox
    (let ((target (find-file-noselect inbox)))
      (with-current-buffer target
        (insert "* Unsaved edit\n"))
      (insert "Call back")
      (dolist (skip-save (list (lambda () (org-capture-put :no-save t))
                               (lambda () (set-buffer-modified-p nil))))
        (let ((org-capture-before-finalize-hook (list skip-save)))
          (should-error (org-capture-dock-submit) :type 'user-error))
        (should (equal (buffer-string) "Call back"))
        (should (equal (org-file-contents inbox) ""))
        (with-current-buffer target
          (should (buffer-modified-p))
          (should (equal (buffer-string) "* Unsaved edit\n"))))
      (org-capture-dock-submit)
      (should (equal (buffer-string) ""))
      (should (equal (org-file-contents inbox)
                     "* Unsaved edit\n* TODO Call back\n")))))

(ert-deftest org-capture-dock-keeps-draft-when-only-cleanup-saves ()
  (org-capture-dock-test--with-inbox
    (insert "Call back")
    (let ((org-capture-templates
           (list (append (car org-capture-templates) '(:kill-buffer t))))
          (org-capture-before-finalize-hook
           (list (lambda () (org-capture-put :no-save t)))))
      (should-error (org-capture-dock-submit) :type 'user-error))
    (should (equal (buffer-string) "Call back"))
    (should (equal (org-file-contents inbox) ""))))

(ert-deftest org-capture-dock-retry-after-save-failure ()
  (org-capture-dock-test--with-inbox
    (let ((target (find-file-noselect inbox))
          (failed-write (lambda () (signal 'file-error (list "Write refused" inbox))))
          (org-read-date-popup-calendar nil)
          (submit (key-binding (kbd "RET"))))
      (with-current-buffer target
        (add-hook 'write-contents-functions failed-write nil t))
      (insert "Reschedule meeting")
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "2030-03-05")))
        (should (equal (should-error (call-interactively submit) :type 'file-error)
                       (list 'file-error "Write refused" inbox)))
        (should (equal (buffer-string) "Reschedule meeting"))
        (should (equal (org-file-contents inbox) ""))
        (with-current-buffer target
          (remove-hook 'write-contents-functions failed-write t))
        (call-interactively submit))
      (should (equal (org-file-contents inbox)
                     "* TODO Reschedule meeting\nSCHEDULED: <2030-03-05 Tue>\n")))))

(ert-deftest org-capture-dock-protects-file-buffers ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-file file :suffix ".txt" :text "Original" :buffer source
      (switch-to-buffer source)
      (auto-save-mode 1)
      (goto-char (point-max))
      (insert " edit")
      (let ((auto-save-file buffer-auto-save-file-name))
        (org-capture-dock-mode)
        (should-error (org-capture-dock-submit) :type 'user-error)
        (should (equal buffer-auto-save-file-name auto-save-file))
        (should (equal (buffer-string) "Original edit"))
        (should (buffer-modified-p))
        (should (equal (with-temp-buffer
                         (insert-file-contents file)
                         (buffer-string))
                       "Original"))
        (should (equal (org-file-contents inbox) ""))))))

(ert-deftest org-capture-dock-rejects-invalid-drafts ()
  (org-capture-dock-test--with-inbox
    (dolist (draft '("" "   " "one\ntwo"))
      (erase-buffer)
      (insert draft)
      (should-error (org-capture-dock-submit) :type 'user-error)
      (should (equal (buffer-string) draft)))
    (should (equal (org-file-contents inbox) ""))))

(ert-deftest org-capture-dock-rejects-narrowed-task ()
  (org-capture-dock-test--with-inbox
    (use-local-map (copy-keymap (current-local-map)))
    (local-set-key (kbd "C-c w") #'widen)
    (insert "Call back")
    (narrow-to-region 1 5)
    (let ((err (should-error (org-capture-dock-submit) :type 'user-error)))
      (should (string-search "C-c w" (error-message-string err))))
    (widen)
    (should (equal (buffer-string) "Call back"))
    (should (equal (org-file-contents inbox) ""))))

(ert-deftest org-capture-dock-rejects-narrowed-note ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-capture-dock-note-directory :suffix ""
      (org-capture-dock-toggle-kind)
      (insert "Meeting\nAgenda")
      (narrow-to-region (point-min) (line-end-position 0))
      (should-error (org-capture-dock-submit) :type 'user-error)
      (widen)
      (should (equal (buffer-string) "Meeting\nAgenda"))
      (should-not (directory-files org-capture-dock-note-directory nil
                                   directory-files-no-dot-files-regexp)))))

(ert-deftest org-capture-dock-rejects-missing-initial-before-resolving-target ()
  (org-capture-dock-test--with-inbox
    (insert "Check logs")
    (dolist (template '("* TODO %?" "* TODO %I" "* TODO \\%i"))
      (let* (resolved
             (target (list 'file (lambda () (setq resolved t) inbox)))
             (org-capture-templates (list (list "t" "Task" 'entry target template))))
        (should-error (org-capture-dock-submit) :type 'user-error)
        (should-not resolved)
        (should (equal (buffer-string) "Check logs"))))))

(ert-deftest org-capture-dock-accepts-generated-templates ()
  (ert-with-temp-file source :suffix ".txt"
    (write-region "* TODO %i" nil source nil 'silent)
    (dolist (template (list (list 'function (lambda () "* TODO %i"))
                            (list 'file source)
                            (format "%%[%s]" source)
                            "* TODO %:initial"
                            "* TODO %(org-capture-get :initial)"))
      (org-capture-dock-test--with-inbox
        (let ((org-capture-templates
               (list (list "t" "Task" 'entry (list 'file inbox) template))))
          (insert "Check logs")
          (org-capture-dock-submit)
          (should (equal (buffer-string) ""))
          (should (equal (org-file-contents inbox) "* TODO Check logs\n")))))))

(ert-deftest org-capture-dock-keeps-draft-for-unsuitable-templates ()
  (org-capture-dock-test--with-inbox
    (insert "Check logs")
    (dolist (spec '(("* TODO Fixed heading") ("* TODO %i" :no-save t)))
      (let ((org-capture-templates
             (list (append (list "t" "Invalid" 'entry (list 'file inbox)) spec))))
        (should-error (org-capture-dock-submit) :type 'user-error)
        (should (equal (buffer-string) "Check logs"))))
    (should (equal (org-file-contents inbox) ""))))

(ert-deftest org-capture-dock-switch-preserves-point-and-undo-in-each-draft ()
  (org-capture-dock-test--with-inbox
    (buffer-enable-undo)
    (insert "Call")
    (undo-boundary)
    (insert " back")
    (undo-boundary)
    (goto-char 3)
    (org-capture-dock-toggle-kind)
    (insert "Meeting")
    (undo-boundary)
    (insert "\nAgenda")
    (undo-boundary)
    (goto-char 5)
    (org-capture-dock-toggle-kind)
    (should (= (point) 3))
    (undo-only 1)
    (should (equal (buffer-string) "Call"))
    (org-capture-dock-toggle-kind)
    (should (= (point) 5))
    (undo-only 1)
    (should (equal (buffer-string) "Meeting"))))

(ert-deftest org-capture-dock-switch-preserves-strong-window-dedication ()
  (org-capture-dock-test--with-inbox
    (let ((window (selected-window)))
      (set-window-dedicated-p window t)
      (unwind-protect
          (progn
            (org-capture-dock-toggle-kind)
            (should-not (eq (window-buffer window) todo))
            (should (eq (window-dedicated-p window) t))
            (org-capture-dock-toggle-kind)
            (should (eq (window-buffer window) todo))
            (should (eq (window-dedicated-p window) t)))
        (set-window-dedicated-p window nil)))))

(ert-deftest org-capture-dock-keeps-temporary-note-out-of-recentf ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-capture-dock-note-directory :suffix ""
      (let ((recentf-list (list inbox))
            (recentf-exclude nil)
            (find-file-hook (cons #'recentf-track-opened-file find-file-hook))
            (write-file-functions (cons #'recentf-track-opened-file write-file-functions)))
        (org-capture-dock-toggle-kind)
        (insert "Meeting")
        (org-capture-dock-submit)
        (should (equal recentf-list (list inbox)))))))

(ert-deftest org-capture-dock-note-keeps-both-drafts-and-saves-literally ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-directory :suffix ""
      (let* ((org-capture-dock-note-directory "notes")
             (notes (expand-file-name "notes" org-directory)))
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
        (should (buffer-modified-p))
        (let* ((files (directory-files notes t "\\.org\\'"))
               (contents (org-file-contents (car files))))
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
        (should-not (buffer-modified-p))
        (call-interactively (key-binding (kbd "C-c C-m")))
        (should (equal (buffer-string) "Pending task"))
        (call-interactively (key-binding (kbd "S-<return>")))
        (should (equal (org-file-contents inbox) "* TODO Pending task\n"))))))

(ert-deftest org-capture-dock-note-uses-org-timestamp-format ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-capture-dock-note-directory :suffix ""
      (let ((org-timestamp-formats '("<%Y-%m-%d>" . "<%Y-%m-%d %H:%M:%S>")))
        (org-capture-dock-toggle-kind)
        (insert "Meeting")
        (org-capture-dock-submit)
        (let ((file (car (directory-files org-capture-dock-note-directory t
                                          "Meeting\\.org\\'"))))
          (should (string-match-p
                   (rx line-start "#+date: [" (= 4 digit) "-" (= 2 digit) "-"
                       (= 2 digit) " " (= 2 digit) ":" (= 2 digit) ":" (= 2 digit)
                       "]" line-end)
                   (org-file-contents file))))))))

(ert-deftest org-capture-dock-note-save-failure-keeps-draft ()
  (org-capture-dock-test--with-inbox
    (let ((org-capture-dock-note-directory inbox))
      (call-interactively (key-binding (kbd "C-c C-m")))
      (insert "GitLab\n1. Check status")
      (should-error (call-interactively (key-binding (kbd "C-c C-c"))) :type 'file-error)
      (should (equal (buffer-string) "GitLab\n1. Check status"))
      (should (equal (org-file-contents inbox) "")))))

(ert-deftest org-capture-dock-note-cleanup-error-keeps-saved-note ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-capture-dock-note-directory :suffix ""
      (insert "Pending task")
      (org-capture-dock-toggle-kind)
      (insert "Meeting\nAgenda")
      (let ((delete (symbol-function 'delete-directory))
            cleanup-failed)
        (cl-letf (((symbol-function 'delete-directory)
                   (lambda (directory &rest args)
                     (if (file-in-directory-p directory org-capture-dock-note-directory)
                         (progn
                           (setq cleanup-failed t)
                           (signal 'file-error (list "Cleanup failed" directory)))
                       (apply delete directory args)))))
          (org-capture-dock-submit))
        (should cleanup-failed))
      (should (equal (buffer-string) "Pending task"))
      (org-capture-dock-toggle-kind)
      (should (equal (buffer-string) ""))
      (should-error (org-capture-dock-submit) :type 'user-error)
      (let ((files (directory-files org-capture-dock-note-directory t "\\.org\\'")))
        (should (= (length files) 1))
        (should (string-suffix-p "\n\nAgenda\n" (org-file-contents (car files))))))))

(ert-deftest org-capture-dock-encrypted-note-round-trip ()
  (skip-unless (and (executable-find "gpg") (executable-find "gpgconf")))
  (org-capture-dock-test--with-inbox
    (let* ((home (make-temp-file "dock-gpg-" t))
           (org-capture-dock-note-directory (expand-file-name "notes" home))
           (epg-gpg-home-directory home)
           (epa-file-encrypt-to nil)
           (epg-pinentry-mode 'loopback)
           (epa-file-select-keys 'never)
           (body "Dummy secret token\nKeep %? and %^{value} literally"))
      (with-environment-variables (("GNUPGHOME" home))
        (unwind-protect
            (cl-letf (((symbol-function 'epa-file-passphrase-callback-function)
                       (lambda (&rest _) (copy-sequence "test passphrase"))))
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
                (let ((contents (org-file-contents file)))
                  (should (string-prefix-p "#+title: Private note\n" contents))
                  (should (string-suffix-p (concat "\n\n" body "\n") contents)))))
          (call-process "gpgconf" nil nil nil "--homedir" home "--kill" "gpg-agent")
          (delete-directory home t))))))

(ert-deftest org-capture-dock-cancelled-encryption-keeps-draft-without-saving ()
  (org-capture-dock-test--with-inbox
    (ert-with-temp-directory org-capture-dock-note-directory :suffix ""
      (let ((epa-file-select-keys 'never)
            (draft "GitLab login\nDummy secret"))
        (call-interactively (key-binding (kbd "C-c C-m")))
        (call-interactively (key-binding (kbd "C-c C-e")))
        (insert draft)
        (org-capture-dock-mode)
        (org-capture-dock-toggle-kind)
        (should (eq (current-buffer) todo))
        (org-capture-dock-toggle-kind)
        (cl-letf (((symbol-function 'epg-encrypt-string)
                   (lambda (&rest _) (signal 'quit nil))))
          (should (eq (condition-case nil
                          (call-interactively (key-binding (kbd "C-c C-c")))
                        (quit 'cancelled))
                      'cancelled)))
        (should (equal (buffer-string) draft))
        (should-not (directory-files org-capture-dock-note-directory nil
                                     directory-files-no-dot-files-regexp))))))

(ert-deftest org-capture-dock-resizes-once-after-input-only-when-needed ()
  (org-capture-dock-test--with-inbox
    (delete-other-windows)
    (let* ((org-capture-dock--frame (selected-frame))
           (org-capture-dock--resize-timer nil)
           (org-capture-dock-width (window-body-width))
           (backend 'org-capture-dock-resize-backend)
           (previous (frame-parameter nil backend))
           (requests 0))
      (unwind-protect
          (cl-letf (((symbol-function 'org-capture-dock--resize-hyprland)
                     (lambda (&rest _) (cl-incf requests))))
            (set-frame-parameter nil backend 'hyprland)
            (insert "a")
            (timer-event-handler org-capture-dock--resize-timer)
            (should (zerop requests))
            (insert (make-string (+ 10 org-capture-dock-width) ?x))
            (insert "y")
            (insert "z")
            (should (zerop requests))
            (timer-event-handler org-capture-dock--resize-timer)
            (should (= requests 1))
            (insert "!")
            (org-capture-dock-toggle-kind)
            (should (= requests 2))
            (should-not org-capture-dock--resize-timer))
        (org-capture-dock--cancel-resize)
        (set-frame-parameter nil backend previous)))))

(ert-deftest org-capture-dock-native-reverses-pending-resize ()
  (let ((org-capture-dock-margin 8)
        (wanted 600)
        state requests)
    (cl-letf (((symbol-function 'frame-monitor-attributes)
               (lambda (_) '((workarea 0 0 1000 800))))
              ((symbol-function 'frame-position) (lambda (_) '(592 . 100)))
              ((symbol-function 'frame-outer-width) (lambda (_) 400))
              ((symbol-function 'frame-outer-height) (lambda (_) 40))
              ((symbol-function 'frame-text-width) (lambda (_) 400))
              ((symbol-function 'window-body-width) (lambda (_ _) 400))
              ((symbol-function 'org-capture-dock--wanted-body-width)
               (lambda (_ _) wanted))
              ((symbol-function 'frame-parameter)
               (lambda (_ key) (when (eq key 'org-capture-dock-resize-state) state)))
              ((symbol-function 'set-frame-parameter)
               (lambda (_ _key value) (setq state value)))
              ((symbol-function 'modify-frame-parameters)
               (lambda (_ parameters) (push parameters requests))))
      (org-capture-dock--resize-native nil nil)
      (setq wanted 400)
      (org-capture-dock--resize-native nil nil)
      (org-capture-dock--resize-native nil nil)
      (should (= (length requests) 2))
      (should (equal (alist-get 'left (cadr requests)) '(+ 392)))
      (should (equal (alist-get 'width (cadr requests)) '(text-pixels . 600)))
      (should (equal (alist-get 'left (car requests)) '(+ 592)))
      (should (equal (alist-get 'width (car requests)) '(text-pixels . 400))))))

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

(defmacro org-capture-dock-test--with-hyprctl (&rest body)
  "Run BODY with a temporary hyprctl that waits for the release file."
  (declare (indent 0) (debug t))
  `(org-capture-dock-test--with-inbox
     (skip-unless (eq system-type 'gnu/linux))
     (let* ((dir (make-temp-file "dock-hyprctl-" t))
            (exe (expand-file-name "hyprctl" dir))
            (release (expand-file-name "release" dir))
            (dispatches (expand-file-name "dispatches" dir))
            (exec-path (list dir))
            (org-capture-dock--frame (selected-frame))
            (org-capture-dock--resize-process nil)
            (org-capture-dock--resize-timer nil)
            (key 'org-capture-dock-resize-backend)
            (state 'org-capture-dock-resize-state)
            (original (mapcar (lambda (k) (cons k (frame-parameter nil k)))
                              (list key state 'title 'org-capture-dock-border-width)))
            fallback)
       (unwind-protect
           (progn
             (with-temp-file exe
               (insert "#!/bin/sh\ncd \"${0%/*}\" || exit 1\n"
                       "case \"$2\" in\n"
                       "  dispatch*) echo \"$2\" >> dispatches; printf 'ok\\nok\\n'; exit;;\n"
                       "esac\n"
                       "n=0; while [ ! -f release ]; do\n"
                       "  n=$((n+1)); [ $n -lt 200 ] || exit 1; sleep 0.01\n"
                       "done\n"
                       "if [ -f reply ]; then cat reply; exit; fi\n"
                       "echo '[{\"pid\":" (number-to-string (emacs-pid))
                       ",\"title\":\"dock-test\",\"floating\":true,\"address\":\"0xabc\","
                       "\"monitor\":0,\"at\":[10,20],\"size\":[300,30]}]'\n"
                       "echo '[{\"id\":0,\"scale\":1,\"reserved\":[0,0,0,0],"
                       "\"transform\":0,\"width\":1920,\"height\":1080,\"x\":0,\"y\":0}]'\n"))
             (set-file-modes exe #o700)
             (modify-frame-parameters nil (list (cons key 'hyprland) (cons state nil)
                                                '(title . "dock-test")))
             (cl-letf (((symbol-function 'set-frame-height)
                        (lambda (_frame lines &rest _) (push lines fallback))))
               (cl-labels ((pending ()
                             (seq-find (lambda (p) (equal (car (process-command p)) exe))
                                       (process-list)))
                           (finish-query (&optional invalid-reply)
                             (when invalid-reply
                               (write-region invalid-reply nil (expand-file-name "reply" dir)
                                             nil 'silent))
                             (write-region "" nil release nil 'silent)
                             (with-timeout (4 (ert-fail "hyprctl did not finish"))
                               (while (pending) (accept-process-output nil 0.01)))))
                 ,@body)))
         (org-capture-dock--cancel-resize)
         (modify-frame-parameters nil original)
         (delete-directory dir t)))))

(ert-deftest org-capture-dock-hyprland-fits-note-inside-new-borders ()
  (org-capture-dock-test--with-hyprctl
    (cl-letf (((symbol-function 'frame-internal-border-width) (lambda (&optional _) 18)))
      (org-capture-dock-toggle-kind)
      (finish-query)
      (should-not fallback)
      (should (string-match-p
               (format "resize.*x=%d,y=%d,"
                       (+ 36 (* org-capture-dock-width (frame-char-width)))
                       (+ 36 (- (frame-pixel-height) (frame-text-height))
                          (* 7 (frame-char-height))))
               (org-file-contents dispatches))))))

(ert-deftest org-capture-dock-hyprland-async-keeps-latest-draft ()
  (org-capture-dock-test--with-hyprctl
    (org-capture-dock--fit-width nil 1)
    (should (pending))
    (org-capture-dock-toggle-kind)
    (insert "Meeting notes")
    (timer-event-handler org-capture-dock--resize-timer)
    (finish-query)
    (should-not fallback)
    (let ((commands (string-lines (org-file-contents dispatches)))
          (height (+ (- (frame-pixel-height) (frame-text-height))
                     (* 7 (frame-char-height)))))
      (should (= (length commands) 1))
      (should (string-match-p (format "resize.*y=%d,window=\"address:0xabc\"" height)
                              (car commands))))))

(ert-deftest org-capture-dock-hyprland-async-invalid-reply-preserves-note-height ()
  (org-capture-dock-test--with-hyprctl
    (org-capture-dock-toggle-kind)
    (finish-query "invalid json")
    (should (equal fallback '(7)))
    (should-not (file-exists-p dispatches))))

(ert-deftest org-capture-dock-hyprland-async-stop-cancels-query ()
  (org-capture-dock-test--with-hyprctl
    (org-capture-dock--fit-width nil 7)
    (should (pending))
    (cl-letf (((symbol-function 'delete-frame) #'ignore))
      (org-capture-dock-stop))
    (should-not (pending))
    (should-not fallback)
    (should-not (file-exists-p dispatches))))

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
