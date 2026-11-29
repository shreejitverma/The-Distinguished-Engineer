"""Unit tests for load balancing algorithms: round robin, least request, P2C, ring hash, Maglev."""

from __future__ import annotations

import math
import random

import pytest

from api_labs.f17_api_gateways_proxies_and_edge_architecture.load_balancing_algorithms import (
    BoundedLoadHash,
    HashPicker,
    LeastRequest,
    Maglev,
    P2CPeakEwma,
    PeakEwma,
    RandomPick,
    RingHash,
    RoundRobin,
    SimConfig,
    SmoothWeightedRoundRobin,
    build_report,
    cache_hit_ratio,
    effective_weight,
    hash64,
    jump_hash,
    remapped_fraction,
    rendezvous,
    simulate,
    supermarket_expected_time,
    zipf_keys,
)

NAMES = [f"pod-{i}" for i in range(10)]
SEEDS = (7, 8, 9)


def seeded(seed: int) -> random.Random:
    return random.Random(seed)  # noqa: S311 - deterministic test workload, not security


class ScriptedRng(random.Random):
    """A `random.Random` whose `randrange` replays a fixed list of values."""

    def __init__(self, script: list[int]) -> None:
        super().__init__(0)
        self._script = list(script)

    def randrange(self, start: int, stop: int | None = None, step: int = 1) -> int:
        return self._script.pop(0)


def ketama_search_envoy_port(ring: list[int], h: int) -> int:
    """Transliteration of Envoy v1.40.2 `Ring::chooseHost`; returns an entry index."""
    lowp = 0
    highp = len(ring)
    midp = 0
    while True:
        midp = (lowp + highp) // 2
        if midp == len(ring):
            midp = 0
            break
        midval = ring[midp]
        midval1 = 0 if midp == 0 else ring[midp - 1]
        if midval1 < h <= midval:
            break
        if midval < h:
            lowp = midp + 1
        else:
            highp = midp - 1
        if lowp > highp:
            midp = 0
            break
    return midp


@pytest.mark.unit
@pytest.mark.parametrize("seed", SEEDS)
def test_round_robin_overloads_a_5x_slow_backend_that_p2c_and_peak_ewma_protect(seed: int) -> None:
    """Round robin sends 10% to a backend with 20 rps capacity; load-aware policies do not."""
    cfg = SimConfig(seed=seed)
    rr = simulate(RoundRobin(), cfg)
    p2c = simulate(LeastRequest(seeded(1)), cfg)
    peak = simulate(P2CPeakEwma(seeded(1), cfg.n_backends), cfg)
    assert rr.share(0) == pytest.approx(0.10, abs=0.001)
    assert p2c.share(0) < 0.05
    assert peak.share(0) < p2c.share(0)
    assert rr.p99_ms > 100 * p2c.p99_ms
    assert peak.p99_ms < p2c.p99_ms


@pytest.mark.unit
def test_round_robin_cycles_exactly_and_ignores_load() -> None:
    picker = RoundRobin()
    load = [100, 0, 0]
    assert [picker.pick(load, None, 0.0) for _ in range(7)] == [0, 1, 2, 0, 1, 2, 0]


@pytest.mark.unit
def test_smooth_weighted_round_robin_interleaves_like_nginx() -> None:
    picker = SmoothWeightedRoundRobin([5, 1, 1])
    picks = [picker.pick([0, 0, 0], None, 0.0) for _ in range(7)]
    assert picks == [0, 0, 1, 0, 2, 0, 0]
    assert picks != sorted(picks), "weight 5 must be interleaved, not sent as a burst"


@pytest.mark.unit
def test_p2c_samples_with_replacement_and_first_sample_wins_ties() -> None:
    load = [0, 0, 0, 9]
    assert LeastRequest(ScriptedRng([3, 3])).pick(load, None, 0.0) == 3
    assert LeastRequest(ScriptedRng([1, 2])).pick([4, 4, 4], None, 0.0) == 1
    assert LeastRequest(ScriptedRng([2, 1])).pick([4, 4, 4], None, 0.0) == 2
    assert LeastRequest(ScriptedRng([0, 1])).pick([5, 2, 4], None, 0.0) == 1


@pytest.mark.unit
def test_with_replacement_can_pick_the_hottest_host_without_replacement_never_does() -> None:
    load = [0, 0, 0, 9]
    with_rep = LeastRequest(seeded(3))
    without = LeastRequest(seeded(3), with_replacement=False)
    picks_with = [with_rep.pick(load, None, 0.0) for _ in range(2000)]
    picks_without = [without.pick(load, None, 0.0) for _ in range(2000)]
    assert picks_with.count(3) > 0
    assert picks_without.count(3) == 0


