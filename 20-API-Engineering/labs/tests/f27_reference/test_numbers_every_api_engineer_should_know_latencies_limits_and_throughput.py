"""Lab for the note on the numbers every API engineer should know."""

from __future__ import annotations

import base64
import gzip
import json
import math
import os
import ssl
import threading
import time
from typing import TYPE_CHECKING, Any

import anyio
import anyio.to_thread
import h11
import hpack
import httpx
import msgspec
import orjson
import pytest
from starlette.applications import Starlette
from starlette.responses import PlainTextResponse
from starlette.routing import Route

from api_labs.f27_reference import api_numbers as n

if TYPE_CHECKING:
    from collections.abc import Iterator

    from starlette.requests import Request

# Wall-clock or CPU-parallelism assertions: the gate runs this module after the parallel phase.
pytestmark = pytest.mark.serial

# --- Physics and round trips -------------------------------------------------------------------


@pytest.mark.unit
def test_great_circle_matches_exact_arcs() -> None:
    quarter = n.great_circle_km(0, 0, 0, 90)
    assert quarter == pytest.approx(math.pi * n.EARTH_RADIUS_KM / 2, rel=1e-9)
    assert n.great_circle_km(0, 0, 0, 180) == pytest.approx(math.pi * n.EARTH_RADIUS_KM, rel=1e-9)
    assert n.great_circle_km(10, 20, 10, 20) == 0.0


@pytest.mark.unit
def test_min_rtt_is_set_by_glass_not_vacuum() -> None:
    assert n.min_rtt_ms(1000) == pytest.approx(10.0069, abs=1e-3)
    assert n.min_rtt_ms(1000, index=1.0) == pytest.approx(6.6713, abs=1e-3)
    assert n.min_rtt_ms(2000) == pytest.approx(2 * n.min_rtt_ms(1000))
    assert n.min_rtt_ms(1000) > n.min_rtt_ms(1000, index=1.0)


@pytest.mark.unit
@pytest.mark.parametrize(
    ("transport", "kwargs", "expected"),
    [
        ("tcp", {}, 2),
        ("tcp", {"tcp_fast_open": True}, 1),
        ("tcp+tls1.2", {}, 4),
        ("tcp+tls1.2", {"resumed": True}, 3),
        ("tcp+tls1.3", {}, 3),
        ("tcp+tls1.3", {"resumed": True}, 3),
        ("tcp+tls1.3", {"resumed": True, "early_data": True}, 2),
        ("tcp+tls1.3", {"tcp_fast_open": True}, 2),
        ("tcp+tls1.3", {"tcp_fast_open": True, "resumed": True, "early_data": True}, 1),
        ("quic", {}, 2),
        ("quic", {"resumed": True, "early_data": True}, 1),
    ],
)
def test_round_trips_to_first_byte(transport: Any, kwargs: dict[str, bool], expected: int) -> None:
    assert n.round_trips_to_first_byte(transport, **kwargs) == expected


@pytest.mark.unit
def test_round_trips_rejects_impossible_combinations() -> None:
    with pytest.raises(ValueError, match="resumed"):
        n.round_trips_to_first_byte("quic", early_data=True)
    with pytest.raises(ValueError, match="no early data"):
        n.round_trips_to_first_byte("tcp+tls1.2", resumed=True, early_data=True)
    with pytest.raises(ValueError, match="TCP"):
        n.round_trips_to_first_byte("quic", tcp_fast_open=True)


@pytest.mark.unit
def test_initial_windows_follow_rfc_equations() -> None:
    assert n.initial_window_tcp(1460) == 14_600
    assert n.initial_window_tcp(536) == 5_360
    assert n.initial_window_tcp(9000) == 18_000
    assert n.initial_window_quic(1200) == 12_000
    assert n.initial_window_quic(1472) == 14_720
    assert n.initial_window_quic(9000) == 18_000


