"""Lab for the primary-source reading canon: lineage, citations, ordering, and paper arithmetic."""

from __future__ import annotations

import graphlib
import subprocess
import sys
from dataclasses import replace
from importlib import metadata

import pytest

from api_labs.f23_history_and_primary_sources.canon_audit import (
    CANON,
    CanonEntry,
    CitationError,
    canon_problems,
    current_successors,
    find_rfc_references,
    obsoleted_by,
    parse_library_citation,
    reading_waves,
    retry_amplification,
    slow_fraction,
    source_line_count,
    stale_rfc_references,
    verify_library_citation,
)

ROUTER_APP = "starlette 1.10.0 starlette/routing.py, Router.app"


@pytest.mark.unit
def test_obsoleted_by_inverts_the_obsoletes_headers() -> None:
    assert obsoleted_by(7230) == (9110, 9112)
    assert obsoleted_by(7234) == (9111,)
    assert obsoleted_by(7540) == (9113,)
    assert obsoleted_by(9110) == ()


@pytest.mark.unit
def test_http_1_1_of_1999_resolves_to_the_three_documents_of_2022() -> None:
    assert current_successors(2616) == {9110, 9111, 9112}
    assert current_successors(7540) == {9113}
    assert current_successors(7807) == {9457}
    assert current_successors(9110) == {9110}


@pytest.mark.unit
def test_rfc_references_are_found_in_every_spelling_without_duplicates() -> None:
    text = (
        "RFC 9110 Section 9.2.2, rfc-7230, https://tools.ietf.org/html/rfc7231#s, RFC 9110, RFC 12"
    )
    assert find_rfc_references(text) == (9110, 7230, 7231)


@pytest.mark.unit
def test_stale_references_flag_the_rfc_cited_by_the_installed_h11_source() -> None:
    source = metadata.distribution("h11").locate_file("h11/_connection.py").read_text("utf-8")
    stale = stale_rfc_references(source)
    assert stale[7230] == {9110, 9112}
    assert stale_rfc_references("RFC 9112 Section 6.3") == {}


@pytest.mark.unit
def test_library_citation_syntax_is_strict() -> None:
    parsed = parse_library_citation(ROUTER_APP)
    assert (parsed.package, parsed.version, parsed.path, parsed.symbol) == (
        "starlette",
        "1.10.0",
        "starlette/routing.py",
        "Router.app",
    )
    for bad in (
        "starlette starlette/routing.py, Router.app",
        "starlette 1.10.0 starlette/routing.py Router.app",
        "starlette 1.10.0 starlette/routing.txt, Router.app",
        "starlette 1.10.0 starlette/routing.py, Router..app",
    ):
        with pytest.raises(CitationError) as caught:
            parse_library_citation(bad)
        assert caught.value.kind == "syntax"


@pytest.mark.unit
def test_method_citation_resolves_to_the_method_not_the_class() -> None:
    class_line = verify_library_citation("starlette 1.10.0 starlette/routing.py, Router")
    method_line = verify_library_citation(ROUTER_APP)
    assert (class_line, method_line) == (586, 685)


@pytest.mark.unit
@pytest.mark.parametrize(
    ("citation", "kind"),
    [
        ("starlette 1.9.0 starlette/routing.py, Router.app", "version"),
        ("no-such-distribution 1.0.0 pkg/mod.py, thing", "not-installed"),
        ("starlette 1.10.0 starlette/no_such_module.py, Router", "file"),
        ("starlette 1.10.0 ../starlette-1.10.0.dist-info/METADATA.py, Router", "file"),
        ("starlette 1.10.0 /etc/hosts.py, Router", "file"),
        ("starlette 1.10.0 starlette/routing.py, Router.no_such_method", "symbol"),
        ("starlette 1.10.0 starlette/routing.py, Starlette", "symbol"),
    ],
)
def test_each_broken_link_of_a_citation_reports_its_own_failure_kind(
    citation: str, kind: str
) -> None:
    with pytest.raises(CitationError) as caught:
        verify_library_citation(citation)
    assert caught.value.kind == kind


@pytest.mark.unit
def test_verifying_a_citation_does_not_import_the_cited_package() -> None:
    probe = """
import sys
from api_labs.f23_history_and_primary_sources.canon_audit import verify_library_citation

assert "uvicorn.server" not in sys.modules
line = verify_library_citation("uvicorn 0.54.0 uvicorn/server.py, Server.serve")
assert line == 88
assert "uvicorn.server" not in sys.modules
"""
    subprocess.run(  # noqa: S603 - Fixed script and current interpreter.
        [sys.executable, "-c", probe], check=True, timeout=5
    )


