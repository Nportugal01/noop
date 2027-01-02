#!/bin/bash
# Ernährung: downloads the current Open Food Facts export (about 1.6 GB, streamed, not stored) and writes
# the catalog the app bundles to StrandiOS/Food/Katalog. Open Food Facts data, Open Database License 1.0.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=StrandiOS/Food/Katalog/lebensmittel.sqlite
curl -fsSL --retry 3 https://openfoodfacts-ds.s3.eu-west-3.amazonaws.com/en.openfoodfacts.org.products.csv.gz |
  python3 Tools/build_food_catalog.py - "$OUT.part"
mv "$OUT.part" "$OUT"
