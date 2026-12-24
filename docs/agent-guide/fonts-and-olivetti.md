# Fonts and Olivetti

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

## Fonts

Two-layer setup. **`fontaine`** owns the global font triplet (`default` / `fixed-pitch` / `variable-pitch`) via named presets — switch at runtime with `M-x fontaine-set-preset` (currently `regular` (TX-02 14pt) and `large` (17pt)). A machine changes the size of `regular` in its `local-settings.el`, with `cm/font-height` and `cm/fixed-pitch-height`; `large` stays as it is. **`mixed-pitch-mode`** runs on a hook list (`markdown-mode`, `gfm-mode`, `org-mode`, `text-mode`, `Info-mode`, `helpful-mode`, `help-mode`, `eww-mode`) and buffer-locally remaps the `default` face to `variable-pitch`. Faces in `mixed-pitch-fixed-pitch-faces` (an explicit override list) stay monospaced; for inline `code`, fenced blocks, and org `~verb~`/`=verbatim=`/`#+meta-lines`, the relevant `markdown-*-face` / `org-*` symbols are already on that list upstream, so they render in TX-02 automatically. The pitch toggle is `C-c T p`.

**The table exceptions — BOTH `org-table` and `markdown-table-face`:** neither inherits from `fixed-pitch`, and neither is on mixed-pitch's upstream whitelist. Under bare `mixed-pitch-mode` both render proportionally — org-table will recompute column widths on every keystroke and mangle alignment; markdown-table-face produces visually ragged "table chrome" because the column-padding spaces between cell content and the trailing `|` are proportional. The fix is two `add-to-list` calls in the `mixed-pitch` `:config` block:

```elisp
(add-to-list 'mixed-pitch-fixed-pitch-faces 'org-table)
(add-to-list 'mixed-pitch-fixed-pitch-faces 'markdown-table-face)
```

Confirm with `M-: (memq 'markdown-table-face mixed-pitch-fixed-pitch-faces)`. If a new prose/table face surfaces in another mode, expect to repeat this pattern — the rule of thumb: anything where character-grid alignment matters needs to be on the whitelist explicitly, because `:inherit fixed-pitch` is not common upstream practice for table faces.

**Inter on Arch:** the system ships only the modern variable font `Inter[opsz,wght].ttf` — there is no separate `Inter Display` family. The opsz axis handles optical-size adaptation internally when the font engine asks for a large size. Don't request `"Inter Display"` as a family name; fontaine would silently fall back.

**Fallbacks.** `cm/first-font` returns the first installed family of its arguments: Inter, else Segoe UI, and JoyPixels, else Segoe UI Emoji. With none installed it returns the first. On Windows there is no fontconfig to find a font for Nerd Font icons, so `init.el` names Symbols Nerd Font Mono for the private-use ranges there, and Segoe UI Symbol as the last resort for every other character (2026-12-17). Without it Emacs found no font for over a thousand symbols and drew their hex codes, among them the ❯ and ⏵ of Claude Code. ghostel shrinks a glyph wider than its cell, so ⏵ looks small in a terminal.

**Heading scale.** `cm/heading-scale-factor` (default 1.2) multiplies the *theme-baseline* heights of `org-level-*` and `markdown-header-face-*`. Baselines are captured once per group on first apply and re-captured after any `load-theme` (`:after` advice on `load-theme`), so repeated calls never compound (1.2 × 1.2 = 1.44 trap). The captured-baseline alist is `cm/heading-base-heights`, keyed by group symbol (`org`, `markdown`) — adding a new scaled mode means: define the face list, write a `cm/X-apply-heading-scale` wrapper calling `cm/apply-heading-scale 'X faces`, hook it into the mode, and add it to `cm/refresh-heading-scale`.

**Startup font-lock race (`cm/refontify-user-buffers`).** `fontaine-set-preset` in fontaine's `:config` calls `set-face-attribute` on `default`, which cascades face-spec recomputation across every face inheriting from default — i.e. all `font-lock-*-face`s. If that cascade lands *after* the initial display pass on already-visible buffers (most reliably `*scratch*`), they render with no font-lock applied until the first redisplay catches up. Symptom: ~1-in-5 starts show un-fontified `*scratch*` (and occasionally other startup-visible buffers) until you press any key. Workaround: `cm/refontify-user-buffers` runs `font-lock-flush` + `font-lock-ensure` on every user buffer with `font-lock-mode` on, hooked into `after-init-hook`. Internal buffers (leading-space names) are skipped to avoid touching daemon/server bookkeeping. If the symptom returns despite the workaround, suspect an additional face-attribute setter that runs *after* `after-init-hook` (e.g. a hook on `window-setup-hook`) and move the re-fontify there instead.

## Table alignment on screen: valign (on trial since 2026-11-26)

`valign-mode` runs on `markdown-mode-hook` and `org-mode-hook`; `gfm-mode`, which every `.md` file opens in, derives from `markdown-mode`, so the one hook covers it. valign aligns tables **on screen only**. It puts a `(space :align-to (PIXELS))` display property on the space before each `|`, plus an overlay, with column widths measured in pixels. The bytes in the file never change. That is why tables can be stored minimal (`| a | b |`), and why ✅ (two columns wide) and proportional text still line up. It re-aligns on every jit-lock refontify, except straight after the commands in `valign-not-align-after-list` (`self-insert-command` among them), so typing in a big table stays fast.

How it fits with the table exceptions above:
- `org-table` and `markdown-table-face` stay on `mixed-pitch-fixed-pitch-faces`. They still matter wherever valign does not run: TTY frames, tables over `valign-max-table-size` (4000 chars, drawn in `valign-table-fallback`), and buffers with `valign-mode` off. Taking them off would let table text render in Inter while valign keeps the columns straight. That combination is untested.
- Editing commands still pad the source. In markdown, TAB in a table runs `markdown-table-align` while `markdown-table-align-p` is `t` (the default). In org, TAB and `C-c C-c` run `org-table-align`. To keep a markdown table minimal while editing it, set `markdown-table-align-p` to nil.
- Each cell needs a space on each side of its content. With `markdown-hide-urls`, a hidden link still takes its full width, because valign doesn't account for character composition.
- Diffs, `cat` and magit show the raw text. Only buffers with `valign-mode` on are aligned.

**Probe.** To check alignment in a live Emacs, measure where each `|` is drawn. With valign on, every row of a table reports the same x positions. With it off (`valign-mode -1`), the rows of a minimal table differ.
```elisp
(save-excursion
  (goto-char (point-min))
  (let (rows)
    (while (re-search-forward "^|" nil t)
      (let ((eol (line-end-position)) xs)
        (goto-char (line-beginning-position))
        (while (search-forward "|" eol t)
          (push (car (posn-x-y (posn-at-point (1- (point))))) xs))
        (push (nreverse xs) rows))
      (forward-line 1))
    (nreverse rows)))
```
The buffer has to be shown in a window (`posn-at-point` returns nil otherwise). Call `(redisplay t)` first. On 2026-11-26, Emacs 31.1 pgtk, a minimal six-row gfm table gave `(0 503 995 1091)` on every row with valign on, and six different lists with it off. An org table gave the same x positions on every row (they start at 22 px because of `org-indent-mode`).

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
