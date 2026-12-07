"""Numbers about your writing. Every function here is pure: entries in, numbers out.

Two fits describe your vocabulary, both straight lines on log-log axes found by least
squares (`statistics.linear_regression`):

- Zipf's law: the r-th most frequent word appears about C / r^s times, so
  log f = log C - s log r. Natural language usually gives s near 1.
- Heaps' law: after n words you have used about V(n) = K n^beta distinct words, so
  log V = log K + beta log n, with beta typically between 0.4 and 0.6. Unlike the plain
  type-token ratio (distinct / total), beta does not shrink just because you wrote more.

R^2 is reported with each fit, so you can see how straight the line really is.
"""

from __future__ import annotations

import math
import statistics
from collections import Counter
from collections.abc import Iterable
from dataclasses import dataclass
from datetime import date, datetime, timedelta

from journal.entry import Entry
from journal.text import tokenize

# Common English function words, left out of the personal dictionary (but not the fits).
_STOPWORD_TEXT = """
    a about above after again against all am an and any are aren't as at be because been
    before being below between both but by can can't cannot could couldn't did didn't do
    does doesn't doing don't down during each few for from further get got had hadn't has
    hasn't have haven't having he he'd he'll he's her here here's hers herself him himself
    his how how's i i'd i'll i'm i've if in into is isn't it it's its itself just let's me
    more most much mustn't my myself no nor not now of off on once only or other ought our
    ours ourselves out over own really same shan't she she'd she'll she's should shouldn't
    so some still such than that that's the their theirs them themselves then there there's
    these they they'd they'll they're they've this those through to too under until up
    us very was wasn't we we'd we'll we're we've were weren't what what's when when's where
    where's which while who who's whom why why's will with won't would wouldn't you you'd
    you'll you're you've your yours yourself yourselves also even like one two get go going
    gonna yeah ok okay oh
"""
STOPWORDS = frozenset(_STOPWORD_TEXT.split())


# A year of weeks, plus the partly finished current one.
CALENDAR_WEEKS = 53

# --- totals ---


@dataclass(frozen=True)
class Totals:
    entries: int
    words: int
    days_written: int
    mean_words: float
    median_words: float
    longest: Entry | None


def totals(entries: list[Entry]) -> Totals:
    counts = [entry.words for entry in entries]
    return Totals(
        entries=len(entries),
        words=sum(counts),
        days_written=len({entry.created.date() for entry in entries}),
        mean_words=statistics.fmean(counts) if counts else 0.0,
        median_words=statistics.median(counts) if counts else 0.0,
        longest=max(entries, key=lambda entry: entry.words, default=None),
    )


# --- streaks and time ---


@dataclass(frozen=True)
class Streaks:
    current: int
    longest: int


def streaks(days: set[date], today: date) -> Streaks:
    """Runs of consecutive days with at least one entry. Today's streak is still alive
    if you wrote yesterday: it only breaks once a whole day passes without writing."""
    longest = run = 0
    previous: date | None = None
    for day in sorted(days):
        run = run + 1 if previous is not None and day - previous == timedelta(days=1) else 1
        longest = max(longest, run)
        previous = day

    current = 0
    day = today if today in days else today - timedelta(days=1)
    while day in days:
        current += 1
        day -= timedelta(days=1)
    return Streaks(current=current, longest=longest)


def daily_words(entries: Iterable[Entry]) -> dict[date, int]:
    words: dict[date, int] = Counter()
    for entry in entries:
        words[entry.created.date()] += entry.words
    return dict(words)


def week_start(day: date) -> date:
    """The Monday of the week holding `day`."""
    return day - timedelta(days=day.weekday())


def calendar_weeks(today: date, weeks: int = CALENDAR_WEEKS) -> list[list[date | None]]:
    """Columns of Monday-to-Sunday dates for a heatmap, oldest week first, ending with
    the week holding today. Days after today are None."""
    first = week_start(today) - timedelta(weeks=weeks - 1)
    columns = []
    for week in range(weeks):
        monday = first + timedelta(weeks=week)
        days = [monday + timedelta(days=offset) for offset in range(7)]
        columns.append([day if day <= today else None for day in days])
    return columns


