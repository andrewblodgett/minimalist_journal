"""The fonts the journal can use: the bundled set plus any files you add yourself.

Flet registers each font family from a single file, so an italic is its own family
("IM Fell Great Primer Italic"). Every font file the app may show has to sit inside the
one assets folder Flet serves; `prepare_assets` builds that folder on the desktop by
copying the bundled fonts and your own fonts into it.
"""

from __future__ import annotations

import re
import shutil
from dataclasses import dataclass
from importlib import resources
from pathlib import Path

FONTS_SUBDIR = "fonts"
FONT_SUFFIXES = (".ttf", ".otf")
ITALIC_SUFFIX = " Italic"


@dataclass(frozen=True)
class BundledFont:
    """A font shipped with the app, built from a Fontsource package by scripts/build_fonts.py."""

    family: str
    package: str  # Fontsource npm package name, without the @fontsource/ scope
    monospace: bool
    has_italic: bool

    @property
    def regular_file(self) -> str:
        return f"{self.package}-regular.ttf"

    @property
    def italic_file(self) -> str | None:
        return f"{self.package}-italic.ttf" if self.has_italic else None


# Text fonts set entries and prompts; detail fonts (all monospace) set dates and numbers.
BUNDLED_FONTS: tuple[BundledFont, ...] = (
    BundledFont("IM Fell Great Primer", "im-fell-great-primer", monospace=False, has_italic=True),
    BundledFont("Newsreader", "newsreader", monospace=False, has_italic=True),
    BundledFont("iA Writer Quattro", "ia-writer-quattro", monospace=False, has_italic=True),
    BundledFont("iA Writer Mono", "ia-writer-mono", monospace=True, has_italic=True),
    BundledFont("Monaspace Neon", "monaspace-neon", monospace=True, has_italic=False),
    BundledFont("Monaspace Argon", "monaspace-argon", monospace=True, has_italic=False),
    BundledFont("Monaspace Xenon", "monaspace-xenon", monospace=True, has_italic=False),
    BundledFont("Monaspace Radon", "monaspace-radon", monospace=True, has_italic=False),
    BundledFont("Monaspace Krypton", "monaspace-krypton", monospace=True, has_italic=False),
    BundledFont("DM Mono", "dm-mono", monospace=True, has_italic=False),
    BundledFont("IBM Plex Mono", "ibm-plex-mono", monospace=True, has_italic=False),
)


@dataclass(frozen=True)
class Font:
    """A font family the settings screen can offer, wherever its files come from."""

    family: str
    regular: Path
    italic: Path | None
    monospace: bool | None  # None for your own fonts, which are not inspected
    bundled: bool

    @property
    def italic_family(self) -> str:
        """The family name to use for italic text; falls back to the regular face."""
        return self.family + ITALIC_SUFFIX if self.italic else self.family


def bundled_fonts_dir() -> Path:
    """Inside the `journal` package, so installing the package installs the fonts."""
    return Path(str(resources.files("journal"))) / "assets" / FONTS_SUBDIR


def bundled_fonts(fonts_dir: Path | None = None) -> list[Font]:
    fonts_dir = fonts_dir or bundled_fonts_dir()
    found = []
    for bundled in BUNDLED_FONTS:
        regular = fonts_dir / bundled.regular_file
        if not regular.exists():
            continue
        italic = fonts_dir / bundled.italic_file if bundled.italic_file else None
        if italic is not None and not italic.exists():
            italic = None
        found.append(Font(bundled.family, regular, italic, bundled.monospace, bundled=True))
    return found


_STYLE_SUFFIX = re.compile(r"[-_ ]?(regular|italic)$", re.IGNORECASE)


def family_from_filename(path: Path) -> tuple[str, bool]:
    """Read a family name and whether the file is italic from a name like `EB-Garamond-Italic.otf`.

    The style word at the end is dropped, and hyphens and underscores become spaces.
    """
    stem = path.stem
    match = _STYLE_SUFFIX.search(stem)
    is_italic = bool(match) and match.group(1).lower() == "italic"
    if match and match.start() > 0:
        stem = stem[: match.start()]
    family = re.sub(r"[-_]+", " ", stem).strip()
    return family, is_italic


def user_fonts(user_dir: Path) -> list[Font]:
    """Fonts from your own folder. A file whose family matches a bundled font is ignored."""
    if not user_dir.is_dir():
        return []
    taken = {font.family.casefold() for font in BUNDLED_FONTS}
    regulars: dict[str, Path] = {}
    italics: dict[str, Path] = {}
    for path in sorted(user_dir.iterdir()):
        if path.suffix.lower() not in FONT_SUFFIXES or not path.is_file():
            continue
        family, is_italic = family_from_filename(path)
        if not family or family.casefold() in taken:
            continue
        (italics if is_italic else regulars).setdefault(family, path)
    fonts = []
    for family, regular in regulars.items():
        fonts.append(Font(family, regular, italics.get(family), monospace=None, bundled=False))
    # An italic file with no regular partner still deserves to be usable.
    for family, italic in italics.items():
        if family not in regulars:
            fonts.append(Font(family + ITALIC_SUFFIX, italic, None, monospace=None, bundled=False))
    return sorted(fonts, key=lambda font: font.family.casefold())


def available_fonts(user_dir: Path | None = None, fonts_dir: Path | None = None) -> list[Font]:
    fonts = bundled_fonts(fonts_dir)
    if user_dir is not None:
        fonts += user_fonts(user_dir)
    return fonts


def text_font_choices(fonts: list[Font]) -> list[Font]:
    """Any font can set your entries."""
    return list(fonts)


def detail_font_choices(fonts: list[Font]) -> list[Font]:
    """Dates and numbers need even-width figures: bundled monospace fonts and your own."""
    return [font for font in fonts if font.monospace is not False]


def find_font(fonts: list[Font], family: str, fallback: str) -> Font:
    by_family = {font.family: font for font in fonts}
    return by_family.get(family) or by_family[fallback]


def flet_font_map(fonts: list[Font]) -> dict[str, str]:
    """The `page.fonts` mapping: family name to a path inside the assets folder."""
    mapping = {}
    for font in fonts:
        mapping[font.family] = f"{FONTS_SUBDIR}/{_asset_name(font, font.regular)}"
        if font.italic is not None:
            mapping[font.italic_family] = f"{FONTS_SUBDIR}/{_asset_name(font, font.italic)}"
    return mapping


def _asset_name(font: Font, path: Path) -> str:
    # Your own files are prefixed so they can never overwrite a bundled file.
    return path.name if font.bundled else f"user-{path.name}"


def prepare_assets(assets_dir: Path, fonts: list[Font]) -> None:
    """Fill `assets_dir/fonts` with exactly the given fonts, copying only what changed."""
    target = assets_dir / FONTS_SUBDIR
    target.mkdir(parents=True, exist_ok=True)
    wanted: dict[str, Path] = {}
    for font in fonts:
        for path in (font.regular, font.italic):
            if path is not None:
                wanted[_asset_name(font, path)] = path
    for existing in target.iterdir():
        if existing.name not in wanted:
            existing.unlink()
    for name, source in wanted.items():
        destination = target / name
        if not _same_file(source, destination):
            shutil.copy2(source, destination)


def _same_file(source: Path, destination: Path) -> bool:
    if not destination.exists():
        return False
    a, b = source.stat(), destination.stat()
    return a.st_size == b.st_size and int(a.st_mtime) == int(b.st_mtime)
