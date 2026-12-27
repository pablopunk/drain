# Motion in drain

drain is CLI-inspired: monospace, one full-width list, no split view. Motion is there to show
*what just happened*, never to decorate. The list should feel like a terminal that happens to
be fluid.

## Principles

- **Fast.** Most moves take 90–180 ms. Nothing runs longer than 250 ms.
- **Never blocks input.** A key changes the state at once; only the drawing catches up. A second
  press retargets from wherever things are on screen. Nothing queues.
- **Motion explains state.** Rows leave the way they went (to the archive, on the right), come
  back the way they left, and new mail pushes the list down.
- **Direct manipulation is never eased.** Wheel, touchpad, scrollbar and drag follow the hand.
- **Reduce motion is respected.** Everything jumps to its final state.
- **Nothing moves, nothing runs.** No frames are drawn once the last move lands.

## Moments

| Moment | What moves | Time, curve |
| --- | --- | --- |
| Cursor `j` `k` `g` `G` | highlight glides; the list scrolls with it | 110 ms, cubic out |
| Select | checkbox pops; fill sweeps in from the left | 140 ms, `BackOut` / cubic out |
| Archive | row slides right and fades, rows below close up; bulk staggers 12 ms a row | 180 ms (+60 ms at most): slide cubic in, close cubic out |
| Undo, new mail | the gap opens and the row slides back in | 180 ms, cubic out |
| `↑ N new` | row drops in from the top | 150 ms, cubic out |
| New mail lands | unread dot pulses once | 240 ms |
| Tab switch | underline slides to the tab; list slides in from that side | 180 ms spring / 150 ms cubic out |
| Open / close | the reader rises from the row; the list returns from the left | 160 ms / 130 ms, cubic out |
| Help, first load | fades up | 120 ms, cubic out |
| Footer note, counter | slide into place | 130 ms / 120 ms, cubic out |
| AI tag arrives | fades in | 180 ms, cubic out |
| Theme switch | colors crossfade | 220 ms, smoothstep |
| Inbox zero | the icon settles once, the words follow | 250 ms, `BackOut` |
| Syncing, loading, sorting | braille spinner | 80 ms a frame, only while working |

`motion`'s `snap` preset is deliberately not used: it covers most of the way in the first two
frames, so at these lengths a move reads as a jump.

## Reduce motion

`DRAIN_REDUCE_MOTION=1` turns motion off, `DRAIN_REDUCE_MOTION=0` forces it on. Without it,
drain follows the system: GNOME's `enable-animations`, Hyprland's `animations:enabled`, or
macOS's Reduce motion. The spinner stays still, as a plain `…`.

## Left out on purpose

- Rolling digit counters, typewriter toasts, confetti: decoration.
- Staggering the list in on open: it delays reading.
- Easing the wheel or touchpad: it feels like lag.
- Animating deselect and hover: they are the hand moving on, and should be gone at once.
- Bouncy springs on anything but the checkbox and the inbox-zero icon.

## How it works

`anim.blood` holds the state: tweens stamped with the frame clock, and which rows are leaving or
arriving. `on` and `apply_event` snapshot the list before a message and `observe` the difference,
so features added later animate without extra code. `draw` only reads it. While anything is
moving, one `View.spring` keeps frames coming at the display's rate and stops when the last move
lands; theme fades and the spinner are paced by the window loop.
