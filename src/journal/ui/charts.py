"""Small monochrome charts, built from plain containers and one canvas.

Rules every chart here follows:
- one sequential scale of shades, from the rule color (nothing) to ink (the most);
- text is set in text colors, never in a data shade;
- labels are selective: a few months, a few hours, the largest value;
- every mark shows its exact value on hover, and the area that responds to the pointer
  is at least as large as the mark.
"""

from __future__ import annotations

import math

import flet as ft
import flet.canvas as cv

from journal.stats import CALENDAR_WEEKS, LineFit
from journal.ui.style import Tokens, detail_text, space

CELL = 11  # px, one day in the calendar
GAP = 2  # px between neighbouring marks
STEP = CELL + GAP
LABEL_WIDTH = 48  # px, the column of row labels to the left of a chart
CHART_WIDTH = LABEL_WIDTH + CALENDAR_WEEKS * STEP
TOOLTIP_WAIT_MS = 150


def tip(tokens: Tokens, message: str) -> ft.Tooltip:
    """A hover label: ink on a square patch, in the detail font."""
    return ft.Tooltip(
        message=message,
        decoration=ft.BoxDecoration(bgcolor=tokens.theme.ink, border_radius=0),
        text_style=tokens.detail_style(tokens.theme.ground),
        padding=ft.Padding.symmetric(horizontal=space(2), vertical=space(1)),
        wait_duration=TOOLTIP_WAIT_MS,
    )


def axis_style(tokens: Tokens) -> ft.TextStyle:
    """Detail text with a line height of 1, so labels can be placed to the pixel."""
    style = tokens.detail_style(tokens.theme.faint)
    style.height = 1.0
    return style


def placed_labels(
    tokens: Tokens, labels: list[tuple[float, str]], width: float, height: float
) -> ft.Stack:
    """Labels at given horizontal positions, for an axis under or over a chart."""
    style = axis_style(tokens)
    return ft.Stack(
        [ft.Text(text, style=style, left=x, top=0, no_wrap=True) for x, text in labels],
        width=width,
        height=height,
    )


def row_labels(tokens: Tokens, labels: list[tuple[int, str]], row_step: float, mark: float):
    """Labels for chosen rows of a grid, each centred on its row of marks."""
    style = axis_style(tokens)
    size = tokens.detail_size
    rows = max(index for index, _ in labels) + 1
    return ft.Stack(
        [
            ft.Text(text, style=style, top=index * row_step + (mark - size) / 2, left=0)
            for index, text in labels
        ],
        width=LABEL_WIDTH,
        height=rows * row_step,
    )


def cell(tokens: Tokens, shade: str | None, message: str, width: float, height: float):
    return ft.Container(
        width=width,
        height=height,
        bgcolor=shade,
        tooltip=tip(tokens, message) if shade else None,
    )


def scale_key(tokens: Tokens, shades: list[str]) -> ft.Row:
    """less [] [] [] [] [] more"""
    return ft.Row(
        [
            detail_text(tokens, "less", color=tokens.theme.faint),
            ft.Row(
                [ft.Container(width=CELL, height=CELL, bgcolor=shade) for shade in shades],
                spacing=GAP,
            ),
            detail_text(tokens, "more", color=tokens.theme.faint),
        ],
        spacing=space(2),
    )


def columns(
    tokens: Tokens, values: list[tuple[int, str]], step: float, height: float, shade: str
) -> ft.Row:
    """Vertical bars for counts over time, `step` px apart. Each bar's hover area is the
    full height of the chart, so short bars are as easy to point at as tall ones. Empty
    periods keep a one pixel tick in the rule color, so the baseline stays readable."""
    most = max((value for value, _ in values), default=0) or 1
    width = max(step - GAP, 1)
    bars = []
    for value, message in values:
        bar_height = height * value / most if value else 1
        bars.append(
            ft.Container(
                ft.Container(
                    width=width,
                    height=max(bar_height, 1),
                    bgcolor=shade if value else tokens.theme.rule,
                ),
                width=width,
                height=height,
                alignment=ft.Alignment.BOTTOM_CENTER,
                tooltip=tip(tokens, message),
            )
        )
    return ft.Row(bars, spacing=step - width, vertical_alignment=ft.CrossAxisAlignment.END)


