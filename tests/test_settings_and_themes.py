import json

import pytest

from journal.settings import RANGES, Settings, load_settings, save_settings
from journal.themes import THEMES, contrast_ratio


@pytest.mark.parametrize("theme", THEMES.values(), ids=lambda t: t.name)
@pytest.mark.parametrize("role", ["ink", "detail", "faint"])
def test_every_text_color_is_readable(theme, role):
    ratio = contrast_ratio(theme.text_colors[role], theme.ground)
    assert ratio >= 4.5, f"{theme.name}.{role} is only {ratio:.2f}:1"


def test_contrast_ratio_known_values():
    assert contrast_ratio("#FFFFFF", "#000000") == pytest.approx(21.0)
    assert contrast_ratio("#777777", "#777777") == pytest.approx(1.0)


def test_settings_round_trip(tmp_path):
    settings = Settings(text_font="Newsreader", text_size=22, theme="paper")
    save_settings(tmp_path, settings)
    assert load_settings(tmp_path) == settings


def test_missing_or_damaged_settings_fall_back_to_defaults(tmp_path):
    assert load_settings(tmp_path) == Settings()
    (tmp_path / "settings.json").write_text("{not json")
    assert load_settings(tmp_path) == Settings()


def test_out_of_range_values_are_clamped(tmp_path):
    (tmp_path / "settings.json").write_text(
        json.dumps({"text_size": 400, "line_height": 0.1, "column_width": "wide", "theme": "neon"})
    )
    settings = load_settings(tmp_path)
    assert settings.text_size == RANGES["text_size"][1]
    assert settings.line_height == RANGES["line_height"][0]
    assert settings.column_width == Settings().column_width
    assert settings.theme == "black"
