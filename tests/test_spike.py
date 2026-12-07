"""The phone test's checks all pass on a computer that can run the journal."""

import httpx

from journal.spike import github_reachable, run_checks


def test_every_offline_check_passes_here(tmp_path):
    checks = run_checks(tmp_path, include_network=False)
    assert [check.name for check in checks if not check.passed] == []
    assert "launch 1" in checks[-1].detail
    assert "launch 2" in run_checks(tmp_path, include_network=False)[-1].detail


def test_github_check_reads_the_zen_endpoint():
    transport = httpx.MockTransport(lambda request: httpx.Response(200, text="Keep it simple."))
    detail = github_reachable(httpx.Client(transport=transport))
    assert "Keep it simple." in detail
