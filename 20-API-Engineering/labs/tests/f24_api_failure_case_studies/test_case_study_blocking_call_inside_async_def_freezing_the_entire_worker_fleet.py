"""Lab for the case study: a blocking call inside ``async def`` freezing a worker fleet."""

from __future__ import annotations

import asyncio
import json
import subprocess
import sys
import threading
import time
from dataclasses import replace
from pathlib import Path

import pytest

from api_labs.f24_api_failure_case_studies.blocking_call_outage import (
    US,
    Gate,
    HealthState,
    HealthThresholds,
    Heartbeat,
    Mode,
    ProbeConfig,
    Scenario,
    build_app,
    capacity_rps,
    classify,
    describe,
    loopback_upstream,
    race,
    simulate_fleet,
    utilization,
)

BASE = Scenario()  # 8 workers, 48 rps, upstream 20 ms normally and 200 ms from t=60 s


# ---- the model: capacity, probe latency, kubelet arithmetic ------------------------------


@pytest.mark.unit
def test_one_blocked_loop_serves_one_request_at_a_time() -> None:
    assert capacity_rps(200_000) == 5.0
    assert capacity_rps(20_000) == 50.0
    assert utilization(48 / 8, 200_000) == pytest.approx(1.2)
    assert BASE.workers * capacity_rps(BASE.degraded_block_us) == 40.0  # the fleet cliff


@pytest.mark.unit
def test_probe_latency_equals_the_backlog_ahead_of_it() -> None:
    # One 200 ms handler starts at t=0; a probe arrives at t=50 ms and waits for the rest.
    scenario = Scenario(
        workers=1,
        arrivals_us=(0,),
        duration_us=1 * US,
        normal_block_us=200_000,
        degraded_from_us=10**12,
        probe_phase_us=50_000,
    )
    assert simulate_fleet(scenario).max_probe_latency_us == 150_000
    assert simulate_fleet(replace(scenario, mode=Mode.ASYNC)).max_probe_latency_us == 0


@pytest.mark.unit
@pytest.mark.parametrize("threshold", [1, 3])
def test_kubelet_kills_after_failure_threshold_consecutive_probe_timeouts(threshold: int) -> None:
    # 10 rps of 200 ms work is utilization 2.0; the probe at 0.5 s still passes (backlog
    # 0.5 s < 1 s), the probes at 10.5 s, 20.5 s, ... fail; the kill lands one timeout after
    # the failure_threshold-th failing probe.
    probe = ProbeConfig(period_us=10 * US, timeout_us=1 * US, failure_threshold=threshold)
    scenario = Scenario(
        workers=1,
        arrivals_us=tuple(range(0, 60 * US, 100_000)),
        duration_us=60 * US,
        normal_block_us=200_000,
        degraded_from_us=10**12,
        probe=probe,
        probe_phase_us=500_000,
        boot_us=500 * US,
    )
    first_failing = 500_000 + 1 * probe.period_us
    expected = first_failing + (threshold - 1) * probe.period_us + probe.timeout_us
    assert simulate_fleet(scenario).first_kill_us == expected


# ---- the model: the fleet outage and each mitigation -------------------------------------


@pytest.mark.unit
def test_slow_dependency_collapses_a_blocking_fleet_and_spares_the_others() -> None:
    blocking = simulate_fleet(BASE)
    assert blocking.min_up == 0
    assert blocking.dark_us > 30 * US
    assert blocking.availability < 0.5
    for mode in (Mode.OFFLOAD, Mode.ASYNC):
        healthy = simulate_fleet(replace(BASE, mode=mode))
        assert healthy.kills == ()
        assert healthy.availability == 1.0


@pytest.mark.unit
def test_the_bug_is_latent_until_the_dependency_slows_down() -> None:
    never_slow = simulate_fleet(replace(BASE, degraded_from_us=10**12))
    assert never_slow.kills == ()
    assert never_slow.availability == 1.0
    assert never_slow.max_probe_latency_us < 100_000


@pytest.mark.unit
def test_fleet_survives_below_capacity_and_dies_above_it() -> None:
    fleet_cap = BASE.workers * capacity_rps(BASE.degraded_block_us)
    assert simulate_fleet(replace(BASE, offered_rps=int(fleet_cap) - 8)).kills == ()
    assert simulate_fleet(replace(BASE, offered_rps=int(fleet_cap) + 8)).kills != ()


@pytest.mark.unit
def test_losing_one_pod_tips_a_fleet_that_was_at_95_percent_into_a_cascade() -> None:
    near_cliff = replace(BASE, offered_rps=38)  # 4.75 rps per worker: utilization 0.95
    assert simulate_fleet(near_cliff).kills == ()
    tipped = simulate_fleet(replace(near_cliff, external_kills=((100 * US, 0),)))
    assert len(tipped.kills) >= BASE.workers
    assert tipped.min_up <= 1
    offloaded = replace(near_cliff, mode=Mode.OFFLOAD, external_kills=((100 * US, 0),))
    assert len(simulate_fleet(offloaded).kills) == 1  # only the deliberate kill


@pytest.mark.unit
def test_concurrency_cap_keeps_probes_alive_only_while_cap_times_block_fits_the_timeout() -> None:
    safe = simulate_fleet(replace(BASE, limit_concurrency=2))
    assert safe.kills == ()
    assert safe.shed > 0  # the price: 503s
    assert safe.availability > simulate_fleet(BASE).availability + 0.5
    assert safe.max_probe_latency_us <= BASE.probe.timeout_us
    too_loose = simulate_fleet(replace(BASE, limit_concurrency=8))  # 8 x 200 ms > 1 s
    assert too_loose.kills != ()


