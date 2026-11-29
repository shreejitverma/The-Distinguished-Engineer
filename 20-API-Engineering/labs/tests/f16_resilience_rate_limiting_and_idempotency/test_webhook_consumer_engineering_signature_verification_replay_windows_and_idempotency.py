"""Tests for the webhook consumer: raw-bytes HMAC, replay window, and inbox deduplication."""

import base64
import hashlib
import hmac
import sqlite3
from collections.abc import AsyncIterator
from typing import Any

import httpx
import pytest
from fastapi import FastAPI

from api_labs.f16_resilience_rate_limiting_and_idempotency import webhook_consumer as wc
from api_labs.f16_resilience_rate_limiting_and_idempotency.webhook_consumer import (
    ConsumerConfig,
    Inbox,
    InboxRow,
    Outcome,
    Reason,
    Rejection,
    ReplayWindow,
    compute_signature,
    create_app,
    create_naive_app,
    endpoint_verification_response,
    github_signature_header,
    parse_headers,
    parse_signing_key,
    signature_header,
    signed_content,
    verify,
    verify_github_signature,
)

SPEC_KEY = "whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw"
NOW = 1_700_000_000
SOURCE = "default"
JSON = {"content-type": "application/json"}
BODY = b'{"type":"invoice.paid","data":{"id":"in_1"}}'


class Clock:
    def __init__(self, now: int) -> None:
        self.now = now

    def __call__(self) -> float:
        return float(self.now)


def key_bytes() -> bytes:
    return parse_signing_key(SPEC_KEY)


def headers_for(
    body: bytes, msg_id: str = "msg_1", timestamp: int = NOW, keys: tuple[bytes, ...] | None = None
) -> dict[str, str]:
    signing = keys if keys is not None else (key_bytes(),)
    return {
        "webhook-id": msg_id,
        "webhook-timestamp": str(timestamp),
        "webhook-signature": signature_header(signing, msg_id, timestamp, body),
    }


def make_app(
    clock: Clock | None = None,
    inbox: Inbox | None = None,
    **overrides: Any,
) -> tuple[FastAPI, Inbox]:
    config = ConsumerConfig(keys=(key_bytes(),), **overrides)
    store = inbox if inbox is not None else Inbox(config.retention_seconds)
    return create_app(config, store, clock if clock is not None else Clock(NOW)), store


def client(app: FastAPI) -> httpx.AsyncClient:
    return httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")


def rejection_of(headers: dict[str, str], body: bytes, now: int = NOW) -> Rejection:
    with pytest.raises(Rejection) as info:
        verify(headers.items(), body, (key_bytes(),), ReplayWindow(), now)
    return info.value


# --- primitives anchored to published vectors -------------------------------------------------


@pytest.mark.unit
def test_github_published_vector_matches() -> None:
    header = github_signature_header(b"It's a Secret to Everybody", b"Hello, World!")
    assert header == "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17"
    assert verify_github_signature(b"It's a Secret to Everybody", b"Hello, World!", header)
    assert not verify_github_signature(b"It's a Secret to Everybody", b"Hello, World?", header)


@pytest.mark.unit
def test_standard_webhooks_endpoint_verification_vector() -> None:
    challenge = "0njH7N3kV5eXPB+/eh+eoA2Ahvz2JgNp0iC/BLOl6yM="
    assert (
        endpoint_verification_response(key_bytes(), challenge)
        == "v1,2WoO4Z1kjgoudcvk4PX/8LDD6FNJDEUHMtYqZpNx/FA="
    )


@pytest.mark.unit
def test_signature_is_the_spec_formula_over_id_timestamp_and_raw_body() -> None:
    expected = base64.b64encode(
        hmac.new(key_bytes(), b"msg_1." + str(NOW).encode() + b"." + BODY, hashlib.sha256).digest()
    ).decode()
    assert compute_signature(key_bytes(), "msg_1", NOW, BODY) == expected
    assert len(expected) == 44
    assert signed_content("msg_1", NOW, BODY) == b"msg_1.1700000000." + BODY