@pytest.mark.unit
def test_slow_start_rounds_step_at_window_boundaries() -> None:
    iw = n.initial_window_tcp()
    assert n.slow_start_rounds(0, iw) == 0
    assert n.slow_start_rounds(iw, iw) == 1
    assert n.slow_start_rounds(iw + 1, iw) == 2
    assert n.slow_start_rounds(3 * iw, iw) == 2
    assert n.slow_start_rounds(3 * iw + 1, iw) == 3
    assert n.slow_start_rounds(100 * 1024, iw) == 4
    assert n.slow_start_rounds(14_720, n.initial_window_quic(1472)) == 1
    assert n.slow_start_rounds(14_720, iw) == 2
    with pytest.raises(ValueError, match="window"):
        n.slow_start_rounds(1, 0)


@pytest.mark.unit
def test_field_section_and_http1_head_accounting() -> None:
    assert n.field_section_size([("a", "b")]) == 34
    assert n.field_section_size([("a", "b"), ("host", "example.com")]) == 34 + 4 + 11 + 32
    assert n.http1_head_size("GET / HTTP/1.1", [("Host", "x")]) == 14 + 2 + (4 + 2 + 1 + 2) + 2
    one = n.http1_head_size("GET / HTTP/1.1", [])
    two = n.http1_head_size("GET / HTTP/1.1", [("A", "b")])
    assert two - one == len("A: b\r\n")


@pytest.mark.unit
def test_base64_expansion_is_four_thirds_rounded_up() -> None:
    for size in range(0, 64):
        assert len(base64.b64encode(b"\x00" * size)) == n.base64_size(size)
    assert n.base64_size(3) == 4
    assert n.base64_size(4) == 8
    assert n.base64_size(3 * 1024 * 1024) / (3 * 1024 * 1024) == pytest.approx(4 / 3)


@pytest.mark.unit
def test_ijson_range_marks_the_first_unsafe_integer() -> None:
    assert not n.exceeds_ijson_range(2**53 - 1)
    assert n.exceeds_ijson_range(2**53)
    assert n.exceeds_ijson_range(-(2**53))
    assert float(2**53) == float(2**53 + 1)
    assert float(2**53 - 1) != float(2**53 - 2)
    # Python keeps the exact integer; a peer that parses into a double would not
    assert json.loads(json.dumps(2**53 + 1)) == 2**53 + 1


# --- Throughput ceilings -----------------------------------------------------------------------


@pytest.mark.unit
def test_saturation_and_littles_law() -> None:
    assert n.max_rps(4, 0.020) == pytest.approx(200.0)
    assert n.littles_law_concurrency(200.0, 0.050) == pytest.approx(10.0)
    assert n.max_rps(40, 0.100) == pytest.approx(400.0)
    assert n.workers_for(1000, 0.020, 0.7) == 29
    assert n.workers_for(1000, 0.020, 1.0) == 20


@pytest.mark.unit
def test_mm1_latency_knee() -> None:
    assert n.mm1_response_time(0.01, 0.0) == pytest.approx(0.01)
    assert n.mm1_response_time(0.01, 0.5) == pytest.approx(0.02)
    assert n.mm1_response_time(0.01, 0.9) == pytest.approx(0.10)
    assert n.mm1_response_time(0.01, 0.99) == pytest.approx(1.0)
    with pytest.raises(ValueError, match="utilization"):
        n.mm1_response_time(0.01, 1.0)


@pytest.mark.unit
def test_erlang_c_known_values_and_pooling_effect() -> None:
    assert n.erlang_c(1, 0.8) == pytest.approx(0.8)
    assert n.erlang_c(2, 1.0) == pytest.approx(1 / 3)
    assert n.erlang_c(2, 2.0) == 1.0
    service = 0.01
    single = n.mmc_response_time(1, service, 80.0)
    assert single == pytest.approx(n.mm1_response_time(service, 0.8))
    pooled = n.mmc_response_time(8, service, 640.0)  # same 80 percent utilization per server
    assert pooled < single / 2
    assert n.mmc_response_time(8, service, 800.0) == math.inf


