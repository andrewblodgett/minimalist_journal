"""The journal entry: what gets encrypted, stored, synced, and shown."""

from __future__ import annotations

import json
import uuid
from dataclasses import dataclass, field, replace
from datetime import datetime
from functools import cached_property

from journal.text import word_count

FORMAT_VERSION = 2


def now_local() -> datetime:
    """The current time with the local UTC offset attached."""
    return datetime.now().astimezone()


@dataclass(frozen=True)
class Entry:
    id: str
    created: datetime  # always timezone-aware
    modified: datetime
    body: str
    prompt: str | None = None  # the daily prompt shown when the entry was started
    trackers: dict[str, float] = field(default_factory=dict)  # reserved for custom trackers

    @classmethod
    def new(cls, body: str = "", prompt: str | None = None, at: datetime | None = None) -> Entry:
        moment = at or now_local()
        return cls(id=str(uuid.uuid4()), created=moment, modified=moment, body=body, prompt=prompt)

    def edited(self, body: str, at: datetime | None = None) -> Entry:
        return replace(self, body=body, modified=at or now_local())

    @cached_property
    def words(self) -> int:
        # Counted once per entry: the list's summary line sums this over every entry on
        # each search keystroke. (cached_property stores the count in the instance's
        # __dict__ directly, so it works on a frozen dataclass; `edited` and `replace`
        # build a new instance, which counts afresh.)
        return word_count(self.body)

    def to_json(self) -> bytes:
        record = {
            "id": self.id,
            "created": self.created.isoformat(),
            "modified": self.modified.isoformat(),
            "body": self.body,
            "prompt": self.prompt,
            "trackers": self.trackers,
        }
        return json.dumps(record, ensure_ascii=False).encode("utf-8")

    @classmethod
    def from_json(cls, data: bytes) -> Entry:
        record = json.loads(data.decode("utf-8"))
        return cls(
            id=record["id"],
            created=_aware(datetime.fromisoformat(record["created"])),
            modified=_aware(datetime.fromisoformat(record["modified"])),
            body=record["body"],
            prompt=record.get("prompt"),
            trackers=dict(record.get("trackers") or {}),
        )


def _aware(moment: datetime) -> datetime:
    return moment if moment.tzinfo else moment.astimezone()
