"""What every screen of the app provides. Subclasses override only what they use."""

from __future__ import annotations

import flet as ft


class View:
    def __init__(self, app):
        self.app = app

    def build(self) -> ft.Control:
        raise NotImplementedError

    def on_key(self, event: ft.KeyboardEvent) -> bool:
        """Handle a key the app did not; return True if it was used."""
        return False

    def leave(self) -> None:
        """Called before another view replaces this one (the editor saves here)."""

    def on_sync(self) -> None:
        """Called after a sync, while this view is showing, to refresh what it shows."""
