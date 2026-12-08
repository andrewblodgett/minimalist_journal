"""The CLI is driven with a scripted console and an in-memory keychain."""

from collections import deque

import pytest

from journal import cli, keychain
from journal.vault import Vault
from v1_files import OLD_PASSWORD, V1_TEXT, write_v1_entry

PASSPHRASE = "correct horse battery staple again"


class ScriptedConsole(cli.Console):
    def __init__(self, secrets=(), answers=()):
        self.secrets = deque(secrets)
        self.answers = deque(answers)
        self.output: list[str] = []

    def say(self, text=""):
        self.output.append(text)

    def secret(self, prompt):
        return self.secrets.popleft()

    def confirm(self, question):
        self.output.append(question)
        return self.answers.popleft()

    @property
    def text(self):
        return "\n".join(self.output)


@pytest.fixture(autouse=True)
def memory_keychain(monkeypatch):
    store = {}
    monkeypatch.setattr(keychain, "available", lambda: True)
    monkeypatch.setattr(
        keychain, "remember_seed", lambda fp, seed: store.__setitem__(fp, seed) or True
    )
    monkeypatch.setattr(keychain, "recall_seed", lambda fp: store.get(fp))
    monkeypatch.setattr(keychain, "forget_seed", lambda fp: store.pop(fp, None))
    return store


def run(root, *args, secrets=(), answers=()):
    console = ScriptedConsole(secrets, answers)
    code = cli.main(["--vault", str(root), *args], console)
    return code, console


def make_vault(root):
    code, _ = run(root, "init", secrets=[PASSPHRASE, PASSPHRASE], answers=[False])
    assert code == 0


def test_init_asks_twice_and_rejects_a_mismatch(tmp_path):
    root = tmp_path / "vault"
    code, console = run(
        root,
        "init",
        secrets=[PASSPHRASE, "typo", PASSPHRASE, PASSPHRASE],
        answers=[False],
    )
    assert code == 0
    assert "did not match" in console.text
    assert Vault.open(root).unlock(PASSPHRASE)


def test_init_warns_about_short_passphrases(tmp_path):
    root = tmp_path / "vault"
    code, console = run(
        root,
        "init",
        secrets=["short", "eightchars", PASSPHRASE, PASSPHRASE],
        answers=[False, False],  # refuse the short one, then do not remember
    )
    assert code == 0
    assert "at least 8" in console.text
    assert Vault.open(root).unlock(PASSPHRASE)


def test_init_can_remember_the_key(tmp_path, memory_keychain):
    root = tmp_path / "vault"
    run(root, "init", secrets=[PASSPHRASE, PASSPHRASE], answers=[True])
    assert memory_keychain[Vault.open(root).fingerprint]


def test_init_refuses_to_overwrite(tmp_path):
    root = tmp_path / "vault"
    make_vault(root)
    code, console = run(root, "init")
    assert code == 1
    assert "already exists" in console.text


def test_commands_explain_a_missing_journal(tmp_path):
    code, console = run(tmp_path / "nowhere", "check")
    assert code == 1
    assert "journal init" in console.text


def test_import_legacy_verifies_then_offers_deletion(tmp_path):
    root = tmp_path / "vault"
    make_vault(root)
    old = tmp_path / "old"
    old.mkdir()
    write_v1_entry(old, "entry_2025-11-16_14-05.json", V1_TEXT)
    (old / "entry_2025-11-16_14-05.txt").write_text(V1_TEXT)
    write_v1_entry(old, "entry_2025-11-17_08-00.json", "untitled thoughts")

    code, console = run(
        root, "import-legacy", str(old), secrets=[PASSPHRASE, OLD_PASSWORD], answers=[True]
    )

    assert code == 0, console.text
    assert "Imported 2 entries" in console.text
    assert "Unencrypted .txt files among them: 1" in console.text
    assert list(old.iterdir()) == []
    entries = Vault.open(root).unlock(PASSPHRASE).load_all().entries
    assert [entry.body for entry in entries] == ["untitled thoughts", "First line.\nSecond line."]
    assert entries[0].created.strftime("%Y-%m-%d %H:%M") == "2025-11-17 08:00"


