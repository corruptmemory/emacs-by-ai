# Odin

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

## Which odin and ols

A project pins both in its `mise.toml`, matching the two releases (Jim,
2026-12-17), and `global-mise-mode` gives its buffers those versions, so eglot
starts the pinned `ols` (see [mise](mise.md)). Outside such a project Emacs runs
what the session's PATH has. The checkouts in `~/projects/ols` and
`~/projects/Odin` are not used; keep them off PATH.

```toml
[tools]
odin = "dev-2026-12"
ols = "dev-2026-12"
```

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
