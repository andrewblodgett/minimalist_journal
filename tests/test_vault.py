import json
from datetime import datetime, timedelta

import pytest

from journal import crypto
from journal.entry import Entry
from journal.vault import UnlockedVault, Vault, VaultError

PASSPHRASE = "orbit kettle meadow lantern quietly"


@pytest.fixture
def vault(tmp_path) -> UnlockedVault:
    return Vault.create(tmp_path / "vault", PASSPHRASE)


def test_create_then_open_and_unlock(vault):
    opened = Vault.open(vault.root)
    assert opened.public_key == vault.public_key
    assert opened.unlock(PASSPHRASE).seed == vault.seed


def test_create_refuses_to_overwrite(vault):
    with pytest.raises(VaultError):
        Vault.create(vault.root, "something else")


def test_wrong_passphrase(vault):
    with pytest.raises(crypto.WrongPassphrase):
        Vault.open(vault.root).unlock("not it")


def test_writing_needs_no_unlock(vault):
    locked = Vault.open(vault.root)
    entry = Entry.new("written while locked")
    locked.save(entry)
    assert vault.load(entry.id) == entry


def test_entries_in_the_same_minute_both_survive(vault):
    moment = datetime(2026, 12, 6, 21, 14).astimezone()
    first, second = Entry.new("one", at=moment), Entry.new("two", at=moment)
    vault.save(first)
    vault.save(second)
    assert {e.body for e in vault.load_all().entries} == {"one", "two"}


def test_load_all_is_newest_first(vault):
    base = datetime(2026, 1, 1).astimezone()
    for day in (3, 1, 2):
        vault.save(Entry.new(f"day {day}", at=base + timedelta(days=day)))
    assert [e.body for e in vault.load_all().entries] == ["day 3", "day 2", "day 1"]


def test_saving_again_replaces_the_file_atomically(vault):
    entry = Entry.new("draft")
    vault.save(entry)
    vault.save(entry.edited("final"))
    assert vault.load(entry.id).body == "final"
    leftovers = [p for p in vault.entries_dir.iterdir() if p.suffix != ".json"]
    assert leftovers == []


def test_damaged_entry_is_reported_not_deleted(vault):
    good = Entry.new("fine")
    vault.save(good)
    bad_path = vault.save(Entry.new("will be damaged"))
    record = json.loads(bad_path.read_text())
    record["ct"] = record["ct"][:-8] + "AAAAAAA="
    bad_path.write_text(json.dumps(record))

    result = vault.load_all()
    assert [e.body for e in result.entries] == ["fine"]
    assert result.unreadable == [bad_path]
    assert bad_path.exists()


def test_entry_cannot_be_renamed_to_another_id(vault):
    entry = Entry.new("mine")
    path = vault.save(entry)
    record = json.loads(path.read_text())
    record["id"] = "someone-else"
    path.write_text(json.dumps(record))
    with pytest.raises(crypto.DecryptionError):
        vault.load(entry.id)


def test_conflict_copy_becomes_a_separate_entry(vault):
    entry = Entry.new("version A")
    vault.save(entry)
    conflict = vault.entries_dir / f"{entry.id}.conflict-1.json"
    conflict.write_bytes(vault.path_for(entry.id).read_bytes())
    vault.save(entry.edited("version B"))

    entries = vault.load_all().entries
    assert sorted(e.body for e in entries) == ["version A", "version B"]
    assert len({e.id for e in entries}) == 2
    assert not conflict.exists()


def test_unlock_with_seed_checks_the_seed(vault):
    assert Vault.open(vault.root).unlock_with_seed(vault.seed).seed == vault.seed
    with pytest.raises(crypto.WrongPassphrase):
        Vault.open(vault.root).unlock_with_seed(crypto.generate_seed())


def test_change_passphrase(vault):
    vault.save(entry := Entry.new("kept"))
    vault.change_passphrase("a brand new passphrase")
    reopened = Vault.open(vault.root)
    with pytest.raises(crypto.WrongPassphrase):
        reopened.unlock(PASSPHRASE)
    assert reopened.unlock("a brand new passphrase").load(entry.id).body == "kept"


def test_entry_json_round_trip_keeps_timezone():
    entry = Entry.new("hello", prompt="What did you notice?")
    again = Entry.from_json(entry.to_json())
    assert again == entry
    assert again.created.utcoffset() == entry.created.utcoffset()