# --- Limits registry ---------------------------------------------------------------------------


@pytest.mark.unit
def test_documented_limits_equal_installed_library_defaults() -> None:
    observed = n.observed_limits()
    assert set(observed) == set(n.DOCUMENTED_LIMITS)
    mismatches = {k: (observed[k], v) for k, v in n.DOCUMENTED_LIMITS.items() if observed[k] != v}
    assert mismatches == {}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_default_thread_limiter_is_forty_and_caps_sync_concurrency() -> None:
    assert await n.default_thread_limiter_tokens() == 40
    lock = threading.Lock()
    release, forty = threading.Event(), threading.Event()
    running = peak = 0

    def blocking() -> None:
        nonlocal running, peak
        with lock:
            running += 1
            peak = max(peak, running)
            if running == 40:
                forty.set()
        release.wait(timeout=30)
        with lock:
            running -= 1

    async with anyio.create_task_group() as tg:
        for _ in range(50):
            tg.start_soon(anyio.to_thread.run_sync, blocking)
        # Every call blocks until released, so the limiter, not timing, decides how many overlap.
        own = anyio.CapacityLimiter(1)  # waiting must not take one of the default limiter's tokens
        assert await anyio.to_thread.run_sync(forty.wait, 30, limiter=own)
        await anyio.sleep(0.2)  # room for a 41st thread to start if the limiter allowed one
        release.set()
    assert peak == 40


def _prefix(total: int) -> bytes:
    head = b"GET / HTTP/1.1\r\nHost: x\r\nX-Pad: "
    return head + b"a" * (total - len(head))


@pytest.mark.unit
def test_h11_caps_only_incomplete_events_at_16_kib() -> None:
    limit = n.DOCUMENTED_LIMITS["h11.max_incomplete_event_size"]
    at_limit = h11.Connection(h11.SERVER)
    at_limit.receive_data(_prefix(limit))
    assert at_limit.next_event() is h11.NEED_DATA
    over = h11.Connection(h11.SERVER)
    over.receive_data(_prefix(limit + 1))
    with pytest.raises(h11.RemoteProtocolError, match="Receive buffer too long") as info:
        over.next_event()
    assert info.value.error_status_hint == 431
    # the same bytes are accepted when the terminating blank line arrives in the same chunk
    whole = h11.Connection(h11.SERVER)
    whole.receive_data(_prefix(limit + 1000) + b"\r\n\r\n")
    assert isinstance(whole.next_event(), h11.Request)


@pytest.mark.unit
def test_hpack_amplifies_repeated_fields_until_the_list_limit_trips() -> None:
    limit = n.DOCUMENTED_LIMITS["hpack.decoder_max_header_list_size"]
    field = ("x", "v" * 4000)
    per_field = n.field_section_size([field])
    assert per_field * 16 <= limit < per_field * 17
    ok = hpack.Encoder().encode([field] * 16)
    assert len(list(hpack.Decoder().decode(ok))) == 16
    bomb = hpack.Encoder().encode([field] * 17)
    with pytest.raises(hpack.exceptions.OversizedHeaderListError):
        hpack.Decoder().decode(bomb)
    assert len(bomb) < 4100  # the wire block is about 1/17 of the 68561 bytes the peer must hold
    assert per_field * 17 / len(bomb) > 15


