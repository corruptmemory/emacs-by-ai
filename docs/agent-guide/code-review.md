# Code review: diff-review and rexel

Added 2026-11-28. Jim reads an agent's changes as files in a codebase, not as
a diff. **diff-review** opens each changed file itself, in its own major mode
with eglot running, and draws the diff on top. Its comment threads live in a
JSON file that the agent answers. **rexel** puts the agent's Rex terminal in
an Emacs buffer beside the review, and `cm/agent-push` types a prompt into it.
Both packages were three weeks old when added, so expect upstream changes.

## The agent's side: answering a review

When Jim's prompt names a review file, or says "work through the review",
this is the protocol. diff-review's README defines the format, and it was
checked against a throwaway repo on 2026-11-28.

**Where reviews live.** Under the common git directory, never in the working
tree, so git never commits them:

```sh
d=$(git rev-parse --git-common-dir)/review
ls "$d" "$d/worktree"
```

- `worktree/<folder>.json`: Jim's `C-c r`, the worktree against
  `origin/<default branch>`. This covers unpushed commits, uncommitted
  changes and untracked files alike. The JSON has no `head`.
  - Each linked worktree has its own file.
  - Untracked files appear as added, but git's index is untouched: they stay
    `??` in `git status`.
- `<branch>.json`: a branch review (`M-x diff-review-branch`); `head` is the branch.
- `<old>..<new>.json`: commits picked in magit (`d v`); `head` is a commit.

**Read the open threads.** A thread is a comment with a `path`. A comment
without a `path` is about the review as a whole.

```sh
f=$d/worktree/emacs.json
jq '.comments[] | select(.resolved != true)' "$f"
```

`lines` is `[first, last]`, inclusive. The numbers count lines in the version
of the file that `blob` names, which may be older than the file on disk.
`git cat-file -p <blob>` shows what Jim was looking at, and
`git diff <blob> $(git hash-object <path>)` shows how it has moved since.

**Answer each thread.**
1. Fix the code, or work out why not.
2. Re-read the file just before writing it. Emacs writes the same file when
   Jim comments, so a copy you read earlier may be stale.
3. Append a reply, and set `resolved` only when the thread is settled. If you
   disagree, or have a question for Jim, reply without resolving.

```sh
jq --arg id k3f9a1 --arg at "$(date -Iseconds)" \
   --arg body "Capped at 5 retries in retry.go:41." \
   '(.comments[] | select(.id == $id)) |= (.replies += [{author: "claude", at: $at, body: $body}] | .resolved = true)' \
   "$f" > "$f.new" && mv "$f.new" "$f"
```

Always write to `$f.new` and then `mv`. Emacs rereads the file whenever it
changes on disk, and a half-written file would break the open review. When
you're done, tell Jim; `g` in the review's overview rescans it. Files whose
content changed lose their viewed mark, and a thread whose lines your change
touched shows as outdated.

**Never:**
- delete a thread, or edit Jim's messages;
- touch `viewed`, `base`, `head`, `root` or `format`;
- set `verdict` on your own work. The verdict is the reviewer's: `changes`
  hands the turn to the author, `approved` to the merge.

Unknown keys survive Emacs's writes, so a reply may carry extras such as
`"severity"` when they help.

**Starting a thread** (when Jim asks you to review something). Append an
object with a fresh short `id`. Its `blob` is `git hash-object -w <path>` for
a worktree review, or `git rev-parse <head>:<path>` for a branch or commit
review:

```sh
jq --arg blob "$(git hash-object -w src/a.go)" --arg at "$(date -Iseconds)" \
   '.comments += [{id: "a1b2c3", path: "src/a.go", lines: [12, 15], blob: $blob,
                   author: "claude", at: $at, body: "Retries forever.", replies: []}]' \
   "$f" > "$f.new" && mv "$f.new" "$f"
```

**Repos that must stay untouched**, such as the Owlet clones under
`~/owletcare`: don't open a review there. It writes under `.git/review/`, and a
branch or commit review also adds a git worktree under
`.git/review/worktrees/`.

## Jim's side: diff-review

