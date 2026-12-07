"""Old-format (version 1) entry files, written exactly the way version 1 wrote them."""

import json
import os

from cryptography.fernet import Fernet

from journal.legacy import legacy_fernet_key

OLD_PASSWORD = "an old password"


def write_v1_entry(folder, name, text, password=OLD_PASSWORD):
    """Mirror of version 1's encrypt_text() + JournalEntry.save()."""
    salt = os.urandom(16)
    token = Fernet(legacy_fernet_key(password, salt)).encrypt(text.encode())
    path = folder / name
    path.write_text(json.dumps({"salt": salt.hex(), "data": token.decode()}))
    return path


V1_TEXT = "Date: 2025-11-16 14:05:33\nLocation: Somewhere, Some County\n\nFirst line.\nSecond line."
