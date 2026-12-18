;;; cm-ai-bridge-tests.el --- Tests for cm-ai-bridge  -*- lexical-binding: t; -*-
;;; Code:
(require 'ert)
(require 'cl-lib)
(require 'cm-ai-bridge)

(ert-deftest cm/ai-pkg-shape ()
  (let ((p (cm/ai-pkg 'text "hi" :tick 7)))
    (should (equal (plist-get p :v) 1))
    (should (eq (plist-get p :type) 'text))
    (should (equal (plist-get p :payload) "hi"))
    (should (equal (plist-get p :meta) '(:tick 7)))))

(ert-deftest cm/ai-with-package-catches-signal ()
  (let ((p (cm/ai-with-package (error "boom"))))
    (should (eq (plist-get p :type) 'error))
    (should (eq (plist-get (plist-get p :payload) :code) 'error))
    (should (string-match-p "boom" (plist-get (plist-get p :payload) :message)))))

(ert-deftest cm/ai-with-package-passes-value ()
  (let ((p (cm/ai-with-package (cm/ai-pkg 'elisp '(:ok t)))))
    (should (eq (plist-get p :type) 'elisp))
    (should (equal (plist-get p :payload) '(:ok t)))))

(ert-deftest cm/ai-resolve-buffer-by-name-path-and-nil ()
  (let* ((buf (generate-new-buffer "cm-ai-t-buf")))
    (unwind-protect
        (progn
          (should (eq (cm/ai--resolve-buffer "cm-ai-t-buf") buf))
          (should (null (cm/ai--resolve-buffer "no-such-buffer-xyz")))
          (should (eq (cm/ai--resolve-buffer nil) (window-buffer (selected-window)))))
      (kill-buffer buf)))
  ;; Test file-path resolution via find-buffer-visiting
  (let* ((tmp (make-temp-file "cm-ai-rb"))
         (fbuf (find-file-noselect tmp)))
    (unwind-protect
        (should (eq (cm/ai--resolve-buffer tmp) fbuf))
      (kill-buffer fbuf)
      (delete-file tmp))))

(unless (fboundp 'ghostel-mode)
  (define-derived-mode ghostel-mode fundamental-mode "Ghostel-stub"
    "Stub terminal mode for tests."))

(define-derived-mode cm-ai-t-term-mode ghostel-mode "T"
  "Terminal mode for tests.")

(ert-deftest cm/ai-resolve-buffer-skips-terminal ()
  (let ((file (generate-new-buffer "cm-ai-t-file"))
        (term (generate-new-buffer "cm-ai-t-term")))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (with-current-buffer term (cm-ai-t-term-mode))
          (let* ((w1 (selected-window))
                 (w2 (split-window)))
            (set-window-buffer w1 file)
            (set-window-buffer w2 term)
            (select-window w1)
            (select-window w2)
            (should (cm/ai--terminal-buffer-p term))
            (should-not (cm/ai--terminal-buffer-p file))
            (should (eq (cm/ai--resolve-buffer nil) file))
            (select-window w1)
            (should (eq (cm/ai--resolve-buffer nil) file))))
      (kill-buffer file)
      (kill-buffer term))))

(ert-deftest cm/ai-resolve-buffer-all-terminals ()
  (let ((term (generate-new-buffer "cm-ai-t-term")))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (with-current-buffer term (cm-ai-t-term-mode))
          (set-window-buffer (selected-window) term)
          (should (eq (cm/ai--resolve-buffer nil) term)))
      (kill-buffer term))))

(defun cm/ai-test--with-fake-frames (frames thunk)
  "Call THUNK with the fake FRAMES listed after the real frames.
Each of FRAMES is (FRAME VISIBLE PARENT WINDOWS): FRAME a symbol,
VISIBLE what `frame-visible-p' answers for it, PARENT its `parent-frame'
parameter, and WINDOWS a list of (WINDOW BUFFER USE-TIME), WINDOW a
symbol.  Batch Emacs cannot make frames, so these stand in for them."
  (let* ((real-frame-list (symbol-function 'frame-list))
         (real-visible (symbol-function 'frame-visible-p))
         (real-parameter (symbol-function 'frame-parameter))
         (real-window-list (symbol-function 'window-list))
         (real-window-buffer (symbol-function 'window-buffer))
         (real-use-time (symbol-function 'window-use-time))
         (windows (apply #'append (mapcar (lambda (frame) (nth 3 frame)) frames))))
    (cl-letf (((symbol-function 'frame-list)
               (lambda () (append (funcall real-frame-list) (mapcar #'car frames))))
              ((symbol-function 'frame-visible-p)
               (lambda (frame)
                 (if-let* ((fake (assq frame frames)))
                     (nth 1 fake)
                   (funcall real-visible frame))))
              ((symbol-function 'frame-parameter)
               (lambda (frame parameter)
                 (if-let* ((fake (assq frame frames)))
                     (and (eq parameter 'parent-frame) (nth 2 fake))
                   (funcall real-parameter frame parameter))))
              ((symbol-function 'window-list)
               (lambda (&optional frame minibuf window)
                 (if-let* ((fake (assq frame frames)))
                     (mapcar #'car (nth 3 fake))
                   (funcall real-window-list frame minibuf window))))
              ((symbol-function 'window-buffer)
               (lambda (&optional window)
                 (if-let* ((fake (assq window windows)))
                     (nth 1 fake)
                   (funcall real-window-buffer window))))
              ((symbol-function 'window-use-time)
               (lambda (&optional window)
                 (if-let* ((fake (assq window windows)))
                     (nth 2 fake)
                   (funcall real-use-time window)))))
      (funcall thunk))))

(ert-deftest cm/ai-editing-buffer-skips-hidden-and-child-frames ()
  "Windows of invisible, iconified and child frames are not where Jim looks."
  (let ((file (generate-new-buffer "cm-ai-t-hidden-file"))
        (popup (generate-new-buffer "cm-ai-t-popup"))
        (term (generate-new-buffer "cm-ai-t-term")))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (with-current-buffer term (cm-ai-t-term-mode))
          (set-window-buffer (selected-window) term)
          (cm/ai-test--with-fake-frames
           `((hidden nil nil ((hidden-win ,file ,most-positive-fixnum)))
             (iconified icon nil ((icon-win ,file ,most-positive-fixnum)))
             (child t ,(selected-frame) ((child-win ,popup ,most-positive-fixnum))))
           (lambda () (should (eq (cm/ai--editing-buffer) term)))))
      (kill-buffer file)
      (kill-buffer popup)
      (kill-buffer term))))

(ert-deftest cm/ai-editing-buffer-latest-window-across-frames ()
  "The most recently used non-terminal window wins, whichever frame shows it."
  (let ((near (generate-new-buffer "cm-ai-t-near"))
        (far (generate-new-buffer "cm-ai-t-far"))
        (term (generate-new-buffer "cm-ai-t-term")))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (with-current-buffer term (cm-ai-t-term-mode))
          (let* ((w1 (selected-window))
                 (w2 (split-window)))
            (set-window-buffer w1 near)
            (set-window-buffer w2 term)
            (select-window w1)
            (select-window w2)
            (let ((used (window-use-time w1)))
              (cm/ai-test--with-fake-frames
               `((other t nil ((far-win ,far ,(1+ used))
                               (term-win ,term ,most-positive-fixnum))))
               (lambda () (should (eq (cm/ai--editing-buffer) far))))
              (cm/ai-test--with-fake-frames
               `((other t nil ((far-win ,far ,(1- used)))))
               (lambda () (should (eq (cm/ai--editing-buffer) near)))))))
      (kill-buffer near)
      (kill-buffer far)
      (kill-buffer term))))

(ert-deftest cm/ai-pkg-ref-writes-file ()
  (let* ((cm/ai-exchange-dir (file-name-as-directory (make-temp-file "cmaix" t)))
         (p (cm/ai--pkg-ref "hello world" :buffer "x")))
    (should (eq (plist-get p :type) 'ref))
    (let ((pl (plist-get p :payload)))
      (should (eq (plist-get pl :of) 'text))
      (should (= (plist-get pl :bytes) (string-bytes "hello world")))
      (should (file-exists-p (plist-get pl :path)))
      (should (equal (with-temp-buffer (insert-file-contents (plist-get pl :path))
                       (buffer-string))
                     "hello world")))
    (should (equal (plist-get p :meta) '(:buffer "x")))))

(ert-deftest cm/ai-server-name-helper ()
  (let ((server-name "emacs-777"))
    (should (equal (cm/ai--server-name) "emacs-777"))))

(ert-deftest cm/ai-current-context-package ()
  (with-temp-buffer
    (insert "line one\nline two\n") (goto-char (point-min))
    (rename-buffer "cm-ai-ctx" t)
    (let* ((p (cm/ai-current-context (buffer-name)))
           (pl (plist-get p :payload)))
      (should (eq (plist-get p :type) 'elisp))
      (should (equal (plist-get pl :buffer) "cm-ai-ctx"))
      (should (equal (plist-get pl :line) 1))
      ;; base-tick is exposed in meta for the write path
      (should (integerp (plist-get (plist-get p :meta) :tick))))))

(ert-deftest cm/ai-line-at-point-text-package ()
  (with-temp-buffer
    (insert "alpha\nbeta\n") (goto-char (point-min)) (rename-buffer "cm-ai-line" t)
    (let ((p (cm/ai-line-at-point (buffer-name))))
      (should (eq (plist-get p :type) 'text))
      (should (equal (plist-get p :payload) "alpha")))))

(ert-deftest cm/ai-org-subtree-not-org-is-error ()
  (with-temp-buffer
    (fundamental-mode) (rename-buffer "cm-ai-noorg" t)
    (let ((p (cm/ai-org-subtree-at-point (buffer-name))))
      (should (eq (plist-get p :type) 'error))
      (should (eq (plist-get (plist-get p :payload) :code) 'not-org-mode)))))

(ert-deftest cm/ai-get-content-is-ref ()
  (let ((cm/ai-exchange-dir (file-name-as-directory (make-temp-file "cmaix" t))))
    (with-temp-buffer
      (insert "body text") (rename-buffer "cm-ai-gc" t)
      (let* ((p (cm/ai-get-content (buffer-name)))
             (pl (plist-get p :payload)))
        (should (eq (plist-get p :type) 'ref))
        (should (file-exists-p (plist-get pl :path)))
        (should (equal (plist-get (plist-get p :meta) :buffer) "cm-ai-gc"))))))

(ert-deftest cm/ai-unknown-target-is-error ()
  (let ((p (cm/ai-current-context "no-such-buffer-xyz")))
    (should (eq (plist-get p :type) 'error))
    (should (eq (plist-get (plist-get p :payload) :code) 'unknown-target))))

(ert-deftest cm/ai-json-rendering-on-request ()
  (with-temp-buffer
    (insert "x") (rename-buffer "cm-ai-json" t)
    (let ((p (cm/ai-current-context (buffer-name) :as 'json)))
      (should (eq (plist-get p :type) 'json))
      (should (stringp (plist-get p :payload)))
      (should (string-match-p "cm-ai-json" (plist-get p :payload)))
      (should (integerp (plist-get (plist-get p :meta) :tick))))))

(ert-deftest cm/ai-diff-stats-counts ()
  (let ((s (cm/ai--diff-stats "a\nb\nc\n" "a\nB\nc\n")))
    (should (= (plist-get s :hunks) 1))
    (should (>= (plist-get s :lines) 2))))  ; -b +B

(ert-deftest cm/ai-apply-decision-thresholds ()
  (let ((cm/ai-apply-auto-max-hunks 1) (cm/ai-apply-auto-max-lines 8))
    (should (eq (cm/ai--apply-decision '(:hunks 1 :lines 2) 'auto nil) 'auto))
    (should (eq (cm/ai--apply-decision '(:hunks 3 :lines 2) 'auto nil) 'review))
    (should (eq (cm/ai--apply-decision '(:hunks 1 :lines 40) 'auto nil) 'review))
    (should (eq (cm/ai--apply-decision '(:hunks 1 :lines 2) 'force nil) 'review))
    (should (eq (cm/ai--apply-decision '(:hunks 9 :lines 9) 'skip nil) 'auto))
    (should (eq (cm/ai--apply-decision '(:hunks 1 :lines 1) 'auto t) 'review))))  ; read-only

(ert-deftest cm/ai-apply-edit-auto-applies ()
  (with-temp-buffer
    (insert "one\ntwo\nthree\n") (rename-buffer "cm-ai-apply" t)
    (let* ((tick (buffer-chars-modified-tick))
           (p (cm/ai-apply-edit (buffer-name) tick
                                '(:kind full :text "one\nTWO\nthree\n") 'auto)))
      (should (eq (plist-get p :type) 'elisp))
      (should (eq (plist-get (plist-get p :payload) :status) 'applied))
      (should (equal (buffer-substring-no-properties (point-min) (point-max))
                     "one\nTWO\nthree\n")))))

(ert-deftest cm/ai-apply-edit-stale-tick-errors ()
  (with-temp-buffer
    (insert "x\n") (rename-buffer "cm-ai-stale" t)
    (let ((p (cm/ai-apply-edit (buffer-name) 999999
                               '(:kind full :text "y\n") 'auto)))
      (should (eq (plist-get p :type) 'error))
      (should (eq (plist-get (plist-get p :payload) :code) 'stale-buffer)))))

(ert-deftest cm/ai-apply-edit-unknown-target-errors ()
  (let ((p (cm/ai-apply-edit "no-such-buf" 1 '(:kind full :text "z") 'auto)))
    (should (eq (plist-get p :type) 'error))
    (should (eq (plist-get (plist-get p :payload) :code) 'unknown-target))))

(ert-deftest cm/ai-apply-edit-review-returns-pending ()
  (with-temp-buffer
    (insert "a\nb\nc\nd\ne\nf\ng\nh\ni\nj\n") (rename-buffer "cm-ai-rev" t)
    (let* ((tick (buffer-chars-modified-tick))
           ;; force review regardless of size
           (p (cm/ai-apply-edit (buffer-name) tick
                                '(:kind full :text "A\nB\nc\nd\ne\nf\ng\nh\ni\nj\n") 'force))
           (pl (plist-get p :payload)))
      (should (eq (plist-get p :type) 'elisp))
      (should (eq (plist-get pl :status) 'pending))
      (let ((rbuf (get-buffer (plist-get pl :review-buffer))))
        (should (buffer-live-p rbuf))
        ;; buffer still unchanged until the human applies
        (should (equal (buffer-substring-no-properties (point-min) (point-max))
                       "a\nb\nc\nd\ne\nf\ng\nh\ni\nj\n"))
        ;; apply it and confirm the target changes
        (with-current-buffer rbuf (cm/ai-edit-apply))
        (should (equal (buffer-substring-no-properties (point-min) (point-max))
                       "A\nB\nc\nd\ne\nf\ng\nh\ni\nj\n"))))))

(ert-deftest cm/ai-apply-edit-invalid-text-errors ()
  (with-temp-buffer
    (insert "hello\n") (rename-buffer "cm-ai-invalid-text" t)
    (let* ((tick (buffer-chars-modified-tick))
           (p (cm/ai-apply-edit (buffer-name) tick '(:kind full :text nil) 'auto)))
      (should (eq (plist-get p :type) 'error))
      (should (eq (plist-get (plist-get p :payload) :code) 'invalid-edit-spec))
      ;; buffer untouched
      (should (equal (buffer-substring-no-properties (point-min) (point-max))
                     "hello\n")))))

;;; Replacing a buffer's contents

(ert-deftest cm/ai-replace-contents-results ()
  "Every kind of change gives the new text."
  (dolist (pair '(("" . "") ("" . "new\n") ("old\n" . "") ("same\n" . "same\n")
                  ("a\nb\nc\n" . "a\nB\nc\n") ("a\n" . "a\nb\n") ("a\nb\n" . "b\n")
                  ("aaaa" . "aa") ("aa" . "aaaa") ("é❯\n" . "é🤦❯\n") ("abc" . "xyz")))
    (with-temp-buffer
      (insert (car pair))
      (cm/ai--replace-contents (current-buffer) (cdr pair))
      (should (equal (buffer-string) (cdr pair))))))

(ert-deftest cm/ai-replace-contents-compares-only-the-change ()
  "Only the changed stretch is compared, for a limited time.
Comparing all of a large buffer takes seconds, and with little in common
between the texts it does not end."
  (let ((compare (symbol-function 'replace-region-contents))
        (lines (mapconcat #'number-to-string (number-sequence 1 2000) "\n"))
        calls)
    (cl-letf (((symbol-function 'replace-region-contents)
               (lambda (beg end source &optional max-secs &rest more)
                 (push (list (- end beg) (length source) max-secs) calls)
                 (apply compare beg end source max-secs more))))
      (with-temp-buffer
        (insert lines)
        (goto-char (point-min))
        (search-forward "\n1500")
        (cm/ai--replace-contents (current-buffer)
                                 (string-replace "\n1000\n" "\n1000 é\n" lines))
        (should (looking-back "\n1500" (pos-bol 0)))
        (should (equal calls (list (list 0 2 cm/ai--replace-max-secs))))))))

(ert-deftest cm/ai-edit-apply-refuses-stale ()
  (with-temp-buffer
    (insert "orig\n") (rename-buffer "cm-ai-rev2" t)
    (let* ((tick (buffer-chars-modified-tick))
           (p (cm/ai-apply-edit (buffer-name) tick '(:kind full :text "new\n") 'force))
           (rbuf (get-buffer (plist-get (plist-get p :payload) :review-buffer))))
      ;; mutate the target after the review was created -> apply must refuse
      (insert "sneaky\n")
      (with-current-buffer rbuf
        (should-error (cm/ai-edit-apply) :type 'user-error))
      ;; target keeps its (mutated) content, edit not applied
      (should (string-match-p "sneaky" (buffer-string))))))

(provide 'cm-ai-bridge-tests)
;;; cm-ai-bridge-tests.el ends here
