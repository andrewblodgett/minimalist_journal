import json

import pytest

from journal.settings import RANGES, Settings, load_settings, save_settings
from journal.themes import THEMES, contrast_ratio, mix, relative_luminance, sequential_scale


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


def test_mix_runs_between_its_ends():
    assert mix("#000000", "#FFFFFF", 0) == "#000000"
    assert mix("#000000", "#FFFFFF", 1) == "#FFFFFF"
    assert mix("#000000", "#FFFFFF", 0.5) == "#808080"


@pytest.mark.parametrize("theme", THEMES.values(), ids=lambda theme: theme.name)
def test_heatmap_shades_step_steadily_from_rule_to_ink(theme):
    shades = sequential_scale(theme)
    assert shades[0] == theme.rule and shades[-1].upper() == theme.ink.upper()
    lightness = [relative_luminance(shade) for shade in shades]
    rising = lightness[-1] > lightness[0]
    assert lightness == sorted(lightness, reverse=not rising)
    assert len(set(shades)) == len(shades)
