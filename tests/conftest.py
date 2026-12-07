"""Every test gets its own config, data, and cache folders, so nothing a test does can
touch the journal or settings of the person running the tests."""

import pytest


@pytest.fixture(autouse=True)
def isolated_folders(tmp_path, monkeypatch):
    for name in ("XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"):
        monkeypatch.setenv(name, str(tmp_path / f"xdg-{name.lower()}"))
    for name in ("JOURNAL_VAULT", "JOURNAL_GITHUB_TOKEN", "FLET_APP_STORAGE_DATA"):
        monkeypatch.delenv(name, raising=False)
