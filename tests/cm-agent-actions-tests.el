;;; cm-agent-actions-tests.el --- Tests for cm-agent-actions  -*- lexical-binding: t; -*-
;;; Code:
(require 'ert)
(require 'cl-lib)
(require 'cm-agent-link)
(require 'cm-agent-actions)

(defmacro cm/agent-actions-test--with (&rest body)
  "Run BODY with a private link registry and a fresh link bound to `link'."
  (declare (indent 0))
  `(let* ((cm/agent-link--links nil)
          (cm/agent-link--current nil)
          (cm/agent-link--closed-tokens (make-hash-table :test #'equal))
          (cm/agent-link--pages (make-hash-table :test #'equal))
          (cm/agent-link--stages (make-hash-table :test #'equal))
          (cm/agent-link-changed-hook nil)
          (link (cl-letf (((symbol-function 'cm/agent-link--conn-host)
                           (lambda (_conn) nil)))
                  (cm/agent-link--add 'conn "s1" "b1" "x"))))
     ,@body))

(defun cm/agent-actions-test--call (link name args)
  "Dispatch the action emacs.NAME for LINK with ARGS."
  (let ((full (concat "emacs." name)))
    (cm/agent-link--dispatch
     full (cons (cons 'token (cm/agent-link-token link)) args)
     `((conn . conn) (call_id . "c1") (action . ,full) (block_id . "b1")))))

(defun cm/agent-actions-test--code (result)
  "Return the error code of RESULT, or nil."
  (alist-get 'code (alist-get 'error result)))

(ert-deftest cm/agent-actions-context-shape ()
  (cm/agent-actions-test--with
    (let ((buf (generate-new-buffer "cm-aa-ctx")))
      (unwind-protect
          (with-current-buffer buf
            (insert "one\ntwo\n")
            (let ((r (cm/agent-actions-test--call
                      link "context" '((buffer . "cm-aa-ctx")))))
              (dolist (key '(file buffer mode line column org_path modified
                                  region tick))
                (should (assq key r)))
              (should (vectorp (alist-get 'org_path r)))
              (should (equal (alist-get 'buffer r) "cm-aa-ctx"))
              (should (= (alist-get 'tick r) (buffer-chars-modified-tick)))))
        (kill-buffer buf)))))

(ert-deftest cm/agent-actions-text-scopes ()
  (cm/agent-actions-test--with
    (let ((buf (generate-new-buffer "cm-aa-text")))
      (unwind-protect
          (progn
            (with-current-buffer buf
              (insert "alpha\nbeta\n\ngamma\ndelta\n\nomega\n")
              (goto-char (point-min))
              (search-forward "gamma"))
            (let ((r (cm/agent-actions-test--call
                      link "text" '((buffer . "cm-aa-text") (scope . "paragraph")))))
              (should (equal (alist-get 'text r) "gamma\ndelta"))
              (should (= (alist-get 'start_line r) 4))
              (should (= (alist-get 'end_line r) 5))
              (should (integerp (alist-get 'tick r))))
            (let ((r (cm/agent-actions-test--call
                      link "text" '((buffer . "cm-aa-text") (scope . "line")))))
              (should (equal (alist-get 'text r) "gamma"))
              (should (= (alist-get 'start_line r) 4))
              (should (= (alist-get 'end_line r) 4)))
            (let ((r (cm/agent-actions-test--call
                      link "text" '((buffer . "cm-aa-text") (scope . "nearby")
                                    (lines . 1)))))
              (should (= (alist-get 'start_line r) 3))
              (should (= (alist-get 'end_line r) 5))
              (should (string-match-p "→    4: gamma" (alist-get 'text r)))
              (should (string-match-p "^     5: delta" (alist-get 'text r))))
            (should (equal (cm/agent-actions-test--code
                            (cm/agent-actions-test--call
                             link "text" '((buffer . "cm-aa-text")
                                           (scope . "bogus"))))
                           "bad_args")))
        (kill-buffer buf)))))

(ert-deftest cm/agent-actions-content-files ()
  (cm/agent-actions-test--with
    (let ((buf (generate-new-buffer "cm-aa-content")))
      (unwind-protect
          (progn
            (with-current-buffer buf (insert "whole\nbuffer\n"))
            (let ((r (cm/agent-actions-test--call
                      link "content" '((buffer . "cm-aa-content")))))
              (should (equal (alist-get 'content (alist-get 'files r))
                             "whole\nbuffer\n"))
              (should (= (alist-get 'tick r)
                         (with-current-buffer buf (buffer-chars-modified-tick))))
              (should-not (assq 'path r))))
        (kill-buffer buf)))))

(ert-deftest cm/agent-actions-edit-applied ()
  (cm/agent-actions-test--with
    (let ((buf (generate-new-buffer "cm-aa-edit")))
      (unwind-protect
          (let ((tick (with-current-buffer buf
                        (insert "hello\nworld\n")
                        (buffer-chars-modified-tick))))
            (let ((r (cm/agent-actions-test--call
                      link "edit" `((buffer . "cm-aa-edit") (tick . ,tick)
                                    (text . "hello\nthere\n")))))
              (should (equal (alist-get 'status r) "applied"))
              (should (= (alist-get 'hunks r) 1))
              (should (= (alist-get 'lines r) 2))
              (should (equal (with-current-buffer buf (buffer-string))
                             "hello\nthere\n")))
            (let ((r (cm/agent-actions-test--call
                      link "edit" `((buffer . "cm-aa-edit") (tick . ,tick)
                                    (text . "x\n")))))
              (should (equal (cm/agent-actions-test--code r) "stale_buffer"))
              (should (integerp (alist-get 'expected (alist-get 'error r))))
              (should (integerp (alist-get 'actual (alist-get 'error r)))))
            (let* ((tick (with-current-buffer buf (buffer-chars-modified-tick)))
                   (r (cm/agent-actions-test--call
                       link "edit" `((buffer . "cm-aa-edit") (tick . ,tick)
                                     (text . "hello\nagain\n")
                                     (review . "force")))))
              (should (equal (alist-get 'status r) "pending"))
              (should (get-buffer (alist-get 'review_buffer r)))
              (should (equal (with-current-buffer buf (buffer-string))
                             "hello\nthere\n"))
              (kill-buffer (alist-get 'review_buffer r))))
        (kill-buffer buf)))))

(ert-deftest cm/agent-actions-edit-needs-buffer ()
  "An edit names its buffer: the schema requires it and the action checks it."
  (cm/agent-actions-test--with
    (let ((schema (plist-get (seq-find (lambda (action)
                                         (equal (plist-get action :name) "emacs.edit"))
                                       cm/agent-link--actions)
                             :args)))
      (should (seq-contains-p (alist-get 'required schema) "buffer")))
    (let* ((shown (window-buffer (selected-window)))
           (before (with-current-buffer shown (buffer-string)))
           (tick (with-current-buffer shown (buffer-chars-modified-tick))))
      (dolist (args `(((tick . ,tick) (text . "replaced\n"))
                      ((buffer . "") (tick . ,tick) (text . "replaced\n"))
                      ((buffer . 7) (tick . ,tick) (text . "replaced\n"))))
        (should (equal (cm/agent-actions-test--code
                        (cm/agent-actions-test--call link "edit" args))
                       "bad_args")))
      (should (equal (with-current-buffer shown (buffer-string)) before)))))

(ert-deftest cm/agent-actions-visible-shown-frames-only ()
  "Only windows of visible frames that are not child frames are listed."
  (cm/agent-actions-test--with
    (cl-flet ((listed ()
                (length (alist-get 'windows (cm/agent-actions-test--call
                                             link "visible" nil)))))
      (should (= (listed) (length (window-list nil 'never))))
      (let ((real (symbol-function 'frame-parameter)))
        (cl-letf (((symbol-function 'frame-parameter)
                   (lambda (frame parameter)
                     (if (eq parameter 'parent-frame)
                         'a-parent
                       (funcall real frame parameter)))))
          (should (= (listed) 0))))
      (cl-letf (((symbol-function 'frame-visible-p) (lambda (_frame) 'icon)))
        (should (= (listed) 0))))))

(ert-deftest cm/agent-actions-directory-cap ()
  (cm/agent-actions-test--with
    (let ((dir (make-temp-file "cm-aa-dir" t)))
      (unwind-protect
          (progn
            (dolist (name '("a.txt" "b.txt" "c.txt"))
              (with-temp-file (expand-file-name name dir) (insert "xy")))
            (let* ((r (cm/agent-actions-test--call link "directory"
                                                   `((dir . ,dir))))
                   (entries (alist-get 'entries r)))
              (should (= (length entries) 3))
              (should (equal (alist-get 'name (aref entries 0)) "a.txt"))
              (should (equal (alist-get 'type (aref entries 0)) "file"))
              (should (= (alist-get 'size (aref entries 0)) 2))
              (should-not (eq (alist-get 'truncated r) t)))
            (let* ((cm/agent-actions-max-directory-entries 2)
                   (r (cm/agent-actions-test--call link "directory"
                                                   `((dir . ,dir)))))
              (should (= (length (alist-get 'entries r)) 2))
              (should (eq (alist-get 'truncated r) t))))
        (delete-directory dir t)))))

(ert-deftest cm/agent-actions-project-non-git ()
  (cm/agent-actions-test--with
    (let ((dir (make-temp-file "cm-aa-proj" t)))
      (unwind-protect
          (let ((r (cm/agent-actions-test--call link "project"
                                                `((dir . ,dir)))))
            (should-not (alist-get 'error r))
            (should (equal (alist-get 'root r) (file-name-as-directory dir)))
            (should (equal (alist-get 'name r)
                           (file-name-nondirectory dir)))
            (should (eq (alist-get 'branch r) :null))
            (should (vectorp (alist-get 'buffers r))))
        (delete-directory dir t)))))

(ert-deftest cm/agent-actions-project-git ()
  (skip-unless (executable-find "git"))
  (cm/agent-actions-test--with
    (let ((dir (make-temp-file "cm-aa-git" t)))
      (unwind-protect
          (progn
            (let ((default-directory dir))
              (call-process "git" nil nil nil "init" "-q" "-b" "trunk"))
            (with-temp-file (expand-file-name "f.txt" dir) (insert "x"))
            (let ((r (cm/agent-actions-test--call link "project"
                                                  `((dir . ,dir)))))
              (should-not (alist-get 'error r))
              (should (stringp (alist-get 'branch r)))
              (should (equal (alist-get 'path (aref (alist-get 'changed r) 0))
                             "f.txt"))))
        (delete-directory dir t)))))

(ert-deftest cm/agent-actions-eval ()
  (cm/agent-actions-test--with
    (should (equal (alist-get 'value (cm/agent-actions-test--call
                                      link "eval" '((expr . "(+ 1 2)"))))
                   "3"))
    (should (equal (cm/agent-actions-test--code
                    (cm/agent-actions-test--call
                     link "eval" '((expr . "(error \"no\")"))))
                   "eval_error"))
    (should (equal (cm/agent-actions-test--code
                    (cm/agent-actions-test--call link "eval" '((expr . "(("))))
                   "eval_error"))))

(ert-deftest cm/agent-actions-unknown-buffer ()
  (cm/agent-actions-test--with
    (should (equal (cm/agent-actions-test--code
                    (cm/agent-actions-test--call
                     link "context" '((buffer . "no-such-buffer-x"))))
                   "unknown_target"))))

(provide 'cm-agent-actions-tests)
;;; cm-agent-actions-tests.el ends here
