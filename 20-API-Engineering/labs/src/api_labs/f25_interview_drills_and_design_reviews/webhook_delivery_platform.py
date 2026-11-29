"""Priority-partitioned webhook dispatcher: lanes, bulkheads, breakers, replay, and SSRF pinning.

A deterministic discrete-event simulation on a virtual clock: no sockets, no sleeping, no
threads.  The transport is injected, so a test decides how long each endpoint takes to answer.
"""

from __future__ import annotations

import base64
import hashlib
import heapq
import hmac
import ipaddress
import itertools
import random
from collections import deque
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass, field
from enum import Enum
from urllib.parse import urlsplit

IPAddress = ipaddress.IPv4Address | ipaddress.IPv6Address

# Standard Webhooks "Example retry schedule": delay before attempt n, in seconds.
RETRY_SCHEDULE_S: tuple[float, ...] = (0.0, 5.0, 300.0, 1800.0, 7200.0, 18000.0, 36000.0, 50400.0)
SIGNATURE_TOLERANCE_S = 300
EPOCH = 1_700_000_000

_BLOCKED_NETS = tuple(
    ipaddress.ip_network(n)
    for n in (
        "0.0.0.0/8",
        "10.0.0.0/8",
        "100.64.0.0/10",
        "127.0.0.0/8",
        "169.254.0.0/16",
        "172.16.0.0/12",
        "192.0.0.0/24",
        "192.168.0.0/16",
        "198.18.0.0/15",
        "224.0.0.0/4",
        "240.0.0.0/4",
        "::/96",
        "fc00::/7",
        "fe80::/10",
        "ff00::/8",
    )
)
_NAT64 = ipaddress.ip_network("64:ff9b::/96")


class EgressBlockedError(Exception):
    """Raised when a destination is not allowed to receive a webhook."""

    def __init__(self, reason: str, address: str | None = None) -> None:
        super().__init__(reason)
        self.reason = reason
        self.address = address


def is_blocked(address: IPAddress) -> bool:
    """Judge where the packet lands: unwrap IPv4-mapped and NAT64 forms first."""
    if isinstance(address, ipaddress.IPv6Address):
        if address.ipv4_mapped is not None:
            address = address.ipv4_mapped
        elif address in _NAT64:
            address = ipaddress.IPv4Address(int(address) & 0xFFFFFFFF)
    return any(address in net for net in _BLOCKED_NETS)


class Egress:
    """Resolve once, vet every answer, hand back one vetted address to dial."""

    def __init__(self, resolver: Callable[[str], Sequence[str]]) -> None:
        self._resolver = resolver

    def pin(self, url: str) -> str:
        parts = urlsplit(url)
        if parts.scheme != "https":
            raise EgressBlockedError("scheme must be https")
        if parts.username is not None or parts.password is not None:
            raise EgressBlockedError("userinfo is not allowed")
        try:
            port = parts.port or 443
        except ValueError:
            raise EgressBlockedError("invalid port") from None
        host = parts.hostname
        if host is None or port != 443:
            raise EgressBlockedError("host missing or port not allowed")
        try:
            answers = [str(ipaddress.ip_address(host))]
        except ValueError:
            answers = list(self._resolver(host))
        if not answers:
            raise EgressBlockedError("no address")
        parsed = [ipaddress.ip_address(a) for a in answers]
        for ip in parsed:
            if is_blocked(ip):
                raise EgressBlockedError("address is not globally routable", str(ip))
        return str(parsed[0])


def sign(secret: bytes, msg_id: str, timestamp: int, body: bytes) -> str:
    """Standard Webhooks symmetric scheme: `v1,` + base64(HMAC-SHA256(secret, id.ts.body))."""
    if "." in msg_id:
        raise ValueError("msg_id must not contain a full stop")
    mac = hmac.new(secret, f"{msg_id}.{timestamp}.".encode() + body, hashlib.sha256).digest()
    return "v1," + base64.b64encode(mac).decode("ascii")


def signature_header(secrets: Sequence[bytes], msg_id: str, timestamp: int, body: bytes) -> str:
    """One signature per active secret, space delimited, for zero-downtime rotation."""
    return " ".join(sign(s, msg_id, timestamp, body) for s in secrets)


def verify(
    secrets: Sequence[bytes],
    headers: Mapping[str, str],
    body: bytes,
    now_epoch: int,
    tolerance_s: int = SIGNATURE_TOLERANCE_S,
) -> bool:
    try:
        msg_id = headers["webhook-id"]
        timestamp = int(headers["webhook-timestamp"])
        supplied = headers["webhook-signature"].split(" ")
    except (KeyError, ValueError):
        return False
    if abs(now_epoch - timestamp) > tolerance_s:
        return False
    expected = [sign(s, msg_id, timestamp, body).encode() for s in secrets]
    return any(hmac.compare_digest(a.encode(), b) for a in supplied for b in expected)


