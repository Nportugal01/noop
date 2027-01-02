# Exercise library and pictures

Every exercise with a start and an end picture switches between the two.

## Sub-features

- Search, muscle and equipment filters, favourites
- Detail page with pictures, instructions and history

## How to get to it (user POV)

Home, "Training", "Übungen", then an exercise.

## Driving it with drive.js

```bash
.claude/skills/verify-gym/drive.js go:training go:ueb 'tap:[data-g="open:bench-press"]' wait:1 \
  'text:.pic b' shot:picture-1 wait:1 'text:.pic b' shot:picture-2
```

Proof: the label changes between "Anfang" and "Ende", and the two screenshots show different pictures. This needs the real pictures.

## Gotchas

- The stand-in knows two exercises. To check all 708, load `StrandiOS/SunsetGym/Uebungen/uebungen.json`.
- An exercise with one picture, such as `lat-pulldown` here, has no label and must not blink.
- With "reduce motion" both pictures stand side by side.
