"""The phone app: pair once, then write. It cannot read the journal, by design.

There are two screens. Before pairing, a short explanation and a label that opens the
pairing file. After pairing, a blank page: you write, it seals your words at every
pause, and "done" files the entry and gives you a fresh page. A quiet line at the
bottom says how many entries are waiting to go to GitHub.

Entries are sent when one is finished, when the app comes back to the screen, and
every few minutes while it is open. Coming back after an hour or more starts a fresh
page, so the next thing you write is not glued onto this morning's entry.
"""

from __future__ import annotations

import asyncio
import time
from datetime import date
from pathlib import Path

import flet as ft

from journal.capture import CaptureStore, PairingError, paired_remote, send_outbox
from journal.dates import clock_time, long_date
from journal.entry import Entry, now_local
from journal.fonts import Font, flet_font_map
from journal.prompts import load_prompts, prompt_for
from journal.settings import load_settings
from journal.sync import Offline, SyncError
from journal.text import word_count
from journal.ui.style import Tokens, build_tokens, detail_text, flet_theme, label, space
from journal.ui.unlock import centered
from journal.ui.view import View

APP_TITLE = "Journal"
AUTOSAVE_DELAY_S = 2.0
SEND_EVERY_S = 5 * 60
FRESH_PAGE_AFTER_S = 60 * 60


def status_line(waiting: int, sending: bool, problem: str, notice: str, last_sent: str) -> str:
    """The quiet line under the page: what is waiting, and why, if it cannot be sent."""
    if sending:
        return "sending"
    if waiting:
        noun = "entry" if waiting == 1 else "entries"
        text = f"{waiting} {noun} waiting to send"
        return f"{text} ({problem})" if problem else text
    return problem or notice or last_sent or "nothing waiting to send"


class CaptureApp:
    def __init__(self, page: ft.Page, store: CaptureStore, fonts: list[Font]):
        self.page = page
        self.store = store
        self.fonts = fonts
        self.view: View | None = None
        self.sending = False
        self.last_sent = ""  # "all sent 9:14 pm"
        self.problem = ""  # "offline", or why the last send failed
        self.notice = ""  # shown until the next entry is finished, e.g. after pairing
        self.appearance_changed = False  # applied once the page is blank again
        self.load_appearance()

    def load_appearance(self) -> None:
        """Settings and prompts are copies of the journal's, refreshed at each send."""
        self.settings = load_settings(self.store.root)
        self.tokens: Tokens = build_tokens(self.settings, self.fonts)
        self.prompts = load_prompts(self.store.root)
        self.page.theme = flet_theme(self.tokens)
        self.page.dark_theme = self.page.theme
        self.page.bgcolor = self.tokens.theme.ground

    # --- starting ---

    def start(self) -> None:
        page = self.page
        page.title = APP_TITLE
        page.fonts = flet_font_map(self.fonts)
        page.padding = 0
        page.spacing = 0
        page.on_app_lifecycle_state_change = self.on_lifecycle
        self.store.finish_leftover_drafts()
        if self.store.is_paired():
            self.show(CaptureView(self))
            page.run_task(self.send_now)
            page.run_task(self.send_periodically)
        else:
            self.show(PairView(self))

    def show(self, view: View) -> None:
        if self.view is not None:
            self.view.leave()
        self.view = view
        self.page.controls = [view.build()]
        self.page.update()

    def paired(self) -> None:
        self.notice = (
            f"Paired with journal {self.store.pairing().fingerprint}. Delete the pairing "
            "file from Downloads now: it holds the token."
        )
        self.show(CaptureView(self))
        self.page.run_task(self.send_now)
        self.page.run_task(self.send_periodically)

    # --- sending ---

    def status(self) -> str:
        return status_line(
            len(self.store.waiting()), self.sending, self.problem, self.notice, self.last_sent
        )

    async def send_now(self) -> None:
        if self.sending or not self.store.is_paired():
            return
        self.sending = True
        self.refresh_status()
        try:
            remote = paired_remote(self.store.pairing())
            report = await asyncio.to_thread(send_outbox, self.store, remote)
        except Offline:
            self.problem = "offline"
        except SyncError as error:
            self.problem = str(error)
        else:
            self.problem = ""
            self.last_sent = f"all sent {clock_time(now_local())}"
            if report.downloaded:
                self.appearance_changed = True
        finally:
            self.sending = False
        if self.appearance_changed and self.view_is_blank():
            self.appearance_changed = False
            self.load_appearance()
            self.show(CaptureView(self))
        self.refresh_status()

    def view_is_blank(self) -> bool:
        return isinstance(self.view, CaptureView) and self.view.entry is None

    def refresh_status(self) -> None:
        if isinstance(self.view, CaptureView):
            self.view.show_status(self.status())

    async def send_periodically(self) -> None:
        while True:
            await asyncio.sleep(SEND_EVERY_S)
            await self.send_now()

    # --- leaving and coming back ---

    async def on_lifecycle(self, event: ft.AppLifecycleStateChangeEvent) -> None:
        if event.state in (ft.AppLifecycleState.PAUSE, ft.AppLifecycleState.HIDE):
            if self.view is not None:
                self.view.leave()
        elif event.state == ft.AppLifecycleState.RESUME:
            if isinstance(self.view, CaptureView) and self.view.away_too_long():
                self.view.done()
            await self.send_now()


