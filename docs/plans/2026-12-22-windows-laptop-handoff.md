# Windows laptop: handoff

State of 2026-12-22, for a session that does not have the conversation. The
laptop (`nomad-windows`) runs this configuration; what is left waits for Jim or
for the Rex switch. Lasting facts are in the guides:
[windows](../agent-guide/windows.md),
[modes-and-tree-sitter](../agent-guide/modes-and-tree-sitter.md).

**Tested** means run on the laptop that day. **Read** means taken from the code
only. **Reported** means the session `desktop-surviving-windows` said so.

## Who installs what

Jim (2026-12-22): ask the session that coordinates the `surviving-windows` repo
(`D:\projects\surviving-windows`) before installing anything on a Windows
machine. Tools go into that repo's build (`data\devtools.psd1`,
`data\packages.psd1`), so that the desktop and a rebuilt laptop get them too.

Installed by hand, and not in that build yet: **Inter 4.1**, the 18 static
`extras/ttf/Inter-*.ttf` files, in `C:\Windows\Fonts` and registered under
`HKLM\...\Fonts` as `<full name> (TrueType)`. Not the variable font: its family
is "Inter Variable", and `init.el` asks for "Inter". Source:
`https://github.com/rsms/inter/releases/download/v4.1/Inter-4.1.zip`, SHA-256
`9883fdd4a49d4fb66bd8177ba6625ef9a64aa45899767dde3d36aa425756b11e`, the same as
in Homebrew's cask; kept in `C:\Users\jim\Downloads\Inter-4.1.zip`. Tested: a
new Emacs uses it, with bold and italic.

## Open: which tools Jim wants

**Jim has not picked yet.** None of these is on the laptop. The configuration
names no minimum version for any. Suggested first: basedpyright, dlv, a spell
checker and cmark-gfm.

Versions are what `mise ls-remote`, `winget show --exact` and the projects'
releases listed on 2026-12-22. None of the programs was run.

| Tool | For | mise | WinGet | Notes |
|---|---|---|---|---|
| basedpyright | Python | `pipx:basedpyright`, `npm:basedpyright` 1.40.2, newest | none | [python](../agent-guide/python.md) says `uv tool install basedpyright` |
| dlv | Go debugging | `go:github.com/go-delve/delve/cmd/dlv` 1.28.0 | not looked up | `go install`, so GoTools in `devtools.psd1` |
| rust-analyzer | Rust | `rust-analyzer` 2026-12-21, newest | `Rustlang.rust-analyzer`, the same | needs a Rust toolchain; there is none |
| clangd | C, C++ | `github:clangd/clangd` 23.1.0 | `LLVM.clangd` 23.1.0, `LLVM.LLVM` 23.1.7 | LLVM's newest is 23.1.8; clangd alone is far smaller |
| typescript-language-server | TypeScript, JavaScript | `npm:` 6.1.0, newest | none | Node 22.22.2 or later; also needs `typescript` (7.1.2; not checked together) |
| bash-language-server | Bash | `npm:` 5.8.1, newest | none | |
| yaml-language-server | YAML | `npm:` 2.0.0, newest | none | Node 22.13 or later |
| harper-ls | grammar | `harper-ls` 3.4.0, newest | `Automattic.harper-ls` 3.4.0 | |
| emacs-lsp-booster | faster servers | `github:blahgeek/emacs-lsp-booster` 0.2.1, newest | none | has a Windows zip |
| cmark-gfm | markdown preview | none | none | no Windows build, none in MSYS2 either: from source, untried |
| hunspell | spelling | none | `FSFhu.Hunspell` 1.7.0 | avoid WinGet's: files of March 2019, no dictionary; upstream is at 1.7.6 without a Windows build |
| aspell | spelling | none | none | upstream 0.60.8.3, no Windows build |

MSYS2 has current spell checkers, hunspell 1.7.6 and aspell 0.60.8.3, with the
English dictionaries as packages of their own (`hunspell-en`, `aspell-en`).
Emacs takes aspell first when both are there.

To check one: an Emacs started from Explorer finds it with `executable-find`
(mise's shims folder is on the user's PATH). For a server, `(eglot-managed-p)`
is t in a file of that language.

## Open: Rex without administrator rights

**Switched on `godlike-windows` and `nomad-windows` by 2026-12-23**, with Rex Server 1.1.0-preview.4.
Tested on `godlike-windows` that day, with `nomad-windows` reached from it: steps 1 to 6
and 9 below, and a new `.templ` file there. Not tested: 7 (restarting the server
would end the open sessions) and 8 (signing out). The guide's "Rex" and "Agent
links" are corrected.

