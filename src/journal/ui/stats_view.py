"""Your numbers: totals and streaks, when and how much you write, your own dictionary,
and two classic laws of word statistics fitted to your writing.

The view draws a finished `Report`; the app computes it off the UI thread first.
Keys: Escape goes back to the entries; Ctrl+N starts a new entry.
"""

from __future__ import annotations

import asyncio

import flet as ft

from journal.dates import full_date, hour_name, short_month
from journal.entry import Entry
from journal.stats import (
    Report,
    WordStat,
    calendar_weeks,
    intensity_level,
    intensity_thresholds,
    monthly_usage,
)
from journal.text import tokenize
from journal.themes import sequential_scale
from journal.ui.charts import (
    CELL,
    CHART_WIDTH,
    GAP,
    LABEL_WIDTH,
    STEP,
    cell,
    columns,
    horizontal_bar,
    log_log_plot,
    placed_labels,
    row_labels,
    scale_key,
)
from journal.ui.style import Tokens, detail_text, label, space, tip
from journal.ui.view import View

WEEKDAYS = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
WEEK_BARS_HEIGHT = 64  # px
HOUR_ROW_HEIGHT = 14  # px, one weekday in the "when you write" grid
TOP_WORDS_SHOWN = 20
NEW_WORDS_SHOWN = 40
WORD_COLUMN = 160  # px, the word in each dictionary row
COUNT_COLUMN = 64  # px, its count
NOTE_WIDTH = 560  # px, explanations wrap here (about 70 monospace characters)
PLOT_HEIGHT = 220  # px
LOOKUP_KEY = "lookup"  # scroll target of the word lookup section