def test_import_twice_adds_nothing_the_second_time(tmp_path):
    root = tmp_path / "vault"
    make_vault(root)
    old = tmp_path / "old"
    old.mkdir()
    write_v1_entry(old, "entry_2025-11-16_14-05.json", V1_TEXT)

    run(root, "import-legacy", str(old), secrets=[PASSPHRASE, OLD_PASSWORD], answers=[False])
    code, console = run(
        root, "import-legacy", str(old), secrets=[PASSPHRASE, OLD_PASSWORD], answers=[False]
    )

    assert code == 0
    assert "Imported 0 entries" in console.text
    assert "Skipped 1 entry already in the journal" in console.text
    assert len(Vault.open(root).entry_paths()) == 1
    assert len(list(old.iterdir())) == 1  # kept, as asked


def test_import_with_the_wrong_old_password_changes_nothing(tmp_path):
    root = tmp_path / "vault"
    make_vault(root)
    old = tmp_path / "old"
    old.mkdir()
    path = write_v1_entry(old, "entry_2025-11-16_14-05.json", V1_TEXT)

    code, console = run(root, "import-legacy", str(old), secrets=[PASSPHRASE, "not it"])

    assert code == 1
    assert "did not open any entry" in console.text
    assert Vault.open(root).entry_paths() == []
    assert path.exists()


def test_unlock_uses_the_remembered_key(tmp_path):
    root = tmp_path / "vault"
    run(root, "init", secrets=[PASSPHRASE, PASSPHRASE], answers=[True])
    code, console = run(root, "check")  # no secrets queued: asking would fail
    assert code == 0
    assert "0 entries read correctly" in console.text


def test_wrong_passphrase_three_times_gives_up(tmp_path):
    root = tmp_path / "vault"
    make_vault(root)
    code, console = run(root, "check", secrets=["a", "b", "c"])
    assert code == 1
    assert console.text.count("does not open") == 3


def test_change_passphrase(tmp_path):
    root = tmp_path / "vault"
    make_vault(root)
    new = "a different and longer passphrase"
    code, _ = run(root, "change-passphrase", secrets=[PASSPHRASE, new, new])
    assert code == 0
    assert Vault.open(root).unlock(new)


def test_forget_key(tmp_path, memory_keychain):
    root = tmp_path / "vault"
    run(root, "init", secrets=[PASSPHRASE, PASSPHRASE], answers=[True])
    run(root, "forget-key")
    assert memory_keychain == {}


# --- sync, export, backup ---


def test_sync_setup_stores_the_token_and_syncs(tmp_path, monkeypatch):
    from fake_github import FakeGitHub
    from journal.config import load_config
    from journal.sync import GitHubRemote

    github = FakeGitHub()
    tokens = {}
    monkeypatch.setattr(keychain, "store_token", lambda repo, t: tokens.__setitem__(repo, t) or 1)
    root = tmp_path / "vault"
    make_vault(root)
    console = ScriptedConsole(secrets=[github.token])
    remote = GitHubRemote(github.repo, github.token, client=github.client())

    code = cli.cmd_sync_setup(root, load_config(), github.repo, "main", console, remote=remote)

    assert code == 0, console.text
    assert tokens == {github.repo: github.token}
    assert load_config().sync_repo == github.repo
    assert "vault.json" in github.files()

    laptop = tmp_path / "laptop"
    console = ScriptedConsole(secrets=[github.token])
    remote = GitHubRemote(github.repo, github.token, client=github.client())
    cli.cmd_sync_setup(laptop, load_config(), github.repo, "main", console, remote=remote)
    assert "Your journal is now on this computer" in console.text
    assert Vault.open(laptop).unlock(PASSPHRASE)


