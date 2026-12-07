# Emacs ↔ agent link over Rex: brainstorm handoff

**Date:** 2026-12-07. **State:** brainstorming (the `superpowers:brainstorming` skill). Jim chose approach A, and the spike is done and removed. **Next:** write the full design, run the builder check, get Jim's approval, then `superpowers:writing-plans`. See *Next steps* at the end.

## Intent (Jim's words, condensed)

Jim no longer uses herdr. Emacs + Rex + ghostel (rexel) is his main workspace.

1. Strip out the communication layer that relied on herdr holding the agent session.
2. Use Rex as the bridge to the agent session, adapting code and ideas from rexel.
3. Point-to-point, two-way communication between an agent (assume Claude Code) and the Emacs that started the connection. Jim often runs several Emacsen.
4. Many-to-many: one Emacs can link to several agents, and one agent to several Emacsen.
5. It works across machines through Rex. The agent gets an `emacs-send`-like command that reaches the Emacs that asked.

## Decided by Jim

- **Approach A.** Extend rexel's own connection to each Rex server with three things:
  - a client label in rexel's hello;
  - declared actions, sent through `client.keymap`;
  - a handler that answers `client_perform_requested` events with `client.reply`.

  The change is written as a rexel patch, offered to dakra upstream, with straight pointing at Jim's fork until it merges. No advice on rexel's private functions: advice on them is what broke when rexel 0.7.0 arrived.
- **Experiments only in `emacs-259883`.** That is the instance showing `*rex:emacs-again:1*`, with local rexel client `…39fee5`. `emacs-249165` is doing unrelated work.
- **The handshake registers the link on both sides.**
- **Mode-line:**
  - 0 links: no entry.
  - 1 link: `agent:<name-slug>@<host>`, without `@<host>` for a local agent.
  - 2 or more: `agents:<count>`.
- **Health colours** (indicative, not literal):
  - green: all links known healthy;
  - yellow: a link may be unhealthy and async retries with backoff are running;
  - red: retries ran out, or a link is in a bad state.
- **`consult-agents`** picks which agent an interaction goes to.
- **A list-buffers-style view of the links.** It shows local or remote, health, and status, and has:
  - one key that closes the link on the current line;
  - marks for closing several at once;
  - RET to open that agent's rexel terminal, or switch to it if one is already open.
- **Disconnecting** is mutual. The Claude side must find defunct links by itself and clean them up.
- **Big answers end up as files under `/tmp` on the agent's machine.**
- **Affordances beyond raw eval:** "project context" and "directory context", which let a remote agent ask further directed questions. Raw eval stays as the escape hatch.
- **Dropped:** the writing-assistant set, `cm/ai-share` (`C-c a s`), `cm/ai-accept` (`C-c a a`) and `cm/ai-diff` (`C-c a d`). Jim never used it because the mechanism is too clunky.
  - I read his answer as dropping the suggestions buffer (`C-c a S`, `cm/ai-show-suggestions`) too, and said so. He hasn't confirmed either way.
- **The rest:** Jim agreed with my other proposals in the review of the existing actions (the next section).

## My proposals, which Jim accepted or didn't object to

- **Starting a link.** Emacs starts it with a connect command. In an agent's rexel buffer the command links to that agent. Anywhere else it offers the Claude and Codex terminals that Rex knows about.
  - To check: whether Rex reports program status for terminals rexel hasn't attached.
- **The connect line.** Emacs pastes a self-describing connect line into Claude's prompt, the way `cm/rexel-push` pastes text. The line carries:
  - the Emacs label `emacs-<PID>@<host>`;
  - a per-link token;
  - the exact command Claude should run.
- **Accepting.** Claude runs `emacs-link accept …`, which:
  - saves the link to disk on the agent's machine, keyed by `REX_BLOCK`, so it survives context compaction (`emacs-link list` rediscovers it);
  - calls Emacs back to confirm.

  The link stays yellow until the confirmation arrives.
