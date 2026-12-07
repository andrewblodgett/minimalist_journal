"""The first test on a new phone: can it run capture mode at all?

Build it with `scripts/build_apk.sh --spike`. Each check reports what it found, so a
failure says exactly what is missing. The one that matters most is ML-KEM: capture
mode seals entries with the X-Wing hybrid, and the phone never falls back to anything
weaker, so if the phone's `cryptography` lacks ML-KEM, capture mode cannot run yet.
"""

from __future__ import annotations

import platform
import sys
from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

import httpx

ZEN_URL = "https://api.github.com/zen"  # public, no token needed
LAUNCH_FILE = "spike-launches.txt"


@dataclass(frozen=True)
class Check:
    name: str
    passed: bool
    detail: str


def _check(name: str, test: Callable[[], str]) -> Check:
    """Run one check; whatever it raises becomes the reason it failed."""
    try:
        return Check(name, True, test())
    except Exception as error:  # a spike reports every failure rather than stopping
        return Check(name, False, f"{type(error).__name__}: {error}")


def python_version() -> str:
    return f"{platform.python_implementation()} {sys.version.split()[0]} on {sys.platform}"


def cryptography_version() -> str:
    import cryptography
    from cryptography.hazmat.backends.openssl.backend import backend

    return f"cryptography {cryptography.__version__}, {backend.openssl_version_text()}"


def x_wing_round_trip() -> str:
    from journal import crypto

    seed = crypto.generate_seed()
    public_key = crypto.public_key_from_seed(seed)
    sealed = crypto.seal(public_key, b"a test entry", b"spike")
    if crypto.open_sealed(seed, sealed, b"spike") != b"a test entry":
        raise ValueError("decrypted text differs from what was sealed")
    return "sealed and opened a test message (ML-KEM-768 + X25519)"


def storage_persists(storage: Path) -> str:
    """Counts launches in a file. A count above 1 shows storage survives a restart."""
    storage.mkdir(parents=True, exist_ok=True)
    marker = storage / LAUNCH_FILE
    launches = marker.read_text().splitlines() if marker.exists() else []
    launches.append(datetime.now().isoformat(timespec="seconds"))
    marker.write_text("\n".join(launches) + "\n")
    count = len(launches)
    hint = "" if count > 1 else "; close and reopen the app to check it persists"
    return f"launch {count} recorded in {storage}{hint}"


def github_reachable(client: httpx.Client | None = None) -> str:
    client = client or httpx.Client(timeout=15)
    response = client.get(ZEN_URL, headers={"User-Agent": "minimalist-journal"})
    response.raise_for_status()
    return f"api.github.com answered: {response.text.strip()!r}"


def run_checks(storage: Path, include_network: bool = True) -> list[Check]:
    checks = [
        _check("Python", python_version),
        _check("cryptography", cryptography_version),
        _check("X-Wing", x_wing_round_trip),
        _check("Storage", lambda: storage_persists(storage)),
    ]
    if include_network:
        checks.append(_check("HTTPS", github_reachable))
    return checks
