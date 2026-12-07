;;; cm-agent-link-ui-tests.el --- Tests for cm-agent-link-ui  -*- lexical-binding: t; -*-
;;; Code:
(require 'ert)
(require 'cl-lib)
(require 'cm-agent-link-ui)

(defvar cm/agent-link-ui-test--typed nil
  "The (LINK . TEXT) pairs `cm/agent-link--type' received during a test.")

(defmacro cm/agent-link-ui-test--with (&rest body)
  "Run BODY with no links and a stub adapter that records typed text."
  (declare (indent 0))
  `(let ((cm/agent-link--links nil)
         (cm/agent-link--current nil)
         (cm/agent-link--closed-tokens (make-hash-table :test #'equal))
         (cm/agent-link-changed-hook nil)
         (cm/agent-link--timer nil)
         (cm/agent-link-ui-test--typed nil))
     (cl-letf (((symbol-function 'cm/agent-link-available-p) (lambda () t))
               ((symbol-function 'cm/agent-link--ensure-timer) #'ignore)
               ((symbol-function 'cm/agent-link--stop-timer) #'ignore)
               ((symbol-function 'cm/agent-link--conn-host)
                (lambda (conn) (and (not (eq conn 'local)) (format "%s" conn))))
               ((symbol-function 'cm/agent-link--type)
                (lambda (link text) (push (cons link text) cm/agent-link-ui-test--typed))))
       ,@body)))

(defun cm/agent-link-ui-test--link (conn block name &optional state)
  "Add a link on CONN to BLOCK named NAME, in STATE when given."
  (let ((link (cm/agent-link--add conn "s1" block name)))
    (when state (setf (cm/agent-link-state link) state))
    link))

(ert-deftest cm/agent-link-ui-connect-line ()
  (cm/agent-link-ui-test--with
    (let ((link (cm/agent-link--make :token "abc")))
      (cl-letf (((symbol-function 'cm/agent-link-label) (lambda () "emacs-1@h")))
        (should (equal (cm/agent-link--connect-line link)
                       "emacs-link accept --emacs 'emacs-1@h' --token 'abc'  # [emacs-link] This Emacs offers you a link: run this command, then `emacs-link help`."))))))

(ert-deftest cm/agent-link-ui-link-sends-line ()
  (cm/agent-link-ui-test--with
    (cl-letf (((symbol-function 'cm/agent-link--block-location)
               (lambda (&optional _b) '(local "s1" "b1"))))
      (with-temp-buffer
        (cm/agent-link)
        (should (= 1 (length cm/agent-link--links)))
        (should (eq 'pending (cm/agent-link-state (car cm/agent-link--links))))
        (should (= 1 (length cm/agent-link-ui-test--typed)))
        (should (equal (cdar cm/agent-link-ui-test--typed)
                       (cm/agent-link--connect-line (car cm/agent-link--links))))))))

(ert-deftest cm/agent-link-ui-read-single-no-prompt ()
  (cm/agent-link-ui-test--with
    (let ((link (cm/agent-link-ui-test--link 'local "b1" "one")))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (&rest _) (ert-fail "prompted"))))
        (should (eq link (cm/agent-link-read "Agent: ")))))))

(ert-deftest cm/agent-link-ui-read-several-and-none ()
  (cm/agent-link-ui-test--with
    (should-error (cm/agent-link-read "Agent: ") :type 'user-error)
    (let ((a (cm/agent-link-ui-test--link 'local "b1" "one"))
          (b (cm/agent-link-ui-test--link 'local "b2" "two"))
          default)
      (setq cm/agent-link--current a)
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_p table _pred _req _init _hist def)
                   (setq default def)
                   (should (assoc 'annotation-function (cdr (funcall table "" nil 'metadata))))
                   "two")))
        (should (eq b (cm/agent-link-read "Agent: ")))
        (should (equal default "one"))))))

(ert-deftest cm/agent-link-ui-push-idle-asks ()
  (cm/agent-link-ui-test--with
    (let ((idle (cm/agent-link-ui-test--link 'local "b1" "one" 'idle)))
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) nil)))
        (should-error (cm/agent-push "hi") :type 'user-error))
      (should-not cm/agent-link-ui-test--typed)
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
        (cm/agent-push "hi"))
      (should (equal (list (cons idle "hi")) cm/agent-link-ui-test--typed)))
    (setq cm/agent-link--links nil cm/agent-link-ui-test--typed nil)
    (let ((ok (cm/agent-link-ui-test--link 'local "b2" "two" 'ok)))
      (setf (cm/agent-link-program ok) "claude-code: idle")
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (ert-fail "asked"))))
        (cm/agent-push "yo"))
      (should (equal (list (cons ok "yo")) cm/agent-link-ui-test--typed)))))

(ert-deftest cm/agent-link-ui-push-asks-unless-agent-known ()
  "Push asks for every link but an `ok' one whose program is known."
  (cm/agent-link-ui-test--with
    (dolist (state '(pending ok retrying broken))
      (setq cm/agent-link--links nil cm/agent-link-ui-test--typed nil)
      (cm/agent-link-ui-test--link 'local "b1" "one" state)
      (let ((asked 0))
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (cl-incf asked) nil)))
          (should-error (cm/agent-push "hi") :type 'user-error))
        (should (= asked 1))
        (should-not cm/agent-link-ui-test--typed)))))

(ert-deftest cm/agent-link-ui-push-too-large ()
  "Push refuses text over 262144 bytes of UTF-8 before asking anything."
  (cm/agent-link-ui-test--with
    (let ((link (cm/agent-link-ui-test--link 'local "b1" "one" 'ok)))
      (setf (cm/agent-link-program link) "claude-code: idle")
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (ert-fail "asked")))
                ((symbol-function 'completing-read)
                 (lambda (&rest _) (ert-fail "prompted"))))
        ;; 131073 two-byte characters: under the limit in characters, over in bytes.
        (should-error (cm/agent-push (make-string 131073 ?é)) :type 'user-error)
        (should-not cm/agent-link-ui-test--typed)
        (cm/agent-push (make-string 262144 ?a))
        (should (= 1 (length cm/agent-link-ui-test--typed)))))))

(ert-deftest cm/agent-link-ui-push-fallback ()
  (cm/agent-link-ui-test--with
    (let ((buf (generate-new-buffer " *block*"))
          (asked 0))
      (unwind-protect
          (cl-letf (((symbol-function 'cm/agent-link--block-buffers) (lambda () (list buf)))
                    ((symbol-function 'cm/agent-link--block-location)
                     (lambda (&optional _b) '(local "s1" "b9")))
                    ((symbol-function 'y-or-n-p) (lambda (&rest _) (cl-incf asked) t)))
            ;; No agent program reported in the block: ask first.
            (cm/agent-push "hello")
            (should (= asked 1))
            (should (= 1 (length cm/agent-link-ui-test--typed)))
            (should (equal "hello" (cdar cm/agent-link-ui-test--typed)))
            (should (equal "b9" (cm/agent-link-block-id (caar cm/agent-link-ui-test--typed))))
            (should-not cm/agent-link--links)
            ;; The block reports an agent program: no question.
            (with-current-buffer buf
              (setq-local ghostel-program-status '(("1" . ((app . "claude-code"))))))
            (cm/agent-push "again")
            (should (= asked 1))
            (should (equal "again" (cdar cm/agent-link-ui-test--typed))))
        (kill-buffer buf)))))

(ert-deftest cm/agent-link-ui-list-rows ()
  (cm/agent-link-ui-test--with
    (let* ((a (cm/agent-link-ui-test--link 'local "b1" "alpha" 'ok))
           (b (cm/agent-link-ui-test--link 'box "b2" "beta" 'broken)))
      (with-current-buffer (cm/agent-links)
        (unwind-protect
            (progn
              (should (= 2 (length tabulated-list-entries)))
              (let ((row (cadr (assq a tabulated-list-entries))))
                (should (equal (aref row 0) "alpha"))
                (should (equal (aref row 1) "local"))
                (should (equal (substring-no-properties (aref row 2)) "ok")))
              (let ((row (cadr (assq b tabulated-list-entries))))
                (should (equal (aref row 1) "box"))
                (should (equal (substring-no-properties (aref row 2)) "broken")))
              (goto-char (point-min))
              (while (not (eq (tabulated-list-get-id) a)) (forward-line 1))
              (cm/agent-links-close)
              (should (equal (list b) cm/agent-link--links))
              (should (= 1 (length tabulated-list-entries)))
              (cm/agent-link-ui-test--link 'local "b3" "gamma")
              (goto-char (point-min))
              (cm/agent-links-mark) (cm/agent-links-mark)
              (cm/agent-links-close-marked)
              (should-not cm/agent-link--links))
          (kill-buffer (current-buffer)))))))

(ert-deftest cm/agent-link-ui-unavailable ()
  (cm/agent-link-ui-test--with
    (cl-letf (((symbol-function 'cm/agent-link-available-p) (lambda () nil)))
      (let ((err (should-error (cm/agent-link) :type 'user-error)))
        (should (equal (cadr err) "rexel has no client actions; update rexel"))))))

(defvar cm/agent-link-ui-test--timers nil
  "Fake timers made by `run-at-time' during a test, each (SECONDS REPEAT FUNCTION).")

(defmacro cm/agent-link-ui-test--with-timers (&rest body)
  "Run BODY with `run-at-time' and `cancel-timer' kept in a fake timer list."
  (declare (indent 0))
  `(let ((cm/agent-link-ui-test--timers nil))
     (cl-letf (((symbol-function 'run-at-time)
                (lambda (secs repeat fn &rest _)
                  (let ((timer (list secs repeat fn)))
                    (push timer cm/agent-link-ui-test--timers)
                    timer)))
               ((symbol-function 'cancel-timer)
                (lambda (timer)
                  (setq cm/agent-link-ui-test--timers
                        (delq timer cm/agent-link-ui-test--timers)))))
       ,@body)))

(defun cm/agent-link-ui-test--event (sid bid event)
  "Return the `block.event' payload for SID, BID and EVENT."
  `((session_id . ,sid) (block_id . ,bid) (event . ,event)))

(ert-deftest cm/agent-link-ui-type-payload ()
  (cm/agent-link-ui-test--with-timers
    (let ((link (cm/agent-link--make :host "box" :session-id "S" :block-id "B" :name "n"))
          calls)
      (cl-letf (((symbol-function 'cm/agent-link--conn-for-host) (lambda (_h) 'conn))
                ((symbol-function 'cm/agent-link--session-request)
                 (lambda (&rest args) (push args calls))))
        (cm/agent-link--type link "TEXT")
        ;; Only the paste is sent until its callback reports success.
        (should (= 1 (length calls)))
        (pcase-let ((`(,conn ,sid ,method ,payload ,cb) (car calls)))
          (should (eq conn 'conn))
          (should (equal sid "S"))
          (should (equal method "block.event"))
          (should (equal payload
                         (cm/agent-link-ui-test--event
                          "S" "B" '((type . "paste") (payload . ((text . "TEXT")))))))
          (funcall cb nil nil))
        (should (= 2 (length calls)))
        (pcase-let ((`(,conn ,sid ,method ,payload ,_cb) (car calls)))
          (should (eq conn 'conn))
          (should (equal sid "S"))
          (should (equal method "block.event"))
          (should (equal payload
                         (cm/agent-link-ui-test--event
                          "S" "B"
                          '((type . "key")
                            (payload . ((key . "enter") (mods . "") (consumed_mods . "")
                                        (text . "\r") (unshifted_codepoint . 13)
                                        (composing . :false) (action . "press"))))))))))))

(ert-deftest cm/agent-link-ui-refresh-uses-session-adapter ()
  (cm/agent-link-ui-test--with
    (let ((link (cm/agent-link-ui-test--link 'local "b1" "alpha"))
          calls)
      (setf (cm/agent-link-session-id link) "S")
      (cl-letf (((symbol-function 'cm/agent-link--conn-for-host) (lambda (_h) 'conn))
                ((symbol-function 'cm/agent-link--request)
                 (lambda (&rest _) (ert-fail "plain request")))
                ((symbol-function 'cm/agent-link--session-request)
                 (lambda (&rest args) (push args calls)))
                ((symbol-function 'cm/agent-links--render) #'ignore))
        (cm/agent-links-refresh))
      (should (= 1 (length calls)))
      (pcase-let ((`(,conn ,sid ,method ,payload ,_cb) (car calls)))
        (should (eq conn 'conn))
        (should (equal sid "S"))
        (should (equal method "block.method"))
        (should (equal (alist-get 'method payload) "program_status"))))))

(ert-deftest cm/agent-link-ui-type-unreachable ()
  (cm/agent-link-ui-test--with-timers
    (let ((link (cm/agent-link--make :host "box" :name "n")))
      (cl-letf (((symbol-function 'cm/agent-link--conn-for-host) (lambda (_h) nil))
                ((symbol-function 'cm/agent-link--session-request)
                 (lambda (&rest _) (ert-fail "requested"))))
        (should-error (cm/agent-link--type link "x") :type 'user-error)))))

(ert-deftest cm/agent-link-ui-type-paste-error ()
  (cm/agent-link-ui-test--with-timers
    (let ((link (cm/agent-link--make :name "n")) calls shown)
      (cl-letf (((symbol-function 'cm/agent-link--conn-for-host) (lambda (_h) 'conn))
                ((symbol-function 'cm/agent-link--session-request)
                 (lambda (&rest args) (push args calls)))
                ((symbol-function 'message)
                 (lambda (fmt &rest args) (setq shown (apply #'format fmt args)))))
        (cm/agent-link--type link "x")
        (funcall (nth 4 (car calls)) nil '((message . "boom"))))
      (should (= 1 (length calls)))
      (should (equal shown "Agent n: typing failed: boom")))))

(ert-deftest cm/agent-link-ui-type-enter-error ()
  (cm/agent-link-ui-test--with-timers
    (let ((link (cm/agent-link--make :name "n")) calls shown)
      (cl-letf (((symbol-function 'cm/agent-link--conn-for-host) (lambda (_h) 'conn))
                ((symbol-function 'cm/agent-link--session-request)
                 (lambda (&rest args) (push args calls)))
                ((symbol-function 'message)
                 (lambda (fmt &rest args) (setq shown (apply #'format fmt args)))))
        (cm/agent-link--type link "x")
        (funcall (nth 4 (car calls)) nil nil)
        (should-not shown)
        (funcall (nth 4 (car calls)) nil '((message . "bang"))))
      (should (= 2 (length calls)))
      (should (equal shown "Agent n: typing failed: bang")))))

(ert-deftest cm/agent-link-ui-type-stall-reported ()
  "Typing whose events are not both answered within 10 s says so."
  (cm/agent-link-ui-test--with-timers
    (let ((link (cm/agent-link--make :name "n")) calls shown)
      (cl-letf (((symbol-function 'cm/agent-link--conn-for-host) (lambda (_h) 'conn))
                ((symbol-function 'cm/agent-link--session-request)
                 (lambda (&rest args) (push args calls)))
                ((symbol-function 'message)
                 (lambda (fmt &rest args) (setq shown (apply #'format fmt args)))))
        (cm/agent-link--type link "x")
        (should (= 1 (length cm/agent-link-ui-test--timers)))
        (let ((timer (car cm/agent-link-ui-test--timers)))
          (should (= (car timer) 10))
          (should-not (nth 1 timer))
          ;; The paste is answered, the Enter never is.
          (funcall (nth 4 (car calls)) nil nil)
          (should-not shown)
          (funcall (nth 2 timer))))
      (should (= 2 (length calls)))
      (should (equal shown "Agent n: typing did not finish")))))

(ert-deftest cm/agent-link-ui-type-stall-timer-cancelled ()
  "The stall timer stops once both events are answered, or one fails."
  (cm/agent-link-ui-test--with-timers
    (let ((link (cm/agent-link--make :name "n")) calls)
      (cl-letf (((symbol-function 'cm/agent-link--conn-for-host) (lambda (_h) 'conn))
                ((symbol-function 'cm/agent-link--session-request)
                 (lambda (&rest args) (push args calls)))
                ((symbol-function 'message) #'ignore))
        (cm/agent-link--type link "x")
        (funcall (nth 4 (car calls)) nil nil)
        (should cm/agent-link-ui-test--timers)
        (funcall (nth 4 (car calls)) nil nil)
        (should-not cm/agent-link-ui-test--timers)
        (setq calls nil)
        (cm/agent-link--type link "y")
        (funcall (nth 4 (car calls)) nil '((message . "boom")))
        (should-not cm/agent-link-ui-test--timers)
        (setq calls nil)
        (cl-letf (((symbol-function 'cm/agent-link--session-request)
                   (lambda (&rest _) (error "Connection lost"))))
          (should-error (cm/agent-link--type link "z")))
        (should-not cm/agent-link-ui-test--timers)))))

(ert-deftest cm/agent-link-ui-type-too-large ()
  "Typing refuses text over 262144 bytes of UTF-8 and sends nothing."
  (cm/agent-link-ui-test--with-timers
    (let ((link (cm/agent-link--make :name "n")))
      (cl-letf (((symbol-function 'cm/agent-link--conn-for-host) (lambda (_h) 'conn))
                ((symbol-function 'cm/agent-link--session-request)
                 (lambda (&rest _) (ert-fail "requested"))))
        (should-error (cm/agent-link--type link (make-string 262145 ?a))
                      :type 'user-error)
        (should-not cm/agent-link-ui-test--timers)))))

(ert-deftest cm/agent-link-ui-push-unavailable-before-prompt ()
  (cm/agent-link-ui-test--with
    (cl-letf (((symbol-function 'cm/agent-link-available-p) (lambda () nil))
              ((symbol-function 'read-string)
               (lambda (&rest _) (ert-fail "prompted"))))
      (should-error (call-interactively #'cm/agent-push) :type 'user-error))))

(provide 'cm-agent-link-ui-tests)
;;; cm-agent-link-ui-tests.el ends here
