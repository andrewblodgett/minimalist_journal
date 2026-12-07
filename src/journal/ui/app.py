"""The app controller: owns the journal state, shows one view at a time, routes keys,
and syncs in the background.

There is exactly one keyboard handler, on the page. It handles the global shortcuts and
passes everything else to whichever view is showing, so a view that is gone can never
react to a key (the first version's editor kept its handler after you left it).
"""

from __future__ import annotations

import asyncio
import contextlib
import logging
from collections.abc import Callable
from dataclasses import replace
from pathlib import Path
from typing import TYPE_CHECKING

import flet as ft

from journal import keychain
from journal.config import Config, cache_dir, data_dir, user_fonts_dir
from journal.crypto import WrongPassphrase
from journal.dates import clock_time
from journal.entry import Entry, now_local
from journal.fonts import Font, available_fonts, flet_font_map, prepare_assets
from journal.prompts import load_prompts
from journal.settings import SETTINGS_FILE, load_settings, save_settings
from journal.ui.style import build_tokens, flet_theme
from journal.ui.view import View
from journal.vault import HEADER_FILE, UnlockedVault, Vault

if TYPE_CHECKING:
    from journal.stats import Report

APP_TITLE = "Journal"
SYNC_EVERY_S = 15 * 60
SYNC_ON_CLOSE_LIMIT_S = 8
SYNC_WAIT_POLL_S = 0.1

logger = logging.getLogger(__name__)