- **`C-c r`** (`cm/diff-review-worktree`) opens or creates the review of the
  current repo's worktree. The base is passed in explicitly as `origin/HEAD`'s
  target, such as `origin/master`.
  - **Trap:** diff-review's own default, `diff-review-default-branch`, strips
    the `origin/` and compares against the *local* branch. In a repo committed
    to directly, that hides every commit not yet pushed.
  - Each review file records the base it was created with, so changing this
    later doesn't move existing reviews.
- **`C-u C-c r` picks the base.**
  - **Choices:** branches, remote branches, tags and the last 30 commits, with
    the current base as the default. Any revision git understands can also
    be typed, such as `HEAD~3`.
  - **Where it applies:** in a review's overview or sidebar it changes that
    review's base, branch and commit reviews included, and the review
    rescans. Anywhere else, it starts a new worktree review at that base, or
    re-bases the existing one.
  - **What survives:** viewed marks on files whose content is unchanged, the
    threads, and JSON keys diff-review doesn't know (null and false stay
    themselves).
  - **Two traps:**
    - A review's buffers live under `.git`, where git finds no working tree,
      so the command takes the root from the review itself.
    - Inside a reviewed file, `C-c r` is diff-review's prefix, so the picker
      isn't reachable there. Use it from the overview.
  - The base can also be edited by hand: `C-c C-c` in the overview shows the
    JSON. Verified in batch, 2026-11-28.
- **`C-u C-u C-c r` picks the worktree, then the base.**
  - **Choices:** the repo's worktrees, listed as `path  [branch]`. diff-review's
    own throwaways under `.git/review/worktrees/`, bare entries and prunable
    ones are left out.
  - **The result:** that worktree's own review,
    `review/worktree/<folder>.json`. Its files on disk are compared with the
    picked base, uncommitted and untracked changes included.
  - **From inside a review,** it opens the other worktree's review and leaves
    the current review's base alone.
  - `M-x diff-review-branch` is different: it shows a branch's commits only.
  - Two worktrees with the same folder name, in different parent
    directories, would share one review file.
- **Untracked files are in worktree reviews.**
  - **The problem:** `git diff` leaves untracked files out, so a file an agent
    just created would be missing from the review. diff-review runs
    `git diff` against the working tree in two places: `diff-review--scan`
    (the file list) and `diff-review--parse-hunks` (the added-lines tint when
    a file opens).
  - **The fix:** `cm/diff-review--with-untracked` is `:around` advice on both.
    It marks the untracked files that `.gitignore` doesn't exclude as
    intent-to-add (`git add -N`), calls diff-review's function, then clears
    the marks with `git reset`.
  - **Why the marks don't stay:** `git stash`, magit's included, refuses to
    run while any intent-to-add entry exists ("Entry 'x' not uptodate.
    Cannot merge."). A plain commit of other files would be unaffected.
  - **If something fails:**
    - If marking fails, for example because another git process holds
      `index.lock`, the review opens without untracked files and says so.
    - If clearing fails, a warning says which repo still has marks; then run
      `git reset` there.
  - **Opting out:** set `cm/diff-review-show-untracked` to nil.
  - **After a diff-review update,** check that both advised functions still
    exist and are still the only `git diff` against the working tree:
    `grep -n '"diff"\|diff-review--range)' diff-review.el`.
  - Verified in batch on 2026-11-28:
    - an untracked file showed as `A` and opened with its hunk;
    - an ignored file stayed out;
    - `git status` was unchanged after the scan and after opening the file;
    - `git stash` worked;
    - a second worktree's review showed its untracked `feat.py`.
- **Other ways to start a review:**
  - `d v` in magit's diff menu reviews the selected commits.
  - `M-x diff-review-branch` reviews a branch.
  - magit-status lists each worktree's branch with its review state (from
    `diff-review-magit-mode`, turned on once magit loads).
- **Overview and sidebar keys:**
  - `RET` opens a file, `n` / `p` move between files, `u` jumps to the next
    unviewed one, `v` toggles viewed.
  - `g` rescans, `t` toggles the sidebar.
  - `A` approves, `C` requests changes, `q` ends the review.