@dataclass(frozen=True, slots=True)
class Event:
    msg_id: str
    tenant: str
    endpoint: str
    body: bytes
    created: float


@dataclass(frozen=True, slots=True)
class Request:
    endpoint: str
    msg_id: str
    attempt: int
    address: str
    headers: Mapping[str, str]
    body: bytes


@dataclass(frozen=True, slots=True)
class Response:
    """`status=None` models a connection error; `latency` is how long the endpoint takes."""

    status: int | None
    latency: float
    retry_after: float | None = None


Transport = Callable[[Request], Response]


class Breaker(Enum):
    CLOSED = "closed"
    OPEN = "open"
    HALF_OPEN = "half_open"


class State(Enum):
    PENDING = "pending"
    DELIVERED = "delivered"
    DEAD = "dead"


@dataclass(frozen=True, slots=True)
class Config:
    workers: int = 8
    tenant_cap: int = 4
    endpoint_cap: int = 2
    replay_cap: int = 2
    timeout_s: float = 10.0
    breaker_threshold: int = 5
    breaker_cooldown_s: float = 30.0
    breaker_cooldown_max_s: float = 3600.0
    jitter: float = 0.2
    max_retry_after_s: float = 7 * 86400.0
    schedule: tuple[float, ...] = RETRY_SCHEDULE_S


@dataclass(slots=True)
class Delivery:
    event: Event
    replay: bool
    attempts: int = 0


@dataclass(frozen=True, slots=True)
class Attempt:
    endpoint: str
    msg_id: str
    number: int
    start: float
    end: float
    status: int | None
    result: str
    replay: bool


@dataclass(slots=True)
class Lane:
    tenant: str
    endpoint: str
    url: str
    secrets: tuple[bytes, ...]
    cooldown: float
    live: list[tuple[float, int, Delivery]] = field(
        default_factory=lambda: list[tuple[float, int, Delivery]]()
    )
    replay: list[tuple[float, int, Delivery]] = field(
        default_factory=lambda: list[tuple[float, int, Delivery]]()
    )
    in_flight: int = 0
    fails: int = 0
    state: Breaker = Breaker.CLOSED
    open_until: float = 0.0
    disabled: bool = False


@dataclass(slots=True)
class Tenant:
    weight: int
    deficit: float = 0.0
    in_flight: int = 0
    lanes: dict[str, Lane] = field(default_factory=lambda: dict[str, Lane]())
    ring: deque[str] = field(default_factory=lambda: deque[str]())


@dataclass(frozen=True, slots=True)
class ReplayResult:
    enqueued: int
    skipped: int
    truncated: bool


class UnknownEndpointError(KeyError):
    pass


class EndpointDisabledError(Exception):
    pass


_ARRIVE, _DONE, _WAKE = 0, 1, 2


