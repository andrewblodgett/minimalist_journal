"""Crash-safe file writing, and the git name for a file's contents."""

from __future__ import annotations

import hashlib
import os
import tempfile
from pathlib import Path


def write_atomic(path: Path, data: bytes) -> None:
    """Write `data` to `path` so readers see either the old file or the new one, never half.

    The bytes go to a temporary file in the same folder, are flushed to disk, and the
    temporary file is then renamed over the target (a rename within one filesystem is
    atomic). A crash at any point leaves the previous version intact.
    """
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temp_name = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.", suffix=".tmp")
    try:
        with os.fdopen(handle, "wb") as temp:
            temp.write(data)
            temp.flush()
            os.fsync(temp.fileno())
        os.replace(temp_name, path)
    except BaseException:
        Path(temp_name).unlink(missing_ok=True)
        raise


def blob_sha(data: bytes) -> str:
    """The SHA git (and so GitHub) gives a file with these bytes. Sync compares files by
    it, and the editor uses it to notice that sync replaced the entry it has open."""
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
