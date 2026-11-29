"""Lab for the HTTP/2 Rapid Reset case study (CVE-2023-44487)."""

from __future__ import annotations

import h2.config
import h2.connection
import h2.errors
import h2.events
import h2.exceptions
import pytest
from priority.priority import TooManyStreamsError

from api_labs.f24_api_failure_case_studies.http2_rapid_reset import (
    PREFACE,
    AttackClient,
    ConnectionGuard,
    GuardPolicy,
    HypercornH2Harness,
    WorkProbe,
    bounded_handlers,
    build_rapid_reset_burst,
    settle,
)

# The ratio rule never fires because cancelled/requests cannot exceed 1.0.
RATE_RULE_ONLY = GuardPolicy(max_resets_per_window=200, max_reset_ratio=1.0)
# The rate rule never fires with a limit this high.
RATIO_RULE_ONLY = GuardPolicy(max_resets_per_window=10**9)


def new_server() -> h2.connection.H2Connection:
    server = h2.connection.H2Connection(config=h2.config.H2Configuration(client_side=False))
    server.initiate_connection()
    return server


def goaway_from(server_bytes: bytes) -> h2.events.ConnectionTerminated:
    events = AttackClient().receive(server_bytes)
    terminated = [e for e in events if isinstance(e, h2.events.ConnectionTerminated)]
    assert len(terminated) == 1
    return terminated[0]


@pytest.mark.unit
def test_rapid_reset_never_exceeds_the_advertised_stream_limit() -> None:
    server = new_server()
    events = server.receive_data(build_rapid_reset_burst(900))
    requests = [e for e in events if isinstance(e, h2.events.RequestReceived)]
    resets = [e for e in events if isinstance(e, h2.events.StreamReset)]
    assert server.local_settings.max_concurrent_streams == 100
    assert len(requests) == 900
    assert len(resets) == 900
    assert server.open_inbound_streams == 0
    assert not [e for e in events if isinstance(e, h2.events.ConnectionTerminated)]


@pytest.mark.unit
def test_exceeding_the_limit_without_reset_is_refused() -> None:
    client = AttackClient()
    client.open_streams(101)
    server = new_server()
    with pytest.raises(h2.exceptions.TooManyStreamsError):
        server.receive_data(client.data_to_send())
    goaway = goaway_from(server.data_to_send())
    assert goaway.error_code == h2.errors.ErrorCodes.PROTOCOL_ERROR
    assert goaway.last_stream_id == 199


@pytest.mark.unit
def test_steady_state_request_reset_pair_is_26_bytes() -> None:
    assert len(build_rapid_reset_burst(501)) - len(build_rapid_reset_burst(500)) == 26


@pytest.mark.unit
@pytest.mark.asyncio
async def test_naive_app_runs_every_reset_request_beyond_the_limit() -> None:
    probe = WorkProbe()
    async with HypercornH2Harness(probe.naive_app) as harness:
        await harness.feed(build_rapid_reset_burst(900))
        assert harness.protocol is not None
        assert len(harness.protocol.stream_buffers) == 900
        await settle()
        assert harness.protocol.connection.local_settings.max_concurrent_streams == 100
        assert harness.protocol.connection.open_inbound_streams == 0
        assert probe.started == 900
        assert probe.running == 900
        assert probe.cancelled == 0
        assert len(harness.protocol.streams) == 0
        assert len(harness.protocol.stream_buffers) <= 1
        probe.gate.set()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_disconnect_aware_app_cancels_work_but_the_start_cost_is_paid() -> None:
    probe = WorkProbe()
    async with HypercornH2Harness(probe.disconnect_aware_app) as harness:
        await harness.feed(build_rapid_reset_burst(900))
        await settle()
        assert probe.started == 900
        assert probe.running == 0
        assert probe.cancelled == 900
        assert probe.finished == 0
        probe.gate.set()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_bounded_handlers_cap_executing_work_at_the_stream_limit() -> None:
    probe = WorkProbe()
    app = bounded_handlers(probe.naive_app, limit=100)
    async with HypercornH2Harness(app) as harness:
        await harness.feed(build_rapid_reset_burst(900))
        await settle()
        assert probe.running == 100
        assert probe.peak_running == 100
        assert probe.started == 100
        probe.gate.set()
        await settle()
        assert probe.started == 900
        assert probe.peak_running == 100


