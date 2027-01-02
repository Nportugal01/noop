# Values from the app

The app hands over sleep, steps, recovery, weight, workouts and the protein of the food diary. The game fills the day with them and keeps what the wearer typed.

## Sub-features

- Automatic daily values, marked in `auto`
- Protein goal and protein from the food diary
- Weight from the scale

## How to get to it (user POV)

It runs when the tab opens and when new data arrives. The values show under "Mein Tag".

## Driving it with drive.js

```bash
.claude/skills/verify-gym/drive.js wait:2 saved:days go:tag 'text:#d-pg' 'expect:#d-pg~150 g' shot:day
```

Proof: today has sleep, steps and `protein: true`, the goal is the diary's 150 g, and the earlier days are unchanged.

## Gotchas

- A new field needs three places: `Payload` in `SunsetGymView.swift`, `N.convert` in the page, and the `noop` answer in `Tools/gym_page.js`.
- `start()` runs in the middle of the script. A `let` or `const` that the first drawing reads must stand above it, or the whole tab stays dead. That happened with `foodGoal`.
