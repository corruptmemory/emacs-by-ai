;;; cm-agent-link-tests.el --- Tests for cm-agent-link  -*- lexical-binding: t; -*-
;;; Code:
(require 'ert)
(require 'cl-lib)
(require 'cm-agent-link)

(defvar rexel-client-label)

(defvar cm/agent-link-test--timers nil
  "Fake timers made by `run-at-time' during a test, each (SECONDS REPEAT FUNCTION).")

(defvar cm/agent-link-test--now 1000.0
  "The time `cm/agent-link--now' reports during a test.")

(defmacro cm/agent-link-test--with (&rest body)
  "Run BODY with no links, empty stores, a private registry and a stub adapter."
  (declare (indent 0))
  `(let ((cm/agent-link--links nil)
         (cm/agent-link--current nil)
         (cm/agent-link--closed-tokens (make-hash-table :test #'equal))
         (cm/agent-link--pages (make-hash-table :test #'equal))
         (cm/agent-link--stages (make-hash-table :test #'equal))
         (cm/agent-link--actions (copy-sequence cm/agent-link--actions))
         (cm/agent-link-changed-hook nil)
         (cm/agent-link--timer nil)
         (cm/agent-link--checking nil)
         (cm/agent-link-test--timers nil)
         (cm/agent-link-test--now 1000.0))
     (cl-letf (((symbol-function 'cm/agent-link--now)
                (lambda () cm/agent-link-test--now))
               ((symbol-function 'run-at-time)
                (lambda (secs repeat fn &rest _)
                  (let ((timer (list secs repeat fn)))
                    (push timer cm/agent-link-test--timers)
                    timer)))
               ((symbol-function 'cancel-timer)
                (lambda (timer)
                  (setq cm/agent-link-test--timers
                        (delq timer cm/agent-link-test--timers))))
               ((symbol-function 'cm/agent-link--redial)
                (lambda (_host) nil))
               ((symbol-function 'cm/agent-link--connected-p) (lambda (_host) t))
               ((symbol-function 'cm/agent-link--request)
                (lambda (&rest _) (error "No Rex server in tests")))
               ((symbol-function 'cm/agent-link--block-location)
                (lambda (&optional _buffer) nil)))
       ,@body)))

(defun cm/agent-link-test--call (name args &optional block-id)
  "Dispatch the action emacs.NAME with ARGS, as called from BLOCK-ID."
  (let ((full (concat "emacs." name)))
    (cm/agent-link--dispatch
     full args `((host . nil) (buffer . nil) (session_id . nil)
                 (block_id . ,block-id) (origin . "cli") (requester . nil)))))

(defun cm/agent-link-test--code (result)
  "Return the error code of RESULT, or nil when it is no error."
  (alist-get 'code (alist-get 'error result)))

