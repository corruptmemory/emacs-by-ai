# AI bridge (Claude Code ↔ Emacs)

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

## AI Writing Assistant (Claude Code Integration)

File-based exchange protocol at `~/.emacs-ai/` for interactive writing feedback:
- `cm/ai-share` (`C-c a s`) — snapshots buffer, region, or org subtree (C-u) to `content.txt` + `context.json`
- `cm/ai-accept` (`C-c a a`) — applies suggestion from `suggestion.txt` at point or replacing region
- `cm/ai-diff` (`C-c a d`) — diffs current text against suggestion
- `cm/ai-show-suggestions` (`C-c a S`) — opens `*ai-suggestions*` review buffer (see below)
- For saved files, Claude Code can edit directly — `global-auto-revert-mode` picks up changes

Remote query functions — **always use `emacs-send -e` instead of raw `emacsclient`** (it resolves the correct PID-based server, cleans stale sockets, and never spawns rogue instances). Each remote read now returns a typed **package** (`elisp`/`text`/`ref`/`error` — see "Packages protocol + write path" below for the full envelope contract); the summaries here describe payload content only:
- `(cm/ai-current-context)` — elisp package: file, mode, line, column, region bounds, org heading path
- `(cm/ai-visible-buffers)` — elisp package: all visible buffers across frames
- `(cm/ai-get-content)` — ref package: snapshots focused buffer to the exchange dir (`content.txt`)
- `(cm/ai-get-content "buffer-name")` — ref package: snapshots a specific buffer by name
- `(cm/ai-paragraph-at-point)` — text package: paragraph at point (no side effects)
- `(cm/ai-line-at-point)` — text package: current line text
- `(cm/ai-region-or-paragraph)` — elisp package: region text if active, else paragraph at point
- `(cm/ai-org-subtree-at-point)` — text package: org subtree at point, or an `error` package (`not-org-mode`) outside org-mode
- `(cm/ai-nearby-lines nil)` / `(cm/ai-nearby-lines nil N)` — text package: N lines (default 5) around point with arrow marker
- `(cm/ai-show-suggestions)` — display `*ai-suggestions*` buffer from `suggestions.json`

### Multi-Suggestion Review (`*ai-suggestions*` buffer)

For presenting multiple rewrite options, Claude Code writes `~/.emacs-ai/suggestions.json` then calls `(cm/ai-show-suggestions)` via emacsclient. The buffer shows original text and suggestions side-by-side with single-key navigation:
- `n`/`p` — next/previous section
- `a` or `RET` — apply suggestion at point to source buffer
- `d` — diff suggestion vs original
- `q` — dismiss

**`suggestions.json` format:**
```json
{
  "original": "the original text",
  "suggestions": [
    { "label": "More concise", "text": "rewritten version 1" },
    { "label": "Formal tone", "text": "rewritten version 2" }
  ],
  "source": {
    "file": "/path/to/file",
    "buffer": "buffer-name",
    "scope": "region|buffer|paragraph|subtree",
    "start-line": 9,
    "end-line": 9
  }
}
```

### Instance registry — resolving "which Emacs"

Each ephemeral Emacs registers `{project_root, server_name, pid, socket,
frame_title, started}` in `~/.emacs-ai/instances/emacs-<PID>.json` on startup
(`cm-ai-registry.el`, called from the `server` block after `server-start`;
removed on `kill-emacs`). This retires `~/.emacs-last-used` guessing:

- `emacs-send -e '(expr)'` now resolves the target by the **current project**
  — the live instance whose `project_root` is an ancestor of `$PWD`
  (most-specific root, then newest). So a command run anywhere under a repo
  reaches *that* repo's Emacs with no flags.
- Escape hatches: `--server <name>` (force one), `--project <dir>` (resolve as
  if `$PWD` were `<dir>`), `--list` (show live instances), `--dry-run` (print
  the resolved server-name and exit). Fallback order when no project match:
  single instance → `~/.emacs-last-used` → rofi.
- The canonical resolver is `cm/ai-registry-resolve` (elisp, ERT-tested);
  `scripts/emacs-send` mirrors it in bash (needs `jq`; degrades to the old
  behavior without it).

Design + plan: `docs/plans/2026-08-28-emacs-agents-bridge-{design,phase1-plan}.md`.

### Packages protocol + write path (cm-ai-bridge.el)

The remote query surface now speaks a typed **packages** protocol and gains a
review-gated **write path**. All remote (`emacsclient -e` / `emacs-send -e`)
calls return a self-describing elisp package:

    (:v 1 :type TYPE :payload PAYLOAD :meta (:buffer B :tick N :server S …))

- `TYPE` ∈ `elisp` (structured plist) · `text` (string) · `markdown` · `json`
  (only with `:as 'json`) · `ref` (`:payload (:path … :bytes N :of text)` — read
  the file for the content) · `error` (`:payload (:code SYM :message STR …)`).
