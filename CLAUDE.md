# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Personal Emacs configuration. Requires Emacs 31+ (the AI bridge write path uses
31-only semantics — see "Packages protocol + write path" below). No build system. Most `.el` files are loaded directly by Emacs; `cm-project-roots.el` has an ERT suite under `tests/` (run `./tests/run-tests.sh`). Test changes with:

```sh
emacs --init-directory=~/.config/emacs/
```

## Key Files

- `early-init.el` — GC tuning, UI suppression, native-comp settings, fringe/cursor config
- `init.el` — Package management (straight.el + use-package), all packages, keybindings, language configs
- `jai-ts-mode.el` — Jai major mode (`js-indent-line` indentation, regex font-lock, nested-comment/here-string syntax, defun navigation; tree-sitter intentionally not used — see below)
- `themes/` — Custom color themes (Dracula Pro Blade/Pro, Naysayer)
- `vendor/` — Upstream assets vendored as plain text, refreshed on demand (currently: `github-markdown.css` for the markdown preview)
- `local-settings.el` — Machine-specific overrides (git-ignored); sets `cm/mouse-profile` etc.
- `scripts/emacs-send` — Shell script for sending files/commands to a running Emacs instance (self-installs via `--install`)

## Architecture of init.el

The file is organized in this order:

1. **Startup/bootstrap** — timing display, straight.el bootstrap, use-package integration
2. **Core settings** — custom file, local overrides, backups, auto-revert, delete-selection, electric-indent, electric-pair (auto-close + brace expansion on RET), tabs, performance (bidi off, skip fontification on input, 4MB process buffer), kill ring (clipboard preservation, dedup), editing niceties (auto-chmod scripts, no ffap pings, string re-builder syntax, auto-select help windows, repeat mark popping), recentf, saveplace (with recenter after restore), per-instance server (PID-named, stale socket cleanup)
3. **PATH** — adds ~/.cargo/bin, ~/.local/bin, ~/go/bin, ~/projects/Odin, ~/projects/ols to exec-path; then the `mise` package (`global-mise-mode`) layers per-directory, buffer-local tool environments on top (Ruby/etc. via mise — see "Ruby / Rails")
4. **Theme and fonts** — loads modus-vivendi-tinted with fringe-contrast advice; `fontaine` presets (TX-02 mono + Inter variable + JoyPixels emoji); `mixed-pitch-mode` auto-enabled in prose modes with `C-c T p` toggle; shared heading-scale machinery for org + markdown; olivetti centered-prose column (`C-c T o`, per-buffer only — see "Olivetti" below)
5. **Scrolling** — pixel-scroll-precision-mode with wheel/trackpad profiles driven by `cm/mouse-profile`; trackpad flips horizontal scroll and disables interpolated page scroll for instant PgUp/PgDn
6. **Keybindings and editing** — winner-mode (layout undo/redo, reversible `C-x 1`), proportional window resizing, windmove, quick toggles (`C-c T` prefix), chunk word motion (`cm/` prefix), line movement, sexp navigation
7. **Minibuffer completion** — Vertico (+ directory, repeat, multiform extensions), Orderless, Marginalia, savehist, prescient
8. **Consult** — region-seeded and thing-at-point search wrappers (`cm/` prefix), embark integration
9. **In-buffer completion** — built-in `completion-preview-mode` (ghost text only on a unique match; TAB accepts it, M-i takes a word) + the Emacs 31 `*Completions*` buffer (TAB opens it when several candidates match; M-i/M-n/M-p inside; help header hidden), on trial since 2026-09-10; tempel, cape. Corfu (+ history, popupinfo) and kind-icon are commented out in place for a one-step revert
10. **Editing packages** — multiple-cursors (with symbol-aware mark/skip bindings), expand-region, string-inflection, smartparens, flyspell (text-like modes only: text, org, markdown), dictionary (offline lookup against a local dictd, `M-#` — see "Dictionary lookup")
11. **Git** — Magit, diff-hl (with flydiff for unsaved-change indicators)
12. **Popup/buffer management** — Popper with project-based grouping, helpful; `ghostel` (libghostty-vt-backed terminal, replaces vterm) declared separately
13. **Dev tooling** — built-in tree-sitter automation (`treesit-enabled-modes`; treesit-auto retired on Emacs 31), yasnippet, eglot (20+ language hooks, autoreconnect, harper-ls for writing modes), eglot-booster, consult-eglot, eldoc-box, flymake, dape (DAP)
14. **Language configs** — Go (format-on-save, gotest, dape/Delve wrappers with auto-breakpoint), SQL (xref helpers, completion), docker, pdf-tools, compile-mode tweaks (ANSI color + Jai `line,column` error navigation — see below), then all other languages
15. **AI writing assistant** — `cm/ai-*` exchange protocol for Claude Code integration (`C-c a` prefix), shared via `~/.emacs-ai/`, interactive `*ai-suggestions*` review buffer (`C-c a S`)
16. **Multi-root project search** — `cm-project-roots.el` (loaded after the consult-eglot block): opt-in `C-c w` commands spanning dirs listed in a `.project-roots` file; LSP-first jump/refs, rg-based search/find-file; see below
17. **Project TAGS auto-loading** — `cm-project-tags.el` (loaded after the multi-root block): on `find-file`, if the project root holds a `TAGS` file, load it buffer-locally and install the `cm/tags-cascade` xref backend (LSP where Eglot manages the buffer → etags → dumb-jump, each only on the previous tier's miss). See below.
18. **Per-project session persistence** — `cm-project-sessions.el` (loaded after
    the project-TAGS block): `C-x p p` saves the current project's easysession
    session, tears the workspace down, and restores (or creates) the target's —
    files, window/split layout, per-file point (via `saveplace`), and unsaved
    scratch buffers. Two scratch tiers (per-project + global stash). See below.

## Naming Conventions

- `cm/` prefix — all custom functions and variables (`cm` = corruptmemory)

## Themes

All themes in `themes/` follow the standard Emacs pattern: `deftheme` → color definitions → `custom-theme-set-faces` → `provide-theme`. Dracula themes use `let`-bound alists with GUI/256/TTY color entries and support `defcustom` options for heading sizes and mode-line styles. When adding faces, follow the existing `(,face ((,class (:foreground ,color ...))))` pattern within the `let` block.

## Fonts

Two-layer setup. **`fontaine`** owns the global font triplet (`default` / `fixed-pitch` / `variable-pitch`) via named presets — switch at runtime with `M-x fontaine-set-preset` (currently `regular` (TX-02 14pt) and `large` (17pt)). **`mixed-pitch-mode`** runs on a hook list (`markdown-mode`, `gfm-mode`, `org-mode`, `text-mode`, `Info-mode`, `helpful-mode`, `help-mode`, `eww-mode`) and buffer-locally remaps the `default` face to `variable-pitch`. Faces in `mixed-pitch-fixed-pitch-faces` (an explicit override list) stay monospaced; for inline `code`, fenced blocks, and org `~verb~`/`=verbatim=`/`#+meta-lines`, the relevant `markdown-*-face` / `org-*` symbols are already on that list upstream, so they render in TX-02 automatically. The pitch toggle is `C-c T p`.

**The table exceptions — BOTH `org-table` and `markdown-table-face`:** neither inherits from `fixed-pitch`, and neither is on mixed-pitch's upstream whitelist. Under bare `mixed-pitch-mode` both render proportionally — org-table will recompute column widths on every keystroke and mangle alignment; markdown-table-face produces visually ragged "table chrome" because the column-padding spaces between cell content and the trailing `|` are proportional. The fix is two `add-to-list` calls in the `mixed-pitch` `:config` block:

```elisp
(add-to-list 'mixed-pitch-fixed-pitch-faces 'org-table)
(add-to-list 'mixed-pitch-fixed-pitch-faces 'markdown-table-face)
```

Confirm with `M-: (memq 'markdown-table-face mixed-pitch-fixed-pitch-faces)`. If a new prose/table face surfaces in another mode, expect to repeat this pattern — the rule of thumb: anything where character-grid alignment matters needs to be on the whitelist explicitly, because `:inherit fixed-pitch` is not common upstream practice for table faces.

**Inter on Arch:** the system ships only the modern variable font `Inter[opsz,wght].ttf` — there is no separate `Inter Display` family. The opsz axis handles optical-size adaptation internally when the font engine asks for a large size. Don't request `"Inter Display"` as a family name; fontaine would silently fall back.

**Heading scale.** `cm/heading-scale-factor` (default 1.2) multiplies the *theme-baseline* heights of `org-level-*` and `markdown-header-face-*`. Baselines are captured once per group on first apply and re-captured after any `load-theme` (`:after` advice on `load-theme`), so repeated calls never compound (1.2 × 1.2 = 1.44 trap). The captured-baseline alist is `cm/heading-base-heights`, keyed by group symbol (`org`, `markdown`) — adding a new scaled mode means: define the face list, write a `cm/X-apply-heading-scale` wrapper calling `cm/apply-heading-scale 'X faces`, hook it into the mode, and add it to `cm/refresh-heading-scale`.

**Startup font-lock race (`cm/refontify-user-buffers`).** `fontaine-set-preset` in fontaine's `:config` calls `set-face-attribute` on `default`, which cascades face-spec recomputation across every face inheriting from default — i.e. all `font-lock-*-face`s. If that cascade lands *after* the initial display pass on already-visible buffers (most reliably `*scratch*`), they render with no font-lock applied until the first redisplay catches up. Symptom: ~1-in-5 starts show un-fontified `*scratch*` (and occasionally other startup-visible buffers) until you press any key. Workaround: `cm/refontify-user-buffers` runs `font-lock-flush` + `font-lock-ensure` on every user buffer with `font-lock-mode` on, hooked into `after-init-hook`. Internal buffers (leading-space names) are skipped to avoid touching daemon/server bookkeeping. If the symptom returns despite the workaround, suspect an additional face-attribute setter that runs *after* `after-init-hook` (e.g. a hook on `window-setup-hook`) and move the re-fontify there instead.

## Olivetti (centered prose column)

`olivetti-mode` is the distraction-free reading column for text-ish buffers
(text / org / markdown). It is **deliberately not hooked into any mode** —
toggle per buffer with `C-c T o`. Its `use-package` block (`init.el`, right
after the `text-mode-hook` prose wiring) tunes three things, each with a
non-obvious gotcha (2026-09-12):

- **Width is a fraction, not columns.** `olivetti-body-width` is `(/ 2.0 3)`:
  olivetti reads a float as a fraction of the *window* width and recomputes on
  `window-size-change-functions`, so the column tracks resizes and splits (per
  window, not per frame). An integer is a fixed column count; `nil` means
  `fill-column` + 2.
- **The "boundary bands" were the theme's `olivetti-fringe`.** Olivetti
  unconditionally remaps the `fringe` face to `olivetti-fringe` inside its
  buffers, and `modus-vivendi-tinted` sets that face's `:background`
  explicitly (`bg-dim`, `#1d2235`) — two visible strips hugging the text. The
  fix is a bare `(face-spec-set 'olivetti-fringe '((t (:inherit default
  :background unspecified))))` in `:config`. Two subtleties, both learned the
  hard way: **(1) `:custom-face` is the wrong tool.** use-package's
  `:custom-face` stores the spec as `face-defface-spec` (the *base* spec; see
  `use-package-core.el`), which a theme that sets `olivetti-fringe`
  `:background` explicitly overrides — the band stays. A bare `face-spec-set`
  with no spec-type stores a **`face-override-spec`**, which `face-spec-recalc`
  applies *last*, after every theme spec (`faces.el`), so it wins and survives
  a runtime `load-theme` (both verified on a live frame). **(2) `:background
  unspecified` is load-bearing** — an explicitly-set attribute beats an
  inherited one, so `:inherit default` alone still loses; nulling the
  background is what lets inheritance fill in the buffer bg. Fringe *width* is
  untouched, so diff-hl / flymake bitmaps still draw.
- **Left fringe parked at the frame edge.** Emacs's default window layout is
  `[margin][fringe][text][fringe][margin]` — fringes *inside* the margins, so
  they hug the column. `set-window-fringes`'s OUTSIDE-MARGINS flag flips that
  to `[fringe][margin][text][margin][fringe]`, putting git (diff-hl) and
  flymake (harper-ls) marks at the far-left edge, out of the reading column.
  The catch: `olivetti-reset-window` re-issues `set-window-fringes` *without*
  the flag on every recalc (every resize), so a one-shot flip is undone.
  `cm/olivetti--fringes-outside-margins` is `:after` advice on
  `olivetti-set-window` that re-flips it for windows whose buffer has the mode
  on; on mode exit the mode variable is already nil, so it no-ops and the
  default layout returns. It is guarded on `windowp` because
  `olivetti-set-window` recurses per window when handed a frame.

Verify on a live frame (batch Emacs can't — non-GUI frames have no fringes and
no colors): with the mode on, `(window-fringes)` → `(5 5 t nil)` (the `t` is
outside-margins); `(face-attribute 'olivetti-fringe :background nil t)` equals
`(face-background 'default)`; both still hold after `(load-theme
'modus-vivendi-tinted t)`.

## Dictionary lookup

Offline word lookup: the built-in `dictionary` package (`init.el`, right after
the flyspell block) talks to a **local dictd**, not dict.org, so it works with
no network and never opens a browser. Added 2026-10-22.

- **Server.** `dictd` runs as an OpenRC system service, `dotfiles/etc/init.d/dictd`
  (copied into `/etc`, not symlinked), bound to `127.0.0.1:2628` as `nobody`.
  The databases are AUR packages that append themselves to
  `/etc/dict/dictd.conf` on install: `gcide`, `wn` (WordNet), `foldoc`,
  `jargon`, `devils`, `fra-eng`, `eng-fra`, `moby-thesaurus`, `wikt-en-all`.
  A new machine (the laptop) follows the step-by-step recipe, audit gate
  included, in i3-screen-manager's `docs/agent-guide/system.md` ("Local
  Dictionary Server"); the Emacs side then needs only a pull and a restart.
  Check the server with `dict -h 127.0.0.1 -D`.
- **Keys.** `M-#` (`cm/dictionary-dwim`) looks up the active region, else the
  word at point, else prompts; `C-u M-#` always prompts. In `*Dictionary*`:
  `m` matches near-miss spellings, `D` restricts lookups to one database,
  `s` searches again, `l` goes back, `q` closes.
- **`dictionary-server` is `"127.0.0.1"`, not `"localhost"` or `nil`.** It
  matches the init script's `--listen-to`; `nil` would fall back to dict.org
  after a prompt, and `"localhost"` may resolve to `::1`, where nothing listens.
- **The `:custom` values apply only when `dictionary.el` loads.** `:bind`
  defers the library until the first `M-#`, so before then `dictionary-server`
  is void; use-package holds the value and the defcustom picks it up on load.
  Inspect it after a lookup, not at startup.
- **`cm/dictionary-dwim` requires the library itself.** `dictionary-search-default`
  (region, then link under point, then word at point) is not autoloaded. The
  wrapper also binds `current-prefix-arg` to nil before calling
  `dictionary-search` interactively, because that command reads a prefix arg as
  "also prompt for one database".
- **The Popper rule matches by name (`"\\*Dictionary\\*"`), not by mode.**
  `dictionary` displays the buffer before it turns on `dictionary-mode`, so a
  `dictionary-mode` entry would not match the first display.
  `dictionary-use-single-buffer` is `t`, so the name stays `*Dictionary*`
  instead of `*Dictionary*<N>` per lookup.
- **The popup opens at half the frame.** Popper's default height fits a popup
  to its content (1/6 to 1/3 of the frame), and the same early display meant
  `*Dictionary*` was always fitted while empty, pinning it at 1/6.
  `cm/popper-window-height` (Popper's `:custom popper-window-height`) gives
  `*Dictionary*` `cm/dictionary-popup-fraction` (0.5) of the frame and leaves
  every other popup on Popper's fit.

## Multiple-cursors fake cursors

The `multiple-cursors` block (`init.el`) customizes how **fake cursors** render,
because mc's defaults are unusable with our bar cursor (`cursor-type '(bar . 3)`,
early-init.el). Three stacked problems, each fixed locally (no package edits):

1. **Invisible.** With a bar cursor, mc draws each fake cursor as a `"|"` glyph in
   `mc/cursor-bar-face`, whose upstream default `:height 1` is an **absolute
   0.1pt** — a sliver you can't see.
2. **The fix never fired (load-order gotcha — the important one).** mc's
   autoloaded commands (`mc/mark-next-like-this` …) `require`
   **`multiple-cursors-core`** — where the faces and overlay builders live — but
   **not** the `multiple-cursors` *umbrella* feature, and nothing else loads the
   umbrella in normal use. So anything hung off `use-package`'s `:config` (which
   runs via `with-eval-after-load 'multiple-cursors`) **silently never runs**.
   Fix: register off **`multiple-cursors-core`** instead. This generalizes — for
   a multi-file package, the umbrella feature named after the package may never
   load; advise/hook the sub-feature the commands actually pull in. (Confirmed by
   reproduction: triggering a command loads `-core` while `(featurep
   'multiple-cursors)` stays nil.)
3. **Full-width `"|"`.** Even fixed, the `"|"` is an overlay `before-string` —
   inserted content that eats a whole character column and shoves the line's text
   right (the real cursor doesn't, because the display engine paints it *over* the
   glyph). Fix: **replace** the bar `before-string` with a thin **pixel-width**
   bar — a space carrying `:background` + `display (space :width (N))` in PIXELS.

**Mechanism.** `cm/mc--thin-bar-overlay` is `:filter-return` advice on
`mc/make-cursor-overlay-inline` / `-at-eol`; it detects mc's bar overlay (its
`before-string`'s first char has face `mc/cursor-bar-face`) and swaps in
`cm/mc--bar-string` — `cm/mc-cursor-bar-width` px wide (default 3, matching the
real bar), colored `cm/mc-cursor-darken-factor`× the **live** `cursor` color via
`cm/color-darken` (recomputed per overlay, so it tracks the theme — magenta on
modus-vivendi-tinted, cream on dracula-pro-blade). Tuning knobs:
`cm/mc-cursor-bar-width` (px) and `cm/mc-cursor-darken-factor` (0.85 = 15%
darker, so point stays the primary cursor). `cm/color-darken` parses `#RRGGBB`
directly (display-independent — the batch color builtins are unreliable without a
display) and falls back to `color-values` for named colors. Text shifts by only
those few px, not a full column; the ~3px residual is inherent (an overlay
before-string always advances the display — the perfect zero-shift only the
native cursor gets).

## Custom LSP Servers

Non-default eglot server entries are configured for: Odin (`ols`), Zig (`zls`), go-templ (`templ lsp`), GLSL (`glslls`), Fish (`fish-lsp`), Haskell (`haskell-language-server-wrapper`), Ruby/Rails (`ruby-lsp` — Shopify's server; see "Ruby / Rails" below), Python (`basedpyright-langserver`; see "Python" below), Harper (`harper-ls` — grammar/spell checking for org/markdown/text modes).

Jai (`jails`) is wired **behind the project's TAGS index** (2026-11-25). It used to be deliberately unwired: jails is partial and tends to drop code navigation entirely when it breaks, and in an eglot buffer that meant `M-.` had nothing. The fix is to make it unable to cost navigation:

- **Fallback, not replacement.** In a buffer with a project `TAGS`, `cm-project-tags.el`'s cascade asks the server first and falls back to the `TAGS` index, then dumb-jump, whenever the server finds nothing or fails (see "Project TAGS auto-loading"). jails misses whole classes of symbol: in `game-bootstrap`, everything under `Render.`, whose members arrive through `using` imports and a `#if`-gated one. The compiler-generated `TAGS` finds them.
- **Opt-in per project.** `cm/jai-maybe-eglot` (Jai block of `init.el`) starts eglot only when the project root has **both** a `jails.json` and a `TAGS`. Eglot turns `xref-union` off in the buffers it manages, so a Jai project without the TAGS fallback would lose dumb-jump the moment jails attached. `game-bootstrap` has both (its build writes `TAGS`); `~/jai/jai` and other Jai trees get no server.
- **Binary.** `cm/jails-program` is `~/projects/jails/bin/jails`, built from `SogoCZE/Jails` with a local fix for `G :: #import,dir "game"; G.proc` lookups (the build VS Code's Jails extension runs too). `~/.local/bin/jails` is an older build without the fix. The entry passes `-jai_path ~/jai/jai` so jails need not find the compiler through Emacs's PATH.
- **The project side.** `game-bootstrap`'s `jails.json` names `first.jai` as the build root for diagnostics, and its `first.jai` typechecks only when the Jails diagnostics plugin compiles it (it would otherwise build and launch the game on every save).

Live check (batch Emacs, not the running one): load the straight `load-path`, eval `cm/jails-program`, `cm/jai-maybe-eglot` and the eglot entry from `init.el`, visit `game-bootstrap/src/main.jai` and `src/game/draw.jai`, run `post-command-hook` (eglot-ensure connects on the next command), wait for `eglot--managed-mode`, and call `(xref-backend-definitions (xref-find-backend) id)` at point. On 2026-11-25: `G.init_game` (main.jai:29) → LSP `src/game/module.jai:33`; `Render.set_scene` (draw.jai:68) → TAGS `pipelines.generated.jai:170`; a Jai file under `~/jai/jai` got no server.

Slang (`slangd`, shader-slang.org) uses [`K1ngst0m/slang-mode`](https://github.com/K1ngst0m/slang-mode) — a purpose-built major mode (regex font-lock + indent + imenu) plus its `slang-lsp.el`, which auto-registers `slangd` with eglot **only when it is found on `PATH`** (install via AUR `shader-slang-bin`, symlinked into `~/.local/bin`). Two gotchas are baked into the `init.el` block: (1) `slang-lsp-initialize` mutates eglot *globally* — it adds `flymake` to `eglot-stay-out-of` (which would suppress eglot's flymake diagnostics in **every** language), so the config `delq`s it back out; (2) hover needs a recent eglot — `emacs-straight/eglot` 1.23 at commit `3371f2b` shipped a `gfm-extract` markup-render bug (`invalid-function #'gfm-extract`), fixed by `straight-pull-package eglot` (≥ `3c64b09`). The mode's floor works with no LSP; `C-c w r` multi-root grep covers references (which `slangd` can't do yet).

## LSP completion, snippets, and yasnippet

Three coupled settings (2026-09-12) fix a long-standing friction where an active
template — from an LSP completion *or* one of your own snippets — captured TAB
and blocked in-buffer completion (and suppressed signature-help). It predates
and is independent of the Corfu→built-in completion switch; both sat downstream
of the same template layer.

- **eglot no longer expands LSP completions as yasnippet snippets** (in the
  eglot `:config`). eglot advertises `snippetSupport` to a server **whenever
  yasnippet is merely installed** — `eglot--snippet-expansion-fn` only checks
  `(fboundp 'yas-minor-mode)` (eglot.el ~2249), and the capability is gated on
  that (eglot.el ~1112). So gopls returned function completions as *snippets*
  (`Printf(…)` with tabstops), eglot expanded them via yasnippet, and the live
  snippet's overlay keymap owned TAB. `(advice-add 'eglot--snippet-expansion-fn
  :override #'ignore)` drops the capability (servers return **plain-text**
  completions) and disables the expansion. This hook is used **only** by eglot;
  ordinary yasnippet expansion of your own snippets is untouched.
  - **Auto-parens are NOT lost.** `snippetSupport: false` only stops the
    *tabstop template*; gopls still adds the call `()` via its own
    `completeFunctionCalls` (default on), now as **plain text** — so `Printf`
    still completes to `Printf()` with point inside, but with no field to trap
    TAB. Keeping the parens while killing the template is the sweet spot.
- **eldoc composes hover + signature** — `(setq eldoc-documentation-strategy
  #'eldoc-documentation-compose)`. The default strategy surfaces only the first
  eldoc source, so a call's signature was lost to hover; composing shows both
  (and eldoc-box renders both). This is what puts the live `Printf(format
  string, a ...any)` signature in the echo area as you fill the call.
- **TAB is freed inside a live yasnippet field** (yasnippet `:config`).
  yasnippet installs `yas-keymap` as the field's **overlay keymap** — the top of
  the precedence stack, above the completion-preview map and `tab-always-indent`
  — binding TAB to next-field (yasnippet.el ~3694 / ~430). So inside *any* live
  snippet (e.g. your own `iferr`) TAB could never reach completion. The block
  unbinds TAB/`[tab]` in `yas-keymap` and moves field navigation to
  `C-<tab>` / `C-S-<tab>`; now TAB inside a field behaves exactly as outside
  (accept the completion-preview ghost, else `completion-at-point`/indent).
  Switching template engines would not help — `tempel` binds TAB in its own
  active-template map the same way; the fix is the keymap, not the engine.

**The transient yellow highlight around a just-completed `()` is smartparens,
not a template** — `sp-pair-overlay-face`, its "you're inside a freshly
auto-paired region" indicator, which clears as you type past the pair. Cosmetic;
it does not gate completion. (Confirmed: at rest, `(yas-active-snippets)` is
empty and point is in no field, yet the parens are present — they are gopls's
plain-text `completeFunctionCalls`, and the highlight is the smartparens
overlay.)

## Odin editing (`odin-mode`)

Odin uses [`mattt-b/odin-mode`](https://github.com/mattt-b/odin-mode) (the
community mainline, also on MELPA). Because Odin's intelligence comes from `ols`
via eglot (`(odin-mode . ("ols"))` in the eglot block), the major mode itself is
a **presentation layer only**: `regexp-opt` font-lock + `js-indent-line`
indentation (the same C-style engine `jai-ts-mode` leans on) + the `.odin`
auto-mode entry. It `(provide 'odin-mode)`s the same symbol the whole config
wires against (eglot, and the `odin`→`odin-mode` org-src mapping), so the source
is swappable without touching any other block.

**Provenance / why we're on this fork.** We were previously on
`sourcehut:~mgmarlow/odin-mode`, a cleaner re-implementation whose upstream was
later **deleted** (`git.sr.ht/~mgmarlow/odin-mode` → 404), leaving the local
clone frozen at a 2023 commit with a stale keyword table (no `not_in`). mattt-b's
is the actively-maintained trunk mgmarlow had forked from — and one Jim
contributed to in 2021 (PRs #4/#5). The one thing lost in the move: mgmarlow's
`odin-build/run/check/test-project` compile commands (they were unbound and
unreferenced here, so nothing broke).

**The straight.el gotcha this exposed (generic — bites any package-source
change).** straight keys a repo by **package name**, not by `:repo`, so editing
the recipe's `:host`/`:repo` alone does **not** re-clone — straight reuses the
existing `straight/repos/<pkg>` clone with its *old* remote and you'd swear the
edit "didn't take." Forcing the switch is a filesystem step, not a config step:
`rm -rf straight/repos/<pkg> straight/build/<pkg>`, then the next launch (or a
`straight-use-package` call) clones fresh from the new recipe. `straight/` is
gitignored, so that churn never shows in git — the durable change lives entirely
in the `init.el` recipe, and **that filesystem step is per-machine** — landing
the recipe commit does not retroactively fix a clone that already exists on any
given machine.

**This bit us for real on `nomad-artix` (2026-08-14), 4 days after the recipe
commit landed.** The recipe was already correct, but `straight/repos/odin-mode`
was still the original mgmarlow clone — its `origin` remote had been repointed
to `mattt-b/odin-mode` at some point, but the directory was never `rm -rf`'d, so
local `HEAD` sat on 11 commits absent from `origin/master` (mgmarlow's own fork
history) while missing 8 real upstream commits, including the exact `notin` →
`not_in` fix that motivated the switch. **Detecting this**: a stale
remote-repointed-but-not-recloned repo has a `.git` birth time (`stat .git`)
that *predates* the recipe-switch commit, and `git fetch && git log
HEAD..origin/master --oneline` / `git log origin/master..HEAD --oneline` both
come back non-empty (should both be empty after a real reclone). Fixed by
applying the `rm -rf` step above; verified via those same two log commands
returning empty and `not_in` present in the checked-out file.

## Ruby / Rails

Added 2026-08-23 (interview refresh). Major mode is built-in **`ruby-ts-mode`**
(tree-sitter; grammar auto-installs on demand). The `init.el` block sits in the
language-configs section right after Haskell; the eglot wiring lives in the
eglot `use-package` form (`ruby-ts-mode` in the `eglot-ensure` hook list + an
explicit `eglot-server-programs` entry).

**LSP — Shopify `ruby-lsp`** (not Solargraph). It is a **gem, not an Emacs
package**: install once with `gem install ruby-lsp` (installed here under mise
Ruby 3.4.x → resolvable at `~/.local/share/mise/installs/ruby/3/bin/ruby-lsp`,
which is on `PATH`, so a shell-launched Emacs finds it via `executable-find`).
On first run in a project ruby-lsp bootstraps a per-project **"composed bundle"**
(`.ruby-lsp/`) that layers the server + addons on top of the app's real gems —
so you do **not** add ruby-lsp to the app's `Gemfile`.

- **The eglot entry is explicit on purpose.** Eglot 30.2 already ships a *smart*
  ruby contact that auto-detects `ruby-lsp` (with a solargraph fallback), but it
  `completing-read`-prompts when **both** are on `PATH`. The prepended
  `'((ruby-ts-mode ruby-mode) . ("ruby-lsp"))` entry forces ruby-lsp
  deterministically (add-to-list prepends → first match wins).

**Rails intelligence — the `ruby-lsp-rails` addon.** Add `gem "ruby-lsp-rails"`
to the Rails app's `Gemfile` (`:development` group) and `bundle install`;
ruby-lsp auto-detects and loads it. It **boots the app in the background** to
answer against the real runtime: hover-shows-ActiveRecord-schema/columns,
go-to-definition across associations/callbacks/framework methods, jump-to/run
migrations, view routes. This is the modern replacement for both
`projectile-rails`' filename-guess navigation and old robe-style introspection.

**Supporting packages** (in the `;;;; Ruby / Rails.` block; straight-installed):

- **`inf-ruby`** — IRB/Pry REPL and `rails console` as an inferior process;
  `inf-ruby-minor-mode` hooked into `ruby-ts-mode` (send-to-REPL: `C-c C-s`
  start, `C-c C-z` switch, `C-c C-r` region, `C-x C-e` eval). `inf-ruby-switch-setup`
  (in `:config`) makes a compilation/test buffer drop into an interactive REPL on
  a `binding.pry` / `binding.irb` / debugger breakpoint.
- **`rspec-mode`** — hooked into `ruby-ts-mode`; `C-c ,` prefix (`v` verify file,
  `s` single example, `r` rerun, `a` verify all, `t` toggle spec↔impl). Spring
  (Rails' preloader) disabled (`rspec-use-spring-when-possible nil`) — it caches
  code between runs and is a classic "why is my test stale?" trap.
- **`web-mode`** — ERB view templates, scoped to `\\.erb\\'` **only** so it never
  competes with our other HTML handling; 2-space indent (Rails convention),
  auto-pairing deferred to the global `electric-pair-mode`.

**Why there is NO `auto-mode-alist` block** (and don't add one): unlike the
CMake basename gotcha, Ruby needs no manual file associations. The built-in
`ruby-mode` autoload registers the full set — an `:ext` regex covering
`.rb .ru .rake .thor .jbuilder .rabl .gemspec .podspec` plus **path-anchored**
basenames `Gemfile Rakefile Capfile Thorfile Puppetfile Berksfile Brewfile
Vagrantfile Guardfile Podfile` — and `treesit-enabled-modes` remaps `ruby-mode`
→ `ruby-ts-mode`, so every one of those lands in `ruby-ts-mode`. (When
treesit-auto still owned this, its ruby recipe registered the same set; retiring
it lost nothing — verified that `/path/Gemfile`, `/path/Rakefile`, `.rake`,
`.gemspec`, `.ru`, `.rb` all resolve to `ruby-ts-mode`.) The basenames are
path-anchored (`/Gemfile\'`), so a full `buffer-file-name` matches even though a
bare `"Gemfile"` string would not — and they have no extension for a generic
rule to steal. A manual block would be dead config.

**Ruby toolchain is mise** (not rbenv/chruby), and the environment is handled by
the **`mise` Emacs package** (`eki3z/mise.el`; `global-mise-mode`, wired in the
PATH/exec-path area of `init.el` — see the `;;;; mise` block there). It is
envrc-style: it runs `mise env` per directory and sets **buffer-local**
`exec-path`/`process-environment`, so eglot starts `ruby-lsp` under **that
project's** Ruby — correct regardless of how Emacs was launched (shell *or*
GUI/WM, no login shell required) and even with multiple projects pinned to
different Ruby versions open at once. Its `inheritenv` dependency makes
temp-buffer subprocess spawns inherit the buffer-local env, which is what lets
eglot pick up the right binary. No `rbenv.el`/`chruby.el` needed; mise covers it.
(Before mise.el, correctness relied on launching Emacs from a shell where the
project's Ruby was already active via `mise activate` — fine for the
ephemeral-one-project-per-terminal habit, but silently wrong under a shell-less
GUI launch. `mise activate` is a *shell* hook and cannot help Emacs; the Emacs
package is the real fix.)

**Deliberately NOT wired:** `projectile-rails` (hard-depends on projectile;
this config is `project.el` — ruby-lsp-rails navigation + `consult`/
`project-find-file` + the `C-c w` multi-root grep cover it); `robe` (superseded
by LSP, can conflict); Sorbet/Steep/TypeProf (type-checkers, niche);
`enh-ruby-mode` (superseded by `ruby-ts-mode`). `bundler.el`/`rake.el` are
reasonable nice-to-haves left out of the initial setup.

## Python

Added 2026-11-11. The major mode is the built-in **`python-ts-mode`**. The LSP
is **basedpyright**, a community fork of Microsoft's pyright that merges each
pyright release and re-implements features Microsoft keeps in its closed
Pylance: inlay hints, semantic highlighting, hover docs for compiled modules,
"add import" quick fixes, and go to implementation. Install and upgrade it with
`uv tool install basedpyright` / `uv tool upgrade basedpyright` (rung 3 of the
package-install guide). It brings its own Node through the `nodejs-wheel`
package, so no npm is involved. The binary is `~/.local/bin/basedpyright-langserver`.
Arch's `pyright` (rung 1) is the fallback, with the same engine and none of
those extras.

- **The eglot entry is explicit, for the same reason as Ruby's.** Eglot 1.24's
  built-in python contact is an `eglot-alternatives` list (`rass`, `pylsp`,
  basedpyright, pyright, `pyrefly`, `ty`, …) that prompts when more than one is
  on `PATH`. The prepended `((python-ts-mode python-mode) . ("basedpyright-langserver"
  "--stdio"))` entry makes the choice deterministic.
- **Each project tells it which venv to use.** On its own, basedpyright finds a
  venv only at `./.venv`; otherwise it uses `python` on `PATH`, which here is
  system Python with none of a project's dependencies. For a venv anywhere
  else, set `eglot-workspace-configuration` to
  `(:python (:pythonPath "/abs/path/venv/bin/python"))`. basedpyright runs that
  interpreter to learn both the Python version and the site-packages, so no
  `pythonVersion` is needed. Use an absolute path, because the server receives
  it verbatim.
- **Settings namespace.** Of the `python.*` settings, basedpyright reads only
  `pythonPath` and `venvPath`; everything else goes under
  `:basedpyright (:analysis (…))`. Set `:typeCheckingMode "standard"` there.
  basedpyright's own default, `"recommended"`, turns on every rule and buries
  someone else's untyped code in diagnostics.
- **One parent `.dir-locals.el` can map several repos** using subdirectory
  keys: `(("repo-a/" . ((nil . ((eglot-workspace-configuration . …))))) …)`.
  Eglot reads the configuration in a temporary non-file buffer whose
  `default-directory` is the project root, and the subdirectory entries match
  there too (verified in batch, 2026-11-11). A subdirectory entry replaces the
  value as a whole rather than merging, so each entry repeats the analysis
  settings. Putting `python-shell-virtualenv-root` in the same entry makes
  `run-python` use that venv as well. The driving case is `~/owletcare`: its
  Owlet clones must stay unmodified, and `~/owletcare` itself is not a repo, so
  `~/owletcare/.dir-locals.el` maps each clone to `~/owletcare/.venvs/<repo>`
  without writing into any of them.
- **Eglot turns on inlay hints and semantic highlighting by default** whenever
  the server offers them, and basedpyright offers both. If the semantic coloring
  clashes with the theme, `M-x eglot-semantic-tokens-mode` toggles it per buffer;
  adding `:semanticTokensProvider` to `eglot-ignored-server-capabilities` turns
  it off everywhere.
- **To inspect a live setup,** run `M-x eglot-show-workspace-configuration` in
  a project buffer. To check a venv without Emacs, run
  `basedpyright --pythonpath <venv>/bin/python -p <repo>` and look for
  `reportMissingImports`. The checker writes nothing into the repo.

## Tree-Sitter and Arch Linux

Tree-sitter grammars live in `tree-sitter/` (not checked into git — rebuilt per
machine). Since the Emacs 31 move, grammars **auto-install on demand**:
`treesit-auto-install-grammar` is `always`, so visiting a file whose grammar is
missing silently clones + compiles it from the source in
`treesit-language-source-alist` (which the built-in ts-modes self-register, plus
our small bash/scala/templ supplement — see the tree-sitter block in `init.el`).
A fresh machine mostly self-heals just by opening files. To force a bulk rebuild
(e.g. after a tree-sitter ABI bump):

```bash
rm ~/.config/emacs/tree-sitter/*.so
emacs --batch --init-directory=~/.config/emacs -l init.el --eval '
(progn
  ;; require the built-in ts-modes so each self-registers its grammar source
  (dolist (m (quote (go-ts-mode rust-ts-mode ruby-ts-mode python js c-ts-mode
                     cmake-ts-mode css-mode java-ts-mode json-ts-mode
                     html-ts-mode lua-ts-mode yaml-ts-mode toml-ts-mode
                     dockerfile-ts-mode typescript-ts-mode sh-script)))
    (ignore-errors (require m)))
  (dolist (src treesit-language-source-alist)
    (ignore-errors (treesit-install-language-grammar (car src)))))'
```

**History — the tree-sitter 0.26 incompatibility (RESOLVED).** Through mid-2026
this system pinned `tree-sitter 0.25.10` + `emacs-wayland 30.2` in
`/etc/pacman.conf` `IgnorePkg` to dodge a predicate-naming catch-22 (Emacs
30.2's `treesit.c` wanted `#match`, tree-sitter 0.26 wanted `#match?`, both
validated in C). That pin was **removed 2026-05-20** once the 0.26 rebuild
cascade settled, and the incompatibility is fully gone on the current stack
(`Emacs 31.1` + `tree-sitter 0.26.9`) — verified by font-lock compiling clean
across every `:match`-using mode (go/c/cmake/rust/ruby/java/lua/typescript/
python/elixir). `docs/tree-sitter-026-fix.md` is retained as the historical
diagnosis; its method (check `pacman -Qi tree-sitter`, rebuild grammars) still
applies if tree-sitter modes ever break again after a system update.

## Emacs 31 migration

**Landed 2026-08-24** (`GNU Emacs 31.1`, upgraded from 30.2; tree-sitter is
`0.26.9`, unpinned since 2026-05-20 — see "Tree-Sitter and Arch Linux" above).
`docs/emacs-31-migration.md` is the living ledger tracking its impact on **this**
config — release status (now historical), a condensed feature overview, what we
can drop/simplify, the behavior watch-list, and a pre-flight checklist. Update
the ledger's status boxes as remaining items are resolved. Resolved so far
(2026-08-27):

- **Retired `treesit-auto` for the built-in tree-sitter automation** —
  `treesit-enabled-modes` t + `treesit-auto-install-grammar` `always` + the
  built-in modes' self-registered grammar sources replace it wholesale, and the
  `cm/sanitize-auto-mode-alist` workaround it forced is gone too. See
  "Tree-Sitter and Arch Linux" above and the tree-sitter block in `init.el`.
- **`go-ts-mode-indent-offset` renamed to `go-ts-indent-offset`** (`init.el`) —
  applied; 31 standardized the `FOO-ts-indent-offset` name.
- **`templ-ts-mode` needed three local compatibility shims to even load on 31**
  — go-ts-mode dropped two internal capability-probe predicates
  (`-iota-query-supported-p`, `-method-elem-supported-p`), js.el turned two
  precomputed variables into functions of the same name
  (`js--treesit-indent-rules`, `js--treesit-font-lock-settings`), and a brand
  new "primary parser" guess in `treesit-major-mode-setup` chokes on
  templ-ts-mode's function-based range rule. All three are copy-pasted/borrowed
  go-ts-mode and js.el internals in the upstream package (unmaintained since
  2025-02-23), not our own code. Fixed via `:preface`/`:config` shims in the
  `templ-ts-mode` `use-package` block (`init.el`, right after the eglot
  block's language configs) — full root-cause writeup and verification
  transcript in `docs/emacs-31-migration.md` §3.12.

## CMake

`cmake-ts-mode` is built-in (Emacs 29+); its grammar auto-installs on demand
(`treesit-auto-install-grammar`) and `cmake-language-server` is eglot's default
(hooked at the `cmake-ts-mode` entry in the eglot block). No extra package is
needed — highlighting is tree-sitter, so it works even when the LSP is absent.

**The one thing that isn't automatic** (a `use-package cmake-ts-mode :straight
nil :mode …` block restores it): the `CMakeLists.txt` *basename* mapping.
`cmake-ts-mode`'s own autoload registers only the `.cmake` *extension*, and
Emacs' generic `"\\.te?xt\\'" -> text-mode` rule then claims `CMakeLists.txt` —
so the main CMake file silently opened in `text-mode` (no highlighting) while
`foo.cmake` worked. `auto-mode-alist` is **first-match-wins**, so the fix is an
explicit `("\\(?:CMakeLists\\.txt\\|\\.cmake\\)\\'" . cmake-ts-mode)` entry added
*after* the built-in tree-sitter block (later `add-to-list` prepends → wins over `.txt`). The
lesson generalizes: any basename-only filetype (no distinguishing extension)
needs an explicit entry; extension-driven auto-registration will miss it.

## Org source-block highlighting

Org fontifies `#+begin_src LANG` blocks natively (`org-src-fontify-natively`,
default `t`) by turning `LANG` into a major mode: it looks `LANG` up in
`org-src-lang-modes` and, on a miss, falls back to appending `-mode` →
`LANG-mode`. If that mode isn't `fboundp`, Org **silently** leaves the block
un-highlighted (no error, no message). So `#+begin_src go` looked for a
non-existent `go-mode` (Go ships only as tree-sitter `go-ts-mode`) and rendered
plain — same failure for `jai`, `rust`, `typescript`, `yaml`, `cmake`, etc.,
whose only major mode is an `X-ts-mode` or a custom mode.

The fix is a `:config` block on the `org` `use-package` form that seeds
`org-src-lang-modes` with the languages that need help (**alist values omit the
`-mode` suffix**, e.g. `("go" . go-ts)` → `go-ts-mode`). Only broken languages
are listed; Org's own defaults already cover `cpp`→c++, `bash`→sh,
`toml`→conf-toml, and `c`/`python`/`js`/`html`/`css`/`odin`/`zig`/`glsl`/
`slang`/`fish`/`haskell` resolve to a working base mode. Aliases `ts`/`yml` map
alongside `typescript`/`yaml`.

The mapping is wrapped in `(with-eval-after-load 'org-src …)` because
`org-src-lang-modes` is defined in `org-src.el`, which loads lazily (the first
naive `add-to-list` failed with *"Symbol's value as variable is void:
org-src-lang-modes"* when run too early). Notes:

- **Adding a mapping never errors, even if the target grammar is missing** — a
  tree-sitter mode with no grammar degrades to no-highlight (verified: `lua`
  maps fine but stays plain until the grammar auto-installs on first
  `.lua` visit). So the list can safely name languages whose grammar isn't
  installed yet.
- **`jai-ts-mode` is regex-based, not tree-sitter** (its name notwithstanding),
  so `("jai" . jai-ts)` needs no grammar at all.
- Verify a language: `(org-src-get-lang-mode "LANG")` should return an
  `fboundp` mode; end-to-end, a keyword in the block picks up a
  `font-lock-*-face` layered over `org-block`.

Same shape as the CMake gotcha above: the default name-based resolution misses,
so add an explicit entry. Rule of thumb — **any language whose only major mode
is `X-ts-mode` (or a differently-named custom mode) needs an `org-src-lang-modes`
entry** to highlight in an Org src block.

## Jai and Tree-Sitter

`jai-ts-mode.el` deliberately does **not** use tree-sitter. Jai's bracketed/unbracketed control flow variants (every control form has both `if x { }` and `if x stmt;` styles) cause the LR automaton state count to exceed tree-sitter's hard-coded 64K limit. Multiple serious attempts to build a complete grammar failed for this reason. The best available grammar (`overlord-systems/jai-tree-sitter`) only parses variable declarations and produces ERROR nodes for nearly all real code. Indentation, font-lock, and navigation are therefore hand-rolled (see next section).

## Jai editing (`jai-ts-mode`)

Beyond regex font-lock, `jai-ts-mode` provides a real editing experience without
tree-sitter or an LSP. Indentation, here-string handling, defun navigation, and
several font-lock matchers are adapted from the mature upstream
[`valignatev/jai-mode`](https://github.com/valignatev/jai-mode) (GPLv3; an
attribution header in the file records this — lifting that code makes the file
effectively GPLv3 if the repo is ever published).

- **Indentation** is `js-indent-line` (js-mode's C-style engine — Jai is
  brace-structured, so it indents bodies, dedents closers, and aligns
  `(`-continuations). The offset is `jai-ts-mode-indent-offset` (a `defcustom`,
  default 4, `:safe`), read into `js-indent-level` at mode activation. **Key
  gotcha:** js-mode's `js--proper-indentation` treats `#`-led lines as C
  preprocessor macros and references `cpp-font-lock-keywords-source-directives`,
  which is *unbound* in Emacs 30.2 — so a naive `js-indent-line` signals
  `void-variable` on any Jai `#import`/`#run`/`#if`. `jai-ts-mode--indent-line`
  fixes this by **dynamically `let`-binding** the three js internals
  (`js--opt-cpp-start`, `js--macro-decl-re`,
  `cpp-font-lock-keywords-source-directives`) to an impossible regex
  (`"\\_<\\_>"`) for the extent of the call. A bare `(defvar
  cpp-font-lock-keywords-source-directives)` (declaration, **no value**) makes
  the third symbol special so the `let` actually binds it in this
  lexical-binding file. Upstream clobbers these with global `defconst`s; we
  confine the neutering to Jai indentation so js-mode buffers elsewhere are
  untouched.
- **Syntax table:** Jai's `/* */` block comments **nest** (`?* ". 23n"`), unlike
  C; operator/quote chars are punctuation so a stray one can't fool
  `syntax-ppss` (which drives indentation).
- **Here-strings:** `jai-ts-mode--syntax-propertize-function` marks `#string TAG
  … TAG` heredoc bodies as strings, so braces inside them don't corrupt nesting
  depth (an indentation-correctness fix, not just cosmetics).
- **Font-lock** covers postfix casts `foo.(Type)`, `.{}`/`.[]` literal types,
  `@notes`, `$T` polymorphs, numbers, char literals, `---`, and a rich keyword
  set, alongside the kept `NOTE/TODO/FIXME/HACK/XXX` rule and the precise
  proc/`struct`/`enum`/`union` name rules. The general `x: Type` rule carries a
  documented false-positive caveat (it mis-highlights `for it_index, it: foo` —
  Emacs regex has no negative lookahead).
- **Navigation:** `beginning/end-of-defun` (`C-M-a`/`C-M-e`/`narrow-to-defun`),
  robust against malformed/mid-edit buffers (BOB-guarded backward scan;
  `forward-sexp` wrapped in `ignore-errors`). Note the `end-of-defun-function`
  contract: the `end-of-defun` command pre-positions point at the defun's
  *beginning* (depth 0) and only then calls the function, so `--end-of-defun`
  walks from the opening line via `forward-sexp` — it does **not** assume point
  is inside the body (the bug that made `C-M-e` jump backward; commit `c35221f`).
  Test the editor *commands*, not the hook functions, on nested-`.{}` procs.
- **Case-sensitive tag lookups:** the mode sets `tags-case-fold-search` to nil
  buffer-locally, because Jai is case-sensitive. With Emacs's default (follow
  `case-fold-search`, t), `M-.` on `normalize` in `game-bootstrap` also offered
  `Basic`'s `NORMALIZE` constant from the project TAGS (2026-11-25).
- **Not changed:** the detailed imenu generic expression, the `jai-ts-mode` name,
  and the deliberate no-tree-sitter stance. `jails` is now wired, but only behind
  a project's TAGS index (see "Custom LSP Servers").

Design + plan: `docs/plans/2026-06-29-jai-ts-mode-indentation-{design,plan}.md`.
ERT suite: `tests/jai-ts-mode-tests.el` (`./tests/run-tests.sh`).

## Compilation buffers

Two `compile`-mode tweaks live just before the Jai block in `init.el`:

- **Jai error navigation.** Jai writes diagnostics as `file:line,column:` — a **comma** between line and column. Emacs' built-in `gnu` pattern in `compilation-error-regexp-alist` only accepts `:` or `.` there, so without help `next-error` can't see Jai errors at all. A custom `jai` entry is registered (inside `with-eval-after-load 'compile`); a `Warning`/`Info` keyword sets the face, anything else (incl. `Error`) is an error, and the pattern is anchored to `.jai` so it can't misfire on Go/Rust/etc. builds.
- **ANSI color.** `ansi-color-compilation-filter` is added to `compilation-filter-hook` (not enabled by default in Emacs 30.2) so compile buffers render SGR escapes as faces instead of leaving raw `^[[…m` codes in the buffer.

**Why color appears at all:** Emacs runs `compile` on a PTY (`isatty` is true), and tools like the Jai compiler only colorize when the output terminal supports color — so a raw shell pipe (non-TTY) already suppresses it, but the Emacs buffer does not. For Jai specifically, `-no_color` is implemented by the **Default Metaprogram**, so a project with its own `first.jai` build metaprogram must propagate `use_ansi_color` to its target workspace (`copy_commonly_propagated_fields(get_build_options(), *opts)`) for `-no_color` to reach the real build. The `ansi-color` filter is the belt-and-suspenders that keeps the buffer clean either way.

## AI Writing Assistant (Claude Code Integration)

File-based exchange protocol at `~/.emacs-ai/` for interactive writing feedback:
- `cm/ai-share` (`C-c a s`) — snapshots buffer, region, or org subtree (C-u) to `content.txt` + `context.json`
- `cm/ai-accept` (`C-c a a`) — applies suggestion from `suggestion.txt` at point or replacing region
- `cm/ai-diff` (`C-c a d`) — diffs current text against suggestion
- `cm/ai-show-suggestions` (`C-c a S`) — opens `*ai-suggestions*` review buffer (see below)
- For saved files, Claude Code can edit directly — `global-auto-revert-mode` picks up changes

Remote query functions — **always use `emacs-send -e` instead of raw `emacsclient`** (it resolves the correct PID-based server, cleans stale sockets, and never spawns rogue instances). Each remote read now returns a typed **package** (`elisp`/`text`/`ref`/`error` — see "Packages protocol + write path" below for the full envelope contract); the summaries here describe payload content only:
- `(cm/ai-current-context)` — elisp package: file, mode, line, column, region bounds, org heading path
- `(cm/ai-visible-buffers)` — elisp package: all visible buffers across frames
- `(cm/ai-get-content)` — ref package: snapshots focused buffer to the exchange dir (`content.txt`)
- `(cm/ai-get-content "buffer-name")` — ref package: snapshots a specific buffer by name
- `(cm/ai-paragraph-at-point)` — text package: paragraph at point (no side effects)
- `(cm/ai-line-at-point)` — text package: current line text
- `(cm/ai-region-or-paragraph)` — elisp package: region text if active, else paragraph at point
- `(cm/ai-org-subtree-at-point)` — text package: org subtree at point, or an `error` package (`not-org-mode`) outside org-mode
- `(cm/ai-nearby-lines nil)` / `(cm/ai-nearby-lines nil N)` — text package: N lines (default 5) around point with arrow marker
- `(cm/ai-show-suggestions)` — display `*ai-suggestions*` buffer from `suggestions.json`

### Multi-Suggestion Review (`*ai-suggestions*` buffer)

For presenting multiple rewrite options, Claude Code writes `~/.emacs-ai/suggestions.json` then calls `(cm/ai-show-suggestions)` via emacsclient. The buffer shows original text and suggestions side-by-side with single-key navigation:
- `n`/`p` — next/previous section
- `a` or `RET` — apply suggestion at point to source buffer
- `d` — diff suggestion vs original
- `q` — dismiss

**`suggestions.json` format:**
```json
{
  "original": "the original text",
  "suggestions": [
    { "label": "More concise", "text": "rewritten version 1" },
    { "label": "Formal tone", "text": "rewritten version 2" }
  ],
  "source": {
    "file": "/path/to/file",
    "buffer": "buffer-name",
    "scope": "region|buffer|paragraph|subtree",
    "start-line": 9,
    "end-line": 9
  }
}
```

### Instance registry — resolving "which Emacs"

Each ephemeral Emacs registers `{project_root, server_name, pid, socket,
frame_title, started}` in `~/.emacs-ai/instances/emacs-<PID>.json` on startup
(`cm-ai-registry.el`, called from the `server` block after `server-start`;
removed on `kill-emacs`). This retires `~/.emacs-last-used` guessing:

- `emacs-send -e '(expr)'` now resolves the target by the **current project**
  — the live instance whose `project_root` is an ancestor of `$PWD`
  (most-specific root, then newest). So a command run anywhere under a repo
  reaches *that* repo's Emacs with no flags.
- Escape hatches: `--server <name>` (force one), `--project <dir>` (resolve as
  if `$PWD` were `<dir>`), `--list` (show live instances), `--dry-run` (print
  the resolved server-name and exit). Fallback order when no project match:
  single instance → `~/.emacs-last-used` → rofi.
- The canonical resolver is `cm/ai-registry-resolve` (elisp, ERT-tested);
  `scripts/emacs-send` mirrors it in bash (needs `jq`; degrades to the old
  behavior without it).

Design + plan: `docs/plans/2026-08-28-emacs-agents-bridge-{design,phase1-plan}.md`.

### Packages protocol + write path (cm-ai-bridge.el)

The remote query surface now speaks a typed **packages** protocol and gains a
review-gated **write path**. All remote (`emacsclient -e` / `emacs-send -e`)
calls return a self-describing elisp package:

    (:v 1 :type TYPE :payload PAYLOAD :meta (:buffer B :tick N :server S …))

- `TYPE` ∈ `elisp` (structured plist) · `text` (string) · `markdown` · `json`
  (only with `:as 'json`) · `ref` (`:payload (:path … :bytes N :of text)` — read
  the file for the content) · `error` (`:payload (:code SYM :message STR …)`).
- Agent-side handling: read the outer plist, dispatch on `:type`; `error` →
  surface the `:code`/`:message`; `ref` → read `:path`; keep `:meta`'s `:tick`
  for the write path. Migrated reads: `cm/ai-current-context`,
  `cm/ai-visible-buffers`, `cm/ai-get-content` (ref), `cm/ai-paragraph-at-point`,
  `cm/ai-line-at-point`, `cm/ai-region-or-paragraph`, `cm/ai-org-subtree-at-point`
  (`not-org-mode` error outside org), `cm/ai-nearby-lines`. Each takes an optional
  TARGET (buffer name or file path; default focused) and `:as 'json`.
- **Call shape:** `:as` is a keyword arg and must follow the positional TARGET,
  so json for the *focused* buffer needs an explicit `nil` target —
  `(cm/ai-current-context nil :as 'json)`, not `(cm/ai-current-context :as
  'json)` (the latter raises a raw arglist error before `cm/ai-with-package`
  can wrap it — malformed call shapes, unlike runtime failures, are outside
  the error-package guarantee).

**Writing a buffer** (dirty/unsaved buffers, or when you want a review gate; for
a saved-clean file just edit the file directly and auto-revert picks it up):

    (cm/ai-apply-edit TARGET BASE-TICK '(:kind full :text "NEW WHOLE-BUFFER TEXT") REVIEW)

- You emit the *full* new buffer text; Emacs applies it minimally via
  `replace-region-contents` (point/undo preserved) — not `replace-buffer-contents`,
  which is 31.1-obsolete. `BASE-TICK` is the `:tick` from your read — a mismatch
  returns `(:code stale-buffer)`, so re-read and retry; a missing/non-string
  `:text` returns `(:code invalid-edit-spec)`.
- **DWIM gate:** small edits (≤ `cm/ai-apply-auto-max-hunks`=1 hunk and
  ≤ `cm/ai-apply-auto-max-lines`=8 lines) auto-apply and return
  `(:status applied …)`. Larger/scattered edits (or a read-only buffer, or
  `REVIEW` = `force`) pop a diff review buffer and return `(:status pending
  :review-buffer NAME)` — Jim applies with `C-c C-c` / rejects with `C-c C-k`;
  the edit is NOT applied until then (re-read the buffer to confirm). `REVIEW`
  overrides: `force | skip | auto` (default `auto`).

Design: `docs/plans/2026-08-28-emacs-agents-bridge-{design,phase2-plan}.md`.

### herdr bind/push — cm/ai-bind-agent + the [emacs-bridge] contract (cm-herdr.el)

`M-x cm/ai-bind-agent` (`C-c a b`) lists the running herdr-managed agents
(`herdr agent list`), lets Jim pick one (cwd-matching agent floated to the top),
and pushes this Emacs's socket handshake into that agent's input via
`herdr agent prompt <pane> …`. It is the explicit / cross-project complement to
Phase 1's automatic same-project registry. Degrades to a `user-error` if `herdr`
isn't on PATH; a `blocked` target prompts for confirmation (a blocked agent
rejects `agent prompt`). The chosen agent is **remembered** instance-globally in
`cm/ai-bound-agent`, so this Emacs is now *paired* with it.

**The bound-agent session layer** (once bound, operate on the pairing — each
`user-error`s "run cm/ai-bind-agent first" if nothing is bound):
- `cm/ai-agent-push` (`C-c a p`) — push the region (if active) or a prompted
  string to the bound agent's input (`herdr agent prompt`).
- `cm/ai-agent-read` — dump the bound agent's recent pane output into
  `*ai-agent:<pane>*`.
- `cm/ai-agent-status` — re-query `herdr agent list` and echo the bound agent's
  live state (vs. the mode-line's bind-time snapshot).
- `cm/ai-unbind-agent` — clear the pairing.

A persistent **mode-line indicator** shows the pairing: `agent:<kind>@<project>`
(e.g. `agent:claude@emacs-again`) when bound, dim `agent:—` when not; the exact
herdr pane id + live status + cwd sit in the hover tooltip. It is a `:eval` of
`cm/ai-bound-agent`, so it can never drift from the actual binding. The binding
is per-Emacs-process (a plain `defvar`), so different instances pair
independently. Deferred fast-follow: `cm/ai-agent-wait` (async
`herdr agent wait --until blocked,done` — block until the agent needs you).

**Agent-side contract (honor this in any Claude session):** when your input
contains a line

    [emacs-bridge] connect {"server_name":"emacs-<PID>","socket":"…","project_root":"…","protocol":1}

it means an Emacs is granting you a direct line back to it. Record the
`server_name`, and thereafter talk to THAT specific Emacs with
`emacsclient -s <server_name> -e '(…)'` (or `emacs-send --server <server_name> -e
'(…)'`) — using the packages protocol / write path from cm-ai-bridge.el. This is
how a cross-project bind reaches the right Emacs when the project registry alone
wouldn't resolve it.

Design + plan: `docs/plans/2026-08-28-emacs-agents-bridge-{design,phase3-plan}.md`.

## Multi-root project search ("Add Folder to Project")

`cm-project-roots.el` (a sibling library loaded from `init.el`, like `jai-ts-mode.el`) adds opt-in commands that run search/navigation across directories listed in a `.project-roots` file at the primary project root. The primary root is implicit; extra dirs are one-per-line (`#` comments, `~`/relative allowed, missing dirs skipped with a warning). `cm/project-roots` is the single source of truth all commands read.

- `C-c w s` / `r` / `f` / `j` — search / references / find-file / jump-to-definition across all roots.
- `C-c w a` / `e` — add a folder (`cm/project-add-root`) / edit `.project-roots`.
- **LSP-first**: jump (`:definitionProvider`) and references (`:referencesProvider`) prefer Eglot when the buffer is managed and the server is capable, falling back to multi-root dumb-jump / ripgrep otherwise. `C-u` forces the fallback. Search and find-file are always ripgrep-based (LSP has no equivalent).
- Existing single-root commands are untouched (the feature is purely additive).

Tests: ERT suite under `tests/`, run with `./tests/run-tests.sh` (integration tests `skip-unless` `rg`/`dumb-jump` are present). Design + plan: `docs/plans/2026-06-06-multi-root-project-design.md` and `…-plan.md`.

## Project TAGS auto-loading

`cm-project-tags.el` (a sibling library loaded from `init.el`, like
`cm-project-roots.el`) auto-loads a build-generated `TAGS` index and wires it
into navigation. On `find-file`, in any `prog-mode` buffer, `cm/project-tags-file`
checks the project root (via `project-current`) for a `TAGS`; if present it is
bound buffer-locally (`setq-local` of both `tags-table-list` and
`tags-file-name` — never a global `visit-tags-table`, so projects don't pollute
each other) and a custom xref backend is installed. Binding both is required:
with only `tags-table-list`, etags conflicts with the global `tags-file-name` a
previously-visited project left behind and prompts "Keep current list of tags
tables also?" (or misses the lookup).

**Navigation priority** (`cm/tags-cascade`, a `cl-defmethod` xref backend):

| In a buffer where… | Backend used |
|---|---|
| project root has `TAGS`, Eglot manages it | **LSP → etags → dumb-jump** (each tier only when the one before finds nothing) |
| project root has `TAGS`, no LSP | **etags → dumb-jump fallback** |
| Eglot manages it, no `TAGS` | LSP alone (Eglot's own backend) |
| neither | dumb-jump via `xref-union` (unchanged) |

The cascade is added to `xref-backend-functions` at depth `-100` (above
`xref-union-hook-depth`'s `-95` and Eglot's own backend at `0`), so
`run-hook-with-args-until-success` selects it first and `xref-union` never absorbs
it. `definitions` asks the server first when Eglot manages the buffer (the LSP
tier, `cm/project-tags--lsp-xrefs`), then `etags` (which returns nil — not an
error — on a miss), then `dumb-jump`, so a hit is a **direct jump** while misses
still fall back. The LSP tier is skipped unless the identifier is the symbol at
point, because Eglot's lookups are positional (a name typed at the prompt goes
straight to TAGS), and a server error is reported and treated as a miss.
`references` asks the server, else `dumb-jump` (etags has no references method).
`identifier-at-point` (the real name, where Eglot's own is a placeholder or a
symbol), completion, and `apropos` delegate to `etags`. The cascade's one call
into Eglot, `cm/project-tags--eglot-xrefs`, is what the ERT tests stub: the
straight-built Eglot this config loads and the built-in one differ in exactly
these internals.

**Reload on regenerate:** `tags-revert-without-query` is `t` (set in `init.el`),
so etags silently re-reads the table whenever its on-disk modtime changes — the
next `M-.` after a rebuild uses the fresh index. No file-watcher.

**Index-quality caveat (a property of the generator, not the cascade).** `M-.`
precision depends on the `TAGS` generator emitting standard etags *def-text* —
the source line's leading text, **indentation included** — as the relocation
pattern. etags goes to the recorded line and re-searches for that pattern
anchored at `^`; a generator that records only the bare identifier (no
indentation) relocates column-0 symbols (top-level procs/structs/globals) but
fails on every *indented* symbol (struct fields, nested decls) with `Rerun
etags: '^NAME' not found`, because `^NAME` can't match `    NAME`. The cascade
still did its job (it consulted the precise index); the fix belongs in the
generator. (The byte-offset field is irrelevant once the pattern matches.) This
bit `game-bootstrap`'s `modules/ctags` until it was taught to emit the indented
line prefix.

**The driving case is Jai** (`~/projects/game-bootstrap`), whose `first.jai`
emits a compiler-precise ETAGS index every successful build, and whose LSP
(jails) is partial — but the feature is generic: a `TAGS` file at a project root
is taken as the signal that good tooling produced it. Where an LSP exists it
answers first, and TAGS only fills its misses, so "generic" costs nothing.
Tests: ERT suite under `tests/`
(`./tests/run-tests.sh`). Design + plan:
`docs/plans/2026-06-25-project-tags-design.md` and `…-plan.md`.

## Per-project session persistence

`cm-project-sessions.el` (a sibling library, like `cm-project-tags.el`) layers
over the `easysession` package to give an ephemeral Emacs Sublime-style project
workspaces. Model: **sessions-as-projects** — one easysession session per project,
keyed by project root.

- **`C-x p p`** is advised (`:around`) to *flip*: prompt-save modified files →
  save the global stash → `easysession-save` the current project → kill the
  current project's scratch buffers and `easysession-kill-all-buffers` (teardown)
  → `easysession-switch-to` the target (load existing, or create blank) → reload
  the stash. A brand-new project lands blank and opens `project-find-file`.
  Note: the advice replaces the default `project-switch-project` dispatch menu
  entirely — `C-x p p` does the session flip directly; the individual
  `project-*` commands (e.g. `project-find-file`) are untouched.
- **Two scratch tiers.** `C-c N` instantly makes a per-project scratch buffer
  `*scratch:<proj>:N*` (rides that project's session). `C-u C-c N` prompts for a
  name and makes a global stash buffer `*stash:<name>*` (always present, persisted
  in `cm/stash-file`, independent of any session). The lone `*scratch*` is part of
  the global tier. Default major mode: `cm/scratch-default-mode` (`text-mode`).
- **Startup = restore-by-launch-directory.** If the launch dir is a known project
  with a saved session, it is restored; otherwise Emacs stays blank until `C-x p p`.
  This makes the multi-instance habit (one project per Emacs) restore correctly.
- **Auto-save** (`easysession-save-mode`): on flip, on exit, and every
  `cm/session-save-interval` seconds (default 60).
- **Point restoration** relies on `saveplace`; the setup removes
  `save-place-find-file-hook` from `easysession-exclude-from-find-file-hook`
  (easysession suppresses it by default).
- **Not restored by design:** process-backed buffers (REPLs, terminals, LSP) —
  they re-spawn on demand.
- **Caveat:** two concurrent instances on the *same* project share one session
  name; periodic auto-save is last-writer-wins. The expected usage is one instance
  per project, so this is documented rather than guarded.

Design + plan: `docs/plans/2026-06-28-project-sessions-{design,plan}.md`. ERT
suite under `tests/`.

**Implementation gotchas (easysession integration):**

- The per-project scratch handler is registered with **`easysession-define-generic-save-handler`**, not `easysession-define-save-handler`. The latter expects the user save function to return `((buffers . DATA) (remaining-buffers . REST))`; our `cm/scratch--save-handler` is a *pure* serializer returning a plain `((NAME . ((buffer-string . TEXT))) …)` alist (so it stays unit-testable without easysession). `cm/session--install-handlers` bridges the two — it builds the structured `(key value remaining-buffers)` result and lets the built-in file/dired handlers consume the `remaining-buffers`. Registering the plain serializer directly via `easysession-define-save-handler` silently stores `nil` (the scratch buffers vanish).
- `cm/project-sessions-setup` sets **`easysession-confirm-new-session` to nil** so the first `C-x p p` into a project creates its session silently — easysession otherwise prompts "create new session?", which would defeat the zero-ceremony flip.
- **The olivetti footprint/mode desync (`cm/session--reenable-olivetti`).** easysession persists the workspace via `frameset-save` → `window-state-get`, which faithfully captures each window's `margins` and `fringes`. `olivetti-mode`'s entire effect *is* those window properties, but it is a buffer-local minor mode that nothing re-enables on restore (deliberately hooked into no major mode; easysession restores buffers by re-visiting files, re-running only the major mode + its hooks). So a restored olivetti buffer wears the **costume** — centered 2/3 column, no bands — while `olivetti-mode` is **off**: `C-c T o` then turns it *on*, and worse, with no olivetti hook on `window-size-change-functions` the column no longer tracks resizes (drag the frame narrower and the text is crushed against frozen 38-col margins). Fix: an `easysession-after-load-hook` (`cm/session--reenable-olivetti`) walks restored windows and, for any wearing the footprint (positive left margin, mode off — see `cm/session--olivetti-footprint-p`), calls `(olivetti-mode 1)`. This repairs the **cause** (re-run the mode → it recomputes geometry for the *current* frame size and reinstalls its resize hooks), not the **symptom** (never re-applies margins by hand). Detection leans on "only olivetti sets window margins in this config" (diff-hl uses fringes; the table/code narrowers use `narrow-to-region`); if a future package also sets window margins, tighten the predicate. This is the general lesson — *a frameset persists **derived** window state, so any buffer-local minor mode that mutates window geometry and isn't tied to a major mode will desync across restore; restore the source (the mode), never re-persist the derivation.* Pure predicate is ERT-tested (`tests/`).

## Edit-thing-at-point (narrow tables / popup code blocks)

`C-c '` in markdown/gfm and `C-c "` in markdown/gfm/org invoke `cm/markdown-edit-at-point-dwim` and `cm/narrow-table-at-point`. The design is **deliberately asymmetric** between the two modes:

| Mode         | `C-c '`                                                          | `C-c "`                       |
|--------------|------------------------------------------------------------------|-------------------------------|
| markdown/gfm | dispatch: code block → `markdown-edit-code-block` popup; table → narrow; else error | narrow current table (force)  |
| org          | unchanged `org-edit-special` (src popup, formula editor, latex env, …) | narrow current table (force)  |

Why the asymmetry: org's `C-c '` already dispatches to many element types (formula editor on tables, src popup on code, latex env, footnote, comment block, link follow, …). Overriding it to handle "narrow whole table" instead would silently kill the formula editor, which has no good alternative binding. Markdown's `C-c '` was just `markdown-edit-code-block`, with nothing else fighting for the key — so we extend it freely.

**Table-narrow behavior** (`cm/narrow-table-at-point`):
- Toggles on `cm/narrow-table--saved` (buffer-local). Non-nil → widen and restore; nil → narrow and save.
- Narrow uses `narrow-to-region` in place (not an indirect buffer) — wide tables benefit from horizontal scroll in the same buffer; an indirect buffer adds a window without solving anything.
- Display flip: `visual-line-mode -1` + `setq truncate-lines t`. This is **opposite** of what "disable truncation" sounds like — soft-wrapping a table mid-row destroys column alignment. The right move for wide tables is hard truncation with horizontal scroll, which keeps columns aligned. On widen, both settings are restored from the saved plist.

**Code-block popups get `visual-line-mode`** enabled in two places:
- `edit-indirect-after-creation-hook` (markdown path), scoped to `prog-mode` derivatives so non-code indirect edits aren't affected.
- `org-src-mode-hook` (org path), unconditional — `org-src-mode` only runs in popups by definition.

The dispatch checks `cm/narrow-table--saved` **first**, so once narrowed any subsequent `C-c '` is a widen (even though point is still "in a table" by predicate). Without this ordering, the dispatcher would re-narrow the already-narrowed region — a no-op at best, confusing at worst.

**Why `edit-indirect` is declared as its own `use-package` block** (right above the `markdown-mode` block) even though we never invoke its commands directly: `markdown-mode` treats `edit-indirect` as a *soft* dependency. `markdown-edit-code-block` `require`s it lazily and, if absent, falls back to a `package-install` prompt — which uses package.el, not straight. On any machine where some other package hasn't already transitively loaded `edit-indirect`, the user gets prompted at first `C-c '` on a code block ("Package edit-indirect needed to edit code blocks. Install it now? (y or n)"). Declaring it explicitly puts the install under straight's control, so the prompt never fires. Don't remove that `use-package` block — it's load-bearing for the `C-c '` dispatch even though grep won't show any code referencing the package directly.

## Markdown preview

`C-c C-c p` in a `.md` buffer renders via `cmark-gfm` (GFM extensions: tables, strikethrough, autolinks, tasklists) and opens the HTML in the browser. Output is wrapped in `<article class="markdown-body">…</article>` — that wrapper is the load-bearing contract that connects [sindresorhus/github-markdown-css](https://github.com/sindresorhus/github-markdown-css) (every rule scoped to `.markdown-body`) to the rendered HTML. Without it, the linked stylesheet matches nothing. The CSS is vendored at `vendor/github-markdown.css` and its `file://` URL is computed from `user-emacs-directory` inside the `markdown-mode` `:custom` block, so a fresh clone needs no install step. Refresh from upstream:

```sh
curl -fsSL https://raw.githubusercontent.com/sindresorhus/github-markdown-css/main/github-markdown.css \
  -o vendor/github-markdown.css
```

### Nested fences

CommonMark closes an N-backtick fence on the next line of M ≥ N matching backticks (with up to 3 spaces of leading indent allowed on the closer). A markdown document that contains *another* markdown sample with its own ``` fences inside therefore cannot use a 3-backtick outer — the first inner closer will end the outer block prematurely. Two workarounds, both supported by `cmark-gfm` and `markdown-mode`:

- **4-backtick outer fence** (e.g. ` ````markdown … ```` `) — visually consistent with the surrounding 3-backtick fences.
- **Tilde outer fence** (`~~~markdown … ~~~`) — distinct fence character, never interacts with backtick content regardless of count. Useful when you want a visible distinction between "container" and "contained" rather than a different number of the same character.

Inner content with `~~~` lines would similarly break a tilde outer; the escalation pattern generalizes — use N+1 of whichever character your inner content doesn't already use.
