"""Design tokens: the single place the UI gets colors, fonts, and sizes from.

Sizes follow one modular scale (ratio 1.25) built on your chosen text size, and spacing
sits on a 4 px grid. Two font roles exist: the text font for writing and the detail
font (monospace) for dates, counts, and labels. There is no bold anywhere: hierarchy
comes from size, color, and the change of font.
"""

from __future__ import annotations

from dataclasses import dataclass

import flet as ft

from journal.fonts import Font, find_font
from journal.settings import DEFAULT_DETAIL_FONT, DEFAULT_TEXT_FONT, Settings
from journal.themes import THEMES, Theme

SCALE = 1.25
GRID = 4
FADE_MS = 150
TOOLTIP_WAIT_MS = 150
# Flutter has no "ch" unit, so a column of N characters is approximated as N half-ems,
# about the average width of a lowercase letter in the bundled text fonts.
AVERAGE_CHARACTER_EM = 0.5


def space(steps: int) -> int:
    """A distance on the 4 px grid."""
    return steps * GRID


@dataclass(frozen=True)
class Tokens:
    theme: Theme
    text_font: str
    text_italic_font: str
    detail_font: str
    text_size: int
    line_height: float
    column_width_px: int

    @property
    def small_size(self) -> int:
        """Previews and secondary text, one step down the scale."""
        return round(self.text_size / SCALE)

    @property
    def detail_size(self) -> int:
        """Detail font: two steps down, since monospace letters run wide."""
        return round(self.text_size / SCALE / SCALE)

    @property
    def heading_size(self) -> int:
        return round(self.text_size * SCALE)

    # --- text styles ---

    def body_style(self, color: str | None = None) -> ft.TextStyle:
        return ft.TextStyle(
            font_family=self.text_font,
            size=self.text_size,
            height=self.line_height,
            color=color or self.theme.ink,
        )

    def small_style(self, color: str | None = None) -> ft.TextStyle:
        """The text font one step down: previews and lists of words."""
        return ft.TextStyle(
            font_family=self.text_font,
            size=self.small_size,
            height=self.line_height,
            color=color or self.theme.ink,
        )

    def prompt_style(self) -> ft.TextStyle:
        return ft.TextStyle(
            font_family=self.text_italic_font,
            size=self.text_size,
            height=self.line_height,
            color=self.theme.faint,
        )

    def detail_style(self, color: str | None = None) -> ft.TextStyle:
        return ft.TextStyle(
            font_family=self.detail_font,
            size=self.detail_size,
            height=1.4,
            color=color or self.theme.detail,
        )


def build_tokens(settings: Settings, fonts: list[Font]) -> Tokens:
    settings = settings.clamped()
    text = find_font(fonts, settings.text_font, DEFAULT_TEXT_FONT)
    detail = find_font(fonts, settings.detail_font, DEFAULT_DETAIL_FONT)
    return Tokens(
        theme=THEMES[settings.theme],
        text_font=text.family,
        text_italic_font=text.italic_family,
        detail_font=detail.family,
        text_size=settings.text_size,
        line_height=settings.line_height,
        column_width_px=round(settings.column_width * settings.text_size * AVERAGE_CHARACTER_EM),
    )


def flet_theme(tokens: Tokens) -> ft.Theme:
    """A Material theme with Material's own effects switched off: no ripples, no hover
    tints, no colored focus, a thin quiet scrollbar."""
    colors = tokens.theme
    transparent = ft.Colors.TRANSPARENT
    return ft.Theme(
        font_family=tokens.text_font,
        color_scheme=ft.ColorScheme(
            primary=colors.ink,
            on_primary=colors.ground,
            secondary=colors.detail,
            surface=colors.ground,
            on_surface=colors.ink,
            on_surface_variant=colors.detail,
            outline=colors.rule,
            surface_tint=transparent,
        ),
        scaffold_bgcolor=colors.ground,
        canvas_color=colors.ground,
        splash_color=transparent,
        highlight_color=transparent,
        hover_color=transparent,
        focus_color=transparent,
        hint_color=colors.faint,
        divider_color=colors.rule,
        scrollbar_theme=ft.ScrollbarTheme(
            thickness=4,
            radius=0,
            thumb_color=colors.rule,
            track_color=transparent,
        ),
    )


# --- small building blocks shared by every view ---


def detail_text(tokens: Tokens, value: str, color: str | None = None, **kwargs) -> ft.Text:
    return ft.Text(value, style=tokens.detail_style(color), **kwargs)


def label(tokens: Tokens, text: str, on_click, active: bool = False) -> ft.GestureDetector:
    """A control drawn as a small text label: brighter on hover, never a button shape."""
    resting = tokens.theme.ink if active else tokens.theme.detail
    word = detail_text(tokens, text, color=resting)

    def hover(color: str):
        def handler(_):
            word.style = tokens.detail_style(color)
            word.update()

        return handler

    return ft.GestureDetector(
        content=word,
        mouse_cursor=ft.MouseCursor.CLICK,
        on_tap=lambda _: on_click(),
        on_enter=hover(tokens.theme.ink),
        on_exit=hover(resting),
    )


def tip(tokens: Tokens, message: str) -> ft.Tooltip:
    """A hover label: ink on a square patch, in the detail font."""
    return ft.Tooltip(
        message=message,
        decoration=ft.BoxDecoration(bgcolor=tokens.theme.ink, border_radius=0),
        text_style=tokens.detail_style(tokens.theme.ground),
        padding=ft.Padding.symmetric(horizontal=space(2), vertical=space(1)),
        wait_duration=TOOLTIP_WAIT_MS,
    )
