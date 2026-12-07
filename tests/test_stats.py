"""Stats are checked on synthetic data whose right answers are known in advance."""

import math
from collections import Counter
from datetime import date, datetime, timedelta

import pytest

from journal.entry import Entry
from journal.stats import (
    Streaks,
    calendar_weeks,
    daily_words,
    dictionary,
    fit_line,
    geometric_positions,
    heaps_fit,
    intensity_level,
    intensity_thresholds,
    monthly_usage,
    new_words,
    report,
    streaks,
    tokenize_entries,
    tokens_in_writing_order,
    totals,
    vocabulary,
    week_start,
    weekly_words,
    word_stats,
    writing_times,
    zipf_fit,
)


def entry_on(day: date, body: str, hour: int = 21) -> Entry:
    return Entry.new(body, at=datetime(day.year, day.month, day.day, hour).astimezone())


# --- totals and streaks ---


def test_totals():
    entries = [
        entry_on(date(2026, 12, 1), "one two three"),
        entry_on(date(2026, 12, 1), "four"),
        entry_on(date(2026, 12, 3), "five six"),
    ]
    result = totals(entries)
    assert (result.entries, result.words, result.days_written) == (3, 6, 2)
    assert result.mean_words == 2
    assert result.median_words == 2
    assert result.longest.body == "one two three"
    assert totals([]).longest is None


@pytest.mark.parametrize(
    ("today", "current"),
    [
        (date(2026, 12, 6), 2),  # wrote today
        (date(2026, 12, 7), 2),  # not yet today, but yesterday counts
        (date(2026, 12, 8), 0),  # a whole day missed
    ],
)
def test_streaks(today, current):
    days = {date(2026, 12, d) for d in (1, 2, 3, 5, 6)}
    assert streaks(days, today).current == current
    assert streaks(days, today).longest == 3


def test_no_days_means_no_streak():
    assert streaks(set(), date(2026, 12, 6)) == Streaks(current=0, longest=0)


def test_daily_and_weekly_words():
    sunday = date(2026, 12, 6)
    entries = [
        entry_on(sunday, "a b c"),
        entry_on(sunday, "d"),
        entry_on(sunday - timedelta(days=7), "e f"),
    ]
    assert daily_words(entries)[sunday] == 4
    weeks = weekly_words(entries, today=sunday, weeks=3)
    assert [words for _, words in weeks] == [0, 2, 4]
    assert weeks[-1][0] == week_start(sunday) == date(2026, 11, 30)


def test_calendar_ends_with_this_week_and_blanks_the_future():
    wednesday = date(2026, 12, 9)
    columns = calendar_weeks(wednesday, weeks=2)
    assert len(columns) == 2 and all(len(column) == 7 for column in columns)
    assert columns[-1][0] == date(2026, 12, 7)  # Monday
    assert columns[-1][2] == wednesday
    assert columns[-1][3] is None


def test_writing_times_grid():
    grid = writing_times([entry_on(date(2026, 12, 6), "x", hour=21)])  # a Sunday
    assert grid[6][21] == 1
    assert sum(map(sum, grid)) == 1


def test_intensity_uses_every_shade():
    values = [0, 1, 2, 3, 4, 5, 6, 7, 1000]
    cuts = intensity_thresholds(values, steps=4)
    levels = [intensity_level(v, cuts) for v in values]
    assert levels[0] == 0
    assert sorted(set(levels[1:])) == [1, 2, 3, 4]
    assert levels == sorted(levels)


def test_intensity_with_few_values():
    cuts = intensity_thresholds([5, 5, 9], steps=4)
    assert intensity_level(5, cuts) < intensity_level(9, cuts)


# --- the dictionary ---


def test_dictionary_skips_function_words_and_tracks_first_and_last_use():
    first = entry_on(date(2026, 1, 5), "The heron and the river.")
    second = entry_on(date(2026, 3, 1), "Another heron!")
    stats = word_stats(tokenize_entries([second, first]))

    top = dictionary(stats, limit=3)
    assert top[0].word == "heron"
    assert top[0].count == 2
    assert top[0].first_used == first.created
    assert top[0].last_used == second.created
    assert "the" not in [stat.word for stat in dictionary(stats)]

    fresh = [stat.word for stat in new_words(stats, since=second.created)]
    assert fresh == ["another"]


