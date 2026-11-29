;;; init.el --- Main configuration -*- lexical-binding: t; no-byte-compile: t; -*-

;;; Commentary:
;; Main Emacs configuration, loaded after early-init.el.

;;; Code:

;;;; Startup time display.
(add-hook 'emacs-startup-hook
          (lambda ()
            (message "Emacs loaded in %s with %d garbage collections."
                     (format "%.2f seconds"
                             (float-time
                              (time-subtract after-init-time before-init-time)))
                     gcs-done)))

;;;; Bootstrap straight.el.
(defvar bootstrap-version)
(let ((bootstrap-file
       (expand-file-name
        "straight/repos/straight.el/bootstrap.el"
        (or (bound-and-true-p straight-base-dir)
            user-emacs-directory)))
      (bootstrap-version 7))
  (unless (file-exists-p bootstrap-file)
    (with-current-buffer
        (url-retrieve-synchronously
         "https://raw.githubusercontent.com/radian-software/straight.el/develop/install.el"
         'silent 'inhibit-cookies)
      (goto-char (point-max))
      (eval-print-last-sexp)))
  (load bootstrap-file nil 'nomessage))

;;;; use-package integration.
;; Force core libraries to use Emacs built-ins, avoiding straight duplicates.
(straight-use-package '(project :type built-in))
(straight-use-package '(xref :type built-in))
(straight-use-package 'use-package)
(setq straight-use-package-by-default t)

;;;; Custom file.
(setq custom-file (expand-file-name "custom.el" user-emacs-directory))
(when (file-exists-p custom-file)
  (load custom-file nil 'nomessage))

;;;; Local machine-specific overrides (not tracked).
(defvar cm/mouse-profile 'wheel
  "Scrolling profile for this machine. Expected values: `wheel' or `trackpad'.")

(let ((local-settings-file (expand-file-name "local-settings.el" user-emacs-directory)))
  (when (file-exists-p local-settings-file)
    (load local-settings-file nil 'nomessage)))

;;;; Keep backup, auto-save, and lock files out of working directories.
(let ((saves-dir (expand-file-name "saves/" user-emacs-directory)))
  (make-directory saves-dir t)
  (setq backup-directory-alist `(("." . ,saves-dir))
        auto-save-file-name-transforms `((".*" ,saves-dir t))
        lock-file-directory saves-dir))

;;;; Trust dir-local variables and eval blocks.
(setq enable-local-variables :all
      enable-local-eval t)

;;;; Remove training wheels from useful commands.
(put 'narrow-to-region 'disabled nil)
(put 'downcase-region 'disabled nil)

;;;; Don't prompt on quit — Emacs restarts just fine.
(setq confirm-kill-emacs nil)

;;;; Shell configuration — use fish where appropriate.
;; bash for non-interactive `shell-command' (predictable scripts); fish for
;; the interactive `M-x shell' buffer.  The terminal emulator's shell is
;; configured in its own use-package block (see `ghostel-shell' below).
(setq shell-file-name (executable-find "bash"))
(setq-default explicit-shell-file-name "/usr/bin/fish")

;;;; Auto-revert buffers when files change on disk.
(global-auto-revert-mode 1)

;;;; Replace active region when typing.
(delete-selection-mode 1)

;;;; Electric indent — re-indent automatically on newline and certain characters.
;; On by default in Emacs 29+; made explicit for clarity.
(electric-indent-mode 1)

;;;; Electric pairs — auto-insert closing delimiters and, crucially,
;;;; expand {|} into a three-line block on RET (electric-pair-open-newline-between-pairs).
(electric-pair-mode 1)

;;;; Tab display/indent defaults.
;; Keep literal tab characters visually narrow unless a mode overrides it.
(setq-default tab-width 4)
;; TAB indents normally, but triggers completion when indentation is not applicable.
(setq tab-always-indent 'complete)

;;;; Highlight current line.
(global-hl-line-mode 1)

;;;; Performance — skip unnecessary work on every redisplay cycle.
;; Assume left-to-right text everywhere (skip bidi scanning).
(setq-default bidi-display-reordering 'left-to-right
              bidi-paragraph-direction 'left-to-right)
(setq bidi-inhibit-bpa t)
;; Defer fontification while typing — catches up instantly when idle.
(setq redisplay-skip-fontification-on-input t)
;; 4MB process output buffer — LSP servers routinely send large responses.
(setq read-process-output-max (* 4 1024 1024))

;;;; Kill ring sanity.
;; Save clipboard content to kill ring before replacing it with a kill.
(setq save-interprogram-paste-before-kill t)
;; Don't store duplicate kills.
(setq kill-do-not-save-duplicates t)
;; X selection reads — including the pre-kill preservation above — block until the
;; current CLIPBOARD owner replies. A wedged owner (e.g. a hung Brave) otherwise
;; stalls every M-w for the 5s default and the copy never reaches CLIPBOARD
;; (PRIMARY/middle-click still works). Cap the wait at 1s. The real fix is copyq
;; (a clipboard-manager daemon that owns CLIPBOARD responsively, so reads never
;; hang); this is the belt-and-suspenders for the brief windows before it re-seizes.
(setq x-selection-timeout 1000)
;; Second failure mode of the same pre-kill read: when the clipboard holds a
;; NON-text item — e.g. a flameshot screenshot served by copyq — the owner
;; refuses every text target and Emacs prints "Selection owner couldn't convert:
;; UTF8_STRING/STRING/COMPOUND_TEXT/text-plain" once per target on every M-w. The
;; kill still completes (text lands on the clipboard); the messages are pure
;; noise. Fix: look before reading — only interrogate the clipboard as text when
;; it actually advertises a text TARGET, otherwise fall through quietly. Scoped
;; to `interprogram-paste-function' so explicit paste (clipboard-yank) is
;; untouched, and the text-clipboard path behaves exactly as `gui-selection-value'
;; did before.
(defun cm/interprogram-paste-text-only ()
  "CLIPBOARD reader for kill-ring preservation that runs only for text.
Peek at the clipboard's TARGETS and call `gui-selection-value' only when a
text target is offered; otherwise return nil without interrogating an
image-only clipboard (which would emit \"couldn't convert\" chatter)."
  (let ((inhibit-message t)
        (message-log-max nil))
    (when-let* ((targets (ignore-errors (gui-get-selection 'CLIPBOARD 'TARGETS)))
                (has-text (seq-some
                           (lambda (tp)
                             (let ((n (symbol-name tp)))
                               (or (string-search "STRING" n)
                                   (string-search "TEXT" n)
                                   (string-prefix-p "text/" n))))
                           (append targets nil))))
      (ignore-errors (gui-selection-value)))))
(setq interprogram-paste-function #'cm/interprogram-paste-text-only)

;;;; Editing niceties.
;; Auto-chmod files with shebang lines on save.
(add-hook 'after-save-hook #'executable-make-buffer-file-executable-if-script-p)
;; Never ping hostnames in find-file-at-point.
(setq ffap-machine-p-known 'reject)
;; re-builder: use string syntax (no double-escaping).
(setq reb-re-syntax 'string)
;; Auto-select help windows so you can read immediately.
(setq help-window-select t)
;; After first C-u C-SPC, keep pressing C-SPC to pop the mark ring.
(setq set-mark-command-repeat-pop t)

;;;; Recent files.
(use-package recentf
  :straight nil
  :custom
  (recentf-save-file (expand-file-name "recentf" user-emacs-directory))
  (recentf-max-saved-items 20)
  (recentf-exclude '("\\.zip\\'" "\\.gz\\'" "\\.tar\\'" "\\.tar\\.gz\\'"
                     "\\.tar\\.bz2\\'" "\\.tar\\.xz\\'" "\\.tgz\\'"
                     "\\.7z\\'" "\\.rar\\'" "\\.jar\\'"))
  :init
  (add-hook 'after-init-hook #'recentf-mode))

;;;; Save point position in files across sessions.
(use-package saveplace
  :straight nil
  :custom
  (save-place-file (expand-file-name "saveplace" user-emacs-directory))
  :init
  (save-place-mode 1)
  :config
  ;; Recenter after restoring saved position so the cursor isn't at the
  ;; bottom edge of the window.
  (advice-add 'save-place-find-file-hook :after
              (lambda (&rest _)
                (when buffer-file-name (ignore-errors (recenter))))))

;;;; Per-instance server for external scripting (not daemon mode).
;; Each Emacs gets a unique server name based on its PID so external
;; scripts can target a specific instance via emacsclient -s <name>.
(use-package server
  :straight nil
  :config
  (defun cm/clean-stale-server-sockets ()
    "Remove server sockets for Emacs PIDs that are no longer running."
    (let ((dir (or server-socket-dir
                   (format "/run/user/%d/emacs" (user-uid))
                   (format "/tmp/emacs%d" (user-uid)))))
      (when (file-directory-p dir)
        (dolist (sock (directory-files dir t "\\`emacs-[0-9]+\\'"))
          (let ((pid (string-to-number
                      (substring (file-name-nondirectory sock)
                                 (length "emacs-")))))
            (unless (or (= pid (emacs-pid))
                        (and (> pid 0)
                             (file-exists-p (format "/proc/%d" pid))))
              (delete-file sock)
              (message "Cleaned stale server socket: %s"
                       (file-name-nondirectory sock))))))))
  (cm/clean-stale-server-sockets)
  (setq server-name (format "emacs-%d" (emacs-pid)))
  (unless (server-running-p)
    (server-start))
  ;; Register this instance (project-root -> server-name) so agents and
  ;; scripts/emacs-send resolve the right Emacs by project instead of guessing
  ;; last-used.  See cm-ai-registry.el and
  ;; docs/plans/2026-08-28-emacs-agents-bridge-design.md (Section A).
  (when (load (locate-user-emacs-file "cm-ai-registry") t)
    (with-demoted-errors "cm-ai-registry: %S" (cm/ai-registry-register)))
  (defvar cm/last-used-file (expand-file-name "~/.emacs-last-used")
    "File recording the server-name of the most recently focused Emacs.")
  (defun cm/record-last-used-emacs ()
    "Write current `server-name' to `cm/last-used-file' on focus."
    (with-temp-file cm/last-used-file
      (insert server-name)))
  (add-hook 'focus-in-hook #'cm/record-last-used-emacs))

;;;; PATH configuration.
(dolist (dir '("~/.cargo/bin"
               "~/.local/bin"
               "~/go/bin"
               "~/projects/Odin"
               "~/projects/ols"))
  (let ((expanded (expand-file-name dir)))
    (unless (member expanded exec-path)
      (push expanded exec-path))
    (unless (string-match-p (regexp-quote expanded) (getenv "PATH"))
      (setenv "PATH" (concat expanded ":" (getenv "PATH"))))))

;;;; mise — per-directory tool environments (Ruby/Node/… managed via mise).
;; envrc-style: runs `mise env' per buffer and sets buffer-local `exec-path' /
;; `process-environment', so subprocesses (eglot's ruby-lsp, compile, inf-ruby)
;; use the mise-resolved toolchain for THAT buffer's directory.  This is correct
;; even when Emacs is launched with no shell (GUI/WM) and when one instance
;; opens projects pinned to different tool versions — cases the "inherit the
;; launching shell's PATH once" approach silently gets wrong.  `inheritenv' (a
;; hard dependency) makes temp-buffer subprocess spawns inherit that buffer-local
;; env, which is what lets eglot start the right server binary.  Enabled at
;; `after-init' so the manual PATH block above is part of the base environment
;; mise layers onto.  Needs the `mise' CLI (>= 2025.7.1) on PATH.
(use-package mise
  :hook (after-init . global-mise-mode))

;;;; Theme load path.
(add-to-list 'custom-theme-load-path
             (expand-file-name "themes/" user-emacs-directory))

;;;; Theme.
(load-theme 'modus-vivendi-tinted t)

;;;; Theme-derived fringe contrast.
(require 'color)

(defvar cm/fringe-contrast-threshold 0.08
  "HSL lightness threshold for deciding whether a background is light-ish.")

(defvar cm/fringe-darken-amount 24
  "Percent used to darken fringe background on light-ish themes.")

(defvar cm/fringe-lighten-amount 12
  "Percent used to lighten fringe background on dark-ish themes.")

(defun cm/apply-complementary-fringe-background (&rest _)
  "Set fringe background to a contrasting shade of the default background."
  (let* ((default-bg (face-background 'default nil 'default))
         (rgb (and (stringp default-bg) (color-name-to-rgb default-bg))))
    (when rgb
      (let* ((hsl (apply #'color-rgb-to-hsl rgb))
             (lightness (nth 2 hsl))
             (light-ish (>= lightness cm/fringe-contrast-threshold))
             (fringe-bg (if light-ish
                            (color-darken-name default-bg cm/fringe-darken-amount)
                          (color-lighten-name default-bg cm/fringe-lighten-amount))))
        (set-face-attribute 'fringe nil :background fringe-bg)))))

(advice-add 'load-theme :after #'cm/apply-complementary-fringe-background)
(cm/apply-complementary-fringe-background)

;;;; Fonts — fontaine presets manage the default/fixed-pitch/variable-pitch
;;;; triplet together.  TX-02 stays the monospace; Inter is the variable
;;;; (proportional) face.  `mixed-pitch-mode' (configured further down)
;;;; flips `default' to `variable-pitch' buffer-locally in prose modes, while
;;;; faces that inherit from `fixed-pitch' (code, tables, fences) stay mono.
(use-package fontaine
  :custom
  (fontaine-presets
   '((regular
      :default-family "TX-02"
      :default-height 140
      :fixed-pitch-family "TX-02"
      :fixed-pitch-height 1.0
      :variable-pitch-family "Inter"
      :variable-pitch-height 1.0
      :line-spacing 0.1)
     (large
      :inherit regular
      :default-height 170)
     (t
      :default-weight regular
      :variable-pitch-weight regular
      :bold-weight bold)))
  :config
  (fontaine-mode 1)
  (fontaine-set-preset 'regular))

(set-fontset-font t 'emoji (font-spec :family "JoyPixels") nil 'prepend)

;; Startup-race workaround: `fontaine-set-preset' calls `set-face-attribute'
;; on `default' (and friends), which cascades face-spec recomputation across
;; every face that inherits from default — i.e. all `font-lock-*-face's.  If
;; that cascade lands after the initial display of buffers visible at
;; startup (most reliably *scratch*), they render with no font-lock applied
;; until the next redisplay (any key event).  Symptom is intermittent (~1 in
;; 5 starts) because it depends on whether init finishes before or after the
;; first display pass.  Force a synchronous re-fontify at end of init so the
;; user never sees the un-fontified state.  Skip internal buffers (leading
;; space in name) to avoid touching daemon/server bookkeeping buffers.
(defun cm/refontify-user-buffers ()
  "Force `font-lock-ensure' on every user buffer that has font-lock on.
Workaround for the fontaine/face-cascade race that occasionally leaves
*scratch* (and other startup-visible buffers) un-fontified."
  (dolist (buf (buffer-list))
    (with-current-buffer buf
      (when (and font-lock-mode
                 (not (string-prefix-p " " (buffer-name))))
        (font-lock-flush)
        (font-lock-ensure)))))

(add-hook 'after-init-hook #'cm/refontify-user-buffers)

;; Proportional-text buffers: remap `default' to `variable-pitch'; faces that
;; inherit from `fixed-pitch' (markdown code/tables, org code/verbatim) stay
;; monospaced.  Org's `org-table' face does NOT inherit fixed-pitch by default,
;; so org tables would mis-align under proportional — remap it explicitly.
(use-package mixed-pitch
  :hook ((markdown-mode . mixed-pitch-mode)
         (gfm-mode      . mixed-pitch-mode)
         (org-mode      . mixed-pitch-mode)
         (text-mode     . mixed-pitch-mode)
         (Info-mode     . mixed-pitch-mode)
         (helpful-mode  . mixed-pitch-mode)
         (help-mode     . mixed-pitch-mode)
         (eww-mode      . mixed-pitch-mode))
  :config
  ;; Neither `org-table' nor `markdown-table-face' inherits from `fixed-pitch'
  ;; by default — under bare mixed-pitch their cell content (and the spaces
  ;; that pad each column to width) would render proportionally and the
  ;; columns would visibly mis-align.  Both need explicit add-to-list.
  (add-to-list 'mixed-pitch-fixed-pitch-faces 'org-table)
  (add-to-list 'mixed-pitch-fixed-pitch-faces 'markdown-table-face))

;; valign — tables are aligned on screen, not in the file.  A table can be
;; stored minimal (`| a | b |'); valign stretches the space before each `|'
;; with a `(space :align-to PIXELS)' display property, so the columns line
;; up while the bytes on disk stay unpadded (agents read fewer tokens, diffs
;; carry no re-padding churn).  Widths are measured in pixels, so wide
;; chars (✅) and proportional fonts align too.  `gfm-mode' derives from
;; `markdown-mode', so one hook covers every `.md' buffer.  Limits: GUI
;; frames only; a table over `valign-max-table-size' (4000 chars) is left
;; raw; each cell needs one space on each side of its content.  On trial
;; since 2026-11-26.  To revert, delete this block.
(use-package valign
  :hook ((markdown-mode . valign-mode)
         (org-mode      . valign-mode)))

;; Auto-wrap prose: `text-mode' is built-in (no use-package block) so hook
;; here.  markdown-mode/gfm-mode and org-mode get visual-line-mode via their
;; own :hook lists; centralizing text-mode keeps it discoverable next to
;; the other prose wiring.
(add-hook 'text-mode-hook #'visual-line-mode)

;; Olivetti — centered text with configurable body width.  Deliberately not
;; hooked into any mode; flip on per-buffer with `C-c T o' when wanted.
;;
;; Tuned for a chrome-free reading column (2026-09-12):
;; - `olivetti-body-width' as a FLOAT is a fraction of the window, and
;;   olivetti recomputes it on every resize (`window-size-change-functions'),
;;   so the column tracks the frame instead of sitting at `fill-column' + 2.
;; - Olivetti remaps the `fringe' face to `olivetti-fringe' in its buffers
;;   (unconditionally).  A theme may set that face's :background explicitly
;;   (modus-vivendi-tinted → bg-dim), which painted two bands hugging the
;;   text.  We null it below with an OVERRIDE face spec (`face-spec-set' with
;;   no spec-type), which `face-spec-recalc' applies AFTER every theme spec,
;;   so it beats the theme and survives a runtime `load-theme'.  Two traps:
;;   `:custom-face' is the WRONG tool here — it stores a `face-defface-spec'
;;   (the base spec; see use-package-core.el), which the theme's explicit
;;   value overrides, leaving the band visible; and `:background unspecified'
;;   is load-bearing — an explicit attribute beats an inherited one, so
;;   `:inherit default' alone would still lose, but nulling the background
;;   lets inheritance fill in the buffer bg.  Fringe WIDTH is untouched, so
;;   diff-hl / flymake bitmaps still draw.
;; - Fringes normally sit between the margins and the text.  Olivetti's
;;   reset re-issues `set-window-fringes' with OUTSIDE-MARGINS nil on every
;;   recalc, so a one-shot flip is undone by the next resize; the `:after'
;;   advice re-flips it whenever olivetti lays out a window whose buffer has
;;   the mode on, parking the left fringe (git / flymake marks) at the frame
;;   edge.  On mode exit `olivetti-mode' is already nil, so the advice
;;   no-ops and the default layout returns.
(use-package olivetti
  :custom
  (olivetti-body-width (/ 2.0 3))   ; the central 2/3 of the window
  :config
  ;; Override spec (NOT `:custom-face' — see the trap noted above): make the
  ;; olivetti-only fringe face vanish into the buffer background.
  (face-spec-set 'olivetti-fringe
                 '((t (:inherit default :background unspecified))))
  (defun cm/olivetti--fringes-outside-margins (window-or-frame)
    "Keep WINDOW-OR-FRAME's fringes outside its margins while olivetti is on.
`:after' advice for `olivetti-set-window', which recurses per window when
handed a frame, so only act on windows whose buffer has `olivetti-mode'."
    (when (and (windowp window-or-frame)
               (buffer-local-value 'olivetti-mode (window-buffer window-or-frame)))
      (let ((fringes (window-fringes window-or-frame)))
        (set-window-fringes window-or-frame (car fringes) (cadr fringes) t))))
  (advice-add 'olivetti-set-window :after #'cm/olivetti--fringes-outside-margins))

;;;; Smooth scrolling (built-in pixel precision + horizontal wheel support).
(defun cm/apply-scrolling-profile ()
  "Apply scrolling settings from `cm/mouse-profile'."
  (pcase cm/mouse-profile
    ('trackpad
     (setq pixel-scroll-precision-use-momentum t
           pixel-scroll-precision-interpolate-page nil
           pixel-scroll-precision-interpolate-mice t
           mouse-wheel-progressive-speed nil
           mouse-wheel-tilt-scroll t
           mouse-wheel-flip-direction t
           mouse-wheel-scroll-amount '(1 ((shift) . hscroll))
           mouse-wheel-scroll-amount-horizontal 2))
    (_
     ;; Wheel profile favors immediate response over interpolation.
     (setq pixel-scroll-precision-use-momentum nil
           pixel-scroll-precision-interpolate-page nil
           pixel-scroll-precision-interpolate-mice nil
           mouse-wheel-progressive-speed nil
           mouse-wheel-tilt-scroll t
           mouse-wheel-flip-direction nil
           mouse-wheel-scroll-amount '(1 ((shift) . hscroll))
           mouse-wheel-scroll-amount-horizontal 2)))
  (pixel-scroll-precision-mode 1))

(cm/apply-scrolling-profile)

;;;; which-key.
(use-package which-key
  :config
  (which-key-mode))

;;;; Window management.
;; Proportional resizing — all windows rebalance when splitting/deleting.
(setq window-combination-resize t)
;; Winner-mode: undo/redo window layouts.  C-x 1 toggles between
;; single-window and the previous layout instead of being destructive.
(winner-mode 1)
(defun cm/toggle-delete-other-windows ()
  "Delete other windows if any, or restore previous layout via winner-undo."
  (interactive)
  (if (equal (selected-window) (next-window))
      (winner-undo)
    (delete-other-windows)))
(global-set-key (kbd "C-x 1") #'cm/toggle-delete-other-windows)

;;;; windmove — directional window navigation.
(global-set-key (kbd "M-s-<left>") #'windmove-left)
(global-set-key (kbd "M-s-<right>") #'windmove-right)
(global-set-key (kbd "M-s-<up>") #'windmove-up)
(global-set-key (kbd "M-s-<down>") #'windmove-down)

;;;; Toggle window split orientation.
(defun cm/toggle-window-split ()
  "Toggle a two-window frame between horizontal and vertical split.
Preserves buffer contents, scroll positions, and selection."
  (interactive)
  (unless (= (count-windows) 2)
    (user-error "Can only toggle with exactly 2 windows"))
  (let* ((win1 (selected-window))
         (win2 (next-window win1 nil (selected-frame)))
         (state1 (window-state-get win1))
         (state2 (window-state-get win2))
         (e1 (window-edges win1))
         (e2 (window-edges win2))
         (vertical-p (= (car e1) (car e2))))
    (delete-other-windows win1)
    (let ((new-win (if vertical-p
                       (split-window-horizontally)
                     (split-window-vertically))))
      (window-state-put state1 (selected-window))
      (window-state-put state2 new-win)
      (select-window win1))))

(global-set-key (kbd "C-c |") #'cm/toggle-window-split)

;;;; Quick toggles — C-c T prefix.
(defvar cm/toggles-map (make-sparse-keymap)
  "Keymap for quick mode toggles under `C-c T'.")
(global-set-key (kbd "C-c T") cm/toggles-map)
(define-key cm/toggles-map (kbd "w") #'visual-line-mode)
(define-key cm/toggles-map (kbd "t") #'toggle-truncate-lines)
(define-key cm/toggles-map (kbd "s") #'whitespace-mode)
(define-key cm/toggles-map (kbd "f") #'flyspell-mode)
(define-key cm/toggles-map (kbd "p") #'mixed-pitch-mode)
(define-key cm/toggles-map (kbd "o") #'olivetti-mode)
(defun cm/toggle-scrolling-profile ()
  "Toggle `cm/mouse-profile' between `trackpad' and `wheel' and re-apply."
  (interactive)
  (setq cm/mouse-profile (if (eq cm/mouse-profile 'trackpad) 'wheel 'trackpad))
  (cm/apply-scrolling-profile)
  (message "Scrolling profile: %s" cm/mouse-profile))
(define-key cm/toggles-map (kbd "m") #'cm/toggle-scrolling-profile)

;;;; Word motion/deletion tuned for editor-like chunk behavior.
(defun cm/relevant-match-syntax (in)
  "Return syntax spec string for IN used by chunk movement/deletion."
  (if (or (eq in ?\s) (eq in ?>))
      " >"
    (char-to-string in)))

(defun cm/move-right ()
  "Move right by syntax chunk."
  (interactive "^")
  (unless (eobp)
    (let ((syntax (cm/relevant-match-syntax (char-syntax (char-after)))))
      (skip-syntax-forward syntax))))

(defun cm/move-left ()
  "Move left by syntax chunk."
  (interactive "^")
  (unless (bobp)
    (let ((syntax (cm/relevant-match-syntax (char-syntax (char-before)))))
      (skip-syntax-backward syntax))))

(defun cm/backward-delete-word ()
  "Delete backward by syntax chunk."
  (interactive)
  (unless (bobp)
    (let ((end (point))
          (syntax (cm/relevant-match-syntax (char-syntax (char-before)))))
      (skip-syntax-backward syntax)
      (delete-region (point) end))))

(defun cm/delete-word ()
  "Delete forward by syntax chunk."
  (interactive)
  (unless (eobp)
    (let ((start (point))
          (syntax (cm/relevant-match-syntax (char-syntax (char-after)))))
      (skip-syntax-forward syntax)
      (delete-region start (point)))))

(defun cm/move-line (n)
  "Move current line by N lines, preserving column when possible."
  (let ((line (line-number-at-pos))
        (last-line (line-number-at-pos (point-max)))
        (col (current-column)))
    (cond
     ((and (< n 0) (= line 1))
      (user-error "Already at top of buffer"))
     ((and (> n 0) (>= line last-line))
      (user-error "Already at bottom of buffer"))
     (t
      (beginning-of-line)
      (let* ((start (point))
             (_ (forward-line 1))
             (text (delete-and-extract-region start (point))))
        (forward-line n)
        (let ((insert-pos (point)))
          (insert text)
          (goto-char insert-pos)
          (move-to-column col t)))))))

(defun cm/move-line-up ()
  "Move current line up by one line."
  (interactive)
  (cm/move-line -1))

(defun cm/move-line-down ()
  "Move current line down by one line."
  (interactive)
  (cm/move-line 1))

(global-set-key (kbd "C-<right>") #'cm/move-right)
(global-set-key (kbd "C-<left>") #'cm/move-left)
(global-set-key (kbd "C-<backspace>") #'cm/backward-delete-word)
(global-set-key (kbd "C-<delete>") #'cm/delete-word)
(global-set-key (kbd "M-<up>") #'cm/move-line-up)
(global-set-key (kbd "M-<down>") #'cm/move-line-down)
(global-set-key (kbd "C-M-'") #'forward-sexp)
(global-set-key (kbd "C-M-;") #'backward-sexp)
(global-set-key (kbd "M-d") #'duplicate-dwim)

;;;; Function-key bindings.
(global-set-key (kbd "<f2>") #'browse-url)
(global-set-key (kbd "<f3>") #'kmacro-start-macro)
(global-set-key (kbd "S-<f3>") #'kmacro-end-macro)
(global-set-key (kbd "<f4>") #'kmacro-end-and-call-macro)
(global-set-key (kbd "<f5>") #'project-compile)
(global-set-key (kbd "<f6>") #'flyspell-buffer)
(global-set-key (kbd "<f9>") #'next-error)
(global-set-key (kbd "<f10>") #'previous-error)

(defun cm/format-buffer ()
  "Organize imports (if available) and format via eglot."
  (interactive)
  (cm/eglot-organize-imports)
  (ignore-errors (eglot-format))
  (message "... formatted"))

(global-set-key (kbd "<f12>") #'cm/format-buffer)

;;;; Vertico — vertical minibuffer completion UI.
(use-package vertico
  :init
  (vertico-mode)
  :custom
  (vertico-cycle t))

;;;; vertico-directory — improved minibuffer directory editing.
(use-package vertico-directory
  :straight nil
  :after vertico
  :bind (:map vertico-map
              ("RET"   . vertico-directory-enter)
              ("DEL"   . vertico-directory-delete-char)
              ("M-DEL" . vertico-directory-delete-word))
  :hook (rfn-eshadow-update-overlay . vertico-directory-tidy))

;;;; vertico-repeat — repeat prior minibuffer sessions.
(use-package vertico-repeat
  :straight nil
  :after vertico
  :init
  (add-hook 'minibuffer-setup-hook #'vertico-repeat-save)
  :bind (("M-R" . vertico-repeat)
         :map vertico-map
         ("M-r" . vertico-repeat-select)))

;;;; vertico-multiform — command-specific completion UIs.
(use-package vertico-multiform
  :straight nil
  :after vertico
  :init
  (vertico-multiform-mode 1))

;;;; Orderless — flexible completion matching.
(use-package orderless
  :custom
  (completion-styles '(orderless basic))
  (completion-category-overrides '((file (styles partial-completion)))))

;;;; Marginalia — rich annotations in the minibuffer.
(use-package marginalia
  :init
  (marginalia-mode))

;;;; savehist — persist minibuffer/command history across sessions.
(use-package savehist
  :straight nil
  :init
  (savehist-mode 1))

;;;; prescient — sort by recent/frequent usage.
(use-package prescient
  :custom
  (prescient-history-length 1000)
  (prescient-save-file (expand-file-name "prescient-save.el" user-emacs-directory))
  :config
  (prescient-persist-mode 1))

;;;; vertico-prescient — apply prescient sorting to Vertico/M-x.
(use-package vertico-prescient
  :after (vertico prescient)
  :config
  (vertico-prescient-mode 1))

;;;; Consult seed helpers.
(defvar cm/consult-region-max-chars 180
  "Maximum region size used to seed Consult input.")

(defun cm/consult-region-seed ()
  "Return a normalized active-region seed for Consult, or nil.
Seeding is skipped for multi-line or very large regions."
  (when (use-region-p)
    (let* ((raw (buffer-substring-no-properties (region-beginning) (region-end)))
           (text (string-trim raw)))
      (when (and (> (length text) 0)
                 (<= (length text) cm/consult-region-max-chars)
                 (not (string-match-p "\n" text)))
        text))))

(defun cm/consult-line-dwim ()
  "Run `consult-line' seeded from region when appropriate."
  (interactive)
  (consult-line (cm/consult-region-seed)))

(defun cm/consult-git-grep-dwim ()
  "Run `consult-git-grep' seeded from region when appropriate."
  (interactive)
  (consult-git-grep nil (cm/consult-region-seed)))

(defun cm/consult-ripgrep-dwim ()
  "Run `consult-ripgrep' seeded from region when appropriate."
  (interactive)
  (consult-ripgrep nil (cm/consult-region-seed)))

(defun cm/consult-find-dwim ()
  "Run `consult-find' seeded from region when appropriate."
  (interactive)
  (consult-find nil (cm/consult-region-seed)))

(defun cm/thing-at-point-seed ()
  "Return symbol-at-point, falling back to word-at-point, or nil."
  (or (thing-at-point 'symbol t)
      (thing-at-point 'word t)))

(defun cm/project-root-or-default ()
  "Return current project root when available, else `default-directory'."
  (if-let* ((project (project-current nil)))
      (project-root project)
    default-directory))

(defun cm/consult-ripgrep-thing-at-point-literal ()
  "Run `consult-ripgrep' using thing-at-point as a literal pattern."
  (interactive)
  (let ((thing (cm/thing-at-point-seed)))
    (consult-ripgrep nil (and thing (regexp-quote thing)))))

(defun cm/consult-ripgrep-thing-at-point-regexp ()
  "Run `consult-ripgrep' using thing-at-point as a regexp pattern."
  (interactive)
  (consult-ripgrep nil (cm/thing-at-point-seed)))

(defun cm/consult-ripgrep-sql-thing-at-point-literal ()
  "Search SQL files in the project using thing-at-point as literal input."
  (interactive)
  (let* ((thing (cm/thing-at-point-seed))
         (initial (and thing (regexp-quote thing)))
         (root (cm/project-root-or-default))
         (consult-ripgrep-args
          (concat consult-ripgrep-args " --glob=*.sql --glob=*.psql")))
    (consult-ripgrep root initial)))

;;;; Consult — enhanced minibuffer commands.
(use-package consult
  :custom
  (xref-show-xrefs-function #'consult-xref)
  (xref-show-definitions-function #'consult-xref)
  :bind
  (("C-S-s"   . cm/consult-line-dwim)
   ("C-x b"   . consult-buffer)
   ("C-x p b" . consult-project-buffer)
   ("C-x C-r" . consult-recent-file)
   ("C-x 4 b" . consult-buffer-other-window)
   ("M-g g"   . consult-goto-line)
   ("M-g M-g" . consult-goto-line)
   ("M-g e"   . consult-compile-error)
   ("M-g i"   . consult-imenu)
   ("C-c h"   . consult-history)
   ("C-c s"   . cm/consult-ripgrep-dwim)
   ("M-s ."   . cm/consult-ripgrep-thing-at-point-literal)
   ("M-s ,"   . cm/consult-ripgrep-thing-at-point-regexp)
   ("M-s q"   . cm/consult-ripgrep-sql-thing-at-point-literal)
   ("M-s g"   . cm/consult-git-grep-dwim)
   ("M-s r"   . cm/consult-ripgrep-dwim)
   ("M-s f"   . cm/consult-find-dwim)
   ("M-y"     . consult-yank-pop)))

;;;; Embark — contextual actions in minibuffer and buffers.
(use-package embark
  :init
  (setq prefix-help-command #'embark-prefix-help-command)
  :bind
  (("C-." . embark-act)
   ("C-;" . embark-dwim)
   ("C-h B" . embark-bindings)))

;;;; embark-consult — export/preview integration for Consult candidates.
(use-package embark-consult
  :after (embark consult)
  :hook (embark-collect-mode . consult-preview-at-point-mode))

;;;; Avy — fast jump-to-char/word/line navigation.
(use-package avy
  :custom
  (avy-background t)
  :bind
  (("M-j"   . avy-goto-char-timer)
   ("M-g w" . avy-goto-word-1)
   ("M-g e" . avy-goto-line)))

;;;; Ace-window — quick window switching and dispatch actions.
(use-package ace-window
  :custom
  (aw-scope 'frame)
  (aw-dispatch-always nil)
  (aw-keys '(?a ?s ?d ?f ?j ?k ?l))
  :bind
  ([remap other-window] . ace-window)
  ("M-o" . ace-window))

;;;; In-buffer completion — Emacs 31 built-ins, on trial since 2026-09-10.
;;;; Corfu's child-frame popup covered the code around point.  The built-in
;;;; pair below keeps the buffer clear, with one rule: ghost text after point
;;;; appears ONLY when exactly one candidate matches (TAB accepts it);
;;;; otherwise there is no ghost and TAB opens the *Completions* buffer BELOW
;;;; the window (never over it) via `tab-always-indent' = complete.
;;;; Started from Protesilaos' setup, then tightened to that rule:
;;;; https://protesilaos.com/codelog/2026-08-29-emacs-completion-preview-mode/
;;;; The Corfu blocks stay commented out right after, for a one-step revert.

;;;; completion-preview — ghost text for the symbol at point, unique match only.
(use-package completion-preview
  :straight nil
  :demand t
  :bind
  (:map completion-preview-active-mode-map
        ("<tab>" . completion-preview-insert)        ; accept the (unique) candidate
        ("M-i"   . completion-preview-insert-word))  ; or just its next word
  :custom
  (completion-preview-exact-match-only t)   ; several candidates -> no ghost
  (completion-preview-minimum-symbol-length 2)
  :config
  (with-eval-after-load 'org
    (add-to-list 'completion-preview-commands #'org-self-insert-command))
  (global-completion-preview-mode 1))

;;;; minibuffer — the *Completions* buffer as the in-buffer list.  Emacs 31:
;;;; it updates as you type, the selection survives updates, RET picks it.
(use-package minibuffer
  :straight nil
  :demand t
  :bind
  (:map completion-in-region-mode-map
        ("M-i" . minibuffer-choose-completion)
        ("M-n" . minibuffer-next-completion)
        ("M-p" . minibuffer-previous-completion))
  :custom
  (completions-format 'one-column)
  (completions-max-height 12)
  (completion-auto-help t)
  (completion-auto-select nil)
  ;; Arrow keys, RET and C-g act on the visible list from the code buffer.
  (minibuffer-visible-completions t)
  (completion-eager-update t)
  ;; No "Click or type M-i ..." lines and no "N possible completions:" header.
  (completion-show-help nil)
  (completions-header-format nil))

;;;; Corfu (+ history, popupinfo) — DISABLED for the built-in trial above.
;;;; Uncomment these three blocks (and kind-icon below) to revert.
;; ;;;; Corfu — in-buffer completion popup.
;; (use-package corfu
;;   :custom
;;   (corfu-auto nil)
;;   (corfu-cycle t)
;;   (corfu-preselect 'prompt)
;;   :init
;;   (global-corfu-mode))
;;
;; ;;;; corfu-history — rank candidates by prior selections.
;; (use-package corfu-history
;;   :straight nil
;;   :after corfu
;;   :init
;;   (corfu-history-mode 1))
;;
;; ;;;; corfu-popupinfo — inline documentation popup for Corfu candidates.
;; (use-package corfu-popupinfo
;;   :straight nil
;;   :after corfu
;;   :custom
;;   (corfu-popupinfo-delay '(0.7 . 0.3))
;;   :init
;;   (corfu-popupinfo-mode 1))

;;;; tempel — lightweight templates integrated with completion.
(use-package tempel
  :bind
  (("M-+" . tempel-complete)
   ("M-*" . tempel-insert))
  :init
  (defun cm/tempel-setup-capf ()
    "Add Tempel completion to the front of local CAPF list."
    (setq-local completion-at-point-functions
                (cons #'tempel-complete completion-at-point-functions)))
  :hook
  ((prog-mode . cm/tempel-setup-capf)
   (text-mode . cm/tempel-setup-capf)))

(use-package tempel-collection
  :after tempel)

;;;; kind-icon — DISABLED with Corfu (it is a Corfu margin formatter).
;; ;;;; kind-icon — icons for completion candidates.
;; (use-package kind-icon
;;   :after corfu
;;   :custom
;;   (kind-icon-default-face 'corfu-default)
;;   :config
;;   (add-to-list 'corfu-margin-formatters #'kind-icon-margin-formatter))

;;;; Multiple-cursors.
;; Fake cursors have two problems by default; both are fixed below without
;; touching the package source.
;;  1. INVISIBLE: when the real cursor is a bar (ours is `(bar . 3)'), mc draws
;;     each fake cursor as a "|" GLYPH in `mc/cursor-bar-face', whose upstream
;;     default `:height 1' is an ABSOLUTE 0.1pt — a sliver you can't see.
;;  2. FULL-WIDTH: even with the face fixed, that "|" is inserted content (an
;;     overlay `before-string'), so it eats a whole character column and shoves
;;     the line's text right — unlike the real cursor, which the display engine
;;     paints OVER the glyph without moving anything.
;; So rather than fix the face, REPLACE mc's bar `before-string' with a thin
;; PIXEL-width vertical bar — a space carrying `:background' plus a
;; `display (space :width (N))' PIXEL spec, `cm/mc-cursor-bar-width' px wide
;; (matching the real bar's 3px), colored `cm/mc-cursor-darken-factor'x the LIVE
;; `cursor' color (so it tracks the theme — magenta on modus-vivendi-tinted,
;; cream on dracula-pro-blade).  Text then shifts by only those few px, not a
;; full column.
;;
;; LOAD ORDER (the gotcha that bit an earlier attempt): mc's autoloaded commands
;; (`mc/mark-next-like-this' …) `require' `multiple-cursors-CORE' — where the
;; overlay builders live — but NOT the `multiple-cursors' umbrella feature, which
;; nothing loads in normal use.  So a `use-package' `:config' (waiting on the
;; umbrella) never fires; advise off `multiple-cursors-core' instead.
(defvar cm/mc-cursor-darken-factor 0.85
  "Multiplier toward black for the multiple-cursors fake-cursor bars.
Applied to the live `cursor' color: 1.0 = same as point, lower = darker.")

(defvar cm/mc-cursor-bar-width 3
  "Width in PIXELS of the multiple-cursors fake-cursor bar.
Match the real cursor's bar width (`cursor-type' `(bar . N)').")

(defun cm/color-darken (color factor)
  "Return COLOR scaled toward black by FACTOR (0.0-1.0) as a \"#RRGGBB\" string.
COLOR may be a \"#RRGGBB\" hex string (parsed directly — display-independent) or
a color name (resolved via `color-values')."
  (let ((rgb (if (string-match-p "\\`#[0-9a-fA-F]\\{6\\}\\'" color)
                 (list (string-to-number (substring color 1 3) 16)
                       (string-to-number (substring color 3 5) 16)
                       (string-to-number (substring color 5 7) 16))
               (mapcar (lambda (v) (/ v 256)) (color-values color)))))
    (apply #'format "#%02x%02x%02x"
           (mapcar (lambda (c) (min 255 (max 0 (round (* c factor))))) rgb))))

(defun cm/mc--bar-string ()
  "Return a thin vertical bar string for a fake cursor.
`cm/mc-cursor-bar-width' px wide, colored `cm/mc-cursor-darken-factor'x the live
`cursor' color.  Recomputed per overlay, so it tracks the current theme."
  (let* ((cur (face-attribute 'cursor :background nil t))
         (color (if (stringp cur)
                    (cm/color-darken cur cm/mc-cursor-darken-factor)
                  cur)))
    (propertize " "
                'face (list :background color)
                'display (list 'space :width (list cm/mc-cursor-bar-width)))))

(defun cm/mc--thin-bar-overlay (overlay)
  "Rewrite a bar-style fake-cursor OVERLAY to a thin pixel bar, not a full column.
For `:filter-return' advice on mc's overlay builders: only touches overlays whose
`before-string' is mc's \"|\" tagged with `mc/cursor-bar-face', leaving the
non-bar (block / end-of-line) style untouched."
  (when (overlayp overlay)
    (let ((bs (overlay-get overlay 'before-string)))
      (when (and (stringp bs)
                 (eq (get-text-property 0 'face bs) 'mc/cursor-bar-face))
        (overlay-put overlay 'before-string (cm/mc--bar-string)))))
  overlay)

;; Advise off `multiple-cursors-core' (the feature mc actually loads — the
;; umbrella never does).  Both builders share the same "|"-detection filter.
(with-eval-after-load 'multiple-cursors-core
  (advice-add 'mc/make-cursor-overlay-inline :filter-return #'cm/mc--thin-bar-overlay)
  (advice-add 'mc/make-cursor-overlay-at-eol :filter-return #'cm/mc--thin-bar-overlay))

(use-package multiple-cursors
  :custom
  (mc/always-run-for-all t)
  :bind
  (("C->"         . mc/mark-next-like-this)
   ("C-<"         . mc/mark-previous-like-this)
   ("C-c C-<"     . mc/mark-all-like-this)
   ("C-S-c C-S-c" . mc/edit-lines)
   ("C-M->"       . mc/mark-next-like-this-symbol)
   ("C-M-<"       . mc/mark-previous-like-this-symbol)
   ("C-\""        . mc/skip-to-next-like-this)
   ("C-:"         . mc/skip-to-previous-like-this)))

;;;; expand-region — semantic region expansion/shrinking.
(use-package expand-region
  :bind
  (("C-=" . er/expand-region)
   ("C--" . er/contract-region)))

;;;; string-inflection — cycle between snake/camel/pascal/kebab cases.
(use-package string-inflection
  :bind
  (:map prog-mode-map
        ("C-c C-u" . string-inflection-all-cycle)))

;;;; smartparens — auto-pairing and structured editing of delimiters.
(use-package smartparens
  :init
  (smartparens-global-mode 1)
  :config
  (require 'smartparens-config))

;;;; Spell checking — flyspell in text-like modes only.
;;; Use F6 to run flyspell-buffer on demand.
(use-package flyspell
  :straight nil
  :hook
  ((text-mode . flyspell-mode)
   (org-mode . flyspell-mode)
   (markdown-mode . flyspell-mode)))

;;;; Dictionary — offline word lookup against the local dictd.
;;; dictd runs as an OpenRC service bound to 127.0.0.1 (dotfiles
;;; etc/init.d/dictd); see docs/agent-guide/prose-tools.md.  M-# looks up the
;;; region or the word at point, C-u M-# prompts.  In *Dictionary*, `m'
;;; matches near-miss spellings and `D' restricts lookups to one database.
(defun cm/dictionary-dwim (arg)
  "Look up the active region or the word at point in the dictionary.
With prefix ARG, or when there is nothing at point, prompt for the word."
  (interactive "P")
  (require 'dictionary)  ; `dictionary-search-default' is not autoloaded
  (let ((word (and (not arg) (dictionary-search-default))))
    (if word
        (dictionary-search word)
      ;; `dictionary-search' reads a prefix arg as "also prompt for a
      ;; single database", so don't let ours leak through.
      (let ((current-prefix-arg nil))
        (call-interactively #'dictionary-search)))))

(use-package dictionary
  :straight nil
  :bind ("M-#" . cm/dictionary-dwim)
  :custom
  ;; Matches the init script's --listen-to.  A fixed server also means no
  ;; fallback prompt for dict.org when the local one is down.
  (dictionary-server "127.0.0.1")
  ;; Reuse one *Dictionary* buffer instead of *Dictionary*<N> per lookup.
  (dictionary-use-single-buffer t))

;;;; Magit — Git interface.
(use-package magit
  :bind
  (("C-x g" . magit-status)))

;;;; Helpful — better help buffers.
(use-package helpful
  :bind
  ([remap describe-function] . helpful-callable)
  ([remap describe-variable] . helpful-variable)
  ([remap describe-key]      . helpful-key)
  ([remap describe-command]  . helpful-command))

;;;; Popper — popup buffer management.
(defun cm/popper-group-by-project-or-directory ()
  "Group popups by project when available, otherwise by directory."
  (condition-case nil
      (popper-group-by-project)
    (error (popper-group-by-directory))))

(defvar cm/dictionary-popup-fraction 0.5
  "Fraction of the frame height the *Dictionary* popup opens at.")

(defun cm/popper-window-height (win)
  "Size popup WIN: *Dictionary* gets `cm/dictionary-popup-fraction' of the
frame, everything else keeps Popper's fit-to-content default.
*Dictionary* is displayed before its definitions arrive, so fitting it to
content would always pin it at Popper's 1/6-of-the-frame minimum."
  (if (equal (buffer-name (window-buffer win)) "*Dictionary*")
      (let ((lines (floor (* (frame-height) cm/dictionary-popup-fraction))))
        (fit-window-to-buffer win lines lines))
    (popper--fit-window-height win)))

(use-package popper
  :bind
  (("C-`"   . popper-toggle)
   ("M-`"   . popper-cycle)
   ("C-M-`" . popper-toggle-type))
  :custom
  (popper-group-function #'cm/popper-group-by-project-or-directory)
  (popper-window-height #'cm/popper-window-height)
  (popper-reference-buffers
   '("\\*Messages\\*"
     "\\*Warnings\\*"
     "\\*Embark Actions\\*"
     "\\*Embark Collect \\(Live\\|Completions\\)\\*"
     "\\*Occur\\*"
     "\\*SQL: \\(?:<[^>]+>\\|[^*]+\\)\\*"
     "Output\\*$"
     "\\*Async Shell Command\\*"
     ;; By name: the buffer is displayed before `dictionary-mode' is set.
     "\\*Dictionary\\*"
     help-mode
     helpful-mode
     compilation-mode))
  :init
  (popper-mode)
  (popper-echo-mode))

;;;; ghostel — terminal emulator built on libghostty-vt.
;; Replaces vterm.  Default scrollback is 5MB — far more generous than vterm's
;; per-line cap, so no explicit override is needed.  Shell integration
;; (directory tracking, prompt navigation) is on by default for bash/zsh/fish.
;;
;; The prebuilt native module is fetched once per machine.  Upstream defers
;; the download to the first `M-x ghostel' and leaves a warning otherwise;
;; we trigger it at config-load time so a fresh clone just works.
;; `ghostel-download-module' is interactive but only prompts when overwriting
;; an existing module, so a clean first-install call is silent.
(use-package ghostel
  :custom
  (ghostel-shell "/usr/bin/fish")
  :config
  (unless (featurep 'ghostel-module)
    (ignore-errors (ghostel-download-module))))

;;;; rexel — Rex multiplexer sessions in ghostel buffers.
;; Rex keeps shells running on its server (this machine's is found by
;; `rex server status'); rexel streams each terminal block into a ghostel
;; buffer, so one session can be open in Rex Rune and in Emacs at once.
;; Whichever client last took a block sizes it: Emacs takes it when you
;; select its window.  See docs/agent-guide/code-review.md.
(use-package rexel
  :straight (:host github :repo "dakra/rexel" :files ("lisp/*.el"))
  ;; Upstream's prefix, in block buffers and everywhere else.  Org, Python and
  ;; Magit bind C-c C-r themselves and keep it; M-x rexel-attach works there.
  :bind-keymap ("C-c C-r" . rexel-prefix-map)
  :bind (:map project-prefix-map
         ;; C-x p t: this project's Rex session, made with a shell at the root
         ;; if the server has none.  C-x p T: another tab in it.  Upstream
         ;; suggests r/R, but C-x p r is `project-query-replace-regexp'.
         ("t" . rexel-project)
         ("T" . rexel-project-new))
  :custom
  ;; Attach shows the session's focused block instead of asking which.
  (rexel-attach-display 'focused)
  ;; In a project, M-x rexel uses the project's session (labelled with the
  ;; project's name); elsewhere the session labelled "emacs".
  (rexel-default-session-function #'rexel-project-session-label)
  ;; Killing a block buffer only lets go of the block; its program keeps
  ;; running on the server.  Upstream's `close' ends the program, and here
  ;; buffers die in bulk: the C-x p p session flip kills every buffer of the
  ;; project it leaves, which would end an agent mid-task.  Close a block on
  ;; purpose with C-c C-r x.
  (rexel-kill-buffer-action 'keep))

;; Rex hosts reached over ssh.  `rex hosts' knows the desktop only as
;; ssh://[USER@]HOST[:PORT]/SOCKET, which Rex Rune and the rex CLI reach by
;; forwarding the server's socket with `ssh -N -L'.  rexel missed it twice:
;; it no longer read `rex hosts list --json' (see `cm/rexel--ssh-hosts-json'),
;; and it dials only sockets and http(s), so it left ssh:// addresses out.
;; Here each such address stands for a local socket,
;; $XDG_RUNTIME_DIR/rexel-ssh/<emacs pid>-<hash>.sock, that an ssh forward
;; serves, and rexel dials that like this machine's socket.  An address without a SOCKET, which
;; makes Rex run rex on the host to find it, is still left out.  A forward
;; runs until ssh ends it, as when the link dies, or Emacs exits.
(defvar cm/rexel--ssh-forwards (make-hash-table :test #'equal)
  "The ssh forwards by local socket: plists of :dest, :port, :socket, :process and :siblings.
:siblings are the sockets of the host's other addresses.")

(defun cm/rexel--ssh-socket (address)
  "The local socket standing for the server ADDRESS, if an ssh:// one.
ADDRESS is ssh://[USER@]HOST[:PORT]/SOCKET; any other gives nil."
  (when (let ((case-fold-search t)) (string-match-p "\\`ssh://" address))
    (require 'url-parse)
    (let* ((url (url-generic-parse-url address))
           (host (string-trim (or (url-host url) "") "\\[" "\\]"))
           (socket (url-unhex-string (url-filename url))))
      (when (and (not (string-empty-p host)) (file-name-absolute-p socket))
        ;; The pid keeps each Emacs to its own forwards: another's start or
        ;; end would delete this one's socket under its ssh.
        (let ((path (expand-file-name
                     (format "%d-%s.sock" (emacs-pid)
                             (substring (secure-hash 'sha256 address) 0 16))
                     (expand-file-name "rexel-ssh" (or (getenv "XDG_RUNTIME_DIR")
                                                       temporary-file-directory)))))
          (unless (gethash path cm/rexel--ssh-forwards)
            (puthash path (list :dest (if (url-user url) (concat (url-user url) "@" host) host)
                                :port (url-portspec url) :socket socket)
                     cm/rexel--ssh-forwards))
          path)))))

(defun cm/rexel--ssh-start (path)
  "The ssh process forwarding the local socket PATH, started if none runs."
  (let* ((forward (gethash path cm/rexel--ssh-forwards))
         (proc (plist-get forward :process)))
    (if (process-live-p proc)
        proc
      (let ((dir (file-name-directory path)))
        (make-directory dir t)
        (set-file-modes dir #o700))
      (ignore-errors (delete-file path))  ; a dead forward's, so it exists only while one serves
      (let* ((default-directory (expand-file-name "~/"))
             (port (plist-get forward :port))
             (buffer (get-buffer-create (format " *rexel-ssh %s*" (file-name-base path))))
             (proc (progn
                     (with-current-buffer buffer (erase-buffer))
                     (make-process
                      :name (concat "rexel-ssh " (plist-get forward :dest))
                      :buffer buffer :noquery t :connection-type 'pipe
                      ;; Rex's own options: never prompt, no shared master
                      ;; connection, and notice a dead link within 45 seconds.
                      :command `("ssh" "-N" "-T" "-o" "BatchMode=yes" "-o" "ConnectTimeout=10"
                                 "-o" "ServerAliveInterval=15" "-o" "ServerAliveCountMax=3"
                                 "-o" "ControlMaster=no" "-o" "ControlPath=none"
                                 "-o" "ExitOnForwardFailure=yes" "-o" "StreamLocalBindUnlink=yes"
                                 "-o" "StreamLocalBindMask=0177"
                                 ,@(and port (list "-p" (number-to-string port)))
                                 "-L" ,(concat path ":" (plist-get forward :socket))
                                 "--" ,(plist-get forward :dest))
                      :sentinel
                      (lambda (proc _event)
                        ;; Unless a newer forward serves the path by now.
                        (when (and (not (process-live-p proc))
                                   (eq proc (plist-get (gethash path cm/rexel--ssh-forwards)
                                                       :process)))
                          (ignore-errors (delete-file path))))))))
        (puthash path (plist-put forward :process proc) cm/rexel--ssh-forwards)
        proc))))

(defun cm/rexel--ssh-up-p (path)
  "Non-nil if an ssh forward serves the local socket PATH."
  (and (process-live-p (plist-get (gethash path cm/rexel--ssh-forwards) :process))
       (file-exists-p path)))

(defun cm/rexel--ssh-wait (path)
  "Start the forward of PATH and wait until it serves.
Return nil once it does, else why not."
  (let* ((forward (gethash path cm/rexel--ssh-forwards))
         (proc (cm/rexel--ssh-start path))
         (deadline (+ (float-time) 20)))
    ;; ssh makes the socket once it has logged in.
    (while (and (process-live-p proc) (not (file-exists-p path))
                (< (float-time) deadline))
      (accept-process-output proc 0.1))
    (cond ((cm/rexel--ssh-up-p path) nil)
          ((process-live-p proc)
           (delete-process proc)
           (format "%s: no forward within 20 seconds" (plist-get forward :dest)))
          (t (cm/rexel--ssh-why path)))))

(defun cm/rexel--ssh-why (path)
  "Why the ssh forward of PATH ended: ssh's last line, after its destination."
  (let ((forward (gethash path cm/rexel--ssh-forwards)))
    (format "%s: %s" (plist-get forward :dest)
            (let ((proc (plist-get forward :process)))
              (or (and (buffer-live-p (process-buffer proc))
                       (with-current-buffer (process-buffer proc)
                         (car (last (split-string (buffer-string) "\n" t "[ \t\r]+")))))
                  (format "ssh exited with %d" (process-exit-status proc)))))))

(defun cm/rexel--ssh-note-siblings (endpoints)
  "Tell each ssh forward among ENDPOINTS, one host's, about the others.
Once rexel dials one of them, `cm/rexel--ssh-ws-open' stops the rest, so
a host reached at several addresses keeps one ssh connection."
  (dolist (endpoint endpoints)
    (when-let* ((forward (gethash endpoint cm/rexel--ssh-forwards)))
      (puthash endpoint (plist-put forward :siblings (remove endpoint endpoints))
               cm/rexel--ssh-forwards))))

(defun cm/rexel--ssh-connect (host &rest _)
  "Before `rexel--connect' dials HOST, bring up one of its ssh forwards.
HOST is (LABEL . ENDPOINTS).  Its forwards are tried in order until one
serves; an endpoint of another kind ends the search, as rexel dials it."
  (let ((endpoints (cdr host))
        errors)
    (cm/rexel--ssh-note-siblings endpoints)
    (unless (seq-some #'cm/rexel--ssh-up-p endpoints)
      (catch 'done
        (dolist (endpoint endpoints)
          (let ((forward (or (gethash endpoint cm/rexel--ssh-forwards)
                             (throw 'done nil))))
            (message "rexel: ssh to %s..." (plist-get forward :dest))
            (let ((err (cm/rexel--ssh-wait endpoint)))
              (if err (push err errors) (throw 'done nil)))))
        (user-error "Cannot reach %s over ssh: %s"
                    (or (car host) "the server") (string-join (nreverse errors) "; "))))))

(defun cm/rexel--ssh-ws-open (fn endpoint &rest args)
  "Around `rexel--ws-open': dial ENDPOINT with FN unless its ssh forward is down.
A forward that is down is started for rexel's next try, without waiting:
rexel redials from timers, which must not stop Emacs while ssh tries.  It
is not, while another address of its host serves: rexel dials that next.
Dialling a forward stops those of the host's other addresses."
  (when-let* ((forward (gethash endpoint cm/rexel--ssh-forwards)))
    (if (cm/rexel--ssh-up-p endpoint)
        (dolist (other (plist-get forward :siblings))
          (let ((proc (plist-get (gethash other cm/rexel--ssh-forwards) :process)))
            (when (process-live-p proc)
              (delete-process proc))))
      (unless (seq-some #'cm/rexel--ssh-up-p (plist-get forward :siblings))
        (cm/rexel--ssh-start endpoint))
      (error "The ssh forward to %s is not up yet" (plist-get forward :dest))))
  (apply fn endpoint args))

;; C-c C-r r lists the sessions of the servers rexel is connected to, so
;; Emacs connects to all of them once it is idle after starting, as Rex Rune
;; does.  Nothing is attached; a server that cannot be reached is named in a
;; message.  A connection with no session attached is not redialled when it
;; drops: M-x cm/rexel-connect-hosts connects again.
(defvar cm/rexel-connect-at-startup t
  "Non-nil: once idle after starting, connect rexel to every Rex server it knows.")

(defun cm/rexel-connect-hosts ()
  "Connect rexel to every Rex server it knows that it isn't connected to.
Without waiting: a server reached over ssh is connected once one of its
forwards serves, and every address is tried at once."
  (interactive)
  (require 'rexel)
  (dolist (host (rexel--hosts))
    (unless (seq-find (lambda (conn) (equal (rexel--conn-endpoints conn) (cdr host)))
                      rexel--conns)
      (cm/rexel--connect-later host))))

(defun cm/rexel--connect-later (host)
  "Connect to HOST, (LABEL . ENDPOINTS), from a timer once it can be dialled.
Its ssh forwards start at once; the connection waits for one to serve.
If none does, a message says why."
  (let* ((forwards (seq-filter (lambda (e) (gethash e cm/rexel--ssh-forwards)) (cdr host)))
         (name (or (car host) "this machine"))
         (deadline (+ (float-time) 25))
         timer)
    (cm/rexel--ssh-note-siblings (cdr host))
    (mapc #'cm/rexel--ssh-start forwards)
    (setq timer
          (run-at-time
           0 0.5
           (lambda ()
             (cond ((or (null forwards) (seq-some #'cm/rexel--ssh-up-p forwards))
                    (cancel-timer timer)
                    (condition-case err
                        (rexel--connect host #'ignore)
                      (error (message "rexel: cannot connect to %s: %s"
                                      name (error-message-string err)))))
                   ((or (> (float-time) deadline)
                        (not (seq-some (lambda (e)
                                         (process-live-p
                                          (plist-get (gethash e cm/rexel--ssh-forwards) :process)))
                                       forwards)))
                    (cancel-timer timer)
                    (message "rexel: cannot reach %s over ssh: %s" name
                             (mapconcat #'cm/rexel--ssh-why forwards "; ")))))))))

(add-hook 'emacs-startup-hook
          (lambda ()
            (when cm/rexel-connect-at-startup
              (run-with-idle-timer
               2 nil
               (lambda ()
                 (condition-case err
                     (cm/rexel-connect-hosts)
                   (error (message "rexel: connecting at startup: %s"
                                   (error-message-string err)))))))))

(defun cm/rexel--ssh-normalize (fn address)
  "Around `rexel--normalize-endpoint': an ssh:// ADDRESS is its local socket."
  (or (and (stringp address) (cm/rexel--ssh-socket address))
      (funcall fn address)))

(defun cm/rexel--ssh-hosts-json (fn &rest args)
  "Around `rexel--rex-json': `rex hosts list' entries in the shape rexel reads.
Rex (0.1.0-snapshot.2714) nests each host's label and endpoints under
`host'; rexel reads them from the entry itself, so it found no host at
all.  Entries of the flat shape pass unchanged."
  (let ((result (apply fn args)))
    (if (equal args '("hosts" "list" "--json"))
        (cons (cons 'hosts (mapcar (lambda (entry) (or (alist-get 'host entry) entry))
                                   (alist-get 'hosts result)))
              result)
      result)))

(with-eval-after-load 'rexel
  (advice-add 'rexel--rex-json :around #'cm/rexel--ssh-hosts-json)
  (advice-add 'rexel--normalize-endpoint :around #'cm/rexel--ssh-normalize)
  (advice-add 'rexel--connect :before #'cm/rexel--ssh-connect)
  (advice-add 'rexel--ws-open :around #'cm/rexel--ssh-ws-open))

;; Pickers with previews: C-c C-r r lists every block, grouped by session,
;; plus the server's other sessions; C-c C-r t rebuilds the windows from a
;; tab's layout.  The mode adds the blocks to `consult-buffer' (narrow key x)
;; and Embark actions on them.  Same clone as rexel, its own folder.
(use-package consult-rexel
  :straight (:host github :repo "dakra/rexel" :local-repo "rexel"
             :files ("extensions/consult-rexel/*.el"))
  :after rexel
  :bind (:map rexel-prefix-map
         ("r" . consult-rexel)
         ("t" . consult-rexel-tab))
  :config
  (consult-rexel-mode))

;; Pushing text to a coding agent's Rex block: the rexel counterpart of
;; `cm/ai-agent-push' (cm-herdr.el).  The text goes in as a bracketed paste,
;; so a multi-line region stays one prompt, and a RET submits it.  From a
;; review's overview the default text asks the agent to answer the review.
(defun cm/rexel-agent-buffer ()
  "The rexel block buffer of the coding agent to push to.
The only attached block, else one picked by name."
  ;; TODO(Jim): find the agent's block without asking.
  (require 'rexel)                      ; `rexel-block-buffers' isn't autoloaded
  (let ((buffers (or (rexel-block-buffers)
                     (user-error "No Rex block is attached: C-x p t or M-x rexel-attach"))))
    (if (cdr buffers)
        (get-buffer (completing-read "Agent's block: "
                                     (mapcar #'buffer-name buffers) nil t))
      (car buffers))))

(defun cm/rexel-push--default ()
  "Default text for `cm/rexel-push': a request to answer the review here, if any."
  (when (and (derived-mode-p 'diff-review-mode) buffer-file-name)
    (format "Work through the open threads of the review %s, as ~/.config/emacs/docs/agent-guide/code-review.md describes."
            (abbreviate-file-name buffer-file-name))))

(defun cm/rexel-push (text)
  "Type TEXT into the coding agent's Rex block and press RET.
Interactively, TEXT is the active region, else read from the minibuffer;
in a review's overview the default asks the agent to answer the review."
  (interactive
   (list (if (use-region-p)
             (buffer-substring-no-properties (region-beginning) (region-end))
           (let ((default (cm/rexel-push--default)))
             (read-string (if default "Push to agent (RET for the review): " "Push to agent: ")
                          nil nil default)))))
  (let ((buffer (cm/rexel-agent-buffer)))
    (with-current-buffer buffer
      (ghostel-paste-string text)
      (ghostel-send-string "\r"))
    (message "Pushed to %s" (buffer-name buffer))))

(with-eval-after-load 'rexel
  (keymap-set rexel-prefix-map "p" #'cm/rexel-push)
  ;; C-c C-r y: paste the clipboard's image into a block.  Emacs reads the
  ;; clipboard itself (shells under the Rex server have no WAYLAND_DISPLAY,
  ;; so Claude Code's own C-v finds nothing there); ghostel saves it to
  ;; /tmp and rexel types its path, after uploading it to a remote block's
  ;; machine.  Claude Code makes a pasted image path an [Image #N].
  (keymap-set rexel-prefix-map "y" #'yank-media))

;;;; diff-hl — highlight uncommitted changes in the fringe.
(use-package diff-hl
  :custom
  (diff-hl-side 'left)
  :hook
  ((magit-pre-refresh  . diff-hl-magit-pre-refresh)
   (magit-post-refresh . diff-hl-magit-post-refresh)
   (dired-mode         . diff-hl-dired-mode))
  :init
  (global-diff-hl-mode)
  :config
  (diff-hl-flydiff-mode 1))

;;;; diff-review — review a diff in the real files, the way a PR page does.
;; Picking a changed file opens the file itself in its major mode, so eglot,
;; xref and every editing command work; removed lines are drawn inline,
;; added lines tinted, and C-c r z folds the unchanged ones.  Viewed marks
;; clear when a file changes, and comment threads carry a verdict.  A review
;; is a JSON file under the common git directory (review/...), which git
;; never commits, and which an agent reads and answers with jq: see
;; docs/agent-guide/code-review.md.  `d v' in magit's diff menu reviews the
;; selected commits; M-x diff-review-branch a branch another worktree has.
(defun cm/diff-review--git (root &rest args)
  "Run git with ARGS in ROOT and return its output lines, or nil if it fails."
  (ignore-errors (apply #'process-lines "git" "-C" root args)))

(defun cm/diff-review--read-base (root default)
  "Read a revision of the repository at ROOT for a review to compare against.
Offers the branches, remote branches, tags and the last 30 commits; any
revision git understands can be typed as well, such as HEAD~3.  DEFAULT
comes first and is taken on an empty answer."
  (let* ((refs (cm/diff-review--git root "for-each-ref" "--format=%(refname:short)"
                                    "--exclude=refs/remotes/*/HEAD"
                                    "refs/heads" "refs/remotes" "refs/tags"))
         (commits (cm/diff-review--git root "log" "-n" "30" "--format=%h %s"))
         (answer (completing-read (format-prompt "Review against" default)
                                  (delete-dups (append (and default (list default))
                                                       refs commits))
                                  nil nil nil nil default))
         ;; A commit picked from the list reads "<hash> <subject>".
         (rev (if (member answer commits) (car (split-string answer " ")) answer)))
    (unless (cm/diff-review--git root "rev-parse" "--verify" "--quiet"
                                 (concat rev "^{commit}"))
      (user-error "Not a commit in %s: %s" (abbreviate-file-name root) rev))
    rev))

(defun cm/diff-review--file-base (file)
  "The base recorded in the review FILE, or nil."
  (with-temp-buffer
    (insert-file-contents file)
    (gethash "base" (json-parse-buffer))))

(defun cm/diff-review--set-base (file base)
  "Record BASE in the review FILE and rescan any open review of it.
The JSON is parsed and written back losslessly (null and false stay
themselves, keys unknown here stay), through a temporary file and a rename,
so an open review never reads half a file."
  (let ((data (with-temp-buffer
                (insert-file-contents file)
                (json-parse-buffer)))
        (tmp (concat file ".new")))
    (puthash "base" base data)
    (with-temp-file tmp
      (insert (json-serialize data))
      (json-pretty-print-buffer)
      (insert "\n"))
    (rename-file tmp file t)
    (when-let* ((buffer (find-buffer-visiting file)))
      (with-current-buffer buffer
        (revert-buffer t t)))))

(defun cm/diff-review--common-dir (root)
  "The common git directory of the repository at ROOT, absolute."
  (expand-file-name (car (cm/diff-review--git root "rev-parse" "--git-common-dir"))
                    root))

(defun cm/diff-review--worktrees (root)
  "The worktrees of the repository at ROOT, as (PATH . BRANCH) pairs.
BRANCH is nil for a detached HEAD.  Bare entries, prunable ones (their
folder is gone) and diff-review's own read-only throwaways under
review/worktrees/ are left out."
  (let ((throwaways (expand-file-name "review/worktrees/"
                                      (cm/diff-review--common-dir root)))
        entries path branch skip)
    (cl-flet ((flush ()
                (when (and path (not skip) (not (file-in-directory-p path throwaways)))
                  (push (cons path branch) entries))
                (setq path nil branch nil skip nil)))
      (dolist (line (cm/diff-review--git root "worktree" "list" "--porcelain"))
        (cond ((string-prefix-p "worktree " line)
               (flush)
               (setq path (substring line (length "worktree "))))
              ((string-prefix-p "branch refs/heads/" line)
               (setq branch (substring line (length "branch refs/heads/"))))
              ((or (equal line "bare") (string-prefix-p "prunable" line))
               (setq skip t))))
      (flush))
    (nreverse entries)))

(defun cm/diff-review--read-worktree (root)
  "Read one of the worktrees of the repository at ROOT and return its path.
The worktree at ROOT is the default; with only one, it is returned at once."
  (let* ((choices (mapcar (lambda (w)
                            (cons (format "%s  [%s]" (abbreviate-file-name (car w))
                                          (or (cdr w) "detached"))
                                  (car w)))
                          (cm/diff-review--worktrees root)))
         (here (car (seq-find (lambda (c) (file-equal-p (cdr c) root)) choices))))
    (if (cdr choices)
        (cdr (assoc (completing-read (format-prompt "Review worktree" here)
                                     choices nil t nil nil here)
                    choices))
      (message "%s has one worktree" (abbreviate-file-name root))
      root)))

(defun cm/diff-review-worktree (&optional arg)
  "Review this repository's worktree against origin's default branch.
The base is the remote-tracking branch itself (origin/master, say), so the
review covers everything not yet pushed: unpushed commits and uncommitted
changes alike.  diff-review's own default strips the origin/ and compares
against the local branch, which in a repo committed to directly hides
every unpushed commit.  Without an origin/HEAD, diff-review picks the base.
Untracked files are in the review too: see `cm/diff-review--with-untracked'.

With one prefix argument (C-u C-c r), read the base instead, offering the
branches, tags and recent commits; any revision git understands can be
typed.  A new review starts with it; an existing one has its recorded base
replaced and rescans.  Viewed marks of files whose content is unchanged
survive, and so do the threads.  In a review's overview or sidebar, C-u
C-c r changes the base of that review, branch and commit reviews included.

With two (C-u C-u C-c r), first read which of the repository's worktrees
to review, then the base.

The file is review/worktree/NAME.json under the common git directory, NAME
being the worktree's folder, so each worktree keeps its own review and
reopening it brings back its viewed marks and threads."
  (interactive "P")
  (when (derived-mode-p 'diff-review-raw-mode)
    (user-error "This is the review's JSON: edit \"base\" here, or C-c C-c back to the review first"))
  (let* ((choose-base arg)
         (choose-worktree (equal arg '(16)))
         (current (and (fboundp 'diff-review--review-buffer) (diff-review--review-buffer)))
         ;; A review's buffers sit under .git, where git finds no working
         ;; tree, so in one take the root the review itself uses.
         (here (or (and current (buffer-local-value 'diff-review--root current))
                   (car (cm/diff-review--git default-directory "rev-parse" "--show-toplevel"))
                   (user-error "Not in a git repository")))
         (root (if choose-worktree (cm/diff-review--read-worktree here) here))
         ;; The review whose base C-u replaces: the one at point, unless a
         ;; worktree was picked.
         (review (and choose-base (not choose-worktree) current))
         (file (if review
                   (buffer-file-name review)
                 (expand-file-name
                  (concat "review/worktree/" (file-name-nondirectory
                                              (directory-file-name root))
                          ".json")
                  (cm/diff-review--common-dir root))))
         (exists (file-exists-p file))
         (origin (car (cm/diff-review--git root "symbolic-ref" "--short"
                                           "refs/remotes/origin/HEAD")))
         (base (if choose-base
                   (cm/diff-review--read-base
                    root (or (and exists (cm/diff-review--file-base file)) origin))
                 origin)))
    (when (and choose-base exists)
      (cm/diff-review--set-base file base))
    ;; An existing file keeps the base it records: `diff-review-find-file'
    ;; only uses BASE when it creates the file.
    (diff-review-find-file file root base)))

(defvar cm/diff-review-show-untracked t
  "Non-nil: worktree reviews include untracked files .gitignore doesn't exclude.
See `cm/diff-review--with-untracked'.")

(defun cm/diff-review--git-paths (root paths &rest args)
  "Run git ARGS in ROOT, with PATHS (NUL-separated) as pathspecs on stdin.
Signal an error carrying git's message when git fails."
  (with-temp-buffer
    (insert paths)
    (unless (zerop (apply #'call-process-region (point-min) (point-max) "git" t t nil
                          "-C" root (append args '("--pathspec-from-file=-"
                                                   "--pathspec-file-nul"))))
      (error "git %s: %s" (car args) (string-trim (buffer-string))))))

(defun cm/diff-review--with-untracked (fn &rest args)
  "Call FN with ARGS while the review's untracked files are intent-to-add.
:around advice on `diff-review--scan' and `diff-review--parse-hunks', the
two places diff-review runs `git diff' against the working tree.  That
leaves untracked files out, so a file an agent just created would be
missing from the review and open without its added-lines tint.

`git add -N' records the paths and stages none of their content; `git
reset' takes the marks off again as soon as FN returns, because `git
stash' (magit's too) refuses to run while one is present.  So the index
ends as it was.  Worktree reviews only: a branch or commit review shows
committed files.  Runs in the review buffer, after the review file is read."
  (let* ((root diff-review--root)       ; buffer-local: read before the temp buffer
         (untracked
          (and cm/diff-review-show-untracked
               (null diff-review--head) ; a worktree review
               root
               (with-temp-buffer
                 (and (zerop (call-process "git" nil t nil "-C" root
                                           "ls-files" "-z" "--others" "--exclude-standard"))
                      (> (buffer-size) 0)
                      (buffer-string))))))
    (if (not (and untracked
                  (condition-case err
                      (progn (cm/diff-review--git-paths root untracked "add" "--intent-to-add")
                             t)
                    (error (message "diff-review: untracked files left out: %s"
                                    (error-message-string err))
                           nil))))
        (apply fn args)
      (unwind-protect
          (apply fn args)
        (condition-case err
            (cm/diff-review--git-paths root untracked "reset" "--quiet")
          (error (display-warning
                  'diff-review
                  (format "Untracked files in %s are still marked intent-to-add, \
so git stash will refuse to run; clear them with git reset: %s"
                          (abbreviate-file-name root) (error-message-string err)))))))))

(use-package diff-review
  :straight (:host github :repo "xiaoxinghu/diff-review")
  :bind ("C-c r" . cm/diff-review-worktree)
  :custom
  ;; The prefix of the in-file commands (upstream: C-c _).  Inside a review
  ;; file it shadows the global C-c r, which only starts a review anyway.
  (diff-review-command-prefix "C-c r")
  :hook
  ((diff-review-mode diff-review-sidebar-mode) . hl-line-mode)
  :init
  ;; The worktrees section in magit-status and `d v' (Review) in magit's diff
  ;; menu.  It loads no magit; waiting for magit keeps diff-review out of
  ;; startup too.
  (with-eval-after-load 'magit
    (diff-review-magit-mode))
  :config
  ;; Internal functions, so re-check after a diff-review update that both
  ;; still exist and are still the only `git diff' against the working tree.
  (advice-add 'diff-review--scan :around #'cm/diff-review--with-untracked)
  (advice-add 'diff-review--parse-hunks :around #'cm/diff-review--with-untracked))

;;;; all-the-icons.
(use-package all-the-icons
  :if (display-graphic-p))

;;;; all-the-icons-dired.
(use-package all-the-icons-dired
  :after all-the-icons
  :hook (dired-mode . all-the-icons-dired-mode))

;;;; ws-butler — unobtrusive whitespace trimming.
(use-package ws-butler
  :hook (prog-mode . ws-butler-mode))

;;;; editorconfig — respect .editorconfig project settings.
(use-package editorconfig
  :init
  (editorconfig-mode 1))

;;;; wgrep — editable grep buffers (useful with Embark-Consult exports).
(use-package wgrep)

;;;; hl-todo — highlight important note tags.
(use-package hl-todo
  :custom
  (hl-todo-keyword-faces
   '(("TODO"    . "#ffb86c")
     ("FIXME"   . "#ff5555")
     ("BUG"     . "#ff5555")
     ("NOTE"    . "#8be9fd")
     ("NB"      . "#8be9fd")
     ("XXX"     . "#ff79c6")
     ("FEATURE" . "#50fa7b")))
  :hook
  ((prog-mode     . hl-todo-mode)
   (text-mode     . hl-todo-mode)
   (markdown-mode . hl-todo-mode)
   (org-mode      . hl-todo-mode))
  :config
  ;; Restrict prog-mode highlighting to comments only (exclude strings).
  (advice-add 'hl-todo--inside-comment-or-string-p
              :override
              (lambda () (nth 4 (syntax-ppss)))))

;;;; Doom modeline.
(use-package doom-modeline
  :init
  (doom-modeline-mode))

;;;; nav-flash — briefly highlight the cursor line after large motions.
(use-package nav-flash
  :hook
  ((imenu-after-jump . nav-flash-show)
   (better-jumper-post-jump . nav-flash-show)
   (xref-after-return . nav-flash-show)
   (xref-after-jump . nav-flash-show))
  :config
  (advice-add 'recenter :after (lambda (&rest _) (nav-flash-show))))

;;;; Tree-sitter — built-in grammar management + mode remapping (Emacs 31).
;; Emacs 31 folds treesit-auto's whole job into core, so the dependency — and the
;; `cm/sanitize-auto-mode-alist' workaround it needed — is retired:
;;   - `treesit-enabled-modes' = t remaps every base mode to its `-ts-mode'
;;     variant through the built-in `treesit-major-mode-remap-alist', i.e. the
;;     PROPER `major-mode-remap-alist' mechanism — not treesit-auto's
;;     `auto-mode-alist' injection.  That injection is what produced the invalid
;;     entries `cm/sanitize-auto-mode-alist' used to scrub; with treesit-auto
;;     gone, the scrub is gone too.  Two contracts matter: it MUST be set with
;;     `setopt' (the defcustom's `:set' is what populates the remap alist — a
;;     bare `setq' is inert), and `treesit' must be loaded first so its remap
;;     table exists (hence the `require').  Built-in ts-modes additionally
;;     self-register graceful `*-ts-mode-maybe' auto-mode entries that fall back
;;     to the base mode when a grammar is absent, so file→mode resolution needs
;;     no help from us.
;;   - `treesit-auto-install-grammar' = `always' fetches a missing grammar on
;;     first visit (matching treesit-auto's old silent install; the built-in
;;     knob takes symbols, not t/nil — use `ask' to be prompted, `never' to
;;     never fetch).
;;   - Built-in ts-modes self-register their grammar SOURCES in 31 (~22 langs:
;;     go/gomod/gowork, rust, ruby, python, c/c++, java, json, css, html, cmake,
;;     dockerfile, ts/tsx, yaml, toml, lua, javascript, …) and third-party
;;     ts-modes register their own (scala-ts-mode, templ-ts-mode).  The
;;     supplement below only adds the sources no loaded mode registers eagerly,
;;     so a fresh machine — or an `rm tree-sitter/*.so' rebuild via
;;     `M-x treesit-install-language-grammar' — can still fetch everything we use.
(require 'treesit)
(setopt treesit-enabled-modes t)          ; remap every base mode → *-ts-mode
(setopt treesit-auto-install-grammar 'always) ; silently fetch a missing grammar on visit
(dolist (src '((bash  "https://github.com/tree-sitter/tree-sitter-bash")
               (scala "https://github.com/tree-sitter/tree-sitter-scala")
               (templ "https://github.com/vrischmann/tree-sitter-templ")))
  (add-to-list 'treesit-language-source-alist src))

;;;; yasnippet — snippet expansion for your own snippets (yasnippet-snippets).
;;;; (eglot no longer routes LSP completions through it -- see the eglot block's
;;;; `eglot--snippet-expansion-fn' override.)
;;;;
;;;; Free TAB inside a live snippet field.  yasnippet installs `yas-keymap' as
;;;; the field's OVERLAY keymap (top of the precedence stack, above the
;;;; completion-preview map and `tab-always-indent'), binding TAB to
;;;; next-field -- so while any field is active TAB can never reach completion.
;;;; Unbind TAB there and move field navigation to C-<tab>/C-S-<tab>: now TAB
;;;; behaves inside a field exactly as outside (accept the preview ghost, else
;;;; `completion-at-point'/indent), so you can complete while filling a snippet.
(use-package yasnippet
  :hook (prog-mode . yas-minor-mode)
  :config
  (define-key yas-keymap (kbd "TAB")       nil)
  (define-key yas-keymap [tab]             nil)
  (define-key yas-keymap (kbd "C-<tab>")   #'yas-next-field-or-maybe-expand)
  (define-key yas-keymap (kbd "C-S-<tab>") #'yas-prev-field)
  (define-key yas-keymap [C-iso-lefttab]   #'yas-prev-field))

(use-package yasnippet-snippets
  :after yasnippet)

;;;; Cape — additional completion-at-point sources.
;;;; Future fold (once the built-in completion trial sticks): `dabbrev-capf'
;;;; is built in since Emacs 29 and can replace `cape-dabbrev'; `cape-file'
;;;; has no built-in equivalent yet, so cape stays for now.
(use-package cape
  :init
  (add-to-list 'completion-at-point-functions #'cape-file)
  (add-to-list 'completion-at-point-functions #'cape-dabbrev))

;;;; Eglot — built-in LSP client.
;;;; -----------------------------------------------------------------------
;;;; Xref Integration Policy
;;;; -----------------------------------------------------------------------
;; 1) In eglot-managed buffers, prefer LSP/xref only.  Exception: where the
;;    project root has a TAGS, cm-project-tags.el's cascade asks the server
;;    first and falls back to TAGS, then dumb-jump, when it finds nothing.
;; 2) In non-LSP prog buffers, allow xref-union + dumb-jump fallback.
;; 3) In sql-mode, keep custom SQL reference commands on `M-?' / `C-c ? s'.
;;    (Those commands are explicit and separate from xref backend plumbing.)

(defun cm/xref-union-disable-in-eglot-managed-buffer ()
  "Disable `xref-union-mode' when Eglot manages the current buffer."
  (when (bound-and-true-p xref-union-mode)
    (xref-union-mode -1)))

(defun cm/xref-union-excluded-backend-p (backend-fn)
  "Return non-nil when BACKEND-FN should be excluded from xref-union."
  (or (eq backend-fn #'etags--xref-backend)
      ;; In LSP-managed buffers, avoid dumb-jump/rg shadowing Eglot xref.
      (and (bound-and-true-p eglot--managed-mode)
           (eq backend-fn #'dumb-jump-xref-activate))))

(defvar cm/jails-program (expand-file-name "~/projects/jails/bin/jails")
  "The jails binary (Jai LSP), built from ~/projects/jails.
That build carries a local fix for `G :: #import,dir \"game\"; G.proc' lookups
and is the one VS Code's Jails extension runs too.  ~/.local/bin/jails is an
older build without it.")

(use-package eglot
  :straight nil
  :hook
  ((go-ts-mode
    c-ts-mode
    c++-ts-mode
    python-ts-mode
    bash-ts-mode
    yaml-ts-mode
    rust-ts-mode
    cmake-ts-mode
    js-ts-mode
    typescript-ts-mode
    tsx-ts-mode
    dockerfile-ts-mode
    lua-ts-mode
    html-ts-mode
    css-ts-mode
    java-ts-mode
    zig-mode
    odin-mode
    haskell-mode
    ruby-ts-mode
    templ-ts-mode) . eglot-ensure)
  :custom
  (eglot-extend-to-xref t)
  (eglot-autoshutdown t)
  (eglot-autoreconnect t)
  :bind (:map eglot-mode-map
              ("C-c e r" . eglot-rename)
              ("C-c e a" . eglot-code-actions)
              ("C-c e f" . eglot-format)
              ("C-c e i" . eglot-find-implementation)
              ("C-c e o" . eglot-code-action-organize-imports)
              ;; Callers and callees of the function at point, as a tree.
              ("C-c e c" . eglot-show-call-hierarchy))
  :config
  (add-hook 'eglot-managed-mode-hook
            #'cm/xref-union-disable-in-eglot-managed-buffer)
  ;; Do NOT expand LSP completions as yasnippet snippets.  eglot advertises
  ;; `snippetSupport' to servers whenever yasnippet is merely installed
  ;; (`eglot--snippet-expansion-fn' only checks `(fboundp 'yas-minor-mode)'),
  ;; so a function completion like `Printf' arrives as a snippet -- `Printf(…)'
  ;; with tabstops -- expanded via yasnippet.  The live snippet's overlay
  ;; keymap then owns TAB (field navigation), which blocks `completion-at-point'
  ;; inside the call and suppresses signature-help.  Overriding the indicator to
  ;; `ignore' drops the `snippetSupport' capability (servers return PLAIN
  ;; completions -- `Printf' inserts `Printf', you type `(' yourself and get
  ;; live signature-help) AND disables the expansion.  This hook is used ONLY by
  ;; eglot; ordinary yasnippet expansion (your own snippets) is untouched.
  (advice-add 'eglot--snippet-expansion-fn :override #'ignore)
  ;; Compose eldoc sources so eglot's hover AND signature-help both surface
  ;; (the default strategy shows only the first, so the call signature was lost
  ;; to hover).  eldoc-box then renders both.
  (setq eldoc-documentation-strategy #'eldoc-documentation-compose)
  (add-to-list 'eglot-server-programs '(odin-mode . ("ols")))
  (add-to-list 'eglot-server-programs '(zig-mode . ("zls")))
  (add-to-list 'eglot-server-programs '(templ-ts-mode . ("templ" "lsp")))
  (add-to-list 'eglot-server-programs '(glsl-mode . ("glslls" "--stdin")))
  (add-to-list 'eglot-server-programs '(fish-mode . ("fish-lsp" "start")))
  (add-to-list 'eglot-server-programs
               '((haskell-mode) . ("haskell-language-server-wrapper" "--lsp")))
  ;; Ruby / Rails -- Shopify ruby-lsp (install once: gem install ruby-lsp).
  ;; Eglot 30.2's built-in ruby entry already auto-detects ruby-lsp (with a
  ;; solargraph fallback), but it `completing-read'-prompts when BOTH are on
  ;; PATH; this explicit, prepended entry forces ruby-lsp deterministically.
  ;; ruby-lsp bootstraps a per-project "composed bundle" and auto-loads the
  ;; ruby-lsp-rails addon when that gem is in the app's Gemfile.  See docs/agent-guide/ruby.md.
  (add-to-list 'eglot-server-programs
               '((ruby-ts-mode ruby-mode) . ("ruby-lsp")))
  ;; Python -- basedpyright (install once: uv tool install basedpyright).
  ;; Eglot 1.24's built-in python entry is an `eglot-alternatives' list
  ;; (rass, pylsp, basedpyright, pyright, pyrefly, ty, ...) that prompts when
  ;; more than one is on PATH; this explicit entry forces basedpyright.  Each
  ;; project points it at its venv through `eglot-workspace-configuration'
  ;; (:python (:pythonPath ...)) in a .dir-locals.el.  See docs/agent-guide/python.md.
  (add-to-list 'eglot-server-programs
               '((python-ts-mode python-mode) . ("basedpyright-langserver" "--stdio")))
  ;; Jai -- jails (`cm/jails-program').  Started only by `cm/jai-maybe-eglot'
  ;; (Jai block), in projects with both a jails.json and a TAGS index: jails
  ;; misses whole classes of symbol, and cm-project-tags.el falls back to TAGS
  ;; whenever it does.  -jai_path spares jails finding the compiler through
  ;; whatever PATH Emacs was started with.  See docs/agent-guide/lsp-and-completion.md.
  (add-to-list 'eglot-server-programs
               `((jai-ts-mode) . (,cm/jails-program
                                  "-jai_path" ,(expand-file-name "~/jai/jai"))))
  ;; Harper — grammar/spell checking for writing modes.
  ;; Requires: sudo pacman -S harper (provides harper-ls)
  (add-to-list 'eglot-server-programs
               '((org-mode markdown-mode gfm-mode text-mode) . ("harper-ls" "--stdio"))))

;;;; Harper eglot hooks — enable grammar checking in writing modes.
(when (executable-find "harper-ls")
  (dolist (hook '(org-mode-hook markdown-mode-hook gfm-mode-hook))
    (add-hook hook #'eglot-ensure)))

;;;; dumb-jump — xref fallback for languages without stable LSP/tags.
(use-package dumb-jump
  :custom
  (dumb-jump-prefer-searcher 'rg)
  :config
  ;; Append so language-aware backends (e.g. Eglot) run first.
  (add-hook 'xref-backend-functions #'dumb-jump-xref-activate t))

;;;; xref-union — combine xref backends (Eglot + dumb-jump fallback).
(use-package xref-union
  :custom
  (xref-union-excluded-backends #'cm/xref-union-excluded-backend-p)
  :hook
  ((prog-mode . xref-union-mode)
   (sql-mode . xref-union-mode)))

;;;; eglot-booster — faster JSON parsing for LSP communication.
;; Requires: cargo install emacs-lsp-booster
(use-package eglot-booster
  :straight (:host github :repo "jdtsmith/eglot-booster")
  :after eglot
  :config
  (eglot-booster-mode))

;;;; consult-eglot — workspace symbol search.
(use-package consult-eglot
  :after (consult eglot)
  :bind (:map eglot-mode-map
              ("C-c e s" . consult-eglot-symbols)))

;;;; Multi-root project ("add folder to project") — see cm-project-roots.el.
;; Opt-in commands that span directories listed in a .project-roots file at the
;; primary project root.  LSP-first for jump/refs; rg-based for search/find-file.
(when (load (locate-user-emacs-file "cm-project-roots") t)
  (global-set-key (kbd "C-c w") cm/project-roots-prefix-map))

;;;; Project TAGS — auto-load a build-generated root TAGS index — see cm-project-tags.el.
;; If a project root holds a TAGS file (e.g. emitted by a Jai build's metaprogram),
;; load it buffer-locally for code buffers and prefer it for navigation: LSP wins
;; where a server manages the buffer, else the precise etags index, else dumb-jump.
;; `tags-revert-without-query' makes the in-memory table silently re-read after the
;; build regenerates TAGS — no file-watcher, the next lookup picks up the fresh one.
(setq tags-revert-without-query t)
(when (load (locate-user-emacs-file "cm-project-tags") t)
  (add-hook 'find-file-hook #'cm/project-tags-maybe-activate))

;;;; Project sessions — per-project workspace persistence — see cm-project-sessions.el.
;; Sessions-as-projects on easysession: C-x p p saves the current project's
;; session, tears down, and restores (or creates) the target's — files, window
;; layout, per-file point, and unsaved scratch buffers.  Two scratch tiers:
;; per-project (*scratch:PROJ:N*, instant via C-c N) ride each session; a global
;; stash (*stash:NAME* via C-u C-c N, and the lone *scratch*) is always present.
;; Capital N deliberately: lowercase C-c n collides with which-key's
;; minibuffer paging, which makes command paging unusable.
;; See docs/plans/2026-06-28-project-sessions-design.md.
(use-package easysession
  :init
  (setq easysession-directory (locate-user-emacs-file "sessions/"))
  :config
  (when (load (locate-user-emacs-file "cm-project-sessions") t)
    (cm/project-sessions-setup)
    (global-set-key (kbd "C-c N") #'cm/scratch-new)))

;;;; eldoc-box — floating documentation at point.
(use-package eldoc-box
  :after eglot
  :bind (:map eglot-mode-map
              ("C-c e h" . eldoc-box-help-at-point)))

;;;; Flymake keybindings (built-in, used by eglot for diagnostics).
(use-package flymake
  :straight nil
  :bind (:map flymake-mode-map
              ("C-c ! n" . flymake-goto-next-error)
              ("C-c ! p" . flymake-goto-prev-error)
              ("C-c ! l" . consult-flymake)
              ("C-c ! L" . flymake-show-project-diagnostics)))

;;;; Dape — Debug Adapter Protocol client.
(use-package dape
  :bind
  (("C-c d d" . dape)
   ("C-c d t" . cm/dape-go-debug-test-at-point)
   ("C-c d m" . cm/dape-go-debug-main)
   ("C-c d p" . cm/dape-go-debug-package-tests)))

;;;; Go Dape wrappers.
(defun cm/go-test-name-at-point ()
  "Return enclosing Go test name like `TestFoo', or nil."
  (save-excursion
    (end-of-line)
    (when (re-search-backward
           "^func[[:space:]]+\\(Test[[:alnum:]_]+\\)[[:space:]]*("
           nil t)
      (match-string-no-properties 1))))

(defun cm/go-test-func-line ()
  "Return the line number of the enclosing Go test function signature, or nil."
  (save-excursion
    (end-of-line)
    (when (re-search-backward
           "^func[[:space:]]+Test[[:alnum:]_]+[[:space:]]*("
           nil t)
      (line-number-at-pos (point)))))

(defun cm/dape-go-debug-test-at-point ()
  "Debug Go test at point using Delve via Dape.
Automatically places a breakpoint on the test function's first line
if one isn't already set there."
  (interactive)
  (require 'dape)
  (let ((test (cm/go-test-name-at-point)))
    (unless test
      (user-error "No Go test function found at point"))
    ;; Ensure a breakpoint exists on the test function's opening line.
    (when-let* ((func-line (cm/go-test-func-line)))
      (save-excursion
        (goto-char (point-min))
        (forward-line (1- func-line))
        ;; Move to the line after the signature (first line of body).
        (forward-line 1)
        (unless (dape--breakpoints-at-point)
          (dape-breakpoint-toggle))))
    (let ((pkg-dir (file-name-directory (buffer-file-name))))
      (dape `(modes (go-mode go-ts-mode)
               command "dlv"
               command-args ("dap" "--listen" "127.0.0.1::autoport")
               command-cwd ,pkg-dir
               command-insert-stderr t
               port :autoport
               :request "launch"
               :type "go"
               :mode "test"
               :cwd ,pkg-dir
               :program "."
               :args ["-test.run" ,(format "^%s$" test)])))))

(defun cm/dape-go-debug-main ()
  "Debug Go main/package with optional build tags and CLI args using Dape."
  (interactive)
  (let* ((tags (string-trim (read-string "Build tags (empty for none): ")))
         (args-input (string-trim (read-string "Program args: ")))
         (program-args (if (string-empty-p args-input)
                           []
                         (vconcat (split-string-and-unquote args-input))))
         (build-flags (if (string-empty-p tags)
                          ""
                        (concat "-tags=" tags))))
    (let ((pkg-dir (file-name-directory (buffer-file-name))))
      (dape `(modes (go-mode go-ts-mode)
               command "dlv"
               command-args ("dap" "--listen" "127.0.0.1::autoport")
               command-cwd ,pkg-dir
               command-insert-stderr t
               port :autoport
               :request "launch"
               :type "go"
               :mode "debug"
               :cwd ,pkg-dir
               :program "."
               :args ,program-args
               :buildFlags ,build-flags)))))

(defun cm/dape-go-debug-package-tests ()
  "Debug Go package tests, with optional build tags and -test.run pattern."
  (interactive)
  (let* ((tags (string-trim (read-string "Build tags (empty for none): ")))
         (test-run (string-trim (read-string "Test run regex (empty for all): ")))
         (build-flags (if (string-empty-p tags)
                          ""
                        (concat "-tags=" tags)))
         (args (if (string-empty-p test-run)
                   []
                 `["-test.run" ,test-run])))
    (let ((pkg-dir (file-name-directory (buffer-file-name))))
      (dape `(modes (go-mode go-ts-mode)
               command "dlv"
               command-args ("dap" "--listen" "127.0.0.1::autoport")
               command-cwd ,pkg-dir
               command-insert-stderr t
               port :autoport
               :request "launch"
               :type "go"
               :mode "test"
               :cwd ,pkg-dir
               :program "."
               :args ,args
               :buildFlags ,build-flags)))))

;;; -----------------------------------------------------------------------
;;; Language configurations
;;; -----------------------------------------------------------------------

;;;; Go.
;; go-ts-mode and go-mod-ts-mode are built-in; gopls is eglot's default.
(setq go-ts-indent-offset 4)

(defun cm/eglot-organize-imports ()
  "Run gopls organize-imports code action via eglot, if available."
  (when (eglot-managed-p)
    (condition-case nil
        (eglot-code-action-organize-imports (point-min) (point-max))
      (t nil))))

(add-hook 'go-ts-mode-hook
          (lambda ()
            (setq-local tab-width 4)
            (setq-local indent-tabs-mode t)
            (add-hook 'before-save-hook #'cm/eglot-organize-imports nil t)
            (add-hook 'before-save-hook #'eglot-format nil t)))

(use-package gotest
  :after go-ts-mode
  :bind (:map go-ts-mode-map
              ("C-c t t" . go-test-current-test)
              ("C-c t f" . go-test-current-file)
              ("C-c t p" . go-test-current-project)))

;;;; go-templ.
(use-package templ-ts-mode
  :straight (:host github :repo "danderson/templ-ts-mode")
  :preface
  ;; Emacs 31 deleted two internal go-ts-mode capability-probe predicates
  ;; (replaced by the public, per-query `treesit-query-with-optional' — see
  ;; go-ts-mode.el's "constant" and "definition" font-lock rules).
  ;; templ-ts-mode.el copies go-ts-mode's Emacs-30-era font-lock rules
  ;; verbatim (its own comment: upstream go-ts-mode only exposes *compiled*
  ;; settings, not the source) and calls both now-void functions directly at
  ;; LOAD time, inside top-level `defvar's — so `use-package templ-ts-mode'
  ;; errored at Emacs startup, first on
  ;; "go-ts-mode--iota-query-supported-p", and (once that was shimmed) on
  ;; "go-ts-mode--method-elem-supported-p" — `use-package''s :catch caught
  ;; each and moved on rather than aborting init.el, which is why the first
  ;; fix alone didn't visibly change anything until this second one landed
  ;; too.  Upstream (github:danderson/templ-ts-mode) is unmaintained (no
  ;; commits since 2025-02-23), so shim both predicates locally with the
  ;; same capability probe the new mechanism performs — does the grammar
  ;; accept the query in question — via the long-stable public
  ;; `treesit-query-compile'.  Probed against `templ' (not `go'): that's the
  ;; actual :language these two font-lock rules run under.
  (unless (fboundp 'go-ts-mode--iota-query-supported-p)
    (defun go-ts-mode--iota-query-supported-p ()
      (ignore-errors
        (treesit-query-compile 'templ '((iota) @font-lock-constant-face) t))))
  (unless (fboundp 'go-ts-mode--method-elem-supported-p)
    (defun go-ts-mode--method-elem-supported-p ()
      (ignore-errors
        (treesit-query-compile
         'templ '((method_elem name: (field_identifier) @font-lock-function-name-face))
         t))))
  ;; Emacs 31 also turned two js.el internals from precomputed *variables*
  ;; into on-demand *functions* of the same name (`js--treesit-indent-rules',
  ;; `js--treesit-font-lock-settings' — both now `(defun ... () ...)').
  ;; templ-ts-mode.el references both as bare variables to borrow JS's rules
  ;; for <script> blocks: `(car js--treesit-indent-rules)' at load time (the
  ;; second startup error, after the two predicates above), and
  ;; `js-compiled js--treesit-font-lock-settings' inside `templ-ts--setup'
  ;; (only hits when a .templ file is actually opened — not yet seen, but
  ;; would be the third).  Function and variable cells are independent in
  ;; Elisp, so re-establishing a variable binding alongside the existing
  ;; function doesn't shadow anything js-ts-mode itself does by calling
  ;; these — `require' first since these have no autoload cookie of their
  ;; own to pull js.el in on demand.
  (require 'js)
  (unless (boundp 'js--treesit-indent-rules)
    (defvar js--treesit-indent-rules (js--treesit-indent-rules)))
  (unless (boundp 'js--treesit-font-lock-settings)
    (defvar js--treesit-font-lock-settings (js--treesit-font-lock-settings)))
  :config
  ;; Emacs 31 added a "primary parser" concept for multi-language buffers:
  ;; `treesit-major-mode-setup' now guesses one (`treesit--guess-primary-parser')
  ;; whenever the mode hasn't already set `treesit-primary-parser' itself —
  ;; and that guess assumes the FIRST entry in `treesit-range-settings' is a
  ;; query it can call `treesit-query-language' on.  templ-ts-mode's sole
  ;; range rule (`templ-ts--range-rules') is function-based (an explicitly
  ;; documented, still-supported `treesit-range-rules' form — see its own
  ;; docstring), so the guess crashes instead: "Wrong type argument:
  ;; treesit-compiled-query-p, templ-ts--treesit-update-ranges" the moment a
  ;; `.templ' file is opened.  `treesit-major-mode-setup''s own docstring
  ;; says exactly what to do here — "multi-lang major mode's author
  ;; should've ... set the primary parser themselves" — so pre-empt the
  ;; guess with `:before' advice on `templ-ts--setup', which is called right
  ;; before `treesit-major-mode-setup' and already creates this exact
  ;; parser two lines later (`treesit-parser-create' is idempotent per
  ;; buffer+language, so calling it a line earlier here is harmless).
  (advice-add 'templ-ts--setup :before
              (lambda ()
                (setq-local treesit-primary-parser (treesit-parser-create 'templ)))))

;;;; GLSL.
(use-package glsl-mode)

;;;; Slang (shader language) — purpose-built major mode + optional slangd LSP.
;; Highlight/indent/imenu work with no LSP; `slang-lsp' attaches `slangd' only
;; when it is found on PATH, so this is safe to load before slangd is installed
;; (install shader-slang-bin or drop slangd in ~/.local/bin to light it up).
(use-package slang-mode
  :straight (:host github :repo "K1ngst0m/slang-mode")
  :mode (("\\.slang\\'" . slang-mode)
         ("\\.slangh\\'" . slang-mode))
  :config
  (require 'slang-lsp)
  (slang-lsp-initialize)
  ;; `slang-lsp-initialize' reaches into eglot GLOBALLY: it adds `flymake' to
  ;; `eglot-stay-out-of' (which would suppress eglot's flymake diagnostics in
  ;; EVERY language), plus sets `eglot-autoshutdown' t and
  ;; `eglot-events-buffer-size' 0.  Undo the harmful flymake one so eglot
  ;; diagnostics keep working everywhere, Slang included.
  (with-eval-after-load 'eglot
    (setq eglot-stay-out-of (delq 'flymake eglot-stay-out-of))))

;;;; SQL.
;; SQL buffers should always indent with spaces, never literal tabs.
(setq sql-product 'postgres)

(defun cm/sql--sqli-buffer-or-error ()
  "Return active SQLi buffer or raise a user error."
  (or (sql-find-sqli-buffer)
      (user-error "No SQL interactive buffer found")))

(defun cm/sql--object-bounds ()
  "Return bounds of SQL identifier/object at point."
  (save-excursion
    (let ((origin (point)))
      (goto-char origin)
      (skip-chars-backward "[:alnum:]_$.")
      (let ((beg (point)))
        (goto-char origin)
        (skip-chars-forward "[:alnum:]_$.")
        (cons beg (point))))))

(defun cm/sql-refresh-completions (&optional schema)
  "Refresh SQL object/column completion cache for optional SCHEMA."
  (interactive)
  (let ((sqlbuf (cm/sql--sqli-buffer-or-error)))
    (with-current-buffer sqlbuf
      (setq-local sql-completion-object nil)
      (setq-local sql-completion-column nil)
      (sql-build-completions schema)
      (message "SQL completions refreshed (%d objects)"
               (length sql-completion-object)))))

;;;; SQL xref helpers.
(defconst cm/sql-xref-rg-globs
  '("*.go" "*.py" "*.ts" "*.tsx" "*.js" "*.jsx" "*.java" "*.scala"
    "*.sql" "*.psql" "*.yaml" "*.yml" "*.json" "*.toml")
  "File globs to search for SQL object references in project files.")

(defconst cm/sql-xref-sql-only-globs
  '("*.sql" "*.psql")
  "File globs to search only SQL files for references.")

(defcustom cm/sql-xref-strict-identifiers nil
  "When non-nil, use stricter token-like matching for plain identifiers."
  :type 'boolean
  :group 'sql)

(defun cm/sql--project-root ()
  "Return best-effort project root for SQL reference searches."
  (expand-file-name
   (or
    (when-let* ((project (project-current nil)))
      (project-root project))
    (let ((dir (file-truename default-directory)))
      (or (locate-dominating-file dir ".git")
          (locate-dominating-file dir "go.mod")
          (locate-dominating-file dir "pyproject.toml")
          (locate-dominating-file dir "package.json")
          (locate-dominating-file dir ".projectile")))
    default-directory)))

(defun cm/sql--identifier-at-point ()
  "Return SQL object-like identifier near point, without text properties."
  (let* ((bounds (cm/sql--object-bounds))
         (beg (car bounds))
         (end (cdr bounds))
         (ident (buffer-substring-no-properties beg end)))
    (unless (string-empty-p ident)
      ident)))

(defun cm/sql--normalize-identifier (identifier)
  "Normalize IDENTIFIER from xref to a usable string, or nil."
  (let ((id (cond
             ((stringp identifier) identifier)
             ((symbolp identifier) (symbol-name identifier))
             (t nil))))
    (when id
      (let ((trimmed (string-trim id)))
        (unless (string-empty-p trimmed)
          trimmed)))))

(defun cm/sql--identifier-search-variants (identifier)
  "Return likely search variants for SQL IDENTIFIER in non-SQL code."
  (let* ((raw (cm/sql--normalize-identifier identifier))
         (dequoted (replace-regexp-in-string "\"" "" raw))
         (parts (split-string dequoted "\\." t))
         (leaf (car (last parts)))
         (variants (list raw dequoted)))
    ;; In code, SQL objects are often referenced without schema qualification.
    (when (and leaf (not (string= leaf dequoted)))
      (push leaf variants))
    (delete-dups (seq-filter (lambda (s) (and s (not (string-empty-p s)))) variants))))

(defun cm/sql--reference-files (root &optional globs)
  "Return candidate files under ROOT for SQL reference searching.
Optional GLOBS overrides `cm/sql-xref-rg-globs'."
  (let* ((search-root (expand-file-name root))
         (file-globs (or globs cm/sql-xref-rg-globs))
         (files
         (if (executable-find "rg")
             (let ((args (append '("--files")
                                 (mapcar (lambda (glob) (concat "--glob=" glob))
                                         file-globs)
                                 (list search-root))))
               (ignore-errors (apply #'process-lines "rg" args)))
           (directory-files-recursively search-root ".*" t))))
    (seq-filter #'file-regular-p (or files '()))))

(defun cm/sql--identifier-regexp (identifier)
  "Build a practical regexp for IDENTIFIER references."
  (let* ((variants (cm/sql--identifier-search-variants identifier))
         (parts
          (mapcar
           (lambda (v)
             (let ((q (regexp-quote v)))
               (if (and cm/sql-xref-strict-identifiers
                        (string-match-p "\\`[a-zA-Z_][a-zA-Z0-9_]*\\'" v))
                   (format "\\(^\\|[^[:alnum:]_$]\\)\\(%s\\)\\([^[:alnum:]_$]\\|$\\)" q)
                 q)))
           variants)))
    (string-join parts "\\|")))

(defun cm/sql--xref-collect (identifier &optional globs)
  "Collect xref candidates for IDENTIFIER across project files.
Optional GLOBS narrows searched file types."
  (let* ((root (cm/sql--project-root))
         (files (cm/sql--reference-files root globs))
         (regexp (cm/sql--identifier-regexp identifier))
         (case-fold-search nil))
    (if (null files)
        (user-error "No candidate files found under %s" root)
      (xref-matches-in-files regexp files))))

;;;; SQL xref interactive commands.
(defun cm/sql-find-references (&optional prefix identifier)
  "Find IDENTIFIER references across project files from SQL buffers.
Uses project file scanning and displays matches via xref."
  (interactive "P")
  (let* ((default (cm/sql--normalize-identifier
                   (or identifier
                       (cm/sql--identifier-at-point)
                       (thing-at-point 'symbol t))))
         (prompt (if default
                     (format "Find references (default %s): " default)
                   "Find references: "))
         (query (string-trim (read-string prompt nil nil default))))
    (when (string-empty-p query)
      (user-error "No identifier provided"))
    (let ((cm/sql-xref-strict-identifiers
           (or cm/sql-xref-strict-identifiers prefix))
          (xrefs (cm/sql--xref-collect query)))
      (if xrefs
          (xref--show-xrefs xrefs nil)
        (user-error "No references found for %s" query)))))

(defun cm/sql-find-references-sql-only (&optional prefix identifier)
  "Find IDENTIFIER references in SQL files only."
  (interactive "P")
  (let* ((default (cm/sql--normalize-identifier
                   (or identifier
                       (cm/sql--identifier-at-point)
                       (thing-at-point 'symbol t))))
         (prompt (if default
                     (format "Find SQL references (default %s): " default)
                   "Find SQL references: "))
         (query (string-trim (read-string prompt nil nil default))))
    (when (string-empty-p query)
      (user-error "No identifier provided"))
    (let ((cm/sql-xref-strict-identifiers
           (or cm/sql-xref-strict-identifiers prefix))
          (xrefs (cm/sql--xref-collect query cm/sql-xref-sql-only-globs)))
      (if xrefs
          (xref--show-xrefs xrefs nil)
        (user-error "No SQL-file references found for %s" query)))))

(defun cm/sql--pg-dequote-safe-identifiers (s)
  "Drop unnecessary quotes in PostgreSQL identifier string S.
Only dequote identifiers that are already lowercase and contain
characters accepted unquoted by PostgreSQL."
  (replace-regexp-in-string
   "\"\\([a-z_][a-z0-9_$]*\\)\""
   "\\1"
   s))

(defun cm/sql-complete-object (&optional refresh)
  "Complete SQL object name at point.
With prefix argument REFRESH, rebuild completion cache first."
  (interactive "P")
  (let* ((sqlbuf (cm/sql--sqli-buffer-or-error))
         (sql-completion-sqlbuf sqlbuf)
         (product (with-current-buffer sqlbuf sql-product))
         (completion-ignore-case t))
    (unless (sql-get-product-feature product :completion-object)
      (user-error "%s does not support SQL object completion" product))
    (when refresh
      (cm/sql-refresh-completions))
    (with-current-buffer sqlbuf
      (unless sql-completion-object
        (sql-build-completions nil)))
    (let* ((bounds (cm/sql--object-bounds))
           (beg (car bounds))
           (end (cdr bounds))
           (initial (buffer-substring-no-properties beg end))
           (choice (completing-read "SQL object: "
                                    #'sql--completion-table nil nil initial)))
      (when (eq product 'postgres)
        (setq choice (cm/sql--pg-dequote-safe-identifiers choice)))
      (delete-region beg end)
      (insert choice))))

(use-package sql
  :straight nil
  :bind (:map sql-mode-map
              ("M-?"     . cm/sql-find-references)
              ("C-c ? s" . cm/sql-find-references-sql-only)
              ("C-c C-o"   . cm/sql-complete-object)
              ("C-c C-l r" . cm/sql-refresh-completions))
  :hook
  ((sql-mode . (lambda ()
                 (setq-local indent-tabs-mode nil)
                 ;; Keep union enabled for non-LSP SQL buffers; references are
                 ;; primarily handled by explicit SQL commands bound above.
                 (xref-union-mode 1)))
   (sql-interactive-mode . (lambda ()
                             (setq-local indent-tabs-mode nil)))))

;;;; C / C++.
;; c-ts-mode and c++-ts-mode are built-in; clangd is eglot's default.
;; Indent with spaces, not tabs.
(dolist (hook '(c-ts-mode-hook c++-ts-mode-hook c-mode-hook c++-mode-hook))
  (add-hook hook (lambda () (setq-local indent-tabs-mode nil))))

;;;; Odin.
(use-package odin-mode
  ;; The community mainline (MELPA), maintained. We were previously on
  ;; mgmarlow's sourcehut re-implementation, whose upstream was deleted
  ;; (git.sr.ht/~mgmarlow/odin-mode → 404) leaving us frozen at a 2023
  ;; commit. mattt-b's is the actively-maintained trunk (current keyword
  ;; list, e.g. not_in) and provides the same `odin-mode' symbol, so the
  ;; eglot/org-src wiring below is unaffected. (Note: unlike mgmarlow's,
  ;; it does not ship odin-build/run/check/test-project commands — those
  ;; were unbound and unused here.)
  :straight (:host github :repo "mattt-b/odin-mode")
  :mode "\\.odin\\'")

;;;; Zig.
(use-package zig-mode)

;;;; Python.
;; python-ts-mode is built-in; the LSP is basedpyright, wired in the eglot
;; block.  Per-project venvs are mapped in .dir-locals.el (see docs/agent-guide/python.md).

;;;; Bash.
;; bash-ts-mode is built-in; bash-language-server is eglot's default.

;;;; Fish.
(use-package fish-mode)

;;;; YAML.
;; yaml-ts-mode is built-in; yaml-language-server is eglot's default.

;;;; TOML.
;; toml-ts-mode is built-in; no LSP needed.

;;;; Rust.
;; rust-ts-mode is built-in; rust-analyzer is eglot's default.

;;;; CMake.
;; cmake-ts-mode is built-in; cmake-language-server is eglot's default.
;; The `.cmake' extension mapping comes from cmake-ts-mode's own autoload (plus
;; the built-in tree-sitter remap), but nothing maps the `CMakeLists.txt'
;; *basename* — and the generic `\.te?xt\' -> text-mode' rule otherwise claims
;; it, leaving the main CMake file un-highlighted.  Restore the canonical
;; basename+extension mapping explicitly (this `:mode' entry prepends onto
;; `auto-mode-alist', so it wins over the generic `.txt' rule).
(use-package cmake-ts-mode
  :straight nil
  :mode "\\(?:CMakeLists\\.txt\\|\\.cmake\\)\\'")

;;;; edit-indirect — generic "edit region in indirect buffer" machinery.
;; markdown-mode treats this as a soft dependency: `markdown-edit-code-block'
;; (which our `C-c '' dispatch delegates to) `require's it lazily and falls
;; back to a `package-install' prompt — bypassing straight.el — if absent.
;; Declaring it here lets straight own the install so the prompt never fires.
(use-package edit-indirect)

;;;; Markdown.
;; Pretty GitHub-style preview via cmark-gfm.  Output is wrapped in
;; <article class="markdown-body"> so sindresorhus/github-markdown-css
;; (every rule scoped to .markdown-body) actually applies.  The CSS is
;; vendored under vendor/ and its path is resolved from
;; user-emacs-directory — no per-machine install needed.  To refresh
;; the vendored copy from upstream, run from the repo root:
;;   curl -fsSL https://raw.githubusercontent.com/sindresorhus/github-markdown-css/main/github-markdown.css \
;;     -o vendor/github-markdown.css
(use-package markdown-mode
  :mode ("\\.md\\'" . gfm-mode)
  :hook ((markdown-mode . cm/markdown-apply-heading-scale)
         (gfm-mode      . cm/markdown-apply-heading-scale)
         (markdown-mode . visual-line-mode)
         (gfm-mode      . visual-line-mode))
  :custom
  (markdown-fontify-code-blocks-natively t)
  (markdown-command "cmark-gfm -e table -e strikethrough -e autolink -e tasklist")
  (markdown-css-paths
   (list (concat "file://"
                 (expand-file-name "vendor/github-markdown.css"
                                   user-emacs-directory))))
  (markdown-xhtml-header-content
   "<style>
.markdown-body {
  box-sizing: border-box;
  min-width: 200px;
  max-width: 980px;
  margin: 0 auto;
  padding: 45px;
}
@media (max-width: 767px) {
  .markdown-body { padding: 15px; }
}
</style>")
  (markdown-xhtml-body-preamble "<article class=\"markdown-body\">")
  (markdown-xhtml-body-epilogue "</article>"))

;;;; Edit-thing-at-point — narrow markdown/org tables with truncation save;
;;;; delegate code blocks to upstream popup editors.
;;
;; Tables: narrow-to-region in place, save+restore display state (so a wide
;; table stays column-aligned with horizontal scroll, not soft-wrapped).
;; Code blocks: delegate to `markdown-edit-code-block' (markdown) or
;; `org-edit-special' (org) — both open an isolated buffer in the language
;; mode.  In those popups we enable `visual-line-mode' for soft wrapping.
;;
;; Keybindings (intentional asymmetry — see docs/agent-guide/editing.md):
;;   markdown/gfm  C-c '   → dispatch: code-block → popup; table → narrow
;;   markdown/gfm  C-c "   → narrow current table (force, even on code)
;;   org           C-c '   → unchanged (`org-edit-special'; formula editor)
;;   org           C-c "   → narrow current table

(defvar-local cm/narrow-table--saved nil
  "Plist of display settings to restore when our narrow widens.
Non-nil iff we narrowed this buffer to a table.")

(defun cm/narrow-table--restore ()
  "Widen and restore display settings saved by `cm/narrow-table--narrow'."
  (let ((s cm/narrow-table--saved))
    (setq cm/narrow-table--saved nil)
    (widen)
    (visual-line-mode (if (plist-get s :visual-line-mode) 1 -1))
    (setq truncate-lines (plist-get s :truncate-lines))
    (force-mode-line-update)))

(defun cm/narrow-table--narrow (beg end)
  "Save current display state, narrow to BEG..END, force wide-table view.
Wide-table view = visual-line-mode off + truncate-lines on, so columns
stay aligned and long rows are seen via horizontal scroll."
  (setq cm/narrow-table--saved
        (list :visual-line-mode (bound-and-true-p visual-line-mode)
              :truncate-lines truncate-lines))
  (narrow-to-region beg end)
  (visual-line-mode -1)
  (setq truncate-lines t)
  (force-mode-line-update))

(defun cm/narrow-table-at-point ()
  "Toggle table narrowing in markdown/gfm/org buffers.
If already narrowed (by us), widen and restore display settings.
Otherwise, narrow to the table at point with column-preserving display."
  (interactive)
  (cond
   (cm/narrow-table--saved
    (cm/narrow-table--restore))
   ((and (derived-mode-p 'markdown-mode 'gfm-mode)
         (markdown-table-at-point-p))
    (cm/narrow-table--narrow (markdown-table-begin) (markdown-table-end)))
   ((and (derived-mode-p 'org-mode)
         (org-at-table-p))
    (cm/narrow-table--narrow (org-table-begin) (org-table-end)))
   (t
    (user-error "Not in a table"))))

(defun cm/markdown-edit-at-point-dwim ()
  "Dispatch C-c ' in markdown/gfm.
Already narrowed by us → widen and restore.  Code block → upstream
`markdown-edit-code-block' (indirect buffer in language mode).  Table →
narrow with truncation save.  Otherwise → error."
  (interactive)
  (cond
   (cm/narrow-table--saved
    (cm/narrow-table--restore))
   ((markdown-code-block-at-point-p)
    (markdown-edit-code-block))
   ((markdown-table-at-point-p)
    (cm/narrow-table--narrow (markdown-table-begin) (markdown-table-end)))
   (t
    (user-error "Not in a code block or table"))))

(with-eval-after-load 'markdown-mode
  (define-key markdown-mode-map (kbd "C-c '")  #'cm/markdown-edit-at-point-dwim)
  (define-key markdown-mode-map (kbd "C-c \"") #'cm/narrow-table-at-point)
  (define-key gfm-mode-map      (kbd "C-c '")  #'cm/markdown-edit-at-point-dwim)
  (define-key gfm-mode-map      (kbd "C-c \"") #'cm/narrow-table-at-point))

(with-eval-after-load 'org
  (define-key org-mode-map (kbd "C-c \"") #'cm/narrow-table-at-point))

;; Code-block popups: enable `visual-line-mode' so long lines wrap softly.
;; markdown's popup goes through `edit-indirect' into a language mode (almost
;; always a prog-mode descendant); org's popup uses `org-src-mode'.  Scope the
;; edit-indirect hook to prog-mode buffers so non-code indirect edits aren't
;; affected.
(with-eval-after-load 'edit-indirect
  (add-hook 'edit-indirect-after-creation-hook
            (lambda ()
              (when (derived-mode-p 'prog-mode)
                (visual-line-mode 1)))))

(add-hook 'org-src-mode-hook #'visual-line-mode)

;;;; JavaScript / TypeScript.
;; js-ts-mode, typescript-ts-mode, tsx-ts-mode are built-in.
;; typescript-language-server is eglot's default.

;;;; Dockerfile.
;; dockerfile-ts-mode is built-in.

;;;; docker — manage containers, images, volumes, and networks.
(use-package docker
  :bind ("C-c D" . docker))

;;;; Lua.
;; lua-ts-mode is built-in (Emacs 30); lua-language-server is eglot's default.

;;;; HTML / CSS.
;; html-ts-mode and css-ts-mode are built-in.
;; vscode-html/css-language-server are eglot defaults.
(use-package web-mode
  :mode ("\\.vue\\'" "\\.svelte\\'" "\\.njk\\'" "\\.hbs\\'"))

;;;; Java.
;; java-ts-mode is built-in; jdtls is eglot's default.
;; Install eclipse.jdt.ls and ensure it is on your PATH.

;;;; Compilation buffers.
;; Render ANSI SGR color escapes (the cyan/red source snippets the Jai compiler
;; emits, cargo/rg output, etc.) as faces instead of leaving raw `^[[0;96m'
;; control codes littering the buffer.  Global: applies to every compilation
;; buffer.  `ansi-color-compilation-filter' is autoloaded from ansi-color.
(add-hook 'compilation-filter-hook #'ansi-color-compilation-filter)

;;;; Jai.
;; jai-ts-mode.el: regex font-lock + syntax table.  Tree-sitter is not used —
;; Jai's bracketed/unbracketed control forms exceed tree-sitter's 64K state
;; limit.
(load (locate-user-emacs-file "jai-ts-mode") t)

;; jails attaches only where the project opted in with a root jails.json AND has
;; a TAGS index behind it.  jails misses whole classes of symbol (anything under
;; a `using' import or a `#if'-gated one), and eglot turns xref-union off in the
;; buffers it manages, so without the TAGS fallback in cm-project-tags.el a jails
;; miss would leave M-. with nothing.  game-bootstrap's build writes the TAGS.
(defun cm/jai-maybe-eglot ()
  "Start eglot (jails) if this project has a jails.json and a TAGS index."
  (when-let* (((file-executable-p cm/jails-program))
              ((fboundp 'cm/project-tags-file))
              (tags (cm/project-tags-file))
              ((file-exists-p (expand-file-name "jails.json" (file-name-directory tags)))))
    (eglot-ensure)))
(add-hook 'jai-ts-mode-hook #'cm/jai-maybe-eglot)

;; Teach `compile' to recognize Jai diagnostics so `next-error' can navigate to
;; them.  Jai writes `file:line,column:' with a COMMA between line and column;
;; the built-in `gnu' pattern only accepts `:' or `.' there, so without this
;; entry the error headline is never linkified.  A "Warning"/"Info" keyword sets
;; the face; anything else (Error, or no keyword) is treated as an error.
(with-eval-after-load 'compile
  (add-to-list 'compilation-error-regexp-alist-alist
               '(jai "^\\([^:\n]+\\.jai\\):\\([0-9]+\\),\\([0-9]+\\): \\(?:\\(Warning\\)\\|\\(Info\\)\\)?"
                     1 2 3 (4 . 5)))
  (add-to-list 'compilation-error-regexp-alist 'jai))

;;;; Scala.
;; scala-ts-mode provides tree-sitter font-lock, indentation, and imenu.
;; The package self-registers its `.scala'/`.sc'/`.sbt' auto-mode entries, and
;; its grammar is fetched on demand (`treesit-auto-install-grammar'); the `scala'
;; source lives in the supplement in the tree-sitter block above (no built-in
;; mode owns it).  No LSP — metals is too painful.
(use-package scala-ts-mode)

;;;; Haskell.
(use-package haskell-mode)

;;;; Ruby / Rails.
;; Major mode is built-in `ruby-ts-mode' (tree-sitter).  The built-in autoloads
;; already own the file associations — `treesit-enabled-modes' remaps
;; `ruby-mode', and ruby-mode's own path-anchored autoloads register
;; Gemfile/Rakefile/Capfile/.rake/.gemspec/.ru/… → `ruby-ts-mode' — so no
;; `auto-mode-alist' block is needed here (cf. the CMake basename gotcha, which
;; does NOT apply to Ruby: its basenames are path-anchored in the built-in
;; regex, so a full `buffer-file-name' matches).  LSP is Shopify ruby-lsp, wired in the eglot block
;; above; the Rails intelligence rides along when the app's Gemfile carries the
;; `ruby-lsp-rails' gem.  This section adds the surrounding tooling only.

;; inf-ruby — IRB/Pry REPL and `rails console' as an inferior process.  The
;; minor mode adds send-to-REPL bindings in Ruby buffers (C-c C-s start,
;; C-c C-z switch, C-c C-r send region, C-x C-e eval line).
(use-package inf-ruby
  :hook (ruby-ts-mode . inf-ruby-minor-mode)
  :config
  ;; Auto-switch a compilation/test buffer into an interactive REPL when it
  ;; hits a binding.pry / binding.irb / debugger breakpoint.
  (inf-ruby-switch-setup))

;; rspec-mode — run and navigate RSpec specs (C-c , prefix: v verify file,
;; s single example at point, r rerun, a verify all, t toggle spec↔impl).
(use-package rspec-mode
  :hook (ruby-ts-mode . rspec-mode)
  :custom
  ;; Spring (Rails' app preloader) caches code between runs and is a classic
  ;; source of "why is my test running stale code?" confusion; skip it.
  (rspec-use-spring-when-possible nil))

;; web-mode — ERB view templates.  Scoped to .erb only so it never competes
;; with our other HTML handling; 2-space indent to match Rails conventions.
;; Defer pairing to the global electric-pair-mode rather than web-mode's own.
(use-package web-mode
  :mode "\\.erb\\'"
  :custom
  (web-mode-markup-indent-offset 2)
  (web-mode-code-indent-offset 2)
  (web-mode-enable-auto-pairing nil))

;;;; pdf-tools — PDF viewer with annotation support.
(use-package pdf-tools
  :mode ("\\.pdf\\'" . pdf-view-mode)
  :custom
  (pdf-view-display-size 'fit-page)
  :config
  (pdf-tools-install :no-query))

;;;; CSV.
(use-package csv-mode)

;;;; org-mode.
(use-package org
  :straight nil
  :custom
  (org-hide-leading-stars t)
  (org-startup-indented t)
  (org-indent-indentation-per-level 2)
  :hook
  ((org-mode . visual-line-mode)
   (org-mode . org-indent-mode)
   (org-mode . cm/org-apply-heading-scale))
  :config
  ;; Restore the pre-Org-9.2 `<s TAB' easy-templates (`<s' src, `<e' example,
  ;; `<q' quote, …).  Org 9.2 moved them into `org-tempo', which is off by
  ;; default; loading it registers `org-tempo-setup' on `org-mode-hook' so every
  ;; Org buffer gets the `<KEY' + TAB expansions.  (The built-in
  ;; `C-c C-,' / `org-insert-structure-template' keeps working either way.)
  (require 'org-tempo)
  ;; Native src-block fontification picks a major mode by appending "-mode" to
  ;; the block language: "go" -> `go-mode'.  For any language whose only major
  ;; mode is a tree-sitter (`X-ts-mode') or a custom mode, that guess misses and
  ;; Org *silently* leaves the block un-highlighted.  Map each such language to
  ;; the mode we actually use (alist values omit the "-mode" suffix).  Only the
  ;; languages that need help are listed — Org's own defaults already cover the
  ;; rest (cpp -> c++, bash -> sh, toml -> conf-toml, …), and c/python/js/html/
  ;; css/odin/zig/glsl/slang/fish/haskell resolve to a working base mode.
  ;;
  ;; Every entry was checked to fontify without error; a target whose grammar
  ;; isn't installed yet degrades to no-highlight (never an error) until the
  ;; grammar is fetched (`treesit-auto-install-grammar').  `jai-ts-mode' is
  ;; regex-based, so it needs no grammar at all.  `ts'/`yml' are convenience aliases.
  (with-eval-after-load 'org-src
    (dolist (pair '(("jai"        . jai-ts)
                    ("go"         . go-ts)
                    ("rust"       . rust-ts)
                    ("scala"      . scala-ts)
                    ("lua"        . lua-ts)
                    ("typescript" . typescript-ts)
                    ("ts"         . typescript-ts)
                    ("tsx"        . tsx-ts)
                    ("json"       . json-ts)
                    ("yaml"       . yaml-ts)
                    ("yml"        . yaml-ts)
                    ("dockerfile" . dockerfile-ts)
                    ("cmake"      . cmake-ts)
                    ("templ"      . templ-ts)))
      (add-to-list 'org-src-lang-modes pair))))

;;;; Heading sizing — shared machinery for org and markdown.
;; Captures each face group's baseline height once, then scales from that
;; baseline.  Without the captured baseline a re-invocation would compound the
;; scale (1.2 * 1.2 = 1.44).  The :after advice on `load-theme' invalidates
;; the cache so a new theme's defaults become the new baseline.
(defvar cm/heading-scale-factor 1.2
  "Multiplier used to enlarge heading faces.")

(defvar cm/heading-base-heights nil
  "Alist of (GROUP . ((FACE . HEIGHT) ...)) capturing theme-default heights.
GROUP is a symbol such as `org' or `markdown' identifying the face group;
clearing an entry (or the whole alist) forces re-capture on next apply.")

(defun cm/heading-faces-ready-p (faces)
  "Return non-nil when every face in FACES has been defined."
  (catch 'missing
    (dolist (face faces t)
      (unless (facep face)
        (throw 'missing nil)))))

(defun cm/apply-heading-scale (group faces)
  "Scale FACES (under GROUP key) by `cm/heading-scale-factor'.
GROUP namespaces the captured baselines so multiple modes can be scaled
independently without cross-contamination."
  (when (cm/heading-faces-ready-p faces)
    (unless (assq group cm/heading-base-heights)
      (push (cons group
                  (mapcar (lambda (face)
                            (cons face (face-attribute face :height nil 'default)))
                          faces))
            cm/heading-base-heights))
    (dolist (entry (cdr (assq group cm/heading-base-heights)))
      (let ((face (car entry))
            (height (cdr entry)))
        (when (numberp height)
          (set-face-attribute
           face nil :height
           (truncate (* (if (integerp height) height (* 100 height))
                        cm/heading-scale-factor))))))))

(defconst cm/org-heading-faces
  '(org-level-1 org-level-2 org-level-3 org-level-4
                org-level-5 org-level-6 org-level-7 org-level-8))

(defconst cm/markdown-heading-faces
  '(markdown-header-face-1 markdown-header-face-2 markdown-header-face-3
                           markdown-header-face-4 markdown-header-face-5
                           markdown-header-face-6))

(defun cm/org-apply-heading-scale ()
  "Scale org heading faces; hooked into `org-mode'."
  (cm/apply-heading-scale 'org cm/org-heading-faces))

(defun cm/markdown-apply-heading-scale ()
  "Scale markdown heading faces; hooked into `markdown-mode'/`gfm-mode'."
  (cm/apply-heading-scale 'markdown cm/markdown-heading-faces))

(defun cm/refresh-heading-scale (&rest _)
  "Drop captured baselines and re-apply scaling for all known groups."
  (setq cm/heading-base-heights nil)
  (cm/org-apply-heading-scale)
  (cm/markdown-apply-heading-scale))

(advice-add 'load-theme :after #'cm/refresh-heading-scale)
(cm/org-apply-heading-scale)
(cm/markdown-apply-heading-scale)

(setq shift-select-mode 'permanent)

;;; -----------------------------------------------------------------------
;;; AI writing assistant — exchange protocol for Claude Code integration
;;; -----------------------------------------------------------------------
;; Side-by-side workflow: Emacs for writing, Claude Code for feedback.
;; Communication uses a shared directory (~/.emacs-ai/) with file exchange.
;;
;; From Emacs:
;;   C-c a s   share buffer, region, or org subtree (C-u) with AI
;;   C-c a a   accept/apply AI suggestion at point or region
;;   C-c a d   diff current text against AI suggestion
;;   C-c a b   pick a herdr agent, push this Emacs's socket to it
;;   C-c a p   push region/prompt to the bound agent
;;
;; Remote query (Claude Code calls via emacsclient -e):
;;   (cm/ai-current-context)             → elisp/text/ref/error package (see cm-ai-bridge.el)
;;   (cm/ai-visible-buffers)             → elisp/text/ref/error package (see cm-ai-bridge.el)
;;   (cm/ai-get-content)                 → elisp/text/ref/error package (see cm-ai-bridge.el)
;;   (cm/ai-get-content "buf-name")      → elisp/text/ref/error package (see cm-ai-bridge.el)
;;   (cm/ai-paragraph-at-point)          → elisp/text/ref/error package (see cm-ai-bridge.el)
;;   (cm/ai-line-at-point)               → elisp/text/ref/error package (see cm-ai-bridge.el)
;;   (cm/ai-region-or-paragraph)         → elisp/text/ref/error package (see cm-ai-bridge.el)
;;   (cm/ai-org-subtree-at-point)        → elisp/text/ref/error package (see cm-ai-bridge.el)
;;   (cm/ai-nearby-lines nil)            → elisp/text/ref/error package (see cm-ai-bridge.el)
;;   (cm/ai-nearby-lines nil N)          → elisp/text/ref/error package (see cm-ai-bridge.el)
;;   Each also takes an optional TARGET (buffer name or file path) and a
;;   :as 'json keyword to re-render as a `json' package, e.g.
;;   (cm/ai-current-context "some-buffer" :as 'json).
;;
;; File exchange:
;;   ~/.emacs-ai/context.json   metadata (written by share/get-content)
;;   ~/.emacs-ai/content.txt    buffer text (written by share/get-content)
;;   ~/.emacs-ai/suggestion.txt AI suggestion (read by accept/diff)
;;   Or: edit the file directly (auto-revert picks it up)

;; Non-interactive core (packages protocol, shared helpers, remote reads, write
;; path) lives in cm-ai-bridge.el; the interactive commands below load it first.
(load (locate-user-emacs-file "cm-ai-bridge") t)

(defun cm/ai-share (&optional arg)
  "Share current editing context with AI assistant.
Snapshots buffer content to `cm/ai-exchange-dir' along with JSON
metadata.  With prefix ARG in `org-mode', shares the current
subtree instead of the full buffer.  An active region always
takes priority.

From Claude Code, read ~/.emacs-ai/context.json and
~/.emacs-ai/content.txt to see what was shared."
  (interactive "P")
  (cm/ai--ensure-dir)
  (let* ((region-p (use-region-p))
         (subtree-p (and arg (derived-mode-p 'org-mode)))
         (content
          (cond
           (subtree-p
            (save-excursion
              (org-back-to-heading t)
              (let ((beg (point)))
                (org-end-of-subtree t t)
                (buffer-substring-no-properties beg (point)))))
           (region-p
            (buffer-substring-no-properties (region-beginning) (region-end)))
           (t
            (buffer-substring-no-properties (point-min) (point-max)))))
         (scope (cond (subtree-p "subtree") (region-p "region") (t "buffer")))
         (context
          `((file . ,(or (buffer-file-name) ""))
            (buffer . ,(buffer-name))
            (mode . ,(symbol-name major-mode))
            (line . ,(line-number-at-pos))
            (column . ,(current-column))
            (scope . ,scope)
            (org-path . ,(or (cm/ai--org-heading-path) []))
            (modified . ,(if (buffer-modified-p) t :json-false))
            (server . ,(or (cm/ai--server-name) ""))
            (timestamp . ,(format-time-string "%Y-%m-%dT%H:%M:%S")))))
    (with-temp-file (expand-file-name "content.txt" cm/ai-exchange-dir)
      (insert content))
    (with-temp-file (expand-file-name "context.json" cm/ai-exchange-dir)
      (insert (json-encode context)))
    (message "Shared %s with AI (%d chars)" scope (length content))))

(defun cm/ai-accept ()
  "Apply AI suggestion from exchange directory.
If a region is active, replaces it.  Otherwise inserts at point.
The suggestion file is deleted after application."
  (interactive)
  (let ((path (expand-file-name "suggestion.txt" cm/ai-exchange-dir)))
    (unless (file-exists-p path)
      (user-error "No AI suggestion found in %s" cm/ai-exchange-dir))
    (let ((text (with-temp-buffer
                  (insert-file-contents path)
                  (buffer-string))))
      (when (use-region-p)
        (delete-region (region-beginning) (region-end)))
      (insert text)
      (delete-file path)
      (message "Applied AI suggestion (%d chars)" (length text)))))

(defun cm/ai-diff ()
  "Show diff between current buffer/region and AI suggestion."
  (interactive)
  (let ((suggestion-file (expand-file-name "suggestion.txt" cm/ai-exchange-dir)))
    (unless (file-exists-p suggestion-file)
      (user-error "No AI suggestion found in %s" cm/ai-exchange-dir))
    (let ((current-file (make-temp-file "emacs-ai-current-")))
      (if (use-region-p)
          (write-region (region-beginning) (region-end) current-file nil 'quiet)
        (write-region (point-min) (point-max) current-file nil 'quiet))
      (diff current-file suggestion-file nil t)
      (delete-file current-file))))

(defvar cm/ai-map (make-sparse-keymap)
  "Keymap for AI writing assistant commands under `C-c a'.")
(global-set-key (kbd "C-c a") cm/ai-map)
(define-key cm/ai-map (kbd "s") #'cm/ai-share)
(define-key cm/ai-map (kbd "a") #'cm/ai-accept)
(define-key cm/ai-map (kbd "d") #'cm/ai-diff)
(define-key cm/ai-map (kbd "S") #'cm/ai-show-suggestions)

;; herdr bind/push layer — M-x cm/ai-bind-agent (see cm-herdr.el).
(when (load (locate-user-emacs-file "cm-herdr") t)
  (define-key cm/ai-map (kbd "b") #'cm/ai-bind-agent)   ; C-c a b
  (define-key cm/ai-map (kbd "p") #'cm/ai-agent-push))  ; C-c a p

;;;; Interactive suggestions buffer.
;; Reads ~/.emacs-ai/suggestions.json (written by Claude Code) and presents
;; original text alongside multiple rewrite suggestions in a navigable,
;; read-only buffer.  The user can review, diff, and apply with single keys.

(defface cm/ai-suggestions-heading-original
  '((t :foreground "#80FFEA" :weight bold :height 1.1))
  "Face for the original-text heading in `*ai-suggestions*'.")

(defface cm/ai-suggestions-heading
  '((t :foreground "#8AFF80" :weight bold :height 1.1))
  "Face for suggestion headings in `*ai-suggestions*'.")

(defface cm/ai-suggestions-original
  '((t :inherit font-lock-comment-face :slant italic))
  "Face for original text in `*ai-suggestions*'.")

(defface cm/ai-suggestions-text
  '((t :inherit default))
  "Face for suggestion text in `*ai-suggestions*'.")

(add-to-list 'display-buffer-alist
             '("\\*ai-suggestions\\*"
               (display-buffer-reuse-window display-buffer-below-selected)
               (window-height . 0.4)))

(defvar-local cm/ai-suggestions--source nil
  "Source metadata plist from suggestions.json.")
(defvar-local cm/ai-suggestions--data nil
  "Parsed suggestions.json as an alist.")
(defvar-local cm/ai-suggestions--original nil
  "Original text from suggestions.json.")

(defvar cm/ai-suggestions-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "n") #'cm/ai-suggestions-next-section)
    (define-key map (kbd "p") #'cm/ai-suggestions-prev-section)
    (define-key map (kbd "a") #'cm/ai-suggestions-apply)
    (define-key map (kbd "RET") #'cm/ai-suggestions-apply)
    (define-key map (kbd "d") #'cm/ai-suggestions-diff)
    map)
  "Keymap for `cm/ai-suggestions-mode'.")

(define-derived-mode cm/ai-suggestions-mode special-mode "AI-Suggestions"
  "Major mode for reviewing AI writing suggestions.
\\<cm/ai-suggestions-mode-map>
\\[cm/ai-suggestions-next-section]  next section
\\[cm/ai-suggestions-prev-section]  previous section
\\[cm/ai-suggestions-apply]  apply suggestion at point
\\[cm/ai-suggestions-diff]  diff suggestion at point vs original
\\[quit-window]  dismiss"
  :group 'cm
  (setq-local line-spacing 0.2)
  (setq-local truncate-lines nil)
  (setq-local word-wrap t))

(defun cm/ai-suggestions--read-json ()
  "Read and parse suggestions.json from the AI exchange directory.
Returns the parsed JSON as an alist."
  (let ((path (expand-file-name "suggestions.json" cm/ai-exchange-dir)))
    (unless (file-exists-p path)
      (user-error "No suggestions.json found in %s" cm/ai-exchange-dir))
    (json-parse-string
     (with-temp-buffer
       (insert-file-contents path)
       (buffer-string))
     :object-type 'alist
     :array-type 'list)))

(defun cm/ai-suggestions--render (data)
  "Render DATA (parsed suggestions.json) into the current buffer."
  (let ((inhibit-read-only t)
        (original (alist-get 'original data))
        (suggestions (alist-get 'suggestions data)))
    (erase-buffer)
    ;; Original section
    (let ((header-start (point)))
      (insert (propertize "── Original "
                          'face 'cm/ai-suggestions-heading-original))
      (insert (propertize (make-string (max 1 (- (window-width) 14)) ?─)
                          'face 'cm/ai-suggestions-heading-original))
      (put-text-property header-start (point) 'cm/ai-section-header t)
      (insert "\n"))
    (let ((body-start (point)))
      (insert (propertize original 'face 'cm/ai-suggestions-original))
      (put-text-property body-start (point) 'cm/ai-section 'original)
      (insert "\n\n"))
    ;; Suggestion sections
    (let ((idx 0))
      (dolist (suggestion suggestions)
        (let* ((label (or (alist-get 'label suggestion)
                          (format "Option %d" (1+ idx))))
               (text (alist-get 'text suggestion))
               (header-start (point)))
          (insert (propertize (format "── Suggestion %d: %s " (1+ idx) label)
                              'face 'cm/ai-suggestions-heading))
          (let ((fill (max 1 (- (window-width)
                                (- (point) header-start) 1))))
            (insert (propertize (make-string fill ?─)
                                'face 'cm/ai-suggestions-heading)))
          (put-text-property header-start (point) 'cm/ai-section-header t)
          (insert "\n")
          (let ((body-start (point)))
            (insert (propertize text 'face 'cm/ai-suggestions-text))
            (put-text-property body-start (point) 'cm/ai-section (cons 'suggestion idx))
            (insert "\n\n")))
        (setq idx (1+ idx))))
    (goto-char (point-min))))

(defun cm/ai-show-suggestions ()
  "Display the *ai-suggestions* buffer with contents from suggestions.json.
Call this interactively with \\[cm/ai-show-suggestions] or remotely via:
  emacsclient -e \\='(cm/ai-show-suggestions)\\='"
  (interactive)
  (let* ((data (cm/ai-suggestions--read-json))
         (buf (get-buffer-create "*ai-suggestions*")))
    (with-current-buffer buf
      (cm/ai-suggestions-mode)
      (cm/ai-suggestions--render data)
      (setq cm/ai-suggestions--data data
            cm/ai-suggestions--original (alist-get 'original data)
            cm/ai-suggestions--source (alist-get 'source data))
      (set-buffer-modified-p nil)
      (goto-char (point-min)))
    (pop-to-buffer buf)))

(defun cm/ai-suggestions-next-section ()
  "Move point to the next section header."
  (interactive)
  (let ((pos (next-single-property-change (point) 'cm/ai-section-header)))
    (when pos
      ;; If we're on a header, skip past it first
      (when (get-text-property pos 'cm/ai-section-header)
        (let ((end (next-single-property-change pos 'cm/ai-section-header)))
          (when end
            (setq pos (next-single-property-change end 'cm/ai-section-header)))))
      (when pos
        (goto-char pos)
        ;; Move to start of body text (line after header)
        (forward-line 1)))))

(defun cm/ai-suggestions-prev-section ()
  "Move point to the previous section header."
  (interactive)
  (let ((pos (previous-single-property-change (point) 'cm/ai-section-header)))
    (when pos
      ;; Find the start of this header
      (let ((start (previous-single-property-change pos 'cm/ai-section-header)))
        (when start
          (goto-char start)
          (forward-line 1))))))

(defun cm/ai-suggestions--section-at-point ()
  "Return the section value at point, or nil."
  (get-text-property (point) 'cm/ai-section))

(defun cm/ai-suggestions--suggestion-text-at-point ()
  "Return the suggestion text for the section at point, or nil."
  (let ((section (cm/ai-suggestions--section-at-point)))
    (cond
     ((and (consp section) (eq (car section) 'suggestion))
      (let* ((idx (cdr section))
             (suggestions (alist-get 'suggestions cm/ai-suggestions--data))
             (entry (nth idx suggestions)))
        (alist-get 'text entry)))
     ((eq section 'original)
      cm/ai-suggestions--original)
     (t
      ;; Try to find nearest section by searching backward
      (save-excursion
        (let ((pos (previous-single-property-change (point) 'cm/ai-section)))
          (when pos
            (goto-char (1- pos))
            (cm/ai-suggestions--suggestion-text-at-point))))))))

(defun cm/ai-suggestions--apply-to-source (text)
  "Replace source content with TEXT using metadata from `cm/ai-suggestions--source'."
  (let* ((source cm/ai-suggestions--source)
         (file (alist-get 'file source))
         (buf-name (alist-get 'buffer source))
         (scope (alist-get 'scope source))
         (start-line (alist-get 'start-line source))
         (end-line (alist-get 'end-line source))
         (buf (or (and file (not (string-empty-p file))
                       (find-buffer-visiting file))
                  (and buf-name (get-buffer buf-name)))))
    (unless buf
      (user-error "Source buffer not found: %s" (or file buf-name)))
    (with-current-buffer buf
      (let (insert-beg insert-end)
        (pcase scope
          ("buffer"
           (let ((inhibit-read-only t))
             (erase-buffer)
             (setq insert-beg (point))
             (insert text)
             (setq insert-end (point))))
          ("subtree"
           (save-excursion
             (goto-char (point-min))
             (when start-line (forward-line (1- start-line)))
             (when (derived-mode-p 'org-mode)
               (org-back-to-heading t)
               (let ((beg (point)))
                 (org-end-of-subtree t t)
                 (delete-region beg (point))
                 (setq insert-beg (point))
                 (insert text)
                 (setq insert-end (point))))))
          (_  ; "region", "paragraph", or anything line-based
           (save-excursion
             (goto-char (point-min))
             (forward-line (1- (or start-line 1)))
             (let ((beg (point)))
               (goto-char (point-min))
               (forward-line (or end-line start-line 1))
               (delete-region beg (point))
               (setq insert-beg (point))
               (insert text)
               (unless (eq (char-before) ?\n)
                 (insert "\n"))
               ;; Preserve blank-line separation if the next line is
               ;; non-empty (prevents Markdown setext-heading misparse
               ;; when text sits directly above a "---" rule).
               (when (and (not (eobp))
                          (not (eq (char-after) ?\n)))
                 (insert "\n"))
               (setq insert-end (point))))))
        (when (and insert-beg insert-end)
          (remove-text-properties insert-beg insert-end
                                  '(face nil font-lock-face nil))
          (font-lock-ensure insert-beg insert-end))))))

(defun cm/ai-suggestions-apply ()
  "Apply the suggestion at point to the source buffer."
  (interactive)
  (let ((text (cm/ai-suggestions--suggestion-text-at-point)))
    (unless text
      (user-error "No suggestion at point"))
    (when (string= text cm/ai-suggestions--original)
      (user-error "That's the original text, not a suggestion"))
    (when (y-or-n-p "Apply this suggestion to source buffer? ")
      (cm/ai-suggestions--apply-to-source text)
      (message "Suggestion applied.")
      (let ((json-path (expand-file-name "suggestions.json" cm/ai-exchange-dir)))
        (when (file-exists-p json-path)
          (delete-file json-path)))
      (quit-window t))))

(defun cm/ai-suggestions-diff ()
  "Diff the suggestion at point against the original text."
  (interactive)
  (let ((text (cm/ai-suggestions--suggestion-text-at-point)))
    (unless text
      (user-error "No suggestion at point"))
    (let ((orig-file (make-temp-file "ai-original-"))
          (sugg-file (make-temp-file "ai-suggestion-")))
      (with-temp-file orig-file
        (insert cm/ai-suggestions--original))
      (with-temp-file sugg-file
        (insert text))
      (diff orig-file sugg-file nil t))))

;;;; Keybinding cheat sheet (high-frequency).
;; Search/navigation:
;;   C-S-s   consult-line (region-seeded)
;;   C-c s   consult-ripgrep (region-seeded)
;;   M-s .   consult-ripgrep thing-at-point (literal)
;;   M-s ,   consult-ripgrep thing-at-point (regexp)
;;   M-s q   consult-ripgrep thing-at-point in SQL files only
;;   M-s g   consult-git-grep (region-seeded)
;;   M-g e   consult-compile-error
;;
;; Multi-root project ("add folder to project"):
;;   C-c w s/r/f/j  search / refs / find-file / jump-to-def across roots
;;   C-c w a/e      add folder / edit .project-roots
;;
;; Actions/completion:
;;   C-.     embark-act
;;   C-;     embark-dwim
;;   M-R     vertico-repeat
;;   C-=     er/expand-region
;;   C--     er/contract-region
;;
;; AI writing assistant (interactive):
;;   C-c a s  share buffer/region/subtree with AI
;;   C-c a a  accept AI suggestion
;;   C-c a d  diff current vs AI suggestion
;;   C-c a S  show *ai-suggestions* buffer (n/p/a/d/q)
;;
;; AI writing assistant (remote — Claude Code calls via emacsclient -e):
;;   (cm/ai-current-context)         → elisp package (context: file/mode/line/region/…)
;;   (cm/ai-visible-buffers)         → elisp package (visible buffers)
;;   (cm/ai-get-content)             → ref package (content.txt)
;;   (cm/ai-get-content "buf-name")  → ref package (content.txt)
;;   (cm/ai-paragraph-at-point)      → text package
;;   (cm/ai-line-at-point)           → text package
;;   (cm/ai-region-or-paragraph)     → elisp package (scope+text)
;;   (cm/ai-org-subtree-at-point)    → text package (or not-org-mode error)
;;   (cm/ai-nearby-lines nil)        → text package
;;   (cm/ai-nearby-lines nil N)      → text package
;;   (cm/ai-show-suggestions)        → display *ai-suggestions* from suggestions.json
;;   (cm/ai-apply-edit TARGET TICK EDIT REVIEW) → apply an edit (see cm-ai-bridge.el / docs/agent-guide/ai-bridge.md)


;;; init.el ends here