@pytest.mark.unit
@pytest.mark.parametrize(
    ("value", "message"),
    [
        ("plain-secret", "must start with"),
        ("whsec_!!!!", "not valid base64"),
        ("whsec_QQ", "must be 24-64 bytes"),
        ("whsec_", "must be 24-64 bytes"),
        ("whsec_" + base64.b64encode(bytes(65)).decode(), "must be 24-64 bytes"),
    ],
    ids=["no-prefix", "bad-alphabet", "too-short", "empty", "too-long"],
)
def test_malformed_signing_key_fails_loudly(value: str, message: str) -> None:
    with pytest.raises(ValueError, match=message):
        parse_signing_key(value)


@pytest.mark.unit
def test_unpadded_signing_key_decodes_to_the_same_bytes() -> None:
    assert parse_signing_key(SPEC_KEY.rstrip("=")) == key_bytes()
    assert len(key_bytes()) == 24


# --- raw bytes versus re-serialised JSON ------------------------------------------------------


@pytest.mark.unit
def test_non_utf8_body_verifies_byte_for_byte() -> None:
    body = b"\xff\xfe\x00binary"
    verify(headers_for(body).items(), body, (key_bytes(),), ReplayWindow(), NOW)


@pytest.mark.unit
def test_one_changed_byte_breaks_the_signature() -> None:
    assert rejection_of(headers_for(BODY), BODY + b" ").reason is Reason.BAD_SIGNATURE


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    "body",
    [
        b'{"type": "invoice.paid", "data": {"amount": 100}}',
        b'{"type":"caf\\u00e9","data":{}}',
        b'{"type":"x","data":{"n":1e2}}',
    ],
    ids=["whitespace", "unicode-escape", "float-spelling"],
)
async def test_reserialising_parsed_json_breaks_a_valid_signature(body: bytes) -> None:
    headers = headers_for(body)
    raw_app, _ = make_app()
    naive_app = create_naive_app(ConsumerConfig(keys=(key_bytes(),)), Clock(NOW))
    async with client(raw_app) as raw, client(naive_app) as naive:
        assert (await raw.post("/webhook", content=body, headers=headers)).status_code == 202
        naive_response = await naive.post("/webhook", content=body, headers={**headers, **JSON})
        assert naive_response.status_code == 403


@pytest.mark.unit
@pytest.mark.asyncio
async def test_compact_body_in_parse_order_passes_the_naive_app_by_coincidence() -> None:
    naive_app = create_naive_app(ConsumerConfig(keys=(key_bytes(),)), Clock(NOW))
    async with client(naive_app) as naive:
        response = await naive.post("/webhook", content=BODY, headers={**headers_for(BODY), **JSON})
    assert response.status_code == 202


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unsigned_malformed_json_is_parsed_by_the_naive_app_but_not_the_raw_app() -> None:
    raw_app, store = make_app()
    naive_app = create_naive_app(ConsumerConfig(keys=(key_bytes(),)), Clock(NOW))
    async with client(raw_app) as raw, client(naive_app) as naive:
        bad = await naive.post("/webhook", content=b'{"type": 1', headers=JSON)
        ours = await raw.post("/webhook", content=b'{"type": 1', headers=JSON)
    assert bad.status_code == 422
    assert ours.status_code == 400
    assert ours.json() == {"error": "missing_header"}
    assert store.count() == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_signed_non_json_body_is_stored_raw_and_never_parsed_on_the_request_path() -> None:
    body = b"not json at all"
    app, store = make_app()
    async with client(app) as http:
        response = await http.post("/webhook", content=body, headers=headers_for(body))
    assert response.status_code == 202
    seen: list[bytes] = []
    store.process_pending(lambda row: seen.append(row.body), NOW)
    assert seen == [body]


# --- signature header handling ----------------------------------------------------------------


