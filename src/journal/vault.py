"""The vault: a folder of encrypted entries plus the header that describes its keys.

Layout on disk (the same layout is mirrored to the private GitHub repo):

    vault.json          public key, Argon2id parameters, passphrase-wrapped private seed
    settings.json       appearance settings (plaintext, not secret)
    entries/<id>.json   one sealed entry per file

`Vault` can only write: sealing needs nothing but the public key, so new entries can be
saved without unlocking. `UnlockedVault` holds the private seed and can also read.

A file in `entries/` whose name is not the id inside it is a *conflict copy*: a second
version of an entry, kept when two devices changed the same entry (see `sync.py`) or
when sync replaced the entry open in the editor. `load_all` turns each into an entry of
its own.
"""

from __future__ import annotations

import hashlib
import json
import threading
import uuid
from dataclasses import dataclass, replace
from pathlib import Path

from journal import crypto
from journal.entry import FORMAT_VERSION, Entry
from journal.files import blob_sha, write_atomic

HEADER_FILE = "vault.json"
ENTRIES_DIR = "entries"

# Conflict copies become entries with ids derived from their file names, so every device
# that converts the same copy arrives at the same id.
CONFLICT_COPY_NAMESPACE = uuid.UUID("6f1c3a52-9d0e-4b8a-a1f7-3c5e2d9b8a40")

# Held while writing vault files, so sync never replaces a file in the instant an
# autosave writes it. One journal is open per process, so one lock is enough.
VAULT_WRITE_LOCK = threading.RLock()


class VaultError(Exception):
    """The folder is not a vault, or its header is damaged."""


@dataclass(frozen=True)
class VaultHeader:
    public_key: bytes
    kdf: crypto.KdfParams
    wrapped_seed: crypto.WrappedSeed

    def to_json(self) -> bytes:
        record = {
            "format": FORMAT_VERSION,
            "public_key": crypto.b64encode(self.public_key),
            "kdf": {
                "name": "argon2id",
                "salt": crypto.b64encode(self.kdf.salt),
                "memory_kib": self.kdf.memory_kib,
                "iterations": self.kdf.iterations,
                "lanes": self.kdf.lanes,
            },
            "wrapped_seed": {
                "nonce": crypto.b64encode(self.wrapped_seed.nonce),
                "ciphertext": crypto.b64encode(self.wrapped_seed.ciphertext),
            },
        }
        return json.dumps(record, indent=2).encode("utf-8")

    @classmethod
    def from_json(cls, data: bytes) -> VaultHeader:
        try:
            record = json.loads(data)
            if record["format"] != FORMAT_VERSION or record["kdf"]["name"] != "argon2id":
                raise VaultError(f"unsupported vault format {record['format']}")
            kdf = record["kdf"]
            return cls(
                public_key=crypto.b64decode(record["public_key"]),
                kdf=crypto.KdfParams(
                    salt=crypto.b64decode(kdf["salt"]),
                    memory_kib=int(kdf["memory_kib"]),
                    iterations=int(kdf["iterations"]),
                    lanes=int(kdf["lanes"]),
                ),
                wrapped_seed=crypto.WrappedSeed(
                    nonce=crypto.b64decode(record["wrapped_seed"]["nonce"]),
                    ciphertext=crypto.b64decode(record["wrapped_seed"]["ciphertext"]),
                ),
            )
        except (KeyError, ValueError, TypeError) as error:
            raise VaultError("vault.json is damaged") from error


def key_fingerprint(public_key: bytes) -> str:
    """A short, stable name for a journal's key (the keychain account, and what a paired
    phone shows so you can check it matches the computer)."""
    return hashlib.sha256(public_key).hexdigest()[:16]


def _associated_data(entry_id: str) -> bytes:
    # Binding the id means a sealed entry cannot be passed off as a different entry.
    return f"minimalist-journal/entry/v{FORMAT_VERSION}/{entry_id}".encode()


def seal_entry(public_key: bytes, entry: Entry) -> bytes:
    """The bytes of an entry file. Needs only the public key."""
    sealed = crypto.seal(public_key, entry.to_json(), _associated_data(entry.id))
    record = {
        "v": FORMAT_VERSION,
        "id": entry.id,
        "kem_ct": crypto.b64encode(sealed.kem_ciphertext),
        "nonce": crypto.b64encode(sealed.nonce),
        "ct": crypto.b64encode(sealed.ciphertext),
    }
    return json.dumps(record).encode("utf-8")


