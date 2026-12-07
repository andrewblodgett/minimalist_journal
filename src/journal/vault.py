"""The vault: a folder of encrypted entries plus the header that describes its keys.

Layout on disk (the same layout is mirrored to the private GitHub repo):

    vault.json          public key, Argon2id parameters, passphrase-wrapped private seed
    settings.json       appearance settings (plaintext, not secret)
    entries/<id>.json   one sealed entry per file

`Vault` can only write: sealing needs nothing but the public key, so new entries can be
saved without unlocking. `UnlockedVault` holds the private seed and can also read.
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
from journal.files import write_atomic

HEADER_FILE = "vault.json"
ENTRIES_DIR = "entries"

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


def open_entry(seed: bytes, data: bytes) -> Entry:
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
    entry = Entry.from_json(crypto.open_sealed(seed, sealed, _associated_data(entry_id)))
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

    def delete(self, entry_id: str) -> None:
        with VAULT_WRITE_LOCK:
            self.path_for(entry_id).unlink(missing_ok=True)

    # --- unlocking ---

    def unlock(self, passphrase: str) -> UnlockedVault:
        seed = crypto.unwrap_seed(self.header.wrapped_seed, passphrase, self.header.kdf)
        return UnlockedVault(self.root, self.header, seed)

    def unlock_with_seed(self, seed: bytes) -> UnlockedVault:
        """Unlock with a remembered seed, checking it really belongs to this vault."""
        if crypto.public_key_from_seed(seed) != self.public_key:
            raise crypto.WrongPassphrase("the remembered key belongs to a different journal")
        return UnlockedVault(self.root, self.header, seed)


class UnlockedVault(Vault):
    def __init__(self, root: Path, header: VaultHeader, seed: bytes):
        super().__init__(root, header)
        self.seed = seed

    def load(self, entry_id: str) -> Entry:
        return open_entry(self.seed, self.path_for(entry_id).read_bytes())

    def load_all(self) -> LoadResult:
        """Decrypt every entry, newest first.

        A file whose name differs from the entry id inside it is a conflict copy made by
        sync (two devices edited the same entry). It is re-saved as a separate entry
        with a fresh id, so both versions survive and appear in the list.
        """
        entries: list[Entry] = []
        unreadable: list[Path] = []
        for path in self.entry_paths():
            try:
                entry = open_entry(self.seed, path.read_bytes())
            except (crypto.DecryptionError, ValueError, KeyError):
                unreadable.append(path)
                continue
            if path.stem != entry.id:
                entry = replace(entry, id=str(uuid.uuid4()))
                with VAULT_WRITE_LOCK:
                    self.save(entry)
                    path.unlink()
            entries.append(entry)
        entries.sort(key=lambda entry: entry.created, reverse=True)
        return LoadResult(entries, unreadable)

    def change_passphrase(self, new_passphrase: str) -> None:
        kdf = crypto.KdfParams.fresh()
        self.header = replace(
            self.header, kdf=kdf, wrapped_seed=crypto.wrap_seed(self.seed, new_passphrase, kdf)
        )
        write_atomic(self.root / HEADER_FILE, self.header.to_json())
