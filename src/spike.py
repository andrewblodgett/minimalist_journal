"""The phone test app: `scripts/build_apk.sh --spike` builds this instead of main.py.

It runs the checks in journal/spike.py, shows the screen size the app is given, and
has a text field for checking the keyboard. Take a photo of the screen, or copy the
lines it prints with `adb logcat`, and the results say what capture mode needs.
"""

import flet as ft

from journal.config import data_dir
from journal.spike import run_checks


def main(page: ft.Page) -> None:
    page.title = "Journal phone test"
    page.bgcolor = "#000000"
    page.padding = 20
    page.scroll = ft.ScrollMode.AUTO
    style = ft.TextStyle(font_family="monospace", size=14, color="#E9E6E0")
    faint = ft.TextStyle(font_family="monospace", size=14, color="#8E8B85")

    lines: list[ft.Control] = []
    for check in run_checks(data_dir()):
        verdict = "ok  " if check.passed else "FAIL"
        print(f"journal-spike {verdict} {check.name}: {check.detail}")
        lines.append(ft.Text(f"{verdict} {check.name}", style=style))
        lines.append(ft.Text(check.detail, style=faint))

    size = ft.Text("", style=faint)

    def show_size(_=None) -> None:
        size.value = f"screen: {page.width} x {page.height} logical pixels, {page.platform}"
        print(f"journal-spike size {size.value}")
        page.update()

    page.on_resize = show_size
    page.add(
        *lines,
        size,
        ft.TextField(
            hint_text="type here to check the keyboard",
            text_style=style,
            hint_style=faint,
            multiline=True,
        ),
    )
    show_size()


ft.run(main)