async def _form_status(files: Any) -> int:
    async def endpoint(request: Request) -> PlainTextResponse:
        form = await request.form()
        return PlainTextResponse(str(len(form)))

    app = Starlette(routes=[Route("/", endpoint, methods=["POST"])])
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        return (await client.post("/", files=files)).status_code


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_form_part_cap_is_one_mebibyte() -> None:
    cap = n.DOCUMENTED_LIMITS["starlette.max_part_size"]
    assert await _form_status({"f": (None, "a" * cap)}) == 200
    assert await _form_status({"f": (None, "a" * (cap + 1))}) == 400


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_form_field_count_cap_is_one_thousand() -> None:
    cap = n.DOCUMENTED_LIMITS["starlette.max_fields"]
    assert await _form_status([(f"f{i}", (None, "x")) for i in range(cap)]) == 200
    assert await _form_status([(f"f{i}", (None, "x")) for i in range(cap + 1)]) == 400


def _array_depth(value: object) -> int:
    depth = 0
    node: Any = value
    while isinstance(node, list) and node:
        node = node[0]  # pyright: ignore[reportUnknownVariableType]
        depth += 1
    return depth


@pytest.mark.unit
def test_deeply_nested_json_never_returns_a_wrong_answer() -> None:
    levels = 100_000
    deep = "[" * levels + "]" * levels
    # json raises RecursionError on 3.12, 3.13, and 3.14.6; 3.14.10 parsed this input.
    try:
        parsed = json.loads(deep)
    except RecursionError:
        pass
    else:
        assert _array_depth(parsed) == levels - 1
    with pytest.raises(RecursionError):
        msgspec.json.decode(deep)
    with pytest.raises(orjson.JSONDecodeError, match="depth limit"):
        orjson.loads(deep)
    ok = "[" * 1000 + "]" * 1000
    assert json.loads(ok) == orjson.loads(ok) == msgspec.json.decode(ok)
    assert _array_depth(orjson.loads(ok)) == 999


@pytest.mark.unit
def test_python_int_digit_limit_applies_to_json_numbers() -> None:
    limit = n.DOCUMENTED_LIMITS["python.int_max_str_digits"]
    assert json.loads("1" * limit) > 0
    with pytest.raises(ValueError, match="4300 digits"):
        json.loads("1" * (limit + 1))


# --- Serialization -----------------------------------------------------------------------------


@pytest.mark.unit
def test_encoder_sizes_differ_by_exactly_the_separator_bytes() -> None:
    sizes = n.encoder_sizes(100)
    text = json.dumps(n.sample_records(100))
    assert sizes["json_default"] - sizes["json_compact"] == text.count(", ") + text.count(": ")
    assert sizes["json_compact"] == sizes["orjson"] == sizes["msgspec_json"]
    assert sizes["msgspec_msgpack"] < sizes["json_compact"] < sizes["json_default"]
    assert n.encoder_sizes(200)["orjson"] > 1.9 * sizes["orjson"]


@pytest.mark.unit
def test_gzip_helps_repetitive_json_and_cannot_help_random_bytes() -> None:
    body = orjson.dumps(n.sample_records(500))
    assert len(gzip.compress(body, 6, mtime=0)) < 0.15 * len(body)
    noise = os.urandom(len(body))
    assert len(gzip.compress(noise, 6, mtime=0)) > len(noise)


# --- TLS in memory -----------------------------------------------------------------------------


@pytest.fixture(scope="module")
def tls() -> Iterator[n.TlsHarness]:
    harness = n.TlsHarness()
    yield harness
    harness.close()


@pytest.mark.unit
def test_tls_resumption_skips_the_certificate_flight(tls: n.TlsHarness) -> None:
    cases = ((ssl.TLSVersion.TLSv1_3, "TLSv1.3"), (ssl.TLSVersion.TLSv1_2, "TLSv1.2"))
    for version, label in cases:
        full = tls.handshake(version)
        assert (full.version, full.reused) == (label, False)
        assert full.session is not None
        resumed = tls.handshake(version, full.session)
        assert (resumed.version, resumed.reused) == (label, True)
        assert resumed.server_bytes < full.server_bytes
    assert tls.cert_der_bytes > 200


