"""Sync is tested two ways: the three-way decision as a pure function, and whole syncs
between real vault folders through an in-memory GitHub."""

import json

import httpx
import pytest

from fake_github import FakeGitHub
from journal.entry import Entry
from journal.sync import (
    LOCAL_CONFLICT_SUFFIX,
    SLOW_DOWN,
    TREE_BATCH_FILES,
    GitHubRemote,
    Offline,
    SyncError,
    blob_sha,
    is_synced_path,
    plan_sync,
    sync_vault,
)
from journal.vault import Vault

PASSPHRASE = "a passphrase for the sync tests"


# --- the decision table ---


def test_blob_sha_matches_git():
    # `printf 'hello\n' | git hash-object --stdin`
    assert blob_sha(b"hello\n") == "ce013625030ba8dba906f756967f9e9ca394464a"


def test_only_journal_files_are_synced():
    assert is_synced_path("vault.json")
    assert is_synced_path("settings.json")
    assert is_synced_path("entries/abc.json")
    assert is_synced_path("entries/abc.conflict-1234abcd.json")
    assert not is_synced_path(".sync_state.json")
    assert not is_synced_path("README.md")
    assert not is_synced_path("entries/.abc.json.123.tmp")
    assert not is_synced_path("settings.json" + LOCAL_CONFLICT_SUFFIX)


@pytest.mark.parametrize(
    ("local", "remote", "base", "expected"),
    [
        ("a", "a", None, None),  # same on both sides
        ("a", None, None, "upload"),  # new here
        (None, "a", None, "download"),  # new there
        ("b", "a", "a", "upload"),  # edited here
        ("a", "b", "a", "download"),  # edited there
        (None, "a", "a", "delete_remote"),  # deleted here
        ("a", None, "a", "delete_local"),  # deleted there
        (None, "b", "a", "download"),  # deleted here, edited there: keep the edit
        ("b", None, "a", "upload"),  # edited here, deleted there: keep the edit
        ("b", "c", "a", "keep_both"),  # edited on both sides
        ("b", "c", None, "keep_both"),  # created on both sides with different text
    ],
)
def test_plan_for_an_entry(local, remote, base, expected):
    path = "entries/x.json"

    def side(value):
        return {} if value is None else {path: value}

    plan = plan_sync(side(local), side(remote), side(base))
    decided = [name for name, paths in vars(plan).items() if path in paths]
    assert decided == ([] if expected is None else [expected])


def test_settings_edited_on_both_sides_keep_the_remote_version():
    plan = plan_sync({"settings.json": "b"}, {"settings.json": "c"}, {"settings.json": "a"})
    assert plan.keep_remote == ["settings.json"]


# --- whole syncs ---


@pytest.fixture
def github():
    return FakeGitHub()


def remote_for(github: FakeGitHub) -> GitHubRemote:
    return GitHubRemote(github.repo, github.token, client=github.client())


def test_first_sync_sends_everything_as_one_commit(tmp_path, github):
    root = tmp_path / "desktop"
    vault = Vault.create(root, PASSPHRASE)
    for text in ("one", "two", "three"):
        vault.save(Entry.new(text))

    report = sync_vault(root, remote_for(github))

    assert report.uploaded == 4  # vault.json and three entries
    stored = github.files()
    assert "README.md" in stored
    assert len([path for path in stored if path.startswith("entries/")]) == 3
    assert github.commit_count() == 2  # the README that starts the repo, then the sync
    assert sync_vault(root, remote_for(github)).summary() == "already up to date"


def test_a_second_computer_gets_the_whole_journal(tmp_path, github):
    desktop = tmp_path / "desktop"
    vault = Vault.create(desktop, PASSPHRASE)
    entry = Entry.new("written on the desktop")
    vault.save(entry)
    sync_vault(desktop, remote_for(github))

    laptop = tmp_path / "laptop"
    sync_vault(laptop, remote_for(github))

    copy = Vault.open(laptop).unlock(PASSPHRASE)
    assert copy.load(entry.id).body == "written on the desktop"


def test_edits_and_deletions_travel_both_ways(tmp_path, github):
    a, b = tmp_path / "a", tmp_path / "b"
    vault_a = Vault.create(a, PASSPHRASE)
    keep, drop = Entry.new("keep me"), Entry.new("delete me")
    vault_a.save(keep)
    vault_a.save(drop)
    sync_vault(a, remote_for(github))
    sync_vault(b, remote_for(github))
    vault_b = Vault.open(b).unlock(PASSPHRASE)

    vault_b.save(keep.edited("kept, and edited on b"))
    vault_b.delete(drop.id)
    sync_vault(b, remote_for(github))
    report = sync_vault(a, remote_for(github))

    assert report.deleted_here == 1
    assert Vault.open(a).unlock(PASSPHRASE).load(keep.id).body == "kept, and edited on b"
    assert not vault_a.path_for(drop.id).exists()


