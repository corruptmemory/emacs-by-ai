# Project tooling: multi-root search, TAGS, sessions

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

## Multi-root project search ("Add Folder to Project")

`cm-project-roots.el` (a sibling library loaded from `init.el`, like `jai-ts-mode.el`) adds opt-in commands that run search/navigation across directories listed in a `.project-roots` file at the primary project root. The primary root is implicit; extra dirs are one-per-line (`#` comments, `~`/relative allowed, missing dirs skipped with a warning). `cm/project-roots` is the single source of truth all commands read.

- `C-c w s` / `r` / `f` / `j` — search / references / find-file / jump-to-definition across all roots.
- `C-c w a` / `e` — add a folder (`cm/project-add-root`) / edit `.project-roots`.
- **LSP-first**: jump (`:definitionProvider`) and references (`:referencesProvider`) prefer Eglot when the buffer is managed and the server is capable, falling back to multi-root dumb-jump / ripgrep otherwise. `C-u` forces the fallback. Search and find-file are always ripgrep-based (LSP has no equivalent).
- Existing single-root commands are untouched (the feature is purely additive).

Tests: ERT suite under `tests/`, run with `./tests/run-tests.sh` (integration tests `skip-unless` `rg`/`dumb-jump` are present). Design + plan: `docs/plans/2026-06-06-multi-root-project-design.md` and `…-plan.md`.

## Project TAGS auto-loading

`cm-project-tags.el` (a sibling library loaded from `init.el`, like
`cm-project-roots.el`) auto-loads a build-generated `TAGS` index and wires it
into navigation. On `find-file`, in any `prog-mode` buffer, `cm/project-tags-file`
checks the project root (via `project-current`) for a `TAGS`; if present it is
bound buffer-locally (`setq-local` of both `tags-table-list` and
`tags-file-name` — never a global `visit-tags-table`, so projects don't pollute
each other) and a custom xref backend is installed. Binding both is required:
with only `tags-table-list`, etags conflicts with the global `tags-file-name` a
previously-visited project left behind and prompts "Keep current list of tags
tables also?" (or misses the lookup).

**Navigation priority** (`cm/tags-cascade`, a `cl-defmethod` xref backend):

| In a buffer where…                        | Backend used                                                                   |
|-------------------------------------------|--------------------------------------------------------------------------------|
| project root has `TAGS`, Eglot manages it | **LSP → etags → dumb-jump** (each tier only when the one before finds nothing) |
| project root has `TAGS`, no LSP           | **etags → dumb-jump fallback**                                                 |
| Eglot manages it, no `TAGS`               | LSP alone (Eglot's own backend)                                                |
| neither                                   | dumb-jump via `xref-union` (unchanged)                                         |

The cascade is added to `xref-backend-functions` at depth `-100` (above
`xref-union-hook-depth`'s `-95` and Eglot's own backend at `0`), so
`run-hook-with-args-until-success` selects it first and `xref-union` never absorbs
it. `definitions` asks the server first when Eglot manages the buffer (the LSP
tier, `cm/project-tags--lsp-xrefs`), then `etags` (which returns nil — not an
error — on a miss), then `dumb-jump`, so a hit is a **direct jump** while misses
still fall back. The LSP tier is skipped unless the identifier is the symbol at
point, because Eglot's lookups are positional (a name typed at the prompt goes
straight to TAGS), and a server error is reported and treated as a miss.
`references` asks the server, else `dumb-jump` (etags has no references method).
`identifier-at-point` (the real name, where Eglot's own is a placeholder or a
symbol), completion, and `apropos` delegate to `etags`. The cascade's one call
into Eglot, `cm/project-tags--eglot-xrefs`, is what the ERT tests stub: the
straight-built Eglot this config loads and the built-in one differ in exactly
these internals.

**Reload on regenerate:** `tags-revert-without-query` is `t` (set in `init.el`),
so etags silently re-reads the table whenever its on-disk modtime changes — the
next `M-.` after a rebuild uses the fresh index. No file-watcher.

**Index-quality caveat (a property of the generator, not the cascade).** `M-.`
precision depends on the `TAGS` generator emitting standard etags *def-text* —
the source line's leading text, **indentation included** — as the relocation
pattern. etags goes to the recorded line and re-searches for that pattern
anchored at `^`; a generator that records only the bare identifier (no
indentation) relocates column-0 symbols (top-level procs/structs/globals) but
fails on every *indented* symbol (struct fields, nested decls) with `Rerun
etags: '^NAME' not found`, because `^NAME` can't match `    NAME`. The cascade
still did its job (it consulted the precise index); the fix belongs in the
generator. (The byte-offset field is irrelevant once the pattern matches.) This
bit `game-bootstrap`'s `modules/ctags` until it was taught to emit the indented
line prefix.

