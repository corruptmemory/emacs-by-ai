# Emacs ↔ agent links over Rex: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the herdr-based bridge with links between one Emacs and one agent terminal, carried by Rex client actions on rexel's own connections, many-to-many and across machines.

**Architecture:** A generic rexel patch lets Emacs declare client actions and answer calls. `cm-agent-link.el` owns links, tokens, dispatch, paging and health; `cm-agent-actions.el` supplies the actions; `cm-agent-link-ui.el` the commands, picker and list view. The agent side is a bash CLI, `scripts/emacs-link`, that calls `rex -C <emacs> do emacs.<action>`.

**Tech Stack:** Emacs 31 Lisp (ERT, `json-serialize`, `tabulated-list-mode`), rexel 0.7.0 + patch, Rex CLI, bash + jq + base64.

**Spec:** `docs/plans/2026-12-07-emacs-agent-link-design.md`. Read it before any task: it holds the why, the decisions and the measured limits.

## Global Constraints

- Emacs 31+, `lexical-binding: t`, every name in this repo prefixed `cm/`; docstrings `checkdoc`-clean (first line a full sentence, arguments in CAPS). No history or "we" in comments.
- No advice on rexel's private functions. This repo uses only the public helpers Task 1 adds (`rexel-request`, `rexel-connections`, `rexel-connection-host`, `rexel-connection-ready-p`, `rexel-block-location`, `rexel-block-buffer`, `rexel-show-block`, `rexel-client-label`, `rexel-client-actions`, `rexel-client-actions-update`), always through Task 2's adapter functions.
- Results are `json-serialize` values: alists with symbol keys, **vectors for arrays**, `t`, `:false`, `:null`, strings, numbers.
- Sizes (bytes): page threshold `131072` (result JSON above it is paged); page slice `98304` raw bytes (base64 per page); rexel reply guard default `262144`; stage threshold `262144` (argument file above it is staged); stage slice `98304` raw bytes.
- Times (seconds): health tick `20`; backoff after the Nth consecutive failure `2 4 8 16 32 60`; `broken` after `6` failures; `pending` turns `broken` after `600`; page and stage stores expire after `300`; the agent side deletes a record unreachable for `300`.
- Emacs label: `emacs-<PID>@<system-name>`.
- Application errors are results `((error . ((code . "<code>") (message . "<text>"))))`. Codes: `no_link`, `link_closed`, `wrong_block`, `unknown_target`, `stale_buffer`, `unsupported`, `bad_args`, `unknown_page`, `unknown_stage`, `bad_result`, `eval_error`.
- Markdown tables minimal: `| a | b |`, no padding.
- emacs-again commits go straight to `master`; rexel commits go to branch `client-actions` in `straight/repos/rexel`. Nothing is pushed. Every commit message ends with:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01Mr91fPr9Ev1sKZGwV57WSL
  ```
- Tasks 1–8 talk to no running Emacs and no Rex server: tests only. Task 9 is the live run, in `emacs-259883` only; `emacs-249165` is never touched.
- ERT for this repo: `./tests/run-tests.sh`. rexel's suite: `make -C straight/repos/rexel test GHOSTEL_DIR=$PWD/straight/repos/ghostel WEBSOCKET_DIR=$PWD/straight/repos/emacs-websocket`, then `make -C straight/repos/rexel clean` so no `.elc` is left in the clone.

## Review Focus

1. Non-ASCII text (Org with accents or emoji) whose page or stage boundary falls inside a multibyte character must come back byte-identical. Tested in Task 2.
2. When the agent's own terminal is the selected window, a reader called without `buffer` must answer about the file Jim was in, not the terminal. Tested in Task 4.
3. A rexel connection that drops and comes back must go `retrying` and then `ok`, never stay red; one that stays down must end `broken` after the sixth failure. Tested in Task 3.
4. Pushing to a link whose block runs no agent (a bare shell) must ask before pasting, because the paste would run as a shell command. Tested in Task 5.
5. With two Emacsen linked to one agent block, `emacs-link call` without `--emacs` must refuse and name both labels, never pick one. Tested in Task 6.

---

### Task 1: rexel client actions (patch in the rexel clone)

**Files:**
- Modify: `straight/repos/rexel/lisp/rexel.el` (the hello at ~699, the welcome branch of `rexel--on-control-message` at ~771, `rexel--on-event` at ~913, plus a new `;;; Client actions` section and public helpers)
- Modify: `straight/repos/rexel/CHANGELOG.md`, `straight/repos/rexel/README.org` (a short "Client actions" section)
- Test: `straight/repos/rexel/test/rexel-test.el`

**Interfaces:**
- Produces:
  - `rexel-client-label` (defcustom): nil, a string, or a function of no arguments returning one.
  - `rexel-client-actions` (defvar): list of plists `(:name STRING :title STRING :description STRING :args SCHEMA :function FN)`; FN is called `(FN ARGS CALL)`; ARGS is the parsed argument alist (arrays are vectors), CALL an alist with keys `conn call_id action origin session_id block_id requester`.
  - `rexel-client-reply-max-bytes` (defcustom, default `262144`).
  - `(rexel-client-actions-update)`: on every welcomed connection, `client.set_label` (when a label is set) and `client.keymap` with the actions.
  - `(rexel-request CONN METHOD PAYLOAD &optional CALLBACK)`: public form of `rexel--request`.
  - `(rexel-connections)`: list of open, welcomed connections.
  - `(rexel-connection-host CONN)`: host label, nil for this machine.
  - `(rexel-connection-ready-p CONN)`: non-nil when open and welcomed.
  - `(rexel-block-location &optional BUFFER)`: `(CONN SESSION-ID BLOCK-ID)` for a block buffer, else nil.
  - `(rexel-block-buffer CONN BLOCK-ID)`: the live buffer streaming that block, or nil.
  - `(rexel-show-block CONN SESSION-ID BLOCK-ID)`: show that block in the selected window, attaching its session first if needed; returns the buffer.
- Constraint: **no new slots in `rexel--conn`** (the patch must hot-reload into a running Emacs; spec "Settled" item 6).

- [ ] **Step 1:** `git -C straight/repos/rexel switch -c client-actions`.
- [ ] **Step 2: Write the failing tests** in `test/rexel-test.el`, using `rexel-test--with-fake-conn`'s pattern of capturing `rexel--send`:
  - `rexel-test-hello-carries-label`: with `rexel-client-label` `"emacs-1@h"`, the hello's `client` alist has `(label . "emacs-1@h")`; with nil, no `label` key; with a function, its value.
  - `rexel-test-welcome-declares-actions`: after a welcome message on a conn, a `client.keymap` request was sent whose `actions` vector has one entry per spec with `kind` `"client"` and the spec's name, title, description and args; no request when `rexel-client-actions` is nil.
  - `rexel-test-perform-replies-result`: a `client_perform_requested` event for a declared action calls its function with ARGS and CALL (assert `call_id`, `block_id`, and that `conn` is the conn) and sends `client.reply` with `call_id` and `result`.
  - `rexel-test-perform-unknown-action`: replies `error` with code `"unknown_action"`.
  - `rexel-test-perform-signal`: a function that signals → reply `error` code `"failed"` with the error message.
  - `rexel-test-perform-too-large`: with `rexel-client-reply-max-bytes` 100 and a 200-byte result → reply `error` code `"too_large"`; no `result` sent.
  - `rexel-test-actions-update-all-conns`: two ready conns and one not ready → `client.set_label` and `client.keymap` sent on the two ready ones only.
- [ ] **Step 3:** Run rexel's suite (command in Global Constraints). Expected: the new tests fail (void variable / no request sent).
- [ ] **Step 4: Implement** the interfaces above. The label goes in the hello's `client` object as `label`. Actions are declared in the welcome branch for resumed and new clients alike. `client_perform_requested` is a new `pcase` arm in `rexel--on-event`. The size check encodes with the same function `rexel--send` uses.
- [ ] **Step 5:** Run rexel's suite. Expected: all tests pass. Then `make … clean`.
- [ ] **Step 6:** Byte-compile check: `emacs -Q --batch -L straight/repos/emacs-websocket -L straight/repos/ghostel/lisp -L straight/repos/rexel/lisp -f batch-byte-compile straight/repos/rexel/lisp/rexel.el` shows no warnings for the new code; delete the `.elc`.
- [ ] **Step 7: Commit** in the rexel clone on `client-actions`: `git -C straight/repos/rexel commit -am "Client actions: a label, declared actions, and answers to client.perform"` (plus the trailers).

### Task 2: link core, dispatch and paging (`cm-agent-link.el`)

**Files:**
- Create: `cm-agent-link.el`
- Test: `tests/cm-agent-link-tests.el`

**Interfaces:**
- Consumes: Task 1's public helpers, only inside the adapter functions below.
- Produces:
  - Struct `(cl-defstruct (cm/agent-link (:constructor cm/agent-link--make) (:copier nil)) id token conn host session-id block-id name state since failures next-check reason)`; `state` is one of `pending ok idle retrying broken`.
  - Variables: `cm/agent-link--links` (list of links), `cm/agent-link--current` (a link or nil), `cm/agent-link-changed-hook` (run with no arguments whenever links or their states change).
  - Adapter (tests replace these with `cl-letf`): `(cm/agent-link--request CONN METHOD PAYLOAD CALLBACK)`, `(cm/agent-link--connections)`, `(cm/agent-link--conn-host CONN)`, `(cm/agent-link--conn-ready-p CONN)`, `(cm/agent-link--block-location &optional BUFFER)`.
  - `(cm/agent-link-available-p)`: rexel is loadable and has `rexel-client-actions-update`.
  - `(cm/agent-link-label)`: `"emacs-<PID>@<system-name>"`.
  - `(cm/agent-link--new-token)`: 32 lowercase hex characters, from `/dev/urandom` when readable.
  - `(cm/agent-link--add CONN SESSION-ID BLOCK-ID NAME)`: returns the existing link for that conn and block, or a new `pending` one with a fresh token and a unique name (`NAME`, `NAME:2`, `NAME:3`…); runs the changed hook.
  - `(cm/agent-link--remove LINK)`: drops it, remembers its token as closed, clears `cm/agent-link--current` if it was that link, runs the hook.
  - `(cm/agent-link-define-action NAME TITLE DESCRIPTION PROPERTIES REQUIRED FUNCTION)`: registers an action named `emacs.NAME`. PROPERTIES is the JSON Schema `properties` alist without `token`; REQUIRED a list of required property names. FUNCTION is called `(FUNCTION LINK ARGS)` and returns a result alist. Re-defining a name replaces it.
  - `(cm/agent-link-error CODE FORMAT &rest ARGS)`: signals the `cm/agent-link-error` condition; the dispatcher turns it into an error result.
  - `(cm/agent-link--dispatch NAME ARGS CALL)`: the function every declared action runs (see Step 3).
  - `(cm/agent-link-install)`: sets `rexel-client-label` to `#'cm/agent-link-label`, replaces the `emacs.`-prefixed entries of `rexel-client-actions` with the registry's, calls `rexel-client-actions-update`. Does nothing, and returns nil, when not available.
  - Actions defined here: `link.accept` (result `emacs`, `host` (system name), `project_root` or `:null`, `actions` vector of names), `link.close` (`closed` t; echo-area message naming the link), `link.ping` (`ok` t, `state` name), `page` (`id`, `index` → `data`, `index`, `pages`), `stage` (`id`, `index`, `data` → `staged` total bytes).