(defun cm/agent-link-test--token (link)
  "Return the token argument of LINK."
  (cons 'token (cm/agent-link-token link)))

(ert-deftest cm/agent-link-label-format ()
  (let ((label (cm/agent-link-label)))
    (should (string-match-p "\\`emacs-[0-9]+@.+\\'" label))
    (should (string-prefix-p (format "emacs-%d@" (emacs-pid)) label))))

(ert-deftest cm/agent-link-token-shape ()
  (let ((a (cm/agent-link--new-token))
        (b (cm/agent-link--new-token)))
    (should (string-match-p "\\`[0-9a-f]\\{32\\}\\'" a))
    (should (string-match-p "\\`[0-9a-f]\\{32\\}\\'" b))
    (should-not (equal a b))))

(ert-deftest cm/agent-link-token-without-urandom ()
  "Without /dev/urandom, as on Windows, every token has fresh entropy."
  (let ((readable (symbol-function 'file-readable-p))
        (random (symbol-function 'random))
        (seeds 0)
        tokens)
    (cl-letf (((symbol-function 'file-readable-p)
               (lambda (file) (and (not (equal file "/dev/urandom"))
                                   (funcall readable file))))
              ((symbol-function 'random)
               (lambda (&optional limit)
                 (when (eq limit t) (cl-incf seeds))
                 (funcall random limit))))
      (dotimes (_ 50) (push (cm/agent-link--new-token) tokens)))
    (should (= 50 (length (seq-uniq tokens))))
    (should (seq-every-p (lambda (token) (string-match-p "\\`[0-9a-f]\\{32\\}\\'" token))
                         tokens))
    ;; A seed holds at most 32 bits of the system's entropy; a token is 128.
    (should (>= seeds (* 50 4)))))

(ert-deftest cm/agent-link-add-reuses-and-names ()
  (cm/agent-link-test--with
    (let* ((runs 0)
           (_ (add-hook 'cm/agent-link-changed-hook (lambda () (cl-incf runs))))
           (a (cm/agent-link--add nil "s1" "b1" "x"))
           (a2 (cm/agent-link--add nil "s1" "b1" "x"))
           (b (cm/agent-link--add nil "s1" "b2" "x"))
           (c (cm/agent-link--add nil "s2" "b3" "x")))
      (should (eq a a2))
      (should (equal (cm/agent-link-name a) "x"))
      (should (equal (cm/agent-link-name b) "x:2"))
      (should (equal (cm/agent-link-name c) "x:3"))
      (should (eq (cm/agent-link-state a) 'pending))
      (should (eq (cm/agent-link-state b) 'pending))
      (should (equal (cm/agent-link-block-id b) "b2"))
      (should (equal (cm/agent-link-session-id c) "s2"))
      (should-not (equal (cm/agent-link-token a) (cm/agent-link-token b)))
      (should (= (length cm/agent-link--links) 3))
      (should (= runs 3)))))

(ert-deftest cm/agent-link-dispatch-token-checks ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link--add nil "s1" "b1" "x"))
          (gone (cm/agent-link--add nil "s1" "b2" "y")))
      (cm/agent-link--remove gone)
      (should (equal (cm/agent-link-test--code
                      (cm/agent-link-test--call "link.ping" '((token . "nope"))))
                     "no_link"))
      (should (equal (cm/agent-link-test--code
                      (cm/agent-link-test--call "link.ping" nil))
                     "no_link"))
      (should (equal (cm/agent-link-test--code
                      (cm/agent-link-test--call
                       "link.ping" (list (cm/agent-link-test--token gone))))
                     "link_closed"))
      (should (equal (cm/agent-link-test--code
                      (cm/agent-link-test--call
                       "link.ping" (list (cm/agent-link-test--token link)) "b9"))
                     "wrong_block"))
      (let ((result (cm/agent-link-test--call
                     "link.ping" (list (cm/agent-link-test--token link)))))
        (should-not (cm/agent-link-test--code result))
        (should (eq (alist-get 'ok result) t)))
      (let ((result (cm/agent-link-test--call
                     "link.ping" (list (cm/agent-link-test--token link)) "b1")))
        (should-not (cm/agent-link-test--code result))))))

(ert-deftest cm/agent-link-accept-confirms ()
  (cm/agent-link-test--with
    (let* ((link (cm/agent-link--add nil "s1" "b1" "x"))
           (result (cl-letf (((symbol-function 'cm/agent-link--check) #'ignore))
                     (cm/agent-link-test--call
                      "link.accept" (list (cm/agent-link-test--token link)) "b1"))))
      (should (eq (cm/agent-link-state link) 'ok))
      (should (equal (alist-get 'emacs result) (cm/agent-link-label)))
      (should (equal (alist-get 'host result) (system-name)))
      (should (assq 'project_root result))
      (should (vectorp (alist-get 'actions result)))
      (should (seq-contains-p (alist-get 'actions result) "emacs.link.ping"))
      (should (json-serialize result)))))

(ert-deftest cm/agent-link-close-removes ()
  (cm/agent-link-test--with
    (let* ((link (cm/agent-link--add nil "s1" "b1" "x"))
           (token (list (cm/agent-link-test--token link)))
           (messages nil))
      (setq cm/agent-link--current link)
      (cl-letf (((symbol-function 'message)
                 (lambda (fmt &rest args) (push (apply #'format fmt args) messages))))
        (should (equal (cm/agent-link-test--call "link.close" token)
                       '((closed . t)))))
      (should-not (memq link cm/agent-link--links))
      (should-not cm/agent-link--current)
      (should (seq-some (lambda (m) (string-search "x" m)) messages))
      (should (equal (cm/agent-link-test--code
                      (cm/agent-link-test--call "link.ping" token))
                     "link_closed")))))

(ert-deftest cm/agent-link-error-becomes-result ()
  (cm/agent-link-test--with
    (cm/agent-link-define-action
     "test.app-error" "App error" "Signal an application error." nil nil
     (lambda (_link _args) (cm/agent-link-error "stale_buffer" "x %d" 1)))
    (cm/agent-link-define-action
     "test.plain-error" "Plain error" "Signal a plain error." nil nil
     (lambda (_link _args) (error "Boom")))
    (let ((token (list (cm/agent-link-test--token
                        (cm/agent-link--add nil "s1" "b1" "x")))))
      (should (equal (cm/agent-link-test--call "test.app-error" token)
                     '((error (code . "stale_buffer") (message . "x 1")))))
      (let ((result (cm/agent-link-test--call "test.plain-error" token)))
        (should (equal (cm/agent-link-test--code result) "failed"))
        (should (string-search "Boom" (alist-get 'message
                                                 (alist-get 'error result))))))))

(ert-deftest cm/agent-link-bad-result ()
  (cm/agent-link-test--with
    (cm/agent-link-define-action
     "test.strings" "Strings" "Return a list of strings." nil nil
     (lambda (_link _args) (list "a" "b")))
    (let ((token (list (cm/agent-link-test--token
                        (cm/agent-link--add nil "s1" "b1" "x")))))
      (should (equal (cm/agent-link-test--code
                      (cm/agent-link-test--call "test.strings" token))
                     "bad_result")))))

(defun cm/agent-link-test--big-text ()
  "Return text whose result ((text . TEXT)) is 300000 bytes of JSON.
The JSON has \"é😀\" across each 98304-byte page boundary."
  (let ((pieces nil)
        (pos 9))                        ; {"text":" comes first
    (dolist (boundary '(98304 196608 294912))
      (push (make-string (- boundary 3 pos) ?a) pieces)
      (push "é😀" pieces)               ; 2 + 4 bytes from BOUNDARY - 3
      (setq pos (+ boundary 3)))
    (push (make-string (- 300000 2 pos) ?a) pieces)
    (apply #'concat (nreverse pieces))))

(ert-deftest cm/agent-link-paging-roundtrip ()
  (cm/agent-link-test--with
    (let* ((text (cm/agent-link-test--big-text))
           (big `((text . ,text)))
           (token (cm/agent-link-test--token
                   (cm/agent-link--add nil "s1" "b1" "x"))))
      (should (= (string-bytes (encode-coding-string (json-serialize big) 'utf-8))
                 300000))
      (cm/agent-link-define-action "test.big" "Big" "Return a big result." nil nil
                                   (lambda (_link _args) big))
      (let* ((result (cm/agent-link-test--call "test.big" (list token)))
             (paged (alist-get 'paged result))
             (id (alist-get 'id paged))
             (bytes nil))
        (should (stringp id))
        (should (= (alist-get 'pages paged) 4))
        (should (= (alist-get 'bytes paged) 300000))
        (dotimes (i 4)
          (let ((page (cm/agent-link-test--call
                       "page" `(,token (id . ,id) (index . ,i)))))
            (should-not (cm/agent-link-test--code page))
            (should (= (alist-get 'index page) i))
            (should (= (alist-get 'pages page) 4))
            (push (base64-decode-string (alist-get 'data page)) bytes)))
        (should (equal (json-parse-string
                        (decode-coding-string (apply #'concat (nreverse bytes))
                                              'utf-8)
                        :object-type 'alist)
                       big))))))

(ert-deftest cm/agent-link-page-unknown ()
  (cm/agent-link-test--with
    (let ((token (cm/agent-link-test--token
                  (cm/agent-link--add nil "s1" "b1" "x"))))
      (should (equal (cm/agent-link-test--code
                      (cm/agent-link-test--call
                       "page" `(,token (id . "nope") (index . 0))))
                     "unknown_page")))))

(ert-deftest cm/agent-link-stage-roundtrip ()
  (cm/agent-link-test--with
    (let* ((text "héllo\r\nwörld 😀\rünïcode ✓ done\r\n")
           (bytes (encode-coding-string text 'utf-8-unix))
           ;; Byte 2 splits é, byte 17 splits 😀.
           (pieces (list (substring bytes 0 2) (substring bytes 2 17)
                         (substring bytes 17)))
           (token (cm/agent-link-test--token
                   (cm/agent-link--add nil "s1" "b1" "x")))
           (received nil))
      (cm/agent-link-define-action "test.echo" "Echo" "Keep the arguments." nil nil
                                   (lambda (_link args) (setq received args)
                                     '((ok . t))))
      (let ((total 0))
        (dolist (i '(0 2 1))
          (let ((result (cm/agent-link-test--call
                         "stage" `(,token (id . "st1") (index . ,i)
                                          (data . ,(base64-encode-string
                                                    (nth i pieces) t))))))
            (cl-incf total (length (nth i pieces)))
            (should (equal result `((staged . ,total)))))))
      (should (equal (cm/agent-link-test--call
                      "test.echo" `(,token (staged . "st1") (buffer . "b")))
                     '((ok . t))))
      (should (equal (alist-get 'text received) text))
      (should (equal (alist-get 'buffer received) "b"))
      (should-not (assq 'staged received))
      (should (equal (cm/agent-link-test--code
                      (cm/agent-link-test--call
                       "test.echo" `(,token (staged . "nope"))))
                     "unknown_stage")))))

(ert-deftest cm/agent-link-store-expiry ()
  (cm/agent-link-test--with
    (let* ((now 1000.0)
           (token (cm/agent-link-test--token
                   (cm/agent-link--add nil "s1" "b1" "x")))
           (big `((text . ,(make-string 140000 ?a))))
           (page-id nil))
      (cm/agent-link-define-action "test.big" "Big" "Return a big result." nil nil
                                   (lambda (_link _args) big))
      (cm/agent-link-define-action "test.echo" "Echo" "Answer ok." nil nil
                                   (lambda (_link _args) '((ok . t))))
      (cl-letf (((symbol-function 'cm/agent-link--now) (lambda () now)))
        (setq page-id (alist-get 'id (alist-get 'paged (cm/agent-link-test--call
                                                        "test.big" (list token)))))
        (cm/agent-link-test--call
         "stage" `(,token (id . "st1") (index . 0)
                          (data . ,(base64-encode-string "abc" t))))
        (setq now 1299.0)
        (should-not (cm/agent-link-test--code
                     (cm/agent-link-test--call
                      "page" `(,token (id . ,page-id) (index . 0)))))
        (setq now 1301.0)
        (should (equal (cm/agent-link-test--code
                        (cm/agent-link-test--call
                         "page" `(,token (id . ,page-id) (index . 0))))
                       "unknown_page"))
        (should (equal (cm/agent-link-test--code
                        (cm/agent-link-test--call
                         "test.echo" `(,token (staged . "st1"))))
                       "unknown_stage"))
        (should (zerop (hash-table-count cm/agent-link--pages)))
        (should (zerop (hash-table-count cm/agent-link--stages)))))))

(ert-deftest cm/agent-link-successful-call-marks-ok ()
  (cm/agent-link-test--with
    (cm/agent-link-define-action "test.echo" "Echo" "Answer ok." nil nil
                                 (lambda (_link _args) '((ok . t))))
    (let* ((runs 0)
           (link (cm/agent-link--add nil "s1" "b1" "x"))
           (idle (cm/agent-link--add nil "s1" "b2" "y")))
      (setf (cm/agent-link-state link) 'retrying
            (cm/agent-link-failures link) 3
            (cm/agent-link-reason link) "server unreachable"
            (cm/agent-link-state idle) 'idle)
      (add-hook 'cm/agent-link-changed-hook (lambda () (cl-incf runs)))
      (cm/agent-link-test--call "test.echo" (list (cm/agent-link-test--token link)))
      (should (eq (cm/agent-link-state link) 'ok))
      (should (zerop (cm/agent-link-failures link)))
      (should-not (cm/agent-link-reason link))
      (should (= runs 1))
      (cm/agent-link-test--call "test.echo" (list (cm/agent-link-test--token idle)))
      (should (eq (cm/agent-link-state idle) 'idle)))))

(ert-deftest cm/agent-link-error-call-marks-ok ()
  (cm/agent-link-test--with
    (cm/agent-link-define-action
     "test.app-error" "App error" "Signal an application error." nil nil
     (lambda (_link _args) (cm/agent-link-error "stale_buffer" "Stale")))
    (let ((link (cm/agent-link--add nil "s1" "b1" "x"))
          (other (cm/agent-link--add nil "s1" "b2" "y")))
      (setf (cm/agent-link-state link) 'retrying
            (cm/agent-link-failures link) 2
            (cm/agent-link-state other) 'retrying)
      (should (equal (cm/agent-link-test--code
                      (cm/agent-link-test--call
                       "test.app-error" (list (cm/agent-link-test--token link))))
                     "stale_buffer"))
      (should (eq (cm/agent-link-state link) 'ok))
      (should (zerop (cm/agent-link-failures link)))
      ;; A call failing the block check proves nothing about the link.
      (should (equal (cm/agent-link-test--code
                      (cm/agent-link-test--call
                       "test.app-error" (list (cm/agent-link-test--token other))
                       "b9"))
                     "wrong_block"))
      (should (eq (cm/agent-link-state other) 'retrying)))))

(ert-deftest cm/agent-link-install-defines-actions ()
  "Installing labels this Emacs and defines every action of the registry."
  (cm/agent-link-test--with
    (let ((rexel-client-label nil)
          (defined nil))
      (cl-letf (((symbol-function 'rexel-define-action)
                 (lambda (name function &rest properties)
                   (push (cons name (cons function properties)) defined))))
        (cl-letf (((symbol-function 'cm/agent-link-available-p) (lambda () nil)))
          (should-not (cm/agent-link-install))
          (should-not rexel-client-label)
          (should-not defined))
        (cl-letf (((symbol-function 'cm/agent-link-available-p) (lambda () t)))
          (should (cm/agent-link-install))))
      (should (equal rexel-client-label (cm/agent-link-label)))
      (should (equal (mapcar #'car (reverse defined))
                     (mapcar (lambda (action) (plist-get action :name))
                             cm/agent-link--actions)))
      (pcase-let ((`(,function . ,properties)
                   (alist-get "emacs.link.ping" defined nil nil #'equal)))
        (should (equal (plist-get properties :title) "Check a link"))
        (should (plist-get properties :description))
        (should (equal (alist-get 'required (plist-get properties :args)) ["token"]))
        (should (json-serialize (plist-get properties :args)))
        (should (equal (cm/agent-link-test--code
                        (funcall function '((token . "nope")) '((block_id . nil))))
                       "no_link"))))))

(ert-deftest cm/agent-link-available-needs-define-action ()
  "Links need `rexel-define-action', which came with rexel 0.8.0."
  (cl-letf (((symbol-function 'featurep) (lambda (&rest _) t))
            ((symbol-function 'cm/agent-link-supported-p) (lambda () t)))
    (cl-letf (((symbol-function 'rexel-define-action) nil))
      (should-not (cm/agent-link-available-p)))
    (cl-letf (((symbol-function 'rexel-define-action) #'ignore))
      (should (cm/agent-link-available-p))
      (cl-letf (((symbol-function 'cm/agent-link-supported-p) (lambda () nil)))
        (should-not (cm/agent-link-available-p))))))

(ert-deftest cm/agent-link-supported-on-windows-once-switched-on ()
  "Windows has links only with `cm/windows-agent-links'; other systems always."
  (let ((system-type 'windows-nt))
    (dlet ((cm/windows-agent-links nil))
      (should-not (cm/agent-link-supported-p)))
    (dlet ((cm/windows-agent-links t))
      (should (cm/agent-link-supported-p))))
  (let ((system-type 'gnu/linux))
    (dlet ((cm/windows-agent-links nil))
      (should (cm/agent-link-supported-p)))))

(ert-deftest cm/agent-link-connected-p-asks-rexel ()
  "The local server is the host nil, which is no different from a label."
  (cl-letf (((symbol-function 'rexel-connected-hosts) (lambda () '("laptop"))))
    (should (eq (cm/agent-link--connected-p "laptop") t))
    (should-not (cm/agent-link--connected-p nil))
    (should-not (cm/agent-link--connected-p "desktop")))
  (cl-letf (((symbol-function 'rexel-connected-hosts) (lambda () '(nil))))
    (should (eq (cm/agent-link--connected-p nil) t))))

(ert-deftest cm/agent-link-block-location-needs-a-server ()
  "A block whose connection closed is no block of this machine's server.
`rexel-host' returns nil for both."
  (cl-letf (((symbol-function 'rexel-block-id) (lambda (&optional _b) "b1"))
            ((symbol-function 'rexel-session-id) (lambda (&optional _b) "s1"))
            ((symbol-function 'rexel-host) (lambda (&optional _b) nil)))
    (cl-letf (((symbol-function 'rexel-attached-p)
               (lambda (host sid) (and (null host) (equal sid "s1")))))
      (should (equal (cm/agent-link--block-location) '(nil "s1" "b1"))))
    (cl-letf (((symbol-function 'rexel-attached-p) #'ignore))
      (should-not (cm/agent-link--block-location))))
  (cl-letf (((symbol-function 'rexel-block-id) #'ignore))
    (should-not (cm/agent-link--block-location))))

;; --- Health and mode line ---------------------------------------------------

(defun cm/agent-link-test--link (&optional host)
  "Add a link named emacs-again on HOST and return it."
  (cm/agent-link--add host "s1" "b1" "emacs-again"))

(defun cm/agent-link-test--answers (program)
  "Return a request stub answering with PROGRAM, a (RESULT . ERR)."
  (lambda (_host method payload callback)
    (should (equal method "block.method"))
    (should (equal (alist-get 'method payload) "program_status"))
    (funcall callback (car program) (cdr program))))

(defconst cm/agent-link-test--claude
  '((records . [((app . "claude-code") (state . "working") (kind . "agent"))])))

(ert-deftest cm/agent-link-program-state-shapes ()
  (should (equal (cm/agent-link--program-state cm/agent-link-test--claude)
                 "claude-code: working"))
  (should (equal (cm/agent-link--program-state
                  '((records . [((id . "x") (record . ((app . "codex") (state . "idle"))))])))
                 "codex: idle"))
  (should (equal (cm/agent-link--program-state '((records . [((app . "codex"))])))
                 "codex"))
  (should-not (cm/agent-link--program-state '((records . []))))
  (should-not (cm/agent-link--program-state '((records . [((state . "idle"))]))))
  (should-not (cm/agent-link--program-state nil)))

(ert-deftest cm/agent-link-check-ok ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link)))
      (setf (cm/agent-link-failures link) 2 (cm/agent-link-state link) 'retrying)
      (cl-letf (((symbol-function 'cm/agent-link--request)
                 (cm/agent-link-test--answers (cons cm/agent-link-test--claude nil))))
        (cm/agent-link--check link))
      (should (eq (cm/agent-link-state link) 'ok))
      (should (= (cm/agent-link-failures link) 0))
      (should (string-prefix-p "claude-code: " (cm/agent-link-program link)))
      (should-not cm/agent-link--checking)
      (should (equal (length cm/agent-link-test--timers) 1)))))

(ert-deftest cm/agent-link-check-one-program-status-request ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link "laptop")) calls)
      (cl-letf (((symbol-function 'cm/agent-link--request)
                 (lambda (&rest args) (push args calls)
                   (funcall (nth 3 args) cm/agent-link-test--claude nil))))
        (cm/agent-link--check link))
      (should (= (length calls) 1))
      (pcase-let ((`(,host ,method ,payload ,_cb) (car calls)))
        (should (equal host "laptop"))
        (should (equal method "block.method"))
        (should (equal payload '((session_id . "s1") (block_id . "b1")
                                 (method . "program_status"))))))))

;; Accept checks at once, so the agent's program is known before the
;; first tick; `cm/agent-push' asks only while it is unknown.
(ert-deftest cm/agent-link-accept-checks-health ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link)) (calls 0))
      (cl-letf (((symbol-function 'cm/agent-link--request)
                 (lambda (&rest args) (cl-incf calls)
                   (funcall (nth 3 args) cm/agent-link-test--claude nil))))
        (cm/agent-link-test--call
         "link.accept" (list (cm/agent-link-test--token link)) "b1"))
      (should (= calls 1))
      (should (eq (cm/agent-link-state link) 'ok))
      (should (equal (cm/agent-link-program link) "claude-code: working"))
      (should-not (cm/agent-link-next-check link)))))

(ert-deftest cm/agent-link-accept-skips-check-in-flight ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link)) (calls 0))
      (push link cm/agent-link--checking)
      (cl-letf (((symbol-function 'cm/agent-link--request)
                 (lambda (&rest _) (cl-incf calls))))
        (cm/agent-link-test--call
         "link.accept" (list (cm/agent-link-test--token link)) "b1"))
      (should (= calls 0))
      (should (eq (cm/agent-link-state link) 'ok)))))

(ert-deftest cm/agent-link-check-idle ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link)))
      (cl-letf (((symbol-function 'cm/agent-link--request)
                 (cm/agent-link-test--answers '(((records . []))))))
        (cm/agent-link--check link))
      (should (eq (cm/agent-link-state link) 'idle))
      (should (equal (cm/agent-link-reason link) "no agent running"))
      (should-not (cm/agent-link-program link))
      ;; An agent reporting again turns it ok.
      (cl-letf (((symbol-function 'cm/agent-link--request)
                 (cm/agent-link-test--answers (cons cm/agent-link-test--claude nil))))
        (cm/agent-link--check link))
      (should (eq (cm/agent-link-state link) 'ok))
      (should-not (cm/agent-link-reason link)))))

(ert-deftest cm/agent-link-check-terminal-closed ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link)))
      (cl-letf (((symbol-function 'cm/agent-link--request)
                 (cm/agent-link-test--answers
                  '(nil . ((code . "not_found") (message . "gone"))))))
        (cm/agent-link--check link))
      (should (eq (cm/agent-link-state link) 'broken))
      (should (equal (cm/agent-link-reason link) "terminal closed"))
      (should (= (cm/agent-link-failures link) 0))
      ;; Another error counts as a failure instead.
      (let ((other (cm/agent-link--add nil "s1" "b2" "other")))
        (cl-letf (((symbol-function 'cm/agent-link--request)
                   (cm/agent-link-test--answers
                    '(nil . ((code . "conflict") (message . "not attached"))))))
          (cm/agent-link--check other))
        (should (eq (cm/agent-link-state other) 'retrying))
        (should (= (cm/agent-link-failures other) 1))))))

(ert-deftest cm/agent-link-check-closed-codes ()
  "A gone block and a gone session both read as a closed terminal."
  (cm/agent-link-test--with
    (dolist (code '("not_found" "session_not_found"))
      (let ((link (cm/agent-link--add nil "s1" code code))
            (redials 0))
        (cl-letf (((symbol-function 'cm/agent-link--request)
                   (cm/agent-link-test--answers
                    `(nil . ((code . ,code) (message . "gone")))))
                  ((symbol-function 'cm/agent-link--redial)
                   (lambda (_host) (cl-incf redials))))
          (cm/agent-link--check link))
        (should (eq (cm/agent-link-state link) 'broken))
        (should (equal (cm/agent-link-reason link) "terminal closed"))
        (should (= (cm/agent-link-failures link) 0))
        (should (= redials 0))))))

(ert-deftest cm/agent-link-check-broken-does-not-redial ()
  "A broken link's check counts the failure but dials nothing."
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link))
          (redials 0))
      (setf (cm/agent-link-state link) 'broken
            (cm/agent-link-reason link) "unreachable"
            (cm/agent-link-failures link) 6)
      (cl-letf (((symbol-function 'cm/agent-link--connected-p) (lambda (_host) nil))
                ((symbol-function 'cm/agent-link--redial)
                 (lambda (_host) (cl-incf redials))))
        (cm/agent-link--check link))
      (should (= redials 0))
      (should (eq (cm/agent-link-state link) 'broken))
      (should (= (- (cm/agent-link-next-check link) cm/agent-link-test--now) 60)))))

(ert-deftest cm/agent-link-redial-is-quiet ()
  "The redial connects to the link's server, its messages out of the echo area."
  (let (calls)
    (cl-letf (((symbol-function 'rexel-connect)
               (lambda (host &optional _callback) (push (list host inhibit-message) calls))))
      (cm/agent-link--redial "laptop"))
    (should (equal calls '(("laptop" t))))))

(ert-deftest cm/agent-link-check-program-change-runs-hook ()
  "A new program text runs the changed hook even when the state stays."
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link))
          (runs 0))
      (cl-flet ((check (records)
                  (cl-letf (((symbol-function 'cm/agent-link--request)
                             (cm/agent-link-test--answers
                              (cons `((records . ,records)) nil))))
                    (cm/agent-link--check link))))
        (check [((app . "claude-code") (state . "working"))])
        (should (eq (cm/agent-link-state link) 'ok))
        (add-hook 'cm/agent-link-changed-hook (lambda () (cl-incf runs)))
        (check [((app . "claude-code") (state . "working"))])
        (should (= runs 0))
        (check [((app . "claude-code") (state . "blocked"))])
        (should (eq (cm/agent-link-state link) 'ok))
        (should (equal (cm/agent-link-program link) "claude-code: blocked"))
        (should (= runs 1))
        (check [])
        (should (eq (cm/agent-link-state link) 'idle))
        (should (= runs 2))))))

(ert-deftest cm/agent-link-backoff ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link))
          (redials 0))
      (cl-letf (((symbol-function 'cm/agent-link--connected-p) (lambda (_host) nil))
                ((symbol-function 'cm/agent-link--redial)
                 (lambda (_host) (cl-incf redials))))
        (dolist (offset '(2 4 8 16 32))
          (cm/agent-link--check link)
          (should (eq (cm/agent-link-state link) 'retrying))
          (should (equal (cm/agent-link-reason link) "server unreachable"))
          (should (= (- (cm/agent-link-next-check link) cm/agent-link-test--now)
                     offset)))
        (cm/agent-link--check link)
        (should (eq (cm/agent-link-state link) 'broken))
        (should (equal (cm/agent-link-reason link) "unreachable"))
        (should (= (- (cm/agent-link-next-check link) cm/agent-link-test--now) 60))
        (should (= redials 6))))))

(ert-deftest cm/agent-link-recovers ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link)))
      (setf (cm/agent-link-state link) 'broken
            (cm/agent-link-reason link) "unreachable"
            (cm/agent-link-failures link) 6
            (cm/agent-link-next-check link) (+ cm/agent-link-test--now 60))
      (cl-letf (((symbol-function 'cm/agent-link--request)
                 (cm/agent-link-test--answers (cons cm/agent-link-test--claude nil))))
        (cm/agent-link--tick)
        (should (eq (cm/agent-link-state link) 'broken))
        (cl-incf cm/agent-link-test--now 60)
        (cm/agent-link--tick))
      (should (eq (cm/agent-link-state link) 'ok))
      (should (= (cm/agent-link-failures link) 0)))))

(ert-deftest cm/agent-link-check-timeout-and-late-answer ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link))
          callbacks)
      (cl-letf (((symbol-function 'cm/agent-link--request)
                 (lambda (_host _method _payload callback) (push callback callbacks))))
        (cm/agent-link--check link)
        (should (memq link cm/agent-link--checking))
        (let ((timeout (seq-find (lambda (timer) (null (nth 1 timer)))
                                 cm/agent-link-test--timers)))
          (should (= (car timeout) 10))
          (funcall (nth 2 timeout)))
        (should (= (cm/agent-link-failures link) 1))
        (should-not cm/agent-link--checking)
        (funcall (car callbacks) '(t) nil)
        (should (= (cm/agent-link-failures link) 1))
        (should (eq (cm/agent-link-state link) 'retrying))
        (should (= (length callbacks) 1))))))

(ert-deftest cm/agent-link-pending-timeout ()
  (cm/agent-link-test--with
    (let ((link (cm/agent-link-test--link)))
      (setf (cm/agent-link-since link) (- cm/agent-link-test--now 599))
      (cm/agent-link--tick)
      (should (eq (cm/agent-link-state link) 'pending))
      (setf (cm/agent-link-since link) (- cm/agent-link-test--now 601))
      (cm/agent-link--tick)
      (should (eq (cm/agent-link-state link) 'broken))
      (should (equal (cm/agent-link-reason link) "never accepted")))))

(ert-deftest cm/agent-link-mode-line-strings ()
  (cm/agent-link-test--with
    (should-not (cm/agent-link--mode-line))
    (let ((link (cm/agent-link-test--link)))
      (should (equal (substring-no-properties (cm/agent-link--mode-line))
                     " agent:emacs-again"))
      (setf (cm/agent-link-host link) "laptop")
      (should (equal (substring-no-properties (cm/agent-link--mode-line))
                     " agent:emacs-again@laptop"))
      (should (string-match-p "emacs-again  laptop  pending"
                              (get-text-property 0 'help-echo
                                                 (cm/agent-link--mode-line))))
      (cm/agent-link--add nil "s1" "b2" "two")
      (cm/agent-link--add nil "s1" "b3" "three")
      (should (equal (substring-no-properties (cm/agent-link--mode-line))
                     " agents:3")))))

(ert-deftest cm/agent-link-mode-line-face ()
  (cm/agent-link-test--with
    (let ((a (cm/agent-link-test--link))
          (b (cm/agent-link--add nil "s1" "b2" "two")))
      (cl-flet ((face () (get-text-property 0 'face (cm/agent-link--mode-line))))
        (setf (cm/agent-link-state a) 'ok (cm/agent-link-state b) 'ok)
        (should (eq (face) 'cm/agent-link-ok))
        (dolist (state '(pending idle retrying))
          (setf (cm/agent-link-state b) state)
          (should (eq (face) 'cm/agent-link-warn)))
        (setf (cm/agent-link-state b) 'broken)
        (should (eq (face) 'cm/agent-link-bad))))))

(ert-deftest cm/agent-link-changed-redraws-mode-line ()
  (cm/agent-link-test--with
    (let (args)
      (cl-letf (((symbol-function 'force-mode-line-update)
                 (lambda (&rest a) (setq args (or a '(none))))))
        (cm/agent-link--changed))
      (should args)
      (should-not (eq (car args) 'none))
      (should (car args)))))

(ert-deftest cm/agent-link-timer-lifecycle ()
  (cm/agent-link-test--with
    (should-not cm/agent-link--timer)
    (let ((a (cm/agent-link-test--link))
          (b (cm/agent-link--add nil "s1" "b2" "two")))
      (should cm/agent-link--timer)
      (should (= (length cm/agent-link-test--timers) 1))
      (should (equal (car cm/agent-link-test--timers) '(20 20 cm/agent-link--tick)))
      (cm/agent-link--remove a)
      (should cm/agent-link--timer)
      (cm/agent-link--remove b)
      (should-not cm/agent-link--timer)
      (should-not cm/agent-link-test--timers))))

(provide 'cm-agent-link-tests)
;;; cm-agent-link-tests.el ends here
