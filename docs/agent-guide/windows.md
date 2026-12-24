# Windows

The same checkout runs on Windows (since 2026-12-16, on `godlike-windows`:
Windows 11, the official Emacs 31.1 build; since 2026-12-22 on the laptop,
`nomad-windows`, too). `early-init.el` loads
`cm-windows.el` there and nowhere else, before the rest of the configuration.

Where to put a difference:

- What Windows needs *first*, or needs a lot of code for, goes into
  `cm-windows.el`.
- A package or setting that needs a program tests for the program
  (`:if (executable-find "mise")`), not for the system. The same test then
  serves a Linux machine without it.
- `(eq system-type 'windows-nt)` in `init.el` is for real differences of the
  system only.

## Setting up a machine

Emacs looks for its folder in two places. Started from the Start menu or a
hotkey, with no `HOME` set, `~` is `%APPDATA%`; started from Git Bash it is the
profile folder. Both need a link to the checkout. From an administrator's
PowerShell, or with Developer Mode on:

```powershell
New-Item -ItemType SymbolicLink -Path $env:APPDATA\.emacs.d -Target D:\projects\emacs-by-ai
New-Item -ItemType SymbolicLink -Path $HOME\.emacs.d -Target D:\projects\emacs-by-ai
```

Make symbolic links, not junctions: Emacs does not resolve a junction, so
every file would have two names, and startup would be slower ("Startup time").

Needed: Git for Windows, and Visual Studio or its Build Tools with C++ for the
tree-sitter grammars. Start Emacs **without** administrator rights the first
time; otherwise the packages' clones belong to Administrators, and git refuses
them afterwards. The first start clones about 95 repositories and looks frozen
for some minutes; on the laptop, one minute with no window and then five of
cloning.

An agent in a Rex terminal has no administrator rights since the Rex server
runs without them, so it cannot make these links, and `emacs-link-test.sh`
leaves out the four checks of `--install`. From a terminal that does have them,
start Emacs through Explorer, as `RunUser` in surviving-windows' `keys.ahk`
does: what Emacs creates would belong to Administrators otherwise.

On the laptop, `local-settings.el` sets `cm/mouse-profile` to `trackpad`
([scrolling](scrolling.md)), and `cm/font-height` and `cm/fixed-pitch-height` to
115 and 0.9 ([fonts](fonts-and-olivetti.md)).

## HOME

Emacs fixes its folder as the string `~/.emacs.d/` before `early-init.el`
runs, and expands it again to find `init.el`. `cm/windows-set-home` therefore
sets `HOME` to the profile folder only when `.emacs.d` there is the same folder;
otherwise it warns and leaves `HOME` alone. Without the change git, ssh and
`~/.local/bin` would be looked for in `%APPDATA%`.

## Programs and PATH

A GUI program's `PATH` finds WSL's `bash` and DOS's `find` and `sort`, and no
`diff`, `grep` or `gzip`. `cm/windows-set-path` puts Git for Windows' `usr\bin`
first, inside Emacs only. `System32\OpenSSH` stays ahead of it: `~/.ssh/config`
and the ssh agent are Windows'. `shell-file-name` is then Git's bash.

Git's programs write `/c/…` and Emacs writes `c:/…`. Emacs reads `/c/x` as
`c:/c/x`, so translate where a path crosses: `cygpath -m` in a script,
`cm/windows-unix-path` in Lisp.

## Startup time

0.74 s on the laptop since 2026-12-24 (`emacs-init-time`, started through
Explorer), against 1.7 s before 2026-12-22. The same hardware needs less on
Linux, because looking for a file costs more on Windows: a failed open takes 5
to 12 µs, and 0.8 µs in WSL on that machine. Some 60 % of Emacs's CPU time at
startup was in the kernel. It is not the antivirus, whose scanning is off there,
nor Emacs itself: with an empty configuration its window is up in 0.17 s.

What costs the most is `require` of a built-in library. `load-path` has the
packages' 95 folders first, Emacs tries five names in each, and that took 6.5 ms
per library. Three things keep it down:

- `early-init.el` sets `load-path-filter-function` (new in Emacs 31) until
  startup ends: 2 ms per library. It works for `require`; a plain
  `(load "NAME")` is not filtered.
- Packages load when they are used. `templ-ts-mode` loaded at startup and
  brought in eglot, css-mode, eww and Gnus, 49 files.
- `cm/windows-follow-config-link` makes `user-emacs-directory` the checkout's
  real folder on `D:`, the Dev Drive (ReFS), right after `HOME` is set. Through
  the `.emacs.d` link on `C:` a missing file costs 14 µs instead of 5, and the
  Dev Drive gains nothing. 0.89 s became 0.74 s (medians of seven starts each,
  alternating).

What else was measured on 2026-12-24, with copies of Emacs and of this
configuration on both drives, four or five starts each in random order:

- A configuration on `C:` alone is as slow as one on `D:` behind the link.
- Emacs itself on `D:` as well takes 0.1 s more off. Not done: it changes how
  Emacs is installed, and Emacs is then missing whenever the Dev Drive, a
  virtual disk that a task attaches at boot, is not there.
