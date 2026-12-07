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
    assert "unencrypted .txt" in console.text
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
    assert "1 were already in the journal" in console.text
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
