"""Time the parts of the app that grow with the size of the journal.

    uv run python scripts/benchmark.py            # 247 and 3,650 entries
    uv run python scripts/benchmark.py 1000       # any sizes you like

Each run builds an invented journal of daily entries (about 210 words each, words drawn
with Zipf-like weights so the vocabulary statistics behave like real writing) in a
temporary folder, then prints how long each step takes. Nothing outside the temporary
folder is read or written.
"""

from __future__ import annotations

import random
import subprocess
import sys
import tempfile
import time
from collections.abc import Callable
from datetime import datetime, timedelta
from pathlib import Path

from journal.entry import Entry
from journal.fonts import bundled_fonts
from journal.settings import Settings
from journal.stats import report
from journal.ui.entry_list import EntryListView
from journal.ui.style import build_tokens
from journal.vault import Vault

DEFAULT_SIZES = (247, 3650)
WARM_UP_SIZE = 20
WORDS_PER_ENTRY = 210
PASSPHRASE = "benchmark passphrase"
_VOCABULARY_TEXT = """
the a and i to of in it was that on for my with at but so had we as be this all river
library coffee heron radiator window kitchen train station rain snow bread lab pendulum
lecture notebook problem eigenvalue proof theorem friend cat bicycle bridge park bench
lamp desk chair book letter evening morning night week sky cloud wind tree garden street
market bus umbrella kettle toast soup apple chess song radio piano film museum hill field
forest path stone wall gate door stairs office seminar exam essay matrix integral vector
graph lemma axiom limit series circle walked read wrote noticed watched heard found lost
carried waited thought cooked quiet cold warm grey bright dark slow old new small long
strange heavy soft late
"""
VOCABULARY = _VOCABULARY_TEXT.split()
WEIGHTS = [1 / rank for rank in range(1, len(VOCABULARY) + 1)]


def invented_entries(count: int) -> list[Entry]:
    random.seed(count)
    moment = datetime(2026, 12, 6, 21).astimezone()
    entries = []
    for _ in range(count):
        words = random.choices(VOCABULARY, weights=WEIGHTS, k=WORDS_PER_ENTRY)
        entries.append(Entry.new(" ".join(words) + ".", at=moment))
        moment -= timedelta(days=1, minutes=random.randint(-90, 90))
    return entries


def timed(step: Callable[[], object]) -> tuple[float, object]:
    start = time.perf_counter()
    result = step()
    return (time.perf_counter() - start) * 1000, result


class ListApp:
    """Just enough of the app for the entry list to build."""

    def __init__(self, entries: list[Entry]):
        self.tokens = build_tokens(Settings(), bundled_fonts())
        self.entries = entries
        self.unreadable: list[Path] = []
        self.sync_status = ""
        self.sync_enabled = False

    def show_editor(self, entry=None): ...
    def show_stats(self): ...
    def show_settings(self): ...


def benchmark(count: int) -> list[tuple[str, float]]:
    entries = invented_entries(count)
    with tempfile.TemporaryDirectory() as folder:
        vault = Vault.create(Path(folder) / "vault", PASSPHRASE)
        save_ms, _ = timed(lambda: [vault.save(entry) for entry in entries])
        cold_ms, loaded = timed(lambda: vault.load_all().entries)
        warm_ms, _ = timed(lambda: vault.load_all().entries)

    now = datetime(2026, 12, 7, 12).astimezone()
    report_ms, _ = timed(lambda: report(loaded, now))
    view = EntryListView(ListApp(loaded))
    build_ms, _ = timed(view.build)

    def search_for(query: str) -> None:
        view.query = query
        view.refresh()

    search_ms, _ = timed(lambda: search_for("heron"))
    clear_ms, _ = timed(lambda: search_for(""))
    return [
        ("encrypt and save, per entry", save_ms / count),
        ("load all, per entry", cold_ms / count),
        ("load all again (nothing changed)", warm_ms),
        ("numbers page report", report_ms),
        ("entry list, first build", build_ms),
        ("entry list, search keystroke", search_ms),
        ("entry list, clear search", clear_ms),
    ]


def import_time_ms() -> float:
    """Time to import the app module in a fresh interpreter (warm disk cache)."""
    code = "import time; s = time.perf_counter(); import journal.ui.app; "
    code += "print((time.perf_counter() - s) * 1000)"
    runs = [
        float(subprocess.run([sys.executable, "-c", code], capture_output=True, text=True).stdout)
        for _ in range(3)
    ]
    return min(runs)


def main() -> None:
    sizes = [int(arg) for arg in sys.argv[1:]] or list(DEFAULT_SIZES)
    print(f"{'importing the app module':<36}{import_time_ms():>10.0f} ms")
    benchmark(WARM_UP_SIZE)  # first-use costs (fonts, Flet classes) would skew the first size
    for count in sizes:
        print(f"\n{count:,} entries")
        for name, ms in benchmark(count):
            print(f"  {name:<34}{ms:>10.2f} ms" if ms < 10 else f"  {name:<34}{ms:>10.0f} ms")


if __name__ == "__main__":
    main()
