"""Check that both editions name the expansion and the mods they were tested with as optional, and the enemy-AI mods as incompatible,
and say so. Factorio+ is optional on 2.1 and blocked on 2.0."""

from importlib.util import module_from_spec, spec_from_file_location
import json
from pathlib import Path
import unittest

from engines import ENGINES

ROOT = Path(__file__).resolve().parents[1]
spec = spec_from_file_location("publication_archives", ROOT / "qa/publication_archives.py")
archives = module_from_spec(spec)
spec.loader.exec_module(archives)

STATEMENT = ("Works on Nauvis with the base game, and with Space Age, Quality and Elevated Rails. Mods with enemies of their "
             "own are led, too: Armoured Biters, Bob's Enemies, Frost, Explosive and Toxic Biters, Arachnids and Proto-biters "
             "were tested. More than 70 other mods for industry, logistics, weapons and comfort were tested together with it, "
             "one by one. Mods with an enemy AI of their own stay blocked.")
# They only change what hostiles target or where expansion parties build.
NOT_BLOCKED = ("Biters_Ignore_Infrastructure", "WePlayPeaceInOurTime", "WePlayStayOffMyLawn")
EDITIONS = (("mod/info.json", "2.0"), ("packaging/Factorio-2.0.json", "2.0"), ("packaging/Factorio-2.1.json", "2.1"))


def manifest(path):
    return json.loads((ROOT / path).read_bytes())


class IncompatibilityTests(unittest.TestCase):
    def test_both_lists_name_51_distinct_enemy_ai_mods_and_only_2_0_factorio_plus(self):
        self.assertEqual(len(set(archives.ENEMY_AI)), 51)
        self.assertEqual(len(archives.ENEMY_AI), 51)
        self.assertEqual(archives.INCOMPATIBLE, {"2.0": archives.ENEMY_AI + ("factorioplus",), "2.1": archives.ENEMY_AI})
        self.assertFalse(set(NOT_BLOCKED) & set(archives.ENEMY_AI))

    def test_no_mod_is_named_twice(self):
        self.assertEqual(len(archives.ADAPTED), 20)
        for series, count in (("2.0", 9), ("2.1", 70)):
            with self.subTest(series):
                self.assertEqual(len(archives.TESTED[series]), count)
                named = archives.OFFICIAL[series] + archives.ADAPTED + archives.TESTED[series] + archives.INCOMPATIBLE[series]
                self.assertEqual(len(set(named)), len(named))

    def test_each_edition_declares_exactly_the_lists(self):
        for path, series in EDITIONS:
            with self.subTest(path):
                dependencies = manifest(path)["dependencies"]
                self.assertEqual(dependencies, [f"base >= {ENGINES[series].version}"] +
                                 [f"? {name}" for name in archives.OFFICIAL[series] + archives.ADAPTED + archives.TESTED[series]] +
                                 [f"! {name}" for name in archives.INCOMPATIBLE[series]])
                self.assertEqual([dep for dep in dependencies if any(name in dep for name in NOT_BLOCKED)], [])

    def test_the_game_and_the_manifests_say_so(self):
        shared = manifest("mod/info.json")
        for series in ("2.0", "2.1"):
            with self.subTest(series):
                self.assertIn(STATEMENT, {**shared, **manifest(f"packaging/Factorio-{series}.json")}["description"])
        # The game shows the locale description in place of the manifest's.
        locale = (ROOT / "mod/locale/en/enemy-director.cfg").read_text(encoding="utf-8").splitlines()
        shown = locale[locale.index("[mod-description]") + 1]
        self.assertIn(STATEMENT, shown)
        self.assertNotIn("Recommended with", shown)


if __name__ == "__main__":
    unittest.main()
