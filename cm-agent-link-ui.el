;;; cm-agent-link-ui.el --- Commands and views for agent links  -*- lexical-binding: t; -*-
;;; Commentary:
;; What Jim touches of `cm-agent-link': linking an agent's terminal block
;; (Emacs types a runnable connect line into it), unlinking, a picker for
;; which agent an interaction goes to, pushing text to an agent through
;; Rex, and a `list-buffers'-style view of the links.  Every command needs
;; rexel 0.8.0 or later.
;; See docs/plans/2026-12-07-emacs-agent-link-design.md.
;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'tabulated-list)
(require 'cm-agent-link)

(defvar ghostel-program-status)

;; --- Connect line and typing -------------------------------------------------

(defun cm/agent-link--shell-quote (string)
  "Return STRING in single quotes for a POSIX shell."
  (concat "'" (string-replace "'" "'\\''" string) "'"))

(defun cm/agent-link--connect-line (link)
  "Return the shell line that makes the agent accept LINK.
The label and the token are single-quoted, so the shell passes them on
as they are."
  (format "emacs-link accept --emacs %s --token %s  # [emacs-link] This Emacs offers you a link: run this command, then `emacs-link help`."
          (cm/agent-link--shell-quote (cm/agent-link-label))
          (cm/agent-link--shell-quote (cm/agent-link-token link))))

(defconst cm/agent-link--enter-key
  '((type . "key")
    (payload . ((key . "enter") (mods . "") (consumed_mods . "") (text . "\r")
                (unshifted_codepoint . 13) (composing . :false) (action . "press"))))
  "The `block.event' event that presses Enter in a terminal block.
It is how a keyboard reports Enter: key \"enter\", text CR, and
codepoint 13.  A key event with empty text submits nothing in bash.")

(defconst cm/agent-link--type-max-bytes 262144
  "Most bytes of UTF-8 text typed into a terminal block at once.
A `block.event' frame near a megabyte makes Rex drop the connection.")

(defconst cm/agent-link--type-timeout 10
  "Seconds typing may take before it is reported as not finished.")

(defun cm/agent-link--check-type-size (text)
  "Signal a `user-error' when TEXT is too large to type into a block.
That is more than `cm/agent-link--type-max-bytes' bytes in UTF-8."
  (let ((bytes (length (encode-coding-string text 'utf-8 t))))
    (when (> bytes cm/agent-link--type-max-bytes)
      (user-error "The text takes %d bytes; at most %d can be typed into a block"
                  bytes cm/agent-link--type-max-bytes))))

(defun cm/agent-link--type (link text)
  "Paste TEXT into LINK's terminal block, then press Enter.
Two `block.event' requests: the paste, and after it succeeds the Enter
key.  The terminal's `input' method is not used, as it needs a newer
control API revision than rexel speaks.  Signal a `user-error' when TEXT
is too large (see `cm/agent-link--check-type-size') or the link's server
is unreachable.  A failure Rex reports afterwards is shown as a message,
and a failed paste sends no Enter.  When the two requests are not both
answered within `cm/agent-link--type-timeout' seconds, a message says
that typing did not finish."
  (cm/agent-link--check-type-size text)
  (unless (cm/agent-link--connected-p (cm/agent-link-host link))
    (user-error "Server of %s is unreachable" (cm/agent-link-name link)))
  (let* ((host (cm/agent-link-host link))
         (name (cm/agent-link-name link))
         (sid (cm/agent-link-session-id link))
         (bid (cm/agent-link-block-id link))
         (timer (run-at-time cm/agent-link--type-timeout nil
                             (lambda ()
                               (message "Agent %s: typing did not finish" name)))))
    (cl-flet ((send (event then)
                (cm/agent-link--request
                 host "block.event"
                 `((session_id . ,sid) (block_id . ,bid) (event . ,event))
                 (lambda (_result err)
                   (cond
                    (err (cancel-timer timer)
                         (message "Agent %s: typing failed: %s" name
                                  (alist-get 'message err)))
                    (then (funcall then))
                    (t (cancel-timer timer)))))))
      (condition-case err
          (send `((type . "paste") (payload . ((text . ,text))))
                (lambda () (send cm/agent-link--enter-key nil)))
        (error (cancel-timer timer)
               (signal (car err) (cdr err)))))))

(defun cm/agent-link--ensure-available ()
  "Signal a `user-error' saying why, unless agent links work here."
  (unless (cm/agent-link-available-p)
    (user-error (if (cm/agent-link-supported-p)
                    "Agent links need rexel 0.8.0 or later"
                  "Agent links are not set up on Windows yet: see docs/agent-guide/windows.md"))))

;; --- Blocks ------------------------------------------------------------------

(defun cm/agent-link--agent-buffer-p (buffer)
  "Return non-nil when BUFFER reports a running agent program."
  (with-current-buffer buffer (bound-and-true-p ghostel-program-status)))

(defun cm/agent-link--agent-first-buffers ()
  "Return the attached rexel block buffers, buffers with an agent first."
  (let ((buffers (cm/agent-link--block-buffers)))
    (append (seq-filter #'cm/agent-link--agent-buffer-p buffers)
            (seq-remove #'cm/agent-link--agent-buffer-p buffers))))

(defun cm/agent-link--pick-block-buffer (prompt)
  "Return a rexel block buffer: the only one, else one picked with PROMPT.
Buffers with an agent come first.  Signal a `user-error' with none."
  (let ((buffers (or (cm/agent-link--agent-first-buffers)
                     (user-error "No Rex block is attached: C-x p t or M-x rexel-attach"))))
    (if (cdr buffers)
        (let ((names (mapcar #'buffer-name buffers)))
          (get-buffer
           (completing-read
            prompt
            (lambda (string pred action)
              (if (eq action 'metadata)
                  '(metadata
                    (display-sort-function . identity)
                    (annotation-function
                     . (lambda (name)
                         (and (cm/agent-link--agent-buffer-p (get-buffer name))
                              "  agent"))))
                (complete-with-action action names string pred)))
            nil t)))
      (car buffers))))

(defun cm/agent-link--buffer-name (buffer)
  "Return the name a link to the block of BUFFER should get."
  (or (cm/agent-link--session-label buffer) (buffer-name buffer)))

;; --- Commands ----------------------------------------------------------------

;;;###autoload
(defun cm/agent-link ()
  "Link the agent in the Rex block at point, or in a picked attached block.
Paste a runnable connect line into the block; the link stays `pending'
until the agent runs it."
  (interactive)
  (cm/agent-link--ensure-available)
  (let* ((buffer (if (cm/agent-link--block-location)
                     (current-buffer)
                   (cm/agent-link--pick-block-buffer "Link agent in block: ")))
         (location (or (cm/agent-link--block-location buffer)
                       (user-error "%s is not a Rex block" (buffer-name buffer))))
         (link (cm/agent-link--add (nth 0 location) (nth 1 location) (nth 2 location)
                                   (cm/agent-link--buffer-name buffer))))
    (cm/agent-link--type link (cm/agent-link--connect-line link))
    (message "Linking %s: the agent has to run the connect line" (cm/agent-link-name link))))

(defun cm/agent-link--annotation (link)
  "Return the completion annotation of LINK: host, state and program."
  (format "  %s  %s%s" (or (cm/agent-link-host link) "local")
          (cm/agent-link-state link)
          (if (cm/agent-link-program link)
              (concat "  " (cm/agent-link-program link))
            "")))

(defun cm/agent-link-read (prompt)
  "Return a link, asking with PROMPT when there are several.
One link is returned without a question; the current link is the default
of the question.  Signal a `user-error' when there are no links."
  (cm/agent-link--ensure-available)
  (let ((links (reverse cm/agent-link--links)))
    (cond
     ((null links) (user-error "No agent is linked: M-x cm/agent-link"))
     ((null (cdr links)) (car links))
     (t
      (let* ((names (mapcar #'cm/agent-link-name links))
             (default (and (memq cm/agent-link--current links)
                           (cm/agent-link-name cm/agent-link--current)))
             (choice (completing-read
                      prompt
                      (lambda (string pred action)
                        (if (eq action 'metadata)
                            `(metadata
                              (display-sort-function . identity)
                              (annotation-function
                               . ,(lambda (name)
                                    (when-let* ((link (seq-find
                                                       (lambda (l) (equal (cm/agent-link-name l) name))
                                                       links)))
                                      (cm/agent-link--annotation link)))))
                          (complete-with-action action names string pred)))
                      nil t nil nil default)))
        (or (seq-find (lambda (l) (equal (cm/agent-link-name l) choice)) links)
            (user-error "No agent named %s" choice)))))))