@pytest.mark.unit
def test_server_flight_must_fit_three_times_the_client_initial(tls: n.TlsHarness) -> None:
    full = tls.handshake(ssl.TLSVersion.TLSv1_3)
    assert n.fits_anti_amplification(3600)
    assert not n.fits_anti_amplification(3601)
    assert n.fits_anti_amplification(full.server_bytes)
    assert not n.fits_anti_amplification(full.server_bytes + 3000)  # a realistic chain adds KiBs


# --- Measured costs ----------------------------------------------------------------------------


@pytest.mark.unit
def test_measure_ns_tracks_real_duration() -> None:
    sleeping = n.measure_ns(lambda: time.sleep(0.001), repeat=2, min_seconds=0.01)
    idle = n.measure_ns(lambda: None, repeat=3, min_seconds=0.005)
    assert sleeping >= 1_000_000
    assert idle < 100_000


@pytest.fixture(scope="module")
def suite() -> dict[str, float]:
    return n.run_suite(include_loopback=False)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_every_benchmarked_app_answers_200() -> None:
    fastapi_app = n.build_fastapi_app()
    for app, path in (
        (n.raw_asgi_app, "/"),
        (n.build_starlette_app(), "/"),
        (fastapi_app, "/"),
        (fastapi_app, "/model"),
    ):
        assert await n.asgi_status(app, path) == 200
    assert await n.asgi_status(fastapi_app, "/missing") == 404


@pytest.mark.unit
def test_suite_orders_serialization_and_validation_costs(suite: dict[str, float]) -> None:
    assert suite["encode.orjson_dumps_100"] < suite["encode.json_dumps_100"]
    assert suite["decode.orjson_loads_100"] < suite["decode.json_loads_100"]
    assert suite["decode.pydantic_validate_json_100"] > suite["decode.orjson_loads_100"]
    assert suite["encode.msgspec_msgpack_100"] < suite["encode.json_dumps_100"]


@pytest.mark.unit
def test_suite_orders_hashing_and_signing_costs(suite: dict[str, float]) -> None:
    assert suite["hash.argon2id_default"] / suite["hash.sha256_1KiB"] >= 1000
    assert suite["hash.sha256_1KiB"] < suite["sign.ed25519"] < suite["sign.rsa2048_pkcs1v15"]
    assert suite["sign.ecdsa_p256"] < suite["sign.rsa2048_pkcs1v15"]
    assert suite["kex.x25519_exchange"] < suite["sign.rsa2048_pkcs1v15"]


@pytest.mark.unit
def test_suite_orders_tls_handshake_costs(suite: dict[str, float]) -> None:
    # Resumed vs full CPU cost is not asserted: the gap is tens of microseconds inside noise.
    for key in (
        "tls.handshake_tls13_full",
        "tls.handshake_tls12_full",
        "tls.handshake_tls13_resumed",
    ):
        assert suite[key] > 5 * suite["sign.ecdsa_p256"]
        assert suite[key] > suite["kex.x25519_exchange"]


@pytest.mark.unit
def test_suite_orders_dispatch_costs(suite: dict[str, float]) -> None:
    assert suite["asgi.raw"] < suite["asgi.starlette_route"] < suite["asgi.fastapi_dict_route"]
    assert suite["asgi.fastapi_response_model"] > suite["asgi.starlette_route"]
    assert suite["asgi.httpx_client_starlette"] > suite["asgi.starlette_route"]
    assert suite["db.sqlite_memory_select_pk"] < suite["asgi.httpx_client_starlette"]


@pytest.mark.socket
def test_loopback_rtt_is_microseconds_not_nanoseconds_or_milliseconds() -> None:
    rtt_us = n.measure_loopback_rtt_us(500)
    assert 1.0 < rtt_us < 5000.0


@pytest.mark.unit
def test_format_suite_lists_every_key() -> None:
    table = n.format_suite({"a.x": 1234.0, "b.longer_key": 5.0})
    assert table.splitlines()[0].startswith("a.x ")
    assert "1,234 ns" in table
    assert "b.longer_key" in table
