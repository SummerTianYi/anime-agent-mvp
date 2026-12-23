"""Core must choose the small-memory math backends before they are loaded."""
from __future__ import annotations

import os
import subprocess
import sys
import unittest
from pathlib import Path

CORE = Path(__file__).resolve().parents[1]
PROBE = "import sys, os, agent_core; print(os.environ['OPENBLAS_NUM_THREADS'], os.environ['CT2_USE_MKL'], 'numpy' in sys.modules, 'ctranslate2' in sys.modules)"


def _probe(**extra: str) -> list[str]:
    env = {k: v for k, v in os.environ.items() if k not in ("OPENBLAS_NUM_THREADS", "CT2_USE_MKL")}
    env.update(extra)
    return subprocess.run([sys.executable, "-c", PROBE], cwd=CORE, env=env, capture_output=True, text=True, check=True).stdout.split()


class MemoryFootprintTests(unittest.TestCase):
    def test_set_before_the_libraries_load(self) -> None:
        self.assertEqual(_probe(), ["1", "0", "False", "False"])

    def test_explicit_environment_wins(self) -> None:
        self.assertEqual(_probe(OPENBLAS_NUM_THREADS="4", CT2_USE_MKL="1")[:2], ["4", "1"])


if __name__ == "__main__":
    unittest.main()
