from datetime import date, timedelta

from journal.entry import Entry
from journal.prompts import load_prompts, prompt_for
from journal.search import match_spans, parse_query, search, snippet
from journal.text import _WORD, RIGHT_SINGLE_QUOTE, preview, tokenize, word_count


def test_word_count_and_tokenize():
    text = "Don't panic — it's 3 o'clock, well-known fact."
    assert word_count(text) == 8
    assert tokenize(text) == ["don't", "panic", "it's", "o'clock", "well-known", "fact"]
    curly = "Curly \u2019quotes\u2019 don\u2019t matter"
    assert tokenize(curly) == ["curly", "quotes", "don't", "matter"]


def test_tokenize_matches_straightening_each_word_after_matching():
    """tokenize straightens curly apostrophes in the whole text before matching, which is
    faster; it must give exactly what matching first and fixing each word gives."""
    text = (
        "\u0130stanbul\u2019s caf\u00e9 \u2014 na\u00efve, co-operate; 'quoted' "
        "rock\u2019n\u2019roll x2 \u00c9T\u00c9 don\u2019t-stop _under_ \u2019tis end\u2019"
    )
    word_by_word = [
        match.group().replace(RIGHT_SINGLE_QUOTE, "'").lower() for match in _WORD.finditer(text)
    ]
    assert tokenize(text) == word_by_word


def test_preview_takes_first_nonblank_line():
    assert preview("\n\n  Hello there  \nsecond") == "Hello there"
    assert preview("x" * 200, limit=10) == "x" * 9 + "…"


def test_search_requires_every_term():
    entries = [Entry.new("Eigenvalues are real"), Entry.new("Real coffee"), Entry.new("tea")]
    assert [e.body for e in search(entries, "real")] == ["Eigenvalues are real", "Real coffee"]
    assert [e.body for e in search(entries, "REAL coffee")] == ["Real coffee"]
    assert search(entries, "  ") == entries


def test_quoted_phrase_and_unbalanced_quote():
    assert parse_query('"symmetric matrix" proof') == ["symmetric matrix", "proof"]
    assert parse_query('"oops') == ['"oops']


def test_match_spans_merge_overlaps():
    assert match_spans("banana", "ban nan") == [(0, 5)]  # (0, 3) and (2, 5) overlap
    assert match_spans("Real real", "real") == [(0, 4), (5, 9)]


def test_daily_prompt_is_stable_and_varies():
    prompts = load_prompts()
    assert len(prompts) >= 50
    today = date(2026, 12, 6)
    assert prompt_for(today, prompts) == prompt_for(today, prompts)
    week = {prompt_for(today + timedelta(days=i), prompts) for i in range(7)}
    assert len(week) > 1


def test_custom_prompts_file_in_vault(tmp_path):
    (tmp_path / "prompts.txt").write_text("# mine\nOnly prompt\n")
    assert load_prompts(tmp_path) == ["Only prompt"]


def test_snippet_without_query_is_the_start_on_one_line():
    text, spans = snippet("First line.\n\nSecond line.")
    assert text == "First line. Second line."
    assert spans == []


def test_snippet_cuts_long_text_at_a_word():
    text, _ = snippet("word " * 100, limit=22)
    assert text == "word word word word…"


def test_snippet_moves_to_a_late_match_and_highlights_it():
    body = " ".join(["filler"] * 60) + " the lighthouse keeper " + " ".join(["more"] * 60)
    text, spans = snippet(body, "lighthouse", limit=80)
    assert text.startswith("…") and text.endswith("…")
    assert len(spans) == 1
    start, end = spans[0]
    assert text[start:end] == "lighthouse"


def test_snippet_highlights_case_insensitively_near_the_start():
    text, spans = snippet("Rain again. rain all day.", "RAIN")
    assert [text[s:e] for s, e in spans] == ["Rain", "rain"]