@pytest.mark.unit
def test_full_scan_picks_a_minimum_and_breaks_ties_uniformly() -> None:
    picker = LeastRequest(seeded(5), full_scan=True)
    load = [3, 1, 1, 1, 5]
    picks = [picker.pick(load, None, 0.0) for _ in range(3000)]
    assert set(picks) == {1, 2, 3}
    for index in (1, 2, 3):
        assert 800 < picks.count(index) < 1200


@pytest.mark.unit
def test_effective_weight_formula_and_bias_zero_ignores_load() -> None:
    assert effective_weight(2, 4) == pytest.approx(0.4)
    assert effective_weight(2, 4, bias=0.0) == 2.0
    assert effective_weight(1, 4, bias=2.0) == pytest.approx(1 / 25)
    assert effective_weight(1, 10_000) > 0.0, "a loaded host is deprioritized, never drained"
    with pytest.raises(ValueError, match="active_request_bias"):
        effective_weight(1, 1, bias=-0.1)


@pytest.mark.unit
@pytest.mark.parametrize("seed", SEEDS)
def test_stale_load_view_herds_full_scan_but_p2c_degrades_gracefully(seed: int) -> None:
    """With a 50 ms old view, always taking the minimum stampedes; two random choices do not."""
    cfg = SimConfig(slow_index=None, stale_ms=50.0, seed=seed)
    full = simulate(LeastRequest(seeded(1), full_scan=True), cfg)
    p2c = simulate(LeastRequest(seeded(1)), cfg)
    fresh = simulate(
        LeastRequest(seeded(1), full_scan=True),
        SimConfig(slow_index=None, seed=seed),
    )
    assert full.p99_ms > 1.5 * p2c.p99_ms
    assert full.p99_ms > 3 * fresh.p99_ms


@pytest.mark.unit
def test_peak_ewma_jumps_to_peaks_and_decays_with_time() -> None:
    metric = PeakEwma(decay_ms=1000.0)
    metric.observe(10.0, 0.0)
    assert metric.ema == 10.0
    metric.observe(500.0, 1.0)
    assert metric.ema == 500.0, "a latency above the average replaces it, it is not smoothed"
    metric.observe(100.0, 1001.0)
    weight = math.exp(-1.0)
    assert metric.ema == pytest.approx(100.0 * (1 - weight) + 500.0 * weight)
    assert metric.cost(pending=3, now_ms=1001.0) == pytest.approx(metric.ema * 4)


@pytest.mark.unit
def test_p2c_peak_ewma_avoids_a_recent_slow_backend_until_it_decays() -> None:
    picker = P2CPeakEwma(seeded(2), n=5, decay_ms=10_000.0)
    picker.observe(0, 500.0, 0.0)
    for index in range(1, 5):
        picker.observe(index, 10.0, 0.0)
    load = [0] * 5
    soon = [picker.pick(load, None, 1.0) for _ in range(500)]
    assert 0 not in soon
    # Decay multiplies every cost by the same factor, so recovery shows only once the other hosts
    # keep reporting fresh latencies while the idle slow host's average has decayed toward zero.
    for index in range(1, 5):
        picker.observe(index, 10.0, 1_000_000.0)
    later = [picker.pick(load, None, 1_000_000.0) for _ in range(500)]
    assert later.count(0) > 100


@pytest.mark.unit
def test_ring_size_and_entries_follow_envoy_scale_rule() -> None:
    ring = RingHash({"a": 1, "b": 2})
    assert ring.size == 1026
    assert ring.hashes_per_host == {"a": 342, "b": 684}
    equal = RingHash({name: 1 for name in NAMES})
    assert equal.size == 1030
    assert set(equal.hashes_per_host.values()) == {103}
    capped = RingHash({"a": 1, "b": 2}, min_ring_size=1024, max_ring_size=1024)
    assert capped.size == 1024
    with pytest.raises(ValueError, match="minimum_ring_size"):
        RingHash({"a": 1}, min_ring_size=10, max_ring_size=5)


@pytest.mark.unit
def test_ring_lookup_matches_envoy_ketama_search() -> None:
    ring = RingHash({name: 1 for name in NAMES})
    hashes = ring.hashes
    rng = seeded(11)
    probes = [0, 2**64 - 1, hashes[0], hashes[-1], hashes[0] - 1, hashes[-1] + 1]
    probes += [hashes[i] for i in range(0, len(hashes), 7)]
    probes += [rng.getrandbits(64) for _ in range(3000)]
    for h in probes:
        expected = ketama_search_envoy_port(hashes, h)
        assert ring.lookup(h) == ring.lookup(hashes[expected]), h
        assert hashes[expected] >= h or expected == 0


@pytest.mark.unit
def test_ring_retry_attempt_walks_to_other_hosts() -> None:
    ring = RingHash({"a": 1, "b": 1}, min_ring_size=64)
    seen = {ring.lookup(12345, attempt) for attempt in range(ring.size)}
    assert seen == {"a", "b"}
    assert ring.lookup(12345, ring.size) == ring.lookup(12345, 0)


