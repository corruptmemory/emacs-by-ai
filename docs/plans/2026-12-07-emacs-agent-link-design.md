# Emacs ↔ agent links over Rex: design

**Date:** 2026-12-07. **Status:** written after the brainstorm (`2026-12-07-emacs-agent-link-handoff.md` holds the conversation's record and the spike's raw findings). Jim asked for the design, the plan and the build in one go, so the calls marked *(my call)* were not put to him one by one. **Built and verified live 2026-12-07** in `emacs-259883`, on this machine and across to the laptop; the live run changed three facts below, collected under *Found in the live run*.

## Intent

Jim no longer uses herdr. His workspace is Emacs + Rex + ghostel: rexel streams Rex terminal blocks, Claude Code's among them, into ghostel buffers, on this machine and on the other one (through rexel's ssh forwards). The old Emacs↔agent bridge depended on herdr holding the agent: `cm-herdr.el` found the agent and pushed `[emacs-bridge] connect` into it, and the agent talked back over emacsclient, which only works on one machine.

The new bridge is a **link**: a point-to-point, two-way connection between one Emacs (the one Jim is sitting at when he asks for it) and one agent session, carried entirely by Rex.

- Emacs → agent: Jim pushes text (a region, a typed prompt, "answer this review") into the linked agent's terminal.
- Agent → Emacs: the agent calls actions that *this* Emacs declares on Rex: where Jim is, text around point, a whole buffer, project and directory context, edits through the review gate, and raw elisp as the escape hatch.

## Goals

1. Point-to-point: a link names one Emacs and one agent block. Jim often runs several Emacsen; an agent reaches exactly the one that linked it.
2. Many-to-many: one Emacs holds links to several agents, and one agent holds links to several Emacsen.
3. Across machines: an agent on the laptop linked to the desktop's Emacs works the same as a local one, with no ssh or paths from the other machine in its hands.
4. A handshake that registers the link on both sides, and a mode-line that shows the links and their health.
5. Agents discover what they can ask (Rex lists each client's actions with their argument schemas).
6. Disconnecting is mutual, and each side cleans up after the other disappears.

## Non-goals

- Offering agent blocks that rexel hasn't attached. Linking starts from an attached block (Jim's agents are open in Emacs anyway). Enumerating every server's blocks is a later addition.
- Links surviving an Emacs restart. Emacs instances are ephemeral; a new Emacs has a new PID, so a new label, and links again.
- Replacing `emacs-send` and the instance registry. They stay as the same-machine path that needs no link.
- Opening a GitHub fork of rexel or a PR to dakra. Both are outward-facing; they wait for Jim (see *Delivery of the rexel patch*).
- An MCP server. The agent side is a CLI, which any agent that can run commands (Claude Code, Codex) can use.

## Anti-goals (failure even if it "works")

- Typing anything into an agent's prompt other than the connect line and what Jim explicitly pushes. A goodbye or status note there would start an agent turn.
- A reply big enough to drop rexel's control connection: that detaches every terminal Jim has on that server (the spike: a 1 MiB reply did exactly that).
- Answering any call without a valid link token. Every Rex client on a server can call any other client's actions, Rex Rune on Jim's other devices included.
- Breaking Emacs on a machine whose rexel lacks the patch (the laptop, until it gets the fork). The link feature then says why it's unavailable; nothing else changes.
- Advice on rexel's private functions. Advice is what broke when rexel 0.7.0 arrived.
- Emacs freezing for seconds inside a call handler. Calls time out after 10 s on the caller's side, and the handler runs in the websocket filter.

## Constraints (measured in the spike, 2026-12-07)