@pytest.mark.unit
@pytest.mark.asyncio
async def test_hypercorn_0_18_0_survives_999_reset_streams_in_one_read() -> None:
    probe = WorkProbe()
    async with HypercornH2Harness(probe.naive_app) as harness:
        await harness.feed(build_rapid_reset_burst(999))
        await settle()
        assert probe.started == 999
        probe.gate.set()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_hypercorn_0_18_0_aborts_at_1000_resets_in_one_read() -> None:
    probe = WorkProbe()
    harness = HypercornH2Harness(probe.naive_app)
    with pytest.RaisesGroup(TooManyStreamsError):
        async with harness:
            await harness.feed(build_rapid_reset_burst(1000))
    assert harness.protocol is not None
    assert len(harness.protocol.stream_buffers) == 1000
    assert probe.finished == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_rate_rule_stops_the_flood_after_the_limit_and_sends_enhance_your_calm() -> None:
    probe = WorkProbe()
    guard = ConnectionGuard(RATE_RULE_ONLY, clock=lambda: 0.0)
    async with HypercornH2Harness(probe.naive_app, guard=guard) as harness:
        await harness.feed(build_rapid_reset_burst(900))
        await settle()
        assert guard.tripped_reason == "reset_rate"
        assert harness.closed_by_guard
        assert probe.started == 201
        assert probe.running == 201
        goaway = goaway_from(harness.server_bytes())
        assert goaway.error_code == h2.errors.ErrorCodes.ENHANCE_YOUR_CALM
        assert goaway.last_stream_id == 401
        assert guard.feed(b"\x00" * 64) == b""
        probe.gate.set()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_ratio_rule_stops_the_flood_at_the_first_hundred_requests() -> None:
    probe = WorkProbe()
    guard = ConnectionGuard(RATIO_RULE_ONLY, clock=lambda: 0.0)
    async with HypercornH2Harness(probe.naive_app, guard=guard) as harness:
        await harness.feed(build_rapid_reset_burst(900))
        await settle()
        assert guard.tripped_reason == "reset_ratio"
        assert probe.started == 100
        probe.gate.set()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_guard_plus_cancellation_leaves_no_running_work() -> None:
    probe = WorkProbe()
    guard = ConnectionGuard(GuardPolicy(), clock=lambda: 0.0)
    async with HypercornH2Harness(probe.disconnect_aware_app, guard=guard) as harness:
        await harness.feed(build_rapid_reset_burst(900))
        await settle()
        assert guard.tripped
        assert probe.started == 100
        assert probe.running == 0
        assert probe.cancelled == 100
        probe.gate.set()


@pytest.mark.unit
def test_batch_then_cancel_variant_evades_the_rate_rule_but_not_the_ratio_rule() -> None:
    def run(policy: GuardPolicy, pause: float) -> ConnectionGuard:
        now = [0.0]
        guard = ConnectionGuard(policy, clock=lambda: now[0])
        client = AttackClient()
        guard.feed(client.data_to_send())
        for _ in range(5):
            ids = client.open_streams(100)
            guard.feed(client.data_to_send())
            now[0] += pause
            client.reset_streams(ids)
            guard.feed(client.data_to_send())
        return guard

    assert run(RATE_RULE_ONLY, pause=0.0).tripped_reason == "reset_rate"
    slow = run(RATE_RULE_ONLY, pause=31.0)
    assert slow.tripped_reason is None
    assert slow.resets == 500
    assert run(RATIO_RULE_ONLY, pause=31.0).tripped_reason == "reset_ratio"


@pytest.mark.unit
def test_legitimate_cancellation_passes_the_default_policy_untouched() -> None:
    client = AttackClient()
    ids = client.open_streams(300)
    client.reset_streams(ids[:20])
    data = client.data_to_send()
    guard = ConnectionGuard(GuardPolicy(), clock=lambda: 0.0)
    assert guard.feed(data) == data
    assert guard.tripped_reason is None
    assert (guard.requests, guard.resets) == (300, 20)


@pytest.mark.unit
def test_guard_result_does_not_depend_on_chunk_boundaries() -> None:
    burst = build_rapid_reset_burst(300)
    whole = ConnectionGuard(RATE_RULE_ONLY, clock=lambda: 0.0)
    expected = whole.feed(burst)
    sliced = ConnectionGuard(RATE_RULE_ONLY, clock=lambda: 0.0)
    forwarded = b"".join(sliced.feed(burst[i : i + 7]) for i in range(0, len(burst), 7))
    assert whole.tripped_reason == "reset_rate"
    assert sliced.tripped_reason == "reset_rate"
    assert forwarded == expected


@pytest.mark.unit
def test_guard_rejects_a_frame_larger_than_the_default_maximum() -> None:
    guard = ConnectionGuard(GuardPolicy(), clock=lambda: 0.0)
    oversized_header = (2**14 + 1).to_bytes(3, "big") + b"\x00\x00" + (1).to_bytes(4, "big")
    assert guard.feed(PREFACE + oversized_header) == PREFACE
    assert guard.tripped_reason == "oversized_frame"