**The driving case is Jai** (`~/projects/game-bootstrap`), whose `first.jai`
emits a compiler-precise ETAGS index every successful build, and whose LSP
(jails) is partial — but the feature is generic: a `TAGS` file at a project root
is taken as the signal that good tooling produced it. Where an LSP exists it
answers first, and TAGS only fills its misses, so "generic" costs nothing.
Tests: ERT suite under `tests/`
(`./tests/run-tests.sh`). Design + plan:
`docs/plans/2026-06-25-project-tags-design.md` and `…-plan.md`.

## Per-project session persistence

`cm-project-sessions.el` (a sibling library, like `cm-project-tags.el`) layers
over the `easysession` package to give an ephemeral Emacs Sublime-style project
workspaces. Model: **sessions-as-projects** — one easysession session per project,
keyed by project root.

- **`C-x p p`** is advised (`:around`) to *flip*: prompt-save modified files →
  save the global stash → `easysession-save` the current project → kill the
  current project's scratch buffers and `easysession-kill-all-buffers` (teardown)
  → `easysession-switch-to` the target (load existing, or create blank) → reload
  the stash. A brand-new project lands blank and opens `project-find-file`.
  Note: the advice replaces the default `project-switch-project` dispatch menu
  entirely — `C-x p p` does the session flip directly; the individual
  `project-*` commands (e.g. `project-find-file`) are untouched.
- **Two scratch tiers.** `C-c N` instantly makes a per-project scratch buffer
  `*scratch:<proj>:N*` (rides that project's session). `C-u C-c N` prompts for a
  name and makes a global stash buffer `*stash:<name>*` (always present, persisted
  in `cm/stash-file`, independent of any session). The lone `*scratch*` is part of
  the global tier. Default major mode: `cm/scratch-default-mode` (`text-mode`).
- **Startup = restore-by-launch-directory.** If the launch dir is a known project
  with a saved session, it is restored; otherwise Emacs stays blank until `C-x p p`.
  This makes the multi-instance habit (one project per Emacs) restore correctly.
- **Auto-save** (`easysession-save-mode`): on flip, on exit, and every
  `cm/session-save-interval` seconds (default 60).
- **Point restoration** relies on `saveplace`; the setup removes
  `save-place-find-file-hook` from `easysession-exclude-from-find-file-hook`
  (easysession suppresses it by default).
- **Not restored by design:** process-backed buffers (REPLs, terminals, LSP) —
  they re-spawn on demand.
- **Caveat:** two concurrent instances on the *same* project share one session
  name; periodic auto-save is last-writer-wins. The expected usage is one instance
  per project, so this is documented rather than guarded.

Design + plan: `docs/plans/2026-06-28-project-sessions-{design,plan}.md`. ERT
suite under `tests/`.

**Implementation gotchas (easysession integration):**

- The per-project scratch handler is registered with **`easysession-define-generic-save-handler`**, not `easysession-define-save-handler`. The latter expects the user save function to return `((buffers . DATA) (remaining-buffers . REST))`; our `cm/scratch--save-handler` is a *pure* serializer returning a plain `((NAME . ((buffer-string . TEXT))) …)` alist (so it stays unit-testable without easysession). `cm/session--install-handlers` bridges the two — it builds the structured `(key value remaining-buffers)` result and lets the built-in file/dired handlers consume the `remaining-buffers`. Registering the plain serializer directly via `easysession-define-save-handler` silently stores `nil` (the scratch buffers vanish).
- `cm/project-sessions-setup` sets **`easysession-confirm-new-session` to nil** so the first `C-x p p` into a project creates its session silently — easysession otherwise prompts "create new session?", which would defeat the zero-ceremony flip.
- **The olivetti footprint/mode desync (`cm/session--reenable-olivetti`).** easysession persists the workspace via `frameset-save` → `window-state-get`, which faithfully captures each window's `margins` and `fringes`. `olivetti-mode`'s entire effect *is* those window properties, but it is a buffer-local minor mode that nothing re-enables on restore (deliberately hooked into no major mode; easysession restores buffers by re-visiting files, re-running only the major mode + its hooks). So a restored olivetti buffer wears the **costume** — centered 2/3 column, no bands — while `olivetti-mode` is **off**: `C-c T o` then turns it *on*, and worse, with no olivetti hook on `window-size-change-functions` the column no longer tracks resizes (drag the frame narrower and the text is crushed against frozen 38-col margins). Fix: an `easysession-after-load-hook` (`cm/session--reenable-olivetti`) walks restored windows and, for any wearing the footprint (positive left margin, mode off — see `cm/session--olivetti-footprint-p`), calls `(olivetti-mode 1)`. This repairs the **cause** (re-run the mode → it recomputes geometry for the *current* frame size and reinstalls its resize hooks), not the **symptom** (never re-applies margins by hand). Detection leans on "only olivetti sets window margins in this config" (diff-hl uses fringes; the table/code narrowers use `narrow-to-region`); if a future package also sets window margins, tighten the predicate. This is the general lesson — *a frameset persists **derived** window state, so any buffer-local minor mode that mutates window geometry and isn't tied to a major mode will desync across restore; restore the source (the mode), never re-persist the derivation.* Pure predicate is ERT-tested (`tests/`).