- `rex -C <client> do <action> k=v --json` (or `--args @file`) calls a client action and waits for the reply: 10 s by default, `timeout_ms` up to 30 s through `client.perform`. A local round trip took 35 ms; one through the laptop's server, 0.2 s.
- The target client gets a `client_perform_requested` event with `call_id`, `action`, `args`, `origin`, `requester` (client ID, `info`, `principal{uid,gid,pid}`), and `session_id` / `block_id` when the caller passes `-b`. The server passes `session_id` and `block_id` through **unchecked**.
- The client answers with `client.reply {call_id, result | error{code,message}}`.
- Arguments are capped at 1024 KiB per request (the CLI refuses more cleanly).
- A 64 KiB reply is fine; a 1 MiB reply made the server drop Emacs's whole control connection. **Replies stay at most 128 KiB of JSON, checked in Emacs.**
- After a resume the label was gone but declared actions survived. The label goes in the hello; actions are declared after every welcome.
- Declared actions can't be cleared (`actions: []` and `null` are ignored). The bridge keeps them declared and answers "no link" when there is none.
- Labels are cosmetic and need not be unique; client IDs change on reconnect. The Emacs label is `emacs-<PID>@<system-name>`, unique in practice.
- `block.method` calls a block's own methods, but like most methods that take a `session_id` it works only on a connection attached to that session (see *Found in the live run*). The terminal's `input` method needs control API revision 35, and rexel speaks 24, so typing is a `block.event` paste followed by a `block.event` Enter key. `program_status` returns what the agent reports (working, blocked, done…), and `not_found` for a block that no longer exists.
- rexel redials a dropped connection with backoff (1 s doubling to 30 s) only while a session is attached to it; a connection with nothing attached is forgotten when it drops.

## Approaches considered

**A. Extend rexel's own connection (chosen by Jim).** rexel already holds one control connection per server, with ssh forwards, redial and keepalive. A small, generic rexel feature (a client label, declared client actions, a dispatcher for `client_perform_requested`, a reply-size guard) lets any Emacs package offer actions; this repo's code supplies the actions. Written as a rexel patch, offered to dakra, used from Jim's fork until it merges.

**B. A bridge-owned websocket client.** Independent of rexel's releases, but re-implements dialing several addresses, ssh forwards, redial with backoff and keepalive (400+ lines plus tests), and puts two Rex clients per Emacs on each server. Rejected: rexel's connection is already the thing whose health Jim wants on the mode-line.

**Ruled out:** Lua actions on the Rex server (server-side Lua can only ask the calling client to act, so it can't reach a particular Emacs); keeping emacsclient and forwarding its socket through Rex (rexel forwards only TCP, so Emacs would need a TCP server with a secret key travelling through the agent's prompt, and the discoverable action list would be lost).

## Decided by Jim