- [ ] **Step 1: Write the failing tests** in `tests/cm-agent-link-tests.el` (each test binds `cm/agent-link--links` and stubs the adapter):
  - `cm/agent-link-label-format`: matches `^emacs-[0-9]+@.+$` and contains `(emacs-pid)`.
  - `cm/agent-link-token-shape`: 32 chars of `[0-9a-f]`; two calls differ.
  - `cm/agent-link-add-reuses-and-names`: same conn+block twice → `eq` link; a second block with the same name → name `"x:2"`; new links are `pending`.
  - `cm/agent-link-dispatch-token-checks`: unknown token → `no_link`; a removed link's token → `link_closed`; CALL `block_id` different from the link's → `wrong_block`; no `block_id` in CALL → allowed.
  - `cm/agent-link-accept-confirms`: `link.accept` on a pending link → state `ok`, result has `emacs` = label and an `actions` vector containing `"emacs.link.ping"`.
  - `cm/agent-link-close-removes`: `link.close` → link gone, later call with its token → `link_closed`.
  - `cm/agent-link-error-becomes-result`: an action calling `(cm/agent-link-error "stale_buffer" "x %d" 1)` → `((error (code . "stale_buffer") (message . "x 1")))`; an action signalling a plain `error` → code `"failed"`.
  - `cm/agent-link-bad-result`: an action returning a list of strings (not serializable) → error code `bad_result`.
  - `cm/agent-link-paging-roundtrip`: a result whose JSON is 300 000 bytes and contains `"é😀"` straddling the 98 304-byte page boundaries → dispatch returns `paged` with `pages` 4 and `bytes` equal to the JSON's byte length; fetching every page with `page` and concatenating the base64-decoded bytes, then `decode-coding-string` UTF-8, `json-parse-string`s back to an equal result.
  - `cm/agent-link-page-unknown`: `page` with an unknown id → `unknown_page`.
  - `cm/agent-link-stage-roundtrip`: three `stage` calls whose base64 data together hold a multibyte text split mid-character, then an action called with `staged` = that id receives `text` equal to the original string and no `staged` key; an unknown `staged` id → `unknown_stage`.
  - `cm/agent-link-store-expiry`: a page or stage entry older than 300 s (stub `float-time`) is gone.
  - `cm/agent-link-successful-call-marks-ok`: a `retrying` link that makes a successful call becomes `ok` and the changed hook ran.
