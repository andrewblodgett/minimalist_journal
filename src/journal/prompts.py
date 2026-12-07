"""The daily writing prompt.

The prompt for a given day is chosen by hashing the date, so every device shows the
same prompt all day without having to talk to each other. To use your own prompts,
put a `prompts.txt` (one per line, `#` for comments) in the vault folder; it syncs.
"""

from __future__ import annotations

import hashlib
from datetime import date
from importlib import resources
from pathlib import Path

PROMPTS_FILE = "prompts.txt"


def _parse(text: str) -> list[str]:
    lines = (line.strip() for line in text.splitlines())
    return [line for line in lines if line and not line.startswith("#")]


def load_prompts(vault_root: Path | None = None) -> list[str]:
    if vault_root is not None:
        custom = vault_root / PROMPTS_FILE
        if custom.is_file():
            prompts = _parse(custom.read_text(encoding="utf-8"))
            if prompts:
                return prompts
    bundled = resources.files("journal").joinpath(PROMPTS_FILE).read_text(encoding="utf-8")
    return _parse(bundled)


def prompt_for(day: date, prompts: list[str]) -> str:
    digest = hashlib.sha256(day.isoformat().encode()).digest()
    return prompts[int.from_bytes(digest[:8], "big") % len(prompts)]
