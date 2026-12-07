"""Appearance settings with a live preview. Every change is saved at once to
settings.json in the journal folder, so it reaches your other devices through sync.

Font names are set in their own typeface, so the list is its own specimen. Numbers are
changed with small minus and plus steps rather than sliders, which keeps Material's widgets
out of the page and makes every value exact.
"""

from __future__ import annotations

from datetime import datetime

import flet as ft

from journal.config import user_fonts_dir
from journal.dates import long_date
from journal.fonts import Font, detail_font_choices, text_font_choices
from journal.settings import RANGES
from journal.themes import THEMES
from journal.ui.style import Tokens, detail_text, label, space
from journal.ui.view import View

MINUS_SIGN = "\u2212"  # the typographic minus, the same width as the plus sign
STEPS = {"text_size": 1, "line_height": 0.05, "column_width": 5}
PREVIEW_TEXT = (
    "The snow came in sideways all afternoon, and by four the streetlights were on. "
    "I walked the long way home anyway, counting the windows that were already lit: "
    "nineteen on one side of the street, twenty-three on the other."
)


class SettingsView(View):
    def __init__(self, app, back):
        super().__init__(app)
        self.back = back

    def build(self) -> ft.Control:
        tokens: Tokens = self.app.tokens
        settings = self.app.settings
        fonts: list[Font] = self.app.fonts

        controls = ft.Column(
            [
                section(tokens, "Theme"),
                ft.Row(
                    [
                        label(
                            tokens,
                            theme.label,
                            lambda name=name: self.app.change_settings(theme=name),
                            active=name == settings.theme,
                        )
                        for name, theme in THEMES.items()
                    ],
                    spacing=space(6),
                ),
                section(tokens, "Spacing"),
                self.stepper(tokens, "Text size", "text_size", settings.text_size, "{:.0f} px"),
                self.stepper(tokens, "Line height", "line_height", settings.line_height, "{:.2f}"),
                self.stepper(
                    tokens, "Column width", "column_width", settings.column_width, "{:.0f} ch"
                ),
                section(tokens, "Text font"),
                font_list(
                    tokens,
                    text_font_choices(fonts),
                    tokens.text_font,
                    lambda family: self.app.change_settings(text_font=family),
                ),
                section(tokens, "Detail font, for dates and numbers"),
                font_list(
                    tokens,
                    detail_font_choices(fonts),
                    tokens.detail_font,
                    lambda family: self.app.change_settings(detail_font=family),
                ),
                section(tokens, "Your own fonts"),
                ft.Text(
                    "Put .ttf or .otf files in this folder and restart the journal:",
                    style=tokens.detail_style(),
                ),
                ft.Text(
                    str(user_fonts_dir()),
                    style=tokens.detail_style(tokens.theme.ink),
                    selectable=True,
                ),
            ],
            spacing=space(2),
            scroll=ft.ScrollMode.AUTO,
            expand=True,
        )

        top = ft.Row(
            [
                detail_text(tokens, "Settings"),
                label(tokens, "done", self.close),
            ],
            alignment=ft.MainAxisAlignment.SPACE_BETWEEN,
        )
        body = ft.Row(
            [
                ft.Container(controls, width=360, expand=False),
                ft.Container(
                    preview(tokens),
                    expand=True,
                    # An alignment lets the preview keep its own width (the column width)
                    # instead of being stretched to fill the space.
                    alignment=ft.Alignment.TOP_LEFT,
                    padding=ft.Padding.only(left=space(12)),
                ),
            ],
            vertical_alignment=ft.CrossAxisAlignment.START,
            expand=True,
        )
        return ft.Container(
            ft.Column([top, ft.Container(height=space(6)), body], spacing=0, expand=True),
            padding=space(8),
            expand=True,
        )

    def stepper(self, tokens: Tokens, title: str, name: str, value: float, fmt: str) -> ft.Row:
        low, high = RANGES[name]
        step = STEPS[name]

        def change(direction: int):
            def apply():
                new = min(max(value + direction * step, low), high)
                self.app.change_settings(**{name: new})

            return apply

        return ft.Row(
            [
                ft.Container(detail_text(tokens, title), width=140),
                label(tokens, MINUS_SIGN, change(-1)),
                ft.Container(
                    detail_text(tokens, fmt.format(value), color=tokens.theme.ink),
                    width=72,
                    alignment=ft.Alignment.CENTER,
                ),
                label(tokens, "+", change(+1)),
            ],
            spacing=space(2),
        )

    def close(self) -> None:
        if self.back is None:
            self.app.show_editor()
        else:
            self.app.show(self.back)

    def on_key(self, event: ft.KeyboardEvent) -> bool:
        if event.key == "Escape":
            self.close()
            return True
        return False


def section(tokens: Tokens, title: str) -> ft.Control:
    return ft.Container(
        detail_text(tokens, title, color=tokens.theme.faint),
        padding=ft.Padding.only(top=space(6), bottom=space(1)),
    )


def font_list(tokens: Tokens, fonts: list[Font], current: str, choose) -> ft.Control:
    rows = []
    for font in fonts:
        chosen = font.family == current
        name = ft.Text(
            font.family,
            style=ft.TextStyle(
                font_family=font.family,
                size=tokens.small_size,
                color=tokens.theme.ink if chosen else tokens.theme.detail,
            ),
        )
        marker = detail_text(tokens, "—" if chosen else "", color=tokens.theme.ink)
        rows.append(
            ft.GestureDetector(
                content=ft.Row([ft.Container(marker, width=space(6)), name], spacing=0),
                mouse_cursor=ft.MouseCursor.CLICK,
                on_tap=lambda _, family=font.family: choose(family),
            )
        )
    return ft.Column(rows, spacing=space(1))


def preview(tokens: Tokens) -> ft.Control:
    """A sample entry set exactly as the editor would set it."""
    sample_date = datetime(2026, 12, 6, 21, 14)
    return ft.Container(
        ft.Column(
            [
                detail_text(tokens, long_date(sample_date)),
                ft.Container(height=space(6)),
                ft.Text(PREVIEW_TEXT, style=tokens.body_style()),
                ft.Container(height=space(6)),
                ft.Text(
                    "What did you notice today that nobody else did?",
                    style=tokens.prompt_style(),
                ),
                ft.Container(height=space(6)),
                detail_text(tokens, "1,204 entries, 318,962 words"),
            ],
            spacing=0,
        ),
        max_width=tokens.column_width_px,
    )