def weekly_words(entries: Iterable[Entry], today: date, weeks: int = 52) -> list[tuple[date, int]]:
    """Words written in each of the last `weeks` weeks (Mondays), oldest first."""
    first = week_start(today) - timedelta(weeks=weeks - 1)
    totals_by_week = Counter()
    for entry in entries:
        monday = week_start(entry.created.date())
        if monday >= first:
            totals_by_week[monday] += entry.words
    return [
        (first + timedelta(weeks=week), totals_by_week[first + timedelta(weeks=week)])
        for week in range(weeks)
    ]


def writing_times(entries: Iterable[Entry]) -> list[list[int]]:
    """Entries started in each hour of each weekday: 7 rows (Monday first) of 24."""
    grid = [[0] * 24 for _ in range(7)]
    for entry in entries:
        grid[entry.created.weekday()][entry.created.hour] += 1
    return grid


def intensity_thresholds(values: Iterable[int], steps: int = 4) -> list[float]:
    """Cut points that split the non-zero values into `steps` equal-sized groups
    (quantiles), so a heatmap uses all its shades even when one day dwarfs the rest.
    A value v gets level 1 + (number of thresholds below v); zero stays level 0."""
    positive = sorted(value for value in values if value > 0)
    if len(positive) < steps:
        return sorted(set(positive))[:-1]
    return statistics.quantiles(positive, n=steps, method="inclusive")


def intensity_level(value: int, thresholds: list[float]) -> int:
    if value <= 0:
        return 0
    return 1 + sum(1 for cut in thresholds if value > cut)


# --- the personal dictionary ---


@dataclass
class WordStat:
    word: str
    count: int
    first_used: datetime
    last_used: datetime


# Each entry with its words, oldest first. Tokenizing is the slowest part of the numbers,
# so `report` does it once and hands the result to everything that reads words.
TokenizedEntries = list[tuple[Entry, list[str]]]


def tokenize_entries(entries: Iterable[Entry]) -> TokenizedEntries:
    return [(entry, tokenize(entry.body)) for entry in sorted(entries, key=lambda e: e.created)]


def word_stats(written: TokenizedEntries) -> dict[str, WordStat]:
    """Every word you have used, with how often and when first and last."""
    found: dict[str, WordStat] = {}
    for entry, tokens in written:
        for word in tokens:
            stat = found.get(word)
            if stat is None:
                found[word] = WordStat(word, 1, entry.created, entry.created)
            else:
                stat.count += 1
                stat.last_used = entry.created
    return found


def dictionary(stats: dict[str, WordStat], limit: int = 50) -> list[WordStat]:
    """Your most used words, leaving out common function words."""
    kept = [stat for word, stat in stats.items() if word not in STOPWORDS]
    kept.sort(key=lambda stat: (-stat.count, stat.word))
    return kept[:limit]


def new_words(
    stats: dict[str, WordStat], since: datetime, limit: int | None = 30
) -> list[WordStat]:
    """Words used for the first time on or after `since`, most used first."""
    fresh = [stat for stat in stats.values() if stat.first_used >= since]
    fresh.sort(key=lambda stat: (-stat.count, stat.word))
    return fresh[:limit]


def monthly_usage(entries: Iterable[Entry], word: str) -> list[tuple[date, int]]:
    """How often `word` appears in each month, from your first entry to your last,
    months without it included as zero."""
    entries = sorted(entries, key=lambda e: e.created)
    if not entries:
        return []
    word = word.lower()
    counts = Counter()
    for entry in entries:
        month = entry.created.date().replace(day=1)
        counts[month] += sum(1 for token in tokenize(entry.body) if token == word)
    month = entries[0].created.date().replace(day=1)
    last = entries[-1].created.date().replace(day=1)
    series = []
    while month <= last:
        series.append((month, counts[month]))
        month = (month + timedelta(days=32)).replace(day=1)
    return series


# --- vocabulary math ---


@dataclass(frozen=True)
class Vocabulary:
    tokens: int
    distinct: int
    hapax: int  # words used exactly once

    @property
    def type_token_ratio(self) -> float:
        return self.distinct / self.tokens if self.tokens else 0.0

    @property
    def hapax_share(self) -> float:
        return self.hapax / self.distinct if self.distinct else 0.0


def vocabulary(counts: Counter) -> Vocabulary:
    return Vocabulary(
        tokens=sum(counts.values()),
        distinct=len(counts),
        hapax=sum(1 for count in counts.values() if count == 1),
    )


@dataclass(frozen=True)
class LineFit:
    """y = intercept + slope * x, fitted by least squares, with its R^2."""

    slope: float
    intercept: float
    r_squared: float
    points: list[tuple[float, float]]  # the (x, y) pairs the line was fitted to