@pytest.mark.unit
def test_rotation_accepts_a_signature_from_either_key() -> None:
    old, new = key_bytes(), bytes(range(32))
    header = {
        "webhook-id": "msg_1",
        "webhook-timestamp": str(NOW),
        "webhook-signature": signature_header((old,), "msg_1", NOW, BODY),
    }
    verify(header.items(), BODY, (new, old), ReplayWindow(), NOW)
    with pytest.raises(Rejection) as info:
        verify(header.items(), BODY, (new,), ReplayWindow(), NOW)
    assert info.value.reason is Reason.BAD_SIGNATURE


@pytest.mark.unit
def test_dual_signed_header_with_one_junk_token_still_verifies() -> None:
    headers = headers_for(BODY)
    headers["webhook-signature"] = "v1,AAAA " + headers["webhook-signature"] + " v2a,ignored"
    verify(headers.items(), BODY, (key_bytes(),), ReplayWindow(), NOW)


@pytest.mark.unit
def test_header_with_only_unknown_schemes_is_refused() -> None:
    headers = headers_for(BODY)
    headers["webhook-signature"] = "v2a,whatever v9,whatever"
    assert rejection_of(headers, BODY).reason is Reason.BAD_SIGNATURE


@pytest.mark.unit
def test_truncated_valid_signature_is_refused() -> None:
    headers = headers_for(BODY)
    full = headers["webhook-signature"].removeprefix("v1,")
    headers["webhook-signature"] = "v1," + full[:20]
    assert rejection_of(headers, BODY).reason is Reason.BAD_SIGNATURE


@pytest.mark.unit
def test_non_ascii_suffix_on_a_valid_signature_is_refused_not_ignored() -> None:
    headers = headers_for(BODY)
    headers["webhook-signature"] += "\u00e9"
    assert rejection_of(headers, BODY).reason is Reason.BAD_SIGNATURE
    with pytest.raises(TypeError, match="non-ASCII"):
        hmac.compare_digest("\u00e9", "\u00e9")


@pytest.mark.unit
def test_alternate_base64_spellings_of_a_valid_mac_are_refused() -> None:
    alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    msg_id = next(
        candidate
        for candidate in (f"msg_{n}" for n in range(500))
        if set("+/") & set(compute_signature(key_bytes(), candidate, NOW, BODY))
    )
    real = compute_signature(key_bytes(), msg_id, NOW, BODY)
    # The last data symbol of a 32-byte MAC carries 4 bits plus 2 padding bits (RFC 4648 3.5).
    flipped = alphabet[alphabet.index(real[-2]) ^ 1]
    sibling = real[:-2] + flipped + "="
    urlsafe = real.replace("/", "_").replace("+", "-")
    assert base64.b64decode(sibling) == base64.b64decode(real)
    assert base64.urlsafe_b64decode(urlsafe) == base64.b64decode(real)
    for variant in (sibling, urlsafe):
        assert variant != real
        assert not wc.signature_matches((key_bytes(),), wc.Delivery(msg_id, NOW, (variant,)), BODY)
    assert wc.signature_matches((key_bytes(),), wc.Delivery(msg_id, NOW, (real,)), BODY)