def test_an_entry_edited_on_two_devices_keeps_both_versions(tmp_path, github):
    a, b = tmp_path / "a", tmp_path / "b"
    vault_a = Vault.create(a, PASSPHRASE)
    entry = Entry.new("the original")
    vault_a.save(entry)
    sync_vault(a, remote_for(github))
    sync_vault(b, remote_for(github))
    vault_b = Vault.open(b).unlock(PASSPHRASE)

    vault_a.save(entry.edited("edited on a"))
    vault_b.save(entry.edited("edited on b"))
    sync_vault(a, remote_for(github))
    report = sync_vault(b, remote_for(github))

    assert report.kept_both == 1
    bodies = sorted(e.body for e in vault_b.load_all().entries)
    assert bodies == ["edited on a", "edited on b"]
    # After b tidies the copy into its own entry and syncs, a ends up with both too.
    sync_vault(b, remote_for(github))
    sync_vault(a, remote_for(github))
    bodies = sorted(e.body for e in Vault.open(a).unlock(PASSPHRASE).load_all().entries)
    assert bodies == ["edited on a", "edited on b"]


def test_both_devices_settling_a_conflict_copy_leaves_one_entry_each(tmp_path, github):
    a, b = tmp_path / "a", tmp_path / "b"
    vault_a = Vault.create(a, PASSPHRASE)
    entry = Entry.new("the original")
    vault_a.save(entry)
    sync_vault(a, remote_for(github))
    sync_vault(b, remote_for(github))
    vault_b = Vault.open(b).unlock(PASSPHRASE)
    vault_a.save(entry.edited("edited on a"))
    vault_b.save(entry.edited("edited on b"))
    sync_vault(a, remote_for(github))
    sync_vault(b, remote_for(github))
    sync_vault(a, remote_for(github))  # now both hold the conflict copy

    vault_a.load_all()  # each device settles the copy before syncing again
    vault_b.load_all()
    for _ in range(2):
        sync_vault(a, remote_for(github))
        sync_vault(b, remote_for(github))

    for vault in (vault_a, vault_b):
        bodies = sorted(e.body for e in vault.load_all().entries)
        assert bodies == ["edited on a", "edited on b"]


def test_settings_conflict_sets_the_local_version_aside(tmp_path, github):
    a, b = tmp_path / "a", tmp_path / "b"
    Vault.create(a, PASSPHRASE)
    (a / "settings.json").write_text(json.dumps({"theme": "black"}))
    sync_vault(a, remote_for(github))
    sync_vault(b, remote_for(github))

    (a / "settings.json").write_text(json.dumps({"theme": "paper"}))
    (b / "settings.json").write_text(json.dumps({"theme": "dim"}))
    sync_vault(a, remote_for(github))
    report = sync_vault(b, remote_for(github))

    assert json.loads((b / "settings.json").read_text())["theme"] == "paper"
    aside = b / ("settings.json" + LOCAL_CONFLICT_SUFFIX)
    assert json.loads(aside.read_text())["theme"] == "dim"
    assert report.set_aside == [aside.name]


def test_a_push_from_elsewhere_mid_sync_is_retried(tmp_path, github):
    root = tmp_path / "desktop"
    vault = Vault.create(root, PASSPHRASE)
    sync_vault(root, remote_for(github))
    vault.save(Entry.new("from the desktop"))
    github.before_ref_update = lambda: github.push_directly("entries/phone.json", b"{}")

    report = sync_vault(root, remote_for(github))

    assert report.uploaded == 1
    assert "entries/phone.json" in github.files()
    assert (root / "entries" / "phone.json").exists()


def test_a_repository_holding_another_journal_is_refused(tmp_path, github):
    mine, theirs = tmp_path / "mine", tmp_path / "theirs"
    Vault.create(theirs, "someone else's passphrase")
    sync_vault(theirs, remote_for(github))
    Vault.create(mine, PASSPHRASE)
    before = dict(github.files())

    with pytest.raises(SyncError, match="different journal"):
        sync_vault(mine, remote_for(github))
    assert github.files() == before


def test_offline_changes_nothing(tmp_path, github):
    root = tmp_path / "desktop"
    Vault.create(root, PASSPHRASE)
    github.offline = True
    with pytest.raises(Offline):
        sync_vault(root, remote_for(github))
    assert not (root / ".sync_state.json").exists()


def test_bad_token_and_public_repositories_are_explained(github):
    with pytest.raises(SyncError, match="refused the token"):
        GitHubRemote(github.repo, "wrong", client=github.client()).check_access()
    github.private = False
    with pytest.raises(SyncError, match="public"):
        remote_for(github).check_access()


