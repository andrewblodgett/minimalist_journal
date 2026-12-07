"""The views are built against a stand-in app (no window), which catches mistakes in how
Flet controls are put together, and the editor's saving rules are checked directly."""

from datetime import datetime, timedelta
from pathlib import Path
from types import SimpleNamespace

import flet as ft
import pytest

from journal.entry import Entry, now_local
from journal.fonts import bundled_fonts
from journal.settings import Settings
from journal.stats import monthly_usage, report
from journal.ui.editor import EditorView
from journal.ui.entry_list import PAGE_ROWS, EntryListView, highlighted
from journal.ui.settings_view import SettingsView
from journal.ui.stats_view import StatsView
from journal.ui.style import build_tokens
from journal.ui.unlock import CreateView, FetchingView, MessageView, UnlockView
from journal.vault import Vault

PASSPHRASE = "a passphrase for the ui tests"


class FakePage:
    """Records what views ask of the page instead of drawing anything."""

    def __init__(self):
        self.updates = 0
        self.tasks: list[tuple] = []

    def update(self) -> None:
        self.updates += 1

    def run_task(self, handler, *args, **kwargs) -> None:
        self.tasks.append((handler, args, kwargs))


class StandInApp:
    def __init__(self, root: Path):
        self.page = FakePage()
        self.root = root
        self.fonts = bundled_fonts()
        self.settings = Settings()
        self.tokens = build_tokens(self.settings, self.fonts)
        self.prompts = ["What did you notice today?"]
        self.vault = Vault.create(root, PASSPHRASE)
        self.unlocked = self.vault
        self.entries: list[Entry] = []
        self.unreadable: list[Path] = []
        self.saved: list[Entry] = []
        self.sync_status = "synced 9:20 pm"
        self.sync_enabled = True
        self.syncing = False

    def entry_saved(self, entry: Entry) -> None:
        self.saved.append(entry)

    async def sync_now(self): ...
    def show_editor(self, entry=None): ...
    def show_list(self): ...
    def show_settings(self): ...
    def show_stats(self): ...
    def change_settings(self, **changes): ...


@pytest.fixture
def app(tmp_path):
    return StandInApp(tmp_path / "vault")


def test_every_view_builds(app):
    app.entries = [Entry.new("A heron stood on the far bank."), Entry.new("Rain all day.")]
    views = [
        EditorView(app),
        EditorView(app, app.entries[0]),
        EntryListView(app),
        UnlockView(app, then=lambda: None),
        CreateView(app),
        SettingsView(app, back=None),
        MessageView(app, "Counting"),
        FetchingView(app),
        StatsView(app, report(app.entries, now_local())),
        StatsView(app, report([], now_local())),
    ]
    for view in views:
        assert isinstance(view.build(), ft.Control)


def test_new_editor_shows_the_prompt_and_saves_nothing_while_empty(app):
    editor = EditorView(app)
    editor.build()
    assert editor.field.hint_text == "What did you notice today?"
    editor.dirty = True
    editor.field.value = "   \n"
    editor.save()
    assert app.saved == []
    assert app.vault.entry_paths() == []


def test_editor_saves_a_new_entry_with_its_prompt_and_then_updates_it(app):
    editor = EditorView(app)
    editor.build()
    editor.dirty = True
    editor.field.value = "First words."
    editor.save()
    editor.dirty = True
    editor.field.value = "First words, then more."
    editor.save()

    assert len(app.vault.entry_paths()) == 1
    stored = app.vault.load(app.saved[-1].id)
    assert stored.body == "First words, then more."
    assert stored.prompt == "What did you notice today?"
    assert app.saved[0].id == app.saved[1].id
    assert editor.status.value.startswith("saved ")


def test_editing_an_existing_entry_keeps_its_id_and_date(app):
    original = Entry.new("Before.")
    app.vault.save(original)
    editor = EditorView(app, original)
    editor.build()
    assert editor.field.hint_text is None  # no prompt over an existing entry
    editor.dirty = True
    editor.field.value = "After."
    editor.leave()

    stored = app.vault.load(original.id)
    assert stored.body == "After."
    assert stored.created == original.created
    assert stored.modified >= original.modified


def test_editor_does_not_rewrite_an_unchanged_entry(app):
    original = Entry.new("Untouched.")
    path = app.vault.save(original)
    before = path.read_bytes()
    editor = EditorView(app, original)
    editor.build()
    editor.leave()
    assert path.read_bytes() == before


def test_rebuilding_the_editor_keeps_unsaved_typing(app):
    editor = EditorView(app)
    editor.build()
    editor.field.value = "typed in the last two seconds"
    editor.build()  # what a change of appearance does
    assert editor.field.value == "typed in the last two seconds"


def test_editor_shows_another_computers_edit_when_nothing_is_unsaved(app):
    original = Entry.new("written here")
    app.vault.save(original)
    editor = EditorView(app, original)
    editor.build()

    app.vault.save(original.edited("edited on the laptop"))  # brought in by sync
    editor.on_sync()

    assert editor.field.value == "edited on the laptop"
    editor.dirty = True
    editor.field.value = "edited on the laptop, and here"
    editor.save()
    assert [path.stem for path in app.vault.entry_paths()] == [original.id]