class Dispatcher:
    """Per-endpoint lanes, per-tenant bulkheads, deficit round robin, breakers, and replay."""

    def __init__(
        self,
        config: Config,
        transport: Transport,
        egress: Egress,
        rng: Callable[[], float] | None = None,
    ) -> None:
        self.cfg = config
        self.now = 0.0
        self.attempts: list[Attempt] = []
        self.state: dict[tuple[str, str], State] = {}
        self.events: dict[tuple[str, str], Event] = {}
        self.delivered_at: dict[tuple[str, str], float] = {}
        self._transport = transport
        self._egress = egress
        self._rng = rng if rng is not None else random.Random(0).random  # noqa: S311
        self._tenants: dict[str, Tenant] = {}
        self._ring: deque[str] = deque()
        self._lanes: dict[str, Lane] = {}
        self._timeline: list[tuple[float, int, int, object]] = []
        self._seq = itertools.count()
        self._free = config.workers
        self._replay_in_flight = 0

    def register_tenant(self, tenant: str, weight: int = 1) -> None:
        self._tenants[tenant] = Tenant(weight=weight)
        self._ring.append(tenant)

    def register_endpoint(
        self, tenant: str, endpoint: str, url: str, secrets: tuple[bytes, ...]
    ) -> str:
        """Advisory SSRF check at registration; the authoritative check runs at every attempt."""
        address = self._egress.pin(url)
        lane = Lane(tenant, endpoint, url, secrets, cooldown=self.cfg.breaker_cooldown_s)
        owner = self._tenants[tenant]
        owner.lanes[endpoint] = lane
        owner.ring.append(endpoint)
        self._lanes[endpoint] = lane
        return address

    def lane(self, endpoint: str) -> Lane:
        try:
            return self._lanes[endpoint]
        except KeyError:
            raise UnknownEndpointError(endpoint) from None

    def tenant_of(self, endpoint: str) -> str:
        return self.lane(endpoint).tenant

    def submit(self, event: Event) -> None:
        self.lane(event.endpoint)
        self.events[(event.endpoint, event.msg_id)] = event
        self.state[(event.endpoint, event.msg_id)] = State.PENDING
        self._schedule(max(event.created, self.now), _ARRIVE, Delivery(event, replay=False))

    def publish(self, tenant: str, msg_id: str, body: bytes, created: float) -> None:
        """Fan one message out to every endpoint of the tenant, one lane each."""
        for endpoint in self._tenants[tenant].lanes:
            self.submit(Event(msg_id, tenant, endpoint, body, created))

    def enable_endpoint(self, endpoint: str) -> None:
        lane = self.lane(endpoint)
        lane.disabled = False
        lane.fails = 0
        lane.state = Breaker.CLOSED
        lane.cooldown = self.cfg.breaker_cooldown_s

    def replay(self, endpoint: str, since: float, until: float, limit: int) -> ReplayResult:
        """Re-enqueue dead messages created in [since, until] under the same `webhook-id`."""
        lane = self.lane(endpoint)
        if lane.disabled:
            raise EndpointDisabledError(endpoint)
        window = sorted(
            (
                e
                for (ep, _), e in self.events.items()
                if ep == endpoint and since <= e.created <= until
            ),
            key=lambda e: (e.created, e.msg_id),
        )
        dead = [e for e in window if self.state[(endpoint, e.msg_id)] is State.DEAD]
        chosen = dead[:limit]
        for event in chosen:
            self.state[(endpoint, event.msg_id)] = State.PENDING
            self._enqueue(lane, Delivery(event, replay=True), self.now)
        return ReplayResult(len(chosen), len(window) - len(dead), len(dead) > limit)

    def run(self, until: float = float("inf")) -> None:
        while True:
            self._dispatch()
            if not self._timeline:
                return
            when = self._timeline[0][0]
            if when > until:
                self.now = until
                return
            _, _, kind, payload = heapq.heappop(self._timeline)
            self.now = when
            if kind == _ARRIVE:
                delivery = payload
                assert isinstance(delivery, Delivery)  # noqa: S101
                self._enqueue(self.lane(delivery.event.endpoint), delivery, self.now)
            elif kind == _WAKE:
                lane = payload
                assert isinstance(lane, Lane)  # noqa: S101
                if lane.state is Breaker.OPEN and self.now >= lane.open_until:
                    lane.state = Breaker.HALF_OPEN
            else:
                assert isinstance(payload, _Completion)  # noqa: S101
                self._complete(payload)

    # -- internals -----------------------------------------------------------------------

    def _schedule(self, when: float, kind: int, payload: object) -> None:
        heapq.heappush(self._timeline, (when, next(self._seq), kind, payload))

    def _enqueue(self, lane: Lane, delivery: Delivery, not_before: float) -> None:
        heap = lane.replay if delivery.replay else lane.live
        heapq.heappush(heap, (not_before, next(self._seq), delivery))
        self._schedule(not_before, _WAKE, lane)

    def _ready_heap(self, lane: Lane) -> list[tuple[float, int, Delivery]] | None:
        if lane.disabled or lane.state is Breaker.OPEN:
            return None
        cap = 1 if lane.state is Breaker.HALF_OPEN else self.cfg.endpoint_cap
        if lane.in_flight >= cap:
            return None
        if lane.live and lane.live[0][0] <= self.now:
            return lane.live
        if (
            lane.replay
            and lane.replay[0][0] <= self.now
            and self._replay_in_flight < self.cfg.replay_cap
        ):
            return lane.replay
        return None

    def _runnable(self, tenant: Tenant) -> tuple[Lane, list[tuple[float, int, Delivery]]] | None:
        if tenant.in_flight >= self.cfg.tenant_cap:
            return None
        for _ in range(len(tenant.ring)):
            lane = tenant.lanes[tenant.ring[0]]
            heap = self._ready_heap(lane)
            if heap is not None:
                return lane, heap
            tenant.ring.rotate(-1)
        return None

    def _dispatch(self) -> None:
        """Deficit round robin over tenants: a weight-w tenant gets w starts per turn."""
        while self._free > 0:
            started = False
            for _ in range(len(self._ring)):
                tenant = self._tenants[self._ring[0]]
                found = self._runnable(tenant)
                if found is None:
                    tenant.deficit = 0.0
                    self._ring.rotate(-1)
                    continue
                if tenant.deficit < 1.0:
                    tenant.deficit += tenant.weight
                tenant.deficit -= 1.0
                if tenant.deficit < 1.0:
                    self._ring.rotate(-1)
                lane, heap = found
                tenant.ring.rotate(-1)
                self._start(tenant, lane, heapq.heappop(heap)[2])
                started = True
                break
            if not started:
                return

    def _start(self, tenant: Tenant, lane: Lane, delivery: Delivery) -> None:
        number = delivery.attempts + 1
        event = delivery.event
        try:
            address = self._egress.pin(lane.url)
        except EgressBlockedError:
            self.state[(lane.endpoint, event.msg_id)] = State.DEAD
            self.attempts.append(
                Attempt(
                    lane.endpoint,
                    event.msg_id,
                    number,
                    self.now,
                    self.now,
                    None,
                    "blocked",
                    delivery.replay,
                )
            )
            return
        timestamp = EPOCH + int(self.now)
        headers = {
            "webhook-id": event.msg_id,
            "webhook-timestamp": str(timestamp),
            "webhook-signature": signature_header(
                lane.secrets, event.msg_id, timestamp, event.body
            ),
        }
        response = self._transport(
            Request(lane.endpoint, event.msg_id, number, address, headers, event.body)
        )
        timed_out = response.latency > self.cfg.timeout_s
        duration = self.cfg.timeout_s if timed_out else response.latency
        lane.in_flight += 1
        tenant.in_flight += 1
        self._free -= 1
        self._replay_in_flight += delivery.replay
        status = None if timed_out else response.status
        done = _Completion(lane, tenant, delivery, number, self.now, status, response.retry_after)
        self._schedule(self.now + duration, _DONE, done)

    def _complete(self, done: _Completion) -> None:
        lane, delivery, status = done.lane, done.delivery, done.status
        key = (lane.endpoint, delivery.event.msg_id)
        lane.in_flight -= 1
        done.tenant.in_flight -= 1
        self._free += 1
        self._replay_in_flight -= delivery.replay
        delivery.attempts = done.number
        ok = status is not None and 200 <= status < 300
        gone = status == 410
        result = "delivered" if ok else "gone" if gone else "failed"
        if ok:
            self.state[key] = State.DELIVERED
            self.delivered_at[key] = self.now
            lane.fails = 0
            lane.state = Breaker.CLOSED
            lane.cooldown = self.cfg.breaker_cooldown_s
        elif gone:
            self.state[key] = State.DEAD
            lane.disabled = True
        else:
            self._on_failure(lane, delivery, done)
            if self.state[key] is State.DEAD:
                result = "exhausted"
        self.attempts.append(
            Attempt(
                lane.endpoint,
                delivery.event.msg_id,
                done.number,
                done.start,
                self.now,
                status,
                result,
                delivery.replay,
            )
        )

    def _on_failure(self, lane: Lane, delivery: Delivery, done: _Completion) -> None:
        cfg = self.cfg
        lane.fails += 1
        if lane.state is Breaker.HALF_OPEN:
            lane.cooldown = min(lane.cooldown * 2, cfg.breaker_cooldown_max_s)
            self._open(lane)
        elif lane.fails >= cfg.breaker_threshold:
            self._open(lane)
        if done.number >= len(cfg.schedule):
            self.state[(lane.endpoint, delivery.event.msg_id)] = State.DEAD
            return
        delay = cfg.schedule[done.number] * (1.0 - cfg.jitter * self._rng())
        if done.retry_after is not None:
            delay = max(delay, min(done.retry_after, cfg.max_retry_after_s))
        self._enqueue(lane, delivery, self.now + delay)

    def _open(self, lane: Lane) -> None:
        lane.state = Breaker.OPEN
        lane.open_until = self.now + lane.cooldown
        self._schedule(lane.open_until, _WAKE, lane)


@dataclass(slots=True)
class _Completion:
    lane: Lane
    tenant: Tenant
    delivery: Delivery
    number: int
    start: float
    status: int | None
    retry_after: float | None


def simulate_shared_fifo(
    events: Sequence[Event],
    latency: Callable[[Event], float],
    workers: int,
    timeout_s: float,
) -> dict[str, float]:
    """Baseline: one shared FIFO and one worker pool, so a slow tenant holds every worker."""
    free_at = [0.0] * workers
    heapq.heapify(free_at)
    finished: dict[str, float] = {}
    for event in sorted(events, key=lambda e: e.created):
        start = max(event.created, heapq.heappop(free_at))
        end = start + min(latency(event), timeout_s)
        heapq.heappush(free_at, end)
        finished[f"{event.endpoint}/{event.msg_id}"] = end
    return finished


def inflight_required(rate_per_s: float, mean_latency_s: float) -> float:
    """Little's law: concurrent requests L = arrival rate x mean time in system."""
    return rate_per_s * mean_latency_s


def mean_latency(slow_fraction: float, healthy_s: float, slow_s: float) -> float:
    return (1.0 - slow_fraction) * healthy_s + slow_fraction * slow_s
