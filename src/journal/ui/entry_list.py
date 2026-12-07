"""Your entries, newest first, grouped by month, with keyword search.

Keys: type to search after pressing / or Ctrl+F; arrows move through entries; Enter
opens one; Escape clears the search, or goes back to a blank page.

Rows are built a page at a time: the first page when the list opens or the search
changes, and the next as you scroll or arrow toward the end. Building every row up
front took over half a second per keystroke for ten years of entries.
"""

from __future__ import annotations

import flet as ft

from journal.dates import clock_time, day_name, month_heading
from journal.entry import Entry
from journal.search import search, snippet
from journal.ui.style import FADE_MS, Tokens, detail_text, label, space, tip
from journal.ui.view import View

SELECTED_BAR = 2  # px, the hairline that marks the selected entry
CONTEXT_ROWS = 2  # entries kept in view above the selection when moving with the keys
PAGE_ROWS = 60  # rows built at a time; several screens' worth
SCROLL_REPORT_MS = 100  # how often the list reports scrolling, to know when to add rows


class EntryListView(View):
    def __init__(self, app):
        super().__init__(app)
        self.query = ""
        self.selected = 0
        self.search_focused = False
        self.listed: list[Entry] | None = None  # the app's entries the rows were built from
        self.shown: list[Entry] = []  # every match for the search, newest first
        self.entry_rows: list[EntryRow] = []  # rows built so far, for the first matches
        self.last_month: str | None = None  # heading of the last row built

    # --- building ---

    def build(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        self.search_field = ft.TextField(
            value=self.query,
            hint_text="Search",
            hint_style=tokens.detail_style(tokens.theme.faint),
            text_style=tokens.detail_style(tokens.theme.ink),
            border=ft.NoInputBorder(),
            content_padding=0,
            dense=True,
            cursor_color=tokens.theme.ink,
            cursor_width=1.5,
            expand=True,
            on_change=self.on_search,
            on_focus=lambda _: self.set_search_focus(True),
            on_blur=lambda _: self.set_search_focus(False),
        )
        top = ft.Row(
            [
                self.search_field,
                ft.Row(
                    [
                        label(tokens, "write", self.app.show_editor),
                        label(tokens, "numbers", self.app.show_stats),
                        label(tokens, "settings", self.app.show_settings),
                    ],
                    spacing=space(6),
                ),
            ],
            spacing=space(6),
        )
        self.rows = ft.Column(
            spacing=0,
            scroll=ft.ScrollMode.AUTO,
            expand=True,
            on_scroll=self.on_scroll,
            scroll_interval=SCROLL_REPORT_MS,
        )
        self.summary = detail_text(tokens, "", color=tokens.theme.faint)
        self.sync_line = detail_text(tokens, self.app.sync_status, color=tokens.theme.faint)
        sync_control: ft.Control = self.sync_line
        if self.app.sync_enabled:
            # The status doubles as the "sync now" control.
            sync_control = ft.GestureDetector(
                content=self.sync_line,
                mouse_cursor=ft.MouseCursor.CLICK,
                on_tap=lambda _: self.app.page.run_task(self.app.sync_now),
                tooltip=tip(tokens, "sync now"),
            )
        self.refresh()

        page = ft.Column(
            [
                top,
                ft.Container(height=space(2)),
                ft.Divider(height=1, thickness=1, color=tokens.theme.rule),
                ft.Container(self.rows, expand=True),
                ft.Divider(height=1, thickness=1, color=tokens.theme.rule),
                ft.Container(
                    ft.Row(
                        [ft.Container(self.summary, expand=True), sync_control],
                        spacing=space(6),
                        vertical_alignment=ft.CrossAxisAlignment.START,
                    ),
                    padding=ft.Padding.only(top=space(3)),
                ),
            ],
            spacing=0,
            expand=True,
        )
        return ft.Container(
            content=ft.Container(page, max_width=tokens.column_width_px, expand=True),
            alignment=ft.Alignment.TOP_CENTER,
            padding=space(8),
            expand=True,
        )

    def refresh(self, keep_selected: bool = False) -> None:
        """Start the rows over for the current search. With `keep_selected`, the same
        entry stays selected if it is still listed."""
        previous = self.shown[self.selected].id if keep_selected and self.shown else None
        self.listed = self.app.entries
        self.shown = search(self.listed, self.query)
        ids = [entry.id for entry in self.shown]
        if previous in ids:
            self.selected = ids.index(previous)
        else:
            self.selected = min(self.selected, max(len(self.shown) - 1, 0))

        self.entry_rows = []
        self.last_month = None
        self.rows.controls = []
        self.show_more(max(PAGE_ROWS, self.selected + 1 + CONTEXT_ROWS))
        if self.entry_rows:
            self.entry_rows[self.selected].set_selected(True)
        else:
            self.rows.controls = [self.empty_message(self.app.tokens)]
        self.summary.value = self.summary_text()

    def show_more(self, count: int = PAGE_ROWS) -> None:
        """Build rows for the next `count` matches, continuing the current month."""
        tokens: Tokens = self.app.tokens
        added: list[ft.Control] = []
        start = len(self.entry_rows)
        for entry in self.shown[start : start + count]:
            month = month_heading(entry.created)
            if month != self.last_month:
                added.append(self.heading(tokens, month))
                self.last_month = month
            row = EntryRow(self, tokens, entry)
            self.entry_rows.append(row)
            added.append(row.control)
        self.rows.controls = [*self.rows.controls, *added]

    def heading(self, tokens: Tokens, month: str) -> ft.Control:
        return ft.Container(
            ft.Text(month, style=tokens.body_style(tokens.theme.detail)),
            padding=ft.Padding.only(top=space(8), bottom=space(2)),
        )

    def empty_message(self, tokens: Tokens) -> ft.Control:
        if self.query:
            message = "Nothing matches that search."
        else:
            message = "No entries yet. Press Escape to write the first one."
        return ft.Container(
            ft.Text(message, style=tokens.body_style(tokens.theme.detail)),
            padding=ft.Padding.only(top=space(8)),
        )

    def summary_text(self) -> str:
        """ "46 entries, 2,979 words", or while searching "16 of 46 entries match, 1,280 words"."""
        words = sum(entry.words for entry in self.shown)
        total = len(self.app.entries)
        if self.query:
            text = f"{len(self.shown):,} of {total:,} entries match, {words:,} words"
        else:
            noun = "entry" if total == 1 else "entries"
            text = f"{total:,} {noun}, {words:,} words"
        if self.app.unreadable:
            text += f". {len(self.app.unreadable)} files could not be read (see: journal check)"
        return text

    # --- actions ---

    def open(self, entry: Entry) -> None:
        self.app.show_editor(entry)

    def on_search(self, _event) -> None:
        self.query = self.search_field.value or ""
        self.selected = 0
        self.refresh()
        self.app.page.update()

    def set_search_focus(self, focused: bool) -> None:
        self.search_focused = focused

    def on_scroll(self, event: ft.OnScrollEvent) -> None:
        """Add the next page of rows when less than a screen of them is left below."""
        near_the_end = event.pixels > event.max_scroll_extent - event.viewport_dimension
        if near_the_end and len(self.entry_rows) < len(self.shown):
            self.show_more()
            self.app.page.update()

    def move(self, step: int) -> None:
        """Move the selection; only the two rows involved change."""
        if not self.shown:
            return
        target = min(max(self.selected + step, 0), len(self.shown) - 1)
        if target + CONTEXT_ROWS >= len(self.entry_rows):
            self.show_more()
        self.entry_rows[self.selected].set_selected(False)
        self.entry_rows[target].set_selected(True)
        self.selected = target
        self.app.page.update()
        # Keep a couple of entries visible above the selection instead of pinning the
        # selected row to the top edge (like vim's scrolloff).
        anchor = target - CONTEXT_ROWS
        if anchor <= 0:
            self.app.page.run_task(self.rows.scroll_to, offset=0, duration=FADE_MS)
        else:
            key = self.shown[anchor].id
            self.app.page.run_task(self.rows.scroll_to, scroll_key=key, duration=FADE_MS)

    def on_key(self, event: ft.KeyboardEvent) -> bool:
        key = event.key
        if key == "Escape":
            if self.query:
                self.search_field.value = ""
                self.on_search(None)
            else:
                self.app.show_editor()
        elif (key == "/" and not self.search_focused) or (event.ctrl and key == "F"):
            self.app.page.run_task(self.search_field.focus)
        elif key == "Arrow Down":
            self.move(1)
        elif key == "Arrow Up":
            self.move(-1)
        elif key == "Enter" and self.shown:
            self.open(self.shown[self.selected])
        elif event.ctrl and key == "N":
            self.app.show_editor()
        else:
            return False
        return True

    def on_sync(self) -> None:
        """Show the new sync status, and any entries the sync brought in. Most syncs
        bring nothing, and then the rows (and the selection) are left alone."""
        self.sync_line.value = self.app.sync_status
        if self.app.entries is not self.listed:
            self.refresh(keep_selected=True)
        self.app.page.update()


class EntryRow:
    """One entry in the list: its date and word count, a preview, and a hairline on the
    left that marks the selected row."""

    def __init__(self, view: EntryListView, tokens: Tokens, entry: Entry):
        self.tokens = tokens
        text, spans = snippet(entry.body, view.query)
        self.date = ft.Text(
            f"{day_name(entry.created)}, {clock_time(entry.created)}",
            style=tokens.detail_style(),
            color=tokens.theme.detail,
        )
        meta = ft.Row(
            [self.date, detail_text(tokens, f"{entry.words:,}", color=tokens.theme.faint)],
            alignment=ft.MainAxisAlignment.SPACE_BETWEEN,
        )
        preview = ft.Text(
            spans=highlighted(tokens, text, spans),
            max_lines=2,
            overflow=ft.TextOverflow.ELLIPSIS,
        )
        self.control = ft.Container(
            ft.Column([meta, preview], spacing=space(1)),
            key=ft.ScrollKey(entry.id),
            # room on the right for the scrollbar, clear of the word count
            padding=ft.Padding.only(left=space(4), right=space(3), top=space(3), bottom=space(3)),
            border=self.bar(selected=False),
            on_click=lambda _: view.open(entry),
        )

    def bar(self, selected: bool) -> ft.Border:
        color = self.tokens.theme.ink if selected else ft.Colors.TRANSPARENT
        return ft.Border.only(left=ft.BorderSide(SELECTED_BAR, color))

    def set_selected(self, selected: bool) -> None:
        self.control.border = self.bar(selected)
        self.date.color = self.tokens.theme.ink if selected else self.tokens.theme.detail


def highlighted(tokens: Tokens, text: str, spans: list[tuple[int, int]]) -> list[ft.TextSpan]:
    """Split text into plain and marked pieces for a search result preview.

    Each piece carries its full style: spans do not reliably inherit the style of the
    Text that holds them.
    """
    plain = tokens.small_style()
    marked = tokens.small_style()
    marked.bgcolor = tokens.theme.mark
    pieces: list[ft.TextSpan] = []
    position = 0
    for start, end in spans:
        if start > position:
            pieces.append(ft.TextSpan(text[position:start], style=plain))
        pieces.append(ft.TextSpan(text[start:end], style=marked))
        position = end
    if position < len(text):
        pieces.append(ft.TextSpan(text[position:], style=plain))
    return pieces
