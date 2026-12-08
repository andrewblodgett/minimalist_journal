from importlib import resources
from pathlib import Path

from journal.fonts import (
    BUNDLED_FONTS,
    available_fonts,
    bundled_fonts,
    bundled_fonts_dir,
    detail_font_choices,
    family_from_filename,
    find_font,
    flet_font_map,
    prepare_assets,
    user_fonts,
)
from journal.settings import DEFAULT_DETAIL_FONT, DEFAULT_TEXT_FONT


def test_bundled_fonts_live_inside_the_package():
    # Only the `journal` package goes into the installed app (see pyproject.toml), so
    # fonts kept anywhere else would be missing after `uv tool install`.
    package = Path(str(resources.files("journal")))
    assert bundled_fonts_dir().is_relative_to(package)


def test_every_bundled_font_file_is_present_with_its_license():
    fonts_dir = bundled_fonts_dir()
    for font in BUNDLED_FONTS:
        assert (fonts_dir / font.regular_file).is_file(), font.family
        if font.italic_file:
            assert (fonts_dir / font.italic_file).is_file(), font.family
        assert (fonts_dir / "licenses" / f"{font.package}.txt").is_file(), font.family
    assert len(bundled_fonts()) == len(BUNDLED_FONTS)


def test_default_fonts_are_bundled():
    families = {font.family for font in BUNDLED_FONTS}
    assert DEFAULT_TEXT_FONT in families
    assert DEFAULT_DETAIL_FONT in families


def test_family_from_filename():
    assert family_from_filename(Path("EB-Garamond-Italic.otf")) == ("EB Garamond", True)
    assert family_from_filename(Path("EB_Garamond-Regular.ttf")) == ("EB Garamond", False)
    assert family_from_filename(Path("Literata.ttf")) == ("Literata", False)
    assert family_from_filename(Path("Italic.ttf")) == ("Italic", True)


def _touch(folder: Path, name: str) -> Path:
    path = folder / name
    path.write_bytes(b"not really a font")
    return path


def test_user_fonts_pair_italics_and_skip_other_files(tmp_path):
    _touch(tmp_path, "Literata-Regular.ttf")
    _touch(tmp_path, "Literata-Italic.ttf")
    _touch(tmp_path, "Lonely-Italic.otf")
    _touch(tmp_path, "notes.txt")
    _touch(tmp_path, "IM-Fell-Great-Primer.ttf")  # clashes with a bundled family

    fonts = {font.family: font for font in user_fonts(tmp_path)}

    assert set(fonts) == {"Literata", "Lonely Italic"}
    assert fonts["Literata"].italic == tmp_path / "Literata-Italic.ttf"
    assert fonts["Literata"].italic_family == "Literata Italic"
    assert fonts["Lonely Italic"].italic is None
    assert fonts["Lonely Italic"].italic_family == "Lonely Italic"
    assert all(font.monospace is None and not font.bundled for font in fonts.values())


def test_missing_user_folder_is_fine(tmp_path):
    assert user_fonts(tmp_path / "absent") == []


def test_detail_choices_exclude_proportional_bundled_fonts(tmp_path):
    _touch(tmp_path, "Mystery.ttf")
    choices = {font.family for font in detail_font_choices(available_fonts(tmp_path))}
    assert "Monaspace Xenon" in choices
    assert "Mystery" in choices  # your own fonts are trusted to be what you want
    assert "IM Fell Great Primer" not in choices


def test_find_font_falls_back_when_a_font_disappears():
    fonts = bundled_fonts()
    assert find_font(fonts, "Removed Font", DEFAULT_TEXT_FONT).family == DEFAULT_TEXT_FONT


def test_prepare_assets_copies_fonts_and_removes_stale_ones(tmp_path):
    user_dir = tmp_path / "mine"
    user_dir.mkdir()
    _touch(user_dir, "Literata.ttf")
    fonts = available_fonts(user_dir)
    assets = tmp_path / "assets"
    (assets / "fonts").mkdir(parents=True)
    _touch(assets / "fonts", "user-Deleted.ttf")

    prepare_assets(assets, fonts)

    mapping = flet_font_map(fonts)
    for relative in mapping.values():
        assert (assets / relative).is_file(), relative
    assert mapping["Literata"] == "fonts/user-Literata.ttf"
    assert mapping["IM Fell Great Primer Italic"] == "fonts/im-fell-great-primer-italic.ttf"
    assert not (assets / "fonts" / "user-Deleted.ttf").exists()