- [ ] **Step 2:** `./tests/run-tests.sh`. Expected: the new file fails to load (`cm-agent-link` missing).
- [ ] **Step 3: Implement** `cm-agent-link.el` with the interfaces above. `cm/agent-link--dispatch`: find the link by `token` → check closed/unknown/block → if `staged` is in ARGS replace it with `text` → call the action's FUNCTION inside `condition-case` → serialize with `json-serialize` (a serialization error is `bad_result`) → page when longer than 131072 bytes → on success mark the link `ok` if it was `pending`/`retrying`/`broken` (not `idle`: that is the agent's program, not the link). Page and stage stores are hash tables keyed by a random id, swept of entries older than 300 s on every access.
- [ ] **Step 4:** `./tests/run-tests.sh`. Expected: all pass, older suites included.
- [ ] **Step 5: Commit** `cm-agent-link.el` and the tests: `"agent-link: links, tokens, dispatch and paging over Rex client actions"`.

### Task 3: health and mode-line (in `cm-agent-link.el`)

**Files:**
- Modify: `cm-agent-link.el`
- Test: `tests/cm-agent-link-tests.el`

**Interfaces:**
- Consumes: Task 2's struct, adapter and hook.
- Produces:
  - `(cm/agent-link--check LINK)`: one asynchronous health check (Step 3).
  - `(cm/agent-link--record-failure LINK REASON)`, `(cm/agent-link--record-ok LINK AGENT-RUNNING)`.
  - `(cm/agent-link--program-state RESULT)`: a short string from a `program_status` result, e.g. `"claude-code: working"`, or nil when no record names an app.
  - `(cm/agent-link--tick)`: checks every due link; the timer `cm/agent-link--timer` runs it every 20 s while links exist and is cancelled when the last link goes.
  - `(cm/agent-link--mode-line)`: nil or a propertized string; installed once as `(:eval (cm/agent-link--mode-line))` in `global-mode-string`.
  - Faces `cm/agent-link-ok` (inherits `success`), `cm/agent-link-warn` (`warning`), `cm/agent-link-bad` (`error`).
  - Each link gets a `program` field (add it to the struct) holding the last `cm/agent-link--program-state`, for the list view.

