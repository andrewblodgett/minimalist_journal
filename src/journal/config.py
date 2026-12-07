"""Where things live on this device, and the small per-device configuration file."""

from __future__ import annotations

import json
import os
from dataclasses import asdict, dataclass
from pathlib import Path

import platformdirs

from journal.files import write_atomic

APP_NAME = "minimalist-journal"


def data_dir() -> Path:
    # On a phone, Flet tells the app where its private storage is.
    flet_storage = os.environ.get("FLET_APP_STORAGE_DATA")
    if flet_storage:
        return Path(flet_storage)
    return Path(platformdirs.user_data_dir(APP_NAME))


def cache_dir() -> Path:
    """Rebuildable files, such as the folder of fonts the app hands to Flet."""
    flet_storage = os.environ.get("FLET_APP_STORAGE_TEMP")
    if flet_storage:
        return Path(flet_storage)
    return Path(platformdirs.user_cache_dir(APP_NAME))


def config_path() -> Path:
    return Path(platformdirs.user_config_dir(APP_NAME)) / "config.json"


def user_fonts_dir() -> Path:
    """Drop .ttf or .otf files here to make them selectable in settings."""
    return data_dir() / "fonts"


@dataclass(frozen=True)
class Config:
    """Per-device settings that are not part of the journal itself."""

    vault_path: str = ""  # empty means the default location
    sync_repo: str = ""  # "owner/name" of the private GitHub repo, empty when not syncing
    sync_branch: str = "main"

    @property
    def vault_root(self) -> Path:
        override = os.environ.get("JOURNAL_VAULT")
        if override:
            return Path(override).expanduser()
        if self.vault_path:
            return Path(self.vault_path).expanduser()
        return data_dir() / "vault"


def load_config() -> Config:
    try:
        record = json.loads(config_path().read_text())
    except (FileNotFoundError, json.JSONDecodeError):
        return Config()
    known = {key: str(value) for key, value in record.items() if key in Config.__dataclass_fields__}
    return Config(**known)


def save_config(config: Config) -> None:
    write_atomic(config_path(), json.dumps(asdict(config), indent=2).encode("utf-8"))
