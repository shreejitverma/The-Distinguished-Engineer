"""Tests for the executable glossary probes."""

from __future__ import annotations

import random
from datetime import UTC, datetime, timedelta, timezone

import pytest

from api_labs.f27_reference.executable_glossary import (
    PROBES,
    Gcra,
    TokenBucket,
    etag_match,
    http_date,
    run_probe,
)


@pytest.mark.unit
@pytest.mark.parametrize(
    ("left", "right", "strong", "weak"),
    [
        ('W/"1"', 'W/"1"', False, True),
        ('W/"1"', 'W/"2"', False, False),
        ('W/"1"', '"1"', False, True),
        ('"1"', '"1"', True, True),
    ],
)
def test_etag_comparison_matches_rfc_9110_table_3(
    left: str, right: str, strong: bool, weak: bool
) -> None:
    assert etag_match(left, right, strong=True) is strong
    assert etag_match(left, right, strong=False) is weak


@pytest.mark.unit
def test_http_date_is_imf_fixdate_in_gmt_for_any_offset() -> None:
    utc = datetime(1994, 11, 6, 8, 49, 37, tzinfo=UTC)
    assert http_date(utc) == "Sun, 06 Nov 1994 08:49:37 GMT"
    tokyo = utc.astimezone(timezone(timedelta(hours=9)))
    assert http_date(tokyo) == "Sun, 06 Nov 1994 08:49:37 GMT"
    with pytest.raises(ValueError, match="aware"):
        http_date(datetime(1994, 11, 6, 8, 49, 37))


@pytest.mark.unit
def test_gcra_admits_a_burst_then_denies_then_recovers_one_interval_later() -> None:
    interval = 1_000_000_000
    limiter = Gcra(interval_ns=interval, burst=3)
    assert [limiter.allow(0) for _ in range(4)] == [True, True, True, False]
    assert limiter.retry_after_ns(0) == interval
    assert limiter.allow(interval - 1) is False
    assert limiter.allow(interval) is True
    assert limiter.allow(interval) is False


@pytest.mark.unit
def test_gcra_and_token_bucket_make_identical_decisions() -> None:
    interval = 1_000
    rng = random.Random(20261129)  # noqa: S311 - deterministic test data, not security
    now = 0
    gcra = Gcra(interval_ns=interval, burst=5)
    bucket = TokenBucket(interval_ns=interval, burst=5)
    decisions: list[bool] = []
    for _ in range(2_000):
        now += rng.choice([0, 0, 100, 400, 1_000, 3_000])
        got = gcra.allow(now)
        assert got is bucket.allow(now)
        decisions.append(got)
    assert True in decisions
    assert False in decisions


@pytest.mark.unit
def test_gcra_idle_time_does_not_bank_more_than_burst() -> None:
    limiter = Gcra(interval_ns=1_000, burst=2)
    assert [limiter.allow(10**12) for _ in range(3)] == [True, True, False]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_request_smuggling_probe_shows_transfer_encoding_beats_content_length() -> None:
    facts = await run_probe("request smuggling")
    assert facts["headers_kept"] == [b"content-length", b"host", b"transfer-encoding"]
    assert facts["body"] == b"abc"
    assert facts["ended_by"] == "EndOfMessage"
    assert facts["leftover_is_next_request"] is True


@pytest.mark.unit
@pytest.mark.asyncio
async def test_pydantic_probe_separates_lax_strict_and_extra_policy() -> None:
    facts = await run_probe("strict mode")
    assert facts == {
        "lax_coerces_str_to_int": True,
        "strict_error": "int_type",
        "default_extra_ignores": True,
        "forbid_error": ("extra_forbidden", ("x",)),
    }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_probe_get_implies_head_and_405_names_allowed_methods() -> None:
    facts = await run_probe("safe method")
    assert facts == {
        "head_status": 200,
        "post_status": 405,
        "allow": ["GET", "HEAD"],
        "slash_status": 307,
        "slash_location": "http://test/a",
    }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fastapi_probe_validation_failure_is_422_with_loc() -> None:
    facts = await run_probe("unprocessable content")
    assert facts == {
        "bad_status": 422,
        "type": "int_parsing",
        "loc": ["path", "n"],
        "good": {"n": 7},
    }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_cors_probe_preflight_needs_origin_and_request_method() -> None:
    facts = await run_probe("preflight")
    assert facts["allowed_status"] == 200
    assert facts["allowed_origin"] == "https://app.example"
    assert facts["max_age"] == "600"
    assert facts["denied_status"] == 400
    assert facts["denied_has_allow_origin"] is False
    assert facts["denied_text"] == "Disallowed CORS origin"
    assert facts["plain_options_is_not_preflight"] is True


@pytest.mark.unit
@pytest.mark.asyncio
async def test_jwt_probe_pinned_algorithms_reject_none_but_unverified_decode_reads_it() -> None:
    facts = await run_probe("alg none")
    assert facts == {"pinned": "InvalidAlgorithmError", "unverified_claims": {"sub": "1"}}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sqlalchemy_probe_async_lazy_load_is_missing_greenlet_and_selectinload_fixes() -> (
    None
):
    facts = await run_probe("MissingGreenlet")
    assert facts == {"lazy_error": "MissingGreenlet", "selectinload_count": 2}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_asgi_probe_transport_sends_http_scope_and_skips_lifespan() -> None:
    facts = await run_probe("scope")
    assert facts["status"] == 204
    assert facts["scope_types"] == ["http"]
    assert facts["lifespan_ran"] is False
    assert facts["asgi"] == {"version": "3.0"}
    assert facts["path"] == "/x"
    assert facts["raw_path"] == b"/x"
    assert facts["query_string"] == b"a=1"
    assert facts["root_path"] == ""


@pytest.mark.unit
@pytest.mark.asyncio
async def test_default_limits_probe_matches_the_numbers_the_glossary_quotes() -> None:
    facts = await run_probe("default limits")
    assert facts == {
        "anyio_default_threads": 40,
        "pool_size": 5,
        "max_overflow": 10,
        "pool_timeout": 30.0,
    }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_registry_terms_are_unique_cited_and_runnable() -> None:
    terms = [probe.term for probe in PROBES]
    assert len(terms) == len(set(terms))
    for probe in PROBES:
        assert probe.source
        assert await probe.run()
    with pytest.raises(KeyError):
        await run_probe("no such term")
