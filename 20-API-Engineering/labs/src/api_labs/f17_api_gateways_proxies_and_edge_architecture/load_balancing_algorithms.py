"""Load balancing algorithms for APIs: round robin, least request, P2C, ring hash, Maglev.

Everything here is in-process and deterministic.
The selection rules follow Envoy v1.40.2 (`least_request_lb.cc`, `ring_hash_lb.cc`, `maglev_lb.cc`,
`thread_aware_lb_impl.cc`), nginx 1.28.0 (`ngx_http_upstream_round_robin.c`,
`ngx_http_upstream_random_module.c`) and Finagle (`PeakEwma.scala`, `Ema.scala`).
Differences from those sources are stated next to the code that differs.

A small discrete-event simulator (`simulate`) drives any picker with the same seeded arrivals and
service demands, so two policies are compared on identical traffic (common random numbers).
Each backend is a single FIFO server, so a backend's in-flight count equals its queue length, which
is the model of Mitzenmacher's "supermarket" analysis.
"""

from __future__ import annotations

import bisect
import hashlib
import heapq
import math
import random
from collections import OrderedDict
from dataclasses import dataclass, field
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from collections.abc import Callable, Mapping, Sequence


def hash64(key: str, seed: int = 0) -> int:
    """Return a 64-bit hash of `key`.

    Envoy uses xxHash64 (`HashUtil::xxHash64`); the lab uses BLAKE2b-64 from the standard library
    because xxHash is not a pinned dependency.
    Only the uniformity matters for the properties tested here, not the exact bits.
    """
    salt = seed.to_bytes(8, "little")
    return int.from_bytes(hashlib.blake2b(key.encode(), digest_size=8, salt=salt).digest(), "big")


class Picker:
    """A load balancing policy: choose a backend index for one request.

    `load` is the balancer's view of in-flight requests per backend, `key` is the hash key of the
    request (header, cookie, path) when the policy needs one, and `now_ms` is simulated time.
    """

    def pick(self, load: Sequence[int], key: str | None, now_ms: float) -> int:
        """Return the index of the chosen backend."""
        raise NotImplementedError

    def observe(self, index: int, latency_ms: float, now_ms: float) -> None:
        """Receive the latency of a completed request; most policies ignore it."""
        return


@dataclass
class RoundRobin(Picker):
    """Plain round robin: ignores load, health, and weights."""

    _next: int = field(default=0, init=False)

    def pick(self, load: Sequence[int], key: str | None, now_ms: float) -> int:
        index = self._next % len(load)
        self._next += 1
        return index


@dataclass
class SmoothWeightedRoundRobin(Picker):
    """nginx smooth weighted round robin (`ngx_http_upstream_get_peer`).

    Each pick adds the weight to `current`, takes the largest, and subtracts the total from it.
    Failure handling (`effective_weight` shrinking after failures) is left out.
    """

    weights: Sequence[int]
    _current: list[int] = field(init=False)

    def __post_init__(self) -> None:
        self._current = [0] * len(self.weights)

    def pick(self, load: Sequence[int], key: str | None, now_ms: float) -> int:
        total = sum(self.weights)
        best = 0
        for i, weight in enumerate(self.weights):
            self._current[i] += weight
            if self._current[i] > self._current[best]:
                best = i
        self._current[best] -= total
        return best


@dataclass
class RandomPick(Picker):
    """Uniform random choice."""

    rng: random.Random

    def pick(self, load: Sequence[int], key: str | None, now_ms: float) -> int:
        return self.rng.randrange(len(load))


@dataclass
class LeastRequest(Picker):
    """Envoy least request with equal weights (`LeastRequestLoadBalancer`).

    `choice_count` samples are drawn uniformly WITH replacement (`unweightedHostPickNChoices`), the
    first sample wins ties, and the same host can be sampled twice.
    `with_replacement=False` is the variant gRFC A48 discusses.
    `full_scan` is Envoy's FULL_SCAN: lowest load, ties broken by reservoir sampling.
    """

    rng: random.Random
    choice_count: int = 2
    full_scan: bool = False
    with_replacement: bool = True

    def pick(self, load: Sequence[int], key: str | None, now_ms: float) -> int:
        if self.full_scan:
            return self._full_scan(load)
        count = len(load)
        if self.with_replacement:
            samples = [self.rng.randrange(count) for _ in range(self.choice_count)]
        else:
            samples = self.rng.sample(range(count), min(self.choice_count, count))
        best = samples[0]
        for sampled in samples[1:]:
            if load[sampled] < load[best]:
                best = sampled
        return best

    def _full_scan(self, load: Sequence[int]) -> int:
        best = 0
        tied = 1
        for i in range(1, len(load)):
            if load[i] < load[best]:
                best, tied = i, 1
            elif load[i] == load[best]:
                tied += 1
                if self.rng.randrange(tied) == 0:
                    best = i
        return best