class StatsView(View):
    def __init__(self, app, report: Report):
        super().__init__(app)
        self.report = report

    # --- page ---

    def build(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        # Built here, not once in __init__, so a theme changed in settings (opened from
        # this page) shows when you come back.
        self.shades = sequential_scale(tokens.theme)
        top = ft.Row(
            [
                ft.Container(
                    ft.Text("Numbers", style=tokens.body_style(tokens.theme.detail)),
                    expand=True,
                ),
                ft.Row(
                    [
                        label(tokens, "entries", self.app.show_list),
                        label(tokens, "write", self.app.show_editor),
                    ],
                    spacing=space(6),
                ),
            ],
            spacing=space(6),
        )
        self.body = ft.Column(self.sections(), spacing=0, scroll=ft.ScrollMode.AUTO, expand=True)
        page = ft.Column(
            [
                top,
                ft.Container(height=space(2)),
                ft.Divider(height=1, thickness=1, color=tokens.theme.rule),
                ft.Container(self.body, expand=True),
            ],
            spacing=0,
            expand=True,
        )
        return ft.Container(
            content=ft.Container(
                page, max_width=max(tokens.column_width_px, CHART_WIDTH + space(6)), expand=True
            ),
            alignment=ft.Alignment.TOP_CENTER,
            padding=space(8),
            expand=True,
        )

    def sections(self) -> list[ft.Control]:
        if self.report.totals.entries == 0:
            return [self.section(None, self.note("No entries yet, so nothing to count."))]
        return [
            self.section(None, self.headline()),
            self.section("The last year", self.year()),
            self.section("When you write", self.hours()),
            self.section("Your words", self.top_words()),
            self.section("New this month", self.new_this_month()),
            self.section("Look up a word", self.lookup(), key=LOOKUP_KEY),
            self.section("Vocabulary", self.vocabulary()),
            ft.Container(height=space(12)),
        ]

    def section(self, title: str | None, *controls: ft.Control, key: str | None = None):
        tokens: Tokens = self.app.tokens
        heading = (
            [] if title is None else [ft.Text(title, style=tokens.body_style(tokens.theme.detail))]
        )
        return ft.Container(
            ft.Column([*heading, *controls], spacing=space(4)),
            padding=ft.Padding.only(top=space(10)),
            key=ft.ScrollKey(key) if key else None,
        )

    def note(self, text: str, color: str | None = None) -> ft.Control:
        """A sentence of explanation, kept to a readable width."""
        tokens: Tokens = self.app.tokens
        return ft.Container(
            detail_text(tokens, text, color=color or tokens.theme.faint),
            width=NOTE_WIDTH,
        )

    @staticmethod
    def wide(chart: ft.Control) -> ft.Control:
        """Let a fixed-width chart scroll sideways in a window narrower than it."""
        return ft.Row([chart], scroll=ft.ScrollMode.AUTO)

    # --- headline figures ---

    def headline(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        totals, streaks = self.report.totals, self.report.streaks
        figures = [
            (f"{totals.entries:,}", "entries", None),
            (f"{totals.words:,}", "words", None),
            (f"{totals.days_written:,}", "days written", "days with at least one entry"),
            (
                f"{streaks.current:,}",
                "current streak",
                "days in a row with an entry, up to today (or yesterday, if today is still blank)",
            ),
            (f"{streaks.longest:,}", "longest streak", "the most days in a row with an entry"),
            (
                f"{round(totals.median_words):,}",
                "median words",
                f"half your entries are shorter than this; the mean is "
                f"{totals.mean_words:,.0f} words",
            ),
        ]
        number_style = ft.TextStyle(
            font_family=tokens.detail_font, size=tokens.heading_size, color=tokens.theme.ink
        )
        tiles = ft.Row(
            [
                ft.Column(
                    [ft.Text(value, style=number_style), detail_text(tokens, caption)],
                    spacing=0,
                    tooltip=tip(tokens, explanation) if explanation else None,
                )
                for value, caption, explanation in figures
            ],
            wrap=True,
            spacing=space(8),
            run_spacing=space(6),
        )
        controls: list[ft.Control] = [tiles]
        longest = totals.longest
        if longest is not None:
            controls.append(
                ft.Row(
                    [
                        detail_text(
                            tokens,
                            f"Longest entry: {longest.words:,} words, {full_date(longest.created)}",
                            color=tokens.theme.faint,
                        ),
                        label(tokens, "open", lambda: self.app.show_editor(longest)),
                    ],
                    spacing=space(3),
                )
            )
        return ft.Column(controls, spacing=space(6))

    # --- the last year: words per week over a calendar of days ---

    def year(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        report = self.report
        weeks = calendar_weeks(report.today)
        days = [day for week in weeks for day in week if day is not None]
        thresholds = intensity_thresholds(report.daily.get(day, 0) for day in days)

        week_values = [
            (words, f"Week of {monday.day} {monday:%B}: {words:,} words")
            for monday, words in report.weekly
        ]
        most = max(words for words, _ in week_values)
        bars = ft.Row(
            [
                ft.Container(
                    detail_text(tokens, f"{most:,}", color=tokens.theme.faint),
                    width=LABEL_WIDTH - space(2),
                    height=WEEK_BARS_HEIGHT,
                    alignment=ft.Alignment.TOP_RIGHT,
                    margin=ft.Margin.only(right=space(2)),
                ),
                columns(tokens, week_values, STEP, WEEK_BARS_HEIGHT, self.shades[3]),
            ],
            spacing=0,
            vertical_alignment=ft.CrossAxisAlignment.END,
        )

        month_labels = []
        last_labelled = -3
        for index, week in enumerate(weeks):
            first = next((day for day in week if day is not None and day.day == 1), None)
            if first is not None and index - last_labelled >= 3:
                month_labels.append((LABEL_WIDTH + index * STEP, short_month(first)))
                last_labelled = index
        months = placed_labels(tokens, month_labels, CHART_WIDTH, tokens.detail_size + space(1))

        grid_columns = []
        for week in weeks:
            cells = []
            for day in week:
                if day is None:
                    cells.append(cell(tokens, None, "", CELL, CELL))
                    continue
                words = report.daily.get(day, 0)
                shade = self.shades[intensity_level(words, thresholds)]
                written = f"{words:,} words" if words else "nothing written"
                cells.append(cell(tokens, shade, f"{full_date(day)}: {written}", CELL, CELL))
            grid_columns.append(ft.Column(cells, spacing=GAP))
        weekday_labels = row_labels(tokens, [(0, "Mon"), (2, "Wed"), (4, "Fri")], STEP, CELL)
        calendar = ft.Row(
            [weekday_labels, ft.Row(grid_columns, spacing=GAP)],
            spacing=0,
            vertical_alignment=ft.CrossAxisAlignment.START,
        )

        written_days = sum(1 for day in days if report.daily.get(day, 0))
        year_words = sum(report.daily.get(day, 0) for day in days)
        key = ft.Container(
            ft.Row(
                [
                    ft.Container(
                        detail_text(
                            tokens,
                            f"{written_days:,} days written, {year_words:,} words",
                            color=tokens.theme.faint,
                        ),
                        expand=True,
                        padding=ft.Padding.only(left=LABEL_WIDTH),
                    ),
                    scale_key(tokens, self.shades),
                ]
            ),
            width=CHART_WIDTH,
        )
        chart = ft.Column(
            [
                bars,
                ft.Container(height=space(2)),
                months,
                calendar,
                ft.Container(height=space(2)),
                key,
            ],
            spacing=space(1),
        )
        return self.wide(chart)

    # --- weekday by hour ---

    def hours(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        grid = self.report.times
        hour_step = (CHART_WIDTH - LABEL_WIDTH) // 24
        thresholds = intensity_thresholds(count for row in grid for count in row)
        rows = []
        for weekday, counts in enumerate(grid):
            cells = []
            for hour, count in enumerate(counts):
                shade = self.shades[intensity_level(count, thresholds)]
                noun = "entry" if count == 1 else "entries"
                message = (
                    f"{WEEKDAYS[weekday]}s, {hour_name(hour)} to {hour_name((hour + 1) % 24)}: "
                    f"{count} {noun}"
                )
                cells.append(cell(tokens, shade, message, hour_step - GAP, HOUR_ROW_HEIGHT))
            rows.append(ft.Row(cells, spacing=GAP))
        row_step = HOUR_ROW_HEIGHT + GAP
        labels = row_labels(
            tokens,
            [(index, name[:3]) for index, name in enumerate(WEEKDAYS)],
            row_step,
            HOUR_ROW_HEIGHT,
        )
        hour_labels = placed_labels(
            tokens,
            [(LABEL_WIDTH + hour * hour_step, hour_name(hour)) for hour in (0, 6, 12, 18)],
            CHART_WIDTH,
            tokens.detail_size + space(1),
        )
        chart = ft.Column(
            [
                ft.Row([labels, ft.Column(rows, spacing=GAP)], spacing=0),
                hour_labels,
            ],
            spacing=space(2),
        )
        weekday, hour = max(
            ((day, hour) for day in range(7) for hour in range(24)),
            key=lambda slot: grid[slot[0]][slot[1]],
        )
        busiest = self.note(
            f"You most often start writing on {WEEKDAYS[weekday]}s between "
            f"{hour_name(hour)} and {hour_name((hour + 1) % 24)}. Times are local to where "
            "each entry was written."
        )
        return ft.Column([self.wide(chart), busiest], spacing=space(4))

    # --- the personal dictionary ---

    def top_words(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        words = self.report.top_words[:TOP_WORDS_SHOWN]
        if not words:
            return self.note("Not enough writing yet to rank your words.")
        most = words[0].count
        bar_room = CHART_WIDTH - WORD_COLUMN - COUNT_COLUMN - space(6)
        rows = [self.word_row(tokens, stat, stat.count / most, bar_room) for stat in words]
        note = self.note(
            "Your most used words, leaving out common ones like “the” and "
            "“because”. Choose a word to see it over time."
        )
        return ft.Column(
            [self.wide(ft.Column(rows, spacing=0, width=CHART_WIDTH)), note], spacing=space(4)
        )

    def word_row(self, tokens: Tokens, stat: WordStat, fraction: float, bar_room: float):
        word = ft.Text(stat.word, style=tokens.small_style(), no_wrap=True)
        row = ft.Row(
            [
                ft.Container(word, width=WORD_COLUMN),
                ft.Container(
                    horizontal_bar(tokens, fraction, bar_room, self.shades[3]),
                    width=bar_room,
                    alignment=ft.Alignment.CENTER_LEFT,
                ),
                ft.Container(
                    detail_text(tokens, f"{stat.count:,}", color=tokens.theme.ink),
                    width=COUNT_COLUMN,
                    alignment=ft.Alignment.CENTER_RIGHT,
                ),
            ],
            spacing=space(3),
        )
        return ft.GestureDetector(
            content=ft.Container(
                row,
                tooltip=tip(
                    tokens,
                    f"first used {full_date(stat.first_used)}, "
                    f"last used {full_date(stat.last_used)}",
                ),
            ),
            mouse_cursor=ft.MouseCursor.CLICK,
            on_tap=lambda _: self.choose_word(stat.word),
        )

    def new_this_month(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        report = self.report
        if report.started_this_month:
            return self.note("Your journal began this month, so every word is new.")
        fresh = report.new_this_month
        if not fresh:
            return self.note("No new words yet this month.")
        words = ft.Row(
            [self.word_link(tokens, stat.word) for stat in fresh[:NEW_WORDS_SHOWN]],
            wrap=True,
            spacing=space(4),
            run_spacing=space(1),
            width=CHART_WIDTH,
        )
        noun = "word" if len(fresh) == 1 else "words"
        count = self.note(f"{len(fresh):,} {noun} you used for the first time this month.")
        return ft.Column([count, words], spacing=space(3))

    def word_link(self, tokens: Tokens, word: str) -> ft.Control:
        text = ft.Text(word, style=tokens.small_style())
        return ft.GestureDetector(
            content=text,
            mouse_cursor=ft.MouseCursor.CLICK,
            on_tap=lambda _: self.choose_word(word),
        )

    # --- one word over time ---

    def lookup(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        self.lookup_field = ft.TextField(
            hint_text="a word, then Enter",
            hint_style=tokens.detail_style(tokens.theme.faint),
            text_style=tokens.detail_style(tokens.theme.ink),
            border=ft.UnderlineInputBorder(),
            border_color=tokens.theme.rule,
            focused_border_color=tokens.theme.detail,
            content_padding=ft.Padding.only(bottom=space(1)),
            dense=True,
            cursor_color=tokens.theme.ink,
            cursor_width=1.5,
            width=280,
            on_submit=lambda _: self.choose_word(self.lookup_field.value or "", scroll=False),
        )
        self.lookup_result = ft.Column(spacing=space(3))
        return ft.Column([self.lookup_field, self.lookup_result], spacing=space(4))

    def choose_word(self, typed: str, scroll: bool = True) -> None:
        """Look a word up in the background, then show it (and bring it into view)."""
        found = tokenize(typed)
        if not found:
            return
        word = found[0]
        self.lookup_field.value = word
        self.app.page.run_task(self.look_up, word, scroll)

    async def look_up(self, word: str, scroll: bool) -> None:
        entries: list[Entry] = list(self.app.entries)
        usage = await asyncio.to_thread(monthly_usage, entries, word)
        if self.app.view is not self:
            return
        self.show_word(word, usage)
        self.app.page.update()
        if scroll:
            await self.body.scroll_to(scroll_key=LOOKUP_KEY, duration=300)

    def show_word(self, word: str, usage: list) -> None:
        tokens: Tokens = self.app.tokens
        stat = self.report.words.get(word)
        if stat is None:
            self.lookup_result.controls = [self.note(f"You haven’t used “{word}” yet.")]
            return
        times = "once" if stat.count == 1 else f"{stat.count:,} times"
        summary = self.note(
            f"“{word}”: {times}, first on {full_date(stat.first_used)}, "
            f"last on {full_date(stat.last_used)}.",
            color=tokens.theme.ink,
        )
        months = len(usage)
        step = min(max((CHART_WIDTH - LABEL_WIDTH) // max(months, 1), GAP + 1), STEP * 2)
        values = [
            (count, f"{month:%B} {month.year}: {'once' if count == 1 else f'{count:,} times'}")
            for month, count in usage
        ]
        most = max(count for count, _ in values) if values else 0
        bars = ft.Row(
            [
                ft.Container(
                    detail_text(tokens, f"{most:,}", color=tokens.theme.faint),
                    width=LABEL_WIDTH - space(2),
                    height=WEEK_BARS_HEIGHT,
                    alignment=ft.Alignment.TOP_RIGHT,
                    margin=ft.Margin.only(right=space(2)),
                ),
                columns(tokens, values, step, WEEK_BARS_HEIGHT, self.shades[3]),
            ],
            spacing=0,
            vertical_alignment=ft.CrossAxisAlignment.END,
        )
        ends = []
        if usage:
            first, last = usage[0][0], usage[-1][0]
            ends.append((LABEL_WIDTH, f"{short_month(first)} {first.year}"))
            if months > 1:
                ends.append((LABEL_WIDTH + (months - 1) * step, f"{short_month(last)} {last.year}"))
        axis = placed_labels(tokens, ends, CHART_WIDTH + space(16), tokens.detail_size + space(1))
        self.lookup_result.controls = [
            summary,
            self.wide(ft.Column([bars, axis], spacing=space(2))),
        ]

    # --- vocabulary and the two laws ---

    def vocabulary(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        report = self.report
        vocab = report.vocabulary
        rows = [
            ("Words written", f"{vocab.tokens:,}"),
            ("Different words", f"{vocab.distinct:,}"),
            ("Different words per word written", f"{vocab.type_token_ratio:.3f}"),
            (
                "Words used only once",
                f"{vocab.hapax:,} ({vocab.hapax_share:.0%} of different words)",
            ),
        ]
        if report.zipf is not None:
            rows.append(
                ("Zipf exponent s", f"{report.zipf.exponent:.2f}   R² {report.zipf.r_squared:.3f}")
            )
        if report.heaps is not None:
            heaps = report.heaps
            rows.append(
                (
                    "Heaps exponent b",
                    f"{heaps.beta:.2f}   K {heaps.k:.1f}   R² {heaps.r_squared:.3f}",
                )
            )
        table = ft.Column(
            [
                ft.Row(
                    [
                        ft.Container(
                            detail_text(tokens, name, color=tokens.theme.faint), width=300
                        ),
                        detail_text(tokens, value, color=tokens.theme.ink),
                    ],
                    spacing=space(4),
                )
                for name, value in rows
            ],
            spacing=space(1),
        )
        controls: list[ft.Control] = [
            table,
            self.note(
                "The ratio of different words to words written always falls as you write "
                "more, so it only compares fairly between stretches of equal length. The "
                "Heaps exponent is the length-free way to say the same thing."
            ),
        ]
        controls.append(self.laws())
        return ft.Column(controls, spacing=space(4))

    def laws(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        report = self.report
        width = (CHART_WIDTH - space(6)) // 2
        plots = []
        if report.zipf is not None:
            plots.append(
                self.plot(
                    "Times used, against rank",
                    log_log_plot(tokens, report.zipf.line, width, PLOT_HEIGHT),
                    f"log f = {report.zipf.line.intercept:.2f} − {report.zipf.exponent:.2f} log r",
                    width,
                    "Zipf’s law: your r-th most used word appears about C / r^s times. "
                    "Most English prose has s near 1. Fitted to words used at least twice.",
                )
            )
        if report.heaps is not None:
            plots.append(
                self.plot(
                    "Different words, against words written",
                    log_log_plot(tokens, report.heaps.line, width, PLOT_HEIGHT),
                    f"log V = {report.heaps.line.intercept:.2f} + {report.heaps.beta:.2f} log n",
                    width,
                    "Heaps’ law: after n words you have used about K · n^b different "
                    "ones. The higher b is, the more new words you keep reaching for.",
                )
            )
        if not plots:
            return self.note(
                "Zipf’s and Heaps’ laws need a few hundred words before they can "
                "be fitted. Keep writing."
            )
        return ft.Row(plots, wrap=True, spacing=space(6), run_spacing=space(8))

    def plot(self, title: str, canvas: ft.Control, formula: str, width: float, explanation: str):
        tokens: Tokens = self.app.tokens
        canvas.tooltip = tip(tokens, formula)
        return ft.Column(
            [
                detail_text(tokens, title, color=tokens.theme.detail),
                canvas,
                ft.Container(
                    detail_text(tokens, explanation, color=tokens.theme.faint), width=width
                ),
            ],
            spacing=space(2),
            width=width,
        )

    # --- keys ---

    def on_key(self, event: ft.KeyboardEvent) -> bool:
        if event.key == "Escape":
            self.app.show_list()
        elif event.ctrl and event.key == "N":
            self.app.show_editor()
        else:
            return False
        return True
