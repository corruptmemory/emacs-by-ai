;;; cm-project-tags.el --- Auto-load a build-generated project TAGS index  -*- lexical-binding: t; -*-
;;; Commentary:
;; When a project root holds a build-generated `TAGS' file (e.g. a Jai build
;; emitting a compiler-precise ETAGS index), load it buffer-locally for code
;; buffers and use it for xref navigation.  Definitions cascade: the LSP server
;; first where Eglot manages the buffer, then the precise etags lookup whenever
;; the server finds nothing or fails, then dumb-jump.  The TAGS fallback is what
;; makes a partial server safe to attach: jails (Jai) misses whole classes of
;; symbol that the compiler-generated index finds (2026-11-25).
;; The build owns generation; `tags-revert-without-query' (set in init.el) makes
;; the in-memory table silently re-read whenever the file is regenerated.
;; See docs/plans/2026-06-25-project-tags-design.md.
;;; Code:

(require 'project)
(require 'xref)
(require 'etags)
(require 'cl-lib)

;; --- Detection ---------------------------------------------------------------

(defun cm/project-tags-file (&optional dir)
  "Return the absolute path of a readable TAGS at the current project root, or nil.
DIR defaults to `default-directory'.  Only the project root is checked, never
subdirectories, matching build tools that emit a single root-level index."
  (when-let* ((proj (project-current nil (or dir default-directory)))
              (root (project-root proj))
              (tags (expand-file-name "TAGS" root)))
    (and (file-readable-p tags) tags)))

;; --- Cascading xref backend: LSP, then etags, then dumb-jump -----------------
;; The cascade claims every buffer with an active project TAGS, Eglot-managed or
;; not, and asks the server itself (see `cm/project-tags--lsp-xrefs').

(declare-function eglot-server-capable "eglot")

(defvar-local cm/project-tags--active nil
  "Non-nil when this buffer has a project TAGS loaded and the cascade installed.")

(defun cm/project-tags--eglot-xrefs (kind identifier)
  "Eglot's KIND xrefs (`definitions'/`references') for IDENTIFIER.
The one place the cascade calls into Eglot; tests stub it, because Eglot's
internals differ between the built-in and the straight-built package."
  (if (eq kind 'definitions)
      (xref-backend-definitions 'eglot identifier)
    (xref-backend-references 'eglot identifier)))

(defun cm/project-tags--lsp-xrefs (kind identifier)
  "Ask Eglot's server for KIND xrefs (`definitions'/`references') of IDENTIFIER.
Returns nil, so the caller falls through to the next tier, unless Eglot manages
the buffer, the server has the capability, and IDENTIFIER is the symbol at
point.  Eglot's lookups are positional (they ask about point, whatever the
identifier says), so a name typed at the prompt goes straight to TAGS.  A server
error is reported and treated as a miss: a failing server must never cost
navigation."
  (when (and (bound-and-true-p eglot--managed-mode)
             (fboundp 'eglot-server-capable)
             (eglot-server-capable (if (eq kind 'definitions)
                                       :definitionProvider
                                     :referencesProvider))
             (equal identifier (xref-backend-identifier-at-point 'etags)))
    (condition-case err
        (cm/project-tags--eglot-xrefs kind identifier)
      (error
       (message "LSP %s failed (%s); falling back" kind (error-message-string err))
       nil))))

(cl-defmethod xref-backend-identifier-at-point ((_ (eql cm/tags-cascade)))
  (xref-backend-identifier-at-point 'etags))

(cl-defmethod xref-backend-identifier-completion-table ((_ (eql cm/tags-cascade)))
  (xref-backend-identifier-completion-table 'etags))

(cl-defmethod xref-backend-definitions ((_ (eql cm/tags-cascade)) identifier)
  "The server's answer if it has one, else the precise TAGS index, else dumb-jump.
`etags' returns nil (not an error) when a symbol is absent, so the `or'
short-circuits to a direct jump on a hit and to dumb-jump otherwise."
  (or (cm/project-tags--lsp-xrefs 'definitions identifier)
      (xref-backend-definitions 'etags identifier)
      (progn (require 'dumb-jump)
             (xref-backend-definitions 'dumb-jump identifier))))

(cl-defmethod xref-backend-references ((_ (eql cm/tags-cascade)) identifier)
  "The server's references if it has any, else dumb-jump's.
etags has no references method of its own, so without a server this is exactly
the behavior a non-LSP buffer has."
  (or (cm/project-tags--lsp-xrefs 'references identifier)
      (progn (require 'dumb-jump)
             (xref-backend-references 'dumb-jump identifier))))

(cl-defmethod xref-backend-apropos ((_ (eql cm/tags-cascade)) pattern)
  (xref-backend-apropos 'etags pattern))

(defun cm/project-tags-xref-backend ()
  "Return the cascade backend when a project TAGS is active.
In an Eglot-managed buffer the cascade asks the server first itself, so it is
installed ahead of Eglot's own backend rather than yielding to it."
  (and cm/project-tags--active 'cm/tags-cascade))

;; --- Activation (intended for `find-file-hook') ------------------------------

(defun cm/project-tags-maybe-activate ()
  "Load a root project TAGS for this code buffer and install the cascade backend.
No-op unless the buffer derives from `prog-mode' and its project root holds a
readable TAGS file.  The backend is installed at the highest hook priority so it
preempts `xref-union' (which would otherwise merge dumb-jump's hits in)."
  (when (derived-mode-p 'prog-mode)
    (when-let* ((tags (cm/project-tags-file)))
      ;; Bind BOTH buffer-locally: tags-table-list alone conflicts with the
      ;; global tags-file-name a previously-visited project left behind (etags
      ;; then prompts "Keep current list of tags tables also?" or misses the
      ;; lookup).  Pinning tags-file-name to the same file keeps them in sync.
      (setq-local tags-table-list (list tags)
                  tags-file-name tags)
      (setq-local cm/project-tags--active t)
      (add-hook 'xref-backend-functions #'cm/project-tags-xref-backend -100 t))))

(provide 'cm-project-tags)
;;; cm-project-tags.el ends here
