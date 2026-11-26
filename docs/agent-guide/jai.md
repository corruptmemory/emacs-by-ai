# Jai

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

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
  a project's TAGS index (see "Custom LSP Servers" in [lsp-and-completion](lsp-and-completion.md)).

Design + plan: `docs/plans/2026-06-29-jai-ts-mode-indentation-{design,plan}.md`.
ERT suite: `tests/jai-ts-mode-tests.el` (`./tests/run-tests.sh`).

## Compilation buffers

Two `compile`-mode tweaks live just before the Jai block in `init.el`:

- **Jai error navigation.** Jai writes diagnostics as `file:line,column:` — a **comma** between line and column. Emacs' built-in `gnu` pattern in `compilation-error-regexp-alist` only accepts `:` or `.` there, so without help `next-error` can't see Jai errors at all. A custom `jai` entry is registered (inside `with-eval-after-load 'compile`); a `Warning`/`Info` keyword sets the face, anything else (incl. `Error`) is an error, and the pattern is anchored to `.jai` so it can't misfire on Go/Rust/etc. builds.
- **ANSI color.** `ansi-color-compilation-filter` is added to `compilation-filter-hook` (not enabled by default in Emacs 30.2) so compile buffers render SGR escapes as faces instead of leaving raw `^[[…m` codes in the buffer.

**Why color appears at all:** Emacs runs `compile` on a PTY (`isatty` is true), and tools like the Jai compiler only colorize when the output terminal supports color — so a raw shell pipe (non-TTY) already suppresses it, but the Emacs buffer does not. For Jai specifically, `-no_color` is implemented by the **Default Metaprogram**, so a project with its own `first.jai` build metaprogram must propagate `use_ansi_color` to its target workspace (`copy_commonly_propagated_fields(get_build_options(), *opts)`) for `-no_color` to reach the real build. The `ansi-color` filter is the belt-and-suspenders that keeps the buffer clean either way.
