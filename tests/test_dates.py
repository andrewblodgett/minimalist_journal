from datetime import date, datetime

from journal.dates import (
    clock_time,
    day_name,
    full_date,
    hour_name,
    long_date,
    month_heading,
    short_month,
)

SUNDAY_EVENING = datetime(2026, 12, 6, 21, 14)


def test_clock_time_uses_twelve_hours():
    assert clock_time(SUNDAY_EVENING) == "9:14 pm"
    assert clock_time(datetime(2026, 1, 1, 0, 5)) == "12:05 am"
    assert clock_time(datetime(2026, 1, 1, 12, 0)) == "12:00 pm"


def test_long_date_reads_in_sentence_case():
    assert long_date(SUNDAY_EVENING) == "Sunday 6 December, 9:14 pm"


def test_day_name_is_relative_near_today():
    assert day_name(SUNDAY_EVENING, today=date(2026, 12, 6)) == "Today"
    assert day_name(SUNDAY_EVENING, today=date(2026, 12, 7)) == "Yesterday"
    assert day_name(SUNDAY_EVENING, today=date(2026, 12, 20)) == "Sunday 6"


def test_month_heading():
    assert month_heading(SUNDAY_EVENING) == "December 2026"


def test_full_date_and_short_month():
    assert full_date(date(2026, 12, 6)) == "Sunday 6 December 2026"
    assert short_month(date(2026, 3, 1)) == "Mar"


def test_hour_names():
    assert [hour_name(h) for h in (0, 6, 12, 18, 21)] == [
        "midnight",
        "6 am",
        "noon",
        "6 pm",
        "9 pm",
    ]
