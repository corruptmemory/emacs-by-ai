# Editing: multiple cursors, tables, code popups

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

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

## Edit-thing-at-point (narrow tables / popup code blocks)

`C-c '` in markdown/gfm and `C-c "` in markdown/gfm/org invoke `cm/markdown-edit-at-point-dwim` and `cm/narrow-table-at-point`. The design is **deliberately asymmetric** between the two modes:

| Mode         | `C-c '`                                                                             | `C-c "`                      |
|--------------|-------------------------------------------------------------------------------------|------------------------------|
| markdown/gfm | dispatch: code block → `markdown-edit-code-block` popup; table → narrow; else error | narrow current table (force) |
| org          | unchanged `org-edit-special` (src popup, formula editor, latex env, …)              | narrow current table (force) |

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
