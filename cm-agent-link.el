;;; cm-agent-link.el --- Links between this Emacs and agents over Rex  -*- lexical-binding: t; -*-
;;; Commentary:
;; A link lets an agent running in a Rex terminal call actions this Emacs
;; declares on the Rex servers it reaches through rexel.  Each link belongs
;; to one terminal block and carries a random token, the agent's proof; the
;; agent passes it with every call.  Every declared action runs through
;; `cm/agent-link--dispatch', which checks the token and the calling block,
;; turns a staged text into a `text' argument, catches errors into error
;; results, and pages a result whose JSON is too large for one reply.
;;
;; All Rex access goes through the adapter functions below, so the rest of
;; the library loads and runs without rexel, and tests replace them.  The
;; library loads without the rexel feature it needs; `cm/agent-link-install'
;; does nothing until rexel offers client actions.
;; See docs/plans/2026-12-07-emacs-agent-link-design.md.
;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

(declare-function project-root "project")
(declare-function rexel-request "rexel")
(declare-function rexel-request-in-session "rexel")
(declare-function rexel-connections "rexel")
(declare-function rexel-connection-host "rexel")
(declare-function rexel-connection-ready-p "rexel")
(declare-function rexel-block-location "rexel")
(declare-function rexel-client-actions-update "rexel")
(declare-function cm/rexel-connect-hosts "init")
(declare-function cm/agent-links "cm-agent-link-ui")
(declare-function rexel-block-buffer "rexel")
(declare-function rexel-block-buffers "rexel")
(declare-function rexel-session-label "rexel")
(declare-function rexel-show-block "rexel")
(defvar rexel-client-label)
(defvar rexel-client-actions)

;; --- Links -------------------------------------------------------------------

(cl-defstruct (cm/agent-link (:constructor cm/agent-link--make) (:copier nil))
  "A link between this Emacs and the agent in one Rex terminal block.
ID is a short local number for the UI and TOKEN the agent's proof.
CONN is the rexel connection to the agent's server and HOST that
server's label, nil for this machine.  SESSION-ID and BLOCK-ID name the
agent's terminal, and NAME is the link's unique display name.  STATE is
one of `pending', `ok', `idle', `retrying' or `broken', entered at SINCE
\(a `float-time').  FAILURES, NEXT-CHECK and REASON are health
bookkeeping: consecutive failed checks, when the next check is due, and
why the link is not `ok'.  PROGRAM is the agent's program state last
reported by `cm/agent-link--program-state', or nil."
  id token conn host session-id block-id name state since failures
  next-check reason program)

(defvar cm/agent-link--links nil
  "The links of this Emacs, newest first.")

(defvar cm/agent-link--current nil
  "The link interactions default to, or nil.")

(defvar cm/agent-link-changed-hook nil
  "Hook run with no arguments whenever links or their states change.")

(defvar cm/agent-link--closed-tokens (make-hash-table :test #'equal)
  "Tokens of closed links, so a late call learns the link was closed.")

(defvar cm/agent-link--last-id 0
  "The ID given to the newest link.")

(defun cm/agent-link--now ()
  "Return the current time in seconds, as a float."
  (float-time))

(defun cm/agent-link--changed ()
  "Redraw the mode lines, then run `cm/agent-link-changed-hook'.
Errors of the hook are shown as messages."
  (force-mode-line-update t)
  (with-demoted-errors "cm/agent-link: changed hook: %S"
    (run-hooks 'cm/agent-link-changed-hook)))

;; --- Rex adapter -------------------------------------------------------------

(defun cm/agent-link--request (conn method payload callback)
  "Call METHOD of Rex's control API with PAYLOAD on the connection CONN.
CALLBACK receives the result and the error object, one of them nil."
  (rexel-request conn method payload callback))

(defun cm/agent-link--session-request (conn sid method payload callback)
  "Call METHOD with PAYLOAD, a request about session SID, on CONN.
CALLBACK receives the result and the error object, one of them nil.
Rex answers such requests only on a connection attached to SID, so
rexel attaches CONN when it is not and leaves it attached."
  (rexel-request-in-session conn sid method payload callback))

(defun cm/agent-link--connections ()
  "Return rexel's open, welcomed server connections."
  (and (fboundp 'rexel-connections) (rexel-connections)))

(defun cm/agent-link--conn-host (conn)
  "Return the host label of the connection CONN, nil for this machine."
  (rexel-connection-host conn))

(defun cm/agent-link--conn-ready-p (conn)
  "Return non-nil when the connection CONN is open and welcomed."
  (rexel-connection-ready-p conn))

(defun cm/agent-link--block-location (&optional buffer)
  "Return (CONN SESSION-ID BLOCK-ID) for the Rex block BUFFER shows, or nil.
BUFFER defaults to the current buffer."
  (and (fboundp 'rexel-block-location) (rexel-block-location buffer)))

(defun cm/agent-link--block-buffers ()
  "Return the attached rexel block buffers, most recently selected first."
  (and (fboundp 'rexel-block-buffers) (rexel-block-buffers)))

(defun cm/agent-link--session-label (buffer)
  "Return the Rex session label of BUFFER's block, or nil."
  (and (fboundp 'rexel-session-label)
       (with-current-buffer buffer (rexel-session-label))))

(defun cm/agent-link--block-buffer (link)
  "Return the live rexel buffer that shows LINK's block, or nil."
  (and (fboundp 'rexel-block-buffer)
       (rexel-block-buffer (cm/agent-link-block-id link)
                           (cm/agent-link--conn-for-host (cm/agent-link-host link)))))

(defun cm/agent-link--show-block (link)
  "Show LINK's block in the selected window, attaching it when needed.
Signal a `user-error' when the link's server has no ready connection.
Attaching is asynchronous: the block appears once the server answers."
  (let ((conn (or (cm/agent-link--conn-for-host (cm/agent-link-host link))
                  (user-error "Server of %s is unreachable" (cm/agent-link-name link)))))
    (rexel-show-block conn (cm/agent-link-session-id link) (cm/agent-link-block-id link))))

(defun cm/agent-link--conn-for-host (host)
  "Return the ready connection to the server labelled HOST, or nil.
HOST nil means this machine.  A dropped connection is replaced by a new
object when it is dialled again, so a link's own connection is only a
cache."
  (seq-find (lambda (conn)
              (and (cm/agent-link--conn-ready-p conn)
                   (equal (cm/agent-link--conn-host conn) host)))
            (cm/agent-link--connections)))

(defun cm/agent-link--redial (host)
  "Ask for a new connection to the server labelled HOST.
This runs `cm/rexel-connect-hosts' when it is defined, and does nothing
otherwise.  Its messages go to *Messages* only, not the echo area."
  (ignore host)
  (when (fboundp 'cm/rexel-connect-hosts)
    (let ((inhibit-message t))
      (with-demoted-errors "cm/agent-link: redial: %S"
        (cm/rexel-connect-hosts)))))

(defun cm/agent-link-available-p ()
  "Return non-nil when rexel is loadable and offers client actions."
  (and (or (featurep 'rexel)
           (with-demoted-errors "cm/agent-link: loading rexel: %S"
             (require 'rexel nil t)))
       (fboundp 'rexel-client-actions-update)))

;; --- Identity and tokens -----------------------------------------------------

(defun cm/agent-link-label ()
  "Return the label Rex shows for this Emacs, \"emacs-PID@SYSTEM-NAME\"."
  (format "emacs-%d@%s" (emacs-pid) (system-name)))

(defun cm/agent-link--new-token ()
  "Return a fresh random token of 32 lowercase hex characters.
The bits come from /dev/urandom when it is readable, else from a hash of
`random', the time and the process ID."
  (let ((bytes (and (file-readable-p "/dev/urandom")
                    (ignore-errors
                      (with-temp-buffer
                        (set-buffer-multibyte nil)
                        (insert-file-contents-literally "/dev/urandom" nil nil 16)
                        (buffer-string))))))
    (if (= (length bytes) 16)
        (mapconcat (lambda (byte) (format "%02x" byte)) bytes "")
      (substring (secure-hash 'sha256 (format "%S %S %S %S" (random t) (random)
                                              (cm/agent-link--now) (emacs-pid)))
                 0 32))))

;; --- Adding and removing links -----------------------------------------------

(defun cm/agent-link--unique-name (name)
  "Return NAME, or NAME:2, NAME:3 and so on, the first no link has."
  (let ((taken (mapcar #'cm/agent-link-name cm/agent-link--links))
        (candidate name)
        (n 1))
    (while (member candidate taken)
      (setq n (1+ n)
            candidate (format "%s:%d" name n)))
    candidate))

(defun cm/agent-link--add (conn session-id block-id name)
  "Return the link to block BLOCK-ID of session SESSION-ID on CONN.
An existing link to that block on CONN's server is returned as it is,
with CONN as its connection.  Otherwise a new `pending' link with a
fresh token is made, named NAME or, when another link has that name,
NAME:2, NAME:3 and so on, and `cm/agent-link-changed-hook' runs."
  (let* ((host (cm/agent-link--conn-host conn))
         (link (seq-find (lambda (link)
                           (and (equal (cm/agent-link-block-id link) block-id)
                                (or (eq (cm/agent-link-conn link) conn)
                                    (equal (cm/agent-link-host link) host))))
                         cm/agent-link--links)))
    (if link
        (setf (cm/agent-link-conn link) conn)
      (setq link (cm/agent-link--make
                  :id (cl-incf cm/agent-link--last-id)
                  :token (cm/agent-link--new-token)
                  :conn conn :host host
                  :session-id session-id :block-id block-id
                  :name (cm/agent-link--unique-name name)
                  :state 'pending :since (cm/agent-link--now) :failures 0))
      (push link cm/agent-link--links)
      (cm/agent-link--ensure-timer)
      (cm/agent-link--changed))
    link))

(defun cm/agent-link--remove (link)
  "Drop LINK and remember its token as closed.
Clear `cm/agent-link--current' when it is LINK, and run
`cm/agent-link-changed-hook'."
  (setq cm/agent-link--links (delq link cm/agent-link--links))
  (puthash (cm/agent-link-token link) t cm/agent-link--closed-tokens)
  (when (eq cm/agent-link--current link)
    (setq cm/agent-link--current nil))
  (unless cm/agent-link--links
    (cm/agent-link--stop-timer))
  (cm/agent-link--changed))

(defun cm/agent-link--mark-ok (link)
  "Mark LINK `ok' when it is `pending', `retrying' or `broken'.
Reset its failures and reason and run `cm/agent-link-changed-hook'.  An
`idle' link stays idle: that state describes the agent's program, not
the link."
  (when (memq (cm/agent-link-state link) '(pending retrying broken))
    (setf (cm/agent-link-state link) 'ok
          (cm/agent-link-since link) (cm/agent-link--now)
          (cm/agent-link-failures link) 0
          (cm/agent-link-reason link) nil)
    (cm/agent-link--changed)))

;; --- Health ------------------------------------------------------------------

(defconst cm/agent-link--tick-seconds 20
  "Seconds between runs of `cm/agent-link--tick'.")

(defconst cm/agent-link--check-timeout 10
  "Seconds a health check waits for Rex before it counts as a failure.")

(defconst cm/agent-link--backoff '(2 4 8 16 32 60)
  "Seconds until the next check after the Nth consecutive failure.
The last value also spaces the checks of a `broken' link.")

(defconst cm/agent-link--pending-seconds 600
  "Seconds a link may stay `pending' before it is `broken'.")

(defconst cm/agent-link--closed-codes '("not_found" "session_not_found")
  "Error codes of a health check whose terminal is gone.
`block.method' answers \"not_found\" for a block that no longer exists,
and the session request answers \"session_not_found\" for a session
that no longer exists, as after its last tab closed.")

(defvar cm/agent-link--timer nil
  "The repeating timer that runs `cm/agent-link--tick', or nil.")

(defvar cm/agent-link--checking nil
  "Links with a health check in flight.")

(defun cm/agent-link--ensure-timer ()
  "Start `cm/agent-link--timer' unless it is running."
  (unless cm/agent-link--timer
    (setq cm/agent-link--timer
          (run-at-time cm/agent-link--tick-seconds cm/agent-link--tick-seconds
                       #'cm/agent-link--tick))))

(defun cm/agent-link--stop-timer ()
  "Cancel `cm/agent-link--timer'."
  (when cm/agent-link--timer
    (cancel-timer cm/agent-link--timer)
    (setq cm/agent-link--timer nil)))

(defun cm/agent-link--break (link reason)
  "Mark LINK `broken' with REASON, to be checked again after the longest backoff."
  (setf (cm/agent-link-state link) 'broken
        (cm/agent-link-since link) (cm/agent-link--now)
        (cm/agent-link-reason link) reason
        (cm/agent-link-next-check link)
        (+ (cm/agent-link--now) (car (last cm/agent-link--backoff))))
  (cm/agent-link--changed))

(defun cm/agent-link--record-failure (link reason)
  "Count a failed health check of LINK, whose cause is REASON.
The link is `retrying' with the next check after the backoff for its
failure count, and `broken' with reason \"unreachable\" after the sixth
failure in a row."
  (let ((failures (1+ (cm/agent-link-failures link))))
    (setf (cm/agent-link-failures link) failures)
    (if (>= failures (length cm/agent-link--backoff))
        (cm/agent-link--break link "unreachable")
      (setf (cm/agent-link-state link) 'retrying
            (cm/agent-link-since link) (cm/agent-link--now)
            (cm/agent-link-reason link) reason
            (cm/agent-link-next-check link)
            (+ (cm/agent-link--now) (nth (1- failures) cm/agent-link--backoff)))
      (cm/agent-link--changed))))

(defun cm/agent-link--record-ok (link program)
  "Record that LINK's block answered a health check reporting PROGRAM.
PROGRAM is the agent's program state, or nil when no agent runs.  The
link becomes `ok' when PROGRAM is non-nil, else `idle' with reason \"no
agent running\".  Failures are reset.  `cm/agent-link-changed-hook'
runs once when the state or the program changed."
  (let ((state (cm/agent-link-state link))
        (old-program (cm/agent-link-program link))
        (want (if program 'ok 'idle)))
    (setf (cm/agent-link-failures link) 0
          (cm/agent-link-next-check link) nil
          (cm/agent-link-program link) program)
    (unless (eq state want)
      (setf (cm/agent-link-state link) want
            (cm/agent-link-since link) (cm/agent-link--now)
            (cm/agent-link-reason link) (unless program "no agent running")))
    (unless (and (eq state want) (equal program old-program))
      (cm/agent-link--changed))))

(defun cm/agent-link--program-state (result)
  "Return \"APP: STATE\" for the first agent in a `program_status' RESULT.
RESULT is an alist whose `records' vector holds objects with `app',
`state' and optional `kind', each possibly wrapped as {id, record}.
Return nil when no record names an app."
  (let ((records (if (vectorp result) result (alist-get 'records result))))
    (catch 'found
      (seq-doseq (entry records)
        (let* ((record (or (alist-get 'record entry) entry))
               (app (alist-get 'app record))
               (state (alist-get 'state record)))
          (when (and (stringp app) (not (string-empty-p app)))
            (throw 'found (if (and (stringp state) (not (string-empty-p state)))
                              (format "%s: %s" app state)
                            app)))))
      nil)))

(defun cm/agent-link--error-code (err)
  "Return the code string of the Rex error object ERR, or nil."
  (let ((code (alist-get 'code err)))
    (and (stringp code) code)))

(defun cm/agent-link--check (link)
  "Check LINK's health asynchronously and record the outcome.
With no ready connection to the link's server, count a failure and,
unless the link is already `broken', ask for a redial.  Otherwise ask
Rex for the block's program status; a block or session that is gone
breaks the link.  A check that has no answer within
`cm/agent-link--check-timeout' seconds counts as one failure, and an
answer after that is ignored."
  (let ((conn (cm/agent-link--conn-for-host (cm/agent-link-host link))))
    (if (not conn)
        (let ((broken (eq (cm/agent-link-state link) 'broken)))
          (cm/agent-link--record-failure link "server unreachable")
          (unless broken
            (cm/agent-link--redial (cm/agent-link-host link))))
      (setf (cm/agent-link-conn link) conn)
      (let ((done nil) (timer nil))
        (cl-labels
            ((settle (fn)
               (unless done
                 (setq done t)
                 (when timer (cancel-timer timer))
                 (setq cm/agent-link--checking (delq link cm/agent-link--checking))
                 (when (memq link cm/agent-link--links)
                   (funcall fn))))
             (fail (reason)
               (settle (lambda () (cm/agent-link--record-failure link reason))))
             (on-program (result err)
               (cond
                (done)
                ((member (cm/agent-link--error-code err) cm/agent-link--closed-codes)
                 (settle (lambda () (cm/agent-link--break link "terminal closed"))))
                (err (fail (format "program_status: %s" (alist-get 'message err))))
                (t (settle (lambda ()
                             (cm/agent-link--record-ok
                              link (cm/agent-link--program-state result))))))))
          (push link cm/agent-link--checking)
          (setq timer (run-at-time cm/agent-link--check-timeout nil
                                   (lambda () (fail "no answer"))))
          (condition-case err
              (cm/agent-link--session-request
               conn (cm/agent-link-session-id link)
               "block.method"
               `((session_id . ,(cm/agent-link-session-id link))
                 (block_id . ,(cm/agent-link-block-id link))
                 (method . "program_status"))
               #'on-program)
            (error (fail (format "program_status: %s"
                                 (error-message-string err))))))))))

(defun cm/agent-link--tick ()
  "Check every link whose next check is due, and age the `pending' ones.
A `pending' link older than `cm/agent-link--pending-seconds' becomes
`broken' with reason \"never accepted\"; it is not checked again, since
only the agent's own call can revive it."
  (let ((now (cm/agent-link--now)))
    (dolist (link (copy-sequence cm/agent-link--links))
      (cond
       ((eq (cm/agent-link-state link) 'pending)
        (when (> (- now (cm/agent-link-since link)) cm/agent-link--pending-seconds)
          (cm/agent-link--break link "never accepted")))
       ((equal (cm/agent-link-reason link) "never accepted"))
       ((memq link cm/agent-link--checking))
       ((let ((due (cm/agent-link-next-check link)))
          (or (null due) (>= now due)))
        (cm/agent-link--check link))))))

;; --- Mode line ---------------------------------------------------------------

(defgroup cm/agent-link nil
  "Links between this Emacs and agents over Rex."
  :group 'tools)

(defface cm/agent-link-ok '((t :inherit success))
  "Face of the mode-line agent indicator when every link is healthy."
  :group 'cm/agent-link)

(defface cm/agent-link-warn '((t :inherit warning))
  "Face of the mode-line agent indicator when a link waits or is idle."
  :group 'cm/agent-link)

(defface cm/agent-link-bad '((t :inherit error))
  "Face of the mode-line agent indicator when a link is broken."
  :group 'cm/agent-link)

(defvar cm/agent-link--mode-line-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-1] #'cm/agent-links)
    map)
  "Keymap of the mode-line agent indicator.")

(defun cm/agent-link--tooltip ()
  "Return one line per link: name, host or `local', state and reason."
  (mapconcat (lambda (link)
               (format "%s  %s  %s%s" (cm/agent-link-name link)
                       (or (cm/agent-link-host link) "local")
                       (cm/agent-link-state link)
                       (if (cm/agent-link-reason link)
                           (format "  (%s)" (cm/agent-link-reason link))
                         "")))
             (reverse cm/agent-link--links) "\n"))

(defun cm/agent-link--mode-line ()
  "Return the mode-line indicator of the agent links, or nil with none.
One link shows its name, with its host when remote, several show their
count.  The face is `cm/agent-link-bad' when any link is `broken',
`cm/agent-link-ok' when all are `ok', else `cm/agent-link-warn'."
  (when cm/agent-link--links
    (let* ((links cm/agent-link--links)
           (first (car links))
           (text (if (cdr links)
                     (format " agents:%d" (length links))
                   (format " agent:%s%s" (cm/agent-link-name first)
                           (if (cm/agent-link-host first)
                               (concat "@" (cm/agent-link-host first))
                             ""))))
           (states (mapcar #'cm/agent-link-state links))
           (face (cond ((memq 'broken states) 'cm/agent-link-bad)
                       ((seq-every-p (lambda (s) (eq s 'ok)) states) 'cm/agent-link-ok)
                       (t 'cm/agent-link-warn))))
      (propertize text 'face face 'mouse-face 'mode-line-highlight
                  'help-echo (cm/agent-link--tooltip)
                  'local-map cm/agent-link--mode-line-map))))

(unless (member '(:eval (cm/agent-link--mode-line)) global-mode-string)
  (add-to-list 'global-mode-string '(:eval (cm/agent-link--mode-line)) t))

;; --- Actions -----------------------------------------------------------------

(defvar cm/agent-link--actions nil
  "The actions linked agents can call, in the order they were defined.
Each is a plist (:name NAME :title TITLE :description DESCRIPTION :args
SCHEMA :function FUNCTION), NAME being the full name such as
\"emacs.link.ping\".")

(define-error 'cm/agent-link-error "Agent link error")

(defun cm/agent-link-error (code format &rest args)
  "Signal an application error with CODE and a message made from FORMAT.
ARGS are the arguments of FORMAT.  A call of a linked agent's action
answers it as the result ((error (code . CODE) (message . MESSAGE)))."
  (signal 'cm/agent-link-error (list code (apply #'format format args))))

(defun cm/agent-link--error-result (code message)
  "Return the error result with CODE and MESSAGE."
  `((error . ((code . ,code) (message . ,message)))))

(defun cm/agent-link-define-action (name title description properties required
                                         function)
  "Define the action emacs.NAME that linked agents can call.
TITLE and DESCRIPTION say what it does.  PROPERTIES is the JSON Schema
`properties' alist of its arguments, without `token', which every action
takes, and REQUIRED is a list of the names of the required ones.
FUNCTION is called with the link and the arguments, an alist with symbol
keys, and returns the result, an alist `json-serialize' encodes; a
`staged' argument reaches it as `text'.  A new definition of NAME
replaces the old one.  `cm/agent-link-install' declares the actions.
Return the full name, \"emacs.NAME\"."
  (let* ((full (concat "emacs." name))
         (action
          (list :name full :title title :description description
                :args `((type . "object")
                        (properties . ,(append properties
                                               '((token . ((type . "string"))))))
                        (required . ,(vconcat
                                      '("token")
                                      (mapcar (lambda (prop)
                                                (if (symbolp prop)
                                                    (symbol-name prop)
                                                  prop))
                                              required))))
                :function function)))
    (setq cm/agent-link--actions
          (if (seq-find (lambda (old) (equal (plist-get old :name) full))
                        cm/agent-link--actions)
              (mapcar (lambda (old)
                        (if (equal (plist-get old :name) full) action old))
                      cm/agent-link--actions)
            (append cm/agent-link--actions (list action))))
    full))

(defun cm/agent-link--rexel-spec (action)
  "Return the `rexel-client-actions' entry for ACTION of the registry."
  (let ((name (plist-get action :name)))
    (list :name name
          :title (plist-get action :title)
          :description (plist-get action :description)
          :args (plist-get action :args)
          :function (lambda (args call)
                      (cm/agent-link--dispatch name args call)))))

(defun cm/agent-link-install ()
  "Offer this Emacs's label and the linked agents' actions on Rex.
Set `rexel-client-label' to `cm/agent-link-label', replace the entries
of `rexel-client-actions' whose names begin with \"emacs.\" with the
defined actions, and declare them on the open connections.  Return
non-nil, or do nothing and return nil when rexel lacks client actions."
  (when (cm/agent-link-available-p)
    (setq rexel-client-label #'cm/agent-link-label
          rexel-client-actions
          (append (seq-remove (lambda (spec)
                                (string-prefix-p "emacs."
                                                 (plist-get spec :name)))
                              rexel-client-actions)
                  (mapcar #'cm/agent-link--rexel-spec cm/agent-link--actions)))
    (rexel-client-actions-update)
    t))

;; --- Page and stage stores ---------------------------------------------------

(defconst cm/agent-link--page-threshold 131072
  "Most bytes of result JSON answered whole; a larger result is paged.")

(defconst cm/agent-link--page-bytes 98304
  "Bytes of result JSON in one page, before base64.")

(defconst cm/agent-link--store-seconds 300
  "Seconds a page or stage entry is kept after it was last written.")

(defvar cm/agent-link--pages (make-hash-table :test #'equal)
  "Paged results by ID, each (TIME . JSON), JSON being UTF-8 bytes.")

(defvar cm/agent-link--stages (make-hash-table :test #'equal)
  "Staged texts by the agent's ID, each (TIME . PIECES).
PIECES is an alist from piece index to the piece's bytes.")

(defun cm/agent-link--sweep (table)
  "Remove the entries of TABLE written more than the store lifetime ago.
Return TABLE."
  (let ((limit (- (cm/agent-link--now) cm/agent-link--store-seconds)))
    (maphash (lambda (key entry)
               (when (< (car entry) limit)
                 (remhash key table)))
             table))
  table)

(defun cm/agent-link--arg (args key predicate what)
  "Return the argument KEY of ARGS when it satisfies PREDICATE.
Otherwise signal `bad_args', saying the argument must be WHAT."
  (let ((value (alist-get key args)))
    (unless (funcall predicate value)
      (cm/agent-link-error "bad_args" "Argument %s must be %s" key what))
    value))

(defun cm/agent-link--page-out (json)
  "Keep JSON, UTF-8 bytes, under a new page ID and return the paged result."
  (let ((id (substring (cm/agent-link--new-token) 0 16)))
    (puthash id (cons (cm/agent-link--now) json)
             (cm/agent-link--sweep cm/agent-link--pages))
    `((paged . ((id . ,id)
                (pages . ,(cm/agent-link--page-count json))
                (bytes . ,(length json)))))))

(defun cm/agent-link--page-count (json)
  "Return how many pages JSON, UTF-8 bytes, takes."
  (/ (+ (length json) cm/agent-link--page-bytes -1) cm/agent-link--page-bytes))

(defun cm/agent-link--page (_link args)
  "Return page `index' of the paged result `id' in ARGS, base64 encoded."
  (let* ((id (cm/agent-link--arg args 'id #'stringp "a string"))
         (index (cm/agent-link--arg args 'index #'natnump "a natural number"))
         (json (or (cdr (gethash id (cm/agent-link--sweep cm/agent-link--pages)))
                   (cm/agent-link-error "unknown_page" "No paged result %s" id)))
         (pages (cm/agent-link--page-count json))
         (start (* index cm/agent-link--page-bytes)))
    (unless (< index pages)
      (cm/agent-link-error "bad_args" "Result %s has pages 0 to %d" id
                           (1- pages)))
    `((data . ,(base64-encode-string
                (substring json start
                           (min (length json)
                                (+ start cm/agent-link--page-bytes)))
                t))
      (index . ,index)
      (pages . ,pages))))

(defun cm/agent-link--stage (_link args)
  "Keep the base64 `data' of ARGS as piece `index' of the staged text `id'.
Return the bytes staged under that ID so far."
  (let* ((id (cm/agent-link--arg args 'id #'stringp "a string"))
         (index (cm/agent-link--arg args 'index #'natnump "a natural number"))
         (data (cm/agent-link--arg args 'data #'stringp "a base64 string"))
         (bytes (condition-case nil
                    (base64-decode-string data)
                  (error (cm/agent-link-error "bad_args"
                                              "Argument data is not base64"))))
         (table (cm/agent-link--sweep cm/agent-link--stages))
         (pieces (cons (cons index bytes)
                       (assq-delete-all index (cdr (gethash id table))))))
    (puthash id (cons (cm/agent-link--now) pieces) table)
    `((staged . ,(apply #'+ (mapcar (lambda (piece) (length (cdr piece)))
                                    pieces))))))

(defun cm/agent-link--unstage (args)
  "Return ARGS with a `staged' ID replaced by the `text' staged under it.
The text is the pieces joined in index order and decoded as UTF-8,
line ends untouched.  ARGS without `staged' are returned as they are."
  (if-let* ((id (alist-get 'staged args)))
      (let* ((pieces (or (and (stringp id)
                              (cdr (gethash id (cm/agent-link--sweep
                                                cm/agent-link--stages))))
                         (cm/agent-link-error "unknown_stage"
                                              "No staged text %s" id)))
             (sorted (sort pieces :key #'car)))
        (dotimes (i (length sorted))
          (unless (= (car (nth i sorted)) i)
            (cm/agent-link-error "bad_args" "Staged text %s lacks piece %d"
                                 id i)))
        (cons (cons 'text (decode-coding-string
                           (apply #'concat (mapcar #'cdr sorted)) 'utf-8-unix))
              (seq-remove (lambda (arg) (memq (car-safe arg) '(staged text)))
                          args)))
    args))

;; --- Dispatch ----------------------------------------------------------------

(defun cm/agent-link--find (token)
  "Return the link whose token is TOKEN, or nil."
  (and (stringp token)
       (seq-find (lambda (link) (equal (cm/agent-link-token link) token))
                 cm/agent-link--links)))

(defun cm/agent-link--json (result)
  "Return RESULT encoded as JSON, in UTF-8 bytes, line ends untouched.
Signal `bad_result' when `json-serialize' cannot encode it."
  (let ((json (condition-case err
                  (json-serialize result)
                (error (cm/agent-link-error
                        "bad_result" "The result is no JSON value: %s"
                        (error-message-string err))))))
    (if (multibyte-string-p json)
        (encode-coding-string json 'utf-8-unix t)
      json)))

(defun cm/agent-link--dispatch (name args call)
  "Run the action NAME for the agent whose call has ARGS and CALL.
ARGS are the call's arguments and CALL its details, as rexel passes
them.  Check that ARGS' `token' names a link and that CALL's `block_id',
when given, is that link's block; replace a `staged' argument by the
`text' staged under it; then call the action's function with the link
and ARGS.  Return its result, or, when its JSON takes more than
`cm/agent-link--page-threshold' bytes, a `paged' result the `page'
action fetches.  Every failure is an error result: the codes `no_link',
`link_closed', `wrong_block', `unsupported', `bad_result', `failed' for
a plain error, or those of `cm/agent-link-error'.

A call that passes the token and block checks marks its link `ok' (see
`cm/agent-link--mark-ok') whatever the result, as the call itself shows
the link works."
  (let ((confirmed nil))
    (prog1
        (condition-case err
            (let* ((token (alist-get 'token args))
                   (link (cm/agent-link--find token))
                   (block-id (alist-get 'block_id call))
                   (action (seq-find (lambda (action)
                                       (equal (plist-get action :name) name))
                                     cm/agent-link--actions)))
              (cond
               ((and (not link) (stringp token)
                     (gethash token cm/agent-link--closed-tokens))
                (cm/agent-link-error "link_closed" "The link was closed"))
               ((not link)
                (cm/agent-link-error "no_link" "No link has this token"))
               ((and block-id
                     (not (equal block-id (cm/agent-link-block-id link))))
                (cm/agent-link-error "wrong_block" "The link belongs to block %s"
                                     (cm/agent-link-block-id link))))
              (setq confirmed link)
              (unless action
                (cm/agent-link-error "unsupported" "No action %s" name))
              (let* ((result (funcall (plist-get action :function)
                                      link (cm/agent-link--unstage args)))
                     (json (cm/agent-link--json result)))
                (if (and (> (length json) cm/agent-link--page-threshold)
                         (not (equal name "emacs.page")))
                    (cm/agent-link--page-out json)
                  result)))
          (cm/agent-link-error
           (cm/agent-link--error-result (nth 1 err) (nth 2 err)))
          (error
           (cm/agent-link--error-result "failed" (error-message-string err))))
      ;; A link the action closed stays closed.
      (when (memq confirmed cm/agent-link--links)
        (cm/agent-link--mark-ok confirmed)))))

;; --- Link actions ------------------------------------------------------------

(defun cm/agent-link--project-root ()
  "Return the root of the project Emacs started in, or `:null'."
  (or (when-let* ((proj (project-current
                         nil (or command-line-default-directory
                                 default-directory))))
        (expand-file-name (project-root proj)))
      :null))

(defun cm/agent-link--accept (link _args)
  "Confirm LINK, check its health at once, and describe this Emacs to its agent.
The check learns the agent's program before the first tick, so a push
right after linking needs no confirmation.  It is skipped while a check
of LINK is already in flight."
  (cm/agent-link--mark-ok link)
  (unless (memq link cm/agent-link--checking)
    (cm/agent-link--check link))
  `((emacs . ,(cm/agent-link-label))
    (host . ,(system-name))
    (project_root . ,(cm/agent-link--project-root))
    (actions . ,(vconcat (mapcar (lambda (action) (plist-get action :name))
                                 cm/agent-link--actions)))))

(defun cm/agent-link--close (link _args)
  "Close LINK at its agent's request and say so in the echo area."
  (cm/agent-link--remove link)
  (message "The agent of %s closed its link" (cm/agent-link-name link))
  '((closed . t)))

(defun cm/agent-link--ping (link _args)
  "Answer that LINK works, with its state."
  (cm/agent-link--mark-ok link)
  `((ok . t) (state . ,(symbol-name (cm/agent-link-state link)))))

(cm/agent-link-define-action
 "link.accept" "Accept a link"
 "Confirm the link the token names.  Answers this Emacs's label (emacs), its \
host, its project root and the names of its actions."
 nil nil #'cm/agent-link--accept)

(cm/agent-link-define-action
 "link.close" "Close a link"
 "Close the link the token names; later calls with the token answer link_closed."
 nil nil #'cm/agent-link--close)

(cm/agent-link-define-action
 "link.ping" "Check a link"
 "Answer ok and the link's state as this Emacs sees it."
 nil nil #'cm/agent-link--ping)

(cm/agent-link-define-action
 "page" "Fetch a page"
 "Return page index (from 0) of the paged result id, as base64 of UTF-8 JSON, \
with the number of pages.  A result too large for one reply answers \
{\"paged\": {\"id\", \"pages\", \"bytes\"}} instead; paged results expire after \
5 minutes."
 '((id . ((type . "string")))
   (index . ((type . "integer") (minimum . 0))))
 '("id" "index") #'cm/agent-link--page)

(cm/agent-link-define-action
 "stage" "Stage text"
 "Keep data, base64 of UTF-8 text, as piece index (from 0) of the text staged \
under id, and answer the bytes staged so far.  An action called with staged=id \
receives the pieces joined as its text argument.  Staged texts expire after \
5 minutes."
 '((id . ((type . "string")))
   (index . ((type . "integer") (minimum . 0)))
   (data . ((type . "string"))))
 '("id" "index" "data") #'cm/agent-link--stage)

(provide 'cm-agent-link)
;;; cm-agent-link.el ends here