@pytest.mark.unit
def test_every_source_entry_of_the_canon_resolves_in_the_pinned_releases() -> None:
    assert canon_problems() == ()
    sources = [entry for entry in CANON if entry.kind == "source"]
    assert len(sources) >= 10
    assert all(verify_library_citation(entry.citation or "") > 0 for entry in sources)


@pytest.mark.unit
def test_canon_problems_catches_each_class_of_rot() -> None:
    base = CANON[0]
    duplicate = (base, base)
    assert any("duplicate key" in p for p in canon_problems(duplicate))
    dangling = (replace(base, after=("rfc99999",)),)
    assert canon_problems(dangling) == ("rfc3986: unknown prerequisite rfc99999",)
    stale = (CanonEntry("rfc7540", "rfc", "HTTP/2 of 2015", "all"),)
    assert canon_problems(stale) == ("rfc7540: obsoleted by 9113",)
    unlisted = (CanonEntry("rfc99999", "rfc", "invented", "all"),)
    assert canon_problems(unlisted) == ("rfc99999: RFC missing from the lineage table",)
    nope = "starlette 1.10.0 starlette/routing.py, Nope"
    moved = (CanonEntry("x", "source", "t", "r", (), nope),)
    (problem,) = canon_problems(moved)
    assert problem.startswith("x: symbol:")


@pytest.mark.unit
def test_reading_waves_put_every_prerequisite_in_an_earlier_wave() -> None:
    waves = reading_waves()
    wave_of = {key: i for i, wave in enumerate(waves) for key in wave}
    assert len(wave_of) == len(CANON)
    for entry in CANON:
        assert all(wave_of[dep] < wave_of[entry.key] for dep in entry.after), entry.key
    assert "rfc9110" in waves[1]
    assert wave_of["rfc3986"] == 0
    assert wave_of["h11-framing"] > wave_of["rfc9112"]
    assert wave_of["asgi-3.0"] > wave_of["pep-3156"]


@pytest.mark.unit
def test_reading_waves_are_deterministic_and_sorted() -> None:
    first, second = reading_waves(), reading_waves()
    assert first == second
    assert all(list(wave) == sorted(wave) for wave in first)
    assert first[0] == tuple(sorted(e.key for e in CANON if not e.after))


@pytest.mark.unit
def test_reading_waves_reject_circular_prerequisites() -> None:
    loop = (
        CanonEntry("a", "paper", "A", "r", ("b",)),
        CanonEntry("b", "paper", "B", "r", ("a",)),
    )
    with pytest.raises(graphlib.CycleError):
        reading_waves(loop)


@pytest.mark.unit
def test_source_line_count_prices_the_read() -> None:
    assert source_line_count(ROUTER_APP) == 772
    assert source_line_count("fastapi 0.162.0 fastapi/routing.py, get_request_handler") == 6552


@pytest.mark.unit
def test_tail_at_scale_arithmetic_reproduces_the_printed_figures() -> None:
    assert slow_fraction(1, 0.01) == pytest.approx(0.01)
    assert round(slow_fraction(100, 0.01), 2) == 0.63
    assert round(slow_fraction(2000, 1e-4), 2) == 0.18
    assert slow_fraction(100, 0.01) < 100 * 0.01
    assert slow_fraction(5, 1.0) == 1.0
    assert slow_fraction(10**9, 1e-12) == pytest.approx(0.0009995001666, rel=1e-9)


@pytest.mark.unit
def test_slow_fraction_rejects_impossible_inputs() -> None:
    for fanout, p in ((0, 0.1), (3, -0.1), (3, 1.5)):
        with pytest.raises(ValueError, match="fanout"):
            slow_fraction(fanout, p)


@pytest.mark.unit
def test_retry_budget_caps_amplification_below_the_attempt_limit() -> None:
    assert retry_amplification(3) == 3.0
    assert retry_amplification(3, 0.1) == pytest.approx(1.1)
    assert retry_amplification(1, 0.1) == 1.0
    with pytest.raises(ValueError, match="max_attempts"):
        retry_amplification(0)
    with pytest.raises(ValueError, match="retry_ratio"):
        retry_amplification(3, -0.5)
