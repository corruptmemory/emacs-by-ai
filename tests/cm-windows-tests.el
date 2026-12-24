;;; cm-windows-tests.el --- Tests for cm-windows.el  -*- lexical-binding: t; -*-
;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'cm-windows)

(ert-deftest cm/windows-path-with-first-puts-dirs-first ()
  (should (equal (cm/windows-path-with-first
                  "C:\\Windows\\system32;C:\\Go\\bin" '("C:/Git/usr/bin"))
                 "C:\\Git\\usr\\bin;C:\\Windows\\system32;C:\\Go\\bin")))

(ert-deftest cm/windows-path-with-first-moves-a-dir-already-there ()
  "A folder already on the path moves, whatever its case, slashes or ending."
  (should (equal (cm/windows-path-with-first
                  "C:\\Windows;c:\\git\\USR\\bin\;;C:\\Go" '("C:/Git/usr/bin"))
                 "C:\\Git\\usr\\bin;C:\\Windows;C:\\Go")))

(ert-deftest cm/windows-path-with-first-keeps-the-order-of-dirs ()
  (should (equal (cm/windows-path-with-first "C:\\a" '("C:/ssh" "C:/unix"))
                 "C:\\ssh;C:\\unix;C:\\a")))

(ert-deftest cm/windows-grammar-script-builds-c-and-c++-scanners ()
  (let ((c (cm/windows--grammar-script "C:/VS/vcvars64.bat" "x.dll" '("parser.c" "scanner.c")))
        (c++ (cm/windows--grammar-script "C:/VS/vcvars64.bat" "x.dll" '("parser.c" "scanner.cc"))))
    (should (string-search "call \"C:\\VS\\vcvars64.bat\"" c))
    (should (string-search "/Tcparser.c /Tcscanner.c" c))
    (should (string-search "/Tcparser.c /Tpscanner.cc" c++))
    (should (string-search "/Fe:x.dll" c))))

(ert-deftest cm/windows-unix-path-drops-the-colon ()
  (skip-unless (eq system-type 'windows-nt))
  (should (equal (cm/windows-unix-path "C:/Program Files/x") "/c/Program Files/x"))
  (should (equal (cm/windows-unix-path "d:\\projects\\y") "/d/projects/y")))

(ert-deftest cm/windows-truncate-keeps-short-text ()
  (should (equal (cm/windows--truncate "abc" 5) "abc"))
  (should (equal (length (cm/windows--truncate (make-string 100 ?x) 63)) 63)))

(ert-deftest cm/windows-set-keys-gives-the-pane-chords-back ()
  (let ((key-translation-map (make-sparse-keymap)))
    (cm/windows-set-keys)
    (pcase-dolist (`(,sent . ,meant) '(([M-f13] . [M-s-left]) ([M-f14] . [M-s-right])
                                       ([M-f15] . [M-s-up]) ([M-f16] . [M-s-down])))
      (should (equal (lookup-key key-translation-map sent) meant)))))

(ert-deftest cm/windows-follow-config-link-names-the-real-folder ()
  "Tested on the link Windows brings along: making one takes more rights."
  (skip-unless (eq system-type 'windows-nt))
  (let ((link (expand-file-name "../All Users" (getenv "USERPROFILE")))
        (real (file-name-as-directory (expand-file-name (getenv "ProgramData")))))
    (should (file-symlink-p link))
    (dolist (start (list link (file-name-as-directory link) real))
      (let ((user-emacs-directory start))
        (cm/windows-follow-config-link)
        (should (string-equal-ignore-case user-emacs-directory real))))))

;; Rex: the server is asked through `cm/windows--run', which tests replace.

(defmacro cm/windows-tests--with-rex (answers &rest body)
  "Run BODY with `cm/windows--run' answering from ANSWERS.
ANSWERS is an alist of (PROGRAM STATUS . OUTPUT).  The programs asked are
in `asked', the last one first."
  (declare (indent 1))
  `(let ((cm/windows--rex-command nil) (asked nil))
     (cl-letf (((symbol-function 'rexel--program) (lambda () "rex"))
               ((symbol-function 'message) #'ignore)
               ((symbol-function 'cm/windows--run)
                (lambda (command _seconds)
                  (push (car command) asked)
                  (cdr (assoc (car command) ,answers)))))
       ,@body)))

(ert-deftest cm/windows-rex-is-asked-directly-first ()
  (cm/windows-tests--with-rex '(("rex" 0 . "ok") ("ssh" 0 . "ok"))
    (should (equal (cm/windows-rex-local-endpoint) cm/windows-rex-endpoint))
    (should (equal asked '("rex")))
    (should (equal cm/windows--rex-command '("rex")))))

(ert-deftest cm/windows-rex-goes-through-ssh-when-refused ()
  "A server with administrator rights refuses this Emacs, and not sshd's shell."
  (cm/windows-tests--with-rex '(("rex" 1 . "permission denied") ("ssh" 0 . "ok"))
    (should (equal (cm/windows-rex-local-endpoint) cm/windows-rex-endpoint))
    (should (equal asked '("ssh" "rex")))
    (should (equal (car cm/windows--rex-command) "ssh"))
    (should (equal (last cm/windows--rex-command 2)
                   (list (concat (user-login-name) "@localhost") "rex")))
    (setq asked nil)
    (cm/windows-rex-local-endpoint)
    (should (equal asked '("ssh")))))

(ert-deftest cm/windows-rex-without-a-server-is-no-endpoint ()
  (cm/windows-tests--with-rex '(("rex" 1 . "no server") ("ssh" nil . ""))
    (should-not (cm/windows-rex-local-endpoint))
    (should-not cm/windows--rex-command)
    ;; The command that worked before stays, for a server that comes back.
    (setq cm/windows--rex-command '("rex"))
    (should-not (cm/windows-rex-local-endpoint))
    (should (equal cm/windows--rex-command '("rex")))))

(ert-deftest cm/windows-rex-open-leaves-other-servers-to-rexel ()
  (let ((cm/windows--rex-command '("rex")))
    (should-not (cm/windows-rex-open "http://127.0.0.1:7297"))))

(ert-deftest cm/windows-rex-json-asks-for-the-hosts-again ()
  "The list of hosts comes the way that this machine's server lets in."
  (cm/windows-tests--with-rex '(("ssh" 0 . "{\"hosts\":[]}"))
    (cl-letf (((symbol-function 'rexel--parse-json) #'identity))
      ;; No way in is known yet.
      (should-not (cm/windows-rex-json "hosts" "list" "--json"))
      (setq cm/windows--rex-command '("ssh" "me@localhost" "rex"))
      (should (equal (cm/windows-rex-json "hosts" "list" "--json") "{\"hosts\":[]}"))
      ;; `cm/windows-rex-local-endpoint' asks for the status itself.
      (should-not (cm/windows-rex-json "server" "status" "--json"))
      (should (equal asked '("ssh"))))))

(ert-deftest cm/windows-rex-json-says-why-there-is-no-list ()
  (cm/windows-tests--with-rex '(("ssh" 4 . "unreachable"))
    (let (said)
      (cl-letf (((symbol-function 'message)
                 (lambda (format &rest args) (push (apply #'format format args) said))))
        (setq cm/windows--rex-command '("ssh"))
        (should-not (cm/windows-rex-json "hosts" "list" "--json"))
        (should (string-match-p "unreachable" (car said)))))))

(ert-deftest cm/windows-rex-ssh-servers-have-stand-ins ()
  "rexel leaves out an ssh:// address here, so an http one stands for it."
  (require 'url-parse)
  (let* ((cm/windows--rex-ssh nil)
         (socket "ssh://me@laptop/run/rex/server.sock")
         (addresses (list socket "ssh://you@laptop:2222" "https://other" nil socket))
         (given (car (cm/windows-rex-stand-ins (list addresses)))))
    (pcase-let ((`(,a ,b ,c ,d ,e) given))
      (should (string-match-p "\\`http://laptop:[0-9]+\\'" a))
      (should (string-match-p "\\`http://laptop:[0-9]+\\'" b))
      (should-not (equal a b))
      (should (equal (list c d e) (list "https://other" nil a)))
      (should (equal (cdr (assoc a cm/windows--rex-ssh)) socket))
      ;; The same address keeps its stand-in: rexel finds a connection by it.
      (should (equal (cm/windows-rex-stand-ins (list (list socket))) (list (list a)))))))

(ert-deftest cm/windows-rex-open-runs-the-command-for-the-server ()
  (skip-unless (require 'rexel-ssh nil t))
  (let ((cm/windows--rex-command '("rex"))
        (cm/windows--rex-ssh '(("http://laptop:1" . "ssh://me@laptop/run/my rex.sock")
                               ("http://laptop:2" . "ssh://me@laptop:2222"))))
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest plist) (plist-get plist :command))))
      (should (equal (cm/windows-rex-open cm/windows-rex-endpoint)
                     '("rex" "--autostart=false" "__internal" "dial-stdio")))
      (should (equal (cm/windows-rex-open "http://laptop:1")
                     (append cm/windows--ssh
                             `("--" "ssh://me@laptop" "rex" "--autostart=false"
                               "--server" ,(shell-quote-argument "unix:///run/my rex.sock" t)
                               "__internal" "dial-stdio"))))
      (should (equal (cm/windows-rex-open "http://laptop:2")
                     (append cm/windows--ssh
                             '("--" "ssh://me@laptop:2222" "rex" "--autostart=false"
                               "__internal" "dial-stdio"))))
      (should-not (cm/windows-rex-open "http://laptop:3")))))

(ert-deftest cm/windows-run-gives-up-on-a-program-that-hangs ()
  "Windows' ssh can print why it was refused and then never end."
  (let* ((emacs (expand-file-name invocation-name invocation-directory))
         (began (float-time))
         (answer (cm/windows--run
                  (list emacs "-Q" "--batch" "--eval" "(progn (princ \"why\") (sleep-for 60))") 3)))
    (should-not (car answer))
    (should (< (- (float-time) began) 20)))
  (let* ((emacs (expand-file-name invocation-name invocation-directory))
         (answer (cm/windows--run (list emacs "-Q" "--batch" "--eval" "(princ \"hi\")") 30)))
    (should (equal answer '(0 . "hi")))))

(provide 'cm-windows-tests)
;;; cm-windows-tests.el ends here
