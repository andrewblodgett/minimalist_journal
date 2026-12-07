"""Asking for the passphrase: to read entries, or to create the journal on first run.

Deriving the key takes about a tenth of a second (Argon2id is slow on purpose), so it
runs off the UI thread, as does every keychain call (a locked keyring waits for its own
unlock prompt).
"""

from __future__ import annotations

import asyncio
import logging
from collections.abc import Callable

import flet as ft

from journal import keychain
from journal.crypto import WrongPassphrase
from journal.ui.style import Tokens, detail_text, label, space
from journal.ui.view import View
from journal.vault import Vault

MIN_PASSPHRASE_LENGTH = 8

logger = logging.getLogger(__name__)


def passphrase_field(tokens: Tokens, hint: str, on_submit, autofocus=False) -> ft.TextField:
    return ft.TextField(
        password=True,
        autofocus=autofocus,
        hint_text=hint,
        hint_style=tokens.body_style(tokens.theme.faint),
        text_style=tokens.body_style(),
        border=ft.UnderlineInputBorder(),
        border_color=tokens.theme.rule,
        focused_border_color=tokens.theme.detail,
        border_width=1,
        focused_border_width=1,
        content_padding=ft.Padding.symmetric(vertical=space(2)),
        cursor_color=tokens.theme.ink,
        cursor_width=1.5,
        on_submit=on_submit,
    )


class RememberToggle:
    """'Remember on this computer: yes / no', shown only where a keychain exists."""

    def __init__(self, tokens: Tokens, default: bool = True):
        self.tokens = tokens
        available = keychain.available()
        self.value = default and available
        self.control = ft.Row(spacing=space(3), visible=available)
        self.render()

    def render(self) -> None:
        self.control.controls = [
            detail_text(self.tokens, "Remember on this computer"),
            label(self.tokens, "yes", lambda: self.set(True), active=self.value),
            label(self.tokens, "no", lambda: self.set(False), active=not self.value),
        ]

    def set(self, value: bool) -> None:
        self.value = value
        self.render()
        self.control.update()


def centered(tokens: Tokens, *controls: ft.Control) -> ft.Control:
    return ft.Container(
        content=ft.Container(
            ft.Column(list(controls), spacing=space(6), tight=True),
            max_width=min(tokens.column_width_px, 520),
        ),
        alignment=ft.Alignment.CENTER,
        padding=space(8),
        expand=True,
    )


class UnlockView(View):
    def __init__(self, app, then: Callable[[], None]):
        super().__init__(app)
        self.then = then
        self.busy = False

    def build(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        self.field = passphrase_field(tokens, "Passphrase", self.submit, autofocus=True)
        self.remember = RememberToggle(tokens)
        self.message = detail_text(tokens, "")
        return centered(
            tokens,
            ft.Text("Your entries are locked.", style=tokens.body_style()),
            self.field,
            self.remember.control,
            self.message,
            label(tokens, "back to writing", self.app.show_editor),
        )

    async def submit(self, _event=None) -> None:
        if self.busy or not self.field.value:
            return
        self.busy = True
        self.message.value = "Unlocking"
        self.app.page.update()
        vault: Vault = self.app.vault
        try:
            unlocked = await asyncio.to_thread(vault.unlock, self.field.value)
        except WrongPassphrase:
            self.busy = False
            self.field.value = ""
            self.message.value = "That passphrase does not open this journal."
            self.app.page.update()
            await self.field.focus()
            return
        except Exception as error:  # a damaged vault.json, for one
            logger.exception("unlocking failed")
            self.busy = False
            self.message.value = f"This journal could not be unlocked: {error}"
            self.app.page.update()
            return
        if self.remember.value:
            await asyncio.to_thread(keychain.remember_seed, vault.fingerprint, unlocked.seed)
        self.message.value = "Reading entries"
        self.app.page.update()
        await self.app.finish_unlock(unlocked, self.then)

    def on_key(self, event: ft.KeyboardEvent) -> bool:
        if event.key == "Escape":
            self.app.show_editor()
            return True
        return False


class CreateView(View):
    """First run: there is no journal yet, so choose its passphrase."""

    def __init__(self, app):
        super().__init__(app)
        self.busy = False

    def build(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        self.first = passphrase_field(tokens, "Passphrase", self.focus_second, autofocus=True)
        self.second = passphrase_field(tokens, "Same passphrase again", self.submit)
        self.remember = RememberToggle(tokens)
        self.message = detail_text(tokens, "")
        advice = (
            "Choose a passphrase for your new journal. Six or more random words is "
            "strong and easy to type. It cannot be recovered if you forget it."
        )
        return centered(
            tokens,
            ft.Text("A new journal", style=tokens.body_style()),
            ft.Text(advice, style=tokens.small_style(tokens.theme.detail)),
            self.first,
            self.second,
            self.remember.control,
            self.message,
        )

    async def focus_second(self, _event=None) -> None:
        await self.second.focus()

    async def submit(self, _event=None) -> None:
        if self.busy:
            return
        passphrase = self.first.value or ""
        if len(passphrase) < MIN_PASSPHRASE_LENGTH:
            self.message.value = f"Use at least {MIN_PASSPHRASE_LENGTH} characters."
        elif passphrase != self.second.value:
            self.message.value = "Those did not match."
            self.second.value = ""
        else:
            self.busy = True
            self.message.value = "Creating"
            self.app.page.update()
            try:
                unlocked = await asyncio.to_thread(Vault.create, self.app.root, passphrase)
            except Exception as error:  # a folder that cannot be written, for one
                logger.exception("creating the journal failed")
                self.busy = False
                self.message.value = f"The journal could not be created: {error}"
                self.app.page.update()
                return
            if self.remember.value:
                await asyncio.to_thread(keychain.remember_seed, unlocked.fingerprint, unlocked.seed)
            self.app.vault = unlocked
            self.app.unlocked = unlocked
            self.app.show_editor()
            return
        self.app.page.update()


class MessageView(View):
    """A single quiet line while something happens, such as the first sync."""

    def __init__(self, app, message: str):
        super().__init__(app)
        self.message = message

    def build(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        return centered(tokens, detail_text(tokens, self.message))


class FetchingView(MessageView):
    """A new computer fetching the journal on first launch. If the fetch fails, it says
    why (offline, a bad token) and offers to try again; once it succeeds, the app moves
    on to the editor."""

    def __init__(self, app):
        super().__init__(app, "Fetching your journal from GitHub")

    def build(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        self.status = detail_text(tokens, "", color=tokens.theme.faint)
        self.retry = label(tokens, "try again", self.try_again)
        self.show_status()
        return centered(tokens, detail_text(tokens, self.message), self.status, self.retry)

    def show_status(self) -> None:
        self.status.value = self.app.sync_status
        self.retry.visible = not self.app.syncing

    def try_again(self) -> None:
        self.app.page.run_task(self.app.sync_now)

    def on_sync(self) -> None:
        self.show_status()
        self.app.page.update()
