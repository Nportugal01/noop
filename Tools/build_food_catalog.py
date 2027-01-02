#!/usr/bin/env python3
"""Builds the offline food catalog of the "Ernährung" screen from the Open Food Facts export.

Reads the gzipped CSV export (path as first argument, "-" for stdin) and writes one SQLite file with
- every product sold in Switzerland, Germany or Austria that has complete and plausible values, and
- basic foods (Tools/foods/basics.tsv), whose values are the median of all products in their category.

Row ids are the search order: basic foods first, then products by how often they are scanned, where a scan
of a product sold in Switzerland counts five times (the one wearer of this fork shops there). The app
therefore sorts by rowid, which the full-text index returns without an extra sort.

Data: Open Food Facts (https://openfoodfacts.org), Open Database License 1.0. The catalog this writes is a
derived database and stays under the same license.
"""
import argparse, collections, gzip, pathlib, sqlite3, statistics, sys

COLUMNS = {"code": "code", "name": "product_name", "brand": "brands", "countries": "countries_tags",
           "serving": "serving_quantity", "category": "main_category", "scans": "unique_scans_n",
           "kcal": "energy-kcal_100g", "kj": "energy-kj_100g", "fat": "fat_100g", "sat": "saturated-fat_100g",
           "carb": "carbohydrates_100g", "sugar": "sugars_100g", "fiber": "fiber_100g", "prot": "proteins_100g",
           "salt": "salt_100g", "alcohol": "alcohol_100g", "quantity": "quantity"}
COUNTRIES = {"en:switzerland", "en:germany", "en:austria"}
LIQUID_PORTIONS = {"Glas", "Stange"}


def number(text):
    try:
        value = float(text)
    except ValueError:
        return None
    return value if 0 <= value < 1e6 else None


def nutrients(r, at):
    """(kcal, protein, carbs, fat, sugar, saturated, fiber, salt) per 100 g, or None when incomplete or
    impossible. Energy has to fit the macros: a label typed in wrongly is worse than a missing product."""
    kcal = number(r[at["kcal"]])
    if kcal is None:
        kj = number(r[at["kj"]])
        kcal = kj / 4.184 if kj is not None else None
    p, c, f = (number(r[at[k]]) for k in ("prot", "carb", "fat"))
    if None in (kcal, p, c, f) or kcal > 930 or p + c + f > 105:
        return None
    sugar, sat, fiber, salt = (number(r[at[k]]) for k in ("sugar", "sat", "fiber", "salt"))
    sugar = None if sugar is not None and sugar > c + 1 else sugar
    sat = None if sat is not None and sat > f + 1 else sat
    fiber = None if fiber is not None and fiber > 100 else fiber
    salt = None if salt is not None and salt > 100 else salt
    # Alcohol adds energy the macros do not show; sugar alcohols and some fibre counts take some away.
    most = 4 * p + 4 * c + 9 * f + 2 * (fiber or 0) + 7 * (number(r[at["alcohol"]]) or 0)
    least = 4 * p + 9 * f
    if kcal > most * 1.25 + 30 or kcal < least * 0.75 - 30 or (c < 60 and kcal < most * 0.6 - 30):
        return None
    return kcal, p, c, f, sugar, sat, fiber, salt


def clean(text, limit):
    return " ".join(text.replace("&quot;", '"').replace("&amp;", "&").split())[:limit].replace("ß", "ss")


def read_basics(path):
    for line in path.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            tags, name, portion, grams, *gain = line.split("\t")
            yield {t if ":" in t else "en:" + t for t in tags.split(",")}, name, portion, float(grams), float(gain[0]) if gain else None


