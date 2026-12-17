# mise

`global-mise-mode` gives each buffer the environment mise resolves for its
folder: `exec-path`, `PATH` and the `[env]` variables of a `mise.toml`. Why
that beats inheriting a shell's PATH is in the `;;;; mise` block of `init.el`
and in [ruby](ruby.md).

## The fork

The package is [corruptmemory/mise.el](https://github.com/corruptmemory/mise.el),
our fork of [eki3z/mise.el](https://github.com/eki3z/mise.el), since 2026-12-17.

| Branch | Holds |
|---|---|
| `master` | Upstream, unchanged (`gh repo sync corruptmemory/mise.el`) |
| `emacs-again` | What this config runs: upstream plus our changes |

- A change meant for upstream starts on a branch of its own from `master`,
  goes there as a PR, and is merged into `emacs-again`.
- `emacs-again` began with upstream's open PRs
  [#25](https://github.com/eki3z/mise.el/pull/25) and
  [#26](https://github.com/eki3z/mise.el/pull/26), by Christian Tietze: one
  `mise config ls` per update instead of three, and the `experimental` setting
  checked once per session. Once upstream has them and nothing of ours is left,
  the recipe in `init.el` can go back to plain `mise`.
- straight never updates the clone by itself. After a push, run
  `git pull --ff-only` in `straight/repos/mise.el` on each machine and restart
  Emacs.

## What it costs

Measured on the laptop on 2026-12-17 in a bare Emacs, for each file opened in a
folder whose environment was already cached:

| Version | mise processes | Time |
|---|---|---|
| Without `global-mise-mode` | 0 | 1 ms |
| Upstream `849c44b` | 10 | 80 ms |
| `emacs-again` `79a4b83` | 4 | 34 ms |

The mode turns on twice for a file, so every call counts double.

## Limits

- **A folder before mise's shims on PATH beats a project's pin.** mise puts the
  pinned tools first only when its shims folder is not on PATH; otherwise they
  go where that folder is. On both Linux machines the session's PATH has it, so
  a tool in `~/.local/bin`, `~/.cargo/bin` or `~/go/bin` wins whatever a
  `mise.toml` says, and one in `/usr/bin` loses. Don't put a folder with a tool
  that projects pin into the PATH block of `init.el`: until 2026-12-17 it held
  `~/projects/Odin` and `~/projects/ols`, whose old builds beat every pin.
- **An edited `mise.toml` does not reach open buffers.** New buffers get it;
  `M-x mise-update-dir` updates the others. Restart a language server after
  that.
- A buffer's `exec-path` is rebuilt from `PATH` alone, so folders only in
  `exec-path` are lost there: Emacs's own program folder, and anything added
  without `setenv` ([#22](https://github.com/eki3z/mise.el/issues/22)).
- `setenv` in a managed buffer changes that buffer only
  ([#19](https://github.com/eki3z/mise.el/issues/19)).
- Remote (TRAMP) buffers are skipped.
- It turns mise's `experimental` setting on in the global config when it is
  off. Ours has it on.
- Off on Windows until tried there: [windows](windows.md), "mise".

## mise.toml files

`cm/mise-maybe-eglot` (TOML block of `init.el`) starts `mise lsp` in mise's own
config files (`cm/mise-config-regexp`): diagnostics for unknown keys and tasks,
completion of tool names, hover. The server entry is buffer-local, because
eglot's own server for TOML is tombi and other TOML files get no server
automatically. The server only parses the file, so an untrusted one is safe to
open. It needs mise 2026.10.18 or later.

mise tasks have no support here: `mise-tasks` on MELPA runs them through
`compile`, and is worth a look once a project defines some.