class JournalApp:
    def __init__(self, page: ft.Page, root: Path, fonts: list[Font], config: Config):
        self.page = page
        self.root = root
        self.fonts = fonts
        self.config = config
        self.vault: Vault | None = Vault.open(root) if Vault.exists(root) else None
        self.unlocked: UnlockedVault | None = None
        self.entries: list[Entry] = []  # newest first; filled once unlocked
        self.unreadable: list[Path] = []
        # The last numbers report and the entries list it counted. Saving or reloading
        # replaces `entries` with a new list, which is how a stale report is noticed.
        self.counted: tuple[list[Entry], Report] | None = None
        self.settings = load_settings(root)
        self.tokens = build_tokens(self.settings, fonts)
        self.prompts = load_prompts(root)
        self.view: View | None = None
        self.sync_status = ""  # shown quietly in the entry list
        self.syncing = False
        # Counting saves, rather than keeping a flag, means a save made while a sync is
        # running still counts as unsynced once that sync finishes.
        self.saves_made = 0
        self.saves_synced = 0

    @property
    def sync_enabled(self) -> bool:
        return bool(self.config.sync_repo)

    @property
    def unsynced_changes(self) -> bool:
        return self.saves_made != self.saves_synced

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
        from journal.ui.unlock import CreateView, FetchingView

        if self.vault is not None:
            self.show(EditorView(self))
        elif self.sync_enabled:
            # A new computer: fetch the journal instead of offering to start a new one.
            self.show(FetchingView(self))
        else:
            self.show(CreateView(self))
        if self.sync_enabled:
            self.page.run_task(self.sync_now)
            self.page.run_task(self.sync_periodically)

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
        if self.unsynced_changes:
            self.page.run_task(self.sync_now)

    def show_stats(self) -> None:
        self.when_unlocked(lambda: self.page.run_task(self.open_stats))

    async def open_stats(self) -> None:
        """Count everything off the UI thread, with a quiet line showing meanwhile. The
        last count is reused while the entries and the date are the same."""
        from journal.stats import report
        from journal.ui.stats_view import StatsView
        from journal.ui.unlock import MessageView

        now = now_local()
        if self.counted is not None:
            counted_entries, result = self.counted
            if counted_entries is self.entries and result.today == now.date():
                self.show(StatsView(self, result))
                return
        waiting = MessageView(self, "Counting")
        self.show(waiting)
        entries = self.entries
        result = await asyncio.to_thread(report, list(entries), now)
        self.counted = (entries, result)
        if self.view is waiting:
            self.show(StatsView(self, result))

    def show_settings(self) -> None:
        from journal.ui.settings_view import SettingsView

        self.show(SettingsView(self, back=self.view))

    def when_unlocked(self, then: Callable[[], None]) -> None:
        """Run `then` once entries can be read: right away, with the remembered key, or
        after asking for the passphrase."""
        if self.unlocked is not None:
            then()
        else:
            self.page.run_task(self.unlock_then, then)

    async def unlock_then(self, then: Callable[[], None]) -> None:
        """Try the key remembered in the keychain, else ask for the passphrase. The
        keychain is read off the UI thread: a locked keyring waits for its own prompt."""
        vault = self.vault
        assert vault is not None
        seed = await asyncio.to_thread(keychain.recall_seed, vault.fingerprint)
        if seed is not None:
            try:
                unlocked = vault.unlock_with_seed(seed)
            except WrongPassphrase:
                await asyncio.to_thread(keychain.forget_seed, vault.fingerprint)
            else:
                await self.finish_unlock(unlocked, then)
                return

        from journal.ui.unlock import UnlockView

        self.show(UnlockView(self, then))

    async def finish_unlock(self, vault: UnlockedVault, then: Callable[[], None]) -> None:
        self.unlocked = vault
        await self.reload_entries()
        then()

    async def reload_entries(self) -> None:
        if self.unlocked is None:
            return
        result = await asyncio.to_thread(self.unlocked.load_all)
        self.entries = result.entries
        self.unreadable = result.unreadable

    # --- entries ---

    def entry_saved(self, entry: Entry) -> None:
        """Keep the in-memory list in step with what the editor wrote."""
        self.saves_made += 1
        if self.unlocked is None:
            return
        others = [existing for existing in self.entries if existing.id != entry.id]
        self.entries = sorted([*others, entry], key=lambda e: e.created, reverse=True)

    # --- settings ---

    def change_settings(self, **changes) -> None:
        self.settings = replace(self.settings, **changes).clamped()
        if self.root.exists():
            save_settings(self.root, self.settings)
            self.saves_made += 1
        self.rebuild_appearance()

    def rebuild_appearance(self) -> None:
        self.tokens = build_tokens(self.settings, self.fonts)
        self.apply_tokens()
        if self.view is not None:
            self.page.controls = [self.view.build()]
            self.page.update()

    # --- sync ---

    async def sync_now(self) -> None:
        from journal.sync import Offline, SyncError, sync_configured

        if not self.sync_enabled or self.syncing:
            return
        self.syncing = True
        saves_included = self.saves_made
        self.set_sync_status("syncing")
        report = None
        try:
            report = await asyncio.to_thread(sync_configured, self.root, self.config)
        except Offline:
            status = "offline"
        except SyncError as error:
            status = f"sync failed: {error}"
        except Exception:
            logger.exception("sync failed unexpectedly")
            status = "sync failed (details in the log)"
        else:
            status = f"synced {clock_time(now_local())}"
            self.saves_synced = saves_included
        finally:
            self.syncing = False
        self.set_sync_status(status)
        if report is not None:
            await self.take_in_sync(report.downloaded, report.changed_entries_here)

    async def sync_before_closing(self) -> None:
        """Let a sync already running finish, then send whatever it did not include."""
        while self.syncing:
            await asyncio.sleep(SYNC_WAIT_POLL_S)
        if self.unsynced_changes:
            await self.sync_now()

    async def take_in_sync(self, downloaded: list[str], entries_changed: bool) -> None:
        """Refresh whatever a sync changed underneath the app."""
        from journal.ui.editor import EditorView
        from journal.ui.unlock import CreateView, FetchingView

        if (HEADER_FILE in downloaded or self.vault is None) and Vault.exists(self.root):
            fresh = Vault.open(self.root)
            self.vault = fresh
            if self.unlocked is not None:  # a new passphrase set elsewhere; same key
                self.unlocked = fresh.unlock_with_seed(self.unlocked.seed)
        if isinstance(self.view, FetchingView):
            self.show(EditorView(self) if self.vault else CreateView(self))
        if SETTINGS_FILE in downloaded:
            self.settings = load_settings(self.root)
            self.rebuild_appearance()
        if entries_changed:
            await self.reload_entries()
        if self.view is not None:
            self.view.on_sync()

    def set_sync_status(self, status: str) -> None:
        self.sync_status = status
        if self.view is not None:
            self.view.on_sync()

    async def sync_periodically(self) -> None:
        while True:
            await asyncio.sleep(SYNC_EVERY_S)
            await self.sync_now()

    # --- keys and window ---

    def on_key(self, event: ft.KeyboardEvent) -> None:
        from journal.ui.settings_view import SettingsView

        if event.ctrl and event.key == "Q":
            self.page.run_task(self.quit)
        elif event.key == "F11":
            self.page.window.full_screen = not self.page.window.full_screen
            self.page.update()
        elif event.ctrl and event.key == "," and self.vault is not None:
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
        if self.sync_enabled and (self.unsynced_changes or self.syncing):
            # One last try to send today's writing, without holding the window open long.
            with contextlib.suppress(TimeoutError):
                await asyncio.wait_for(self.sync_before_closing(), SYNC_ON_CLOSE_LIMIT_S)
        await self.page.window.destroy()


def run(root: Path, config: Config, web: bool = False, capture: bool = False) -> None:
    """Open the app: the full journal on a computer, or capture mode on a phone (or on
    a computer when `capture` is set, to try it). Fonts are copied into an app-managed
    assets folder first, because Flet only loads font files from its one assets folder."""
    fonts = available_fonts(user_fonts_dir())
    assets = cache_dir() / "assets"
    prepare_assets(assets, fonts)

    def main(page: ft.Page) -> None:
        if capture or page.platform in (ft.PagePlatform.ANDROID, ft.PagePlatform.IOS):
            from journal.capture import CaptureStore
            from journal.ui.capture_app import CaptureApp

            CaptureApp(page, CaptureStore(data_dir() / "capture"), fonts).start()
        else:
            JournalApp(page, root, fonts, config).start()

    ft.run(
        main,
        assets_dir=str(assets),
        view=ft.AppView.WEB_BROWSER if web else ft.AppView.FLET_APP,
        no_cdn=True,  # load the web renderer and its fonts locally: no requests to a CDN
    )