def fit_line(points: list[tuple[float, float]]) -> LineFit | None:
    if len(points) < 3:
        return None
    xs, ys = zip(*points, strict=True)
    if len(set(xs)) < 2 or len(set(ys)) < 2:
        return None
    slope, intercept = statistics.linear_regression(xs, ys)
    r = statistics.correlation(xs, ys)
    return LineFit(slope, intercept, r * r, list(points))


def geometric_positions(limit: int, start: int = 1, ratio: float = 1.2) -> list[int]:
    """Integers from `start` to `limit`, spaced evenly on a log scale. Sampling this way
    stops the long tail of a distribution from outweighing its head in a fit."""
    positions, value = [], float(start)
    while value <= limit:
        position = round(value)
        if not positions or position != positions[-1]:
            positions.append(position)
        value *= ratio
    if positions and positions[-1] != limit:
        positions.append(limit)
    return positions


@dataclass(frozen=True)
class ZipfFit:
    exponent: float  # s in f(r) = C / r^s
    r_squared: float
    line: LineFit  # in log10 space: x = log rank, y = log frequency


def zipf_fit(counts: Counter, min_count: int = 2) -> ZipfFit | None:
    """Fit log frequency against log rank over words used at least `min_count` times
    (words used once all tie for last place and would flatten the tail)."""
    frequencies = sorted((c for c in counts.values() if c >= min_count), reverse=True)
    if len(frequencies) < 10:
        return None
    points = [
        (math.log10(rank), math.log10(frequencies[rank - 1]))
        for rank in geometric_positions(len(frequencies))
    ]
    line = fit_line(points)
    if line is None:
        return None
    return ZipfFit(exponent=-line.slope, r_squared=line.r_squared, line=line)


@dataclass(frozen=True)
class HeapsFit:
    k: float
    beta: float
    r_squared: float
    line: LineFit  # in log10 space: x = log words written, y = log distinct words


def heaps_fit(tokens_in_order: list[str], start: int = 10) -> HeapsFit | None:
    """Fit log distinct-words-so-far against log words-so-far, reading your entries in
    the order you wrote them."""
    if len(tokens_in_order) < start * 10:
        return None
    seen: set[str] = set()
    growth = []  # distinct words after each token
    for token in tokens_in_order:
        seen.add(token)
        growth.append(len(seen))
    points = [
        (math.log10(n), math.log10(growth[n - 1]))
        for n in geometric_positions(len(tokens_in_order), start=start)
    ]
    line = fit_line(points)
    if line is None:
        return None
    return HeapsFit(k=10**line.intercept, beta=line.slope, r_squared=line.r_squared, line=line)


def tokens_in_writing_order(written: TokenizedEntries) -> list[str]:
    return [token for _, tokens in written for token in tokens]


# --- everything the numbers screen and `journal stats` show ---


@dataclass(frozen=True)
class Report:
    today: date
    month_start: datetime  # the first moment of this month, for "new words this month"
    first_entry: datetime | None
    totals: Totals
    streaks: Streaks
    daily: dict[date, int]
    weekly: list[tuple[date, int]]
    times: list[list[int]]
    words: dict[str, WordStat]
    top_words: list[WordStat]
    new_this_month: list[WordStat]
    vocabulary: Vocabulary
    zipf: ZipfFit | None
    heaps: HeapsFit | None

    @property
    def started_this_month(self) -> bool:
        """True while every word is "new this month", which makes that list meaningless."""
        return self.first_entry is not None and self.first_entry >= self.month_start


def report(entries: list[Entry], now: datetime) -> Report:
    """Compute every number at once. `now` must be timezone-aware, like entry dates."""
    written = tokenize_entries(entries)
    words = word_stats(written)
    counts = Counter({word: stat.count for word, stat in words.items()})
    daily = daily_words(entries)
    month_start = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    return Report(
        today=now.date(),
        month_start=month_start,
        first_entry=min((entry.created for entry in entries), default=None),
        totals=totals(entries),
        streaks=streaks(set(daily), now.date()),
        daily=daily,
        weekly=weekly_words(entries, now.date(), weeks=CALENDAR_WEEKS),
        times=writing_times(entries),
        words=words,
        top_words=dictionary(words, limit=30),
        new_this_month=new_words(words, since=month_start, limit=None),
        vocabulary=vocabulary(counts),
        zipf=zipf_fit(counts),
        heaps=heaps_fit(tokens_in_writing_order(written)),
    )
