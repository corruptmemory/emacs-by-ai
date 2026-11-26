;;; cm-project-sessions.el --- Per-project session persistence  -*- lexical-binding: t; -*-
;;; Commentary:
;; Sessions-as-projects on `easysession': `C-x p p' saves the current project's
;; session, tears the workspace down, and restores (or creates) the target's.
;; Two scratch tiers: per-project scratch buffers (*scratch:PROJ:N*) ride each
;; session; a global stash (*stash:NAME* and the lone *scratch*) is always
;; present.  Restore-by-launch-directory at startup.
;; Purely additive; existing single-project commands are untouched.
;; See docs/plans/2026-06-28-project-sessions-design.md.
;;; Code:

(require 'project)
(require 'cl-lib)
(require 'seq)
;; Soft require: the pure helpers work without easysession; the flip needs it.
(require 'easysession nil t)

(defgroup cm/project-sessions nil
  "Per-project session persistence layered over easysession."
  :group 'convenience
  :prefix "cm/")

;; Declare special variables from easysession (not defined when easysession is not available)
(defvar easysession-directory nil)
(defvar easysession-switch-to-save-session nil)

;; olivetti is an independent package (not required here); the restore-repair
;; below only touches its mode when a window already wears its footprint.
(declare-function olivetti-mode "olivetti" (&optional arg))

(defcustom cm/scratch-default-mode 'text-mode
  "Major mode applied to newly created scratch and stash buffers."
  :type 'function)

(defcustom cm/session-save-interval 60
  "Seconds between background session auto-saves (see `easysession-save-mode')."
  :type 'integer)

(defcustom cm/stash-file (locate-user-emacs-file "project-stash.el")
  "File holding the always-present global stash buffers (and the lone *scratch*)."
  :type 'file)

;; --- Project <-> session name ----------------------------------------------

(defun cm/session-name-for-project (root)
  "Return a stable, filesystem-safe session name for project ROOT."
  (let ((abbrev (abbreviate-file-name
                 (directory-file-name (expand-file-name root)))))
    (replace-regexp-in-string "[^A-Za-z0-9._-]" "-" abbrev)))

(defun cm/session--root-of (dir)
  "Return the project root containing DIR, or nil when DIR is not in a project."
  (when-let* ((proj (project-current nil dir)))
    (project-root proj)))

;; --- Scratch tiers ---------------------------------------------------------

(defun cm/scratch--project-buffer-p (buf)
  "Non-nil when BUF is a per-project scratch buffer (*scratch:PROJ:N*)."
  (string-prefix-p "*scratch:" (buffer-name buf)))

(defun cm/scratch--stash-buffer-p (buf)
  "Non-nil when BUF is a global stash buffer (*stash:NAME* or the lone *scratch*)."
  (let ((name (buffer-name buf)))
    (or (string-prefix-p "*stash:" name)
        (string= name "*scratch*"))))

(defun cm/scratch--project-tag ()
  "Short tag for the current project (its directory basename), or \"none\"."
  (let ((root (cm/session--root-of default-directory)))
    (if root
        (file-name-nondirectory (directory-file-name root))
      "none")))

(defun cm/scratch--next-project-index (tag)
  "Return the smallest N >= 1 for which *scratch:TAG:N* is not a live buffer."
  (let ((n 1))
    (while (get-buffer (format "*scratch:%s:%d*" tag n))
      (setq n (1+ n)))
    n))

(defun cm/scratch-new (&optional global)
  "Create a fresh scratch buffer, switch to it, and return it.
Without a prefix: an instant project-tier buffer *scratch:PROJECT:N* (no prompt).
With prefix GLOBAL (\\[universal-argument]): prompt for NAME and create or visit
the global stash buffer *stash:NAME*."
  (interactive "P")
  (let ((buf (if global
                 (get-buffer-create
                  (format "*stash:%s*" (read-string "Stash name: ")))
               (let ((tag (cm/scratch--project-tag)))
                 (get-buffer-create
                  (format "*scratch:%s:%d*" tag
                          (cm/scratch--next-project-index tag)))))))
    (with-current-buffer buf
      (unless (eq major-mode cm/scratch-default-mode)
        (funcall cm/scratch-default-mode)))
    (switch-to-buffer buf)
    buf))

;; --- Per-project scratch handler (registered with easysession in setup) -----
;; Plain functions (no easysession macros) so they round-trip independently.

(defun cm/scratch--save-handler (buffers)
  "easysession SAVE handler: serialize the project scratch buffers in BUFFERS.
Returns an alist ((NAME . ((buffer-string . TEXT))) …)."
  (delq nil
        (mapcar
         (lambda (buf)
           (when (and (buffer-live-p buf) (cm/scratch--project-buffer-p buf))
             (with-current-buffer buf
               (cons (buffer-name buf)
                     (list (cons 'buffer-string
                                 (buffer-substring-no-properties
                                  (point-min) (point-max))))))))
         buffers)))

(defun cm/scratch--load-handler (session-data)
  "easysession LOAD handler: recreate project scratch buffers from SESSION-DATA."
  (dolist (item session-data)
    (let* ((name (car item))
           (text (alist-get 'buffer-string (cdr item))))
      (with-current-buffer (get-buffer-create name)
        (funcall cm/scratch-default-mode)
        (erase-buffer)
        (when text (insert text))))))

;; --- Global stash (always-present; persisted outside any session blob) ------

(defun cm/stash--buffers ()
  "Return the live global stash buffers (and the lone *scratch*)."
  (seq-filter #'cm/scratch--stash-buffer-p (buffer-list)))

(defun cm/stash-save ()
  "Write the global stash buffers to `cm/stash-file' atomically."
  (let* ((data (mapcar (lambda (buf)
                         (with-current-buffer buf
                           (list (buffer-name)
                                 (buffer-substring-no-properties (point-min) (point-max)))))
                       (cm/stash--buffers)))
         (dir (or (file-name-directory cm/stash-file) default-directory))
         (tmp (make-temp-file (expand-file-name "cm-stash-" dir))))
    (with-temp-file tmp
      (let ((print-length nil) (print-level nil))
        (prin1 data (current-buffer))))
    (rename-file tmp cm/stash-file t)))

(defun cm/stash-load ()
  "Recreate the global stash buffers from `cm/stash-file'.
On a corrupt file, back it up to FILE.bak and warn instead of silently
discarding it — the next save then can't clobber the only copy."
  (when (file-readable-p cm/stash-file)
    (let ((data (condition-case err
                    (with-temp-buffer
                      (insert-file-contents cm/stash-file)
                      (goto-char (point-min))
                      (read (current-buffer)))
                  (error
                   (let ((bak (concat cm/stash-file ".bak")))
                     (ignore-errors (copy-file cm/stash-file bak t))
                     (lwarn 'cm/project-sessions :error
                            "Corrupt stash file %s (%S); backed up to %s, starting with an empty stash"
                            cm/stash-file err bak))
                   nil))))
      (dolist (item data)
        (let ((name (car item)) (text (cadr item)))
          (with-current-buffer (get-buffer-create name)
            (unless (string= name "*scratch*")
              (funcall cm/scratch-default-mode))
            (erase-buffer)
            (when text (insert text))))))))

;; --- The flip (driven by C-x p p via advice in setup) ----------------------

(defun cm/session-switch-to-project (dir)
  "Save the current project session, tear it down, and switch to the project at DIR.
Returns `not-a-project', `noop', `restored', or `created'.
The current session is saved only when one is loaded (`easysession-save' errors
otherwise).  Project-scratch buffers are killed explicitly because
`easysession-kill-all-buffers' spares special buffers; they are restored from
the target session's blob.  The global stash is saved before teardown and
reloaded after, so it survives the kill."
  (let* ((root (cm/session--root-of dir))
         (target (and root (cm/session-name-for-project root)))
         (current (easysession-get-session-name)))
    (cond
     ((null target)
      (message "[cm/session] %s is not a project" dir)
      'not-a-project)
     ((equal target current)
      (message "[cm/session] already in %s" target)
      'noop)
     (t
      (let ((existing (file-exists-p (expand-file-name target easysession-directory))))
        (save-some-buffers nil (lambda () (and buffer-file-name (buffer-modified-p))))
        (cm/stash-save)
        (when current (easysession-save))
        (dolist (buf (seq-filter #'cm/scratch--project-buffer-p (buffer-list)))
          (kill-buffer buf))
        (easysession-kill-all-buffers)
        (let ((easysession-switch-to-save-session nil))
          (easysession-switch-to target))
        (cm/stash-load)
        (message "[cm/session] switched to %s" target)
        (if existing 'restored 'created))))))

;; --- Handler registration --------------------------------------------------

(defun cm/session--install-handlers ()
  "Register cm-project-scratch save/load handlers with easysession.
Uses `easysession-define-generic-save-handler' to return the structured
\(key value remaining-buffers) alist that `easysession-save' expects.
`easysession-define-save-handler' expects the user function to return
\((buffers . DATA) (remaining-buffers . REST)) — our standalone serializer
returns a plain data alist, not that structured form — so this wrapper builds
the full alist directly while keeping `cm/scratch--save-handler' testable as a
pure serialization function."
  (easysession-define-load-handler "cm-project-scratch"
    #'cm/scratch--load-handler)
  (easysession-define-generic-save-handler "cm-project-scratch"
    (let ((data (cm/scratch--save-handler buffers)))
      (when data
        (let ((remaining (seq-remove #'cm/scratch--project-buffer-p buffers)))
          (list (cons 'key "cm-project-scratch")
                (cons 'value data)
                (cons 'remaining-buffers remaining)))))))

;; --- olivetti footprint repair (session-restore desync) --------------------
;;
;; `olivetti-mode' produces its effect entirely as WINDOW state — window
;; margins and the fringe layout (see docs/agent-guide/fonts-and-olivetti.md).
;; easysession persists the workspace via `frameset-save' -> `window-state-get',
;; which faithfully captures those margins/fringes; but `olivetti-mode' is a
;; buffer-local minor mode that nothing re-enables on restore (it is
;; deliberately hooked into no major mode, and easysession restores buffers by
;; re-visiting files, re-running only the major mode + its hooks).  So a
;; restored buffer wears olivetti's costume — centered column, no bands — while
;; the mode is OFF: `C-c T o' then turns it *on*, and worse, with no olivetti
;; hook on `window-size-change-functions' the column no longer tracks resizes.
;;
;; The repair re-runs the mode rather than re-applying its geometry: turning
;; `olivetti-mode' on recomputes margins/fringes for the CURRENT frame size and
;; reinstalls the resize hooks — it fixes the cause (mode off), not the symptom
;; (stale margins).  Detection is by footprint: in this config only olivetti
;; sets window margins (diff-hl uses fringes; the table/code narrowers use
;; `narrow-to-region'), so a positive left margin with the mode off is
;; unambiguously a restored olivetti window.  If some future package also sets
;; window margins, tighten `cm/session--olivetti-footprint-p'.

(defun cm/session--olivetti-footprint-p (mode-on left-margin-cols)
  "Non-nil when a window wears olivetti's footprint but its buffer's mode is off.
MODE-ON is the buffer's `olivetti-mode' value; LEFT-MARGIN-COLS is the car of
`window-margins' (nil when unset).  See the commentary above for why a positive
left margin with the mode off means a restored-but-not-re-enabled olivetti."
  (and (not mode-on) (integerp left-margin-cols) (> left-margin-cols 0)))

(defun cm/session--reenable-olivetti ()
  "Re-enable `olivetti-mode' in windows left wearing its restored footprint.
Run from `easysession-after-load-hook' to repair the frameset's persist-the-
effect-not-the-cause desync described in the commentary above."
  (when (featurep 'olivetti)
    (walk-windows
     (lambda (w)
       (when (cm/session--olivetti-footprint-p
              (buffer-local-value 'olivetti-mode (window-buffer w))
              (car (window-margins w)))
         (with-selected-window w
           (olivetti-mode 1))))
     nil t)))

;; --- C-x p p advice, startup restore, setup --------------------------------

(defun cm/session--project-switch-advice (_orig &optional dir &rest _)
  "Route `project-switch-project' through the session flip.
DIR is the chosen project directory (read interactively when nil).  A brand-new
project (no saved session) lands blank, so kick off `project-find-file' to help
the user start; an existing project is fully restored and needs nothing more."
  (let ((dir (or dir (project-prompt-project-dir))))
    (when (eq 'created (cm/session-switch-to-project dir))
      (let ((default-directory dir))
        (project-find-file)))))

(defun cm/session-startup ()
  "Load the global stash, then restore the launch directory's project session.
Restores only when a saved session exists for the launch project; otherwise
leaves Emacs blank (a fresh project is created on the first `C-x p p')."
  (cm/stash-load)
  (when-let* ((root (cm/session--root-of default-directory))
              (name (cm/session-name-for-project root)))
    (when (file-exists-p (expand-file-name name easysession-directory))
      (let ((easysession-switch-to-save-session nil))
        (easysession-switch-to name)))))

(defun cm/project-sessions-setup ()
  "Enable per-project session persistence.  Call after `easysession' is loaded."
  (require 'easysession)
  ;; Let saveplace restore point during session restore (easysession suppresses
  ;; it by default to own point via window-state, which is unreliable headless).
  (setq easysession-exclude-from-find-file-hook
        (delq 'save-place-find-file-hook easysession-exclude-from-find-file-hook))
  (setq easysession-save-interval cm/session-save-interval)
  ;; Never prompt to confirm creating a project's session on first switch —
  ;; zero-ceremony flipping is the whole point (C-x p p into a new project
  ;; should create its session silently).
  (setq easysession-confirm-new-session nil)
  (easysession-save-mode 1)
  (cm/session--install-handlers)
  (advice-add 'project-switch-project :around #'cm/session--project-switch-advice)
  (add-hook 'emacs-startup-hook #'cm/session-startup)
  (add-hook 'kill-emacs-hook #'cm/stash-save)
  ;; Ride easysession's save cadence (periodic + flip + exit) so the stash has
  ;; the same ~cm/session-save-interval crash bound as the session blob.
  (add-hook 'easysession-before-save-hook #'cm/stash-save)
  ;; Repair the olivetti footprint/mode desync on every restore (see above).
  (add-hook 'easysession-after-load-hook #'cm/session--reenable-olivetti))

(provide 'cm-project-sessions)
;;; cm-project-sessions.el ends here
