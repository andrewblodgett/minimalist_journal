"""The importer is tested against files produced exactly the way version 1 wrote them."""

import json
import os

from cryptography.fernet import Fernet

from journal.legacy import (
    date_from_filename,
    legacy_fernet_key,
    parse_legacy_text,
    scan_legacy,
)

OLD_PASSWORD = "an old password"


def write_v1_entry(folder, name, text, password=OLD_PASSWORD):
    """Mirror of version 1's encrypt_text() + JournalEntry.save()."""
    salt = os.urandom(16)
    token = Fernet(legacy_fernet_key(password, salt)).encrypt(text.encode())
    path = folder / name
    path.write_text(json.dumps({"salt": salt.hex(), "data": token.decode()}))
    return path


V1_TEXT = "Date: 2025-11-16 14:05:33\nLocation: Somewhere, Some County\n\nFirst line.\nSecond line."


def test_parse_header_drops_location():
    fallback = date_from_filename("entry_2025-01-01_00-00.json")
    created, body = parse_legacy_text(V1_TEXT, fallback)
    assert created.strftime("%Y-%m-%d %H:%M") == "2025-11-16 14:05"
    assert created.tzinfo is not None
    assert body == "First line.\nSecond line."


def test_text_without_header_uses_filename_date():
    fallback = date_from_filename("entry_2025-02-03_07-45.json")
    created, body = parse_legacy_text("just words", fallback)
    assert created == fallback
    assert body == "just words"


def test_scan_decrypts_v1_files(tmp_path):
    write_v1_entry(tmp_path, "entry_2025-11-16_14-05.json", V1_TEXT)
    scan = scan_legacy([tmp_path], OLD_PASSWORD)
    assert [e.body for e in scan.entries] == ["First line.\nSecond line."]
    assert scan.failed == []


def test_wrong_password_fails_without_touching_files(tmp_path):
    path = write_v1_entry(tmp_path, "entry_2025-11-16_14-05.json", V1_TEXT)
    before = path.read_bytes()
    scan = scan_legacy([tmp_path], "wrong")
    assert scan.entries == []
    assert scan.failed == [path]
    assert path.read_bytes() == before


def test_plaintext_original_and_encrypted_copy_are_one_entry(tmp_path):
    old, new = tmp_path / "saved_entries", tmp_path / "test_entries"
    old.mkdir()
    new.mkdir()
    (old / "entry_2025-11-16_14-05.txt").write_text(V1_TEXT)
    write_v1_entry(new, "entry_2025-11-16_14-05.json", V1_TEXT)
    scan = scan_legacy([old, new], OLD_PASSWORD)
    assert len(scan.entries) == 1


def test_entries_come_back_oldest_first(tmp_path):
    later = "Date: 2025-12-01 09:00:00\nLocation: x\n\nlater"
    earlier = "Date: 2025-11-01 09:00:00\nLocation: x\n\nearlier"
    write_v1_entry(tmp_path, "entry_2025-12-01_09-00.json", later)
    write_v1_entry(tmp_path, "entry_2025-11-01_09-00.json", earlier)
    scan = scan_legacy([tmp_path], OLD_PASSWORD)
    assert [e.body for e in scan.entries] == ["earlier", "later"]
