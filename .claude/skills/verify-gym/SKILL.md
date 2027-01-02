---
name: verify-gym
description: Drives the Sunset Gym game (the Gym tab of this fork's iPhone app, StrandiOS/SunsetGym/sunset-gym.html) in a browser the way the wearer uses it. Use before committing or reviewing any change to sunset-gym.html, GymTraining.swift, SunsetGymView.swift or the payload they exchange.
---

# Verify the Gym tab

The game is one HTML file. A mistake in it never fails the app build, so a green build proves nothing about the Gym tab. Drive the page.

Run everything from the repository root.

## Launch

There is no server. Each run opens its own browser with a saved game and a stand-in for the app (`Tools/gym_page.js`), so runs can go side by side.

- Playwright must resolve: `node -e "require('playwright')"`. In CI, `GYM_CHECK_CHANNEL=chrome` uses the installed Chrome.
- Real exercise pictures are optional: `bash Tools/fetch_gym_exercises.sh`. Never commit the fetched files. Without them every picture is a grey dot.

## Doctor

```bash
node Tools/gym_start_check.js
```

It opens the app and web versions, opens every screen, finishes one set and checks that the saved game survives. The release workflow runs the same check and publishes nothing when it fails. Fix a failure here before you drive anything.

## Drive

```bash
.claude/skills/verify-gym/drive.js [--out=DIR] [--page=FILE] [--web] [--width=360] STEP...
```

| Step | What it does |
|---|---|
| `go:VIEW` | taps the visible button that opens a screen: `training`, `werte`, `koerper`, `tag`, `boss`, `missionen`, `home` |
| `tap:SELECTOR` | taps an element; buttons of the training screens carry `data-g`, such as `[data-g="set"]` |
| `fill:SELECTOR=VALUE` | types a value and leaves the field |
| `pulse:N` | sets the live pulse |
| `wait:N` | lets N seconds pass on the page's clock, without waiting for real |
| `expect:SELECTOR~TEXT` | fails unless the element shows the text |
| `text:SELECTOR` | prints what is shown |
| `saved:PATH` | prints a part of the last saved game, such as `gym.run.sets.last` |
| `shot:NAME` | writes `NAME.png` |

A run fails on any script error and when the page scrolls sideways.

## Evidence

Screenshots go to `/tmp/verify-gym` or `--out`. Keep the printed steps too.

- Tap what the wearer taps. Do not call the page's functions.
- Check the saved game with `saved:` as well as the screen.
- Look at every screenshot. The run does not see overlaps or bad colours.
- Run at `--width=360` as well when the layout changed.
- Before a fix, show that the same steps fail on the old page: `git show COMMIT:StrandiOS/SunsetGym/sunset-gym.html > /tmp/old.html`, then `--page=/tmp/old.html`.

This proves nothing about the iPhone itself: the strap's pulse, Lock Screen, notifications and the way iOS paints the page need the real device. Say so in the report. One known case: a second picture layer stayed blank on the iPhone and never in a browser on Linux.

## Cleanup

The browser closes by itself. Delete `/tmp/verify-gym` once nobody needs the screenshots.

## Features

[features/README.md](features/README.md) lists what to drive.
