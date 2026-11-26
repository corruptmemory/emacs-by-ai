# Prose tools: dictionary, markdown preview

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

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