- [ ] **Step 1: Write the failing tests:**
  - `cm/agent-link-check-ok`: conn ready, `session.describe_block` answers, `program_status` returns a record with app `claude-code` → `ok`, failures 0, `program` `"claude-code: …"`.
  - `cm/agent-link-check-idle`: `program_status` returns no records → `idle`, reason `"no agent running"`.
  - `cm/agent-link-check-terminal-closed`: `describe_block` answers error code `"not_found"` → `broken` at once, reason `"terminal closed"`.
  - `cm/agent-link-backoff`: six failures in a row (conn not ready) → states `retrying` ×5 with next-check offsets 2, 4, 8, 16, 32 s, then `broken` reason `"unreachable"`; the redial adapter was asked each time.
  - `cm/agent-link-recovers`: a `broken` (unreachable) link whose next check succeeds → `ok`.
  - `cm/agent-link-pending-timeout`: a `pending` link 601 s old → `broken`, reason `"never accepted"`; 599 s old → still `pending`.
  - `cm/agent-link-mode-line-strings`: no links → nil; one local link named `emacs-again` → `" agent:emacs-again"`; with host `"laptop"` → `" agent:emacs-again@laptop"`; three links → `" agents:3"`.
  - `cm/agent-link-mode-line-face`: all `ok` → `cm/agent-link-ok`; any `pending`/`idle`/`retrying` → `cm/agent-link-warn`; any `broken` → `cm/agent-link-bad`.
  - `cm/agent-link-timer-lifecycle`: adding the first link starts the timer, removing the last cancels it.
- [ ] **Step 2:** `./tests/run-tests.sh`. Expected: new tests fail.
- [ ] **Step 3: Implement.** Resolve the link's connection from its `host` on every check, through a new adapter function `(cm/agent-link--conn-for-host HOST)` (the ready connection whose `rexel-connection-host` equals HOST, nil meaning this machine): a dropped connection with no session attached is replaced by a new object when it is dialled again, so the `conn` slot is only a cache. A check: no ready connection → record failure `"server unreachable"` and call the adapter `(cm/agent-link--redial HOST)`, which runs `cm/rexel-connect-hosts` when it is defined; ready → `session.describe_block` → on success `block.method` with `method` `"program_status"` → `record-ok`. Any non-`not_found` error or no answer within 10 s → failure. The tooltip lists one line per link: name, host or `local`, state, reason. mouse-1 runs `cm/agent-links` (declared, defined in Task 5).
- [ ] **Step 4:** `./tests/run-tests.sh`. Expected: all pass.
- [ ] **Step 5: Commit** `"agent-link: health checks with backoff, and the mode-line"`.

### Task 4: the actions (`cm-agent-actions.el`) and terminal-aware buffer resolution

**Files:**
- Create: `cm-agent-actions.el`
- Modify: `cm-ai-bridge.el` (`cm/ai--resolve-buffer` at ~74; shared helpers extracted from the readers at ~111–235)
- Test: `tests/cm-agent-actions-tests.el`, `tests/cm-ai-bridge-tests.el`

