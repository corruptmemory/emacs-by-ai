# AI bridge (Claude Code ↔ Emacs)

Two paths connect a coding agent to a running Emacs. **Agent links** work
across Rex terminals, including the other machine. **Same machine** works
through `emacs-send` and the instance registry for an agent in any terminal
on this machine.

**First trap:** a reply over 128 KiB (131072 bytes of result JSON) is paged,
and rexel refuses to send one over the server's message limit (1 MiB), which
fails the call.
`emacs-link` fetches the pages for you; code that answers an action must
return large content as a `files` entry, never inline.

Design: `docs/plans/2026-12-07-emacs-agent-link-design.md`.

## Agent links

A link ties one agent's Rex terminal block to one Emacs. It is a record of
the block, the Emacs label (`emacs-<PID>@<system-name>`) and a token. The
agent calls Emacs through Rex client actions (`rex -C LABEL do
emacs.ACTION`, which `emacs-link` wraps); Emacs answers from
`cm-agent-actions.el`. Links do not
survive an Emacs restart: a new Emacs has a new label.

Files:

| File | Role |
|---|---|
| `cm-agent-link.el` | Link records, health checks, mode-line indicator, action registry, paging and staging, the adapter over rexel |
| `cm-agent-actions.el` | The actions an agent can call |
| `cm-agent-link-ui.el` | Commands, picker, push and the `*Agent Links*` view |
| `scripts/emacs-link` | The agent-side CLI (bash, `jq`, `base64`) |
| `scripts/emacs-link.ps1` | Runs it in Git Bash for PowerShell |

### Making a link

`C-c a l` (`cm/agent-link`) picks a Rex terminal block and types this line
into it:

    emacs-link accept --emacs 'emacs-<PID>@<host>' --token 'TOKEN'  # [emacs-link] This Emacs offers you a link: run this command, then `emacs-link help`.

