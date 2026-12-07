from datetime import date, timedelta

from journal.entry import Entry
from journal.prompts import load_prompts, prompt_for
from journal.search import match_spans, parse_query, search
from journal.text import preview, tokenize, word_count


def test_word_count_and_tokenize():
    text = "Don't panic — it's 3 o'clock, well-known fact."
    assert word_count(text) == 8
    assert tokenize(text) == ["don't", "panic", "it's", "o'clock", "well-known", "fact"]
    curly = "Curly \u2019quotes\u2019 don\u2019t matter"
    assert tokenize(curly) == ["curly", "quotes", "don't", "matter"]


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
