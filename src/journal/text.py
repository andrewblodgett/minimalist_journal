"""Small text utilities shared by the editor, search, and stats."""

from __future__ import annotations

import re

# A "word" for vocabulary purposes: letters, optionally joined by an apostrophe
# (don't, o'clock) or hyphen (well-known). Digits and punctuation are ignored.
RIGHT_SINGLE_QUOTE = "\u2019"  # the curly apostrophe phone keyboards insert
_WORD = re.compile(r"[^\W\d_]+(?:['\u2019-][^\W\d_]+)*")


def word_count(text: str) -> int:
    """Words as a reader would count them: runs of non-space characters."""
    return len(text.split())


def tokenize(text: str) -> list[str]:
    """Lowercase words for search and vocabulary statistics."""
    straightened = text.replace(RIGHT_SINGLE_QUOTE, "'")
    return [word.lower() for word in _WORD.findall(straightened)]


def preview(text: str, limit: int = 160) -> str:
    """The first line of an entry, trimmed to `limit` characters for list views."""
    first_line = next((line.strip() for line in text.splitlines() if line.strip()), "")
    if len(first_line) <= limit:
        return first_line
    return first_line[: limit - 1].rstrip() + "…"
