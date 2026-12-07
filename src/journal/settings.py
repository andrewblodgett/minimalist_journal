"""Appearance settings, stored as plaintext `settings.json` in the vault so they sync.

Nothing here is secret, and every value is clamped to a readable range on load, so a
hand-edited or corrupted file can never make the journal unreadable.
"""

from __future__ import annotations

import json
from dataclasses import asdict, dataclass, fields, replace
from pathlib import Path

from journal.files import write_atomic
from journal.themes import DEFAULT_THEME, THEMES

SETTINGS_FILE = "settings.json"

DEFAULT_TEXT_FONT = "IM Fell Great Primer"
# Provisional until a variant is picked from the specimen; any Monaspace variant works.
DEFAULT_DETAIL_FONT = "Monaspace Xenon"

# (minimum, maximum) for each numeric setting.
RANGES: dict[str, tuple[float, float]] = {
    "text_size": (14, 32),
    "line_height": (1.3, 1.9),
    "column_width": (45, 85),
}


@dataclass(frozen=True)
class Settings:
    text_font: str = DEFAULT_TEXT_FONT
    detail_font: str = DEFAULT_DETAIL_FONT
    text_size: int = 20
    line_height: float = 1.55
    column_width: int = 65  # characters
    theme: str = DEFAULT_THEME

    def clamped(self) -> Settings:
        def clamp(name: str, value: float) -> float:
            low, high = RANGES[name]
            return min(max(value, low), high)

        return replace(
            self,
            text_size=round(clamp("text_size", self.text_size)),
            line_height=round(clamp("line_height", self.line_height), 2),
            column_width=round(clamp("column_width", self.column_width)),
            theme=self.theme if self.theme in THEMES else DEFAULT_THEME,
        )


def load_settings(vault_root: Path) -> Settings:
    try:
        record = json.loads((vault_root / SETTINGS_FILE).read_text())
    except (FileNotFoundError, json.JSONDecodeError):
        return Settings()
    defaults = Settings()
    values = {}
    for field in fields(Settings):
        value = record.get(field.name, getattr(defaults, field.name))
        expected = type(getattr(defaults, field.name))
        try:
            values[field.name] = expected(value)
        except (TypeError, ValueError):
            values[field.name] = getattr(defaults, field.name)
    return Settings(**values).clamped()


def save_settings(vault_root: Path, settings: Settings) -> None:
    data = json.dumps(asdict(settings.clamped()), indent=2).encode("utf-8")
    write_atomic(vault_root / SETTINGS_FILE, data)