- **Answering calls.** Emacs answers only callers holding a live token, and every call checks the link.
- **Health from Emacs's side:**
  - green: the connection is up, the link is confirmed, and Claude is still running in its terminal;
  - yellow: waiting for confirmation, or retries are running;
  - red: retries ran out, or the agent's terminal closed. A red link stays listed until Jim dismisses it.
- **Closing from Emacs** revokes the token at once. Nothing is pasted into Claude's prompt, because that would start a turn. Claude finds out at its next call, and `emacs-link` prunes the link.
- **Closing from Claude:** `emacs-link close` calls Emacs, which drops the link.
- **List view:**
  - columns: agent, host, health, and agent state (working, needs input, done), which Rex already reports for agents;
  - keys: RET opens the terminal, `k` closes the link on the current line, `m` marks and `x` closes the marked ones.
- **Answers are JSON over Rex,** not the elisp envelope. The 2026-08-28 design named that switch as what multi-agent support needed, so Codex works too.
- **A global skill** (in claude-stuff, synced to both machines) teaches the agent side. The connect line alone is enough to get started.
- **What stays:** `emacs-send` and the instance registry, for same-machine use without a link.

### The review of the existing actions

**Emacs → agent:**

| Today | Rides on | Becomes |
|---|---|---|
| `cm/ai-bind-agent` (`C-c a b`) | herdr | The new connect command |
| `cm/ai-agent-push` (`C-c a p`) | herdr | Folded into `cm/rexel-push` |
| `cm/rexel-push` (`C-c C-r p`; its default from a review overview asks the agent to answer the review) | Rex | Kept, targeting a linked agent via `consult-agents`, which settles its TODO. It sends through Rex, so the agent's buffer needn't be open |
| `cm/ai-agent-read` | herdr | Dropped: RET in the list opens the live terminal |
| `cm/ai-agent-status` | herdr | Dropped: the list and mode-line show it |
| `cm/ai-unbind-agent` | herdr | The disconnect command |
| Mode-line `agent:<kind>@<project>` | herdr | The new indicator |
| `cm/ai-agent-wait` (planned, never built) | herdr | Already done by the desktop notifications |
| `C-c C-r y` (`yank-media`) | Rex | Unchanged |

**Agent → Emacs.** Each row becomes an action.

| Today | Becomes |
|---|---|
| `cm/ai-current-context`, `cm/ai-visible-buffers` | Actions |
| `cm/ai-line-at-point`, `-paragraph-at-point`, `-region-or-paragraph`, `-org-subtree-at-point`, `-nearby-lines` | One action with a `scope` argument |
| `cm/ai-get-content` | An action, paged (see the spike) |
| `cm/ai-apply-edit` with the review gate | An action; a big edit is sent in pages |
| `cm/ai-show-suggestions` | Dropped with the writing-assistant set, unless Jim says otherwise |
| (new) project context, directory context | Actions |
| raw eval | An action, the escape hatch |

## Spike findings (2026-12-07, in `emacs-259883`, since removed)

- **A client can declare actions.** Rex keeps them per client, and `rex -C <label> actions --json` lists them with their argument schemas.
- **The call works.** `rex -C emacs-259883@godlike-omarchy do emacs.ping text=… --json` returned the reply in 35 ms.
- **Across machines.** `rex -S laptop -C <label> do …` reached the desktop Emacs through the laptop's server in 0.2 s, including this shell's ssh hop. rexel's ssh connection makes Emacs a client of the laptop's server, so a laptop agent just calls its own server.
- **What a `client_perform_requested` event carries:**
  - always `call_id`, `action`, `args` and `origin`;
  - `requester`, which holds `client_id` (the ephemeral CLI client), `info` (kind `cli`, name `rex`, version) and `principal` (uid, gid, pid);
  - `session_id` and `block_id` when the caller passes `-b "$REX_BLOCK"`. The server passes these through *unchecked*, so the token stays in the design.