def conflict_copy_name(file_name: str, sha: str) -> str:
    """The file name for a second version of the entry stored in `file_name`, where
    `sha` is the blob SHA of that version."""
    return f"{file_name.removesuffix('.json')}.conflict-{sha[:8]}.json"


def open_entry(key: crypto.PrivateKey, data: bytes) -> Entry:
    try:
        record = json.loads(data)
        sealed = crypto.Sealed(
            kem_ciphertext=crypto.b64decode(record["kem_ct"]),
            nonce=crypto.b64decode(record["nonce"]),
            ciphertext=crypto.b64decode(record["ct"]),
        )
        entry_id = record["id"]
    except (KeyError, ValueError, TypeError) as error:
        raise crypto.DecryptionError("entry file is damaged") from error
    entry = Entry.from_json(crypto.open_sealed(key, sealed, _associated_data(entry_id)))
    if entry.id != entry_id:
        raise crypto.DecryptionError("entry id does not match its envelope")
    return entry


@dataclass(frozen=True)
class LoadResult:
    entries: list[Entry]  # newest first
    unreadable: list[Path]  # files that failed to decrypt; never deleted automatically


class Vault:
    def __init__(self, root: Path, header: VaultHeader):
        self.root = root
        self.header = header

    # --- creating and opening ---

    @staticmethod
    def exists(root: Path) -> bool:
        return (root / HEADER_FILE).is_file()

    @classmethod
    def create(cls, root: Path, passphrase: str) -> UnlockedVault:
        if cls.exists(root):
            raise VaultError(f"a journal already exists at {root}")
        seed = crypto.generate_seed()
        kdf = crypto.KdfParams.fresh()
        header = VaultHeader(
            public_key=crypto.public_key_from_seed(seed),
            kdf=kdf,
            wrapped_seed=crypto.wrap_seed(seed, passphrase, kdf),
        )
        (root / ENTRIES_DIR).mkdir(parents=True, exist_ok=True)
        write_atomic(root / HEADER_FILE, header.to_json())
        return UnlockedVault(root, header, seed)

    @classmethod
    def open(cls, root: Path) -> Vault:
        try:
            data = (root / HEADER_FILE).read_bytes()
        except FileNotFoundError as error:
            raise VaultError(f"no journal at {root}") from error
        return cls(root, VaultHeader.from_json(data))

    # --- facts that need no secret ---

    @property
    def public_key(self) -> bytes:
        return self.header.public_key

    @property
    def fingerprint(self) -> str:
        return key_fingerprint(self.public_key)

    @property
    def entries_dir(self) -> Path:
        return self.root / ENTRIES_DIR

    def entry_paths(self) -> list[Path]:
        if not self.entries_dir.is_dir():
            return []
        return sorted(self.entries_dir.glob("*.json"))

    def path_for(self, entry_id: str) -> Path:
        return self.entries_dir / f"{entry_id}.json"

    # --- writing (no unlock needed) ---

    def save(self, entry: Entry) -> Path:
        path = self.path_for(entry.id)
        data = seal_entry(self.public_key, entry)
        with VAULT_WRITE_LOCK:
            write_atomic(path, data)
        return path

    def file_sha(self, entry_id: str) -> str | None:
        """The blob SHA of an entry's file as it is on disk now, or None if there is none."""
        try:
            return blob_sha(self.path_for(entry_id).read_bytes())
        except FileNotFoundError:
            return None

    def save_edit(self, entry: Entry, on_disk: str | None) -> str:
        """Save an entry the editor has open, and return the new file's blob SHA.

        `on_disk` is the SHA the editor last saw for this entry's file (None for an entry
        it created). If the file holds something else now, sync brought in another
        device's edit of the same entry. The editor cannot merge (it may not even be able
        to read it), so that version is kept as a conflict copy before this one is written.
        """
        path = self.path_for(entry.id)
        data = seal_entry(self.public_key, entry)
        with VAULT_WRITE_LOCK:
            current = self.file_sha(entry.id)
            if current is not None and current != on_disk:
                path.rename(path.with_name(conflict_copy_name(path.name, current)))
            write_atomic(path, data)
        return blob_sha(data)

    def delete(self, entry_id: str) -> None:
        with VAULT_WRITE_LOCK:
            self.path_for(entry_id).unlink(missing_ok=True)

    # --- unlocking ---

    def unlock(self, passphrase: str) -> UnlockedVault:
        seed = crypto.unwrap_seed(self.header.wrapped_seed, passphrase, self.header.kdf)
        return UnlockedVault(self.root, self.header, seed)

    def unlock_with_seed(self, seed: bytes) -> UnlockedVault:
        """Unlock with a remembered seed, checking it really belongs to this vault."""
        unlocked = UnlockedVault(self.root, self.header, seed)
        if unlocked.key.public_key != self.public_key:
            raise crypto.WrongPassphrase("the remembered key belongs to a different journal")
        return unlocked