- Native compilation is not what makes Linux start faster. The official build
  has its own Lisp compiled, but no libgccjit, so packages stay bytecode here;
  Arch's build compiles them in the background. Without native code for the
  built-in libraries that startup loads, it was no slower (0.72 s against
  0.75 s). Jim decided against adding libgccjit (2026-12-24).
- Not measured: the first start after a boot, and Emacs on Linux.

To find the next one, put `:around` advice on `require` that logs its feature
and `load-file-name`, from an `early-init.el` in a folder of its own
(`--init-directory`) that sets `user-emacs-directory` back and loads the real
one. `profiler-start` collects no samples on Windows. Time real starts, with a
window: an `emacs --batch` that ran for about a second dropped to an eighth of
its speed, probably Windows saving power on a program without a window.

The JavaScript mode and CC Mode still load at startup, for `jai-ts-mode.el`;
tramp does for ghostel.

## Text

New files are UTF-8 with LF line ends (`prefer-coding-system`); Windows' default
would be Latin-1 with CR LF. Existing files keep what they have. `server-start`
runs with `locale-coding-system` bound to UTF-8, or replies to `emacsclient`
lose everything outside Windows-1252.

## Tree-sitter grammars

`treesit--build-grammar` passes gcc's arguments. Where there is no gcc,
`cm/windows-build-grammar` (around advice) builds with Visual C++, found through
`vswhere`. Three to five seconds per language, once.

## ghostel

Works natively: its module and ConPTY helpers are downloaded on first use.
There is no fish, so the shell is Git's bash, for which ghostel has directory
tracking and prompt marks; it has none for PowerShell. For a PowerShell
terminal, bind `ghostel-shell` to `"pwsh"`.

`TERMINFO` is set in `/c/…` form. ghostel sets `c:/…`, and Git's programs take
the colon for a separator: `less` and `clear` then say `unknown terminal type`.

Agent notifications use `w32-notification-notify`: one at a time, and Emacs is
not told of a click.

## Keys

Windows snaps the window with Win+Alt+arrow before a program sees it, and
`w32-register-hot-key` does not take Alt and Win together. So `keys.ahk`, the
AutoHotkey script of the `surviving-windows` repo, takes the chord while Emacs
is in front and sends Alt with F13 to F16, which `cm/windows-set-keys` reads as
`M-s-<left>`, `<right>`, `<up>` and `<down>`. The `windmove` bindings in
`init.el` stay shared. Without that script the chord snaps the window.

**Trap:** don't have AutoHotkey send a chord that contains the Windows key, and
test with Emacs started both before and after it. Emacs has a keyboard hook of
its own for that key, and Windows asks the newest hook first: in an Emacs
started after AutoHotkey, as in daily use, the Super is gone
(`w32-lwindow-modifier` does not help).

## Rex

Since 2026-12-23 the server runs without administrator rights on both Windows
systems, `godlike-windows` and `nomad-windows`:
surviving-windows' scheduled task `\surviving-windows\RexServer` (run level
Limited) starts it at sign-in. Before, `RexServerElevated` started it with them.

rexel reaches this machine's Rex server through a command:

- Rex listens on a named pipe, which Emacs cannot open. `rex __internal
  dial-stdio` joins its input and output to the server, so a process running it
  serves as rexel's connection, one per control or terminal connection.
- A server with administrator rights refused a program without them, as Emacs
  is. The command then ran through `ssh USER@localhost`, where sshd gives an
  administrator's login those rights. That way stays as a fallback; it can go
  once no machine runs an elevated server.

`cm/windows-rex-local-endpoint` (after-until advice on
`rexel--local-endpoint`) asks for the server's status, directly and then
through ssh, and remembers what worked: plain `rex` since the switch. An Emacs
left open across such a switch keeps the old way until it restarts. `cm/windows-rex-open` (before-until
advice on `rexel--open-network`) starts the process. `http://rex` stands for
this server between the two; nothing looks it up.

**Other machines' servers**, such as the laptop's, since 2026-12-17:

- `cm/windows-rex-json` (after-until advice on `rexel--rex-json`) asks for
  rexel's `rex hosts list` again the way that worked for this machine, for an
  elevated server, which refuses rexel's own `rex`.
- rexel forwards an `ssh://` server's Unix socket, which Emacs cannot open
  here, so it leaves those servers out. `cm/windows-rex-stand-ins`
  (filter-args advice on `rexel--endpoints`) gives rexel `http://HOST:N`
  instead, and `cm/windows-rex-open` runs `ssh DESTINATION rex __internal
  dial-stdio` for it. No port is opened on this machine: any local program
  could use one.
- When a server cannot be reached, *Messages* has the reason, on the line
  before rexel's.
- Once a shell there changes directory, its buffer's directory is remote.
  TRAMP's `ssh` and `scp` methods hang on Windows; `sshx` works, so
  `tramp-default-method` is that. Type `/sshx:HOST:`, never `/ssh:HOST:`.

Notes on both:

- Emacs on Windows can have 32 processes. Each server and each terminal shown
  takes one.
