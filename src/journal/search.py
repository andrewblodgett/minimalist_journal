"""Keyword search: every term must appear, case-insensitively. "Quoted phrases" stay whole."""

from __future__ import annotations

import re
import shlex

from journal.entry import Entry


def parse_query(query: str) -> list[str]:
    try:
        parts = shlex.split(query)
    except ValueError:  # an unbalanced quote: fall back to plain words
        parts = query.split()
    return [part for part in (p.strip() for p in parts) if part]


def _pattern(term: str) -> re.Pattern[str]:
    return re.compile(re.escape(term), re.IGNORECASE)


def search(entries: list[Entry], query: str) -> list[Entry]:
    """Entries containing every term, in their original order (newest first)."""
    patterns = [_pattern(term) for term in parse_query(query)]
    if not patterns:
        return list(entries)
    return [e for e in entries if all(p.search(e.body) for p in patterns)]


def match_spans(text: str, query: str) -> list[tuple[int, int]]:
    """Character ranges to highlight, merged where they overlap."""
    spans = sorted(
        (match.start(), match.end())
        for term in parse_query(query)
        for match in _pattern(term).finditer(text)
    )
    merged: list[tuple[int, int]] = []
    for start, end in spans:
        if merged and start <= merged[-1][1]:
            merged[-1] = (merged[-1][0], max(end, merged[-1][1]))
        else:
            merged.append((start, end))
    return merged