@dataclass(frozen=True)
class _Decrypted:
    """An entry as last read from disk, with what its file looked like then."""

    stamp: tuple[int, int, int]  # inode, modification time (ns), size
    entry: Entry


def _stamp(path: Path) -> tuple[int, int, int]:
    # `write_atomic` always renames a new file into place, so every rewrite changes the
    # inode even when the size and the clock tick happen to match.
    status = path.stat()
    return (status.st_ino, status.st_mtime_ns, status.st_size)


class UnlockedVault(Vault):
    def __init__(self, root: Path, header: VaultHeader, seed: bytes):
        super().__init__(root, header)
        self.seed = seed
        self.key = crypto.PrivateKey.from_seed(seed)
        self._decrypted: dict[Path, _Decrypted] = {}

    def load(self, entry_id: str) -> Entry:
        return open_entry(self.key, self.path_for(entry_id).read_bytes())

    def newer_version(self, entry_id: str, on_disk: str | None) -> tuple[Entry, str] | None:
        """The entry and its file's blob SHA, if the file no longer has the SHA `on_disk`.
        None when it is unchanged, gone, or unreadable."""
        try:
            data = self.path_for(entry_id).read_bytes()
        except FileNotFoundError:
            return None
        sha = blob_sha(data)
        if sha == on_disk:
            return None
        try:
            return open_entry(self.key, data), sha
        except (crypto.DecryptionError, ValueError, KeyError):
            return None

    def load_all(self) -> LoadResult:
        """Decrypt every entry, newest first.

        Files unchanged since the last call are not decrypted again, so reloading after
        a sync costs only what the sync changed. Conflict copies are settled here: see
        `_settle_conflict_copies`.
        """
        decrypted: dict[Path, _Decrypted] = {}
        entries: list[Entry] = []
        copies: list[tuple[Path, Entry]] = []
        unreadable: list[Path] = []
        for path in self.entry_paths():
            try:
                stamp = _stamp(path)
                known = self._decrypted.get(path)
                if known is not None and known.stamp == stamp:
                    entry = known.entry
                else:
                    entry = open_entry(self.key, path.read_bytes())
            except FileNotFoundError:
                continue  # deleted by sync while we were reading
            except (crypto.DecryptionError, ValueError, KeyError):
                unreadable.append(path)
                continue
            if path.stem == entry.id:
                decrypted[path] = _Decrypted(stamp, entry)
                entries.append(entry)
            else:
                copies.append((path, entry))
        entries += self._settle_conflict_copies(copies, entries, decrypted)
        self._decrypted = decrypted
        entries.sort(key=lambda entry: entry.created, reverse=True)
        return LoadResult(entries, unreadable)

    def _settle_conflict_copies(
        self,
        copies: list[tuple[Path, Entry]],
        entries: list[Entry],
        decrypted: dict[Path, _Decrypted],
    ) -> list[Entry]:
        """Turn each conflict copy into an entry of its own, unless the same version is
        already here, and delete the copy. Returns the entries this added.

        Two devices may each settle the same copy before syncing again. Because the new
        id comes from the copy's file name, both produce the same id, and because a copy
        matching an existing version is simply dropped, the result is one entry, not two.
        """
        versions = {(entry.created, entry.body) for entry in entries}
        ids = {entry.id for entry in entries}
        added: list[Entry] = []
        for path, copy in copies:
            separate = replace(copy, id=str(uuid.uuid5(CONFLICT_COPY_NAMESPACE, path.stem)))
            with VAULT_WRITE_LOCK:
                if (copy.created, copy.body) not in versions and separate.id not in ids:
                    saved = self.save(separate)
                    decrypted[saved] = _Decrypted(_stamp(saved), separate)
                    versions.add((separate.created, separate.body))
                    ids.add(separate.id)
                    added.append(separate)
                path.unlink(missing_ok=True)
        return added

    def change_passphrase(self, new_passphrase: str) -> None:
        kdf = crypto.KdfParams.fresh()
        self.header = replace(
            self.header, kdf=kdf, wrapped_seed=crypto.wrap_seed(self.seed, new_passphrase, kdf)
        )
        write_atomic(self.root / HEADER_FILE, self.header.to_json())