;;;###autoload
(defun cm/agent-unlink ()
  "Close a link, picked when there are several."
  (interactive)
  (let ((link (cm/agent-link-read "Unlink agent: ")))
    (cm/agent-link--remove link)
    (message "Unlinked %s" (cm/agent-link-name link))))

;;;###autoload
(defun cm/consult-agents ()
  "Pick the agent interactions go to by default, and make it current."
  (interactive)
  (let ((link (cm/agent-link-read "Current agent: ")))
    (setq cm/agent-link--current link)
    (cm/agent-link--changed)
    (message "Current agent: %s" (cm/agent-link-name link))))

(defun cm/agent-push--default ()
  "Default text for `cm/agent-push': a request to answer the review here, if any."
  (when (and (derived-mode-p 'diff-review-mode) buffer-file-name)
    (format "Work through the open threads of the review %s, as ~/.config/emacs/docs/agent-guide/code-review.md describes."
            (abbreviate-file-name buffer-file-name))))

(defun cm/agent-push--target ()
  "Return (LINK . RUNNING): the link to push to, and whether an agent runs there.
With links, LINK is one picked by `cm/agent-link-read', and RUNNING is
non-nil when it is `ok' with a known program.  With none, LINK is a
transient link to an attached block, so pushing works before any link
exists, and RUNNING is non-nil when that block's buffer reports an agent
program."
  (if cm/agent-link--links
      (let ((link (cm/agent-link-read "Push to agent: ")))
        (cons link (and (eq (cm/agent-link-state link) 'ok)
                        (cm/agent-link-program link)
                        t)))
    (let* ((buffer (cm/agent-link--pick-block-buffer "Push to block: "))
           (location (or (cm/agent-link--block-location buffer)
                         (user-error "%s is not a Rex block" (buffer-name buffer)))))
      (cons (cm/agent-link--make :host (nth 0 location)
                                 :session-id (nth 1 location) :block-id (nth 2 location)
                                 :name (buffer-name buffer))
            (and (cm/agent-link--agent-buffer-p buffer) t)))))

;;;###autoload
(defun cm/agent-push (text)
  "Type TEXT into an agent's Rex block and press RET.
Interactively, TEXT is the active region, else read from the minibuffer;
in a review's overview the default asks the agent to answer the review.
Pasting asks first unless the block's agent is known to be running.
Text over `cm/agent-link--type-max-bytes' bytes is refused."
  (interactive
   (list (if (progn (cm/agent-link--ensure-available) (use-region-p))
             (buffer-substring-no-properties (region-beginning) (region-end))
           (let ((default (cm/agent-push--default)))
             (read-string (if default "Push to agent (RET for the review): " "Push to agent: ")
                          nil nil default)))))
  (cm/agent-link--ensure-available)
  (cm/agent-link--check-type-size text)
  (pcase-let ((`(,link . ,running) (cm/agent-push--target)))
    (unless (or running
                (y-or-n-p (format "No agent is known to run in %s; paste anyway? "
                                  (cm/agent-link-name link))))
      (user-error "Not pushed"))
    (cm/agent-link--type link text)
    (message "Pushed to %s" (cm/agent-link-name link))))

