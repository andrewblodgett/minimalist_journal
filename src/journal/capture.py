"""Capture mode: how the phone writes into the journal without being able to read it.

The phone holds the journal's public key and a GitHub token, never the private key.
An entry is sealed to the public key every time it is saved, so the phone only ever
stores ciphertext, and once an entry has reached GitHub the phone deletes its copy.
From then on only a computer with your passphrase can read it.

Files, in the app's private storage:

    capture/pairing.json   repository, branch, token, and the pinned public key
    capture/draft/         the entry being written, re-sealed at every autosave
    capture/outbox/        finished entries waiting to be sent
    capture/settings.json  your appearance settings, copied from the journal
    capture/prompts.txt    your prompts, if you have your own, copied likewise

The phone downloads only those last two files; it never downloads an entry.

Pairing: on the computer, `journal pair-phone` writes a pairing file, which you copy
to the phone. The public key in it is pinned: the phone never takes a key from GitHub.
Before each send it checks that the repository still holds the journal with that key,
and refuses to send if not, rather than add entries a different journal cannot read.
"""

from __future__ import annotations

import base64
import binascii
import json
import os
import re
import threading
from dataclasses import dataclass
from pathlib import Path

from journal.entry import Entry
from journal.files import write_atomic
from journal.prompts import PROMPTS_FILE
from journal.settings import SETTINGS_FILE
from journal.sync import MAX_ATTEMPTS, GitHubRemote, RemoteMoved, SyncError, blob_sha
from journal.vault import ENTRIES_DIR, HEADER_FILE, VaultHeader, key_fingerprint, seal_entry

PAIRING_FILE = "pairing.json"
PAIRING_KIND = "minimalist-journal pairing"
PAIRING_VERSION = 1
DOWNLOADED_FILES = (SETTINGS_FILE, PROMPTS_FILE)
REPO_PATTERN = re.compile(r"^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$")

# Held while moving files between the draft and outbox folders, so a send never reads
# an entry in the instant it is being finished.
CAPTURE_LOCK = threading.Lock()


class PairingError(Exception):
    pass


@dataclass(frozen=True)
class Pairing:
    repo: str
    branch: str
    token: str
    public_key: bytes

    @property
    def fingerprint(self) -> str:
        return key_fingerprint(self.public_key)

    def to_json(self) -> bytes:
        record = {
            "kind": PAIRING_KIND,
            "version": PAIRING_VERSION,
            "repo": self.repo,
            "branch": self.branch,
            "token": self.token,
            "public_key": base64.b64encode(self.public_key).decode("ascii"),
        }
        return json.dumps(record, indent=2).encode("utf-8")

    @classmethod
    def from_json(cls, data: bytes) -> Pairing:
        try:
            record = json.loads(data)
            if record.get("kind") != PAIRING_KIND:
                raise PairingError("This is not a journal pairing file.")
            if record.get("version") != PAIRING_VERSION:
                raise PairingError("This pairing file is from a different version of the app.")
            pairing = cls(
                repo=str(record["repo"]),
                branch=str(record["branch"]),
                token=str(record["token"]),
                public_key=base64.b64decode(record["public_key"], validate=True),
            )
        except PairingError:
            raise
        except (ValueError, KeyError, TypeError, AttributeError, binascii.Error) as error:
            raise PairingError("The pairing file is damaged; make a new one.") from error
        if not REPO_PATTERN.match(pairing.repo) or not pairing.token or not pairing.public_key:
            raise PairingError("The pairing file is incomplete; make a new one.")
        return pairing


