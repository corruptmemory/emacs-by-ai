# Windows

The same checkout runs on Windows (since 2026-12-16, on `godlike-windows`:
Windows 11, the official Emacs 31.1 build). `early-init.el` loads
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

Make symbolic links, not junctions: Emacs does not resolve a junction, and
every file would have two names.

Needed: Git for Windows, and Visual Studio or its Build Tools with C++ for the
tree-sitter grammars. Start Emacs **without** administrator rights the first
time; otherwise the packages' clones belong to Administrators, and git refuses
them afterwards. The first start clones about 95 repositories and looks frozen
for some minutes.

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

## What does not work

| What | Why |
|---|---|
| rexel and `C-x p t` to a Rex server on the same machine | The server listens on a named pipe, which Emacs cannot open. rexel can use a TCP address, but `--allow-anonymous` lets every local program in, and with an elevated server that is an administrator's shell. Not enabled |
| Agent links (`C-c a l`) | They need a rexel connection, and the patches for rexel 0.7.0 |
| `M-s-<arrow>` | Windows snaps the window with Win+Alt+arrow. `w32-register-hot-key` does not take Alt and Win together |
| PDFs inside Emacs | pdf-tools' server needs MSYS2 to build; the package is off |
| `M-#` | No dictd |
| Native compilation | The official build has no libgccjit |

Off until the program is there: spell checking (aspell, hunspell or enchant),
`eglot-booster` (emacs-lsp-booster), `mise`, the markdown preview (cmark-gfm),
and each language server. Fonts fall back from Inter to Segoe UI and from
JoyPixels to Segoe UI Emoji (`cm/first-font`).