**Interfaces:**
- Consumes: `cm/agent-link-define-action`, `cm/agent-link-error` (Task 2); `cm/ai-apply-edit` and the review gate (existing).
- Produces:
  - `(cm/ai--terminal-buffer-p BUFFER)`: non-nil when BUFFER's mode derives from `ghostel-mode`.
  - `cm/ai--resolve-buffer` with TARGET nil returns the selected window's buffer unless it's a terminal, else the buffer of the most recently used window (selected frame first, then other frames) showing a non-terminal buffer, else the selected window's buffer.
  - Actions `emacs.context`, `emacs.visible`, `emacs.text`, `emacs.content`, `emacs.project`, `emacs.directory`, `emacs.edit`, `emacs.eval`, with the arguments and result fields of the spec's §6 table. `buffer` resolution errors → `unknown_target`. `text` with an unknown `scope` → `bad_args`. `content` puts the text in `files` → `content`. `edit` maps `cm/ai-apply-edit`'s packages: `applied` → `status` `"applied"` + `hunks`, `lines`; `pending` → `status` `"pending"` + `review_buffer`; its `stale-buffer` → error `stale_buffer` (with `expected`, `actual` ticks); `review` strings `"auto"`, `"force"`, `"skip"` → nil, `force`, `skip`. `eval` reads one form from `expr` and evaluates it lexically; a read or eval signal → `eval_error` with the message.
  - Caps: `project` lists at most 200 changed paths and sets `truncated` t when more; `directory` at most 500 entries, `truncated` likewise. Git runs with `call-process` and a 5 s timeout via `with-timeout`.

