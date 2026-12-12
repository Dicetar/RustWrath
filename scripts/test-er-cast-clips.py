"""Checks the clip and row tables of er-skill-arts.py, without reading the game's files.

    python scripts/test-er-cast-clips.py

Needs the donor (ER_DONOR) and its unpacked files (ER_FILES), as er-skill-arts.py itself does.
"""
import importlib.util
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
# Importing the donor leaves no cache files in its folder.
sys.dont_write_bytecode = True


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


CLIPS = {
    401: (45000, 45010, 45020, 45030),
    402: (45000, 45010, 45011, 45021, 45031),
    417: (45000, 45010, 45011),
    429: (45000, 45010, 45011),
    436: (45000, 45010, 45011),
    431: (45000, 45010),
    434: (45000, 45011, 45012),
    407: (45010, 45011, 45012),
    44: (36000, 36010, 36011, 36020),
    51: (36000, 36010, 36011, 36020),
    46: (37000, 37010, 37020, 37030, 37040),
}
STANCE = (0, 20000, 20001, 20002, 20003, 20100, 20101, 20102, 20103, 20200, 22100, 22101, 22102, 22103)


class Tables(unittest.TestCase):
    def test_the_tables_hold_every_clip(self):
        arts = load(HERE / "er-skill-arts.py", "er_skill_arts")
        baked = set(arts.CAST_CLIPS)
        for file, ids in {**CLIPS, 14: STANCE, 16: STANCE}.items():
            for anim in ids:
                self.assertIn(("a%02d" % file, anim), baked)
        steps = arts.CAST_STEPS
        self.assertEqual(steps[(401, 2)], 45020)
        self.assertEqual(steps[(402, 3)], 45031)
        self.assertEqual(steps[(417, 1)], 45011)
        self.assertEqual(steps[(417, 10)], 45010)
        self.assertNotIn((401, 10), steps)
        # Every row's clip is baked too.
        for (file, _step), anim in steps.items():
            self.assertIn(("a%d" % file, anim), baked)


if __name__ == "__main__":
    unittest.main()
