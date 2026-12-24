;;; cm-windows.el --- What this configuration needs on Windows  -*- lexical-binding: t; -*-
;;; Commentary:
;; early-init.el loads this file on Windows, before anything else runs, and
;; calls `cm/windows-setup'.  It gives the rest of the configuration the
;; ground it stands on elsewhere: `~' is the user's profile folder, Git for
;; Windows' Unix tools are found before Windows' own programs of the same
;; name, new files are UTF-8 with LF line ends, and tree-sitter grammars
;; build with Visual C++ where there is no gcc.  It also gives rexel a way to
;; this machine's Rex server, which listens on a named pipe, and Win+Alt+arrow
;; back, which Windows keeps for itself.
;; See docs/agent-guide/windows.md.
;;; Code:

(require 'seq)
(require 'subr-x)

(declare-function rexel--parse-json "rexel")
(declare-function rexel--program "rexel")
(declare-function rexel--ssh-split "rexel-ssh")
(declare-function url-generic-parse-url "url-parse")
(declare-function url-host "url-parse")
(declare-function websocket-inflight-input "websocket")
(declare-function websocket-ready-state "websocket")
(defvar tramp-default-method)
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

(defun cm/windows-follow-config-link ()
  "Make `user-emacs-directory' the configuration's real folder, not a link.
Windows looks up a file named through the link on the link's drive before it
gets to the real one, which takes two to three times as long, and startup
looks up thousands.  Every path made from the folder later is then short, too."
  (setq user-emacs-directory
        (file-truename (file-name-as-directory user-emacs-directory))))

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

;; --- Keys --------------------------------------------------------------------

(defconst cm/windows-pane-keys
  '(("M-<f13>" . "M-s-<left>") ("M-<f14>" . "M-s-<right>")
    ("M-<f15>" . "M-s-<up>") ("M-<f16>" . "M-s-<down>"))
  "The keys that arrive for Win+Alt+arrow, with the ones they stand for.
Windows snaps the window with that chord, so surviving-windows' keys.ahk
takes it in Emacs and sends these.")

(defun cm/windows-set-keys ()
  "Read `cm/windows-pane-keys' as the keys they stand for."
  (pcase-dolist (`(,sent . ,meant) cm/windows-pane-keys)
    (keymap-set key-translation-map sent meant)))

;; --- Rex ---------------------------------------------------------------------

;; Rex listens on a named pipe here, which Emacs cannot open.  `rex __internal
;; dial-stdio' joins its input and output to the server, so a process running
;; it serves rexel as a connection.  A server with administrator rights, as
;; both Windows systems ran until 2026-12-23, refuses an Emacs without them; run
;; through ssh to this machine, the command has the rights that sshd gives an
;; administrator's login.

(defconst cm/windows-rex-endpoint "http://rex"
  "The address that stands for this machine's Rex server in rexel.
It is never looked up: `cm/windows-rex-open' connects to it.")

(defconst cm/windows--ssh
  '("ssh" "-T" "-o" "BatchMode=yes" "-o" "ConnectTimeout=5" "-o" "LogLevel=ERROR")
  "The command, without a destination, of an ssh that asks nothing.")

(defvar cm/windows--rex-command nil
  "The command, a list, that last ran a `rex' the server let in, or nil.")

(defun cm/windows--run (command seconds)
  "Run COMMAND, a list, for at most SECONDS and return (STATUS . OUTPUT).
STATUS is its exit code, or nil when it did not start or was stopped."
  (with-temp-buffer
    (let ((default-directory (expand-file-name "~/"))
          (deadline (+ (float-time) seconds)))
      (condition-case err
          (let ((process (make-process :name "cm-windows-run" :buffer (current-buffer)
                                       :command command :connection-type 'pipe
                                       :noquery t :sentinel #'ignore)))
            (unwind-protect
                (progn
                  (while (and (process-live-p process) (< (float-time) deadline))
                    (accept-process-output process 0.05 nil t))
                  (while (accept-process-output process 0 nil t))
                  (cons (and (eq (process-status process) 'exit)
                             (process-exit-status process))
                        (string-trim (buffer-string))))
              (delete-process process)))
        (file-error (cons nil (error-message-string err)))))))

(defun cm/windows--rex-commands ()
  "Return the commands that may run a `rex' the server lets in, in order.
The one that last did comes first."
  (when-let* ((rex (rexel--program)))
    (seq-uniq
     (delq nil (list cm/windows--rex-command
                     (list rex)
                     (append cm/windows--ssh
                             (list (concat (user-login-name) "@localhost") "rex")))))))

(defun cm/windows-rex-local-endpoint ()
  "Return `cm/windows-rex-endpoint' if this machine's Rex server answers.
After-until advice for `rexel--local-endpoint', which finds only a server
that listens on TCP.  A message says why when the server lets no one in."
  (let* ((failures nil)
         (command (seq-find
                   (lambda (command)
                     (let ((answer (cm/windows--run
                                    (append command '("--autostart=false" "--timeout" "2s"
                                                      "server" "status"))
                                    8)))
                       (or (eql (car answer) 0)
                           (progn (push (format "%s: %s" (car command) (cdr answer)) failures)
                                  nil))))
                   (cm/windows--rex-commands))))
    ;; Without an answer the last command stays, for rexel to redial a server
    ;; that is starting again.
    (if command
        (progn (setq cm/windows--rex-command command)
               cm/windows-rex-endpoint)
      (when failures
        (message "No way to this machine's Rex server.  %s"
                 (string-join (nreverse failures) "; ")))
      nil)))

(defun cm/windows-rex-json (&rest args)
  "Return the JSON output of `rex' run with ARGS the way that works, or nil.
After-until advice for `rexel--rex-json', whose own `rex' a server with
administrator rights refuses.  It asks again for the list of hosts only:
`cm/windows-rex-local-endpoint' asks for the server's status itself."
  (when (and cm/windows--rex-command (equal (car args) "hosts"))
    (let ((answer (cm/windows--run
                   (append cm/windows--rex-command '("--autostart=false" "--timeout" "2s") args)
                   8)))
      (if (eql (car answer) 0)
          (rexel--parse-json (cdr answer))
        (message "Rex did not list the other machines: %s" (cdr answer))
        nil))))

;; rexel reaches a server at an ssh:// address through a Unix socket that ssh
;; forwards.  Emacs can open none here, so rexel leaves such an address out.
;; An http address, which rexel keeps, stands for it in rexel, and the
;; connection is an ssh running `dial-stdio' on that machine.

(defvar cm/windows--rex-ssh nil
  "Alist from the stand-in of an ssh:// address in rexel to that address.")

(defun cm/windows-rex-stand-ins (args)
  "Return ARGS, a list of one list of addresses, with stand-ins for ssh:// ones.
Filter-args advice for `rexel--endpoints'.  A stand-in has the address's
host, by which rexel knows the machine of a TRAMP directory, and a port of
its own."
  (list (mapcar
         (lambda (address)
           (cond
            ((not (and (stringp address) (string-prefix-p "ssh://" address))) address)
            ((car (rassoc address cm/windows--rex-ssh)))
            (t (let ((stand-in (format "http://%s:%d"
                                       (url-host (url-generic-parse-url address))
                                       (1+ (length cm/windows--rex-ssh)))))
                 (push (cons stand-in address) cm/windows--rex-ssh)
                 stand-in))))
         (car args))))

(defun cm/windows--rex-dial-command (endpoint)
  "Return the command that joins its input and output to the server ENDPOINT.
Return nil for a server that rexel can connect to itself."
  (if (equal endpoint cm/windows-rex-endpoint)
      (append (or cm/windows--rex-command
                  (error "This machine's Rex server was not found"))
              '("--autostart=false" "__internal" "dial-stdio"))
    (when-let* ((address (cdr (assoc endpoint cm/windows--rex-ssh))))
      (pcase-let ((`(,destination . ,socket) (rexel--ssh-split address)))
        (append cm/windows--ssh
                (list "--" destination "rex" "--autostart=false")
                (and socket
                     (list "--server" (shell-quote-argument (concat "unix://" socket) t)))
                '("__internal" "dial-stdio"))))))

(defun cm/windows-rex-open (endpoint)
  "Return a process connected to the Rex server ENDPOINT, or nil.
Before-until advice for `rexel--open-network', which connects to the
servers that `cm/windows--rex-dial-command' has no command for."
  (when-let* ((command (cm/windows--rex-dial-command endpoint)))
    (let* ((default-directory (expand-file-name "~/"))
           (process (make-process :name "rexel rex" :buffer nil :command command
                                  :connection-type 'pipe :coding 'binary :noquery t)))
      ;; rexel gives the process its own sentinel first.
      (run-at-time 0 nil
                   (lambda ()
                     (add-function :before (process-sentinel process)
                                   #'cm/windows--rex-log-failure)))
      process)))

(defun cm/windows--rex-log-failure (process _change)
  "Log what PROCESS said when it ended without reaching a Rex server.
rexel names the server it cannot reach; the reason goes to *Messages* only,
as rexel keeps trying.  It came as output, not through `:stderr', which
would cost a second one of the 32 processes Emacs can have on Windows."
  (when-let* (((not (process-live-p process)))
              (ws (process-get process :websocket))
              ((eq (websocket-ready-state ws) 'connecting))
              (said (websocket-inflight-input ws)))
    (let ((inhibit-message t))
      (message "rexel: %s" (string-trim (decode-coding-string said 'utf-8))))))

;; --- Agent links -------------------------------------------------------------

;; The shared code needs nothing more here.  What differs on Windows is the
;; agent's side: docs/agent-guide/windows.md, "Agent links".

(defvar cm/windows-agent-links t
  "Non-nil means agent links are offered on Windows.")

;; --- mise --------------------------------------------------------------------

;; To be filled in on Windows.  init.el turns `global-mise-mode' on wherever it
;; finds mise, except here while this is nil: nobody has tried it on Windows,
;; and mise's shims, on the user's PATH, already find the tools a project pins.
;; docs/agent-guide/windows.md, "mise", lists what to check.

(defvar cm/windows-mise nil
  "Non-nil means `global-mise-mode' is turned on on Windows.
init.el reads it at startup, so set it in local-settings.el.")

;; --- Setup -------------------------------------------------------------------

(defun cm/windows-setup ()
  "Set up this Emacs for Windows; early-init.el calls it."
  (cm/windows-set-home)
  (cm/windows-follow-config-link)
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
  (cm/windows-set-keys)
  ;; Hand a program's output over as it comes, not after a 50 ms wait, and
  ;; give it a larger pipe than 4 KB.
  (setq w32-pipe-read-delay 0
        w32-pipe-buffer-size (* 64 1024))
  ;; TRAMP's ssh and scp methods hang here; sshx works.  A terminal on
  ;; another machine names its directory with this method.
  (setq tramp-default-method "sshx")
  (with-eval-after-load 'treesit
    (advice-add 'treesit--build-grammar :around #'cm/windows-build-grammar))
  (with-eval-after-load 'rexel
    (advice-add 'rexel--local-endpoint :after-until #'cm/windows-rex-local-endpoint)
    (advice-add 'rexel--rex-json :after-until #'cm/windows-rex-json)
    (advice-add 'rexel--endpoints :filter-args #'cm/windows-rex-stand-ins)
    (advice-add 'rexel--open-network :before-until #'cm/windows-rex-open)))

(provide 'cm-windows)
;;; cm-windows.el ends here