An agent that sees that line in its input runs it, then runs
`emacs-link help`. `accept` completes the link and the record becomes `ok`.
A link still `pending` after 600 seconds becomes `broken` ("never
accepted"). `C-c a k` (`cm/agent-unlink`) closes a link: the agent's next
call answers `link_closed`, and `emacs-link` drops the record then. A record
whose Emacs is gone (it quit, so Rex no longer reaches its label) is dropped
at the first call after 300 seconds unreachable.

### `emacs-link` (agent side)

Records live in `${XDG_STATE_HOME:-~/.local/state}/emacs-link`, one per
link, keyed by the agent's block. The block defaults to `$REX_BLOCK`
(`--block`). `--emacs LABEL` can be left out when the block has one link.
A label has only letters, digits, `.`, `_`, `@` and `-` and does not start
with `.`; `emacs-link` refuses any other (exit 2). `emacs-link --install`
symlinks the script into `~/.local/bin`; where `emacs-link` is not yet on
`PATH`, run `~/.config/emacs/scripts/emacs-link --install`. On Windows it also
installs `emacs-link.ps1`, for PowerShell ([windows](windows.md)).

| Subcommand | Does |
|---|---|
| `accept --emacs LABEL --token TOKEN` | Completes a link from the connect line |
| `call [--emacs LABEL] ACTION [K=V ...] [--args @FILE\|JSON]` | Calls an action and prints its JSON result |
| `list` | Pings every link of the block, one status line each |
| `close [--emacs LABEL]` | Closes the link from the agent side |
| `help [--emacs LABEL]` | Prints usage, then the actions the linked Emacs offers |

- `call` adds the token. `K=V` is a string argument; a whole number, `true`
  or `false` becomes that JSON value; `K:=JSON` sets raw JSON. `K=V` pairs
  override `--args`.
- Exit status: 0 success; 1 the action returned an error (code and message
  on stderr); 2 usage, no block, no record, or a Rex failure.
- `list` prints `ok`, `unreachable`, `closed` (record dropped), `error CODE:
  MSG` or `rex error: ...`, and exits 0 only when every link is `ok`. A
  record unreachable for 300 seconds is dropped.
- `close` drops the record on success, `no_link` and `link_closed`; any other
  outcome keeps it.
- After a context compaction, run `emacs-link list` to see which links exist.

### Actions

All actions take the token (added by `emacs-link call`). `buffer` is a buffer
name or file path and defaults to the buffer Jim is looking at, preferring
any window on screen that is no terminal, so it is a terminal only when
nothing else is shown; `edit` requires it.

| Action | Arguments | Result |
|---|---|---|
| `context` | `buffer?` | file, buffer, mode, line, column, org_path, modified, region, tick |
| `visible` | none | the windows on screen: buffer, file, mode, modified, selected, terminal, start_line, end_line, point_line |
| `text` | `buffer?`, `scope` (line, paragraph, region-or-paragraph, org-subtree, nearby), `lines?` (default 5) | buffer, scope, text, start_line, end_line, tick |
| `content` | `buffer?` | buffer, file, mode, tick, `files.content` |
| `project` | `buffer?` or `dir?` | root, name, git state, changed paths (max 200), the project's file buffers with flymake counts |
| `directory` | `dir` | entries with type, size, mtime, open, modified (max 500) |
| `edit` | `buffer`, `tick`, `text` (or staged), `review?` (auto, force, skip) | applied, pending or a `stale_buffer` error |
| `eval` | `expr` | value, the `prin1` of the result |

- `edit` takes the buffer, the whole new buffer text and the `tick` from a
  read of that buffer; without `buffer` it answers `bad_args`. A small
  edit (one hunk, at most 8 lines) applies at once (`status: applied`). A
  larger one, a read-only buffer or `review=force` shows a review buffer and
  returns `status: pending` with `review_buffer`; the edit is not applied
  until Jim presses `C-c C-c` there (`C-c C-k` rejects). A tick mismatch
  returns `stale_buffer`: read again and retry. For a saved, clean file,
  editing the file on disk works too; auto-revert picks it up.
- `eval` signals and trailing text after the form return `eval_error`.

### Results, paging and files

Results are JSON: alists as objects, vectors as arrays. A result with a
`files` key holds content too big or too raw for JSON; `emacs-link call`
writes each entry to `/tmp/emacs-link-$UID` (`--files-dir`) and replaces it
with the local path in the printed result. Those paths belong to the agent's
machine, so a remote agent reads its own copy. Before it writes one,
`emacs-link` deletes that Emacs's delivered files over 60 minutes old.

- A result over 131072 bytes is paged in slices of 98304 raw bytes
  (base64 per page); `emacs-link` fetches and joins them.
- An `edit` text over 262144 bytes is staged to Emacs in slices of 98304
  bytes; `emacs-link` does this when the text is large.
- Page and stage stores expire after 300 seconds.

### Errors

An application error is a result `{"error": {"code": ..., "message": ...}}`;
`emacs-link` prints the code and message to stderr and exits 1.

| Code | Meaning |
|---|---|
| `no_link` | The token matches no link |
| `link_closed` | Jim closed the link; stop calling |
| `wrong_block` | The token belongs to another block than the caller's |
| `unknown_target` | The buffer does not resolve (a bad directory is `bad_args`) |
| `stale_buffer` | The edit's tick is behind the buffer; read again |
| `unsupported` | No such action |
| `bad_args` | Missing or malformed arguments |
| `unknown_page`, `unknown_stage` | The page or stage expired or never existed |
| `bad_result` | The result is no JSON value, or an edit package was unexpected |
| `eval_error` | `eval` failed to read or run the form |
| `failed` | Any other error inside an action, with its message |

### Health and the Emacs keys

Emacs checks a link as soon as its agent accepts it, so the agent's program
is known before a first push, then every 20 seconds. After a failure the next check
waits 2, 4, 8, 16, 32, then 60 seconds; the sixth failure in a row makes the
link `broken` ("unreachable"); a `broken` link is checked every 60 seconds
but dials no server. A check is one `program_status` request; a vanished
block (`not_found`) or session (`session_not_found`, as after its last tab
closed) makes the link `broken` ("terminal closed").

| State | Meaning |
|---|---|
| `pending` | Offered, not yet accepted |
| `ok` | Reachable, agent program running |
| `idle` | Reachable, the block runs no agent program |
| `retrying` | A check failed; backing off |
| `broken` | Unreachable: checked again every 60 seconds. Never accepted: not checked again, only the agent's `accept` revives it |

The mode line shows `agent:NAME` (`@host` when remote) or `agents:N`, green
when every link is `ok`, red when any is `broken`, otherwise yellow. Clicking
it opens the list.

| Key | Command |
|---|---|
| `C-c a l` | `cm/agent-link`, link an agent's block |
| `C-c a a` | `cm/consult-agents`, pick the current agent, the default of later pickers (push, unlink) |
| `C-c a p`, `C-c C-r p` | `cm/agent-push`, send the region or a prompted text to the picked agent |
| `C-c a k` | `cm/agent-unlink` |
| `C-c a L` | `cm/agent-links`, the `*Agent Links*` list |

In `*Agent Links*`: `RET` shows the block, `k` closes, `m`/`u` mark and
unmark, `x` closes the marked links, `g` refreshes, `c` sets the current link.
`cm/agent-push` with no links offers a transient one to a picked block. It
asks before pasting unless the agent is known to run: a link that is `ok`
with a reported program, or, with no links, a block whose buffer reports an
agent program. Typing refuses text over 262144 bytes of UTF-8.

### What links need from rexel

rexel 0.8.0 or later, which needs ghostel 0.69.0 and Rex 1.0.0. Until
2026-12-17 links ran on a patch of our own, offered upstream as
[dakra/rexel#11](https://github.com/dakra/rexel/pull/11). The maintainer
closed it in favor of another design,
[#17](https://github.com/dakra/rexel/pull/17), which 0.8.0 has.

The adapter functions in `cm-agent-link.el` are the only callers of rexel,
and they use its public functions alone (rexel's README, "For other
packages"). Never advise rexel's private functions for links. Without
0.8.0 the link commands signal a `user-error`; on Windows they do so when
`cm/windows-agent-links` is nil (see [windows](windows.md)).

- `cm/agent-link-install` sets `rexel-client-label`, with `setopt` so that its
  setter labels the open connections, and defines every action with
  `rexel-define-action`, which declares them there too.
- rexel names a server by its host label, nil being this machine's.
  **Trap:** `rexel-host` also returns nil for a block whose connection
  closed. `cm/agent-link--block-location` asks `rexel-attached-p` to tell the
  two apart.
- An action runs from a timer, not in the connection's filter, and the caller
  waits 10 seconds, or as long as its `--timeout` says, at most 30.
- Rex checks a call's arguments against the action's schema before Emacs sees
  it. A wrong type is a rex failure (exit 2), not one of the errors above.
- A request can name a session Emacs is not attached to: the health check,
  typing the connect line, a push. For the first one rexel asks for the
  events of every session (`session.attach_all`); it attaches to none.
- Every program of the server's account can call the actions, on every
  machine Emacs is connected to. The token is what protects them.

**Trap:** `rex -b BLOCK` finds only blocks of the caller's own session. To act
as another block's agent in a test, set `REX_BLOCK` to its ID instead of
passing `--block`; otherwise `emacs-link` calls Emacs "unreachable".

Typing into a block is two `block.event` calls, a paste and then an Enter key
event; the terminal's `input` method needs control API revision 35 and rexel
speaks 31. When the two are not both answered within 10 seconds, a message
says typing did not finish.

Verified live on 2026-12-17 on the laptop, with one block there and one on the
desktop: accept, `eval`, a paged `content` of 350 KB, a staged `edit` of
300 KB, a stale tick, the review gate, a push, opening a block from the list,
a closed terminal, and a redial after the connection was closed.

## Same machine

For an agent on the same machine as Emacs, with no link.

**Always `emacs-send -e '(expr)'`, never raw `emacsclient`.** It picks the
live Emacs whose registered `project_root` contains `$PWD`, and cleans stale
sockets. With no Emacs running it starts one. Flags: `--list`,
`--server NAME`, `--project DIR`, `--dry-run`. From Git Bash on Windows it works
the same, over TCP authentication files in place of sockets; see
[windows](windows.md).

### Instance registry

Each Emacs registers `{project_root, server_name, pid, socket, frame_title,
started}` in `~/.emacs-ai/instances/emacs-<PID>.json` on startup
(`cm-ai-registry.el`) and removes it on `kill-emacs`. `emacs-send` resolves
the live instance whose `project_root` is an ancestor of `$PWD` (most
specific root, then newest). With no project match: a single instance, then
`~/.emacs-last-used`, then rofi. `cm/ai-registry-resolve` is the canonical
resolver; `scripts/emacs-send` mirrors it in bash (needs `jq`).

### Packages

Every remote call returns a package:

    (:v 1 :type TYPE :payload PAYLOAD :meta (:buffer B :tick N :server S ...))

`TYPE` is `elisp` (plist), `text`, `markdown`, `json` (only with `:as 'json`),
`ref` (`:payload (:path ... :bytes N :of text)`, read the file) or `error`
(`:payload (:code SYM :message STR ...)`). Dispatch on `:type`, and keep
`:meta`'s `:tick` for writes.

Readers, each taking an optional TARGET (buffer name or file path):
`cm/ai-current-context`, `cm/ai-visible-buffers`, `cm/ai-get-content` (ref),
`cm/ai-paragraph-at-point`, `cm/ai-line-at-point`, `cm/ai-region-or-paragraph`,
`cm/ai-org-subtree-at-point` (`not-org-mode` error outside org),
`cm/ai-nearby-lines` (`(cm/ai-nearby-lines nil N)`). A nil TARGET skips
terminal buffers.

`:as` is a keyword and must follow the positional TARGET, so json for the
focused buffer needs an explicit `nil`: `(cm/ai-current-context nil :as
'json)`. A malformed call shape raises a raw arglist error outside the
error-package guarantee.

### Write path

    (cm/ai-apply-edit TARGET BASE-TICK '(:kind full :text "NEW WHOLE-BUFFER TEXT") REVIEW)

For a dirty buffer, or when Jim should review; a saved, clean file can be
edited on disk. Emacs replaces only the stretch that differs, so point and
undo are kept. Inside that stretch it compares the texts for at most
`cm/ai--replace-max-secs` (1) with `replace-region-contents`, then replaces the
stretch whole: without a limit, 580 KB of new text over three lines froze Emacs
for good (2026-12-17). A `BASE-TICK` mismatch
returns `(:code stale-buffer)`: re-read and retry. A missing or non-string
`:text` returns `(:code invalid-edit-spec)`. Edits of at most
`cm/ai-apply-auto-max-hunks` (1) hunk and `cm/ai-apply-auto-max-lines` (8)
lines apply at once (`(:status applied ...)`); a larger edit, a read-only
buffer or `REVIEW` = `force` returns `(:status pending :review-buffer NAME)`
and waits for Jim's `C-c C-c`. `REVIEW` is `force`, `skip` or `auto`
(default).

The agent link `edit` action uses the same write path and limits.