def horizontal_bar(tokens: Tokens, fraction: float, max_width: float, shade: str):
    return ft.Container(width=max(max_width * fraction, 2), height=CELL - 3, bgcolor=shade)


# --- log-log plots for the word-frequency laws ---

PLOT_MARGIN_BOTTOM = 24
PLOT_MARGIN_TOP = 8
POINT_RADIUS = 3
TICK = 4  # px
# Every bundled detail font is monospace, with letters about 0.6 em wide; that is enough
# to leave room for axis labels without measuring text.
MONOSPACE_ADVANCE_EM = 0.6


def label_width(tokens: Tokens, text: str) -> float:
    return len(text) * tokens.detail_size * MONOSPACE_ADVANCE_EM


def decade_label(exponent: int) -> str:
    """1, 10, 100, 1,000, 10,000"""
    return f"{10**exponent:,}"


def log_log_plot(tokens: Tokens, fit: LineFit, width: float, height: float) -> cv.Canvas:
    """The (log x, log y) points a line was fitted to, with that line drawn through them.
    Axes are marked at powers of ten, labelled with the plain numbers."""
    xs = [x for x, _ in fit.points]
    ys = [y for _, y in fit.points]
    x_low, x_high = math.floor(min(xs)), max(math.ceil(max(xs)), math.floor(min(xs)) + 1)
    y_low, y_high = math.floor(min(ys)), max(math.ceil(max(ys)), math.floor(min(ys)) + 1)
    y_labels = [decade_label(exponent) for exponent in range(y_low, y_high + 1)]
    left = max(label_width(tokens, text) for text in y_labels) + 2 * TICK + space(1)
    right = width - label_width(tokens, decade_label(x_high)) / 2 - space(1)
    top, bottom = PLOT_MARGIN_TOP, height - PLOT_MARGIN_BOTTOM

    def px(x: float) -> float:
        return left + (x - x_low) / (x_high - x_low) * (right - left)

    def py(y: float) -> float:
        return bottom - (y - y_low) / (y_high - y_low) * (bottom - top)

    theme = tokens.theme
    rule = ft.Paint(color=theme.rule, stroke_width=1)
    label_style = axis_style(tokens)
    shapes: list[cv.Shape] = [
        cv.Line(left, bottom, right, bottom, paint=rule),
        cv.Line(left, top, left, bottom, paint=rule),
    ]
    for exponent in range(x_low, x_high + 1):
        x = px(exponent)
        shapes.append(cv.Line(x, bottom, x, bottom + TICK, paint=rule))
        shapes.append(
            cv.Text(
                x,
                bottom + TICK + 2,
                decade_label(exponent),
                style=label_style,
                alignment=ft.Alignment.TOP_CENTER,
            )
        )
    for exponent in range(y_low, y_high + 1):
        y = py(exponent)
        shapes.append(cv.Line(left - TICK, y, left, y, paint=rule))
        shapes.append(
            cv.Text(
                left - 2 * TICK,
                y,
                decade_label(exponent),
                style=label_style,
                alignment=ft.Alignment.CENTER_RIGHT,
            )
        )

    dot = ft.Paint(color=theme.detail, style=ft.PaintingStyle.FILL)
    shapes.extend(cv.Circle(px(x), py(y), POINT_RADIUS, paint=dot) for x, y in fit.points)

    def line_y(x: float) -> float:
        return fit.intercept + fit.slope * x

    shapes.append(
        cv.Line(
            px(min(xs)),
            py(line_y(min(xs))),
            px(max(xs)),
            py(line_y(max(xs))),
            paint=ft.Paint(color=theme.ink, stroke_width=2, stroke_cap=ft.StrokeCap.ROUND),
        )
    )
    return cv.Canvas(shapes, width=width, height=height)
