;;; cm-agent-actions.el --- Actions that linked agents call in this Emacs  -*- lexical-binding: t; -*-
;;; Commentary:
;; The actions an agent on a link (see `cm-agent-link') uses to see where
;; Jim is and to change text: context, visible windows, text around point,
;; whole buffers, project and directory facts, edits through the review gate
;; of `cm/ai-apply-edit', and eval.  They reuse the buffer logic of
;; `cm-ai-bridge', but nothing here writes `~/.emacs-ai/': the agent may run
;; on another machine, so whole-buffer text travels in a `files' object that
;; the agent-side script writes locally.
;;
;; Results are `json-serialize' values: alists with symbol keys, vectors for
;; arrays, `t', `:false', `:null'.  A buffer argument that names no live
;; buffer is the error `unknown_target'.
;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'project)
(require 'cm-agent-link)
(require 'cm-ai-bridge)

(declare-function flymake-diagnostics "flymake")
(declare-function flymake-diagnostic-type "flymake")
(declare-function flymake--severity "flymake")
(declare-function eglot-current-server "eglot")

(defvar flymake-mode)

(defconst cm/agent-actions-git-timeout 5
  "Seconds a git call made for an action may take.")

(defvar cm/agent-actions-max-changed-paths 200
  "Most changed paths the `project' action lists.")

(defvar cm/agent-actions-max-directory-entries 500
  "Most entries the `directory' action lists.")

(defconst cm/agent-actions-default-nearby-lines 5
  "Lines either side of point the `text' action's `nearby' scope gives.")

;;;; Helpers

(defun cm/agent-actions--bool (value)
  "Return the JSON true when VALUE is non-nil, else `:false'."
  (if value t :false))

(defun cm/agent-actions--string-or-null (value)
  "Return VALUE when it is a nonempty string, else `:null'."
  (if (and (stringp value) (not (string-empty-p value))) value :null))

(defun cm/agent-actions--buffer (args)
  "Return the live buffer ARGS' `buffer' names, or the one Jim is looking at.
A `buffer' naming no live buffer signals `unknown_target'; one that is not
a string signals `bad_args'."
  (let ((name (alist-get 'buffer args)))
    (when (and name (not (stringp name)))
      (cm/agent-link-error "bad_args" "Argument buffer must be a string"))
    (or (cm/ai--resolve-buffer name)
        (cm/agent-link-error "unknown_target" "No live buffer for %S" name))))

(defun cm/agent-actions--region ()
  "Return the active region of the current buffer as a result value, or `:null'."
  (if (use-region-p)
      `((start_line . ,(line-number-at-pos (region-beginning)))
        (end_line . ,(line-number-at-pos (region-end)))
        (chars . ,(- (region-end) (region-beginning))))
    :null))

;;;; context, visible

(defun cm/agent-actions--context (_link args)
  "Return the editing context of the buffer ARGS names."
  (with-current-buffer (cm/agent-actions--buffer args)
    `((file . ,(or (buffer-file-name) ""))
      (buffer . ,(buffer-name))
      (mode . ,(symbol-name major-mode))
      (line . ,(line-number-at-pos))
      (column . ,(current-column))
      (org_path . ,(vconcat (cm/ai--org-heading-path)))
      (modified . ,(cm/agent-actions--bool (buffer-modified-p)))
      (region . ,(cm/agent-actions--region))
      (tick . ,(buffer-chars-modified-tick)))))

(defun cm/agent-actions--visible (_link _args)
  "Return the buffers shown in the windows of the frames on screen.
Those are the visible frames that are not child frames, see
`cm/ai--shown-frame-p'."
  (let (windows)
    (walk-windows
     (lambda (win)
       (when (cm/ai--shown-frame-p (window-frame win))
         (with-current-buffer (window-buffer win)
           (push `((buffer . ,(buffer-name))
                   (file . ,(cm/agent-actions--string-or-null (buffer-file-name)))
                   (mode . ,(symbol-name major-mode))
                   (modified . ,(cm/agent-actions--bool (buffer-modified-p)))
                   (selected . ,(cm/agent-actions--bool (eq win (selected-window))))
                   (terminal . ,(cm/agent-actions--bool
                                 (cm/ai--terminal-buffer-p (current-buffer))))
                   (start_line . ,(line-number-at-pos (window-start win) t))
                   (end_line . ,(line-number-at-pos (window-end win t) t))
                   (point_line . ,(line-number-at-pos (window-point win) t)))
                 windows))))
     nil 'visible)
    `((windows . ,(vconcat (nreverse windows))))))

;;;; text, content

(defun cm/agent-actions--text (_link args)
  "Return the text of ARGS' `scope' around point in the buffer ARGS names."
  (let ((scope (alist-get 'scope args))
        (lines (alist-get 'lines args)))
    (unless (member scope '("line" "paragraph" "region-or-paragraph"
                            "org-subtree" "nearby"))
      (cm/agent-link-error
       "bad_args" "Argument scope must be line, paragraph, region-or-paragraph, org-subtree or nearby"))
    (when (and lines (not (and (integerp lines) (>= lines 0))))
      (cm/agent-link-error "bad_args" "Argument lines must be a nonnegative integer"))
    (with-current-buffer (cm/agent-actions--buffer args)
      (let ((found (pcase scope
                     ("line" (cm/ai--text-line))
                     ("paragraph" (cm/ai--text-paragraph))
                     ("region-or-paragraph" (cm/ai--text-region-or-paragraph))
                     ("org-subtree"
                      (or (cm/ai--text-org-subtree)
                          (cm/agent-link-error "bad_args"
                                               "Buffer %s is not in org-mode"
                                               (buffer-name))))
                     ("nearby" (cm/ai--text-nearby
                                (or lines cm/agent-actions-default-nearby-lines))))))
        `((buffer . ,(buffer-name))
          (scope . ,scope)
          (text . ,(nth 0 found))
          (start_line . ,(nth 1 found))
          (end_line . ,(nth 2 found))
          (tick . ,(buffer-chars-modified-tick)))))))

(defun cm/agent-actions--content (_link args)
  "Return the whole text of the buffer ARGS names, in `files'."
  (with-current-buffer (cm/agent-actions--buffer args)
    `((buffer . ,(buffer-name))
      (file . ,(or (buffer-file-name) ""))
      (mode . ,(symbol-name major-mode))
      (tick . ,(buffer-chars-modified-tick))
      (files . ((content . ,(buffer-substring-no-properties
                             (point-min) (point-max))))))))

;;;; project, directory

(defun cm/agent-actions--git (root &rest git-args)
  "Run git with GIT-ARGS in ROOT and return its output lines, or nil.
Return nil when git fails, is missing, or takes over
`cm/agent-actions-git-timeout' seconds.  The `timeout' program, when
installed, enforces the limit even while Emacs cannot run timers."
  (when (and (executable-find "git") (not (file-remote-p root)))
    (let ((default-directory root)
          (limit (number-to-string cm/agent-actions-git-timeout))
          (timeout (executable-find "timeout")))
      (with-timeout (cm/agent-actions-git-timeout nil)
        (with-temp-buffer
          (when (zerop (if timeout
                           (apply #'call-process timeout nil '(t nil) nil
                                  limit "git" "--no-optional-locks" git-args)
                         (apply #'call-process "git" nil '(t nil) nil
                                "--no-optional-locks" git-args)))
            (split-string (buffer-string) "\n" t)))))))

(defun cm/agent-actions--branch (header)
  "Return the branch name in the `git status -b' line HEADER, or nil."
  (when (string-prefix-p "## " header)
    (let ((text (substring header 3)))
      (cond
       ((string-prefix-p "No commits yet on " text) (substring text 18))
       ((string-prefix-p "HEAD (no branch)" text) nil)
       (t (car (split-string text "\\(\\.\\.\\.\\| \\)")))))))

(defun cm/agent-actions--git-state (root)
  "Return git facts about ROOT as a list.
The list is (BRANCH STAGED UNSTAGED UNTRACKED CHANGED TRUNCATED).
Return nil when ROOT is not in a git work tree.  CHANGED is a list of
`(PATH . STATUS)' cells, at most `cm/agent-actions-max-changed-paths'."
  (let ((lines (cm/agent-actions--git root "status" "--porcelain=v1" "-b")))
    (when lines
      (let ((staged 0) (unstaged 0) (untracked 0) (changed nil) (count 0))
        (dolist (line (cdr lines))
          (when (> (length line) 3)
            (let ((x (aref line 0)) (y (aref line 1)))
              (cond ((and (eq x ?\?) (eq y ?\?)) (cl-incf untracked))
                    (t (unless (eq x ?\s) (cl-incf staged))
                       (unless (eq y ?\s) (cl-incf unstaged))))
              (cl-incf count)
              (when (<= count cm/agent-actions-max-changed-paths)
                (push (cons (substring line 3) (substring line 0 2)) changed)))))
        (list (cm/agent-actions--branch (car lines)) staged unstaged untracked
              (nreverse changed)
              (> count cm/agent-actions-max-changed-paths))))))

(defun cm/agent-actions--flymake-counts ()
  "Return flymake error and warning counts for the current buffer, or `:null'."
  (if (and (bound-and-true-p flymake-mode) (fboundp 'flymake-diagnostics))
      (let ((errors 0) (warnings 0))
        (dolist (diag (flymake-diagnostics))
          (let ((severity (if (fboundp 'flymake--severity)
                              (flymake--severity (flymake-diagnostic-type diag))
                            0)))
            (cond ((>= severity 2) (cl-incf errors))
                  ((= severity 1) (cl-incf warnings)))))
        `((errors . ,errors) (warnings . ,warnings)))
    :null))

(defun cm/agent-actions--project-buffers (root)
  "Return the file buffers visiting files under ROOT as a vector of results."
  (vconcat
   (delq nil
         (mapcar
          (lambda (buf)
            (let ((file (buffer-file-name buf)))
              (when (and file (file-in-directory-p file root))
                (with-current-buffer buf
                  `((buffer . ,(buffer-name))
                    (file . ,file)
                    (modified . ,(cm/agent-actions--bool (buffer-modified-p)))
                    (flymake . ,(cm/agent-actions--flymake-counts))
                    (eglot . ,(cm/agent-actions--bool
                               (and (fboundp 'eglot-current-server)
                                    (eglot-current-server)))))))))
          (buffer-list)))))

(defun cm/agent-actions--directory-arg (args)
  "Return the absolute directory ARGS' `dir' names, or nil without one.
Signal `bad_args' when it is not a directory."
  (let ((dir (alist-get 'dir args)))
    (when dir
      (unless (stringp dir)
        (cm/agent-link-error "bad_args" "Argument dir must be a string"))
      (unless (file-directory-p dir)
        (cm/agent-link-error "bad_args" "%s is not a directory" dir))
      (file-name-as-directory (expand-file-name dir)))))

(defun cm/agent-actions--project (_link args)
  "Return facts about the project of ARGS' `dir' or `buffer'."
  (let* ((dir (or (cm/agent-actions--directory-arg args)
                  (buffer-local-value 'default-directory
                                      (cm/agent-actions--buffer args))))
         (project (let ((default-directory dir)) (project-current)))
         (root (file-name-as-directory
                (expand-file-name (if project (project-root project) dir))))
         (git (cm/agent-actions--git-state root)))
    `((root . ,root)
      (name . ,(file-name-nondirectory (directory-file-name root)))
      (git . ,(cm/agent-actions--bool git))
      (branch . ,(cm/agent-actions--string-or-null (nth 0 git)))
      (staged . ,(or (nth 1 git) 0))
      (unstaged . ,(or (nth 2 git) 0))
      (untracked . ,(or (nth 3 git) 0))
      (changed . ,(vconcat (mapcar (lambda (cell)
                                     `((path . ,(car cell)) (status . ,(cdr cell))))
                                   (nth 4 git))))
      (truncated . ,(cm/agent-actions--bool (nth 5 git)))
      (buffers . ,(cm/agent-actions--project-buffers root)))))

(defun cm/agent-actions--directory (_link args)
  "Return the entries of the directory ARGS' `dir' names."
  (let ((dir (or (cm/agent-actions--directory-arg args)
                 (cm/agent-link-error "bad_args" "Argument dir is required")))
        (entries nil))
    (dolist (item (directory-files-and-attributes dir nil nil t))
      (unless (member (car item) '("." ".."))
        (push item entries)))
    (setq entries (sort entries (lambda (a b) (string< (car a) (car b)))))
    (let* ((truncated (> (length entries) cm/agent-actions-max-directory-entries))
           (shown (seq-take entries cm/agent-actions-max-directory-entries)))
      `((dir . ,dir)
        (entries
         . ,(vconcat
             (mapcar
              (lambda (item)
                (let* ((attrs (cdr item))
                       (file (expand-file-name (car item) dir))
                       (buf (find-buffer-visiting file)))
                  `((name . ,(car item))
                    (type . ,(pcase (file-attribute-type attrs)
                               ('t "directory")
                               ((pred stringp) "symlink")
                               (_ "file")))
                    (size . ,(or (file-attribute-size attrs) 0))
                    (mtime . ,(format-time-string
                               "%FT%T%z" (file-attribute-modification-time attrs)))
                    (open . ,(cm/agent-actions--bool buf))
                    (modified . ,(cm/agent-actions--bool
                                  (and buf (buffer-modified-p buf)))))))
              shown)))
        (truncated . ,(cm/agent-actions--bool truncated))))))

