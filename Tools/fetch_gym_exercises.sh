#!/bin/bash
# Sunset Gym fork: puts the exercise data and pictures into StrandiOS/SunsetGym/Uebungen before the app is
# built. They come from the RepDB free tier (https://repdb.co), which allows use inside an app with a
# visible credit but not republishing the dataset, so they are fetched here and never committed.
set -euo pipefail
COMMIT=b4b592fcb22bd74cb78ec177bd6ba670049b7f36
cd "$(dirname "$0")/.."
OUT=StrandiOS/SunsetGym/Uebungen
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
git init -q "$TMP"
git -C "$TMP" fetch -q --depth 1 https://github.com/sergei-argutin/exercise-dataset.git "$COMMIT"
git -C "$TMP" checkout -q FETCH_HEAD
mkdir -p "$OUT" && rm -f "$OUT"/*.webp "$OUT"/uebungen.json
python3 - "$TMP" "$OUT" <<'PY'
import json, pathlib, re, shutil, sys
src, out = map(pathlib.Path, sys.argv[1:])
swiss = lambda s: s.replace("ß", "ss")
# Equipment in the few groups the game filters by. Every machine falls into "maschine".
GEAR = {**dict.fromkeys(["dumbbell"], "kurz"), **dict.fromkeys(["barbell", "ez_bar", "trap_bar"], "lang"),
        "cable": "kabel", "kettlebell": "kettle",
        **dict.fromkeys(["pull_up_bar", "dip_station", "flat_bench", "plyo_box", "rings", "climbing_rope", None], "koerper"),
        **dict.fromkeys(["resistance_band", "loop_band", "suspension_trainer", "bosu_ball", "stability_ball", "plates",
                         "battle_rope", "ab_wheel", "jump_rope", "medicine_ball", "slam_ball", "wall_ball", "sandbag",
                         "sled", "wrist_roller"], "klein")}
# The two pictures of an exercise are not drawn to one frame, so the whole figure would jump. This moves the second
# onto the first: [x %, y %, scale, zoom for both], measured once for the pinned COMMIT.
align = json.loads(pathlib.Path("Tools/gym_picture_align.json").read_text())
rows = []
for e in json.loads((src / "exercises.json").read_text())["exercises"]:
    if not re.fullmatch(r"[a-z0-9-]+", e["id"]):
        raise SystemExit(f"unexpected id {e['id']!r}")
    pictures = e["images"]["flat"]
    for kind, path in pictures.items():
        shutil.copyfile(src / path, out / f"{e['id']}-{kind}.webp")
    rows.append({"id": e["id"], "n": swiss(e["name_de"]),
                 # English travels along unused, ready for a language switch in the game.
                 "en": {"n": e["name_en"], "d": e["instructions_en"], "t": e["tips_en"]},
                 "p": e.get("primary_muscles", []), "s": e.get("secondary_muscles", []),
                 "d": [swiss(s) for s in e["instructions_de"]], "t": [swiss(s) for s in e["tips_de"]], "c": e["category"],
                 "h": e.get("force_type") == "static", "k": e.get("mechanic") == "compound",
                 "g": GEAR.get(e.get("equipment"), "maschine"),
                 "i": sorted(pictures, reverse=True), **({"o": align[e["id"]]} if e["id"] in align else {})})
if len(rows) < 700:
    raise SystemExit(f"only {len(rows)} exercises")
(out / "uebungen.json").write_text(json.dumps(rows, ensure_ascii=False, separators=(",", ":")))
print(len(rows), "exercises,", len(list(out.glob("*.webp"))), "pictures")
PY