def test_a_local_edit_made_during_sync_is_not_overwritten(tmp_path, github):
    a, b = tmp_path / "a", tmp_path / "b"
    vault_a = Vault.create(a, PASSPHRASE)
    entry = Entry.new("v1")
    vault_a.save(entry)
    sync_vault(a, remote_for(github))
    sync_vault(b, remote_for(github))
    vault_b = Vault.open(b).unlock(PASSPHRASE)
    vault_b.save(entry.edited("v2 from b"))
    sync_vault(b, remote_for(github))

    # While a is syncing (after it has looked at its files and while it downloads),
    # a's editor autosaves again.
    original_blob = GitHubRemote.blob

    def blob_then_autosave(self, sha):
        data = original_blob(self, sha)
        vault_a.save(entry.edited("v3 typed on a during the sync"))
        return data

    GitHubRemote.blob = blob_then_autosave
    try:
        sync_vault(a, remote_for(github))
    finally:
        GitHubRemote.blob = original_blob

    assert vault_a.load(entry.id).body == "v3 typed on a during the sync"
    sync_vault(a, remote_for(github))  # the next sync sends that edit
    sync_vault(b, remote_for(github))
    assert vault_b.load(entry.id).body == "v3 typed on a during the sync"


# --- many files at once ---

MANY = TREE_BATCH_FILES + 50


def journal_with_many_entries(root, count=MANY) -> list[Entry]:
    vault = Vault.create(root, PASSPHRASE)
    entries = [Entry.new(f"entry number {n}") for n in range(count)]
    for entry in entries:
        vault.save(entry)
    return entries


def test_a_big_first_sync_takes_a_handful_of_requests(tmp_path, github):
    journal_with_many_entries(tmp_path / "desktop")

    report = sync_vault(tmp_path / "desktop", remote_for(github))

    assert report.uploaded == MANY + 1  # and vault.json
    assert github.writes() == [
        "PUT /contents/README.md",  # an empty repository needs one file first
        "POST /git/trees",  # the first batch of files
        "POST /git/trees",  # the rest
        "POST /git/commits",
        "PATCH /git/refs/heads/main",
    ]
    assert len([path for path in github.files() if path.startswith("entries/")]) == MANY


def test_a_new_computer_fetches_a_big_journal_in_one_download(tmp_path, github):
    entries = journal_with_many_entries(tmp_path / "desktop")
    sync_vault(tmp_path / "desktop", remote_for(github))
    github.requests.clear()

    sync_vault(tmp_path / "laptop", remote_for(github))

    assert "GET codeload.github.com" in github.requests
    assert not [request for request in github.requests if "/git/blobs/" in request]
    assert not github.token_sent_to_download_host
    laptop = Vault.open(tmp_path / "laptop").unlock(PASSPHRASE)
    assert {entry.id for entry in laptop.load_all().entries} == {entry.id for entry in entries}


def test_a_file_that_differs_in_the_tarball_is_fetched_on_its_own(tmp_path, github):
    entries = journal_with_many_entries(tmp_path / "desktop")
    sync_vault(tmp_path / "desktop", remote_for(github))
    github.tampered_in_tarball = {f"entries/{entries[0].id}.json"}
    github.requests.clear()

    sync_vault(tmp_path / "laptop", remote_for(github))

    assert len([request for request in github.requests if "/git/blobs/" in request]) == 1
    laptop = Vault.open(tmp_path / "laptop").unlock(PASSPHRASE)
    assert laptop.load(entries[0].id).body == "entry number 0"


def test_a_file_that_is_not_text_still_travels(tmp_path, github):
    root = tmp_path / "desktop"
    Vault.create(root, PASSPHRASE)
    (root / "prompts.txt").write_bytes(b"\xff\xfe not UTF-8")

    sync_vault(root, remote_for(github))

    assert github.writes().count("POST /git/blobs") == 1
    assert github.files()["prompts.txt"] == b"\xff\xfe not UTF-8"


def test_the_branch_moves_only_if_github_holds_exactly_what_was_sent(tmp_path, github):
    root = tmp_path / "desktop"
    journal_with_many_entries(root, count=3)
    github.alter_inline_content = True
    with pytest.raises(SyncError, match="differently"):
        sync_vault(root, remote_for(github))
    assert github.commit_count() == 1  # only the README that starts the repository
    assert not (root / ".sync_state.json").exists()


@pytest.mark.parametrize(
    ("status", "message", "expected"),
    [
        (403, "You have exceeded a secondary rate limit.", SLOW_DOWN),
        (403, "API rate limit exceeded for user.", SLOW_DOWN),
        (429, "Too many requests.", SLOW_DOWN),
        (403, "Resource not accessible by personal access token", "cannot write"),
    ],
)
def test_rate_limits_are_not_reported_as_missing_permission(status, message, expected):
    def answer(_request):
        return httpx.Response(status, json={"message": message})

    remote = GitHubRemote(
        "me/journal-vault", "token", client=httpx.Client(transport=httpx.MockTransport(answer))
    )
    with pytest.raises(SyncError, match=expected):
        remote.snapshot()


def test_a_rate_limited_sync_changes_nothing_here(tmp_path, github):
    root = tmp_path / "desktop"
    journal_with_many_entries(root, count=3)
    github.rate_limited = True
    with pytest.raises(SyncError, match="slow down"):
        sync_vault(root, remote_for(github))
    assert not (root / ".sync_state.json").exists()