- The shells in the terminals have no administrator rights (Medium), also on
  `nomad-windows` reached through an elevated ssh login. `sudo COMMAND` works in
  them, after a consent prompt on the machine's own screen.
- ssh must log in without asking: a key without a passphrase, listed in
  `C:\ProgramData\ssh\administrators_authorized_keys`. The echo area says why
  when neither way works.
- Don't use rexel's own advice for Windows, a TCP address with
  `--allow-anonymous`: every local program would get a shell.
- **Trap:** the advised functions are rexel internals, and `dial-stdio` is
  Rex's. After an update of either, check that `M-x rexel-attach` still offers
  both machines and lists their sessions.
- Windows' `ssh.exe` can print "Permission denied" and never end, so
  `cm/windows--run` gives up after some seconds.

## Agent links

On since 2026-12-17: linking, every action, paged reads and staged edits work
with the local Rex server, and a terminal on the laptop can be linked too.
`cm/windows-agent-links` (`cm-windows.el`) set to nil turns them off.

**Setup, once per machine**, in a Git Bash that may make symbolic links (run
as administrator, through `sudo` in a Rex terminal, or with Windows' Developer
Mode on):

```sh
~/.emacs.d/scripts/emacs-link --install
```

It puts two links in `~/.local/bin`: `emacs-link` for Git Bash, and
`emacs-link.ps1`, which PowerShell runs for the same name. Without the second,
PowerShell "runs" the file that has no extension: nothing happens and no error
appears, so the link stays `pending`.

- `emacs-link.ps1` hands its arguments to Git Bash over stdin, in base64
  (`--argv-stdin`). Git Bash parses the command line of a Windows program by
  its own rules: one `'` swallowed every argument after it, and a word that
  starts with `@` can be read as a file of arguments.
- A plain `bash` in PowerShell is WSL's, which knows neither this Rex server
  nor `emacs-link`. The wrapper finds Git Bash through `git --exec-path`.
- In PowerShell quote `--args '@FILE'`; a bare `@` starts a splat there.
- Windows' Emacs cannot read `/dev/urandom`. Tokens there are a hash of eight
  `(random t)` values, each seeded from Windows' own random source.
- Tested after the switch (2026-12-23): linking, `help`, a read and an edit.

## mise

`global-mise-mode` is off, and to be filled in here, while `cm/windows-mise`
(`cm-windows.el`) is nil. Without it Emacs still finds what a project's
`mise.toml` pins, through mise's shims folder on the user's PATH; it does not
see the file's `[env]` variables. `mise lsp` in `mise.toml` files does not
depend on the setting.

To try it:

1. Check the clone: `git -C straight/repos/mise.el remote -v` must name our
   fork and the branch must be `emacs-again`. One cloned before 2026-12-17 is
   upstream's; delete `straight/repos/mise.el` and `straight/build/mise`, and
   the next start clones the fork.
2. Put `(setq cm/windows-mise t)` in `local-settings.el` and start Emacs.

Then check:

- The time opening a file takes. Each one starts four `mise` processes, 34 ms
  together on the laptop, and Windows starts processes more slowly.
- mise's global config: the package turns mise's `experimental` setting on
  there when it is off.
- That `[env]` variables arrive. Pinned tools will not come before the same
  tools on the machine's PATH: mise puts them where its shims folder is, which
  is on the user's PATH, after the machine's ([mise](mise.md), "Limits").

Fixes go on the fork ([mise](mise.md)). When it works, set the variable to t in
`cm-windows.el` and correct this section.

## emacs-send

Works from Git Bash. On Windows a server is an authentication file in
`~/.emacs.d/server` (ignored by git: it holds a key), and the script differs in
three ways:

- `pid_live` asks `tasklist`. Bash's `kill -0` knows no Windows process ids and
  calls every Emacs dead, after which the script would delete their server files.
- `jq -b`, since Windows' jq ends lines with CR LF.
- An expression with characters outside ASCII goes through a file: Windows'
  `emacsclient` turns them into `?`.

With several instances and no match by project, name one with `--server`; there
is no rofi. `./tests/run-tests.sh` needs `emacs` on the `PATH`:

```sh
PATH="$PATH:/c/Program Files/Emacs/emacs-31.1/bin" ./tests/run-tests.sh
```

**Trap:** where `SHELL` is Git's `bin\bash.exe`, as in Claude Code's Bash tool,
put `SHELL=/usr/bin/bash` in front as well. That program only starts
`usr\bin\bash.exe` and loses a level of backslashes on the way, so two dumb-jump
tests fail. Emacs itself uses the one in `usr\bin`.

## What does not work

| What | Why |
|---|---|
| PDFs inside Emacs | pdf-tools' server needs MSYS2 to build; the package is off |
| `M-#` | No dictd |
| Native compilation | The official build has no libgccjit |

Off until the program is there: spell checking (aspell, hunspell or enchant),
`eglot-booster` (emacs-lsp-booster), the markdown preview (cmark-gfm),
and each language server. Fonts fall back from Inter to Segoe UI and from
JoyPixels to Segoe UI Emoji (`cm/first-font`).
