;;; cm-windows.el --- What this configuration needs on Windows  -*- lexical-binding: t; -*-
;;; Commentary:
;; early-init.el loads this file on Windows, before anything else runs, and
;; calls `cm/windows-setup'.  It gives the rest of the configuration the
;; ground it stands on elsewhere: `~' is the user's profile folder, Git for
;; Windows' Unix tools are found before Windows' own programs of the same
;; name, new files are UTF-8 with LF line ends, and tree-sitter grammars
;; build with Visual C++ where there is no gcc.
;; See docs/agent-guide/windows.md.
;;; Code:

(require 'seq)
(require 'subr-x)

(declare-function treesit--call-process-signal "treesit")
(declare-function w32-notification-notify "w32fns.c")
(declare-function w32-notification-close "w32fns.c")

;; --- Home --------------------------------------------------------------------

(defun cm/windows-set-home ()
  "Make `~' the user's profile folder when Emacs was started without HOME.
Emacs then takes HOME to be %APPDATA%, where no other program keeps its
files: git and ssh would miss their configuration, and this one its
~/.local/bin.  Emacs looks for init.el under the new HOME, so the profile
folder must hold a .emacs.d that links to the same configuration; without
one, HOME is left alone and a warning says what to link."
  (let ((profile (getenv "USERPROFILE"))
        (appdata (getenv "APPDATA")))
    (when (and profile appdata (file-equal-p "~" appdata))
      (if (file-equal-p (expand-file-name ".emacs.d" profile) user-emacs-directory)
          (setenv "HOME" profile)
        (display-warning
         'cm-windows
         (format "%s does not link to this configuration, so ~ stays %s; \
see docs/agent-guide/windows.md"
                 (expand-file-name ".emacs.d" profile) appdata))))))

(defun cm/windows-leave-program-folder ()
  "Start in the home folder when a shortcut started Emacs in its own.
The Start menu's shortcut sets Emacs's installation folder as the working
folder, where no file of the user's is."
  (when (string-prefix-p (expand-file-name (or (getenv "ProgramFiles") "C:/Program Files"))
                         (expand-file-name default-directory) t)
    (setq default-directory (file-name-as-directory (expand-file-name "~")))))

;; --- Programs ----------------------------------------------------------------

(defun cm/windows-unix-path (path)
  "Return PATH as Git for Windows' Unix programs write it: C:/a is /c/a."
  (let ((path (expand-file-name path)))
    (if (string-match "\\`\\([a-zA-Z]\\):" path)
        (concat "/" (downcase (match-string 1 path)) (substring path (match-end 0)))
      path)))

(defun cm/windows-path-with-first (path dirs)
  "Return PATH, a `;'-separated string, with the folders DIRS first.
A folder of DIRS that PATH holds already moves to the front."
  (let* ((native (lambda (dir)
                   (string-trim-right (subst-char-in-string ?/ ?\\ dir) "\\\\+")))
         (first (mapcar native dirs))
         (known (mapcar #'downcase first)))
    (string-join
     (append first
             (seq-remove (lambda (dir) (member (downcase (funcall native dir)) known))
                         (split-string path ";" t)))
     ";")))

(defun cm/windows-set-path ()
  "Find Git for Windows' Unix tools before Windows' programs of the same name.
Otherwise `bash' is WSL's, which runs in another file system, `find' and
`sort' are DOS's, and diff, grep and gzip are missing.  Windows' ssh stays
the first one: ~/.ssh/config is written for it.  MSYSTEM is set as Git Bash
sets it, so that its shells and scripts behave the same here."
  (if-let* ((git (executable-find "git"))
            (root (locate-dominating-file git "usr/bin/bash.exe")))
      (let* ((openssh (expand-file-name "System32/OpenSSH" (getenv "SystemRoot")))
             (path (cm/windows-path-with-first
                    (getenv "PATH")
                    (list openssh (expand-file-name "usr/bin" root)))))
        (unless (getenv "MSYSTEM")
          (setenv "MSYSTEM" (seq-find (lambda (name)
                                        (file-directory-p (expand-file-name (downcase name) root)))
                                      '("UCRT64" "CLANGARM64" "MINGW64"))))
        (setenv "PATH" path)
        (setq exec-path (append (mapcar #'expand-file-name (split-string path ";" t))
                                (list exec-directory))))
    (display-warning 'cm-windows "Git for Windows was not found; \
shell commands, diff, find and package installation need it")))

;; --- Tree-sitter grammars ----------------------------------------------------

(defun cm/windows--vcvars ()
  "Return the newest Visual C++'s x64 environment script, or nil without one."
  (let ((vswhere (expand-file-name "Microsoft Visual Studio/Installer/vswhere.exe"
                                   (getenv "ProgramFiles(x86)"))))
    (when-let* (((file-exists-p vswhere))
                (dir (car (process-lines
                           vswhere "-latest" "-products" "*" "-requires"
                           "Microsoft.VisualStudio.Component.VC.Tools.x86.x64"
                           "-property" "installationPath")))
                (script (expand-file-name "VC/Auxiliary/Build/vcvars64.bat" dir))
                ((file-exists-p script)))
      script)))

(defun cm/windows--grammar-script (vcvars library sources)
  "Return a batch script that builds LIBRARY from SOURCES with Visual C++.
VCVARS is the script that sets the compiler's environment."
  (concat "@echo off\r\n"
          (format "call \"%s\" >nul || exit /b 1\r\n" (subst-char-in-string ?/ ?\\ vcvars))
          (format "cl /nologo /LD /MT /O2 /utf-8 /I. %s /Fe:%s\r\n"
                  (mapconcat (lambda (file)
                               (concat (if (string-suffix-p ".cc" file) "/Tp" "/Tc") file))
                             sources " ")
                  library)))

(defun cm/windows-build-grammar (fn workdir out-dir lang source-dir cc c++)
  "Build a tree-sitter grammar with Visual C++ where there is no gcc.
Around advice for `treesit--build-grammar', which passes gcc's arguments:
FN is that function, and WORKDIR, OUT-DIR, LANG, SOURCE-DIR, CC and C++ its
arguments.  FN runs when a gcc is found or CC names a compiler."
  (let ((vcvars (and (not cc)
                     (not (seq-some #'executable-find '("cc" "gcc" "c99")))
                     (cm/windows--vcvars))))
    (if (not vcvars)
        (funcall fn workdir out-dir lang source-dir cc c++)
      (with-temp-buffer
        (setq default-directory
              (file-name-as-directory (expand-file-name (or source-dir "src") workdir)))
        (let* ((library (format "libtree-sitter-%s.dll" lang))
               (out-dir (file-name-as-directory
                         (if out-dir (expand-file-name out-dir)
                           (locate-user-emacs-file "tree-sitter"))))
               (installed (expand-file-name library out-dir))
               (old (concat installed ".old"))
               (script (cm/windows--grammar-script
                        vcvars library
                        (seq-filter #'file-exists-p '("parser.c" "scanner.c" "scanner.cc")))))
          (let ((coding-system-for-write 'utf-8-unix))
            (write-region script nil "cm-build.cmd" nil 'silent))
          (message "Compiling %s with Visual C++" library)
          (treesit--call-process-signal "cmd.exe" nil t nil "/c" ".\\cm-build.cmd")
          (make-directory out-dir t)
          ;; Windows does not overwrite a library that is in use, but lets it
          ;; be renamed.
          (when (file-exists-p installed) (rename-file installed old t))
          (copy-file library installed t t)
          (ignore-errors (delete-file old)))))))

;; --- Notifications -----------------------------------------------------------

(defvar cm/windows--notification nil
  "The notification on screen, which the next one replaces.")

(defun cm/windows--truncate (text width)
  "Return TEXT cut to at most WIDTH characters."
  (if (> (length text) width) (concat (substring text 0 (1- width)) "…") text))

(defun cm/windows-notify (title body)
  "Show a Windows notification with TITLE and BODY, in place of the last one.
Windows takes 63 characters of TITLE and 255 of BODY.  Clicking it does
nothing: Emacs is not told."
  (when cm/windows--notification
    (w32-notification-close cm/windows--notification))
  (setq cm/windows--notification
        (w32-notification-notify
         :tip "Emacs" :level 'info
         :title (cm/windows--truncate title 63)
         ;; An empty body shows no notification at all.
         :body (if (string-empty-p body) " " (cm/windows--truncate body 255)))))

;; --- Setup -------------------------------------------------------------------

(defun cm/windows-setup ()
  "Set up this Emacs for Windows; early-init.el calls it."
  (cm/windows-set-home)
  (cm/windows-leave-program-folder)
  (cm/windows-set-path)
  ;; New files are UTF-8 with LF line ends, as on the other machines; an
  ;; existing file keeps its own.
  (prefer-coding-system 'utf-8-unix)
  ;; No tiling window manager sizes the first window here.  In pixels, 140 by
  ;; 48 characters of the font fontaine sets: a size in characters is measured
  ;; in the font Emacs starts with, and a fraction of the screen on whichever
  ;; screen Emacs looks at, not always the window's.
  (push '(width . (text-pixels . 1540)) default-frame-alist)
  (push '(height . (text-pixels . 1152)) default-frame-alist)
  ;; Hand a program's output over as it comes, not after a 50 ms wait, and
  ;; give it a larger pipe than 4 KB.
  (setq w32-pipe-read-delay 0
        w32-pipe-buffer-size (* 64 1024))
  (with-eval-after-load 'treesit
    (advice-add 'treesit--build-grammar :around #'cm/windows-build-grammar)))

(provide 'cm-windows)
;;; cm-windows.el ends here
