"""Tests for build_food_catalog.py on a small made-up export.

Run: cd Tools && python3 -m unittest test_build_food_catalog -v
"""
import pathlib
import sqlite3
import tempfile
import unittest

import build_food_catalog as b


def row(**values):
    base = dict(code="7610000000001", name="Testmilch", brand="Marke, Zweite", countries="en:switzerland", kcal="64",
                fat="3.6", carb="4.8", prot="3.3", category="en:milks", scans="10", quantity="1 l")
    base.update(values)
    return "\t".join(base.get(key, "") for key in b.COLUMNS) + "\n"


def build(rows, basics=(), minimum=0):
    header = "\t".join(b.COLUMNS.values()) + "\n"
    with tempfile.TemporaryDirectory() as folder:
        out = pathlib.Path(folder) / "foods.sqlite"
        b.build(iter([header, *rows]), list(basics), out, minimum)
        db = sqlite3.connect(out)
        foods = db.execute("SELECT code, name, brand, kcal, portion, liquid FROM food ORDER BY id").fetchall()
        found = [r[0] for r in db.execute("SELECT rowid FROM foodSearch WHERE foodSearch MATCH '\"test\"*'")]
        db.close()
    return foods, found


class FoodCatalog(unittest.TestCase):
    def test_keeps_a_plausible_product_and_finds_it(self):
        foods, found = build([row()])
        self.assertEqual(foods, [(7610000000001, "Testmilch", "Marke", 64.0, None, 1)])
        self.assertEqual(found, [1])

    def test_drops_what_cannot_be_right_or_is_not_sold_here(self):
        bad = [row(kcal="640"), row(kcal="5", fat="60"), row(prot=""), row(fat="99", carb="50"),
               row(countries="en:france"), row(name=" "), row(code="abc")]
        self.assertEqual(build(bad)[0], [])

    def test_energy_falls_back_to_kilojoules(self):
        self.assertEqual(build([row(kcal="", kj="267.776")])[0][0][3], 64.0)

    def test_order_is_basics_then_scans_with_swiss_products_ahead(self):
        rows = [row(code="1000001", name="Test D", countries="en:germany", scans="40"),
                row(code="1000002", name="Test C", scans="10"),
                row(code="1000003", name="Test E", countries="en:germany", scans="60")]
        rows += [row(code="", name="", countries="en:france", category="en:x", kcal=str(k)) for k in range(60, 69)]
        foods, _ = build(rows, [({"en:x"}, "Basis, roh", "Portion", 70.0, 2.0)])
        self.assertEqual([f[1] for f in foods], ["Basis, roh", "Basis, gekocht", "Test E", "Test C", "Test D"])
        self.assertEqual([f[3] for f in foods[:2]], [64.0, 32.0])

    def test_same_barcode_with_and_without_leading_zero_is_one_product(self):
        self.assertEqual(len(build([row(code="0012345678905"), row(code="012345678905", scans="20")])[0]), 1)

    def test_too_few_products_stop_the_build(self):
        with self.assertRaises(SystemExit):
            build([row()], minimum=2)


if __name__ == "__main__":
    unittest.main()