- Agent-side handling: read the outer plist, dispatch on `:type`; `error` →
  surface the `:code`/`:message`; `ref` → read `:path`; keep `:meta`'s `:tick`
  for the write path. Migrated reads: `cm/ai-current-context`,
  `cm/ai-visible-buffers`, `cm/ai-get-content` (ref), `cm/ai-paragraph-at-point`,
  `cm/ai-line-at-point`, `cm/ai-region-or-paragraph`, `cm/ai-org-subtree-at-point`
  (`not-org-mode` error outside org), `cm/ai-nearby-lines`. Each takes an optional
  TARGET (buffer name or file path; default focused) and `:as 'json`.
- **Call shape:** `:as` is a keyword arg and must follow the positional TARGET,
  so json for the *focused* buffer needs an explicit `nil` target —
  `(cm/ai-current-context nil :as 'json)`, not `(cm/ai-current-context :as
  'json)` (the latter raises a raw arglist error before `cm/ai-with-package`
  can wrap it — malformed call shapes, unlike runtime failures, are outside
  the error-package guarantee).

**Writing a buffer** (dirty/unsaved buffers, or when you want a review gate; for
a saved-clean file just edit the file directly and auto-revert picks it up):

    (cm/ai-apply-edit TARGET BASE-TICK '(:kind full :text "NEW WHOLE-BUFFER TEXT") REVIEW)

- You emit the *full* new buffer text; Emacs applies it minimally via
  `replace-region-contents` (point/undo preserved) — not `replace-buffer-contents`,
  which is 31.1-obsolete. `BASE-TICK` is the `:tick` from your read — a mismatch
  returns `(:code stale-buffer)`, so re-read and retry; a missing/non-string
  `:text` returns `(:code invalid-edit-spec)`.
- **DWIM gate:** small edits (≤ `cm/ai-apply-auto-max-hunks`=1 hunk and
  ≤ `cm/ai-apply-auto-max-lines`=8 lines) auto-apply and return
  `(:status applied …)`. Larger/scattered edits (or a read-only buffer, or
  `REVIEW` = `force`) pop a diff review buffer and return `(:status pending
  :review-buffer NAME)` — Jim applies with `C-c C-c` / rejects with `C-c C-k`;
  the edit is NOT applied until then (re-read the buffer to confirm). `REVIEW`
  overrides: `force | skip | auto` (default `auto`).

Design: `docs/plans/2026-08-28-emacs-agents-bridge-{design,phase2-plan}.md`.

### herdr bind/push — cm/ai-bind-agent + the [emacs-bridge] contract (cm-herdr.el)

`M-x cm/ai-bind-agent` (`C-c a b`) lists the running herdr-managed agents
(`herdr agent list`), lets Jim pick one (cwd-matching agent floated to the top),
and pushes this Emacs's socket handshake into that agent's input via
`herdr agent prompt <pane> …`. It is the explicit / cross-project complement to
Phase 1's automatic same-project registry. Degrades to a `user-error` if `herdr`
isn't on PATH; a `blocked` target prompts for confirmation (a blocked agent
rejects `agent prompt`). The chosen agent is **remembered** instance-globally in
`cm/ai-bound-agent`, so this Emacs is now *paired* with it.

**The bound-agent session layer** (once bound, operate on the pairing — each
`user-error`s "run cm/ai-bind-agent first" if nothing is bound):
- `cm/ai-agent-push` (`C-c a p`) — push the region (if active) or a prompted
  string to the bound agent's input (`herdr agent prompt`).
- `cm/ai-agent-read` — dump the bound agent's recent pane output into
  `*ai-agent:<pane>*`.
- `cm/ai-agent-status` — re-query `herdr agent list` and echo the bound agent's
  live state (vs. the mode-line's bind-time snapshot).
- `cm/ai-unbind-agent` — clear the pairing.

A persistent **mode-line indicator** shows the pairing: `agent:<kind>@<project>`
(e.g. `agent:claude@emacs-again`) when bound, dim `agent:—` when not; the exact
herdr pane id + live status + cwd sit in the hover tooltip. It is a `:eval` of
`cm/ai-bound-agent`, so it can never drift from the actual binding. The binding
is per-Emacs-process (a plain `defvar`), so different instances pair
independently. Deferred fast-follow: `cm/ai-agent-wait` (async
`herdr agent wait --until blocked,done` — block until the agent needs you).

**Agent-side contract (honor this in any Claude session):** when your input
contains a line

    [emacs-bridge] connect {"server_name":"emacs-<PID>","socket":"…","project_root":"…","protocol":1}

it means an Emacs is granting you a direct line back to it. Record the
`server_name`, and thereafter talk to THAT specific Emacs with
`emacsclient -s <server_name> -e '(…)'` (or `emacs-send --server <server_name> -e
'(…)'`) — using the packages protocol / write path from cm-ai-bridge.el. This is
how a cross-project bind reaches the right Emacs when the project registry alone
wouldn't resolve it.

Design + plan: `docs/plans/2026-08-28-emacs-agents-bridge-{design,phase3-plan}.md`.
