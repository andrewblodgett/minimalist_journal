"""Remembering secrets in the operating system's keychain.

On Linux this is the Secret Service (GNOME Keyring or KWallet). When no keychain is
available, every function here quietly does nothing and the app asks for the
passphrase instead.

The `keyring` package is imported on first use rather than at startup: it takes about
50 ms to import, and the blank page the app opens to never needs it.
"""

from __future__ import annotations

import base64
import contextlib
from types import ModuleType

SERVICE = "minimalist-journal"


def _keyring() -> ModuleType:
    import keyring
    import keyring.errors

    return keyring


def available() -> bool:
    keyring = _keyring()
    try:
        backend = keyring.get_keyring()
    except keyring.errors.KeyringError:
        return False
    # keyring falls back to a "fail" backend (priority 0) when nothing usable exists.
    return getattr(backend, "priority", 0) > 0


def _set(account: str, secret: str) -> bool:
    keyring = _keyring()
    try:
        keyring.set_password(SERVICE, account, secret)
        return True
    except keyring.errors.KeyringError:
        return False


def _get(account: str) -> str | None:
    keyring = _keyring()
    try:
        return keyring.get_password(SERVICE, account)
    except keyring.errors.KeyringError:
        return None


def _delete(account: str) -> None:
    keyring = _keyring()
    with contextlib.suppress(keyring.errors.KeyringError):
        keyring.delete_password(SERVICE, account)


def remember_seed(vault_fingerprint: str, seed: bytes) -> bool:
    return _set(f"seed:{vault_fingerprint}", base64.b64encode(seed).decode("ascii"))


def recall_seed(vault_fingerprint: str) -> bytes | None:
    stored = _get(f"seed:{vault_fingerprint}")
    return base64.b64decode(stored) if stored else None


def forget_seed(vault_fingerprint: str) -> None:
    _delete(f"seed:{vault_fingerprint}")


def store_token(repo: str, token: str) -> bool:
    return _set(f"github:{repo}", token)


def load_token(repo: str) -> str | None:
    return _get(f"github:{repo}")
