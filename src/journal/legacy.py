"""Reading journals written by the first version of this app.

Version 1 stored each entry as `entry_YYYY-MM-DD_HH-MM.json` holding
`{"salt": <hex>, "data": <Fernet token>}`, with the key derived by PBKDF2-SHA256
(50,000 iterations) from the password. Earlier still, entries were plaintext `.txt`
files. Both hold text shaped like:

    Date: 2025-11-16 14:05:33
    Location: <address>

    <body>

Location is dropped on import.
"""

from __future__ import annotations

import base64
import hashlib
import json
import re
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

from cryptography.fernet import Fernet, InvalidToken
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC

from journal.crypto import WrongPassphrase

LEGACY_ITERATIONS = 50_000
_FILENAME_DATE = re.compile(r"entry_(\d{4}-\d{2}-\d{2})_(\d{2})-(\d{2})")


@dataclass(frozen=True)
class LegacyEntry:
    source: Path
    created: datetime
    body: str

    @property
    def fingerprint(self) -> str:
        return fingerprint(self.created, self.body)


def fingerprint(created: datetime, body: str) -> str:
    """Identifies the same entry found twice: a .txt original and its .json copy, or an
    old entry that an earlier import already brought into the new journal."""
    minute = created.strftime("%Y-%m-%d %H:%M")
    return hashlib.sha256(f"{minute}\n{body.strip()}".encode()).hexdigest()


@dataclass
class LegacyScan:
    entries: list[LegacyEntry] = field(default_factory=list)
    duplicates: list[Path] = field(default_factory=list)  # read fine, same as an entry above
    failed: list[Path] = field(default_factory=list)  # unreadable files, left untouched

    @property
    def readable_files(self) -> list[Path]:
        return [entry.source for entry in self.entries] + self.duplicates


def legacy_fernet_key(password: str, salt: bytes) -> bytes:
    kdf = PBKDF2HMAC(algorithm=hashes.SHA256(), length=32, salt=salt, iterations=LEGACY_ITERATIONS)
    return base64.urlsafe_b64encode(kdf.derive(password.encode()))


def decrypt_legacy(data: bytes, password: str) -> str:
    record = json.loads(data)
    key = legacy_fernet_key(password, bytes.fromhex(record["salt"]))
    try:
        return Fernet(key).decrypt(record["data"].encode()).decode("utf-8")
    except InvalidToken as error:
        raise WrongPassphrase("the old password does not open this entry") from error


def date_from_filename(name: str) -> datetime | None:
    match = _FILENAME_DATE.search(name)
    if not match:
        return None
    day, hour, minute = match.groups()
    return datetime.fromisoformat(f"{day}T{hour}:{minute}").astimezone()


def parse_legacy_text(text: str, fallback: datetime) -> tuple[datetime, str]:
    """Split the old "Date/Location" header from the body. Naive dates get local time."""
    lines = text.split("\n", 2)
    if len(lines) == 3 and lines[0].startswith("Date: ") and lines[1].startswith("Location: "):
        try:
            created = datetime.fromisoformat(lines[0].removeprefix("Date: ").strip()).astimezone()
        except ValueError:
            created = fallback
        body = lines[2][1:] if lines[2].startswith("\n") else lines[2]
        return created, body
    return fallback, text


def scan_legacy(folders: list[Path], password: str | None) -> LegacyScan:
    """Read every old entry in `folders`. Duplicates (same minute and text) appear once."""
    scan = LegacyScan()
    seen: set[str] = set()
    for folder in folders:
        for path in sorted(folder.glob("*")):
            if path.suffix not in {".json", ".txt"}:
                continue
            fallback = (
                date_from_filename(path.name)
                or datetime.fromtimestamp(path.stat().st_mtime).astimezone()
            )
            try:
                if path.suffix == ".json":
                    if password is None:
                        scan.failed.append(path)
                        continue
                    text = decrypt_legacy(path.read_bytes(), password)
                else:
                    text = path.read_text(encoding="utf-8")
            except (WrongPassphrase, ValueError, KeyError, UnicodeDecodeError):
                scan.failed.append(path)
                continue
            created, body = parse_legacy_text(text, fallback)
            entry = LegacyEntry(path, created, body)
            if entry.fingerprint in seen:
                scan.duplicates.append(path)
            else:
                seen.add(entry.fingerprint)
                scan.entries.append(entry)
    scan.entries.sort(key=lambda entry: entry.created)
    return scan
