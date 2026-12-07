"""Color themes, and the WCAG contrast math that keeps every one of them readable."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class Theme:
    name: str
    label: str
    ground: str  # page background
    ink: str  # entry text
    detail: str  # dates, counts, labels
    faint: str  # prompts and hints; still must pass 4.5:1
    rule: str  # hairlines between rows (decorative, no contrast requirement)
    mark: str  # search-match highlight background

    @property
    def text_colors(self) -> dict[str, str]:
        return {"ink": self.ink, "detail": self.detail, "faint": self.faint}


THEMES: dict[str, Theme] = {
    theme.name: theme
    for theme in (
        Theme(
            name="black",
            label="Black",
            ground="#000000",
            ink="#E9E6E0",
            detail="#8E8B85",
            faint="#78756F",
            rule="#2A2927",
            mark="#3B3934",
        ),
        Theme(
            name="dim",
            label="Dim",
            ground="#1B1B1A",
            ink="#DAD6CE",
            detail="#9A968F",
            faint="#8A867F",
            rule="#33322F",
            mark="#45433E",
        ),
        Theme(
            name="paper",
            label="Paper",
            ground="#F4F1EA",
            ink="#1A1917",
            detail="#5F5C56",
            faint="#6B6760",
            rule="#DCD7CC",
            mark="#E3DDCF",
        ),
    )
}

DEFAULT_THEME = "black"


def mix(start: str, end: str, fraction: float) -> str:
    """The color `fraction` of the way from `start` to `end`, mixing each sRGB channel."""
    a, b = _rgb(start), _rgb(end)
    channels = (round(x + (y - x) * fraction) for x, y in zip(a, b, strict=True))
    return "#" + "".join(f"{channel:02X}" for channel in channels)


def sequential_scale(theme: Theme, steps: int = 4) -> list[str]:
    """Shades for a heatmap or bars: index 0 (nothing) is the rule color, and each step
    moves evenly toward the ink color, which is the most."""
    return [theme.rule] + [mix(theme.rule, theme.ink, step / steps) for step in range(1, steps + 1)]


def _rgb(hex_color: str) -> tuple[int, int, int]:
    digits = hex_color.lstrip("#")
    return tuple(int(digits[i : i + 2], 16) for i in (0, 2, 4))


def _channel(value: int) -> float:
    """sRGB channel (0-255) to linear light, as defined by WCAG 2."""
    c = value / 255
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def relative_luminance(hex_color: str) -> float:
    r, g, b = _rgb(hex_color)
    return 0.2126 * _channel(r) + 0.7152 * _channel(g) + 0.0722 * _channel(b)


def contrast_ratio(foreground: str, background: str) -> float:
    """(L_lighter + 0.05) / (L_darker + 0.05); 4.5 is the WCAG AA minimum for body text."""
    a, b = relative_luminance(foreground), relative_luminance(background)
    lighter, darker = max(a, b), min(a, b)
    return (lighter + 0.05) / (darker + 0.05)
