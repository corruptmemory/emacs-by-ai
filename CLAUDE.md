# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Personal Emacs configuration. Requires Emacs 31+ (the AI bridge write path uses
31-only semantics — see [ai-bridge](docs/agent-guide/ai-bridge.md)). No build system. Most `.el` files are loaded directly by Emacs; the sibling libraries and `jai-ts-mode.el` have ERT suites under `tests/` (run `./tests/run-tests.sh`). Test changes with:

```sh
emacs --init-directory=~/.config/emacs/
```

## Key Files

- `early-init.el` — GC tuning (100 MB threshold plus an idle `garbage-collect-maybe`, so GC pauses don't land mid-scroll — see [scrolling](docs/agent-guide/scrolling.md)), the `load-path` filter during startup (see [windows](docs/agent-guide/windows.md), "Startup time"), UI suppression, native-comp settings, fringe/cursor config
- `cm-windows.el` — What Windows needs, loaded by `early-init.el` there only: `HOME`, the checkout's real folder in place of the `.emacs.d` link, `PATH` with Git for Windows' Unix tools, UTF-8 files, grammars built with Visual C++, notifications, Win+Alt+arrow, the way to the Rex servers, this machine's and others' (see [windows](docs/agent-guide/windows.md))
- `init.el` — Package management (straight.el + use-package), all packages, keybindings, language configs
- `cm-agent-link.el`, `cm-agent-actions.el`, `cm-agent-link-ui.el` — Agent links: the link records and health, the actions an agent can call, the commands and views (see [ai-bridge](docs/agent-guide/ai-bridge.md))
- `scripts/emacs-link` — The agent-side CLI for links (self-installs via `--install`); `emacs-link.ps1` beside it runs it in Git Bash for PowerShell
- `jai-ts-mode.el` — Jai major mode (`js-indent-line` indentation, regex font-lock, nested-comment/here-string syntax, defun navigation; tree-sitter intentionally not used — see [jai](docs/agent-guide/jai.md))
- `themes/` — Custom color themes (Dracula Pro Blade/Pro, Naysayer)
- `vendor/` — Upstream assets vendored as plain text, refreshed on demand (currently: `github-markdown.css` for the markdown preview)
- `local-settings.el` — Machine-specific overrides (git-ignored); sets `cm/mouse-profile`, `cm/font-height` etc.
- `scripts/emacs-send` — Shell script for sending files/commands to a running Emacs instance (self-installs via `--install`)

## Architecture of init.el

The file is organized in this order:

1. **Startup/bootstrap** — timing display, straight.el bootstrap, use-package integration
2. **Core settings** — custom file, local overrides, backups, auto-revert, delete-selection, electric-indent, electric-pair (auto-close + brace expansion on RET), tabs, performance (bidi off, skip fontification on input, 4MB process buffer), kill ring (clipboard preservation, dedup), editing niceties (auto-chmod scripts, no ffap pings, string re-builder syntax, auto-select help windows, repeat mark popping), recentf, saveplace (with recenter after restore), per-instance server (PID-named, stale socket cleanup)
3. **PATH** — adds ~/.cargo/bin, ~/.local/bin, ~/go/bin to exec-path, unless they are there already; then the `mise` package (`global-mise-mode`) layers per-directory, buffer-local tool environments on top (Ruby/etc. via mise; from our fork, off on Windows until `cm/windows-mise` is on — see [mise](docs/agent-guide/mise.md))
4. **Theme and fonts** — loads modus-vivendi-tinted with fringe-contrast advice; `fontaine` presets (TX-02 mono + Inter variable + JoyPixels emoji, with Windows' fonts as fallbacks through `cm/first-font`); `mixed-pitch-mode` auto-enabled in prose modes with `C-c T p` toggle; shared heading-scale machinery for org + markdown; `valign` aligns markdown and org tables on screen only, so table source can stay unpadded; olivetti centered-prose column (`C-c T o`, per-buffer only — see [fonts-and-olivetti](docs/agent-guide/fonts-and-olivetti.md))
5. **Scrolling** — wheel/trackpad profiles driven by `cm/mouse-profile` (the laptop sets `trackpad` in `local-settings.el`); `wheel` (the desktop's mouse) scrolls by whole lines with `pixel-scroll-precision-mode` off; `trackpad` turns it on, without momentum or interpolated PgUp/PgDn, and flips horizontal scroll in the X11 build only, which natural scrolling needs there (pgtk sends the opposite event) — see [scrolling](docs/agent-guide/scrolling.md)
6. **Keybindings and editing** — winner-mode (layout undo/redo, reversible `C-x 1`), proportional window resizing, windmove, quick toggles (`C-c T` prefix), chunk word motion (`cm/` prefix), line movement, sexp navigation
7. **Minibuffer completion** — Vertico (+ directory, repeat, multiform extensions), Orderless, Marginalia, savehist, prescient
8. **Consult** — region-seeded and thing-at-point search wrappers (`cm/` prefix), embark integration
9. **In-buffer completion** — built-in `completion-preview-mode` (ghost text only on a unique match; TAB accepts it, M-i takes a word) + the Emacs 31 `*Completions*` buffer (TAB opens it when several candidates match; M-i/M-n/M-p inside; help header hidden), on trial since 2026-09-10; tempel, cape. Corfu (+ history, popupinfo) and kind-icon are commented out in place for a one-step revert
10. **Editing packages** — multiple-cursors (with symbol-aware mark/skip bindings), expand-region, string-inflection, smartparens, flyspell (text-like modes only: text, org, markdown; off without a spell checker), dictionary (offline lookup against a local dictd, `M-#` — see [prose-tools](docs/agent-guide/prose-tools.md))
11. **Git** — Magit, diff-hl (with flydiff for unsaved-change indicators), diff-review (`C-c r` reviews the worktree against origin in the real files, with comment threads an agent answers — see [code-review](docs/agent-guide/code-review.md))
12. **Popup/buffer management** — Popper with project-based grouping, helpful; `ghostel` (libghostty-vt-backed terminal, replaces vterm) declared separately, with `rexel` attaching Rex multiplexer sessions as ghostel buffers (`C-x p t`, `C-c C-r` prefix, `cm/agent-push`, `C-c C-r y` pastes a clipboard image; attaching opens a block in the selected window; desktop notifications when an agent needs you, a click showing its terminal (`cm/ghostel-desktop-notify`); `ssh://` hosts such as the other machine through rexel's own ssh forwards, or `cm-windows.el` on Windows, all known servers connected at startup by `cm/rexel-connect-hosts`)
13. **Dev tooling** — built-in tree-sitter automation (`treesit-enabled-modes`; treesit-auto retired on Emacs 31), yasnippet, eglot (20+ language hooks, autoreconnect, harper-ls for writing modes), eglot-booster, consult-eglot, eldoc-box, flymake, dape (DAP)
14. **Language configs** — Go (format-on-save, gotest, dape/Delve wrappers with auto-breakpoint), SQL (xref helpers, completion), docker, pdf-tools, compile-mode tweaks (ANSI color + Jai `line,column` error navigation — see [jai](docs/agent-guide/jai.md)), then all other languages
15. **Agent links** — a coding agent in a Rex terminal block links to this Emacs (`C-c a l`) and calls its actions (context, text, content, project, directory, edit, eval) through `emacs-link`; links report their health in the mode line and `*Agent Links*` (`C-c a L`), `C-c a a` picks the current agent, the default of later pickers, and `C-c a p` pushes text to one. Needs rexel 0.8.0; on Windows `cm/windows-agent-links` can turn them off. `emacs-send` and the `cm/ai-*` readers stay for an agent on the same machine
16. **Multi-root project search** — `cm-project-roots.el` (loaded after the consult-eglot block): opt-in `C-c w` commands spanning dirs listed in a `.project-roots` file; LSP-first jump/refs, rg-based search/find-file; see [project-tooling](docs/agent-guide/project-tooling.md)
17. **Project TAGS auto-loading** — `cm-project-tags.el` (loaded after the multi-root block): on `find-file`, if the project root holds a `TAGS` file, load it buffer-locally and install the `cm/tags-cascade` xref backend (LSP where Eglot manages the buffer → etags → dumb-jump, each only on the previous tier's miss). See [project-tooling](docs/agent-guide/project-tooling.md).
18. **Per-project session persistence** — `cm-project-sessions.el` (loaded after
    the project-TAGS block): `C-x p p` saves the current project's easysession
    session, tears the workspace down, and restores (or creates) the target's —
    files, window/split layout, per-file point (via `saveplace`), and unsaved
    scratch buffers. Two scratch tiers (per-project + global stash). See [project-tooling](docs/agent-guide/project-tooling.md).

## Naming Conventions

- `cm/` prefix — all custom functions and variables (`cm` = corruptmemory)

## Themes

All themes in `themes/` follow the standard Emacs pattern: `deftheme` → color definitions → `custom-theme-set-faces` → `provide-theme`. Dracula themes use `let`-bound alists with GUI/256/TTY color entries and support `defcustom` options for heading sizes and mode-line styles. When adding faces, follow the existing `(,face ((,class (:foreground ,color ...))))` pattern within the `let` block.

## Talking to the running Emacs

These are the AI bridge's core rules. The full protocol is in [docs/agent-guide/ai-bridge.md](docs/agent-guide/ai-bridge.md): agent links, the instance registry, packages and the write path. Read it before using the write path.

- **Always `emacs-send -e '(expr)'`, never raw `emacsclient`.** It picks the live Emacs whose registered `project_root` contains `$PWD` (the registry is `~/.emacs-ai/instances/`), and cleans stale sockets. **With no Emacs running, it starts one**: `-e` runs `emacs --eval EXPR`, a window opens, and nothing comes back. Check `emacs-send --list` first when you only want to read. Flags: `--list`, `--server NAME`, `--project DIR`, `--dry-run`.
- **Every remote read returns a package**, `(:v 1 :type TYPE :payload P :meta (:buffer B :tick N …))`. Dispatch on `:type`. For `ref`, read the file at `:path`; for `error`, report `:code` and `:message`. Keep `:meta`'s `:tick` for writes. The readers (`cm/ai-current-context`, `cm/ai-get-content`, `cm/ai-paragraph-at-point`, …) take an optional TARGET buffer or file. `:as 'json` must follow an explicit TARGET: `(cm/ai-current-context nil :as 'json)`.
- **Writing.** For a saved, clean file, edit it on disk; auto-revert picks it up. For a dirty buffer, or when Jim should review, use `(cm/ai-apply-edit TARGET BASE-TICK '(:kind full :text "WHOLE NEW TEXT") REVIEW)`. `stale-buffer` means re-read and retry. `(:status pending …)` means the edit waits for Jim's `C-c C-c` and is NOT applied yet.
- **A line `emacs-link accept --emacs '…' --token '…'  # [emacs-link] …` in your input** is an Emacs offering you a link: run it, then `emacs-link help`.

## Agent guides

Each subsystem's write-up lives in `docs/agent-guide/`. **Read the guide before changing that subsystem's code or config.** Each row names the trap that bites first. New gotchas go into the relevant guide, not into this file. Designs and plans are in `docs/plans/`.

| Subsystem | Guide | First trap |
|---|---|---|
| AI bridge: agent links (`C-c a`, `emacs-link`, the actions), instance registry, packages and write path | [ai-bridge](docs/agent-guide/ai-bridge.md) | Replies over 128 KiB are paged; `rexel-host` is nil for this machine and also for a block whose connection closed |
| Code review: diff-review (`C-c r`) and the review file an agent answers, rexel (Rex sessions in ghostel buffers) and `cm/agent-push` | [code-review](docs/agent-guide/code-review.md) | diff-review's default base is the *local* branch, which hides unpushed commits; `cm/diff-review-worktree` passes `origin/master` |
| Project tooling: `C-c w` multi-root search, `TAGS` auto-load and the `cm/tags-cascade` xref backend, the `C-x p p` session flip over easysession | [project-tooling](docs/agent-guide/project-tooling.md) | Bind both `tags-table-list` and `tags-file-name` buffer-locally; register the scratch handler with `easysession-define-generic-save-handler`, not `define-save-handler` |
| Jai: why no tree-sitter, `jai-ts-mode` indentation, here-strings and defun navigation, the compile-buffer error regexp and ANSI color | [jai](docs/agent-guide/jai.md) | `js-indent-line` signals `void-variable` on `#` lines unless three js internals are `let`-bound away |
| LSP servers (where eglot comes from, eglot entries, jails behind TAGS, Slang); completion, snippets and eldoc | [lsp-and-completion](docs/agent-guide/lsp-and-completion.md) | eglot is straight's GNU ELPA copy despite `:straight nil`, and needs ELPA's xref, declared near the top of `init.el`. Eglot advertises `snippetSupport` whenever yasnippet is installed; the `:override` on `eglot--snippet-expansion-fn` is load-bearing |
| Ruby / Rails: `ruby-ts-mode`, ruby-lsp and ruby-lsp-rails, inf-ruby, rspec-mode, ERB | [ruby](docs/agent-guide/ruby.md) | Never add an `auto-mode-alist` block; the explicit ruby-lsp eglot entry avoids eglot's prompt |
| mise: per-buffer tool environments (`global-mise-mode`, from our fork of `mise.el`), `mise lsp` in `mise.toml` files | [mise](docs/agent-guide/mise.md) | An edited `mise.toml` does not reach open buffers until `M-x mise-update-dir`; the fork's `master` only mirrors upstream, our commits go on `emacs-again` |
| Python: `python-ts-mode`, basedpyright, per-project venvs | [python](docs/agent-guide/python.md) | basedpyright finds only `./.venv`; any other venv goes in `eglot-workspace-configuration` as an absolute `pythonPath` |
| Odin: `odin-mode` (the mattt-b mainline) | [odin](docs/agent-guide/odin.md) | straight keys a clone by package name, so changing `:repo` needs `rm -rf straight/{repos,build}/<pkg>` on each machine |
| Major-mode resolution and tree-sitter: grammar auto-install, the Emacs 31 migration, CMake, Org src blocks | [modes-and-tree-sitter](docs/agent-guide/modes-and-tree-sitter.md) | A basename-only filetype (`CMakeLists.txt`) needs its own `auto-mode-alist` entry; a language whose only mode is a ts-mode needs an `org-src-lang-modes` entry |
| Windows: the two `.emacs.d` links, `cm-windows.el`, Git Bash inside Emacs, Win+Alt+arrow, the Rex servers, ghostel and `emacs-send` there, what cannot work | [windows](docs/agent-guide/windows.md) | Bash's `kill -0` calls every Windows process dead; test for a program with `executable-find` before testing for the system |
| Scrolling: the `wheel` / `trackpad` profiles, `cm/mouse-profile` in `local-settings.el` | [scrolling](docs/agent-guide/scrolling.md) | A left swipe arrives as `wheel-right` in the X11 build but `wheel-left` in pgtk, so the flip is `(featurep 'x)`; jumps were GC pauses, not smoothing |
| Fonts (fontaine, mixed-pitch, heading scale), valign table display, and Olivetti | [fonts-and-olivetti](docs/agent-guide/fonts-and-olivetti.md) | Table faces must be on `mixed-pitch-fixed-pitch-faces`; overriding a theme's face needs a bare `face-spec-set`, not `:custom-face` |
| Editing: multiple-cursors fake cursors, `C-c '` / `C-c "` table narrowing and code popups | [editing](docs/agent-guide/editing.md) | mc's commands load `multiple-cursors-core`, not the umbrella feature; the `edit-indirect` `use-package` block is load-bearing |
| Prose tools: offline dictionary (`M-#`), markdown preview | [prose-tools](docs/agent-guide/prose-tools.md) | `dictionary-server` is `"127.0.0.1"`; the preview's `<article class="markdown-body">` wrapper is what the CSS matches |
