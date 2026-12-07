"""The app controller (JournalApp) driven without a window: a fake page records what the
app draws, and sync is replaced by stand-ins so each test controls how it ends."""

import asyncio
from pathlib import Path

import pytest

from journal import sync
from journal.config import Config
from journal.entry import Entry, now_local
from journal.fonts import bundled_fonts
from journal.stats import report
from journal.sync import Offline, SyncReport
from journal.ui.app import JournalApp
from journal.ui.editor import EditorView
from journal.ui.stats_view import StatsView
from journal.ui.unlock import CreateView, FetchingView, MessageView
from journal.vault import Vault

PASSPHRASE = "a passphrase for the app tests"


class FakeWindow:
    def __init__(self):
        self.destroyed = False

    async def destroy(self) -> None:
        self.destroyed = True


class FakePage:
    def __init__(self):
        self.controls: list = []
        self.tasks: list[tuple] = []
        self.window = FakeWindow()

    def update(self) -> None:
        pass

    def run_task(self, handler, *args, **kwargs) -> None:
        self.tasks.append((handler, args, kwargs))


def make_app(root: Path, syncing: bool = True) -> JournalApp:
    config = Config(sync_repo="me/journal-vault" if syncing else "")
    return JournalApp(FakePage(), root, bundled_fonts(), config)


@pytest.fixture
def root(tmp_path) -> Path:
    return tmp_path / "vault"


def test_a_new_computer_says_why_fetching_failed(root, monkeypatch):
    def offline(_root, _config):
        raise Offline("GitHub cannot be reached right now.")

    monkeypatch.setattr(sync, "sync_configured", offline)
    app = make_app(root)
    app.start()
    assert isinstance(app.view, FetchingView)

    asyncio.run(app.sync_now())

    assert isinstance(app.view, FetchingView)  # still waiting for the journal
    assert app.view.status.value == "offline"
    assert app.view.retry.visible


def test_a_finished_fetch_moves_on_from_the_fetching_view(root, monkeypatch):
    monkeypatch.setattr(sync, "sync_configured", lambda _root, _config: SyncReport())
    app = make_app(root)
    app.start()
    asyncio.run(app.sync_now())
    assert isinstance(app.view, CreateView)  # nothing on GitHub yet: start a journal


def test_a_sync_leaves_other_message_views_alone(root, monkeypatch):
    monkeypatch.setattr(sync, "sync_configured", lambda _root, _config: SyncReport())
    Vault.create(root, PASSPHRASE)
    app = make_app(root)
    counting = MessageView(app, "Counting")
    app.show(counting)
    asyncio.run(app.sync_now())
    assert app.view is counting


def test_an_unexpected_sync_error_is_reported_not_left_syncing(root, monkeypatch):
    def broken(_root, _config):
        raise KeyError("tree")

    monkeypatch.setattr(sync, "sync_configured", broken)
    Vault.create(root, PASSPHRASE)
    app = make_app(root)
    asyncio.run(app.sync_now())
    assert not app.syncing
    assert app.sync_status == "sync failed (details in the log)"


def test_a_save_during_a_sync_still_counts_as_unsynced(root, monkeypatch):
    app = make_app(root)

    def save_while_syncing(_root, _config):
        app.entry_saved(Entry.new("written while the sync ran"))
        return SyncReport()

    monkeypatch.setattr(sync, "sync_configured", save_while_syncing)
    Vault.create(root, PASSPHRASE)
    asyncio.run(app.sync_now())
    assert app.unsynced_changes


def test_closing_waits_for_a_running_sync_then_sends_the_rest(root, monkeypatch):
    Vault.create(root, PASSPHRASE)
    app = make_app(root)
    started: list[int] = []

    def record(_root, _config):
        started.append(app.saves_made)
        return SyncReport()

    monkeypatch.setattr(sync, "sync_configured", record)

    async def close_during_a_sync():
        app.syncing = True  # a sync that began before the last save
        app.entry_saved(Entry.new("the last words"))

        async def finish_the_running_sync():
            await asyncio.sleep(0.2)
            app.syncing = False

        running = asyncio.create_task(finish_the_running_sync())
        await app.quit()
        await running

    asyncio.run(close_during_a_sync())
    assert started == [1]  # one more sync, which included the last save
    assert not app.unsynced_changes
    assert app.page.window.destroyed


def test_the_numbers_page_follows_a_theme_change(root):
    Vault.create(root, PASSPHRASE)
    app = make_app(root, syncing=False)
    stats = StatsView(app, report([Entry.new("a few words")], now_local()))
    app.show(stats)
    black = stats.shades
    app.change_settings(theme="paper")
    assert stats.shades != black


def test_the_numbers_are_counted_again_only_after_a_change(root, monkeypatch):
    from journal import stats

    counts: list[int] = []
    real_report = stats.report

    def counting_report(entries, now):
        counts.append(len(entries))
        return real_report(entries, now)

    monkeypatch.setattr(stats, "report", counting_report)
    Vault.create(root, PASSPHRASE)
    app = make_app(root, syncing=False)
    app.unlocked = Vault.open(root).unlock(PASSPHRASE)
    asyncio.run(app.open_stats())
    asyncio.run(app.open_stats())
    assert counts == [0]
    assert isinstance(app.view, StatsView)

    app.entry_saved(Entry.new("one more"))
    asyncio.run(app.open_stats())
    assert counts == [0, 1]


def test_new_appearance_keeps_the_text_being_typed(root):
    Vault.create(root, PASSPHRASE)
    app = make_app(root, syncing=False)
    editor = EditorView(app)
    app.show(editor)
    editor.field.value = "not saved yet"
    app.change_settings(text_size=24)
    assert app.view is editor
    assert editor.field.value == "not saved yet"