class CaptureView(View):
    def __init__(self, app: CaptureApp):
        super().__init__(app)
        self.prompt = prompt_for(date.today(), app.prompts)
        self.entry: Entry | None = None
        self.edit_generation = 0  # bumped on every keystroke; autosave fires for the latest
        self.last_edit = time.monotonic()

    def build(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        self.field = ft.TextField(
            value="",
            multiline=True,
            expand=True,
            autofocus=True,
            border=ft.NoInputBorder(),
            content_padding=0,
            text_style=tokens.body_style(),
            hint_text=self.prompt,
            hint_style=tokens.prompt_style(),
            hint_max_lines=4,
            cursor_color=tokens.theme.ink,
            cursor_width=1.5,
            selection_color=tokens.theme.mark,
            on_change=self.on_change,
        )
        self.date = detail_text(tokens, long_date(now_local()))
        self.status = detail_text(tokens, self.app.status(), color=tokens.theme.faint)
        self.words = detail_text(tokens, "", color=tokens.theme.faint)
        top = ft.Row(
            [ft.Container(self.date, expand=True), label(tokens, "done", self.done)],
            spacing=space(6),
            vertical_alignment=ft.CrossAxisAlignment.START,
        )
        bottom = ft.Row(
            [ft.Container(self.status, expand=True), self.words],
            spacing=space(4),
            vertical_alignment=ft.CrossAxisAlignment.END,
        )
        return ft.Container(
            ft.Column(
                [
                    top,
                    ft.Container(height=space(8)),
                    ft.Container(self.field, expand=True),
                    ft.Container(height=space(4)),
                    bottom,
                ],
                spacing=0,
                expand=True,
            ),
            padding=space(5),
            expand=True,
        )

    # --- typing and saving ---

    async def on_change(self, _event) -> None:
        self.edit_generation += 1
        generation = self.edit_generation
        self.last_edit = time.monotonic()
        count = word_count(self.field.value or "")
        self.words.value = f"{count:,} word" + ("" if count == 1 else "s") if count else ""
        self.app.page.update()
        await asyncio.sleep(AUTOSAVE_DELAY_S)
        if generation == self.edit_generation:
            self.save()

    def save(self) -> None:
        """Seal what is on the page now; an emptied page throws its draft away."""
        body = self.field.value or ""
        store = self.app.store
        if not body.strip():
            if self.entry is not None:
                store.discard_draft(self.entry.id)
                self.entry = None
            return
        if self.entry is None:
            self.entry = Entry.new(body=body, prompt=self.prompt)
        elif body != self.entry.body:
            self.entry = self.entry.edited(body)
        else:
            return
        store.save_draft(self.entry)

    def done(self) -> None:
        """File this entry and start a fresh page."""
        self.edit_generation += 1  # a pending autosave must not bring the old entry back
        self.save()
        if self.entry is not None:
            self.app.store.finish(self.entry.id)
            self.app.notice = ""
            self.app.page.run_task(self.app.send_now)
        self.entry = None
        self.field.value = ""
        self.words.value = ""
        self.date.value = long_date(now_local())
        self.show_status(self.app.status())
        self.app.page.run_task(self.field.focus)

    def leave(self) -> None:
        self.save()

    def away_too_long(self) -> bool:
        return time.monotonic() - self.last_edit > FRESH_PAGE_AFTER_S

    def show_status(self, text: str) -> None:
        self.status.value = text
        self.app.page.update()


class PairView(View):
    """Shown until the phone is paired with a journal."""

    def __init__(self, app: CaptureApp):
        super().__init__(app)
        self.picker = ft.FilePicker()
        app.page.services.append(self.picker)

    def build(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        self.message = detail_text(tokens, "", color=tokens.theme.faint)
        body = tokens.body_style()
        return centered(
            tokens,
            ft.Text("Pair this phone with your journal", style=body),
            detail_text(
                tokens,
                "On your computer, run journal pair-phone and copy the file it makes to "
                "this phone. The phone will only ever be able to add entries; reading "
                "them stays on your computer.",
            ),
            label(tokens, "choose the pairing file", self.choose, active=True),
            self.message,
        )

    def choose(self) -> None:
        self.app.page.run_task(self.pick)

    async def pick(self) -> None:
        files = await self.picker.pick_files(allowed_extensions=["json"], with_data=True)
        if not files:
            return
        chosen = files[0]
        data = chosen.bytes if chosen.bytes is not None else Path(chosen.path).read_bytes()
        try:
            self.app.store.pair(data)
        except PairingError as error:
            self.message.value = str(error)
            self.app.page.update()
            return
        self.app.paired()