class CaptureStore:
    """The phone's folder: its pairing, the entry being written, and the outbox."""

    def __init__(self, root: Path):
        self.root = root
        self.draft_dir = root / "draft"
        self.outbox_dir = root / "outbox"

    # --- pairing ---

    @property
    def pairing_path(self) -> Path:
        return self.root / PAIRING_FILE

    def is_paired(self) -> bool:
        return self.pairing_path.is_file()

    def pairing(self) -> Pairing:
        return Pairing.from_json(self.pairing_path.read_bytes())

    def pair(self, data: bytes) -> Pairing:
        """Check a pairing file and keep it. Only this app can read its storage."""
        pairing = Pairing.from_json(data)
        write_atomic(self.pairing_path, pairing.to_json())
        os.chmod(self.pairing_path, 0o600)
        return pairing

    # --- writing ---

    def _draft_path(self, entry_id: str) -> Path:
        return self.draft_dir / f"{entry_id}.json"

    def save_draft(self, entry: Entry) -> None:
        """Seal the entry as it stands. Called at every autosave."""
        data = seal_entry(self.pairing().public_key, entry)
        with CAPTURE_LOCK:
            write_atomic(self._draft_path(entry.id), data)

    def discard_draft(self, entry_id: str) -> None:
        """For an entry whose text was all deleted again."""
        with CAPTURE_LOCK:
            self._draft_path(entry_id).unlink(missing_ok=True)

    def finish(self, entry_id: str) -> None:
        """The entry is done: move it to the outbox, from where it is sent."""
        with CAPTURE_LOCK:
            draft = self._draft_path(entry_id)
            if draft.exists():
                self.outbox_dir.mkdir(parents=True, exist_ok=True)
                os.replace(draft, self.outbox_dir / draft.name)

    def finish_leftover_drafts(self) -> int:
        """Drafts still here at startup belong to an app that was closed mid-entry. The
        phone cannot reopen them (it cannot decrypt), so they become finished entries."""
        if not self.draft_dir.is_dir():
            return 0
        leftovers = list(self.draft_dir.glob("*.json"))
        for draft in leftovers:
            self.finish(draft.stem)
        return len(leftovers)

    def waiting(self) -> list[Path]:
        if not self.outbox_dir.is_dir():
            return []
        return sorted(self.outbox_dir.glob("*.json"))


@dataclass(frozen=True)
class SendReport:
    sent: int
    downloaded: list[str]  # of DOWNLOADED_FILES

    def summary(self) -> str:
        if not self.sent:
            return "nothing to send"
        return f"sent {self.sent} {'entry' if self.sent == 1 else 'entries'}"


def send_outbox(store: CaptureStore, remote: GitHubRemote) -> SendReport:
    """Send every finished entry in one commit, then delete the phone's copies, and
    refresh the settings and prompts. Retries if a computer pushes at the same moment."""
    for _ in range(MAX_ATTEMPTS):
        try:
            return _send_once(store, remote)
        except RemoteMoved:
            continue
    raise SyncError("Another device kept syncing at the same moment; try again shortly.")


def _send_once(store: CaptureStore, remote: GitHubRemote) -> SendReport:
    pairing = store.pairing()
    waiting = store.waiting()
    snapshot = remote.snapshot()
    _check_it_is_the_paired_journal(remote, snapshot.files, pairing)

    changes: dict[str, str | None] = {}
    for path in waiting:
        repo_path = f"{ENTRIES_DIR}/{path.name}"
        # Already there means an earlier send landed but the app stopped before
        # deleting its copy. The copy holds nothing new, and the computer may have
        # edited the entry since, so the repository's version stays.
        if repo_path not in snapshot.files:
            changes[repo_path] = remote.create_blob(path.read_bytes())
    if changes:
        remote.commit(snapshot.head, changes, "Entries from phone")
    for path in waiting:
        path.unlink(missing_ok=True)

    downloaded = []
    for name in DOWNLOADED_FILES:
        sha = snapshot.files.get(name)
        local = store.root / name
        if sha is None or (local.exists() and blob_sha(local.read_bytes()) == sha):
            continue
        write_atomic(local, remote.blob(sha))
        downloaded.append(name)
    return SendReport(sent=len(changes), downloaded=downloaded)


def _check_it_is_the_paired_journal(
    remote: GitHubRemote, files: dict[str, str], pairing: Pairing
) -> None:
    sha = files.get(HEADER_FILE)
    if sha is None:
        raise SyncError(
            f"{remote.repo} holds no journal yet. Run journal sync on your computer first."
        )
    header = VaultHeader.from_json(remote.blob(sha))
    if header.public_key != pairing.public_key:
        raise SyncError(
            f"{remote.repo} now holds a different journal than this phone was paired with. "
            "Nothing was sent; pair the phone again."
        )


def paired_remote(pairing: Pairing) -> GitHubRemote:
    return GitHubRemote(pairing.repo, pairing.token, pairing.branch)