@pytest.mark.unit
def test_every_candidate_and_key_is_compared_with_no_early_exit(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    calls: list[int] = []
    real_compare = hmac.compare_digest

    def spy(a: bytes, b: bytes) -> bool:
        calls.append(1)
        return real_compare(a, b)

    monkeypatch.setattr(hmac, "compare_digest", spy)
    first = compute_signature(key_bytes(), "msg_1", NOW, BODY)
    delivery = wc.Delivery("msg_1", NOW, (first, "junk-one", "junk-two"))
    assert wc.signature_matches((key_bytes(), bytes(range(32))), delivery, BODY)
    assert len(calls) == 6


@pytest.mark.unit
def test_dot_in_message_id_blocks_a_field_boundary_splice() -> None:
    old_ts, fresh_ts = NOW - 10_000, NOW
    spliced_body = f"{fresh_ts}.payload".encode()
    sig = compute_signature(key_bytes(), "msg", old_ts, spliced_body)
    assert sig == compute_signature(key_bytes(), f"msg.{old_ts}", fresh_ts, b"payload")
    headers = {
        "webhook-id": f"msg.{old_ts}",
        "webhook-timestamp": str(fresh_ts),
        "webhook-signature": f"v1,{sig}",
    }
    assert rejection_of(headers, b"payload").reason is Reason.BAD_MESSAGE_ID


# --- headers ----------------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.parametrize("missing", ["webhook-id", "webhook-timestamp", "webhook-signature"])
def test_each_missing_header_is_a_400(missing: str) -> None:
    headers = headers_for(BODY)
    del headers[missing]
    rejected = rejection_of(headers, BODY)
    assert (rejected.status, rejected.reason) == (400, Reason.MISSING_HEADER)


@pytest.mark.unit
def test_duplicate_webhook_id_lines_are_refused() -> None:
    pairs = [*headers_for(BODY).items(), ("Webhook-Id", "msg_other")]
    with pytest.raises(Rejection) as info:
        parse_headers(pairs)
    assert info.value.reason is Reason.DUPLICATE_HEADER


@pytest.mark.unit
@pytest.mark.parametrize(
    "raw",
    [
        "",
        " 1700000000",
        "1_700_000_000",
        "1700000000.0",
        "+1700000000",
        "1e9",
        "-5",
        "01700000000",
        "\u0661\u0667\u0660\u0660\u0660\u0660\u0660\u0660\u0660\u0660",
    ],
    ids=["empty", "space", "underscore", "float", "plus", "exp", "negative", "leading-0", "arabic"],
)
def test_timestamp_must_be_plain_ascii_integer_seconds(raw: str) -> None:
    headers = headers_for(BODY)
    headers["webhook-timestamp"] = raw
    assert rejection_of(headers, BODY).status == 400


@pytest.mark.unit
def test_python_int_would_have_accepted_the_spellings_the_parser_refuses() -> None:
    assert int("1_700_000_000") == NOW
    assert int(" 1700000000 ") == NOW
    assert int("\u0661\u0667") == 17


# --- replay window and retention ---------------------------------------------------------------


@pytest.mark.unit
def test_window_boundaries_are_inclusive_at_300_and_exclusive_at_301() -> None:
    window = ReplayWindow()
    window.check(NOW - 300, NOW)
    window.check(NOW + 300, NOW)
    with pytest.raises(Rejection) as stale:
        window.check(NOW - 301, NOW)
    with pytest.raises(Rejection) as future:
        window.check(NOW + 301, NOW)
    assert stale.value.reason is Reason.STALE_TIMESTAMP
    assert future.value.reason is Reason.FUTURE_TIMESTAMP
    assert window.span_seconds == 600


@pytest.mark.unit
def test_stale_capture_with_a_valid_signature_is_refused_before_any_hmac_matters() -> None:
    headers = headers_for(BODY, timestamp=NOW - 301)
    assert rejection_of(headers, BODY).reason is Reason.STALE_TIMESTAMP


@pytest.mark.unit
def test_zero_tolerance_is_rejected_not_treated_as_disabled() -> None:
    with pytest.raises(ValueError, match="past_seconds"):
        ReplayWindow(past_seconds=0)


@pytest.mark.unit
def test_config_refuses_retention_shorter_than_the_window_span() -> None:
    with pytest.raises(ValueError, match="shorter than the replay window span"):
        ConsumerConfig(keys=(key_bytes(),), retention_seconds=300)
    ConsumerConfig(keys=(key_bytes(),), retention_seconds=600)


def _replay_outcomes(retention: int) -> tuple[Outcome, Outcome]:
    """First delivery arrives 300s early (still in the window); replay arrives at T + 100."""
    timestamp = NOW
    store = Inbox(retention)
    first = store.accept(SOURCE, "msg_1", BODY, timestamp - 300)
    store.process_pending(lambda row: None, timestamp - 300)
    ReplayWindow().check(timestamp, timestamp + 100)
    return first, store.accept(SOURCE, "msg_1", BODY, timestamp + 100)


@pytest.mark.unit
def test_five_minute_retention_lets_a_replay_in_the_window_through() -> None:
    assert _replay_outcomes(300) == (Outcome.ACCEPTED, Outcome.ACCEPTED)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_retention_equal_to_the_window_span_covers_the_last_accepted_second() -> None:
    clock = Clock(NOW - 300)
    app, store = make_app(clock, retention_seconds=600)
    headers = headers_for(BODY, timestamp=NOW)
    async with client(app) as http:
        first = await http.post("/webhook", content=BODY, headers=headers)
        assert (first.status_code, first.json()) == (202, {"status": "accepted"})
        assert store.process_pending(lambda row: None, clock.now) == (1, 0)

        clock.now = NOW + 300
        last = await http.post("/webhook", content=BODY, headers=headers)
    assert (last.status_code, last.json()) == (202, {"status": "duplicate"})


# --- inbox: dedup, conflict, durability --------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_duplicate_delivery_is_acked_202_and_stored_once() -> None:
    app, store = make_app()
    async with client(app) as http:
        first = await http.post("/webhook", content=BODY, headers=headers_for(BODY))
        again = await http.post("/webhook", content=BODY, headers=headers_for(BODY, timestamp=NOW))
    assert (first.status_code, first.json()) == (202, {"status": "accepted"})
    assert (again.status_code, again.json()) == (202, {"status": "duplicate"})
    seen: list[InboxRow] = []
    assert store.process_pending(seen.append, NOW) == (1, 0)
    assert len(seen) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_retry_with_fresh_timestamp_and_signature_is_still_deduplicated() -> None:
    clock = Clock(NOW)
    app, store = make_app(clock)
    async with client(app) as http:
        await http.post("/webhook", content=BODY, headers=headers_for(BODY, timestamp=NOW))
        clock.now = NOW + 7200
        retry = await http.post(
            "/webhook", content=BODY, headers=headers_for(BODY, timestamp=NOW + 7200)
        )
    assert retry.json() == {"status": "duplicate"}
    assert store.count() == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_same_event_id_with_a_different_body_is_a_409_conflict() -> None:
    other = b'{"type":"invoice.paid","data":{"id":"in_2"}}'
    app, store = make_app()
    async with client(app) as http:
        await http.post("/webhook", content=BODY, headers=headers_for(BODY))
        response = await http.post("/webhook", content=other, headers=headers_for(other))
    assert response.status_code == 409
    assert response.json() == {"error": "event_id_reused"}
    assert store.count() == 1


@pytest.mark.unit
def test_dedup_key_is_scoped_by_source() -> None:
    store = Inbox(600)
    assert store.accept("a", "msg_1", BODY, NOW) is Outcome.ACCEPTED
    assert store.accept("b", "msg_1", BODY, NOW) is Outcome.ACCEPTED
    assert store.accept("a", "msg_1", BODY, NOW) is Outcome.DUPLICATE


@pytest.mark.unit
@pytest.mark.asyncio
async def test_ack_precedes_processing_and_a_failed_handler_leaves_the_event_pending() -> None:
    app, store = make_app()
    async with client(app) as http:
        response = await http.post("/webhook", content=BODY, headers=headers_for(BODY))
    assert response.status_code == 202
    assert store.state_of(SOURCE, "msg_1") == ("pending", 0)

    def boom(row: InboxRow) -> None:
        raise RuntimeError("downstream down")

    assert store.process_pending(boom, NOW) == (0, 1)
    assert store.state_of(SOURCE, "msg_1") == ("pending", 1)
    assert store.process_pending(lambda row: None, NOW) == (1, 0)
    assert store.state_of(SOURCE, "msg_1") == ("done", 2)


@pytest.mark.unit
def test_pending_rows_are_never_pruned_but_done_rows_expire_after_retention() -> None:
    store = Inbox(600)
    store.accept(SOURCE, "msg_1", BODY, NOW)
    assert store.accept(SOURCE, "msg_1", BODY, NOW + 10_000) is Outcome.DUPLICATE
    store.process_pending(lambda row: None, NOW + 10_000)
    assert store.accept(SOURCE, "msg_1", BODY, NOW + 10_600) is Outcome.DUPLICATE
    assert store.accept(SOURCE, "msg_1", BODY, NOW + 10_601) is Outcome.ACCEPTED


@pytest.mark.unit
@pytest.mark.asyncio
async def test_inbox_failure_is_a_503_with_retry_after_never_a_202() -> None:
    class BrokenInbox(Inbox):
        def accept(self, source: str, event_id: str, body: bytes, now: int) -> Outcome:
            raise sqlite3.OperationalError("disk I/O error")

    config = ConsumerConfig(keys=(key_bytes(),))
    app = create_app(config, BrokenInbox(config.retention_seconds), Clock(NOW))
    async with client(app) as http:
        response = await http.post("/webhook", content=BODY, headers=headers_for(BODY))
    assert response.status_code == 503
    assert response.headers["retry-after"] == "30"


# --- HTTP edge ---------------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_bad_signature_is_403_and_nothing_is_stored() -> None:
    app, store = make_app()
    headers = headers_for(BODY)
    headers["webhook-signature"] = "v1," + "A" * 43 + "="
    async with client(app) as http:
        response = await http.post("/webhook", content=BODY, headers=headers)
    assert (response.status_code, response.json()) == (403, {"error": "bad_signature"})
    assert store.count() == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mixed_case_header_names_verify() -> None:
    app, _ = make_app()
    headers = {name.title(): value for name, value in headers_for(BODY).items()}
    # httpx.ASGITransport lowercases names before the app sees them, so the HTTP path alone
    # cannot prove the parser's own lowercasing; feed the title-cased pairs to it directly.
    assert parse_headers(headers.items()).msg_id == "msg_1"
    async with client(app) as http:
        response = await http.post("/webhook", content=BODY, headers=headers)
    assert response.status_code == 202


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("declared", "expected_status"),
    [("1001", 413), ("9" * 5000, 413), ("0" * 5000 + "1000", 202)],
    ids=["above-cap", "many-significant-digits", "zero-padded-at-cap"],
)
async def test_declared_length_is_checked_before_reading(
    declared: str, expected_status: int
) -> None:
    app, store = make_app(max_body_bytes=1000)
    body = b"x" * 1000
    headers = {**headers_for(body), "content-length": declared}
    consumed = False

    async def chunks() -> AsyncIterator[bytes]:
        nonlocal consumed
        consumed = True
        yield body

    async with client(app) as http:
        response = await http.post("/webhook", content=chunks(), headers=headers)
    assert response.status_code == expected_status
    assert consumed == (expected_status == 202)
    assert store.count() == int(consumed)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_chunked_oversize_body_is_cut_off_without_reading_the_rest() -> None:
    app, store = make_app(max_body_bytes=1000)
    consumed: list[int] = []

    async def chunks() -> AsyncIterator[bytes]:
        for _ in range(10):
            consumed.append(1)
            yield b"x" * 400

    async with client(app) as http:
        response = await http.post("/webhook", content=chunks(), headers=headers_for(b""))
    assert response.status_code == 413
    assert 3 <= len(consumed) < 10
    assert store.count() == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_endpoint_verification_challenge_is_answered_without_a_signature() -> None:
    app, store = make_app()
    challenge = "0njH7N3kV5eXPB+/eh+eoA2Ahvz2JgNp0iC/BLOl6yM="
    async with client(app) as http:
        response = await http.post(
            "/webhook", content=b"ignored", headers={"webhook-challenge": challenge}
        )
    assert response.status_code == 204
    assert (
        response.headers["webhook-challenge-response"]
        == "v1,2WoO4Z1kjgoudcvk4PX/8LDD6FNJDEUHMtYqZpNx/FA="
    )
    assert store.count() == 0


@pytest.mark.unit
def test_github_style_signature_carries_no_freshness_so_a_replay_verifies_forever() -> None:
    body = b'{"action":"opened"}'
    header = github_signature_header(key_bytes(), body)
    assert verify_github_signature(key_bytes(), body, header)
    assert verify_github_signature(key_bytes(), body, header)
    assert not verify_github_signature(key_bytes(), body, header + "\u00e9")