def effective_weight(weight: float, active_requests: int, bias: float = 1.0) -> float:
    """Envoy weighted least request: `weight / (active_requests + 1) ^ active_request_bias`."""
    if bias < 0.0:
        raise ValueError("active_request_bias must be >= 0.0")
    return weight / math.pow(active_requests + 1, bias)


@dataclass
class PeakEwma:
    """Finagle `PeakEwma.Metric` plus `Ema`, with the clock passed in."""

    decay_ms: float
    ema: float = 0.0
    _stamp: float | None = field(default=None, init=False)

    def observe(self, rtt: float, now_ms: float) -> None:
        if rtt > self.ema:
            self.ema = 0.0
            self._stamp = None
        if self._stamp is None:
            self.ema = rtt
        else:
            weight = math.exp(-(now_ms - self._stamp) / self.decay_ms)
            self.ema = rtt * (1 - weight) + self.ema * weight
        self._stamp = now_ms

    def cost(self, pending: int, now_ms: float) -> float:
        self.observe(0.0, now_ms)
        if self.ema == 0.0 and pending != 0:
            return float(2**47) + pending
        return self.ema * (pending + 1)


@dataclass
class P2CPeakEwma(Picker):
    """Two distinct random candidates, then the lower `ema_rtt * (pending + 1)` (Finagle).

    Finagle's `PeakEwma` applies `observe(0.0)` when it reads the cost, so an idle host decays.
    Like Finagle's `P2CPick.pick`, the two nodes are distinct and the first wins a tie; Finagle's
    preference for the healthier node when their `Status` differs is not modelled.
    """

    rng: random.Random
    n: int
    decay_ms: float = 10_000.0
    _metrics: list[PeakEwma] = field(init=False)

    def __post_init__(self) -> None:
        self._metrics = [PeakEwma(self.decay_ms) for _ in range(self.n)]

    def pick(self, load: Sequence[int], key: str | None, now_ms: float) -> int:
        a, b = self.rng.sample(range(len(load)), 2)
        cost_a = self._metrics[a].cost(load[a], now_ms)
        cost_b = self._metrics[b].cost(load[b], now_ms)
        return b if cost_b < cost_a else a

    def observe(self, index: int, latency_ms: float, now_ms: float) -> None:
        self._metrics[index].observe(latency_ms, now_ms)


class RingHash:
    """Ketama ring built the way Envoy's `RingHashLoadBalancer::Ring` builds it.

    Hash key of entry `i` of a host is `f"{host}_{i}"`.
    The ring has `ceil(scale)` entries where `scale = min(ceil(min_w * min_ring_size) / min_w,
    max_ring_size)` and `min_w` is the smallest normalized weight, so the lightest host gets a whole
    number of entries.
    Running sums `current` and `target` spread fractional entry counts across hosts.
    Because the ring is sized from `min_ring_size`, the entries per host change when the host count
    changes, which moves keys between surviving hosts.
    `fixed_points` selects the classic layout instead: `fixed_points * weight` entries per host
    regardless of the host count (the nginx docs call `hash ... consistent` compatible with a
    ketama setting of 160 points).
    """

    def __init__(
        self,
        hosts: Mapping[str, int],
        min_ring_size: int = 1024,
        max_ring_size: int = 8 * 1024 * 1024,
        fixed_points: int | None = None,
    ) -> None:
        if not hosts:
            raise ValueError("ring hash needs at least one host")
        if min_ring_size > max_ring_size:
            raise ValueError("minimum_ring_size > maximum_ring_size")
        entries: list[tuple[int, str]] = []
        self.hashes_per_host: dict[str, int] = {}
        if fixed_points is not None:
            for host, weight in hosts.items():
                self.hashes_per_host[host] = fixed_points * weight
                entries.extend((hash64(f"{host}_{i}"), host) for i in range(fixed_points * weight))
        else:
            self._fill_envoy_style(hosts, min_ring_size, max_ring_size, entries)
        entries.sort()
        self._hashes = [h for h, _ in entries]
        self._hosts = [host for _, host in entries]

    def _fill_envoy_style(
        self,
        hosts: Mapping[str, int],
        min_ring_size: int,
        max_ring_size: int,
        entries: list[tuple[int, str]],
    ) -> None:
        total = sum(hosts.values())
        normalized = {host: weight / total for host, weight in hosts.items()}
        min_weight = min(normalized.values())
        scale = min(math.ceil(min_weight * min_ring_size) / min_weight, float(max_ring_size))
        current = 0.0
        target = 0.0
        for host, weight in normalized.items():
            target += scale * weight
            i = 0
            while current < target:
                entries.append((hash64(f"{host}_{i}"), host))
                i += 1
                current += 1
            self.hashes_per_host[host] = i

    @property
    def size(self) -> int:
        """Number of entries on the ring."""
        return len(self._hashes)

    @property
    def hashes(self) -> list[int]:
        """Ascending entry hashes, for inspection."""
        return list(self._hashes)

    def lookup(self, key_hash: int, attempt: int = 0) -> str:
        """First entry clockwise from `key_hash`; `attempt` > 0 offsets the index on retry."""
        index = bisect.bisect_left(self._hashes, key_hash)
        if index == len(self._hashes):
            index = 0
        if attempt:
            index = (index + attempt) % len(self._hashes)
        return self._hosts[index]


