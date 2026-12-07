"""Your entries, newest first, grouped by month, with keyword search.

Keys: type to search after pressing / or Ctrl+F; arrows move through entries; Enter
opens one; Escape clears the search, or goes back to a blank page.
"""

from __future__ import annotations

from itertools import groupby

import flet as ft

from journal.dates import clock_time, day_name, month_heading
from journal.entry import Entry
from journal.search import search, snippet
from journal.ui.style import FADE_MS, Tokens, detail_text, label, space

SELECTED_BAR = 2  # px, the hairline that marks the selected entry


class EntryListView:
    def __init__(self, app):
        self.app = app
        self.query = ""
        self.selected = 0
        self.search_focused = False
        self.shown: list[Entry] = []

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
                        label(tokens, "settings", self.app.show_settings),
                    ],
                    spacing=space(6),
                ),
            ],
            spacing=space(6),
        )
        self.rows = ft.Column(spacing=0, scroll=ft.ScrollMode.AUTO, expand=True)
        self.summary = detail_text(tokens, "", color=tokens.theme.faint)
        self.refresh()

        page = ft.Column(
            [
                top,
                ft.Container(height=space(2)),
                ft.Divider(height=1, thickness=1, color=tokens.theme.rule),
                ft.Container(self.rows, expand=True),
                ft.Divider(height=1, thickness=1, color=tokens.theme.rule),
                ft.Container(self.summary, padding=ft.Padding.only(top=space(3))),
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

    def refresh(self) -> None:
        """Rebuild the rows for the current search."""
        tokens: Tokens = self.app.tokens
        self.shown = search(self.app.entries, self.query)
        self.selected = min(self.selected, max(len(self.shown) - 1, 0))

        controls: list[ft.Control] = []
        index = 0
        for month, entries in groupby(self.shown, key=lambda entry: month_heading(entry.created)):
            controls.append(
                ft.Container(
                    ft.Text(month, style=tokens.body_style(tokens.theme.detail)),
                    padding=ft.Padding.only(top=space(8), bottom=space(2)),
                )
            )
            for entry in entries:
                controls.append(self.row(tokens, entry, index))
                index += 1
        if not self.shown:
            controls.append(self.empty_message(tokens))
        self.rows.controls = controls
        self.summary.value = self.summary_text()

    def row(self, tokens: Tokens, entry: Entry, index: int) -> ft.Control:
        text, spans = snippet(entry.body, self.query)
        selected = index == self.selected
        meta = ft.Row(
            [
                detail_text(
                    tokens,
                    f"{day_name(entry.created)}, {clock_time(entry.created)}",
                    color=tokens.theme.ink if selected else tokens.theme.detail,
                ),
                detail_text(tokens, f"{entry.words:,}", color=tokens.theme.faint),
            ],
            alignment=ft.MainAxisAlignment.SPACE_BETWEEN,
        )
        preview = ft.Text(
            spans=highlighted(tokens, text, spans),
            max_lines=2,
            overflow=ft.TextOverflow.ELLIPSIS,
        )
        bar = tokens.theme.ink if selected else ft.Colors.TRANSPARENT
        return ft.Container(
            ft.Column([meta, preview], spacing=space(1)),
            key=ft.ScrollKey(entry.id),
            padding=ft.Padding.only(left=space(4), top=space(3), bottom=space(3)),
            border=ft.Border.only(left=ft.BorderSide(SELECTED_BAR, bar)),
            animate=FADE_MS,
            on_click=lambda _, chosen=entry: self.open(chosen),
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

    def move(self, step: int) -> None:
        if not self.shown:
            return
        self.selected = min(max(self.selected + step, 0), len(self.shown) - 1)
        self.refresh()
        self.app.page.update()
        self.app.page.run_task(self.rows.scroll_to, scroll_key=self.shown[self.selected].id)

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

    def leave(self) -> None:
        pass


def highlighted(tokens: Tokens, text: str, spans: list[tuple[int, int]]) -> list[ft.TextSpan]:
    """Split text into plain and marked pieces for a search result preview.

    Each piece carries its full style: spans do not reliably inherit the style of the
    Text that holds them.
    """
    plain = ft.TextStyle(
        font_family=tokens.text_font,
        size=tokens.small_size,
        height=tokens.line_height,
        color=tokens.theme.ink,
    )
    marked = ft.TextStyle(
        font_family=tokens.text_font,
        size=tokens.small_size,
        height=tokens.line_height,
        color=tokens.theme.ink,
        bgcolor=tokens.theme.mark,
    )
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