;; --- The links list ----------------------------------------------------------

(defvar-local cm/agent-links--marked nil
  "The links marked in this list, for `cm/agent-links-close-marked'.")

(defvar cm/agent-links-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map tabulated-list-mode-map)
    (define-key map (kbd "RET") #'cm/agent-links-open)
    (define-key map "k" #'cm/agent-links-close)
    (define-key map "m" #'cm/agent-links-mark)
    (define-key map "u" #'cm/agent-links-unmark)
    (define-key map "x" #'cm/agent-links-close-marked)
    (define-key map "g" #'cm/agent-links-refresh)
    (define-key map "c" #'cm/agent-links-set-current)
    map)
  "Keymap of `cm/agent-links-mode'.")

(define-derived-mode cm/agent-links-mode tabulated-list-mode "Agent Links"
  "Major mode listing the agent links of this Emacs.
\\{cm/agent-links-mode-map}"
  (setq tabulated-list-format [("Agent" 20 t) ("Host" 12 t) ("Health" 9 t)
                               ("State" 26 t) ("Since" 8 nil)]
        tabulated-list-padding 2)
  (tabulated-list-init-header)
  (add-hook 'cm/agent-link-changed-hook #'cm/agent-links--redraw))

(defun cm/agent-links--since (link)
  "Return how long ago LINK entered its state, like \"5m\"."
  (let ((secs (max 0 (round (- (cm/agent-link--now) (cm/agent-link-since link))))))
    (cond ((< secs 60) (format "%ds" secs))
          ((< secs 3600) (format "%dm" (/ secs 60)))
          ((< secs 86400) (format "%dh" (/ secs 3600)))
          (t (format "%dd" (/ secs 86400))))))

(defun cm/agent-links--health (link)
  "Return LINK's state as a string with its health face."
  (propertize (symbol-name (cm/agent-link-state link))
              'face (pcase (cm/agent-link-state link)
                      ('ok 'cm/agent-link-ok)
                      ('broken 'cm/agent-link-bad)
                      (_ 'cm/agent-link-warn))))

(defun cm/agent-links--entry (link)
  "Return the `tabulated-list-entries' item of LINK."
  (list link
        (vector (concat (if (eq link cm/agent-link--current) "* " "")
                        (cm/agent-link-name link))
                (or (cm/agent-link-host link) "local")
                (cm/agent-links--health link)
                (or (cm/agent-link-program link)
                    (cm/agent-link-reason link) "")
                (cm/agent-links--since link))))

(defun cm/agent-links--render ()
  "Print the links into the current list buffer, keeping the marks."
  (setq cm/agent-links--marked (seq-filter (lambda (l) (memq l cm/agent-link--links))
                                           cm/agent-links--marked)
        tabulated-list-entries (mapcar #'cm/agent-links--entry
                                       (reverse cm/agent-link--links)))
  (tabulated-list-print t)
  (save-excursion
    (goto-char (point-min))
    (while (not (eobp))
      (when (memq (tabulated-list-get-id) cm/agent-links--marked)
        (tabulated-list-put-tag "*"))
      (forward-line 1))))

(defun cm/agent-links--redraw ()
  "Re-render the `*Agent Links*' buffer when it is alive."
  (when-let* ((buffer (get-buffer "*Agent Links*")))
    (with-current-buffer buffer
      (cm/agent-links--render))))

(defun cm/agent-links--at-point ()
  "Return the link on the current line, or signal a `user-error'."
  (let ((id (tabulated-list-get-id)))
    (if (cm/agent-link-p id) id (user-error "No agent link on this line"))))

;;;###autoload
(defun cm/agent-links ()
  "Show the agent links in the `*Agent Links*' buffer, and return it."
  (interactive)
  (cm/agent-link--ensure-available)
  (let ((buffer (get-buffer-create "*Agent Links*")))
    (with-current-buffer buffer
      (unless (derived-mode-p 'cm/agent-links-mode)
        (cm/agent-links-mode))
      (cm/agent-links--render))
    (when (called-interactively-p 'any)
      (pop-to-buffer-same-window buffer))
    buffer))

(defun cm/agent-links-open ()
  "Show the terminal of the link on this line in the selected window."
  (interactive)
  (let* ((link (cm/agent-links--at-point))
         (buffer (cm/agent-link--block-buffer link)))
    (if buffer
        (switch-to-buffer buffer)
      (cm/agent-link--show-block link))))

(defun cm/agent-links-close ()
  "Close the link on this line."
  (interactive)
  (cm/agent-link--remove (cm/agent-links--at-point)))

(defun cm/agent-links-mark ()
  "Mark the link on this line for `cm/agent-links-close-marked'."
  (interactive)
  (cl-pushnew (cm/agent-links--at-point) cm/agent-links--marked)
  (tabulated-list-put-tag "*" t))

(defun cm/agent-links-unmark ()
  "Remove the mark of the link on this line."
  (interactive)
  (setq cm/agent-links--marked (delq (cm/agent-links--at-point) cm/agent-links--marked))
  (tabulated-list-put-tag " " t))

(defun cm/agent-links-close-marked ()
  "Close every marked link."
  (interactive)
  (let ((marked cm/agent-links--marked))
    (setq cm/agent-links--marked nil)
    (dolist (link marked)
      (when (memq link cm/agent-link--links)
        (cm/agent-link--remove link)))))

(defun cm/agent-links-set-current ()
  "Make the link on this line the current agent."
  (interactive)
  (setq cm/agent-link--current (cm/agent-links--at-point))
  (cm/agent-link--changed))

(defun cm/agent-links-refresh ()
  "Re-render the list, and ask each reachable agent's block for its program.
The list is rendered again when the answers arrive."
  (interactive)
  (cm/agent-links--render)
  (let ((buffer (current-buffer)))
    (dolist (link cm/agent-link--links)
      (when (cm/agent-link--connected-p (cm/agent-link-host link))
        (condition-case err
            (cm/agent-link--request
             (cm/agent-link-host link) "block.method"
             `((session_id . ,(cm/agent-link-session-id link))
               (block_id . ,(cm/agent-link-block-id link))
               (method . "program_status"))
             (lambda (result err)
               (when (and (not err) (memq link cm/agent-link--links))
                 (setf (cm/agent-link-program link) (cm/agent-link--program-state result))
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer (cm/agent-links--render))))))
          (error (message "Agent %s: %s" (cm/agent-link-name link)
                          (error-message-string err))))))))

(provide 'cm-agent-link-ui)
;;; cm-agent-link-ui.el ends here