def test_editor_never_overwrites_another_computers_edit(app):
    original = Entry.new("written here")
    app.vault.save(original)
    editor = EditorView(app, original)
    editor.build()
    editor.dirty = True
    editor.field.value = "written here, and more"

    app.vault.save(original.edited("edited on the laptop"))  # brought in by sync
    editor.on_sync()
    assert editor.field.value == "written here, and more"  # unsaved typing stays
    editor.save()

    bodies = sorted(entry.body for entry in app.vault.load_all().entries)
    assert bodies == ["edited on the laptop", "written here, and more"]


def daily_entries(count: int) -> list[Entry]:
    """`count` entries a day apart, newest first, spanning several months."""
    newest = datetime(2026, 12, 6, 21).astimezone()
    return [Entry.new(f"Day {n}: rain again.", at=newest - timedelta(days=n)) for n in range(count)]


def headings(view: EntryListView) -> list[str]:
    """The month headings among the list's rows, in order."""
    return [
        control.content.value
        for control in view.rows.controls
        if isinstance(getattr(control, "content", None), ft.Text)
    ]


def test_the_list_builds_one_page_of_rows_and_adds_more_on_scrolling(app):
    app.entries = daily_entries(150)
    view = EntryListView(app)
    view.build()
    assert len(view.entry_rows) == PAGE_ROWS
    assert view.summary.value.startswith("150 entries")

    far_from_the_end = SimpleNamespace(pixels=0, max_scroll_extent=5000, viewport_dimension=600)
    view.on_scroll(far_from_the_end)
    assert len(view.entry_rows) == PAGE_ROWS
    near_the_end = SimpleNamespace(pixels=4500, max_scroll_extent=5000, viewport_dimension=600)
    view.on_scroll(near_the_end)
    assert len(view.entry_rows) == 2 * PAGE_ROWS
    assert len(headings(view)) == len(set(headings(view)))  # no month heading repeated


def test_arrowing_past_the_built_rows_adds_more(app):
    app.entries = daily_entries(150)
    view = EntryListView(app)
    view.build()
    for _ in range(PAGE_ROWS + 5):
        view.move(1)
    assert view.selected == PAGE_ROWS + 5
    assert len(view.entry_rows) > view.selected
    assert view.entry_rows[view.selected].control.border.left.color == app.tokens.theme.ink


def test_a_sync_status_change_leaves_the_rows_alone(app):
    app.entries = daily_entries(10)
    view = EntryListView(app)
    view.build()
    view.move(1)
    rows = view.entry_rows
    app.sync_status = "syncing"
    view.on_sync()
    assert view.entry_rows is rows
    assert view.sync_line.value == "syncing"


def test_new_entries_from_a_sync_keep_the_same_entry_selected(app):
    app.entries = daily_entries(10)
    view = EntryListView(app)
    view.build()
    view.move(2)
    selected = view.shown[view.selected]
    arrived = Entry.new("Brought in by sync.", at=app.entries[0].created + timedelta(hours=1))
    app.entries = [arrived, *app.entries]
    view.on_sync()
    assert view.shown[view.selected] is selected


def test_highlighted_marks_exactly_the_matches(app):
    spans = highlighted(app.tokens, "Rain again, rain.", [(0, 4), (12, 16)])
    marked = [span.text for span in spans if span.style.bgcolor == app.tokens.theme.mark]
    assert marked == ["Rain", "rain"]
    assert "".join(span.text for span in spans) == "Rain again, rain."


def test_tokens_follow_the_settings():
    fonts = bundled_fonts()
    tokens = build_tokens(Settings(text_size=24, column_width=60, theme="paper"), fonts)
    assert tokens.text_size == 24
    assert tokens.small_size < tokens.text_size < tokens.heading_size
    assert tokens.column_width_px == 60 * 24 // 2
    assert tokens.theme.name == "paper"
    assert tokens.text_italic_font == "IM Fell Great Primer Italic"


def test_tokens_fall_back_when_a_chosen_font_is_gone():
    tokens = build_tokens(Settings(text_font="Deleted Font"), bundled_fonts())
    assert tokens.text_font == "IM Fell Great Primer"


def test_stats_view_shows_a_word_and_its_months(app):
    app.entries = [
        Entry.new("the heron and the river", at=datetime(2026, 10, 3, 9).astimezone()),
        Entry.new("a heron again", at=datetime(2026, 12, 1, 21).astimezone()),
    ]
    view = StatsView(app, report(app.entries, datetime(2026, 12, 6, 22).astimezone()))
    view.build()
    view.show_word("heron", monthly_usage(app.entries, "heron"))
    summary = view.lookup_result.controls[0].content.value
    assert summary.startswith("\u201cheron\u201d: 2 times, first on Saturday 3 October 2026")
    view.show_word("otter", [])
    assert "haven\u2019t used" in view.lookup_result.controls[0].content.value