- Approach A, as above. No advice on rexel's private functions.
- The handshake registers the link on both sides.
- Mode-line: 0 links, no entry; 1 link, `agent:<name-slug>@<host>` (no `@<host>` for a local agent); 2 or more, `agents:<count>`.
- Health colours, indicative: green, every link known healthy; yellow, one or more may be unhealthy and retries with backoff are running; red, a link is in a bad state (retries ran out, or worse).
- A `consult-agents` picker for which agent an interaction goes to.
- A list-buffers-style view: local/remote, health, status; one key closes the link on the current line; several can be marked and closed; RET opens that agent's rexel terminal, or switches to it.
- Disconnecting is mutual; the agent side discovers defunct links and cleans up.
- Big answers end up as files under `/tmp` on the agent's machine. Project and directory context are offered as actions; raw eval stays as the escape hatch.
- Dropped: the writing-assistant commands `cm/ai-share` (`C-c a s`), `cm/ai-accept` (`C-c a a`), `cm/ai-diff` (`C-c a d`), and with them the `*ai-suggestions*` buffer (`C-c a S`, `cm/ai-show-suggestions`, `suggestions.json`). Jim never used them; I read his "drop this" as covering the suggestions buffer and he raised no objection.
- Everything else from my review of the existing actions (the handoff's tables).

## The design

### Pieces

| Piece | Where | Role |
|---|---|---|
| rexel patch | `straight/repos/rexel` (branch `client-actions`) | Client label, declared client actions, dispatch, reply guard |
| `cm-agent-link.el` | this repo | Links, tokens, handshake, health, mode-line, picker, list view, push |
| `cm-agent-actions.el` | this repo | The actions agents call, and paging |
| `scripts/emacs-link` | this repo, symlinked into `~/.local/bin` | The agent-side CLI |
| `emacs-link` skill | `~/.claude/skills/emacs-link/SKILL.md` | Tells any agent, in any project, what a connect line is |

`cm-ai-bridge.el` (the elisp packages and `cm/ai-apply-edit`'s review gate) and `cm-ai-registry.el` + `scripts/emacs-send` stay. `cm-herdr.el` and the writing-assistant code go.

### 1. The rexel patch (generic, upstream-shaped)

Nothing in it knows about agents or this repo.

- `rexel-client-label`: nil, a string, or a function returning one. When non-nil, the hello's `client` object carries it as `label`, so it survives every reconnect (Rex Rune does the same; the server shows it as `info.label`).
- `rexel-client-actions`: a list of action specs, each a plist `(:name :title :description :args :function)`. `:args` is a JSON Schema (as an alist, encodable by `json-serialize`). After every welcome, resumed or not, rexel declares the list with `client.keymap` (`kind "client"`). `rexel-client-actions-update` re-declares on every open connection, and sets the label there with `client.set_label` (connections opened before the label was set sent a hello without it), for code that changes either.
- On `client_perform_requested`, rexel finds the action by name and calls `:function` with two arguments: ARGS (the parsed arguments, an alist; arrays are vectors) and CALL (an alist with `conn`, `call_id`, `action`, `origin`, `session_id`, `block_id`, `requester`). The return value is the result. An unknown action answers `error {code "unknown_action"}`; a signal answers `error {code "failed", message}`; both are logged with `message`.
- Reply guard: `rexel-client-reply-max-bytes` (default 256 KiB). A result whose encoded JSON is larger is not sent; rexel answers `error {code "too_large"}` instead, because a reply around 1 MiB drops the connection and every attached session with it.
- Public helpers this repo needs instead of rexel internals: `rexel-request` (CONN METHOD PAYLOAD CALLBACK), `rexel-connections` (the open, welcomed connections), `rexel-connection-host` (CONN's host label, nil locally), and `rexel-block-location` (in a block buffer: its connection, session ID and block ID). Exact names are the builder's, in rexel's style.
- Tests in rexel's own `test/rexel-test.el` style (its Makefile runs them), a CHANGELOG entry and a README section.

#### Delivery of the rexel patch *(my call)*

Developed and committed on a local branch `client-actions` in `straight/repos/rexel`. This machine uses it straight away (straight builds from the local clone). Creating Jim's GitHub fork, pointing the `use-package rexel` recipe at it, and offering the PR to dakra are outward-facing, so they wait for Jim's yes at the end. Until then the laptop's rexel lacks the feature and `cm-agent-link` reports "rexel has no client actions; update rexel" from its commands, without errors at startup.

### 2. Links (cm-agent-link.el)

A link is a record in Emacs, kept in memory only:

| Field | Meaning |
|---|---|
| `id` | Short local ID for the UI |
| `token` | 128 random bits, hex; the agent's proof (from `/dev/urandom`, else `secure-hash` over `random t`, time and PID) |
| `conn` | The rexel connection to the agent's server |
| `host` | That server's label, nil for this machine |
| `session-id`, `block-id` | The agent's terminal |
| `name` | The slug: the Rex session's label, plus `:<tab>` when two links share it |
| `state` | `pending`, `ok`, `idle`, `retrying`, `broken` |
| `since`, `failures`, `next-check`, `reason` | Health bookkeeping |

Closed tokens are remembered (in a small set) so a late call learns "closed", not "unknown".

**Linking** (`cm/agent-link`, `C-c a l`): in an agent's rexel buffer it links that block; elsewhere it offers the attached rexel blocks, agents first (those whose ghostel program status names an app). An existing link to the same block is reused (its connect line is sent again). Emacs:

1. makes sure the rexel feature exists, sets `rexel-client-label` to `emacs-<PID>@<system-name>` and registers the actions (both done once, when this file loads, if rexel has the feature);
2. records the link as `pending` with a fresh token;
3. pastes the connect line into the agent's terminal with a `block.event` paste and then an Enter key event, so the buffer needn't be selected.

The connect line is itself a runnable command with a comment, so it works for Claude, Codex, or a human at a shell:

```
emacs-link accept --emacs 'emacs-259883@godlike-omarchy' --token '9f2c…'  # [emacs-link] This Emacs offers you a link: run this command, then `emacs-link help`.
```

**Accepting:** the agent runs it; `emacs-link` calls `emacs.link.accept` with the token and `-b $REX_BLOCK`; Emacs checks token and block, marks the link `ok`, and answers with its label, host, project root and action names. The agent's side saves the link (see §5). The mode-line turns from yellow to green.

**Every call** carries `token`; the dispatcher checks it before the action runs:

- unknown token → `{"error": {"code": "no_link"}}`; closed token → `link_closed`;
- `block_id` given and different from the link's block → `wrong_block`.

Application errors travel *inside* the result as `{"error": {"code", "message"}}`, so the agent side handles one shape; rexel's own error replies remain for bugs and unknown actions.

**Closing:**

- From Emacs (`cm/agent-unlink`, `C-c a k`, or `k`/`x` in the list): the link is dropped and its token remembered as closed. Nothing is typed into the agent. Its next call gets `link_closed`, and `emacs-link` deletes its record.
- From the agent: `emacs-link close` calls `emacs.link.close`; Emacs drops the link and says so in the echo area.
- Emacs exits: the agent's next call can't reach the label; see §5 for how the agent side prunes it.

### 3. Health

One timer runs while any link exists, every 20 s *(my call)*. `link.accept` also checks its link at once (added after the live test), so `cm/agent-push` knows the agent runs without waiting for the first tick. For each link that is due:

- its connection isn't open → count a failure and, unless the link is already `broken`, ask rexel to dial that host again (quietly: the dial's messages stay out of the echo area);
- else `block.method` / `program_status` on the agent's block, through `rexel-request-in-session`: it answers → `ok` or `idle` (failures reset); `not_found` (the block is gone) or `session_not_found` (the session is gone, as after its last tab closed) → `broken` with reason "terminal closed" at once; no answer or another error → count a failure.

Failures back off: next check after 2, 4, 8, 16, 32, 60 s; while failing the link is `retrying` (yellow); after 6 failures in a row it's `broken` (red, reason "unreachable"). A `pending` link stays yellow for up to 10 minutes *(my call)*, then turns red ("never accepted"). Red links stay listed until Jim closes them; a red link that answers again goes back to `ok`. A successful call from the agent also marks its link `ok`.

**Mode-line** (`global-mode-string`):

- no links: nothing;
- one: ` agent:emacs-again` or ` agent:emacs-again@laptop`;
- two or more: ` agents:3`;
- face from the worst state: green (`success`), yellow (`warning`) for `pending`/`retrying`, red (`error`) for `broken`;
- the tooltip lists every link with its host, state and reason; mouse-1 opens the list.

### 4. Commands and views

| Key | Command | Does |
|---|---|---|
| `C-c a l` | `cm/agent-link` | Link the agent (above) |
| `C-c a a` | `cm/consult-agents` | Pick the *current agent*: the default for interactions |
| `C-c a p`, `C-c C-r p` | `cm/agent-push` | Push the region, or text read from the minibuffer, to an agent |
| `C-c a k` | `cm/agent-unlink` | Close a link |
| `C-c a L` | `cm/agent-links` | The list view |

- **The picker** is a `completing-read` (Vertico shows it), with annotations for host, health and program state. With one link it doesn't ask. With several, the current agent is the default. *(My call: Jim asked for "something like a `consult-agents`"; a plain completion table with annotations needs no consult-specific code.)*
- **Push** keeps `cm/rexel-push`'s behaviour (its review-overview default: "Work through the open threads of the review …"), but sends a `block.event` paste and Enter to the picked link, so the agent's buffer needn't be open. With no links, it falls back to today's behaviour: pick an attached rexel block and paste there.
- **The list** (`*Agent Links*`, `tabulated-list-mode`): columns Agent, Host (`local` or the label), Health, State (the agent's program status, fetched with `block.method` / `program_status` when the list refreshes), Since. Keys: RET opens the agent's rexel buffer, or attaches the block in the selected window if none is open (Jim's preference: a terminal he asks for takes over the selected window); `k` closes the link at point; `m`/`u` mark and unmark; `x` closes the marked links; `g` refreshes; `c` makes the link at point the current agent. The list refreshes itself when health changes.

### 5. The agent side (scripts/emacs-link)

A bash script with `jq` and `base64`, like `emacs-send`, installed with `emacs-link --install` (a symlink in `~/.local/bin`). Flags over environment variables: `--block` defaults to `$REX_BLOCK`, `--emacs` names the Emacs label, `--state-dir` defaults to `${XDG_STATE_HOME:-~/.local/state}/emacs-link`.

| Subcommand | Does |
|---|---|
| `accept --emacs L --token T` | Calls `emacs.link.accept`, saves the link, prints what Emacs said and how to continue |
| `call [--emacs L] ACTION [k=v…] [--args @file]` | Calls `emacs.ACTION` with the token; handles paging and files (below); prints JSON |
| `list` | This block's links, each pinged: ok / unreachable / closed |
| `close [--emacs L]` | Calls `emacs.link.close` and deletes the record |
| `help [--emacs L]` | Usage, and the live action list from `rex -C L actions --json` |
| `--install` | Symlinks itself into `~/.local/bin` |

- **Records:** `<state-dir>/<block-id>/<emacs-label>.json` holding `emacs`, `token`, `block`, `accepted_at`, `unreachable_since`. Keyed by block, so links survive the agent's context compaction (`emacs-link list` rediscovers them), and several Emacsen per block work.
- **Which Emacs:** `--emacs` may be left out when the block has exactly one link.
- **The call:** always `rex -C <label> -b <block> do emacs.<action> --args @<tmpfile> --json`, on the agent's own server (no `-S`): Emacs is a client of every server it reaches, through rexel.
- **Pruning:** `link_closed` or `no_link` → delete the record and say so. "No such client" (Emacs unreachable) → set `unreachable_since` and say so; when a later call or `list` finds it still unreachable 5 minutes after that, delete the record *(my call: long enough to ride out rexel redialling)*.
- **Files:** a result's `files` object (name → text) is written under `/tmp/emacs-link-$UID/<emacs-label>/` (mode 700) and replaced by the paths. This is how `emacs.content` delivers a whole buffer: the agent reads a local file whatever machine Emacs is on.
- **Paging, Emacs → agent:** when a result's JSON exceeds 128 KiB, Emacs keeps it under an ID for 5 minutes and answers `{"paged": {"id", "pages", "bytes"}}`. The script fetches `emacs.page id=… index=i` for each page (base64 of up to 96 KiB of the UTF-8 JSON, so each reply stays near 128 KiB), decodes and concatenates them, and continues as if the result had come whole.
- **Paging, agent → Emacs:** for an argument file over 256 KiB (in practice a big `emacs.edit` text) the script stages the text first: `emacs.stage id=… index=i data=<base64>` per 96 KiB, then the action with `staged=<id>` in place of `text`.
- **Exit status:** 0 on success; 1 with the error's code and message on stderr for an `error` result; 2 for usage and Rex failures.

### 6. The actions (cm-agent-actions.el)

All under `emacs.`, all requiring `token`; arrays in results are vectors. `buffer` means a buffer name or a file path (its visiting buffer); left out, the selected window's buffer.

| Action | Arguments | Result |
|---|---|---|
| `link.accept` | — | `emacs`, `host`, `project_root`, `actions` |
| `link.close` | — | `closed` |
| `link.ping` | — | `ok`, `state` |
| `context` | `buffer?` | file, buffer, mode, line, column, org_path, modified, region, `tick` |
| `visible` | — | the visible windows' buffers: buffer, file, mode, modified, start/end/point lines |
| `text` | `buffer?`, `scope` (`line`, `paragraph`, `region-or-paragraph`, `org-subtree`, `nearby`), `lines?` | `text`, start/end lines, `tick` (inline; large text goes in `files`) |
| `content` | `buffer?` | buffer, file, `tick`, `files.content` |
| `project` | `buffer?` or `dir?` | root, name, branch, git status counts and up to 200 changed paths, the project's open buffers with modified flags, flymake error/warning counts, eglot server if any |
| `directory` | `dir` | up to 500 entries (name, type, size, mtime), flags for open and modified buffers |
| `edit` | `buffer`, `tick`, `text` or `staged`, `review` (`auto`, `force`, `skip`) | `status` `applied` or `pending` (Jim reviews with `C-c C-c`), or an error such as `stale_buffer` |
| `stage` | `id`, `index`, `data` | `staged` bytes so far |
| `page` | `id`, `index` | `data`, `index`, `pages` |
| `eval` | `expr` | `value` (`prin1-to-string`), or `error` with the signal |

- The readers reuse `cm-ai-bridge.el`'s buffer logic (resolution, paragraph and subtree bounds, the review gate of `cm/ai-apply-edit`) but never write `~/.emacs-ai/` files: a path on Emacs's machine is useless to a remote agent. Refactor shared bits out of the elisp-package functions where needed; the package functions keep working for `emacs-send`.
- Handlers must stay fast: git runs with a short timeout through `process-lines`-style calls bounded to the first N lines; directory listing and status lists are capped (the caps above). A capped list says it was truncated.
- `eval` reads one form and evaluates it with `lexical-binding`; its printed value is subject to paging like any result.

### 7. What is removed

- `cm-herdr.el`, `tests/cm-herdr-tests.el`, its `load` and `C-c a b` / `C-c a p` bindings in `init.el`, and its mode-line entry.
- `cm/ai-share`, `cm/ai-accept`, `cm/ai-diff`, the suggestions buffer (faces, mode, `cm/ai-show-suggestions`, `suggestions.json` handling) and their `C-c a` bindings; the section header comment's protocol summary is rewritten.
- `cm/rexel-push` and `cm/rexel-agent-buffer` become `cm/agent-push` (with the fallback above).
- In documents: CLAUDE.md's "Talking to the running Emacs" (the `[emacs-bridge]` bullet and the suggestions bullet go; an `emacs-link` bullet arrives), the Key Files list, architecture item 15, the AI-bridge row of the guides table; `docs/agent-guide/ai-bridge.md` is rewritten around links (keeping the `emacs-send` path); `code-review.md`'s `cm/rexel-push` mentions.

### 8. Testing

- rexel: ERT in its suite, with a fake connection (its tests already fake `rexel--send`).
- `cm-agent-link` / `cm-agent-actions`: ERT under `tests/`, with Rex access going through one small adapter (`cm/agent-link--request` and friends) that tests replace with `cl-letf`. Cover: token checks, the health state machine and its backoff, mode-line strings and faces, paging split and reassembly, staging, each action's result shape, unlink and closed tokens.
- `scripts/emacs-link`: `tests/emacs-link-test.sh` with a stub `rex` on `PATH` that records its arguments and replays canned replies; `tests/run-tests.sh` runs it after ERT.
- Live, in `emacs-259883` (the instance Jim set aside for experiments, which has this Claude session attached as `*rex:emacs-again:1*`): link this session, accept, call every action, close from both sides, check the mode-line and list, page a large buffer, and call through the laptop's server with `rex -S laptop -C <label> do …`. `emacs-249165` is never touched.

## Checked against Rex after writing (2026-12-07)

- **The hello takes a label.** `rex client ls --json` shows Rex Rune's hello label under `info.label`; the client list has no other label field.
- **A missing Emacs** (`rex -C <label> do …` with no such client): stderr `Error: client target "<label>" not found`, **exit 3**. The script maps exit 3 to "unreachable".
- **An action the Emacs never declared:** stderr `Error: rexel 0.7.0 does not offer "emacs.nosuch". …`, **exit 1**. The server checks the declared list before forwarding, so rexel's `unknown_action` reply is a backstop.
- How a `client.reply` *error* prints is still unchecked; the script treats any other non-zero exit as a Rex failure and passes stderr through.

## Found in the live run (2026-12-07)

- **Session-scoped methods need an attached connection.** On a session rexel hasn't attached, `program_status`, `describe_block` and `block.event` fail with `conflict` "stream is not attached to session". rexel's connection is attached while rexel shows the session; killing a block buffer doesn't detach, `rexel-detach` does. rexel gains `rexel-request-in-session`: when rexel doesn't hold the session it sends `session.attach` first and leaves the connection attached. Detaching afterwards raced: a paste's detach and the next Enter's attach went out back to back and the server ran them out of order. Attaching twice is harmless.
- **Typing is two events, not the `input` method.** `block.method` / `input` answers `revision_too_low` (needs API revision 35; rexel speaks 24). A `block.event` paste followed by a `block.event` key works. The Enter key must carry text CR and codepoint 13, as a keyboard reports it; with empty text bash took the event and submitted nothing.
- **`program_status` alone settles the health check.** It answers `not_found` for a missing block, so `describe_block` is gone. Its records are bare objects (`app`, `state`, `msg`, `title`, `id`, `owner`), with no `{id, record}` wrapper; this Claude's block reports `claude-code: working`, a plain shell reports none (`idle`).
- **Verified:** the label under `info.label` on both servers; the 13 actions with schemas; a typed connect line arriving in this Claude's prompt and accepted in 63 ms; every action, including `content` of a 400 KB multibyte buffer paged into a byte-identical file in 0.6 s, `edit` applied, pending and stale, and `eval` errors as `eval_error`; health, mode-line and list; closing from Emacs (`link_closed`, record dropped) and from the agent; and across machines, a laptop shell linked through the laptop's server whose `content` of `init.el` arrived byte-identical on the laptop.
- `emacs-link help` lists each action's arguments; the live run needed `directory`'s `dir` and nothing showed it.

## Settled after the builder check *(all my calls)*

1. **The default buffer is what Jim is looking at, not the terminal.** Claude now runs in a ghostel buffer inside Emacs, so when Jim types to it the selected window *is* the terminal. With no `buffer` argument, readers use the selected window's buffer unless it is a terminal (derived from `ghostel-mode`), else the most recently used window showing a non-terminal buffer on any frame on screen (visible, and not a child frame such as eldoc-box's popup). An active region in that buffer counts. The change goes into `cm/ai--resolve-buffer` itself, so `emacs-send` gets it too.
2. **A link belongs to the terminal block, and knows whether an agent runs there.**
   - The health check also asks the block's `program_status`. A block whose records name no agent app is `idle`: yellow, reason "no agent running", with no retries. It turns green when an agent reports again.
   - A restarted agent in the same block inherits the link through `emacs-link list`. That's intended: the terminal is the identity.
   - `cm/agent-push` asks `y-or-n-p` first unless the agent is known to run (an `ok` link with a reported program, or, with no links, a block whose buffer reports an agent program), because the paste would otherwise run as a shell command. It refuses text over 256 KiB of UTF-8.
   - Verify live that a plain shell block has no records and this Claude's block has `claude-code` records. Whether records clear when Claude exits can't be tested without ending this session; if they don't, `idle` simply never shows.
3. **Agent permissions are not part of the build.** Under Jim's auto mode, `emacs-link` runs like any other command. An allow rule such as `Bash(emacs-link *)` in `~/.claude/settings.json` would remove prompts, but it changes Jim's settings, so it's offered to him at the end. Agents in a sandbox that blocks the Rex socket or `~/.local/state` (Codex's defaults, possibly) are unsupported in this version.
4. **Sizes stay conservative and untested above 64 KiB.** Testing for the real limit would detach every terminal in Jim's Emacs each time it overshoots.
   - Results whose JSON exceeds 128 KiB are paged. Each page is base64 of at most 96 KiB of the JSON, so 128 KiB, plus a small wrapper.
   - rexel's guard defaults to 256 KiB.
   - The script stages an argument file over 256 KiB, in pieces of 96 KiB of raw text.

   The sections above use these numbers.
5. **The laptop half is verified with a scratch copy.** Installing on the laptop means pushing this repo and `~/.claude`, which waits for Jim. The live test copies `scripts/emacs-link` into a scratch directory on the laptop with `rex cp` and runs it there against the desktop Emacs, so goal 3 is exercised end to end without installing anything.
6. **The patch hot-reloads.** It adds no slots to `rexel--conn`: label and actions are global variables. The live test loads the patched `rexel.el` into `emacs-259883` and calls `rexel-client-actions-update`, which sets the label and declares the actions on the open connections. No reconnect, restart or new Emacs is needed. The hello change takes effect at the next reconnect, which the live test may force once with `rexel`'s own reconnect path, since a resumed connection keeps its sessions.

## Left to the builder

- Exact function names, file layout inside the two libraries, and the rexel helpers' names.
- The project action's exact fields beyond those listed, within the caps.
- Faces for the three health colours, if `success`/`warning`/`error` read badly in the theme.
