"""Capture mode end to end: a phone pairs, writes, and sends; the computer syncs and can
read what the phone wrote; the phone itself never holds anything readable."""

import json
import stat

import pytest

from fake_github import FakeGitHub
from journal.capture import (
    CaptureStore,
    Pairing,
    PairingError,
    send_outbox,
)
from journal.entry import Entry
from journal.settings import SETTINGS_FILE, Settings, save_settings
from journal.sync import GitHubRemote, Offline, SyncError, sync_vault
from journal.vault import ENTRIES_DIR, Vault

PASSPHRASE = "a passphrase for the capture tests"


@pytest.fixture
def github():
    return FakeGitHub()


def remote_for(github: FakeGitHub) -> GitHubRemote:
    return GitHubRemote(github.repo, github.token, client=github.client())


@pytest.fixture
def desktop(tmp_path, github):
    """A computer with a journal, already synced to the repository."""
    root = tmp_path / "desktop"
    vault = Vault.create(root, PASSPHRASE)
    vault.save(Entry.new("written on the computer"))
    save_settings(root, Settings(theme="paper"))
    sync_vault(root, remote_for(github))
    return vault


@pytest.fixture
def phone(tmp_path, github, desktop):
    store = CaptureStore(tmp_path / "phone" / "capture")
    pairing = Pairing(github.repo, "main", github.token, desktop.public_key)
    store.pair(pairing.to_json())
    return store


# --- pairing ---


def test_pairing_round_trip_and_private_file(phone, desktop):
    assert phone.is_paired()
    assert phone.pairing().public_key == desktop.public_key
    assert phone.pairing().fingerprint == desktop.fingerprint
    assert stat.S_IMODE(phone.pairing_path.stat().st_mode) == 0o600


@pytest.mark.parametrize(
    "data",
    [
        b"not json",
        b'{"kind": "something else"}',
        json.dumps({"kind": "minimalist-journal pairing", "version": 99}).encode(),
        json.dumps(
            {
                "kind": "minimalist-journal pairing",
                "version": 1,
                "repo": "not a repo",
                "branch": "main",
                "token": "t",
                "public_key": "AAAA",
            }
        ).encode(),
        json.dumps(
            {
                "kind": "minimalist-journal pairing",
                "version": 1,
                "repo": "me/vault",
                "branch": "main",
                "token": "t",
                "public_key": "%%% not base64",
            }
        ).encode(),
    ],
)
def test_bad_pairing_files_are_refused(tmp_path, data):
    store = CaptureStore(tmp_path / "capture")
    with pytest.raises(PairingError):
        store.pair(data)
    assert not store.is_paired()


# --- writing and sending ---


def test_phone_entries_reach_the_computer(phone, desktop, github):
    entry = Entry.new("written on the phone")
    phone.save_draft(entry)
    assert phone.waiting() == []  # a draft is not sent while it is being written
    phone.finish(entry.id)
    assert len(phone.waiting()) == 1

    report = send_outbox(phone, remote_for(github))

    assert report.sent == 1
    assert phone.waiting() == []
    assert f"{ENTRIES_DIR}/{entry.id}.json" in github.files()
    sync_vault(desktop.root, remote_for(github))
    unlocked = desktop.unlock(PASSPHRASE)
    assert unlocked.load(entry.id).body == "written on the phone"


def test_the_phone_keeps_only_ciphertext(phone):
    entry = Entry.new("a secret only the computer may read")
    phone.save_draft(entry)
    for path in phone.root.rglob("*"):
        if path.is_file():
            assert b"secret" not in path.read_bytes()


def test_the_phone_downloads_settings_but_never_entries(phone, github):
    send_outbox(phone, remote_for(github))
    assert json.loads((phone.root / SETTINGS_FILE).read_text())["theme"] == "paper"
    assert not (phone.root / ENTRIES_DIR).exists()
    assert not any(path.name == "vault.json" for path in phone.root.rglob("*"))


def test_each_autosave_replaces_the_draft(phone, github):
    entry = Entry.new("first words")
    phone.save_draft(entry)
    phone.save_draft(entry.edited("first words, and more"))
    phone.finish(entry.id)
    assert send_outbox(phone, remote_for(github)).sent == 1


def test_drafts_left_by_a_closed_app_are_sent(phone, github):
    phone.save_draft(Entry.new("the app was closed mid-sentence"))
    assert phone.finish_leftover_drafts() == 1
    assert send_outbox(phone, remote_for(github)).sent == 1


def test_a_discarded_draft_is_never_sent(phone, github):
    entry = Entry.new("typed then deleted")
    phone.save_draft(entry)
    phone.discard_draft(entry.id)
    assert phone.finish_leftover_drafts() == 0
    assert send_outbox(phone, remote_for(github)).summary() == "nothing to send"


def test_an_entry_already_sent_is_not_sent_again(phone, github):
    """The app can stop between a send landing and deleting its copies."""
    entry = Entry.new("sent once")
    phone.save_draft(entry)
    phone.finish(entry.id)
    stale_copy = phone.waiting()[0].read_bytes()
    send_outbox(phone, remote_for(github))
    commits = github.commit_count()

    (phone.outbox_dir / f"{entry.id}.json").write_bytes(stale_copy)
    assert send_outbox(phone, remote_for(github)).sent == 0
    assert github.commit_count() == commits
    assert phone.waiting() == []


def test_offline_keeps_everything_waiting(phone, github):
    entry = Entry.new("no signal")
    phone.save_draft(entry)
    phone.finish(entry.id)
    github.offline = True
    with pytest.raises(Offline):
        send_outbox(phone, remote_for(github))
    assert len(phone.waiting()) == 1


def test_a_different_journal_in_the_repository_is_refused(tmp_path, github, phone):
    other = tmp_path / "other"
    Vault.create(other, "another journal entirely")
    github.push_directly("vault.json", (other / "vault.json").read_bytes())
    entry = Entry.new("must not be sent")
    phone.save_draft(entry)
    phone.finish(entry.id)
    with pytest.raises(SyncError, match="different journal"):
        send_outbox(phone, remote_for(github))
    assert len(phone.waiting()) == 1


def test_an_empty_repository_is_refused(tmp_path, github):
    store = CaptureStore(tmp_path / "capture")
    vault = Vault.create(tmp_path / "unsynced", PASSPHRASE)
    store.pair(Pairing(github.repo, "main", github.token, vault.public_key).to_json())
    with pytest.raises(SyncError, match="no journal yet"):
        send_outbox(store, remote_for(github))


def test_a_push_from_the_computer_mid_send_is_retried(phone, desktop, github):
    entry = Entry.new("racing the computer")
    phone.save_draft(entry)
    phone.finish(entry.id)

    def computer_pushes():
        github.before_ref_update = None
        github.push_directly("entries/from-computer.json", b"{}")

    github.before_ref_update = computer_pushes
    assert send_outbox(phone, remote_for(github)).sent == 1
    files = github.files()
    assert f"entries/{entry.id}.json" in files and "entries/from-computer.json" in files
