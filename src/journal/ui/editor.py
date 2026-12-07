"""The editor: a blank page that opens without unlocking and saves on its own.

Saving needs only the vault's public key, so writing never asks for the passphrase.
Text is saved two seconds after you stop typing, when you press Escape or Ctrl+S, and
when you leave the editor or close the window. A new entry is not saved until it has
some text. The date line and labels fade while you type and return when the mouse moves.

If sync brings in another computer's edit of the open entry, the editor shows it when
nothing is typed here since the last save; otherwise the next save keeps both versions.
"""

from __future__ import annotations

import asyncio
from datetime import date

import flet as ft

from journal.dates import clock_time, long_date
from journal.entry import Entry, now_local
from journal.prompts import prompt_for
from journal.text import word_count
from journal.ui.style import FADE_MS, Tokens, detail_text, label, space
from journal.ui.view import View

AUTOSAVE_DELAY_S = 2.0


class EditorView(View):
    def __init__(self, app, entry: Entry | None = None):
        super().__init__(app)
        self.prompt = prompt_for(date.today(), app.prompts)
        self.entry = entry
        self.is_new = entry is None
        # The blob SHA of the entry's file as this editor last saw it, so a save can tell
        # when sync replaced the file in the meantime (see Vault.save_edit).
        self.on_disk = app.vault.file_sha(entry.id) if entry else None
        self.field: ft.TextField | None = None
        self.dirty = False
        self.edit_generation = 0  # bumped on every keystroke; autosave fires only for the latest
        self.chrome_visible = True

    # --- building ---

    def build(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        started = self.entry.created if self.entry else now_local()

        self.field = ft.TextField(
            value=self.current_text(),
            multiline=True,
            expand=True,
            autofocus=True,
            border=ft.NoInputBorder(),
            content_padding=0,
            text_style=tokens.body_style(),
            hint_text=None if self.entry else self.prompt,
            hint_style=tokens.prompt_style(),
            hint_max_lines=4,
            cursor_color=tokens.theme.ink,
            cursor_width=1.5,
            selection_color=tokens.theme.mark,
            on_change=self.on_change,
        )
        self.words = detail_text(tokens, self.word_label())
        self.status = detail_text(tokens, "", color=tokens.theme.faint)

        top = ft.Row(
            [
                # The date takes the free space, so on a narrow window it breaks onto
                # two lines instead of pushing the labels off the edge.
                ft.Container(detail_text(tokens, long_date(started)), expand=True),
                ft.Row(
                    [
                        label(tokens, "entries", self.go_to_list),
                        label(tokens, "settings", self.app.show_settings),
                    ],
                    spacing=space(6),
                ),
            ],
            spacing=space(6),
            vertical_alignment=ft.CrossAxisAlignment.START,
        )
        bottom = ft.Row(
            [self.status, self.words],
            alignment=ft.MainAxisAlignment.SPACE_BETWEEN,
        )
        self.chrome = [
            ft.Container(top, opacity=1, animate_opacity=FADE_MS),
            ft.Container(bottom, opacity=1, animate_opacity=FADE_MS),
        ]

        page = ft.Column(
            [
                self.chrome[0],
                ft.Container(height=space(12)),
                ft.Container(self.field, expand=True),
                ft.Container(height=space(6)),
                self.chrome[1],
            ],
            spacing=0,
            expand=True,
        )
        return ft.GestureDetector(
            content=ft.Container(
                content=ft.Container(
                    page,
                    max_width=tokens.column_width_px,
                    expand=True,
                ),
                alignment=ft.Alignment.TOP_CENTER,
                padding=ft.Padding.symmetric(horizontal=space(8), vertical=space(8)),
                expand=True,
            ),
            on_hover=self.on_mouse_move,
            hover_interval=200,
            expand=True,
        )

    def current_text(self) -> str:
        """What the page holds. Once built, that is the field's text, so rebuilding (when
        the appearance changes) keeps whatever was typed since the last save."""
        if self.field is not None:
            return self.field.value or ""
        return self.entry.body if self.entry else ""

    def word_label(self) -> str:
        count = word_count(self.current_text())
        return f"{count:,} word" + ("" if count == 1 else "s")

    # --- typing and saving ---

    async def on_change(self, _event) -> None:
        self.dirty = True
        self.edit_generation += 1
        generation = self.edit_generation
        self.words.value = self.word_label()
        self.status.value = ""
        self.set_chrome(visible=False)
        self.app.page.update()
        await asyncio.sleep(AUTOSAVE_DELAY_S)
        if generation == self.edit_generation:
            self.save()
            self.app.page.update()

    def save(self) -> None:
        if not self.dirty:
            return
        body = self.current_text()
        if self.is_new and self.entry is None and not body.strip():
            return  # nothing written yet
        if self.entry is None:
            self.entry = Entry.new(body=body, prompt=self.prompt)
        else:
            self.entry = self.entry.edited(body)
        self.on_disk = self.app.vault.save_edit(self.entry, self.on_disk)
        self.app.entry_saved(self.entry)
        self.dirty = False
        self.status.value = f"saved {clock_time(self.entry.modified)}"

    def leave(self) -> None:
        self.save()

    def on_sync(self) -> None:
        """Show another computer's edit of this entry, if sync brought one in and nothing
        typed here is waiting to be saved. Unsaved typing is never replaced."""
        if self.entry is None or self.dirty or self.app.unlocked is None:
            return
        newer = self.app.unlocked.newer_version(self.entry.id, self.on_disk)
        if newer is None:
            return
        self.entry, self.on_disk = newer
        self.field.value = self.entry.body
        self.words.value = self.word_label()
        self.app.page.update()

    # --- chrome ---

    def set_chrome(self, visible: bool) -> None:
        if visible == self.chrome_visible:
            return
        self.chrome_visible = visible
        for part in self.chrome:
            part.opacity = 1 if visible else 0

    def on_mouse_move(self, _event) -> None:
        if not self.chrome_visible:
            self.set_chrome(visible=True)
            self.app.page.update()

    # --- navigation ---

    def go_to_list(self) -> None:
        self.save()
        self.app.show_list()

    def on_key(self, event: ft.KeyboardEvent) -> bool:
        if event.key == "Escape":
            self.go_to_list()
        elif event.ctrl and event.key == "S":
            self.save()
            self.app.page.update()
        elif event.ctrl and event.key == "N":
            self.save()
            self.app.show_editor()
        else:
            return False
        return True
