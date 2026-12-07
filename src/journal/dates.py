"""How dates read in the journal: in sentence case, the way you would say them.

Formatting is done by hand rather than with locale-dependent strftime flags (such as
`%-d`), which differ between platforms.
"""

from __future__ import annotations

from datetime import date, datetime, timedelta


def clock_time(moment: datetime) -> str:
    """9:14 pm"""
    hour = moment.hour % 12 or 12
    suffix = "am" if moment.hour < 12 else "pm"
    return f"{hour}:{moment.minute:02d} {suffix}"


def long_date(moment: datetime) -> str:
    """Sunday 6 December, 9:14 pm"""
    return f"{moment:%A} {moment.day} {moment:%B}, {clock_time(moment)}"


def day_name(moment: datetime, today: date | None = None) -> str:
    """Today, Yesterday, or a weekday with the day of the month: Sunday 6."""
    today = today or date.today()
    if moment.date() == today:
        return "Today"
    if moment.date() == today - timedelta(days=1):
        return "Yesterday"
    return f"{moment:%A} {moment.day}"


def month_heading(moment: datetime) -> str:
    """December 2026"""
    return f"{moment:%B} {moment.year}"


def full_date(day: date) -> str:
    """Sunday 6 December 2026"""
    return f"{day:%A} {day.day} {day:%B} {day.year}"


def short_month(day: date) -> str:
    """Dec"""
    return f"{day:%b}"


def hour_name(hour: int) -> str:
    """midnight, 6 am, noon, 9 pm"""
    if hour == 0:
        return "midnight"
    if hour == 12:
        return "noon"
    return f"{hour % 12} {'am' if hour < 12 else 'pm'}"