def build(lines, basics, out, minimum):
    header = next(lines).rstrip("\n").split("\t")
    at = {key: header.index(column) for key, column in COLUMNS.items()}
    width = max(at.values()) + 1
    wanted = {tag for tags, *_ in basics for tag in tags}
    samples, products, counts = collections.defaultdict(list), {}, collections.Counter()
    for line in lines:
        counts["read"] += 1
        r = line.rstrip("\n").split("\t")
        if len(r) < width:
            continue
        sold = r[at["countries"]].split(",")
        here = not COUNTRIES.isdisjoint(sold)
        category = r[at["category"]]
        if not here and category not in wanted:
            continue
        values = nutrients(r, at)
        if here:
            counts["in countries"] += 1
        if values is None:
            counts["in countries, incomplete or implausible"] += here
            continue
        if category in wanted:
            samples[category].append(values)
        name = clean(r[at["name"]], 90)
        code = r[at["code"]]
        if not here or not name or not code.isdigit() or not 6 <= len(code) <= 14:
            continue
        serving = number(r[at["serving"]])
        quantity = r[at["quantity"]].lower()
        row = (name, clean(r[at["brand"]].split(",")[0], 40), *(None if v is None else round(v, 2) for v in values),
               serving if serving and 1 <= serving <= 1500 else None, None,
               int(quantity.rstrip(" .").endswith(("ml", "cl", "dl", "l")) and not quantity.endswith("stl")))
        scans = int(number(r[at["scans"]]) or 0) * (5 if "en:switzerland" in sold else 1)
        key = int(code)
        if key not in products or scans > products[key][0]:
            products[key] = (scans, row)

    rows = []
    for tags, name, portion, grams, gain in basics:
        pool = [v for t in tags for v in samples[t]]
        if len(pool) < 8:
            raise SystemExit(f"{name}: only {len(pool)} products in {sorted(tags)}")
        middle = []
        for i in range(8):
            known = [v[i] for v in pool if v[i] is not None]
            middle.append(round(statistics.median(known), 2) if len(known) >= 5 else None)
        liquid = int(portion in LIQUID_PORTIONS)
        rows.append((None, name, "", *middle, grams, portion, liquid))
        if gain:
            cooked = [None if v is None else round(v / gain, 2) for v in middle]
            rows.append((None, name.replace(", roh", "") + ", gekocht", "", *cooked, round(grams * gain / 10) * 10, portion, 0))
    counts["basic foods"] = len(rows)
    ordered = sorted(products.items(), key=lambda item: (-item[1][0], item[0]))
    rows += [(code, *row) for code, (_, row) in ordered]
    counts["products"] = len(ordered)
    if len(ordered) < minimum:
        raise SystemExit(f"only {len(ordered)} products, expected at least {minimum}")

    out.unlink(missing_ok=True)
    db = sqlite3.connect(out)
    db.executescript("""
        PRAGMA page_size = 4096;
        CREATE TABLE food (id INTEGER PRIMARY KEY, code INTEGER, name TEXT NOT NULL, brand TEXT NOT NULL,
            kcal REAL NOT NULL, protein REAL NOT NULL, carbs REAL NOT NULL, fat REAL NOT NULL,
            sugar REAL, saturated REAL, fiber REAL, salt REAL,
            portion REAL, portionName TEXT, liquid INTEGER NOT NULL);
        CREATE VIRTUAL TABLE foodSearch USING fts5(name, brand, content='', detail=none, columnsize=0,
            prefix='2 3', tokenize="unicode61 remove_diacritics 2");
        CREATE TABLE info (key TEXT PRIMARY KEY, value TEXT NOT NULL);
    """)
    db.executemany("INSERT INTO food VALUES (NULL,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", rows)
    db.execute("INSERT INTO foodSearch(rowid, name, brand) SELECT id, name, brand FROM food")
    db.execute("INSERT INTO foodSearch(foodSearch) VALUES ('optimize')")
    db.execute("CREATE UNIQUE INDEX foodCode ON food(code) WHERE code IS NOT NULL")
    db.executemany("INSERT INTO info VALUES (?,?)", [("products", str(len(ordered))), ("basics", str(counts["basic foods"]))])
    db.commit()
    db.execute("VACUUM")
    db.close()
    return counts


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("csv")
    ap.add_argument("out", type=pathlib.Path)
    ap.add_argument("--minimum", type=int, default=200_000, help="fail below this many products")
    args = ap.parse_args()
    basics = list(read_basics(pathlib.Path(__file__).parent / "foods" / "basics.tsv"))
    source = sys.stdin.buffer if args.csv == "-" else open(args.csv, "rb")
    with gzip.open(source, "rt", encoding="utf-8", errors="replace", newline="\n") as lines:
        counts = build(lines, basics, args.out, args.minimum)
    for name, n in counts.items():
        print(f"{n:>9}  {name}")
    print(f"{args.out.stat().st_size / 1e6:9.1f}  MB")


if __name__ == "__main__":
    main()
