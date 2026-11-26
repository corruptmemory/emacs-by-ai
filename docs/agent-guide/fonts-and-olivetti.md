# Fonts and Olivetti

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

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
