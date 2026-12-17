# Ruby / Rails

> Moved verbatim from `CLAUDE.md` on 2026-11-26. The agent-guide table in `CLAUDE.md` routes here.

## Ruby / Rails

Added 2026-08-23 (interview refresh). Major mode is built-in **`ruby-ts-mode`**
(tree-sitter; grammar auto-installs on demand). The `init.el` block sits in the
language-configs section right after Haskell; the eglot wiring lives in the
eglot `use-package` form (`ruby-ts-mode` in the `eglot-ensure` hook list + an
explicit `eglot-server-programs` entry).

**LSP — Shopify `ruby-lsp`** (not Solargraph). It is a **gem, not an Emacs
package**: install once with `gem install ruby-lsp` (installed here under mise
Ruby 3.4.x → resolvable at `~/.local/share/mise/installs/ruby/3/bin/ruby-lsp`,
which is on `PATH`, so a shell-launched Emacs finds it via `executable-find`).
On first run in a project ruby-lsp bootstraps a per-project **"composed bundle"**
(`.ruby-lsp/`) that layers the server + addons on top of the app's real gems —
so you do **not** add ruby-lsp to the app's `Gemfile`.

- **The eglot entry is explicit on purpose.** Eglot 30.2 already ships a *smart*
  ruby contact that auto-detects `ruby-lsp` (with a solargraph fallback), but it
  `completing-read`-prompts when **both** are on `PATH`. The prepended
  `'((ruby-ts-mode ruby-mode) . ("ruby-lsp"))` entry forces ruby-lsp
  deterministically (add-to-list prepends → first match wins).

**Rails intelligence — the `ruby-lsp-rails` addon.** Add `gem "ruby-lsp-rails"`
to the Rails app's `Gemfile` (`:development` group) and `bundle install`;
ruby-lsp auto-detects and loads it. It **boots the app in the background** to
answer against the real runtime: hover-shows-ActiveRecord-schema/columns,
go-to-definition across associations/callbacks/framework methods, jump-to/run
migrations, view routes. This is the modern replacement for both
`projectile-rails`' filename-guess navigation and old robe-style introspection.

**Supporting packages** (in the `;;;; Ruby / Rails.` block; straight-installed):

- **`inf-ruby`** — IRB/Pry REPL and `rails console` as an inferior process;
  `inf-ruby-minor-mode` hooked into `ruby-ts-mode` (send-to-REPL: `C-c C-s`
  start, `C-c C-z` switch, `C-c C-r` region, `C-x C-e` eval). `inf-ruby-switch-setup`
  (in `:config`) makes a compilation/test buffer drop into an interactive REPL on
  a `binding.pry` / `binding.irb` / debugger breakpoint.
- **`rspec-mode`** — hooked into `ruby-ts-mode`; `C-c ,` prefix (`v` verify file,
  `s` single example, `r` rerun, `a` verify all, `t` toggle spec↔impl). Spring
  (Rails' preloader) disabled (`rspec-use-spring-when-possible nil`) — it caches
  code between runs and is a classic "why is my test stale?" trap.
- **`web-mode`** — ERB view templates, scoped to `\\.erb\\'` **only** so it never
  competes with our other HTML handling; 2-space indent (Rails convention),
  auto-pairing deferred to the global `electric-pair-mode`.

**Why there is NO `auto-mode-alist` block** (and don't add one): unlike the
CMake basename gotcha, Ruby needs no manual file associations. The built-in
`ruby-mode` autoload registers the full set — an `:ext` regex covering
`.rb .ru .rake .thor .jbuilder .rabl .gemspec .podspec` plus **path-anchored**
basenames `Gemfile Rakefile Capfile Thorfile Puppetfile Berksfile Brewfile
Vagrantfile Guardfile Podfile` — and `treesit-enabled-modes` remaps `ruby-mode`
→ `ruby-ts-mode`, so every one of those lands in `ruby-ts-mode`. (When
treesit-auto still owned this, its ruby recipe registered the same set; retiring
it lost nothing — verified that `/path/Gemfile`, `/path/Rakefile`, `.rake`,
`.gemspec`, `.ru`, `.rb` all resolve to `ruby-ts-mode`.) The basenames are
path-anchored (`/Gemfile\'`), so a full `buffer-file-name` matches even though a
bare `"Gemfile"` string would not — and they have no extension for a generic
rule to steal. A manual block would be dead config.

**Ruby toolchain is mise** (not rbenv/chruby), and the environment is handled by
the **`mise` Emacs package** (`global-mise-mode`; our fork of `eki3z/mise.el`,
see [mise](mise.md)), wired in the PATH/exec-path area of `init.el` — see the
`;;;; mise` block there. It is
envrc-style: it runs `mise env` per directory and sets **buffer-local**
`exec-path`/`process-environment`, so eglot starts `ruby-lsp` under **that
project's** Ruby — correct regardless of how Emacs was launched (shell *or*
GUI/WM, no login shell required) and even with multiple projects pinned to
different Ruby versions open at once. Its `inheritenv` dependency makes
temp-buffer subprocess spawns inherit the buffer-local env, which is what lets
eglot pick up the right binary. No `rbenv.el`/`chruby.el` needed; mise covers it.
(Before mise.el, correctness relied on launching Emacs from a shell where the
project's Ruby was already active via `mise activate` — fine for the
ephemeral-one-project-per-terminal habit, but silently wrong under a shell-less
GUI launch. `mise activate` is a *shell* hook and cannot help Emacs; the Emacs
package is the real fix.)

**Deliberately NOT wired:** `projectile-rails` (hard-depends on projectile;
this config is `project.el` — ruby-lsp-rails navigation + `consult`/
`project-find-file` + the `C-c w` multi-root grep cover it); `robe` (superseded
by LSP, can conflict); Sorbet/Steep/TypeProf (type-checkers, niche);
`enh-ruby-mode` (superseded by `ruby-ts-mode`). `bundler.el`/`rake.el` are
reasonable nice-to-haves left out of the initial setup.
