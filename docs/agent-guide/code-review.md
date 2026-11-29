# Code review: diff-review and rexel

Added 2026-11-28. Jim reads an agent's changes as files in a codebase, not as
a diff. **diff-review** opens each changed file itself, in its own major mode
with eglot running, and draws the diff on top. Its comment threads live in a
JSON file that the agent answers. **rexel** puts the agent's Rex terminal in
an Emacs buffer beside the review, and `cm/rexel-push` types a prompt into it.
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
other machines' servers through `rex hosts` (see **Other machines** below).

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
  - `p`: `cm/rexel-push`.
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
- **`cm/rexel-push`** pastes the text as a bracketed paste, so multi-line text
  stays one prompt, then sends `RET`. In a review's overview, its default
  text asks the agent to work through that review's open threads, with this
  guide's absolute path. That lets an agent in any repo find the protocol.
  `cm/rexel-agent-buffer` decides which block receives the text: today it
  asks when more than one is attached.
- **Other machines:** rexel also offers the hosts `rex hosts` knows, such as
  `desktop`.
  - `M-x rexel-attach` and `M-x rexel-new-session` ask `Rex host:` once more
    than one is known. `C-x p t` and `M-x rexel` stay on this machine.
  - `C-c C-r r` lists the sessions of every server rexel is connected to, the
    desktop's as `home@desktop`.
  - **Connecting at startup:** `cm/rexel-connect-hosts` connects to every
    known server once Emacs has been idle for 2 seconds after starting, as
    Rex Rune does.
    - It attaches nothing and never waits. A server reached over ssh is
      connected once one of its tunnels is up. All of its addresses are
      tried at once, and the first one up wins.
    - A server that can't be reached is named in a message:
      `rexel: cannot reach desktop over ssh: …`.
    - A connection with no session attached is not redialled when it drops.
      Run `M-x cm/rexel-connect-hosts` to connect again.
    - To turn it off on a machine, set `cm/rexel-connect-at-startup` to `nil`
      in `local-settings.el`.
  - Rex knows the desktop only by `ssh://jim@godlike-omarchy/run/user/1000/rex/server.sock`
    and its Tailscale twin. rexel missed it for two reasons, both fixed in
    `init.el`:
    - `cm/rexel--ssh-hosts-json`: this Rex nests each host's label and
      endpoints under `host` in `rex hosts list --json`, and rexel read them
      from the top level, so it found no host at all.
    - The `cm/rexel--ssh-*` functions: rexel dials only sockets and http(s).
      Each `ssh://[USER@]HOST[:PORT]/SOCKET` address now stands for a local
      socket, `$XDG_RUNTIME_DIR/rexel-ssh/<emacs pid>-<hash>.sock`. An
      `ssh -N -L local:remote` forward serves it, with Rex's own ssh options.
      An address without `/SOCKET` is still left out; Rex itself runs `rex` on
      the host to find that one.
    - The pid in the socket path matters. Without it, two Emacs instances
      share one path, and one Emacs starting or ending a tunnel deletes the
      other's socket file while that Emacs's ssh keeps running. Its
      connections keep working until something has to redial, which then
      fails. A batch test did exactly this to the running Emacs on
      2026-11-28.
    - Once rexel dials one of a host's tunnels, the tunnels to the host's
      other addresses are stopped, so each host keeps one ssh connection.
  - Connecting from a command waits up to 20 seconds for the forward,
    showing `rexel: ssh to jim@godlike-omarchy...`. The forwards are tried in
    order, and the error quotes ssh's last line.
  - Reconnecting never waits, because rexel redials from timers. A forward
    that is down is restarted in the background, and rexel's backoff
    (1, 2, 4 … 30 s) dials again.
  - ssh runs with `BatchMode=yes` and never prompts, so the host key must be
    in `known_hosts` and the key must work without a passphrase prompt.
  - A forward runs until ssh exits (a dead link is noticed within 45 s) or
    Emacs exits. Its output is in the hidden buffer ` *rexel-ssh <emacs pid>-<hash>*`.
  - **Trap:** this advises four rexel internals: `rexel--rex-json`,
    `rexel--normalize-endpoint`, `rexel--connect` and `rexel--ws-open`. After
    a rexel update, check that `(rexel--hosts)` still lists `desktop` with
    a `rexel-ssh/` socket.
  - Both gaps are reported upstream:
    - [dakra/rexel#9](https://github.com/dakra/rexel/pull/9) is a pull
      request with the fix for the nested host list, from the fork
      `corruptmemory/rexel`. Once it is merged and straight pulls it,
      `cm/rexel--ssh-hosts-json` does nothing and can go.
    - [dakra/rexel#10](https://github.com/dakra/rexel/issues/10) asks for
      `ssh://` support and offers a pull request. If dakra wants one, the
      `cm/rexel--ssh-*` advice is the starting point.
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
- ghostel 0.66.0, installed here.
- websocket 1.15 or later. The installed clone, `straight/repos/emacs-websocket`,
  says `;; Version: 1.16`. Its `websocket-version` variable still says
  "1.12"; ignore it.
- Rex 0.1.0-preview.20 or later. The CLI here is `0.1.0-snapshot.2714` and the
  server `0.1.0-snapshot.2696` (API revision 27).

`rexel-block-buffers` is not autoloaded, so code that calls it before rexel
loads must `(require 'rexel)` first, as `cm/rexel-agent-buffer` does.

Verified in batch on 2026-11-28:
- `cm/diff-review-worktree` on a throwaway repo listed both an unpushed commit
  and an uncommitted edit against `origin/master`.
- A thread added and answered with the `jq` above came back as
  "1 comment, 0 open".
- rexel listed the same four sessions as `rex ls`.
- `cm/rexel-push` into a throwaway session (`rexel-test`, killed afterwards)
  ran `echo rexel-push-(math 6 \* 7)`, which printed `rexel-push-42`.

Verified in batch on 2026-11-28, ssh hosts (listing sessions only; nothing
attached on the desktop):
- `(rexel--hosts)` gave this machine plus `desktop`, with one `rexel-ssh/`
  socket for each of its two addresses.
- `desktop` connected over ssh and listed `home` and `beacon`, as
  `rex -S desktop ls` did.
- A test host on this machine's own server, over `ssh://jim@localhost/…`,
  was used to attach a throwaway session (killed afterwards). Its ssh process
  was then killed, and rexel reconnected by itself in about a second.
- A host that doesn't resolve failed at once, quoting ssh's "Could not resolve
  hostname".
- rexel's dial of a forward that is down returned in under 0.01 s and started
  ssh for the next try.
- `cm/rexel-connect-hosts` returned in 0.04 s and started ssh to both of the
  desktop's addresses plus an extra host that can't be reached.
  - This machine and the desktop both connected, and only the
    `godlike-omarchy` tunnel kept running.
  - The extra host was named in a message.
  - A second call added nothing.

Verified live by Jim on 2026-11-28:
- After a restart, the startup connect reached both this machine and the
  desktop, through one ssh process.
- `C-c C-r y` pasted a screenshot into Claude Code twice: in a block on this
  machine, where rexel typed the `/tmp` path, and in the desktop's `beacon`
  session, where the file was uploaded first. Both arrived as `[Image #N]`.
