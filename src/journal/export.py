"""Getting your journal out: readable Markdown, or an encrypted backup.

The Markdown export is plaintext by design (it is for reading elsewhere or archiving
somewhere you trust). The backup is a zip of the vault exactly as stored, still
encrypted, and restores by unzipping into a folder and pointing the journal at it.
"""

from __future__ import annotations

import json
import zipfile
from datetime import date
from pathlib import Path

from journal.entry import Entry
from journal.sync import is_synced_path
from journal.vault import ENTRIES_DIR


def markdown_name(entry: Entry) -> str:
    """2026-12-06-2114-3f2a9c1e.md: sorts by date, and the id part keeps names unique."""
    return f"{entry.created:%Y-%m-%d-%H%M}-{entry.id[:8]}.md"


def to_markdown(entry: Entry) -> str:
    front = [
        "---",
        f"created: {entry.created.isoformat()}",
        f"modified: {entry.modified.isoformat()}",
        f"words: {entry.words}",
    ]
    if entry.prompt:
        front.append(f"prompt: {json.dumps(entry.prompt, ensure_ascii=False)}")
    front.append("---")
    return "\n".join(front) + "\n\n" + entry.body.rstrip() + "\n"


def export_markdown(entries: list[Entry], folder: Path) -> list[Path]:
    folder.mkdir(parents=True, exist_ok=True)
    written = []
    for entry in sorted(entries, key=lambda e: e.created):
        path = folder / markdown_name(entry)
        path.write_text(to_markdown(entry), encoding="utf-8")
        written.append(path)
    return written


def backup_zip(root: Path, folder: Path, today: date | None = None) -> Path:
    """Zip every synced file of the vault (all still encrypted) into `folder`."""
    today = today or date.today()
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / f"journal-backup-{today.isoformat()}.zip"
    candidates = [*root.glob("*"), *(root / ENTRIES_DIR).glob("*")]
    with zipfile.ZipFile(target, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(candidates):
            relative = path.relative_to(root).as_posix()
            if path.is_file() and is_synced_path(relative):
                archive.write(path, relative)
    return target
