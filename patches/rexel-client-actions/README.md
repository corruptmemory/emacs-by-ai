# rexel client actions

These patches add client actions to rexel: a client label in the hello, declared actions, answers to `client.perform`, and `rexel-request-in-session`. The agent links (`cm-agent-link.el`) need them. They apply to rexel `da3f456` on its `main` branch.

straight keeps rexel's clone in `straight/repos/rexel`, which this repo ignores, so these files are the copy that travels with the config. To put them on a fresh clone:

```sh
cd ~/.config/emacs/straight/repos/rexel
git switch -c client-actions da3f456
git am ~/.config/emacs/patches/rexel-client-actions/*.patch
```

Then rebuild rexel (`M-x straight-rebuild-package RET rexel`) and restart Emacs.

They stay here until straight's recipe points at a fork carrying them, or upstream merges them.