def test_monthly_usage_fills_quiet_months_with_zero():
    entries = [
        entry_on(date(2026, 1, 5), "snow snow"),
        entry_on(date(2026, 3, 9), "no weather words"),
        entry_on(date(2026, 3, 10), "Snow."),
    ]
    assert monthly_usage(entries, "SNOW") == [
        (date(2026, 1, 1), 2),
        (date(2026, 2, 1), 0),
        (date(2026, 3, 1), 1),
    ]


# --- vocabulary math ---


def test_vocabulary_counts():
    result = vocabulary(Counter({"a": 3, "b": 1, "c": 1}))
    assert (result.tokens, result.distinct, result.hapax) == (5, 3, 2)
    assert result.type_token_ratio == pytest.approx(0.6)
    assert result.hapax_share == pytest.approx(2 / 3)


def test_fit_line_recovers_an_exact_line():
    line = fit_line([(x, 2 + 3 * x) for x in range(5)])
    assert line.slope == pytest.approx(3)
    assert line.intercept == pytest.approx(2)
    assert line.r_squared == pytest.approx(1)


def test_geometric_positions_cover_the_range():
    positions = geometric_positions(1000)
    assert positions[0] == 1 and positions[-1] == 1000
    assert positions == sorted(set(positions))
    assert len(positions) < 60


@pytest.mark.parametrize("exponent", [0.8, 1.0, 1.2])
def test_zipf_fit_recovers_a_known_exponent(exponent):
    counts = Counter({f"w{rank}": round(200_000 / rank**exponent) for rank in range(1, 3000)})
    fit = zipf_fit(counts)
    assert fit.exponent == pytest.approx(exponent, abs=0.03)
    assert fit.r_squared > 0.99


@pytest.mark.parametrize("beta", [0.45, 0.6])
def test_heaps_fit_recovers_a_known_exponent(beta):
    k, total = 4.0, 200_000
    tokens, distinct = [], 0
    for n in range(1, total + 1):
        target = math.ceil(k * n**beta)
        if target > distinct:
            distinct += 1
            tokens.append(f"w{distinct}")
        else:
            tokens.append("w1")
    fit = heaps_fit(tokens)
    assert fit.beta == pytest.approx(beta, abs=0.02)
    assert fit.k == pytest.approx(k, rel=0.2)
    assert fit.r_squared > 0.99


def test_fits_decline_too_little_text():
    assert zipf_fit(Counter({"a": 5, "b": 2})) is None
    assert heaps_fit(["a", "b", "c"]) is None


def test_tokens_follow_writing_order():
    later = entry_on(date(2026, 2, 1), "second")
    earlier = entry_on(date(2026, 1, 1), "first")
    assert tokens_in_writing_order(tokenize_entries([later, earlier])) == ["first", "second"]


# --- the whole report ---


def test_report_gathers_everything():
    now = datetime(2026, 12, 6, 22).astimezone()
    entries = [
        entry_on(date(2026, 11, 2), "the river was cold and the river was loud"),
        entry_on(date(2026, 12, 5), "a lantern by the river"),
        entry_on(date(2026, 12, 6), "lantern light"),
    ]
    result = report(entries, now)
    assert result.totals.entries == 3
    assert result.streaks == Streaks(current=2, longest=2)
    assert result.top_words[0].word == "river"
    assert {stat.word for stat in result.new_this_month} == {"a", "lantern", "by", "light"}
    assert not result.started_this_month
    assert result.vocabulary.tokens == sum(entry.words for entry in entries)
    assert result.zipf is None and result.heaps is None  # too little text to fit


def test_report_of_a_journal_started_this_month():
    now = datetime(2026, 12, 6, 22).astimezone()
    result = report([entry_on(date(2026, 12, 2), "first words")], now)
    assert result.started_this_month


def test_report_of_nothing():
    result = report([], datetime(2026, 12, 6, 22).astimezone())
    assert result.totals.entries == 0
    assert result.first_entry is None and not result.started_this_month
