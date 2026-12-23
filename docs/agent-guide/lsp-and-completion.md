# LSP servers and completion

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

## Where eglot comes from

The running eglot is GNU ELPA's (`emacs-straight/eglot`), not Emacs's. The
`use-package eglot` block says `:straight nil`, but that only stops the form
from installing it: consult-eglot and eglot-booster declare eglot as a
dependency, so straight builds it, along with its jsonrpc, flymake, eldoc,
external-completion, seq and refactor, and those copies shadow Emacs's. Check
with `(locate-library "eglot")`. It loads with the first buffer that wants a
server, not at startup, so code that runs in any buffer checks
`(fboundp 'eglot-managed-p)` first.

ELPA's eglot follows Emacs master, so its dependencies can outrun what Emacs 31
ships. xref is the one that bit: eglot 1.26 requires xref 1.8.0 (for
`xref-find-by-kind` and `xref-read-identifier`), Emacs 31.1 has 1.7.0, and
`init.el` used to pin xref to the built-in copy. From the Nov 24 pull that
brought eglot 1.26 until 2026-12-09, `eglot-find-implementation` (`C-c e i`),
`eglot-find-declaration` and `eglot-find-typeDefinition` failed with
`(void-function xref-read-identifier)`. straight.el only reported it once its
own update added a dependency-version check (`0d5c4d9`), which warns at every
startup: `Package eglot requires xref version 1.8.0, but only have 1.7.0`.

Now `init.el` takes xref from straight with `(straight-use-package 'xref)`, next
to the `project` built-in pin near the top. It must stay there, before anything
requires xref. xref-union, which `require`s xref, comes before eglot-booster, so
if straight first meets xref as an eglot dependency, the built-in 1.7.0 has
already loaded and `require` won't replace it. The warning disappears, because
straight checks the version it built, and the commands still fail. When a
similar warning names another package, check the two copies' versions and
whether that package is declared built-in. `project` is still Emacs's own (0.12.0
covers eglot's 0.11.2).

## Custom LSP Servers

Non-default eglot server entries are configured for: Odin (`ols`), Zig (`zls`), go-templ (`templ lsp`), GLSL (`glslls`), Fish (`fish-lsp`), Haskell (`haskell-language-server-wrapper`), Ruby/Rails (`ruby-lsp` — Shopify's server; see [ruby](ruby.md)), Python (`basedpyright-langserver`; see [python](python.md)), Harper (`harper-ls` — grammar/spell checking for org/markdown/text modes), mise's config files only (`mise lsp`, buffer-local; see [mise](mise.md)).

Jai (`jails`) is wired **behind the project's TAGS index** (2026-11-25). It used to be deliberately unwired: jails is partial and tends to drop code navigation entirely when it breaks, and in an eglot buffer that meant `M-.` had nothing. The fix is to make it unable to cost navigation:

- **Fallback, not replacement.** In a buffer with a project `TAGS`, `cm-project-tags.el`'s cascade asks the server first and falls back to the `TAGS` index, then dumb-jump, whenever the server finds nothing or fails (see "Project TAGS auto-loading" in [project-tooling](project-tooling.md)). jails misses whole classes of symbol: in `game-bootstrap`, everything under `Render.`, whose members arrive through `using` imports and a `#if`-gated one. The compiler-generated `TAGS` finds them.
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