- **No answer:** after 10 s the call fails with "did not answer within 10s; the action may still run". `client.perform` takes `timeout_ms` up to 30000; whether the CLI exposes it is unchecked.
- **Arguments are capped at 1024 KiB** per request, refused cleanly by the CLI.
- **A 1 MiB reply made the server drop Emacs's whole control connection,** attached sessions included. rexel resumed within seconds. 64 KiB was fine. **Emacs must keep every reply well under 1 MiB, checked on its own side.**
- **After that resume the label was gone but the declared actions survived.** The label must go in the hello's `client` field so it survives reconnects. Re-declare the actions after any welcome that isn't a resume.
- **Declared actions can't be cleared:** the server ignores `actions: []` and `null`. The design should keep declaring the full list and answer `refused` when the bridge is off.
- **rexel's terminal upload types the file's path into the terminal,** which here is Claude's prompt (`com.superlogical.terminal.upload_begin` has no option to skip that). `rex cp`'s mechanism is a hidden `com.superlogical.fs` block plus a tar stream, which is heavy to rebuild in elisp.
  - **Changed proposal, which Jim hasn't reacted to yet:** Emacs copies no files. Big answers come back in pages under the limit, and `emacs-link` on the agent's machine assembles them into a file under `/tmp` there and prints the path. A big edit goes the other way in pages.

## Leftovers

- `emacs.ping` and `emacs.never` are still declared on `emacs-259883`'s two rexel clients: `…39fee5` on the local server and `…36ba1c` on the laptop's. Nothing answers them, so a call times out after 10 s. They vanish when that Emacs exits.
- Unrelated pending work: `~/.claude/docs/mcp-permissions.md` and `mcp-permissions-log.md` have pass 32 edited in, uncommitted. Jim hasn't asked for a commit.

## Where things are

- **rexel** (`straight/repos/rexel/lisp/`):
  - `rexel--send-hello`, around line 699 of `rexel.el`;
  - `rexel--on-control-message`, around 768, where an `"event"` goes to `rexel--on-event`;
  - `rexel--on-event`, around 915, which ignores types it doesn't know;
  - `rexel--request`, at 577;
  - `rexel--conns` and `rexel--conn-endpoint` / `-host` / `-client-id`;
  - `rexel-transfer.el`, for uploads.
- **Rex API:** `client.keymap`, `client.perform`, `client.reply`, `client.set_label`, `target.resolve`. Read them with `rex api describe <method>`.
- **Code to remove or port:**
  - `cm-herdr.el` and `tests/cm-herdr-tests.el`;
  - the `cm/ai-map` bindings in `init.el` (around line 2949);
  - `cm/rexel-push` (around line 1238);
  - the reads and `cm/ai-apply-edit` in `cm-ai-bridge.el`;
  - the writing-assistant commands and the suggestions buffer in `init.el` (around lines 2876–3220).
- **Documents:** `docs/agent-guide/ai-bridge.md` and the 2026-08-28 bridge design.
- **Memory:** `herdr-agent-orchestration.md` is superseded.

## Next steps

1. Hear Jim's reaction to the paging change, if he has one.
2. Write the full design in `docs/plans/2026-12-07-emacs-agent-link-design.md`. This repo keeps designs in `docs/plans/`. It covers:
   - intent and the why;
   - goals, non-goals and anti-goals;
   - constraints, including the spike's limits;
   - the approaches: A chosen, B (a bridge-owned connection) considered, and the two ruled out (Lua actions on the server; emacsclient with a forwarded socket);
   - the parts Jim decided;
   - what's left to the builder.
3. Run the builder check: a fresh subagent with `builder-check-prompt.md` from the brainstorming skill's directory. Sort its questions into answered, minor (settled as my call and marked in the doc) and Jim's. Bring Jim's in one message, most important first.
4. Once Jim approves the design, invoke `superpowers:writing-plans` and no other skill.
