# Scrolling

## Profiles

`cm/apply-scrolling-profile` (init.el, *Smooth scrolling*) sets the scrolling
variables from `cm/mouse-profile`, which each machine sets in its untracked
`local-settings.el`. `C-c T m` toggles the profile for the session.

| Setting | `wheel` (default) | `trackpad` |
|---|---|---|
| `pixel-scroll-precision-use-momentum` | nil | t |
| `pixel-scroll-precision-interpolate-mice` | nil | t |
| `mouse-wheel-flip-direction` | nil | t |

Everything else is the same in both: `pixel-scroll-precision-mode` on,
interpolated PgUp/PgDn off, tilt scrolling on, `S-wheel` scrolls horizontally.

The desktop (`godlike-omarchy`, a mouse) uses `wheel`. The laptop
(`nomad-omarchy`, Omarchy on Hyprland, a touchpad) must set
`(setq cm/mouse-profile 'trackpad)` in `local-settings.el`.

## The horizontal direction trap

Emacs's default horizontal direction is the reverse of X11's and Wayland's. With
`mouse-wheel-flip-direction` nil, `wheel-right` runs `scroll-right`, which moves
the *text* right. Every other app treats "scroll right" as moving the *view*
right, so the text moves left.

The laptop's touchpad has `natural_scroll = true` in Hyprland
(`~/.config/hypr/input.lua`, managed by omarchy-tweaks). A two-finger swipe to
the left therefore arrives as "scroll right": `wheel-right` in Emacs, which is
an X11 build running under XWayland. Only the flip makes that move the text left,
with the fingers. Vertical scrolling has no such inversion, so it is right
either way.

How it bit (2026-12-07): `local-settings.el` had the `trackpad` line commented
out since April 2026, so the laptop ran `wheel`. Until 2026-12-06 evening the
fresh Omarchy install had `natural_scroll = false`, and the unflipped default
happened to look right horizontally. Turning natural scrolling back on fixed
vertical in every app and made Emacs alone scroll horizontally against the
fingers.

To check a profile's direction without a touchpad, extract the defun in batch,
start the window at a non-zero hscroll, and send a synthetic event:
``(mwheel-scroll `(wheel-right (,(selected-window) 1 (0 . 0) 0)))``. Under
`trackpad` the hscroll must grow (10 → 11); under `wheel` it shrinks (10 → 9).