- [ ] **Step 1: Write the failing tests:**
  - In `tests/cm-ai-bridge-tests.el`: `cm/ai-resolve-buffer-skips-terminal`: a frame whose selected window shows a buffer in a mode derived from a stub `ghostel-mode` and another window, used just before, showing a file buffer → nil TARGET resolves to the file buffer. (Define the stub mode in the test only when `ghostel-mode` isn't loaded.) The existing nil-target test keeps passing.
  - In `tests/cm-agent-actions-tests.el` (call actions through `cm/agent-link--dispatch` with a test link, or the registered FUNCTION directly):
    - `cm/agent-actions-context-shape`: keys `file buffer mode line column org_path modified region tick`; `org_path` is a vector.
    - `cm/agent-actions-text-scopes`: in a temp buffer with two paragraphs and point in the second, `paragraph` returns the second's text and its start/end lines; `line`; `nearby` with `lines` 1; unknown scope → `bad_args`.
    - `cm/agent-actions-content-files`: result has `files` → `content` equal to the buffer text and the buffer's `tick`.
    - `cm/agent-actions-edit-applied`: small change at the right tick → `"applied"`; wrong tick → `stale_buffer`; `review` `"force"` → `"pending"` and a review buffer exists (kill it after).
    - `cm/agent-actions-directory-cap`: a temp dir with 3 files → 3 entries with `name`, `type`, `size`; with the cap let-bound to 2 → 2 entries and `truncated` t.
    - `cm/agent-actions-project-non-git`: a temp dir without git → `root`, `name`, and `branch` `:null`, no error.
    - `cm/agent-actions-eval`: `"(+ 1 2)"` → `value` `"3"`; `"(error \"no\")"` → `eval_error`; `"(("` → `eval_error`.
    - `cm/agent-actions-unknown-buffer`: `context` with `buffer` `"no-such-buffer-x"` → `unknown_target`.
- [ ] **Step 2:** `./tests/run-tests.sh`. Expected: new tests fail.
- [ ] **Step 3: Implement.** Extract the text-locating logic (paragraph, line, region-or-paragraph, org subtree, nearby) from the `cm/ai-*-at-point` readers into helpers returning `(TEXT START-LINE END-LINE)`, used by both the elisp readers and `emacs.text`. Nothing in `cm-agent-actions.el` writes to `~/.emacs-ai/`. `project` uses `project-current` for the root and name, `git status --porcelain=v1 -b` for branch and changes, `buffer-list` filtered by root for open buffers (`buffer`, `file`, `modified`), `flymake-diagnostics` counts per buffer where `flymake-mode` is on, `eglot-current-server` presence per buffer.
- [ ] **Step 4:** `./tests/run-tests.sh`. Expected: all pass, `cm-ai-bridge-tests` included.
- [ ] **Step 5: Commit** `"agent-actions: context, text, content, project, directory, edit and eval for linked agents"`.

### Task 5: commands, picker, list view and push (`cm-agent-link-ui.el`)

**Files:**
- Create: `cm-agent-link-ui.el`
- Modify: `cm-agent-link.el` (two adapter functions)
- Test: `tests/cm-agent-link-ui-tests.el`

**Interfaces:**
- Consumes: Tasks 2–3 (links, adapter, hook, `program` field, faces); `rexel-block-buffers`, `rexel-session-label` (existing rexel functions), and `rexel-block-buffer` / `rexel-show-block` through two more adapter functions added to `cm-agent-link.el`: `(cm/agent-link--block-buffer LINK)`, `(cm/agent-link--show-block LINK)`.
- Produces:
  - `(cm/agent-link--connect-line LINK)`: exactly `emacs-link accept --emacs <label> --token <token>  # [emacs-link] This Emacs offers you a link: run this command, then `emacs-link help`.` (two spaces before `#`, backticks literal).
  - `(cm/agent-link--type LINK TEXT)`: `block.method` with `method` `"input"`, `args` `((parts . [((paste . TEXT)) ((key . "enter"))]))`.
  - Commands: `cm/agent-link` (link the block at point or a picked attached block; agents first, i.e. buffers whose `ghostel-program-status` is non-nil), `cm/agent-unlink`, `cm/consult-agents` (sets `cm/agent-link--current`), `cm/agent-push` (TEXT), `cm/agent-links` (list view).
  - `(cm/agent-link-read PROMPT)`: returns a link; one link → no prompt; several → `completing-read` with annotations (host, state, program) and the current link as default; none → `user-error`.
  - `cm/agent-links-mode` (`tabulated-list-mode`), buffer `*Agent Links*`; columns `Agent` 20, `Host` 12, `Health` 9, `State` 26, `Since` 8; keys RET `cm/agent-links-open`, `k` `cm/agent-links-close`, `m` mark, `u` unmark, `x` `cm/agent-links-close-marked`, `g` refresh, `c` `cm/agent-links-set-current`. It re-renders on `cm/agent-link-changed-hook`.
  - `cm/agent-push--default`: moved from `cm/rexel-push--default` (review overview default text, unchanged wording).
  - Every command first checks `(cm/agent-link-available-p)` and otherwise signals `user-error` "rexel has no client actions; update rexel".

- [ ] **Step 1: Write the failing tests** (adapter and `cm/agent-link--type` stubbed; `y-or-n-p` and `completing-read` stubbed with `cl-letf`):
  - `cm/agent-link-ui-connect-line`: exact string for label `emacs-1@h` and token `abc`.
  - `cm/agent-link-ui-link-sends-line`: `cm/agent-link` in a buffer whose `cm/agent-link--block-location` returns a location → one `pending` link and one `cm/agent-link--type` call with the connect line.
  - `cm/agent-link-ui-read-single-no-prompt`: one link → returned without calling `completing-read`.
  - `cm/agent-link-ui-push-idle-asks`: push to an `idle` link: `y-or-n-p` answering nil → no `type` call and a `user-error`; answering t → one call. Push to an `ok` link → no question.
  - `cm/agent-link-ui-push-fallback`: no links → falls back to an attached block buffer (stub `rexel-block-buffers`) without error.
  - `cm/agent-link-ui-list-rows`: two links → two rows with the right Agent, Host (`local` for nil), Health columns; `k` on the first removes that link; marking both and `x` removes both.
  - `cm/agent-link-ui-unavailable`: with `cm/agent-link-available-p` nil, `cm/agent-link` signals the `user-error` above.
- [ ] **Step 2:** `./tests/run-tests.sh`. Expected: new tests fail.
- [ ] **Step 3: Implement.** RET in the list: the block's live buffer via `cm/agent-link--block-buffer` → `switch-to-buffer` in the selected window; else `cm/agent-link--show-block`. `g` also refreshes every link's `program` with `program_status` and re-renders when answers arrive.
- [ ] **Step 4:** `./tests/run-tests.sh`. Expected: all pass.
- [ ] **Step 5: Commit** `"agent-link: link, unlink, picker, push and the links list"`.

### Task 6: the agent-side CLI (`scripts/emacs-link`)

**Files:**
- Create: `scripts/emacs-link` (bash, executable), `tests/fixtures/rex-stub` (bash, executable), `tests/emacs-link-test.sh` (executable)
- Modify: `tests/run-tests.sh` (run `tests/emacs-link-test.sh` after ERT; keep ERT's exit status)

**Interfaces:**
- Consumes: the action names and result shapes of Tasks 2 and 4; the Global Constraints' sizes and error codes.
- Produces the CLI of spec §5:
  - Global flags before the subcommand: `--rex PATH` (default `rex`), `--block ID` (default `$REX_BLOCK`), `--state-dir DIR` (default `${XDG_STATE_HOME:-$HOME/.local/state}/emacs-link`), `--files-dir DIR` (default `/tmp/emacs-link-$UID`).
  - `accept --emacs L --token T`, `call [--emacs L] ACTION [k=v…] [--args @FILE|JSON]`, `list`, `close [--emacs L]`, `help [--emacs L]`, `--install`.
  - Records `<state-dir>/<block-id with ':' replaced by '_'>/<label>.json`: `{"emacs","token","block","accepted_at","unreachable_since"}`, mode 600, directories 700.
  - Every Rex call: `<rex> -C <label> -b <block> do emacs.<action> --args @<tmpfile> --json`; the reply's result is `.result` when the output has `performed_by`, else the whole output.
  - Exit codes: 0 success; 1 an `error` result (code and message on stderr); 2 usage, missing block, missing record, or a Rex failure.
  - rex exit 3 ("client target … not found") → "Emacs <label> is unreachable"; sets `unreachable_since` if unset; deletes the record when it was already set ≥ 300 s ago.
  - `no_link` / `link_closed` → delete the record, say so on stderr, exit 1.
  - `files` in a result: each entry written to `<files-dir>/<label>/<action>-<epoch-ms>-<name>` and replaced by its path in the printed JSON.
  - `paged` result: fetch `emacs.page` for `0..pages-1`, base64-decode and concatenate, then treat the concatenation as the result.
  - Argument file over 262144 bytes holding a `text` field: send it with `emacs.stage` in 98304-byte raw slices (base64), then the action with `staged` instead of `text`.
  - `help` prints usage, then (with a record) `rex -C <label> actions --json` reduced to name and description.

- [ ] **Step 1: Write `tests/fixtures/rex-stub`:** appends its argv (one line, `\x1f`-separated) to `$STUB_DIR/calls`; finds the action after `do`; replies with the contents of `$STUB_DIR/<action>.out` (or `<action>.<n>.out` for the nth call of that action when present) and exits with `$STUB_DIR/<action>.exit` (default 0); copies the `--args` file to `$STUB_DIR/<action>.<n>.args`.
- [ ] **Step 2: Write the failing tests** in `tests/emacs-link-test.sh` (plain bash, a `check` helper, temp dirs, `--rex tests/fixtures/rex-stub`, non-zero exit on any failure):
  - `accept` saves a record with the token; the Rex call carried `-C emacs-1@h -b block:x do emacs.link.accept` and `token` in the args file.
  - `call context` without `--emacs` and one record → uses it; prints the result JSON.
  - two records, `call context` without `--emacs` → exit 2, stderr names both labels (Review Focus 5).
  - `call content` with a `files.content` result → the printed JSON has a path, and that file holds the text.
  - `paged` result with 3 pages of base64 → the reassembled result is printed.
  - a 300 000-byte `text` in `--args` → four `emacs.stage` calls, then the action called with `staged` and without `text`.
  - rex exit 3 → exit 2, "unreachable", `unreachable_since` set; same again with `unreachable_since` 400 s old → record deleted.
  - `link_closed` result → record deleted, exit 1.
  - `close` → `emacs.link.close` called and record deleted.
  - output wrapped as `{"performed_by":…,"result":…}` and bare result → same printed result.
- [ ] **Step 3:** `bash tests/emacs-link-test.sh`. Expected: fails (`scripts/emacs-link` missing).
- [ ] **Step 4: Implement `scripts/emacs-link`** (`set -euo pipefail`, `jq` for JSON, `base64 -w0` / `base64 -d`, `mktemp` for argument files). `--install` symlinks into `~/.local/bin`, like `scripts/emacs-send --install`.
- [ ] **Step 5:** `bash tests/emacs-link-test.sh` and `./tests/run-tests.sh`. Expected: both pass.
- [ ] **Step 6: Commit** `"emacs-link: the agent-side CLI for links, with paging, staging and pruning"`.

### Task 7: wire it into init.el and remove herdr and the writing assistant

**Files:**
- Modify: `init.el` (the rexel block ~1139–1300, the AI section ~2840–3224)
- Delete: `cm-herdr.el`, `tests/cm-herdr-tests.el`

**Interfaces:**
- Consumes: everything above.
- Produces: keys `C-c a l` `cm/agent-link`, `C-c a a` `cm/consult-agents`, `C-c a p` `cm/agent-push`, `C-c a k` `cm/agent-unlink`, `C-c a L` `cm/agent-links`; `C-c C-r p` → `cm/agent-push` in `rexel-prefix-map`; `C-c C-r y` unchanged.

- [ ] **Step 1:** Remove `cm/rexel-agent-buffer`, `cm/rexel-push--default`, `cm/rexel-push` and the `C-c C-r p` binding to them; bind `C-c C-r p` to `cm/agent-push` instead. Rewrite the comment above to describe pushing to a linked agent.
- [ ] **Step 2:** In the AI section: delete `cm/ai-share`, `cm/ai-accept`, `cm/ai-diff`, the whole `;;;; Interactive suggestions buffer.` section (faces, popper/display rules, mode, `cm/ai-show-suggestions`, `suggestions.json` handling), and the herdr `load` with its `b`/`p` bindings. Keep `(load (locate-user-emacs-file "cm-ai-bridge") t)` and `cm/ai-map` on `C-c a`. Rewrite the section's header comment: the `C-c a` keys above, the agent link in two lines, and the `emacs-send` reads kept for same-machine use.
- [ ] **Step 3:** Load the new libraries after rexel: `(with-eval-after-load 'rexel (when (load (locate-user-emacs-file "cm-agent-link") t) (load (locate-user-emacs-file "cm-agent-actions") t) (load (locate-user-emacs-file "cm-agent-link-ui") t) (cm/agent-link-install)))`, plus autoloads (or `declare-function` + `autoload`) so the `C-c a` keys work before rexel loads. On a rexel without the patch, `cm/agent-link-install` does nothing and Emacs starts cleanly.
- [ ] **Step 4:** `git rm cm-herdr.el tests/cm-herdr-tests.el`; `grep -n "herdr\|cm/ai-share\|cm/ai-accept\|cm/ai-diff\|ai-suggestions\|cm/rexel-push" init.el *.el tests/*.el` returns nothing.
- [ ] **Step 5:** `./tests/run-tests.sh` passes, and a clean batch load succeeds: `emacs --batch --init-directory=$PWD --eval '(progn (load (expand-file-name "init.el" user-emacs-directory)) (princ (list (fboundp (quote cm/agent-link)) (lookup-key global-map (kbd "C-c a l")))))'` prints `(t cm/agent-link)` and no error. (If a full batch init is impractical here, byte-compile `init.el` with `emacs --batch -f batch-byte-compile` against the straight load path instead and report which check ran.)
- [ ] **Step 6: Commit** `"init: agent links replace the herdr bind and the writing assistant"`.

### Task 8: documents and the global skill

**Files:**
- Modify: `docs/agent-guide/ai-bridge.md` (rewrite), `CLAUDE.md` (Key Files, architecture item 15, "Talking to the running Emacs", the AI-bridge row of the guides table), `docs/agent-guide/code-review.md` (`cm/rexel-push` mentions)
- Create: `~/.claude/skills/emacs-link/SKILL.md` (outside this repo; not committed by this task)

- [ ] **Step 1:** Rewrite `ai-bridge.md` around two paths: **agent links** (what a link is, the connect line, `emacs-link` subcommands, the action table, paging and files, errors, health colours and the Emacs keys, the rexel patch and its delivery) and **same machine** (`emacs-send`, the registry, the elisp packages, the write path). Remove herdr, `[emacs-bridge]`, `suggestions.json` and the writing-assistant keys. Its first-trap line: replies over 128 KiB are paged, and a reply near 1 MiB drops every terminal on that server.
- [ ] **Step 2:** `CLAUDE.md`: Key Files gains `cm-agent-link.el`, `cm-agent-actions.el`, `cm-agent-link-ui.el`, `scripts/emacs-link`; item 15 becomes "Agent links" in one paragraph; in "Talking to the running Emacs" the `[emacs-bridge]` and suggestions bullets go and one bullet arrives: a line `emacs-link accept --emacs … --token …  # [emacs-link] …` in your input is an Emacs offering a link: run it, then `emacs-link help`. The guides-table row names the agent link and its first trap.
- [ ] **Step 3:** `code-review.md`: `cm/rexel-push` → `cm/agent-push` (`C-c C-r p`, `C-c a p`), noting it goes to the picked linked agent.
- [ ] **Step 4:** Write `~/.claude/skills/emacs-link/SKILL.md` (frontmatter `name: emacs-link`, a description that triggers on "[emacs-link]" lines and on requests to look at or edit what Jim has open in Emacs): what the connect line is, run it, `emacs-link help`, `emacs-link list` after a compaction, that results with `files` are local paths, and that `link_closed` means Jim closed the link. Under 40 lines.
- [ ] **Step 5:** Tables minimal; `grep -rn "herdr\|emacs-bridge\]\|suggestions.json" CLAUDE.md docs/agent-guide/` returns only intentional history mentions (none expected).
- [ ] **Step 6: Commit** the repo documents: `"docs: agent links in the AI bridge guide, CLAUDE.md and the review guide"`. Leave the skill uncommitted in `~/.claude` (Jim decides on that repo).

### Task 9: live verification (controller, not a subagent)

Done by the session that holds this Claude terminal, in `emacs-259883` only, through `emacs-send --server emacs-259883`.

- [ ] **Step 1:** Hot-load: `load` the patched `straight/repos/rexel/lisp/rexel.el` source, then the three libraries, then `(cm/agent-link-install)`. `rex client ls --json` shows the label `emacs-259883@godlike-omarchy` on both of its rexel clients (local and laptop), and `rex -C emacs-259883@godlike-omarchy actions --json` lists the `emacs.*` actions (the spike's `emacs.ping`/`emacs.never` replaced).
- [ ] **Step 2:** Check `program_status` live on this block (records name `claude-code`) and on a plain shell block (no records); check the error code `session.describe_block` gives for a closed block. Adjust Task 3's code if they differ from the tests' assumptions, with a test.
- [ ] **Step 3:** `scripts/emacs-link --install`; from Emacs, `cm/agent-link` on `*rex:emacs-again:1*` (this session). The connect line arrives as a prompt here; run it. Mode-line goes yellow then green.
- [ ] **Step 4:** Call every action with `emacs-link call`: `context` (while the terminal is the selected window, it must name the file buffer), `visible`, `text` each scope, `content` of a buffer over 300 KB (paged, file written), `project`, `directory`, `edit` (small auto, `force` pending, stale tick), `eval`, `link.ping`.
- [ ] **Step 5:** Health: open `cm/agent-links`, check columns; close the link with `k` and see the next `emacs-link call` report `link_closed` and drop the record; link again and close from the agent with `emacs-link close`.
- [ ] **Step 6:** Across machines: `rex cp scripts/emacs-link laptop:<scratch>/`; attach a laptop shell block in `emacs-259883` without disturbing Jim's window layout (save and restore it); link it; the connect line runs in that shell (`emacs-link` resolved from the scratch path via a `PATH` prefix typed first); then `rex -S laptop run` the scratch script's `call context` and `call content` against the desktop Emacs. Close the link and the laptop block afterwards.
- [ ] **Step 7:** Record results in the design doc's status line; fix anything found through the owning task's tests first.