def _is_prime(n: int) -> bool:
    if n < 2:
        return False
    return all(n % d for d in range(2, math.isqrt(n) + 1))


class Maglev:
    """Maglev lookup table, unweighted (Maglev paper Section 3.4, Pseudocode 1).

    Backend `i` has permutation `(offset + j * skip) mod M` with `offset = h(name) mod M` and
    `skip = h'(name) mod (M - 1) + 1`, the same derivation Envoy uses (`maglev_lb.cc`).
    Names are sorted first so the table does not depend on input order, as in Envoy.
    Envoy's weighted table (a host is placed in proportion to its weight) is not modelled.
    """

    def __init__(self, names: Sequence[str], table_size: int = 65537) -> None:
        if not _is_prime(table_size):
            raise ValueError("Maglev table size must be prime")
        if len(names) > table_size:
            raise ValueError("more backends than table entries")
        ordered = sorted(names)
        self.table_size = table_size
        offsets = [hash64(name) % table_size for name in ordered]
        skips = [hash64(name, 1) % (table_size - 1) + 1 for name in ordered]
        nxt = [0] * len(ordered)
        entry = [-1] * table_size
        filled = 0
        while True:
            for i in range(len(ordered)):
                candidate = (offsets[i] + nxt[i] * skips[i]) % table_size
                while entry[candidate] >= 0:
                    nxt[i] += 1
                    candidate = (offsets[i] + nxt[i] * skips[i]) % table_size
                entry[candidate] = i
                nxt[i] += 1
                filled += 1
                if filled == table_size:
                    self._table = [ordered[e] for e in entry]
                    return

    def lookup(self, key_hash: int) -> str:
        """Backend name for a key hash."""
        return self._table[key_hash % self.table_size]

    def entries_per_backend(self) -> dict[str, int]:
        """How many table slots each backend owns."""
        counts: dict[str, int] = {}
        for name in self._table:
            counts[name] = counts.get(name, 0) + 1
        return counts


def jump_hash(key: int, buckets: int) -> int:
    """Jump consistent hash (Lamping and Veach, Figure 1), buckets numbered 0..buckets-1."""
    b = -1
    j = 0
    while j < buckets:
        b = j
        key = (key * 2862933555777941757 + 1) & 0xFFFFFFFFFFFFFFFF
        j = int((b + 1) * (float(1 << 31) / float((key >> 33) + 1)))
    return b


def rendezvous(key: str, names: Sequence[str]) -> str:
    """Highest random weight hashing: the name with the largest `hash(name, key)`."""
    return max(names, key=lambda name: hash64(f"{name}|{key}"))


@dataclass
class HashPicker(Picker):
    """Consistent hashing over an ordered list of backend names; requires a request key."""

    names: Sequence[str]
    lookup: Callable[[int], str]

    def pick(self, load: Sequence[int], key: str | None, now_ms: float) -> int:
        if key is None:
            raise ValueError("hash-based policies need a request key")
        return list(self.names).index(self.lookup(hash64(key)))


