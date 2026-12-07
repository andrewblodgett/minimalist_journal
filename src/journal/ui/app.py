"""The app controller: owns the journal state, shows one view at a time, and routes keys.

There is exactly one keyboard handler, on the page. It handles the global shortcuts and
passes everything else to whichever view is showing, so a view that is gone can never
react to a key (the first version's editor kept its handler after you left it).
"""

from __future__ import annotations

import asyncio
from collections.abc import Callable
from dataclasses import replace
from pathlib import Path
from typing import Protocol

import flet as ft

from journal import keychain
from journal.config import cache_dir, user_fonts_dir
from journal.crypto import WrongPassphrase
from journal.entry import Entry
from journal.fonts import Font, available_fonts, flet_font_map, prepare_assets
from journal.prompts import load_prompts
from journal.settings import load_settings, save_settings
from journal.ui.style import Tokens, build_tokens, flet_theme
from journal.vault import UnlockedVault, Vault

APP_TITLE = "Journal"


class View(Protocol):
    def build(self) -> ft.Control: ...

    def on_key(self, event: ft.KeyboardEvent) -> bool:
        """Handle a key the app did not; return True if it was used."""
        ...

    def leave(self) -> None:
        """Called before another view replaces this one (the editor saves here)."""
        ...


class JournalApp:
    def __init__(self, page: ft.Page, root: Path, fonts: list[Font]):
        self.page = page
        self.root = root
        self.fonts = fonts
        self.vault: Vault | None = Vault.open(root) if Vault.exists(root) else None
        self.unlocked: UnlockedVault | None = None
        self.entries: list[Entry] = []  # newest first; filled once unlocked
        self.unreadable: list[Path] = []
        self.settings = load_settings(root)
        self.tokens = build_tokens(self.settings, fonts)
        self.prompts = load_prompts(root)
        self.view: View | None = None

    # --- starting ---

    def start(self) -> None:
        page = self.page
        page.title = APP_TITLE
        page.fonts = flet_font_map(self.fonts)
        page.padding = 0
        page.spacing = 0
        page.on_keyboard_event = self.on_key
        page.window.min_width = 360
        page.window.min_height = 400
        page.window.prevent_close = True
        page.window.on_event = self.on_window_event
        self.apply_tokens()

        from journal.ui.editor import EditorView
        from journal.ui.unlock import CreateView

        if self.vault is None:
            self.show(CreateView(self))
        else:
            self.show(EditorView(self))

    def apply_tokens(self) -> None:
        self.page.theme = flet_theme(self.tokens)
        self.page.dark_theme = self.page.theme
        self.page.bgcolor = self.tokens.theme.ground

    # --- views ---

    def show(self, view: View) -> None:
        if self.view is not None:
            self.view.leave()
        self.view = view
        self.page.controls = [view.build()]
        self.page.update()

    def show_editor(self, entry: Entry | None = None) -> None:
        from journal.ui.editor import EditorView

        self.show(EditorView(self, entry))

    def show_list(self) -> None:
        from journal.ui.entry_list import EntryListView

        self.when_unlocked(lambda: self.show(EntryListView(self)))

    def show_settings(self) -> None:
        from journal.ui.settings_view import SettingsView

        previous = self.view
        self.show(SettingsView(self, back=previous))

    def when_unlocked(self, then: Callable[[], None]) -> None:
        """Run `then` once entries can be read: right away, with the remembered key, or
        after asking for the passphrase."""
        if self.unlocked is not None:
            then()
            return
        assert self.vault is not None
        seed = keychain.recall_seed(self.vault.fingerprint)
        if seed is not None:
            try:
                self.page.run_task(self.finish_unlock, self.vault.unlock_with_seed(seed), then)
                return
            except WrongPassphrase:
                keychain.forget_seed(self.vault.fingerprint)

        from journal.ui.unlock import UnlockView

        self.show(UnlockView(self, then))

    async def finish_unlock(self, vault: UnlockedVault, then: Callable[[], None]) -> None:
        self.unlocked = vault
        result = await asyncio.to_thread(vault.load_all)
        self.entries = result.entries
        self.unreadable = result.unreadable
        then()

    # --- entries ---

    def entry_saved(self, entry: Entry) -> None:
        """Keep the in-memory list in step with what the editor wrote."""
        if self.unlocked is None:
            return
        others = [existing for existing in self.entries if existing.id != entry.id]
        self.entries = sorted([*others, entry], key=lambda e: e.created, reverse=True)

    # --- settings ---

    def change_settings(self, **changes) -> None:
        self.settings = replace(self.settings, **changes).clamped()
        if self.root.exists():
            save_settings(self.root, self.settings)
        self.tokens = build_tokens(self.settings, self.fonts)
        self.apply_tokens()
        if self.view is not None:
            self.page.controls = [self.view.build()]
            self.page.update()

    # --- keys and window ---

    def on_key(self, event: ft.KeyboardEvent) -> None:
        if event.ctrl and event.key == "Q":
            self.page.run_task(self.quit)
        elif event.key == "F11":
            self.page.window.full_screen = not self.page.window.full_screen
            self.page.update()
        elif event.ctrl and event.key == "," and self.vault is not None:
            from journal.ui.settings_view import SettingsView

            if not isinstance(self.view, SettingsView):
                self.show_settings()
        elif self.view is not None:
            self.view.on_key(event)

    async def on_window_event(self, event: ft.WindowEvent) -> None:
        if event.type == ft.WindowEventType.CLOSE:
            await self.quit()

    async def quit(self) -> None:
        if self.view is not None:
            self.view.leave()
        await self.page.window.destroy()


def run(root: Path, web: bool = False) -> None:
    """Open the app. Fonts are copied into an app-managed assets folder first, because
    Flet can only load font files from inside its one assets folder."""
    fonts = available_fonts(user_fonts_dir())
    assets = cache_dir() / "assets"
    prepare_assets(assets, fonts)

    def main(page: ft.Page) -> None:
        JournalApp(page, root, fonts).start()

    ft.run(
        main,
        assets_dir=str(assets),
        view=ft.AppView.WEB_BROWSER if web else ft.AppView.FLET_APP,
        no_cdn=True,  # load the web renderer and its fonts locally: no requests to a CDN
    )


__all__ = ["JournalApp", "Tokens", "View", "run"]
