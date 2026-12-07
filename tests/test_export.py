import zipfile
from datetime import UTC, date, datetime

from journal.entry import Entry
from journal.export import backup_zip, export_markdown, markdown_name, to_markdown
from journal.vault import Vault

MOMENT = datetime(2026, 12, 6, 21, 14, tzinfo=UTC)


def test_markdown_has_front_matter_and_the_body():
    entry = Entry.new("Snow, then streetlights.\n\n", prompt='What was "quiet" today?', at=MOMENT)
    text = to_markdown(entry)
    assert text.startswith("---\ncreated: 2026-12-06T21:14:00+00:00\n")
    assert 'prompt: "What was \\"quiet\\" today?"' in text
    assert "words: 3" in text
    assert text.endswith("---\n\nSnow, then streetlights.\n")


def test_export_writes_one_file_per_entry(tmp_path):
    entries = [Entry.new("first", at=MOMENT), Entry.new("second", at=MOMENT)]
    written = export_markdown(entries, tmp_path / "out")
    assert len(written) == 2  # same minute, still two files
    assert markdown_name(entries[0]).startswith("2026-12-06-2114-")


def test_backup_holds_the_encrypted_vault_only(tmp_path):
    root = tmp_path / "vault"
    vault = Vault.create(root, "a passphrase for the backup test")
    vault.save(Entry.new("secret words"))
    (root / ".sync_state.json").write_text("{}")

    archive = backup_zip(root, tmp_path / "backups", today=date(2026, 12, 7))

    assert archive.name == "journal-backup-2026-12-07.zip"
    with zipfile.ZipFile(archive) as opened:
        names = opened.namelist()
        assert "vault.json" in names
        assert len([n for n in names if n.startswith("entries/")]) == 1
        assert ".sync_state.json" not in names
        assert b"secret words" not in b"".join(opened.read(n) for n in names)