def test_sync_setup_rejects_a_malformed_repository(tmp_path):
    code, console = run(tmp_path, "sync-setup", "not-a-repo")
    assert code == 1
    assert "owner/name" in console.text


def test_sync_without_setup_says_how(tmp_path):
    code, console = run(tmp_path / "vault", "sync")
    assert code == 1
    assert "journal sync-setup" in console.text


def test_export_asks_first_and_writes_markdown(tmp_path):
    from journal.entry import Entry

    root = tmp_path / "vault"
    make_vault(root)
    Vault.open(root).save(Entry.new("exported words"))
    out = tmp_path / "out"

    code, _ = run(root, "export", str(out), secrets=[PASSPHRASE], answers=[False])
    assert code == 1
    assert not out.exists()

    code, console = run(root, "export", str(out), secrets=[PASSPHRASE], answers=[True])
    assert code == 0
    assert "plain text" in console.text
    (written,) = out.glob("*.md")
    assert written.read_text().endswith("exported words\n")


def test_backup_needs_no_passphrase(tmp_path):
    root = tmp_path / "vault"
    make_vault(root)
    code, console = run(root, "backup", str(tmp_path / "backups"))
    assert code == 0
    assert "still encrypted" in console.text
    assert list((tmp_path / "backups").glob("journal-backup-*.zip"))


# --- stats and reminders ---


def test_stats_prints_totals_and_words(tmp_path):
    from journal.entry import Entry

    root = tmp_path / "vault"
    make_vault(root)
    vault = Vault.open(root)
    vault.save(Entry.new("The heron by the river. The river again."))
    vault.save(Entry.new("A heron, still."))

    code, console = run(root, "stats", secrets=[PASSPHRASE], answers=[False])
    assert code == 0
    assert "2 entries, 11 words, written on 1 day" in console.text
    assert "Streak: 1 day now" in console.text
    assert "Most used words" in console.text
    lines = console.output
    first_word = lines[lines.index("Most used words") + 1].split()
    assert first_word[0] in {"heron", "river"} and first_word[1] == "2"


def test_remind_shows_the_prompt_until_something_is_written(tmp_path, monkeypatch):
    from journal.entry import Entry

    sent = []
    monkeypatch.setattr(cli, "send_notification", lambda title, body: sent.append(body) or True)
    root = tmp_path / "vault"
    make_vault(root)

    code, _ = run(root, "remind")
    assert code == 0 and len(sent) == 1 and sent[0]

    Vault.open(root).save(Entry.new("written today"))
    code, console = run(root, "remind")
    assert code == 0 and len(sent) == 1
    assert "Already written today" in console.text

    code, _ = run(root, "remind", "--always")
    assert len(sent) == 2


def test_remind_without_notifications_prints_the_prompt(tmp_path, monkeypatch):
    monkeypatch.setattr(cli, "send_notification", lambda title, body: False)
    root = tmp_path / "vault"
    make_vault(root)
    code, console = run(root, "remind")
    assert code == 1
    assert "notify-send" in console.text


def test_pair_phone_writes_a_private_pairing_file(tmp_path):
    import stat

    from fake_github import FakeGitHub
    from journal.capture import Pairing
    from journal.config import Config

    github = FakeGitHub()
    root = tmp_path / "vault"
    make_vault(root)
    config = Config(sync_repo=github.repo)
    out = tmp_path / "journal-pairing.json"
    console = ScriptedConsole(secrets=[github.token])

    code = cli.cmd_pair_phone(root, config, out, console, client=github.client())

    assert code == 0, console.text
    pairing = Pairing.from_json(out.read_bytes())
    assert pairing.public_key == Vault.open(root).public_key
    assert pairing.token == github.token
    assert stat.S_IMODE(out.stat().st_mode) == 0o600
    assert pairing.fingerprint in console.text
    assert "delete it" in console.text


def test_pair_phone_needs_sync_first(tmp_path):
    root = tmp_path / "vault"
    make_vault(root)
    code, console = run(root, "pair-phone")
    assert code == 1
    assert "journal sync-setup" in console.text