@pytest.mark.unit
def test_longer_probe_timeout_delays_the_kill_but_does_not_prevent_it() -> None:
    default = simulate_fleet(BASE)
    stopgap = simulate_fleet(replace(BASE, probe=ProbeConfig(timeout_us=30 * US)))
    assert default.first_kill_us is not None
    assert stopgap.first_kill_us is not None
    assert stopgap.first_kill_us > default.first_kill_us + 100 * US
    assert stopgap.min_up == 0


@pytest.mark.unit
def test_thread_pool_offload_bounds_concurrency_but_never_fails_liveness() -> None:
    tiny_pool = simulate_fleet(replace(BASE, mode=Mode.OFFLOAD, threads=1))
    assert tiny_pool.kills == ()  # the loop stays free, so probes pass
    assert tiny_pool.slow > 0  # the pool queue is where latency now accumulates
    assert tiny_pool.availability < 1.0
    assert simulate_fleet(replace(BASE, mode=Mode.OFFLOAD, threads=40)).availability == 1.0


@pytest.mark.unit
def test_describe_summarises_a_run() -> None:
    line = describe(simulate_fleet(BASE), "blocking")
    assert "kills= 56" in line
    assert "min_up=0" in line


# ---- the real mechanism: FastAPI endpoints, a rendezvous gate, no stopwatch ---------------


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("path", "probe_runs_during_call"),
    [
        ("/work/blocking", False),
        ("/work/def", True),
        ("/work/to-thread", True),
        ("/work/async", True),
    ],
)
async def test_liveness_handler_runs_during_the_slow_call_only_when_the_loop_is_free(
    path: str, probe_runs_during_call: bool
) -> None:
    gate = Gate(wait_s=0.5)
    result = await race(build_app(gate), gate, path)
    assert result.work.status_code == 200
    assert result.work.json()["probe_ran_during_call"] is probe_runs_during_call
    if probe_runs_during_call:
        assert result.probe_latency_s < gate.wait_s * 0.9
    else:
        assert result.probe_latency_s >= gate.wait_s * 0.9  # the probe waited out the whole call


@pytest.mark.unit
@pytest.mark.asyncio
async def test_wait_for_cannot_time_out_a_call_that_never_awaits() -> None:
    async def blocks() -> str:
        time.sleep(0.2)  # noqa: ASYNC251 - the blocking call under test
        return "finished"

    async def yields() -> str:
        await asyncio.sleep(0.2)
        return "finished"

    start = time.perf_counter()
    assert await asyncio.wait_for(blocks(), timeout=0.02) == "finished"  # no TimeoutError
    assert time.perf_counter() - start >= 0.18
    with pytest.raises(TimeoutError):
        await asyncio.wait_for(yields(), timeout=0.02)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_heartbeat_read_from_a_thread_reports_the_stall_while_it_happens() -> None:
    heartbeat = Heartbeat()
    canary = asyncio.create_task(heartbeat.run())
    await asyncio.sleep(0.05)
    thresholds = HealthThresholds(ready_after_s=0.1, live_after_s=30.0)
    states: list[HealthState] = []
    stop = threading.Event()

    def sampler() -> None:
        while not stop.is_set():
            states.append(classify(heartbeat.age(), thresholds))
            time.sleep(0.01)

    thread = threading.Thread(target=sampler)
    thread.start()
    time.sleep(0.4)  # noqa: ASYNC251 - block the loop thread; the sampler thread keeps running
    stop.set()
    thread.join()
    assert any(not s.ready for s in states)  # readiness saw the stall during the stall
    assert all(s.live for s in states)  # a 0.4 s stall is not a reason to restart the pod
    await asyncio.sleep(0.05)
    assert classify(heartbeat.age(), thresholds).ready  # and it recovers once the loop does
    canary.cancel()
    assert not classify(31.0, thresholds).live  # a 30 s silence is a wedged loop


@pytest.mark.socket
@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("path", "body"), [("/proxy/sync", "timeout"), ("/proxy/async", "released")]
)
async def test_sync_http_client_in_async_def_starves_the_probe_but_httpx_async_does_not(
    path: str, body: str
) -> None:
    gate = Gate(wait_s=0.5)
    with loopback_upstream(gate) as port:
        result = await race(build_app(gate, upstream_port=port), gate, path)
    # The upstream replies "released" only if /healthz ran while the request was in flight.
    assert result.work.json() == {"upstream": body}


# ---- detection in CI: the linter names the bug ------------------------------------------

BUGGY = """\
import time

import requests


async def handler() -> None:
    requests.get("http://upstream/slow")
    time.sleep(1)
    with open("data.json") as fh:
        fh.read()
"""

FIXED = """\
import asyncio
from pathlib import Path

import httpx


async def handler() -> None:
    async with httpx.AsyncClient() as client:
        await client.get("http://upstream/slow")
    await asyncio.sleep(1)
    await asyncio.to_thread(Path("data.json").read_text)
"""


def _ruff_codes(source: Path) -> set[str]:
    ruff = Path(sys.executable).parent / "ruff"
    command = [str(ruff), "check", "--isolated", "--select", "ASYNC", "--output-format", "json"]
    command.append(str(source))
    done = subprocess.run(  # noqa: S603
        command,
        capture_output=True,
        text=True,
        check=False,
    )
    return {item["code"] for item in json.loads(done.stdout)}


@pytest.mark.unit
def test_ruff_async_rules_flag_the_blocking_calls_and_accept_the_fix(tmp_path: Path) -> None:
    buggy = tmp_path / "buggy.py"
    buggy.write_text(BUGGY)
    fixed = tmp_path / "fixed.py"
    fixed.write_text(FIXED)
    assert _ruff_codes(buggy) == {"ASYNC210", "ASYNC251", "ASYNC230"}
    assert _ruff_codes(fixed) == set()
