# Python

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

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
