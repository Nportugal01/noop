# Workout and pulse check

A set gives XP only when the pulse rises. The result of the last set stands large on the screen during the rest.

## Sub-features

- Start a plan, start and finish a set, rest timer
- Result card: counts, does not count, still unclear, waiting for the pulse
- End of the workout with XP, and the entry in the game day

## How to get to it (user POV)

Home, "Training", then the plan's start button. "Satz starten", "Satz fertig", and "Training beenden" at the bottom.

## Driving it with drive.js

A set that counts, then one at a resting pulse:

```bash
.claude/skills/verify-gym/drive.js go:training 'tap:[data-g="start:a"]' pulse:90 wait:30 \
  'tap:[data-g="set"]' wait:10 pulse:115 wait:30 'tap:[data-g="stop"]' wait:3 'expect:#l-v~Satz zählt' shot:counts \
  pulse:64 wait:120 'tap:[data-g="set"]' wait:40 'tap:[data-g="stop"]' wait:3 'expect:#l-v~wird geprüft' wait:36 'expect:#l-v~Satz zählt nicht' shot:no-effort \
  'tap:[data-g="end"]' 'tap:[data-g="end"]' wait:2 'expect:#lauf-in~1 von 2' saved:gym.ses.last.sets shot:end
```

Proof: the card changes as expected, the last session holds one set with `v: "ok"` and one with `v: "puls"`.

## Gotchas

- A rise is confirmed at once. A "no" takes about 35 seconds after the set.
- "Satz zählt" is also the beginning of "Satz zählt nicht". Check the screenshot or `saved:`.
- "Training beenden" wants a second tap while planned sets are still open.
- The saved game contains one old set that passed without a pulse rise. The page checks it again at the start.