;;;; edit, eval

(defun cm/agent-actions--edit (_link args)
  "Apply ARGS' `text' to the buffer ARGS names through the review gate.
ARGS must name the buffer: an edit never defaults to the buffer Jim is
looking at, which may have changed since the agent read it."
  (let* ((_ (cm/agent-link--arg args 'buffer
                                (lambda (name)
                                  (and (stringp name) (not (string-empty-p name))))
                                "a buffer name or file path"))
         (buf (cm/agent-actions--buffer args))
         (tick (cm/agent-link--arg args 'tick #'integerp "an integer"))
         (text (cm/agent-link--arg args 'text #'stringp "a string"))
         (review (pcase (or (alist-get 'review args) "auto")
                   ("auto" nil)
                   ("force" 'force)
                   ("skip" 'skip)
                   (_ (cm/agent-link-error
                       "bad_args" "Argument review must be auto, force or skip"))))
         (pkg (cm/ai-apply-edit (buffer-name buf) tick
                                (list :kind 'full :text text) review))
         (payload (plist-get pkg :payload)))
    (pcase (plist-get pkg :type)
      ('elisp
       (let ((status (plist-get payload :status)))
         (append `((status . ,(symbol-name status))
                   (buffer . ,(buffer-name buf)))
                 (when (eq status 'pending)
                   `((review_buffer . ,(plist-get payload :review-buffer))))
                 `((hunks . ,(plist-get payload :hunks))
                   (lines . ,(plist-get payload :lines))))))
      ('error
       (let ((code (plist-get payload :code))
             (message (plist-get payload :message)))
         (pcase code
           ('stale-buffer
            `((error . ((code . "stale_buffer")
                        (message . ,message)
                        (expected . ,(plist-get payload :expected))
                        (actual . ,(plist-get payload :actual))))))
           ('unknown-target (cm/agent-link-error "unknown_target" "%s" message))
           (_ (cm/agent-link-error "bad_args" "%s" message)))))
      (_ (cm/agent-link-error "bad_result" "Unexpected edit package")))))

(defun cm/agent-actions--eval (_link args)
  "Evaluate the one form in ARGS' `expr' and return its printed value."
  (let ((expr (cm/agent-link--arg args 'expr #'stringp "a string")))
    (condition-case err
        (let* ((read (read-from-string expr))
               (rest (substring expr (cdr read))))
          (unless (string-match-p "\\`[ \t\n\r]*\\'" rest)
            (error "Text after the first form: %s" (string-trim rest)))
          (let ((print-length nil) (print-level nil)
                (print-circle t))
            `((value . ,(prin1-to-string (eval (car read) t))))))
      (error (cm/agent-link-error "eval_error" "%s" (error-message-string err))))))

;;;; Registration

(defconst cm/agent-actions--buffer-property
  '(buffer . ((type . "string")
              (description . "Buffer name or file path; default is the buffer Jim is looking at, preferring any window on screen that is no terminal")))
  "JSON Schema property for the `buffer' argument.")

(cm/agent-link-define-action
 "context" "Editing context"
 "Where Jim is: file, buffer, mode, line, column, org heading path, modified flag, active region and the buffer's tick."
 (list cm/agent-actions--buffer-property) nil #'cm/agent-actions--context)

(cm/agent-link-define-action
 "visible" "Visible buffers"
 "The buffers in the windows of every visible frame (popup child frames excluded), with their first, last and point lines."
 nil nil #'cm/agent-actions--visible)

(cm/agent-link-define-action
 "text" "Text around point"
 "Text of a scope around point, with its start and end lines and the buffer's tick."
 (list cm/agent-actions--buffer-property
       '(scope . ((type . "string")
                  (enum . ["line" "paragraph" "region-or-paragraph" "org-subtree" "nearby"])))
       '(lines . ((type . "integer")
                  (description . "Lines either side of point for nearby; default 5"))))
 '(scope) #'cm/agent-actions--text)

(cm/agent-link-define-action
 "content" "Whole buffer"
 "The whole text of a buffer in files.content, with its tick."
 (list cm/agent-actions--buffer-property) nil #'cm/agent-actions--content)

(cm/agent-link-define-action
 "project" "Project facts"
 "Root, name, git branch and changes, open buffers with modified flags, flymake counts and eglot presence."
 (list cm/agent-actions--buffer-property
       '(dir . ((type . "string") (description . "A directory instead of a buffer's"))))
 nil #'cm/agent-actions--project)

(cm/agent-link-define-action
 "directory" "Directory listing"
 "Entries of a directory: name, type, size, mtime, and whether a buffer visits them."
 '((dir . ((type . "string"))))
 '(dir) #'cm/agent-actions--directory)

(cm/agent-link-define-action
 "edit" "Replace buffer text"
 "Replace a buffer's whole text through Jim's review gate; the tick must match the one last read."
 (list '(buffer . ((type . "string") (description . "Buffer name or file path")))
       '(tick . ((type . "integer")))
       '(text . ((type . "string")))
       '(staged . ((type . "string") (description . "ID of a staged text, instead of text")))
       '(review . ((type . "string") (enum . ["auto" "force" "skip"]))))
 '(buffer tick) #'cm/agent-actions--edit)

(cm/agent-link-define-action
 "eval" "Evaluate elisp"
 "Read one form from expr, evaluate it with lexical binding, and return its printed value."
 '((expr . ((type . "string"))))
 '(expr) #'cm/agent-actions--eval)

(provide 'cm-agent-actions)
;;; cm-agent-actions.el ends here
