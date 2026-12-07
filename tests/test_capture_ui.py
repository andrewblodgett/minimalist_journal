"""The phone's two screens, built against a stand-in app (no window or phone)."""

import flet as ft
import pytest

from journal.capture import CaptureStore, Pairing
from journal.fonts import bundled_fonts
from journal.settings import Settings
from journal.ui.capture_app import CaptureView, PairView
from journal.ui.style import build_tokens
from journal.vault import Vault


class StandInPage:
    def __init__(self):
        self.services = []
        self.tasks = []

    def update(self):
        pass

    def run_task(self, function, *args):
        self.tasks.append(function)


class StandInCaptureApp:
    def __init__(self, store: CaptureStore):
        self.page = StandInPage()
        self.store = store
        self.tokens = build_tokens(Settings(), bundled_fonts())
        self.prompts = ["What did you notice today?"]

    def status(self) -> str:
        return f"{len(self.store.waiting())} waiting"

    async def send_now(self):
        pass


@pytest.fixture
def app(tmp_path):
    vault = Vault.create(tmp_path / "desktop", "a passphrase for the capture ui tests")
    store = CaptureStore(tmp_path / "capture")
    store.pair(Pairing("me/journal-vault", "main", "token", vault.public_key).to_json())
    return StandInCaptureApp(store)


def test_both_screens_build(app):
    for view in (PairView(app), CaptureView(app)):
        assert isinstance(view.build(), ft.Control)


def test_writing_then_done_files_the_entry_and_clears_the_page(app):
    view = CaptureView(app)
    view.build()
    assert view.field.hint_text == "What did you notice today?"

    view.field.value = "On the bus, a dog in a raincoat."
    view.save()
    assert len(list(app.store.draft_dir.glob("*.json"))) == 1
    assert app.store.waiting() == []

    view.done()
    assert len(app.store.waiting()) == 1
    assert view.field.value == "" and view.entry is None
    assert app.send_now in app.page.tasks
    assert view.status.value == "1 waiting"


def test_an_emptied_page_throws_its_draft_away(app):
    view = CaptureView(app)
    view.build()
    view.field.value = "never mind"
    view.save()
    view.field.value = "   "
    view.save()
    view.done()
    assert app.store.waiting() == []
    assert list(app.store.draft_dir.glob("*.json")) == []