@pytest.mark.unit
def test_removing_a_host_moves_one_tenth_with_fixed_points_and_more_with_envoy_ring() -> None:
    keys = [f"user-{i}" for i in range(20_000)]
    removed = "pod-9"
    kept = NAMES[:9]
    envoy10 = RingHash({n: 1 for n in NAMES})
    envoy9 = RingHash({n: 1 for n in kept})
    fixed10 = RingHash({n: 1 for n in NAMES}, fixed_points=160)
    fixed9 = RingHash({n: 1 for n in kept}, fixed_points=160)
    survivors = [k for k in keys if fixed10.lookup(hash64(k)) != removed]
    assert (
        remapped_fraction(
            lambda k: fixed10.lookup(hash64(k)), lambda k: fixed9.lookup(hash64(k)), survivors
        )
        == 0.0
    )
    envoy_survivors = [k for k in keys if envoy10.lookup(hash64(k)) != removed]
    assert (
        remapped_fraction(
            lambda k: envoy10.lookup(hash64(k)), lambda k: envoy9.lookup(hash64(k)), envoy_survivors
        )
        > 0.03
    )

    def mod10(k: str) -> str:
        return NAMES[hash64(k) % 10]

    def mod9(k: str) -> str:
        return kept[hash64(k) % 9]

    assert remapped_fraction(mod10, mod9, keys) > 0.8


@pytest.mark.unit
def test_adding_a_host_to_a_fixed_ring_steals_only_about_one_over_n_and_only_to_itself() -> None:
    keys = [f"user-{i}" for i in range(20_000)]
    ten = RingHash({n: 1 for n in NAMES[:10]}, fixed_points=160)
    eleven = RingHash({**{n: 1 for n in NAMES[:10]}, "pod-new": 1}, fixed_points=160)
    moved = [k for k in keys if ten.lookup(hash64(k)) != eleven.lookup(hash64(k))]
    assert {eleven.lookup(hash64(k)) for k in moved} == {"pod-new"}
    assert 0.05 < len(moved) / len(keys) < 0.14


@pytest.mark.unit
def test_maglev_table_is_evenly_filled_and_requires_a_prime_size() -> None:
    table = Maglev(NAMES)
    counts = table.entries_per_backend()
    assert sum(counts.values()) == 65537
    assert set(counts) == set(NAMES)
    assert max(counts.values()) - min(counts.values()) <= 1
    with pytest.raises(ValueError, match="prime"):
        Maglev(NAMES, table_size=65536)
    assert Maglev(list(reversed(NAMES))).lookup(12345) == table.lookup(12345)


@pytest.mark.unit
def test_maglev_removal_moves_some_surviving_keys_which_a_fixed_ring_never_does() -> None:
    keys = [f"user-{i}" for i in range(20_000)]
    ten = Maglev(NAMES, table_size=1009)
    nine = Maglev(NAMES[:9], table_size=1009)
    survivors = [k for k in keys if ten.lookup(hash64(k)) != "pod-9"]
    moved = remapped_fraction(
        lambda k: ten.lookup(hash64(k)), lambda k: nine.lookup(hash64(k)), survivors
    )
    assert moved > 0.0, "Maglev minimizes disruption but does not guarantee zero"
    assert moved < 0.2


@pytest.mark.unit
def test_jump_hash_moves_keys_only_into_the_new_bucket() -> None:
    hashes = [hash64(f"user-{i}") for i in range(20_000)]
    moved_targets: set[int] = set()
    moved = 0
    for h in hashes:
        before, after = jump_hash(h, 10), jump_hash(h, 11)
        assert 0 <= before < 10
        if before != after:
            moved += 1
            moved_targets.add(after)
    assert moved_targets == {10}
    assert moved / len(hashes) == pytest.approx(1 / 11, abs=0.01)
    assert jump_hash(12345, 1) == 0


@pytest.mark.unit
def test_rendezvous_removal_moves_only_the_removed_hosts_keys() -> None:
    keys = [f"user-{i}" for i in range(5000)]
    for key in keys:
        before = rendezvous(key, NAMES)
        after = rendezvous(key, NAMES[:9])
        if before != "pod-9":
            assert before == after
        else:
            assert after != "pod-9"


@pytest.mark.unit
def test_bounded_load_slot_formula_spills_at_the_documented_threshold() -> None:
    ring = RingHash({n: 1 for n in NAMES}, fixed_points=160)
    picker = BoundedLoadHash(NAMES, ring.lookup, factor=125)
    key = "tenant-1"
    first = NAMES.index(ring.lookup(hash64(key)))
    load = [0] * 10
    load[first] = 1
    assert picker.pick(load, key, 0.0) == first
    assert picker.spills == 0
    load[first] = 2
    chosen = picker.pick(load, key, 0.0)
    assert chosen != first
    assert picker.spills == 1
    assert chosen == picker.pick(load, key, 0.0), "the probe order is a function of the key"
    assert picker.factor >= 100
    with pytest.raises(ValueError, match="minimum is 100"):
        BoundedLoadHash(NAMES, ring.lookup, factor=99)


