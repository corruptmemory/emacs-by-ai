# Major-mode resolution and tree-sitter

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

## Tree-Sitter and Arch Linux

Tree-sitter grammars live in `tree-sitter/` (not checked into git — rebuilt per
machine). Since the Emacs 31 move, grammars **auto-install on demand**:
`treesit-auto-install-grammar` is `always`, so visiting a file whose grammar is
missing silently clones + compiles it from the source in
`treesit-language-source-alist` (which the built-in ts-modes self-register, plus
our small bash/scala/templ supplement — see the tree-sitter block in `init.el`).
A fresh machine mostly self-heals just by opening files. On Windows the
libraries are `.dll` files built with Visual C++ (see [windows](windows.md)). To force a bulk rebuild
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

  **First use on a new machine.** The shimmed predicates run when the package
  loads, before there is a `templ` grammar to ask. They answer yes then: the
  grammar installed later has both nodes, and a no would pick the old rule names
  for the whole session (`treesit-font-lock-rules-mismatch`).

  **It loads with the first `.templ` file** (since 2026-12-22), not at startup:
  it requires eglot and css-mode, a third of the startup time on Windows. So
  `:preface` must not `require` js; the variable for js.el's indent rules is set
  `with-eval-after-load 'js`, which comes before templ-ts-mode reads it.
- **`templ-ts-mode` and `scala-ts-mode` do not install their grammar on 31.** The
  built-in modes ask for theirs; scala-ts-mode only warns, and our primary-parser
  shim for templ runs before the mode's own installation. Both get a
  `treesit-ensure-installed` in `:before` advice. templ's also asks for
  `javascript` and `jsdoc`, which js.el's rules for `<script>` blocks need.
  Until 2026-12-22 it did not, and on a machine that had never opened a
  JavaScript file the mode stopped half-way, with only a "File mode
  specification error" in *Messages*: no highlighting without `javascript`, no
  eglot without `jsdoc`. js.el's font-lock rules are computed after that, since
  they fit themselves to the grammar installed.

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