- **In a reviewed file**, the prefix is `C-c r` (upstream's is `C-c _`):
  - `n` / `p` move between hunks, across files; `v` marks the file viewed and
    opens the next.
  - `z` folds the unchanged lines, `d` toggles the inline removed lines.
  - `c` comments on the region or line; `r` replies, `x` resolves, `N` / `P`
    move between threads.
  - `M-g n` / `M-g p` also walk hunks with no prefix.
  - Inside a review file, `C-c r` is this prefix and shadows the global
    "start a review" binding.
- **Removing worktrees:** diff-review removes only the throwaway worktrees it
  added under `.git/review/worktrees/`, each locked with the Emacs pid that
  owns it. One with changes in it is kept and named. (This was read in the
  source before install, 2026-11-28.)

## Jim's side: rexel

Rex runs shells on its server. rexel streams each terminal block into a
ghostel buffer, feeding Rex's libghostty stream straight into ghostel's
engine. One session can therefore be open in Rex Rune and Emacs at the same
time. rexel finds this machine's server through `rex server status`, and
other machines' servers through `rex hosts` (see **Other machines** below). On
Windows this machine's server takes another way: see [windows](windows.md#rex).

- **Keys:**
  - `C-x p t` opens this project's session, labelled with the project's name.
    If the server has no such session, it creates one with a shell at the
    project root.
  - `C-x p T` opens another tab in that session.
  - Upstream suggests `r` / `R` for these, but `C-x p r` is
    `project-query-replace-regexp`.
  - `M-x rexel` opens the project's session in a project, and the session
    labelled `emacs` elsewhere. `M-x rexel-attach` picks any session.
- **`C-c C-r`** is the prefix in block buffers and globally. Org, Python and
  Magit buffers bind `C-c C-r` themselves and keep it.
  - `r`: `consult-rexel`, blocks grouped by session, with previews.
  - `t`: a tab's layout.
  - `p`: `cm/agent-push` (also `C-c a p`), which sends to the picked linked agent.
  - `y`: `yank-media`, which pastes the clipboard's image into the block:
    - Emacs reads the clipboard itself, and ghostel saves the image as
      `/tmp/ghostel-clipboard-*.png`. rexel types that path, after uploading
      the file when the block is on another machine. Claude Code turns a
      pasted image path into `[Image #N]`.
    - Claude Code's own `Ctrl+V` finds nothing in a Rex block, because
      shells under the Rex server have no `WAYLAND_DISPLAY`.
    - Dropping a file on the block works too, and `u` uploads a file by name.
  - `3` / `2`: split right or below. `c`: new tab.
  - `d`: detach (the shells keep running). `x`: close the block, which ends
    its program.
- **Where a block opens:** attaching to a session (`M-x rexel-attach`,
  `C-c C-r r` on a session not yet shown) or making one
  (`M-x rexel-new-session`) shows its block in the selected window, in place
  of what was there, as `C-x p t` does. A block already on screen is
  selected where it is. New tabs (`C-c C-r c`, `C-x p T`) and splits keep
  rexel's own placement.
  - How: `cm/rexel--show-block-here`, `:filter-args` advice on
    `rexel--pop-to-block`, gives a call without a display action
    `cm/rexel--here-action`. Every such caller shows an existing block:
    attach, a new session, a tab picked from the attach list,
    `rexel-undo-close`. New tabs and splits go through
    `rexel--show-new-blocks` instead.
  - **Trap:** the advice is on a rexel internal. After a rexel update, check
    that `rexel--pop-to-block` still exists and that attach still opens in
    place.
- **Desktop notifications:** when a program in a terminal you are not looking
  at needs you, a desktop notification says where and what, such as
  `emacs-again, tab 1: Claude Code finished`, with the program's message as
  its body. Clicking it shows that terminal in Emacs and marks Emacs's
  workspace as needing attention. It doesn't switch workspaces: Jim prefers
  to go there himself (2026-11-30).
  - ghostel decides when: a program status entering a state of
    `ghostel-status-notify-states` (`blocked`, `done`, `error`) in a terminal
    other than the one being looked at. Rex reports status for the agents it
    recognizes, Claude Code and Codex among them. ghostel's default handler
    still shows the echo-area message and the mode-line indicator.
  - `cm/ghostel-desktop-notify`, on `ghostel-notification-functions`, sends
    the notification over D-Bus (`notifications-notify`). The summary names
    the Rex session, its server when not this machine, and the tab
    (`rexel--block-name`), then the app (`cm/ghostel-notify-app-names`) and
    the state in words. A terminal's newer notification replaces its older
    one. Programs' own OSC 9 / 777 notifications go the same way.
  - The click runs `cm/ghostel-notify-show`: `pop-to-buffer` on a window
    already showing the terminal, else the selected window, then
    `select-frame-set-input-focus`. On Wayland that can't take focus; it
    asks to be activated, and Hyprland (with `misc:focus_on_activate` off)
    marks the window urgent instead, which the bar shows on its workspace.
    A version that also ran `hyprctl dispatch focuswindow address:…`, to
    switch there, worked (tested from workspace 5), but was taken out at
    Jim's request.
  - Both machines' notification servers support actions: quickshell on the
    desktop, mako on the laptop (checked 2026-11-30 with
    `GetCapabilities`). If the `alert` package is ever installed,
    `ghostel-default-notify` sends its own desktop notification too, so
    there would be two.
- **Killing a block buffer only lets go of the block**
  (`rexel-kill-buffer-action` is `keep`). Upstream's `close` would end the
  program, and the `C-x p p` session flip kills every buffer of the project
  it leaves, an agent's terminal included.
- **Size:** whichever client took a block last sets its size, and Emacs takes
  it when you select its window. An agent's TUI therefore reflows when you
  switch between Rex Rune and Emacs. The mode line shows
  `[Sized by another client WxH]` while Emacs doesn't own the block.
- **Colors:** while Emacs owns a block, rexel sends the Emacs theme's colors
  to the server, so that block's programs see them.
- **`cm/agent-push`** pastes the text as a bracketed paste, so multi-line text
  stays one prompt, then sends `RET`. In a review's overview, its default
  text asks the agent to work through that review's open threads, with this
  guide's absolute path. That lets an agent in any repo find the protocol.
  With linked agents it asks which one receives the text; with none, it
  pastes into a picked Rex block. It asks first unless the agent is known to
  run: a link that is `ok` with a reported program, or a picked block whose
  buffer reports an agent program. See [ai-bridge](ai-bridge.md) for agent
  links.
- **Other machines:** rexel also offers the hosts `rex hosts` knows: on the
  desktop that is `laptop`, on the laptop `desktop`.
  - `M-x rexel-attach` and `M-x rexel-new-session` ask `Rex host:` once more
    than one is known. `C-x p t` and `M-x rexel` stay on this machine.
  - `C-c C-r r` lists the sessions of every server rexel is connected to,
    another machine's as `home@laptop`.
  - Rex knows the other machine only by `ssh://` addresses, such as
    `ssh://nomad-artix/run/user/1000/rex/server.sock` and its Tailscale twin.
    rexel dials them itself (`rexel-ssh.el`, rexel 0.7.0 and later): an
    `ssh -N -L` forward to a socket in a directory of this Emacs's own, which
    the dial waits for without blocking. A host whose address names no socket
    is found by running `rex` on it over ssh. rexel's README, section "ssh",
    has the details.
  - ssh never prompts, so the host key must be in `known_hosts` and the key
    must work without a passphrase prompt.
  - `rexel-autostart-server` defaults to `t`: a missing server is started.
    That covers this machine's server and an ssh host whose address names no
    socket. The addresses here name sockets, so the other machine's server
    is never started from Emacs.
  - **Connecting at startup:** `cm/rexel-connect-hosts` connects to every
    known server once Emacs has been idle for 2 seconds after starting, as
    Rex Rune does.
    - It attaches nothing and never waits.
    - A server that can't be reached is named in a message, by rexel
      (`rexel: cannot reach laptop: …`).
    - A connection with no session attached is not redialled when it drops:
      rexel forgets it and stops its ssh forward. Run
      `M-x cm/rexel-connect-hosts` to connect again.
    - To turn it off on a machine, set `cm/rexel-connect-at-startup` to `nil`
      in `local-settings.el`.
  - Until 2026-11-30, `init.el` carried its own ssh forwards and a fix for the
    nested `rex hosts list --json`, as advice on four rexel internals. Both
    gaps were reported upstream
    ([dakra/rexel#9](https://github.com/dakra/rexel/pull/9),
    [#10](https://github.com/dakra/rexel/issues/10)), fixed in rexel 0.7.0,
    and the advice was removed. **Trap:** a checkout of this config from
    before then breaks rexel 0.7.0. Its advice unwraps each host from
    `host`, where 0.7.0 looks for it, so every other machine disappears.
    Pull the config together with rexel.
- **Shell integration (optional, not set up):** prompt navigation
  (`C-c M-n` / `C-c M-p`) in block buffers needs ghostel's fish script
  sourced under Rex, because the Rex server starts those shells, not ghostel.
  The line for `~/.config/fish/config.fish`:
  `test "$TERM_PROGRAM" = rex; and source ~/.config/emacs/straight/repos/ghostel/etc/shell/ghostel.fish`.
  Directory tracking works without it, from the process reports Rex sends.

## Install and versions

All three come from straight, with recipes in `init.el`:
- `diff-review`: `xiaoxinghu/diff-review`. It needs `magit-section`, which
  magit brings.
- `rexel`: `dakra/rexel`, `:files ("lisp/*.el")`.
- `consult-rexel`: the same clone (`:local-repo "rexel"`), `:files
  ("extensions/consult-rexel/*.el")`.

rexel needs:
- ghostel 0.69.0, which has its own native module: straight rebuilds ghostel at
  the next start, and the module is downloaded then, without a question.
  Update both clones together.
- websocket 1.15 or later. The installed clone, `straight/repos/emacs-websocket`,
  says `;; Version: 1.16`. Its `websocket-version` variable still says
  "1.12"; ignore it.
- Rex 1.0.0 or later: rexel 0.8.0 speaks control API revision 31. On
  2026-12-17 the server was `1.0.2-snapshot.3391` on the laptop (revision 48)
  and `1.0.2-snapshot.3243` on the desktop (revision 44).

New in rexel 0.8.0 and left at its defaults: `rex open URL` or `rex open FILE`
in a block opens it in Emacs, which asks first (`rexel-open-urls`).

To update rexel and ghostel, fast-forward both clones under `straight/repos`
and start Emacs; straight rebuilds what changed. Then check the **Trap** under
"Where a block opens", and on Windows those in [windows](windows.md).

`rexel-block-buffers` is not autoloaded, so code that calls it before rexel
loads must `(require 'rexel)` first.

Verified in batch on 2026-11-28:
- `cm/diff-review-worktree` on a throwaway repo listed both an unpushed commit
  and an uncommitted edit against `origin/master`.
- A thread added and answered with the `jq` above came back as
  "1 comment, 0 open".
- rexel listed the same four sessions as `rex ls`.
- A push into a throwaway session (`rexel-test`, killed afterwards)
  ran `echo rexel-push-(math 6 \* 7)`, which printed `rexel-push-42`.

Verified live on 2026-11-30 on the desktop (rexel 0.7.0), after the old
advice was removed from the running Emacs:
- `(rexel--hosts)` gave this machine plus `laptop`, with both of its
  `ssh://` addresses. With the advice still in place it gave only this
  machine.
- `cm/rexel-connect-hosts` connected to the laptop through one ssh process,
  over `ssh://nomad-artix/…`, and rexel said `rexel: connected to laptop`.
- `session.list` over that connection gave `home`, as `rex -S laptop ls` did.

Verified live by Jim on 2026-11-28:
- `C-c C-r y` pasted a screenshot into Claude Code twice: in a block on this
  machine, where rexel typed the `/tmp` path, and in the desktop's `beacon`
  session, where the file was uploaded first. Both arrived as `[Image #N]`.