@pytest.mark.unit
def test_bounded_load_equals_plain_ring_when_nothing_is_overloaded() -> None:
    ring = RingHash({n: 1 for n in NAMES}, fixed_points=160)
    plain = HashPicker(NAMES, ring.lookup)
    bounded = BoundedLoadHash(NAMES, ring.lookup, factor=125)
    idle = [0] * 10
    for i in range(1000):
        key = f"key-{i}"
        assert bounded.pick(idle, key, 0.0) == plain.pick(idle, key, 0.0)
    assert bounded.spills == 0


@pytest.mark.unit
def test_hot_key_overloads_one_ring_host_and_bounded_loads_cap_it() -> None:
    rng = seeded(3)
    keys = ["hot" if rng.random() < 0.2 else f"k{rng.randrange(5000)}" for _ in range(20_000)]
    cfg = SimConfig(slow_index=None)
    ring = RingHash({n: 1 for n in NAMES})
    plain = simulate(HashPicker(NAMES, ring.lookup), cfg, keys)
    bounded_picker = BoundedLoadHash(NAMES, ring.lookup, factor=125)
    bounded = simulate(bounded_picker, cfg, keys)
    assert max(plain.counts) / sum(plain.counts) > 0.2
    assert max(bounded.counts) / sum(bounded.counts) < 0.16
    assert plain.p99_ms > 50 * bounded.p99_ms
    assert 0 < bounded_picker.spills < 0.5 * len(keys), "most requests keep their home host"


@pytest.mark.unit
def test_ring_hash_gives_cache_locality_that_load_based_policies_cannot() -> None:
    keys = zipf_keys(distinct=2000, count=40_000, exponent=1.0, seed=5)
    ring = RingHash({n: 1 for n in NAMES})
    ring_hits = cache_hit_ratio(HashPicker(NAMES, ring.lookup), keys, 10, cache_size=100)
    rr_hits = cache_hit_ratio(RoundRobin(), keys, 10, cache_size=100)
    p2c_hits = cache_hit_ratio(LeastRequest(seeded(1)), keys, 10, cache_size=100)
    assert ring_hits > rr_hits + 0.25
    assert ring_hits > p2c_hits + 0.25


@pytest.mark.unit
def test_hash_policies_require_a_request_key() -> None:
    ring = RingHash({n: 1 for n in NAMES})
    with pytest.raises(ValueError, match="request key"):
        HashPicker(NAMES, ring.lookup).pick([0] * 10, None, 0.0)
    with pytest.raises(ValueError, match="request key"):
        BoundedLoadHash(NAMES, ring.lookup).pick([0] * 10, None, 0.0)


@pytest.mark.unit
def test_supermarket_formula_and_simulation_agree_for_two_choices() -> None:
    assert supermarket_expected_time(0.9, 1) == pytest.approx(10.0)
    two = supermarket_expected_time(0.9, 2)
    three = supermarket_expected_time(0.9, 3)
    assert two == pytest.approx(2.614, abs=0.001)
    assert three < two < supermarket_expected_time(0.9, 1) / 3
    cfg = SimConfig(n_backends=100, slow_index=None, rate_rps=9000.0, requests=100_000, seed=11)
    p2c = simulate(LeastRequest(seeded(1)), cfg)
    random_pick = simulate(RandomPick(seeded(1)), cfg)
    measured = p2c.mean_ms / cfg.mean_service_ms
    assert measured == pytest.approx(two, rel=0.10)
    assert random_pick.mean_ms > 2.5 * p2c.mean_ms
    with pytest.raises(ValueError, match="utilization"):
        supermarket_expected_time(1.0, 2)


@pytest.mark.unit
def test_simulation_is_deterministic_and_seed_sensitive() -> None:
    cfg = SimConfig(requests=2000)
    first = simulate(LeastRequest(seeded(1)), cfg)
    second = simulate(LeastRequest(seeded(1)), cfg)
    other = simulate(LeastRequest(seeded(1)), SimConfig(requests=2000, seed=99))
    assert first == second
    assert first != other
    assert hash64("a") == hash64("a")
    assert hash64("a") != hash64("a", seed=1)


@pytest.mark.unit
def test_report_is_deterministic_and_covers_every_experiment() -> None:
    report = build_report()
    assert report == build_report()
    for heading in ("1. ", "2. ", "3. ", "4. ", "5. ", "6. "):
        assert heading in report
    assert "P2C peak EWMA" in report
    assert "ideal (1 / N)" in report