@dataclass
class BoundedLoadHash(Picker):
    """Consistent hashing with bounded loads as Envoy implements it (`hash_balance_factor`).

    Per-host cap `slots = max(ceil(total_slots / n), 1)` with
    `total_slots = ((overall_active + 1) * factor + 99) // 100`.
    A host with more than `slots` in flight is overloaded.
    The probe order is a shuffle seeded by the request hash, so one key always probes the same
    sequence (Envoy seeds `std::mt19937`; this lab seeds `random.Random`, so the sequences differ).
    Envoy computes `ceil(total_slots * weight)` in floating point; this lab uses equal weights
    and integer arithmetic.
    """

    names: Sequence[str]
    lookup: Callable[[int], str]
    factor: int = 150
    spills: int = field(default=0, init=False)

    def __post_init__(self) -> None:
        if self.factor < 100:
            raise ValueError("hash_balance_factor minimum is 100")

    def pick(self, load: Sequence[int], key: str | None, now_ms: float) -> int:
        if key is None:
            raise ValueError("hash-based policies need a request key")
        key_hash = hash64(key)
        first = list(self.names).index(self.lookup(key_hash))
        count = len(load)
        total_slots = ((sum(load) + 1) * self.factor + 99) // 100
        slots = max(-(-total_slots // count), 1)
        if load[first] <= slots:
            return first
        self.spills += 1
        rng = random.Random(key_hash)  # noqa: S311 - deterministic probe order, not security
        order = list(range(count))
        least = first
        for i in range(count):
            j = rng.randrange(count - i)
            order[i], order[i + j] = order[i + j], order[i]
            candidate = order[i]
            if candidate == first:
                continue
            if load[candidate] <= slots:
                return candidate
            if load[candidate] < load[least]:
                least = candidate
        return least


@dataclass(frozen=True)
class SimConfig:
    """Workload for `simulate`: Poisson arrivals, exponential service, one optional slow backend."""

    n_backends: int = 10
    mean_service_ms: float = 10.0
    slow_index: int | None = 0
    slow_factor: float = 5.0
    rate_rps: float = 700.0
    requests: int = 20_000
    seed: int = 7
    stale_ms: float = 0.0


@dataclass(frozen=True)
class SimResult:
    """Latency percentiles (nearest rank) and per-backend request counts for one run."""

    p50_ms: float
    p99_ms: float
    mean_ms: float
    counts: tuple[int, ...]

    def share(self, index: int) -> float:
        """Fraction of requests sent to backend `index`."""
        return self.counts[index] / sum(self.counts)


def percentile(sorted_values: Sequence[float], q: float) -> float:
    """Nearest-rank percentile of an ascending sequence."""
    rank = max(math.ceil(q * len(sorted_values)), 1)
    return sorted_values[rank - 1]


def simulate(picker: Picker, cfg: SimConfig, keys: Sequence[str] | None = None) -> SimResult:
    """Run `cfg.requests` requests through `picker` and return latency and distribution.

    The balancer sees a snapshot of per-backend in-flight counts refreshed every `cfg.stale_ms`
    (0 means always current), which models a balancer working from delayed load information.
    Completion feedback reaches `picker.observe` at the completion time.
    """
    arrivals_rng = random.Random(cfg.seed)  # noqa: S311 - deterministic synthetic workload
    mean_gap_ms = 1000.0 / cfg.rate_rps
    now = 0.0
    arrivals: list[float] = []
    demands: list[float] = []
    for _ in range(cfg.requests):
        now += arrivals_rng.expovariate(1.0 / mean_gap_ms)
        arrivals.append(now)
        demands.append(arrivals_rng.expovariate(1.0))
    means = [
        cfg.mean_service_ms * (cfg.slow_factor if i == cfg.slow_index else 1.0)
        for i in range(cfg.n_backends)
    ]
    free_at = [0.0] * cfg.n_backends
    in_flight = [0] * cfg.n_backends
    counts = [0] * cfg.n_backends
    departures: list[tuple[float, int, float]] = []
    view = [0] * cfg.n_backends
    refreshed_at = -math.inf
    latencies: list[float] = []
    for k, arrival in enumerate(arrivals):
        while departures and departures[0][0] <= arrival:
            finish, index, latency = heapq.heappop(departures)
            in_flight[index] -= 1
            picker.observe(index, latency, finish)
        if arrival - refreshed_at >= cfg.stale_ms:
            view = list(in_flight)
            refreshed_at = arrival
        chosen = picker.pick(view, keys[k] if keys is not None else None, arrival)
        start = max(arrival, free_at[chosen])
        finish_time = start + demands[k] * means[chosen]
        free_at[chosen] = finish_time
        in_flight[chosen] += 1
        counts[chosen] += 1
        latency = finish_time - arrival
        latencies.append(latency)
        heapq.heappush(departures, (finish_time, chosen, latency))
    ordered = sorted(latencies)
    return SimResult(
        p50_ms=percentile(ordered, 0.50),
        p99_ms=percentile(ordered, 0.99),
        mean_ms=sum(latencies) / len(latencies),
        counts=tuple(counts),
    )


def supermarket_expected_time(utilization: float, choices: int, terms: int = 60) -> float:
    """Mitzenmacher Theorem 1 limit: `sum_{i>=1} lambda^((d^i - d) / (d - 1))`, in service times.

    For `choices == 1` the system is `n` independent M/M/1 queues and the answer is
    `1 / (1 - lambda)`.
    """
    if not 0.0 < utilization < 1.0:
        raise ValueError("utilization must be in (0, 1)")
    if choices < 1:
        raise ValueError("choices must be >= 1")
    if choices == 1:
        return 1.0 / (1.0 - utilization)
    return sum(
        math.pow(utilization, (choices**i - choices) / (choices - 1)) for i in range(1, terms + 1)
    )


def zipf_keys(distinct: int, count: int, exponent: float, seed: int) -> list[str]:
    """`count` request keys drawn from `distinct` keys with Zipf weights `1 / rank^exponent`."""
    rng = random.Random(seed)  # noqa: S311 - deterministic synthetic workload
    cumulative: list[float] = []
    running = 0.0
    for rank in range(1, distinct + 1):
        running += 1.0 / rank**exponent
        cumulative.append(running)
    return [f"key-{bisect.bisect_left(cumulative, rng.random() * running)}" for _ in range(count)]


def cache_hit_ratio(picker: Picker, keys: Sequence[str], n_backends: int, cache_size: int) -> float:
    """Hit ratio when each backend keeps an LRU cache of `cache_size` keys and `picker` routes."""
    caches: list[OrderedDict[str, None]] = [OrderedDict() for _ in range(n_backends)]
    zero_load = [0] * n_backends
    hits = 0
    for key in keys:
        cache = caches[picker.pick(zero_load, key, 0.0)]
        if key in cache:
            hits += 1
            cache.move_to_end(key)
        else:
            cache[key] = None
            if len(cache) > cache_size:
                cache.popitem(last=False)
    return hits / len(keys)


def remapped_fraction(
    before: Callable[[str], str], after: Callable[[str], str], keys: Sequence[str]
) -> float:
    """Fraction of `keys` whose owner differs between two mappings."""
    return sum(1 for key in keys if before(key) != after(key)) / len(keys)


def _rng(seed: int) -> random.Random:
    return random.Random(seed)  # noqa: S311 - deterministic synthetic workload, not security


def _row(label: str, result: SimResult, slow: int | None = 0) -> str:
    slow_share = f"{result.share(slow):.3f}" if slow is not None else "-"
    top_share = max(result.counts) / sum(result.counts)
    return (
        f"{label:<26}{result.p50_ms:>9.1f}{result.p99_ms:>11.1f}{result.mean_ms:>10.1f}"
        f"{slow_share:>8}{top_share:>8.3f}"
    )


def _ring_moved(before: RingHash, after: RingHash, keys: Sequence[str]) -> float:
    return remapped_fraction(
        lambda k: before.lookup(hash64(k)), lambda k: after.lookup(hash64(k)), keys
    )


def build_report() -> str:
    """Run every experiment the note quotes and return the text tables (deterministic)."""
    header = f"{'policy':<26}{'p50 ms':>9}{'p99 ms':>11}{'mean ms':>10}{'slow':>8}{'top':>8}"
    names = [f"pod-{i}" for i in range(10)]
    lines: list[str] = []

    cfg = SimConfig()
    lines.append(
        "1. one of 10 backends 5x slower, 700 rps, seed 7 (slow = share to the slow backend)"
    )
    lines.append(header)
    lines.append(_row("round robin", simulate(RoundRobin(), cfg)))
    lines.append(_row("random", simulate(RandomPick(_rng(1)), cfg)))
    lines.append(_row("P2C least request", simulate(LeastRequest(_rng(1)), cfg)))
    lines.append(
        _row("P2C no replacement", simulate(LeastRequest(_rng(1), with_replacement=False), cfg))
    )
    lines.append(
        _row("least request full scan", simulate(LeastRequest(_rng(1), full_scan=True), cfg))
    )
    lines.append(_row("P2C peak EWMA", simulate(P2CPeakEwma(_rng(1), cfg.n_backends), cfg)))

    lines.append("")
    lines.append("2. no slow backend, balancer sees in-flight counts that are stale_ms old")
    lines.append(header)
    for stale in (0.0, 50.0):
        stale_cfg = SimConfig(slow_index=None, stale_ms=stale)
        full = simulate(LeastRequest(_rng(1), full_scan=True), stale_cfg)
        p2c = simulate(LeastRequest(_rng(1)), stale_cfg)
        lines.append(_row(f"full scan, stale {stale:.0f} ms", full, None))
        lines.append(_row(f"P2C, stale {stale:.0f} ms", p2c, None))

    lines.append("")
    lines.append("3. 20% of requests carry one hot key, 700 rps over 10 backends")
    lines.append(header)
    key_rng = _rng(3)
    keys = [
        "hot" if key_rng.random() < 0.2 else f"k{key_rng.randrange(5000)}" for _ in range(20_000)
    ]
    hot_cfg = SimConfig(slow_index=None)
    ring = RingHash(dict.fromkeys(names, 1))
    lines.append(_row("ring hash", simulate(HashPicker(names, ring.lookup), hot_cfg, keys), None))
    for factor in (125, 200):
        bounded = BoundedLoadHash(names, ring.lookup, factor)
        result = simulate(bounded, hot_cfg, keys)
        lines.append(_row(f"ring + bounded {factor}", result, None) + f"  spills={bounded.spills}")
    lines.append(_row("P2C (ignores key)", simulate(LeastRequest(_rng(1)), hot_cfg, keys), None))

    lines.append("")
    lines.append("4. LRU hit ratio, 2000 Zipf(1.0) keys, 40000 requests, 100 entries per backend")
    zipf = zipf_keys(2000, 40_000, 1.0, 5)
    maglev = Maglev(names)
    cache_cases: list[tuple[str, Picker]] = [
        ("round robin", RoundRobin()),
        ("P2C", LeastRequest(_rng(1))),
        ("ring hash", HashPicker(names, ring.lookup)),
        ("Maglev", HashPicker(names, maglev.lookup)),
    ]
    for label, picker in cache_cases:
        lines.append(f"{label:<26}{cache_hit_ratio(picker, zipf, 10, 100):.3f}")

    lines.append("")
    lines.append("5. fraction of 20000 keys remapped when pod-9 is removed (10 -> 9 backends)")
    ids = [f"user-{i}" for i in range(20_000)]
    kept = names[:9]
    envoy9 = RingHash(dict.fromkeys(kept, 1))
    fixed10 = RingHash(dict.fromkeys(names, 1), fixed_points=160)
    fixed9 = RingHash(dict.fromkeys(kept, 1), fixed_points=160)
    maglev9 = Maglev(kept)
    mod_moved = remapped_fraction(
        lambda k: names[hash64(k) % 10], lambda k: kept[hash64(k) % 9], ids
    )
    lines.append(f"{'mod N':<26}{mod_moved:.3f}")
    lines.append(f"{'Envoy-style ring (1024)':<26}{_ring_moved(ring, envoy9, ids):.3f}")
    lines.append(f"{'fixed 160 points ring':<26}{_ring_moved(fixed10, fixed9, ids):.3f}")
    moved = remapped_fraction(
        lambda k: maglev.lookup(hash64(k)), lambda k: maglev9.lookup(hash64(k)), ids
    )
    lines.append(f"{'Maglev (65537)':<26}{moved:.3f}")
    lines.append(f"{'ideal (1 / N)':<26}{0.1:.3f}")

    lines.append("")
    lines.append("6. supermarket model, 100 servers, utilization 0.9 (mean time in service times)")
    sim_cfg = SimConfig(n_backends=100, slow_index=None, rate_rps=9000.0, requests=100_000, seed=11)
    choices: list[tuple[str, Picker, int]] = [
        ("random (d=1)", RandomPick(_rng(1)), 1),
        ("P2C (d=2)", LeastRequest(_rng(1)), 2),
        ("3 choices (d=3)", LeastRequest(_rng(1), choice_count=3), 3),
    ]
    for label, picker, d in choices:
        measured = simulate(picker, sim_cfg).mean_ms / sim_cfg.mean_service_ms
        lines.append(
            f"{label:<26}sim={measured:6.3f}  formula={supermarket_expected_time(0.9, d):6.3f}"
        )
    return "\n".join(lines)


if __name__ == "__main__":
    print(build_report())
