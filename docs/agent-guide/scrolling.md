# Scrolling

## Profiles

`cm/apply-scrolling-profile` (init.el, *Smooth scrolling*) sets the scrolling
variables from `cm/mouse-profile`, which each machine sets in its untracked
`local-settings.el`. `C-c T m` toggles the profile for the session.

| Setting | `wheel` (default) | `trackpad` |
|---|---|---|
| `pixel-scroll-precision-mode` | off: whole lines through `mwheel-scroll`, fast spins coalesced | on |
| `pixel-scroll-precision-interpolate-mice` | (unused) | t |
| `mouse-wheel-flip-direction` | nil | `(featurep 'x)`: t in the X11 build, nil in pgtk |

Both: one line per wheel notch, tilt scrolling on, `S-wheel` scrolls
horizontally. In `trackpad`, momentum and interpolated PgUp/PgDn are off.
Momentum is off on Jim's word (2026-12-07): on the laptop's touchpad it "doesn't
work" and the coasting induces motion sickness. Pixel scrolling is off in
`wheel` on Jim's word too (2026-12-07): the desktop's mouse should scroll by
whole lines. `pixel-scroll-precision-mode` sets `mwheel-coalesce-scroll-events`
to the opposite of itself, so turning it off also restores coalescing.

The desktop (`godlike-omarchy`, a mouse, `emacs-wayland`, no
`local-settings.el`) uses `wheel`. The laptop
(`nomad-omarchy`, Omarchy on Hyprland, a touchpad) sets
`(setq cm/mouse-profile 'trackpad)` in `local-settings.el` and runs the
`emacs-wayland` (pgtk) package since 2026-12-07; it ran an X11 (GTK3) build
under XWayland before.

## The horizontal direction trap

With `mouse-wheel-flip-direction` nil, `wheel-right` runs `scroll-right`, which
moves the *text* right, and `wheel-left` moves it left. Which event a swipe
produces depends on the build. The laptop's touchpad has `natural_scroll = true`
in Hyprland (`~/.config/hypr/input.lua`, managed by omarchy-tweaks), and a
two-finger swipe to the left arrives as:

| Build | Event | Flip needed to move the text left |
|---|---|---|
| X11 (GTK3, XInput2) under XWayland | `wheel-right` | t |
| pgtk (`emacs-wayland`) | `wheel-left` | nil |

Both rows are measured, not inferred: the X11 row from Jim's swipe after the
flip went on, the pgtk row from a recorder that logged the first events of a
left swipe. Vertical scrolling has no such inversion in either build.

How it bit (2026-12-07), twice. First `local-settings.el` had had the
`trackpad` line commented out since April 2026, so the laptop ran `wheel` and
the X11 build scrolled horizontally against the fingers once natural scrolling
was turned back on after the Omarchy install. Then the switch to the pgtk build
reversed the event, and the profile's unconditional flip made it wrong again.

To check a profile's direction without a touchpad, extract the defun in batch,
start the window at a non-zero hscroll, and send the event the running build
produces:
``(mwheel-scroll `(,(if (featurep 'x) 'wheel-right 'wheel-left) (,(selected-window) 1 (0 . 0) 0)))``.
Under `trackpad` the hscroll must grow (10 → 11).

## Jank: garbage collection, not smoothing

Under the pgtk build the touchpad reaches Emacs as device
`6:Wayland Finger Scrolling`, class `touchpad`, so no event takes the
interpolation path. (Inferred, not measured: the X11 build's `x-device-class`
classifies by name, and XWayland's virtual pointer, `xwayland-pointer:NN` by its
usual naming, matches "pointer". If so, under XWayland a touchpad counts as a
mouse and `interpolate-mice` animates every event, which fits the lag Jim saw
there.) What remained under pgtk was jumps.

Measured in the live Emacs (2560x1600 at 165 Hz, a 6.1 ms frame; the touchpad
sends an event every 7–8 ms): a pixel-scroll step plus redisplay costs about
5 ms, but a step that runs a GC costs 35–52 ms, because a full GC takes about
38 ms. Pixel scrolling allocates about 145 KB per event, so the old 8 MB
threshold collected every 0.4 s of scrolling. While input is pending Emacs
skips redisplay, so after a pause the queued events are handled at once and the
text jumps.

`early-init.el` now sets a 100 MB threshold after startup and runs
`(garbage-collect-maybe 10)` after 1 s idle, which collects only when 10 MB has
built up. A GC's pause scales with the live heap, not the garbage, so a higher
threshold means fewer pauses, not longer ones. A continuous scroll of several
seconds can still meet one; Jim, after the 100 MB test: "much improved.
Workable."

The recorder used for this lived in the session scratchpad: `:around` advice on
`pixel-scroll-precision` and `mwheel-scroll` logging each event's type, pixel
delta, `last-event-device`, `device-class`, `posn-timestamp`, wall time, handler
time and `gcs-done`. Compare event-time gaps with handling gaps: when handling
falls behind the event times, Emacs is the bottleneck. Note that click counts
turn most events into `double-wheel-*` and `triple-wheel-*`, so group by the
base type.