Reported: Jim approved running the Rex server as the normal user, and the lab
VM proved it (Rex Server 1.1.0-preview.3). The switch on the laptop waits for
Jim's go-ahead. To see whether it has happened, look for the scheduled task
`\surviving-windows\RexServer` (new) or `RexServerElevated` (old).

Reported, for the guide's "Rex" and "Agent links" once it is live:

- The task runs `rex server start` at sign-in, with run level Limited. The
  server admits Jim's programs with and without administrator rights. Its
  terminals have none, also those opened through an elevated ssh login.
- `REX_AUTOSTART=0`: with no server up, a bare `rex` exits 4 and starts none.
- `rex --autostart=false __internal dial-stdio` over an elevated ssh login
  reaches the server.
- `sudo COMMAND` works in a Rex terminal, after a consent prompt on the
  machine's own screen. Input is closed. `emacs-link --install` needs it, for
  its symbolic links.
- A plain ssh login still has administrator rights.

Read, in `cm-windows.el`:

- Nothing needs the server to be elevated. `cm/windows--rex-commands` tries the
  command that last worked, then plain `rex`, then `ssh USER@localhost rex`.
- An Emacs left open across the switch keeps using ssh. Restart it.
- With no server up, Emacs goes on to ssh and waits up to 8 s. Every call
  passes `--autostart=false`, so Emacs never starts a server.
- The ssh route is the only place that assumes localhost. It can go when both
  Windows machines are switched. The `dial-stdio` process has to stay: Emacs
  cannot open a named pipe.

Test after the switch, in this order:

1. Ordinary PowerShell: `rex server status` answers. In a new Rex terminal,
   `whoami /groups` shows the Medium label.
2. Start Emacs with Super+E. `M-x rexel-attach` lists this machine, arch and
   ubuntu. `cm/windows--rex-command` is plain `rex`, and Emacs has no child
   `ssh ... jim@localhost`.
3. Attach a terminal: typing, resizing, a new session. Its label is Medium.
4. Agent link: `C-c a l`, `emacs-link accept`, `emacs-link help`, one read and
   one edit.
5. Without the fallback: bind `cm/windows--ssh` to a program that does not
   exist, set `cm/windows--rex-command` to nil and call
   `(cm/windows-rex-local-endpoint)`. It returns `"http://rex"`.
6. From the desktop's Emacs, attach to `ssh://jim@nomad-windows`. The terminal
   is Medium although the ssh login is elevated.
7. Restart the server with Emacs open: rexel reconnects by itself.
8. Sign out and in, and start Emacs before the server is up: it connects later.
9. From an agent's terminal, `git init` in a new folder; `git status` there from
   an ordinary terminal has no complaint about ownership.

Then run `./tests/run-tests.sh` and correct [windows](../agent-guide/windows.md),
"Rex" and "Agent links", and the comments in `cm-windows.el`.

## Startup time: good enough, and what is left

From 1.7 s to 1.0 s on the laptop; Jim (2026-12-22): "good enough for now". On
2026-12-24 a third change, for Windows only, took off another 0.15 s: the
configuration is read from `D:` and not through the link. The causes and the
changes are in [windows](../agent-guide/windows.md), "Startup time". Windows'
slower file handling made them worth doing, but the first two are in the shared
files, so Linux gets them too. Not measured there, nor run there yet: at the
first start on each Linux machine, look for warnings and open a `.templ` file.

Possible next steps; only the last was tried. The other costs were measured
before the changes, and some will be smaller now:

| Step | Cost at startup |
|---|---|
| Autoload `jai-ts-mode.el`, which loads the JavaScript mode and CC Mode | not measured as a whole; CC Mode's files took 8 to 15 ms each |
| Find out whether ghostel can do without tramp at startup | 40 ms for tramp.el, 9 to 13 ms for each of four more files |
| Avoid the query for PuTTY's sessions in the registry (`reg query`), likely tramp's | 20 ms |
| Set `inhibit-default-init`: Emacs looks for a `default.el` in every folder, unfiltered | 10 ms |
| Look for fewer programs that are not there (34 calls of `executable-find`, some gone with eww) | 2 ms each |
| Install Emacs itself on `D:`, through `surviving-windows` | 0.1 s, measured with a copy on 2026-12-24 |

## Not checked by a person yet

- The direction of a sideways swipe on the touchpad
  ([scrolling](../agent-guide/scrolling.md)). `mouse-wheel-flip-direction` is
  nil on Windows, and nobody has measured which event arrives.
- Win+Alt+arrow between panes. `keys.ahk` runs, the keys were not pressed.
