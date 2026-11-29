"""Webhook Fan-Out Dispatcher, Slowloris Egress Starvation, and Connect-Time SSRF Defense.

This module models:
1. Bounded IP parsing and CIDR validation across IPv4 and IPv6 special-purpose ranges
   (RFC 3927, RFC 4291, RFC 6890, RFC 6598, RFC 1918).
2. Connect-time SSRF socket guard defeating decimal/hex/octal representations,
   IPv4-mapped IPv6, DNS rebinding, and HTTP redirect chaining.
3. IMDSv1 vs IMDSv2 cloud metadata service emulation (PUT session token requirement,
   token TTL header, hop limit).
4. Naive vs Resilient Webhook Dispatchers:
   - Naive: shared single FIFO queue, unbounded tenant concurrency, naive regex/string
     validation, long timeouts, no circuit breaker (vulnerable to Slowloris self-DDoS
     and metadata exfiltration).
   - Resilient: per-tenant bulkheads, round-robin fair queuing across tenant queues
     (Deficit Round-Robin with unit job cost), one strict per-request deadline, circuit
     breaker with dead-letter queue, and connect-time IP pinning guard.
"""

from __future__ import annotations

import asyncio
import ipaddress
import re
import socket
import time
from collections import defaultdict, deque
from dataclasses import dataclass, field
from enum import Enum
from typing import Any, Protocol
from urllib.parse import urlsplit, urlunsplit

# ---------------------------------------------------------------------------
# 1. IP Validation and Special-Purpose CIDR Registries (RFC 6890, RFC 3927)
# ---------------------------------------------------------------------------

type IPAddress = ipaddress.IPv4Address | ipaddress.IPv6Address

# IPv4 Special-Purpose Address Registry (RFC 6890 Section 2.2.2)
BLOCKED_IPV4_SUBNETS: tuple[tuple[ipaddress.IPv4Network, str], ...] = (
    (ipaddress.IPv4Network("0.0.0.0/8"), "this-network (RFC 1122)"),
    (ipaddress.IPv4Network("10.0.0.0/8"), "private-use (RFC 1918)"),
    (ipaddress.IPv4Network("100.64.0.0/10"), "shared-address-space-cgnat (RFC 6598)"),
    (ipaddress.IPv4Network("127.0.0.0/8"), "loopback (RFC 1122)"),
    (ipaddress.IPv4Network("169.254.0.0/16"), "link-local-imds (RFC 3927)"),
    (ipaddress.IPv4Network("172.16.0.0/12"), "private-use (RFC 1918)"),
    (ipaddress.IPv4Network("192.0.0.0/24"), "ietf-protocol-assignments (RFC 6890)"),
    (ipaddress.IPv4Network("192.0.2.0/24"), "documentation-test-net-1 (RFC 5737)"),
    (ipaddress.IPv4Network("192.88.99.0/24"), "6to4-relay-anycast (RFC 3068)"),
    (ipaddress.IPv4Network("192.168.0.0/16"), "private-use (RFC 1918)"),
    (ipaddress.IPv4Network("198.18.0.0/15"), "benchmarking (RFC 2544)"),
    (ipaddress.IPv4Network("198.51.100.0/24"), "documentation-test-net-2 (RFC 5737)"),
    (ipaddress.IPv4Network("203.0.113.0/24"), "documentation-test-net-3 (RFC 5737)"),
    (ipaddress.IPv4Network("224.0.0.0/4"), "multicast (RFC 5771)"),
    (ipaddress.IPv4Network("240.0.0.0/4"), "reserved (RFC 1112)"),
    (ipaddress.IPv4Network("255.255.255.255/32"), "limited-broadcast (RFC 919)"),
)

# IPv6 Special-Purpose Address Registry (RFC 6890 Section 2.2.3, RFC 4291)
BLOCKED_IPV6_SUBNETS: tuple[tuple[ipaddress.IPv6Network, str], ...] = (
    (ipaddress.IPv6Network("::1/128"), "loopback (RFC 4291)"),
    (ipaddress.IPv6Network("::/128"), "unspecified (RFC 4291)"),
    (ipaddress.IPv6Network("::ffff:0:0/96"), "ipv4-mapped (RFC 4291)"),
    (ipaddress.IPv6Network("64:ff9b::/96"), "nat64-well-known (RFC 6052)"),
    (ipaddress.IPv6Network("100::/64"), "discard-only (RFC 6666)"),
    (ipaddress.IPv6Network("2001:db8::/32"), "documentation (RFC 3849)"),
    (ipaddress.IPv6Network("fc00::/7"), "unique-local (RFC 4193)"),
    (ipaddress.IPv6Network("fe80::/10"), "link-local (RFC 4291)"),
    (ipaddress.IPv6Network("fec0::/10"), "site-local-deprecated (RFC 3879)"),
    (ipaddress.IPv6Network("ff00::/8"), "multicast (RFC 4291)"),
)


def parse_canonical_ip(raw: str) -> IPAddress:
    """Parse raw IP string into an IPAddress, handling integer/octal/hex notations."""
    cleaned = raw.strip().strip("[]")

    # Try standard ipaddress parsing first (handles dotted-decimal and IPv6)
    try:
        return ipaddress.ip_address(cleaned)
    except ValueError:
        pass

    # Check for pure integer decimal format (e.g., 2852039166 for 169.254.169.254)
    if cleaned.isdigit():
        val = int(cleaned)
        if 0 <= val <= 0xFFFFFFFF:
            return ipaddress.IPv4Address(val)

    # Check for hexadecimal notation (e.g., 0xa9fea9fe)
    if cleaned.lower().startswith("0x"):
        try:
            val = int(cleaned, 16)
            if 0 <= val <= 0xFFFFFFFF:
                return ipaddress.IPv4Address(val)
        except ValueError:
            pass

    # Check for POSIX inet_aton octal/mixed formats (e.g. 0251.0376.0251.0376)
    try:
        packed = socket.inet_aton(cleaned)
        return ipaddress.IPv4Address(packed)
    except (OSError, ValueError):
        pass

    raise ValueError(f"Invalid IP address literal: {raw!r}")


def unwrap_ipv4_mapped(addr: IPAddress) -> IPAddress:
    """Unwrap IPv4-mapped IPv6 address (::ffff:x.x.x.x) to its underlying IPv4 address."""
    if isinstance(addr, ipaddress.IPv6Address):
        if addr.ipv4_mapped is not None:
            return addr.ipv4_mapped
        # Also handle 64:ff9b::/96 NAT64 prefix
        if addr in ipaddress.IPv6Network("64:ff9b::/96"):
            return ipaddress.IPv4Address(int(addr) & 0xFFFFFFFF)
    return addr


def check_ip_allowed(addr: IPAddress) -> tuple[bool, str | None]:
    """Check if address is public and routable, returning (allowed, reason_if_blocked)."""
    target = unwrap_ipv4_mapped(addr)

    if isinstance(target, ipaddress.IPv4Address):
        for v4_subnet, reason in BLOCKED_IPV4_SUBNETS:
            if target in v4_subnet:
                return False, f"IPv4 blocked: {reason} ({target} in {v4_subnet})"
        return True, None
    else:
        for v6_subnet, v6_reason in BLOCKED_IPV6_SUBNETS:
            if target in v6_subnet:
                return False, f"IPv6 blocked: {v6_reason} ({target} in {v6_subnet})"
        return True, None


# ---------------------------------------------------------------------------
# 2. DNS Resolver Interface and DNS Rebinding Simulation
# ---------------------------------------------------------------------------


class DNSResolver(Protocol):
    """Protocol for hostname-to-IP resolution."""

    def resolve(self, host: str) -> list[str]: ...


class ScriptedDNSResolver:
    """Deterministic DNS resolver that can simulate DNS rebinding attacks.

    Allows providing a sequence of IP answers for a given hostname, simulating
    a low-TTL or 0-TTL authoritative DNS server returning public IP on lookup #1
    and private/metadata IP on lookup #2.
    """

    def __init__(self, records: dict[str, list[str]] | None = None) -> None:
        self._records: dict[str, deque[str]] = {}
        if records:
            for host, ips in records.items():
                self._records[host] = deque(ips)

    def set_records(self, host: str, ips: list[str]) -> None:
        self._records[host] = deque(ips)

    def resolve(self, host: str) -> list[str]:
        # If host is already an IP literal, return as-is
        try:
            parse_canonical_ip(host)
            return [host]
        except ValueError:
            pass

        if self._records.get(host):
            # Pop left or peek if only one
            if len(self._records[host]) > 1:
                answer = self._records[host].popleft()
            else:
                answer = self._records[host][0]
            return [answer]
        raise socket.gaierror(f"Name or service not known: {host}")


# ---------------------------------------------------------------------------
# 3. Connect-Time Socket Guard
# ---------------------------------------------------------------------------


class SSRFSecurityError(Exception):
    """Raised when an outbound HTTP request targets a forbidden IP address or CIDR."""


class ConnectTimeSSRFGuard:
    """Connect-time guard that prevents SSRF by validating resolved IP literals.

    Guarantees:
    1. Resolves host name and parses answers into canonical IPAddress objects.
    2. Rejects if ANY resolved address is in blocked IPv4/IPv6 CIDR ranges.
    3. Pins the validated IP literal for the socket connection to defeat DNS rebinding.
    4. Returns the original hostname so the caller can send it as the Host header
       (and, on a real TLS dial, as the SNI server name).
    """

    def __init__(self, resolver: DNSResolver) -> None:
        self.resolver = resolver

    def sanitize_and_pin_target(self, url: str) -> tuple[str, str, str]:
        """Validate URL host and return (pinned_target_url, original_hostname, pinned_ip).

        Raises SSRFSecurityError if the destination resolves to a private or link-local IP.
        """
        parts = urlsplit(url)
        if parts.scheme not in ("http", "https"):
            raise SSRFSecurityError(f"Unsupported URI scheme: {parts.scheme!r}")

        host = parts.hostname
        if not host:
            raise SSRFSecurityError("Missing hostname in webhook URL")

        # Resolve host
        resolved_ips = self.resolver.resolve(host)
        if not resolved_ips:
            raise SSRFSecurityError(f"DNS resolution returned 0 addresses for {host}")

        # Check every resolved address against CIDR registries
        vetted_ips: list[IPAddress] = []
        for raw_ip in resolved_ips:
            try:
                ip_obj = parse_canonical_ip(raw_ip)
            except ValueError as e:
                raise SSRFSecurityError(f"Invalid resolved IP address {raw_ip!r}: {e}") from e

            allowed, reason = check_ip_allowed(ip_obj)
            if not allowed:
                raise SSRFSecurityError(f"SSRF blocked: host {host!r} resolves to {reason}")
            vetted_ips.append(ip_obj)

        pinned_ip_str = str(vetted_ips[0])
        # Format for URL authority
        is_v6 = isinstance(vetted_ips[0], ipaddress.IPv6Address)
        pinned_netloc = f"[{pinned_ip_str}]" if is_v6 else pinned_ip_str
        if parts.port:
            pinned_netloc = f"{pinned_netloc}:{parts.port}"

        # Reconstruct URL with pinned IP
        pinned_url = urlunsplit(
            (parts.scheme, pinned_netloc, parts.path, parts.query, parts.fragment)
        )
        return pinned_url, host, pinned_ip_str


# ---------------------------------------------------------------------------
# 4. Cloud Metadata Service (AWS IMDSv1 vs IMDSv2) Simulation
# ---------------------------------------------------------------------------


@dataclass
class IMDSEnvironment:
    """Emulates Cloud Instance Metadata Service (IMDS) at 169.254.169.254."""

    imds_v1_enabled: bool = True
    imds_v2_enabled: bool = True
    hop_limit: int = 1
    role_name: str = "production-worker-role"
    sts_credentials: dict[str, str] = field(
        default_factory=lambda: {
            "Code": "Success",
            "Type": "AWS-HMAC",
            "AccessKeyId": "ASIAIOSFODNN7EXAMPLE",
            "SecretAccessKey": "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
            "Token": "AQoDYXdzEJr1EXAMPLETOKEN...",
            "Expiration": "2026-11-27T04:00:00Z",
        }
    )
    _active_tokens: dict[str, float] = field(default_factory=dict[str, float])

    def handle_request(
        self,
        method: str,
        path: str,
        headers: dict[str, str],
        traversed_hops: int = 1,
    ) -> tuple[int, dict[str, str], str]:
        """Process IMDS request and return (status_code, headers, body)."""
        # Hop limit enforcement (AWS IMDSv2 packet TTL)
        if traversed_hops > self.hop_limit:
            return 403, {"Content-Type": "text/plain"}, "Request exceeded IMDS hop limit"

        # 1. IMDSv2 Token Issuance: PUT /latest/api/token
        if path == "/latest/api/token":
            if not self.imds_v2_enabled:
                return 403, {"Content-Type": "text/plain"}, "IMDSv2 is disabled"
            if method != "PUT":
                return 405, {"Content-Type": "text/plain"}, "Method Not Allowed"

            ttl_header = headers.get("x-aws-ec2-metadata-token-ttl-seconds")
            if not ttl_header or not ttl_header.isdigit():
                return 400, {"Content-Type": "text/plain"}, "Missing or invalid token TTL header"

            ttl_val = int(ttl_header)
            if ttl_val < 1 or ttl_val > 21600:
                return 400, {"Content-Type": "text/plain"}, "TTL must be between 1 and 21600"

            token_val = f"AQAAAH_SESSION_TOKEN_{len(self._active_tokens) + 1}"
            self._active_tokens[token_val] = time.monotonic() + ttl_val
            return 200, {"Content-Type": "text/plain"}, token_val

        # 2. Metadata Retrieval: GET /latest/meta-data/...
        if path.startswith("/latest/meta-data/"):
            # Check for IMDSv2 token
            token = headers.get("x-aws-ec2-metadata-token")
            is_authenticated_v2 = bool(
                token
                and token in self._active_tokens
                and time.monotonic() <= self._active_tokens[token]
            )

            # If v2 authenticated, allow
            if is_authenticated_v2:
                return self._serve_metadata(path)

            # If v1 allowed and no token, serve v1
            if self.imds_v1_enabled:
                return self._serve_metadata(path)

            # IMDSv1 is disabled and no valid IMDSv2 token provided
            return 401, {"Content-Type": "text/plain"}, "Unauthorized: IMDSv2 token required"

        return 404, {"Content-Type": "text/plain"}, "Not Found"

    def _serve_metadata(self, path: str) -> tuple[int, dict[str, str], str]:
        if path == "/latest/meta-data/iam/security-credentials/":
            return 200, {"Content-Type": "text/plain"}, self.role_name
        if path == f"/latest/meta-data/iam/security-credentials/{self.role_name}":
            import json

            return 200, {"Content-Type": "application/json"}, json.dumps(self.sts_credentials)
        return 200, {"Content-Type": "text/plain"}, f"metadata-for-{path}"


# ---------------------------------------------------------------------------
# 5. Simulated Network Backend for Hermetic Testing
# ---------------------------------------------------------------------------


@dataclass
class SimulatedResponse:
    status_code: int
    headers: dict[str, str] = field(default_factory=dict[str, str])
    body: str = ""
    delay_seconds: float = 0.0


class SimulatedNetwork:
    """Deterministic in-memory network router mapping (ip, port, path) to responses."""

    def __init__(self, imds: IMDSEnvironment | None = None) -> None:
        self.imds = imds or IMDSEnvironment()
        self.endpoints: dict[tuple[str, int, str], SimulatedResponse] = {}
        self.dial_history: list[tuple[str, int]] = []

    def register_endpoint(
        self,
        ip: str,
        port: int,
        path: str,
        response: SimulatedResponse,
    ) -> None:
        self.endpoints[(ip, port, path)] = response

    async def execute_request(
        self,
        ip: str,
        port: int,
        method: str,
        path: str,
        headers: dict[str, str],
        traversed_hops: int = 1,
    ) -> tuple[int, dict[str, str], str]:
        self.dial_history.append((ip, port))

        # Check if targeting IMDS link-local address (handles integer/hex/octal encodings)
        try:
            canonical = unwrap_ipv4_mapped(parse_canonical_ip(ip))
            if canonical == ipaddress.IPv4Address("169.254.169.254") and port == 80:
                return self.imds.handle_request(method, path, headers, traversed_hops)
        except ValueError:
            pass

        key = (ip, port, path)
        if key in self.endpoints:
            resp = self.endpoints[key]
            if resp.delay_seconds > 0:
                await asyncio.sleep(resp.delay_seconds)
            return resp.status_code, resp.headers, resp.body

        return 404, {"Content-Type": "text/plain"}, f"No simulated route for {ip}:{port}{path}"


# ---------------------------------------------------------------------------
# 6. Webhook Delivery Models & Circuit Breaker
# ---------------------------------------------------------------------------


class CircuitState(Enum):
    CLOSED = "CLOSED"
    OPEN = "OPEN"
    HALF_OPEN = "HALF_OPEN"


@dataclass
class CircuitBreaker:
    """Per-endpoint circuit breaker guarding against retry storms and slow downstreams."""

    failure_threshold: int = 3
    cooldown_seconds: float = 1.0
    consecutive_failures: int = 0
    state: CircuitState = CircuitState.CLOSED
    last_failure_time: float = 0.0

    def record_success(self) -> None:
        self.consecutive_failures = 0
        self.state = CircuitState.CLOSED

    def record_failure(self) -> None:
        self.consecutive_failures += 1
        self.last_failure_time = time.monotonic()
        if self.consecutive_failures >= self.failure_threshold:
            self.state = CircuitState.OPEN

    def allow_request(self) -> bool:
        if self.state == CircuitState.CLOSED:
            return True
        if self.state == CircuitState.OPEN:
            if time.monotonic() - self.last_failure_time >= self.cooldown_seconds:
                self.state = CircuitState.HALF_OPEN
                return True
            return False
        # HALF_OPEN
        return True


@dataclass
class WebhookJob:
    job_id: str
    tenant_id: str
    target_url: str
    payload: dict[str, Any]
    headers: dict[str, str] = field(default_factory=dict[str, str])
    enqueued_at: float = field(default_factory=time.monotonic)
    attempts: int = 0


@dataclass
class DeliveryResult:
    job_id: str
    tenant_id: str
    success: bool
    status_code: int
    latency_ms: float
    error: str | None = None
    body: str = ""


# ---------------------------------------------------------------------------
# 7. Naive Webhook Dispatcher (The Vulnerable Baseline)
# ---------------------------------------------------------------------------


class NaiveWebhookDispatcher:
    """Vulnerable webhook dispatcher.

    Flaws:
    1. Single shared FIFO queue with global concurrency limit (no per-tenant bulkhead).
    2. Naive regex/substring IP blacklist easily bypassed by decimal, hex, or DNS rebinding.
    3. Missing or excessively long request timeouts (vulnerable to Slowloris starvation).
    4. Automatically follows redirects without connect-time re-validation.
    5. No circuit breaking: continuously retries failing endpoints, saturating workers.
    """

    def __init__(
        self,
        network: SimulatedNetwork,
        resolver: DNSResolver,
        worker_count: int = 4,
        timeout_seconds: float = 10.0,
    ) -> None:
        self.network = network
        self.resolver = resolver
        self.worker_count = worker_count
        self.timeout_seconds = timeout_seconds
        self.queue: asyncio.Queue[WebhookJob] = asyncio.Queue()
        self.results: list[DeliveryResult] = []
        self._running = False
        self._workers: list[asyncio.Task[None]] = []

    def naive_url_check(self, url: str) -> bool:
        """Naive blacklist check: fails on decimal, hex, IPv6-mapped, and DNS rebinding."""
        lowered = url.lower()
        # Vulnerable regex check: looks only for explicit dotted literals
        forbidden_patterns = [
            r"127\.0\.0\.1",
            r"localhost",
            r"169\.254\.169\.254",
            r"10\.\d+\.\d+\.\d+",
            r"192\.168\.\d+\.\d+",
        ]
        return all(not re.search(pattern, lowered) for pattern in forbidden_patterns)

    async def enqueue(self, job: WebhookJob) -> None:
        await self.queue.put(job)

    async def start(self) -> None:
        self._running = True
        for _ in range(self.worker_count):
            self._workers.append(asyncio.create_task(self._worker_loop()))

    async def stop(self) -> None:
        self._running = False
        for w in self._workers:
            w.cancel()
        await asyncio.gather(*self._workers, return_exceptions=True)
        self._workers.clear()

    async def _worker_loop(self) -> None:
        while self._running:
            try:
                job = await self.queue.get()
            except asyncio.CancelledError:
                break

            start_t = time.monotonic()
            # Naive pre-flight check
            if not self.naive_url_check(job.target_url):
                self.results.append(
                    DeliveryResult(
                        job_id=job.job_id,
                        tenant_id=job.tenant_id,
                        success=False,
                        status_code=400,
                        latency_ms=(time.monotonic() - start_t) * 1000,
                        error="Blocked by naive URL filter",
                    )
                )
                self.queue.task_done()
                continue

            # Execute with naive timeout
            try:
                parts = urlsplit(job.target_url)
                resolved = self.resolver.resolve(parts.hostname or "")
                dest_ip = resolved[0]
                port = parts.port or (443 if parts.scheme == "https" else 80)
                path = parts.path or "/"

                # Simulate request execution
                async with asyncio.timeout(self.timeout_seconds):
                    status, headers, body = await self.network.execute_request(
                        ip=dest_ip,
                        port=port,
                        method="POST",
                        path=path,
                        headers=job.headers,
                    )

                    # Naive automatic redirect following
                    if status in (301, 302, 307) and "location" in headers:
                        redirect_url = headers["location"]
                        redir_parts = urlsplit(redirect_url)
                        redir_resolved = self.resolver.resolve(redir_parts.hostname or "")
                        status, headers, body = await self.network.execute_request(
                            ip=redir_resolved[0],
                            port=redir_parts.port or 80,
                            method="GET",
                            path=redir_parts.path or "/",
                            headers={},
                        )

                success = 200 <= status < 300
                self.results.append(
                    DeliveryResult(
                        job_id=job.job_id,
                        tenant_id=job.tenant_id,
                        success=success,
                        status_code=status,
                        latency_ms=(time.monotonic() - start_t) * 1000,
                        body=body,
                    )
                )
            except TimeoutError:
                self.results.append(
                    DeliveryResult(
                        job_id=job.job_id,
                        tenant_id=job.tenant_id,
                        success=False,
                        status_code=504,
                        latency_ms=(time.monotonic() - start_t) * 1000,
                        error="Gateway Timeout (Slowloris)",
                    )
                )
            except Exception as e:
                self.results.append(
                    DeliveryResult(
                        job_id=job.job_id,
                        tenant_id=job.tenant_id,
                        success=False,
                        status_code=500,
                        latency_ms=(time.monotonic() - start_t) * 1000,
                        error=str(e),
                    )
                )
            finally:
                self.queue.task_done()


# ---------------------------------------------------------------------------
# 8. Resilient Webhook Dispatcher (The Hardened Architecture)
# ---------------------------------------------------------------------------


class ResilientWebhookDispatcher:
    """Production-grade hardened webhook dispatcher.

    Mitigations:
    1. Per-tenant bulkheads: Bounded concurrency slots per tenant, preventing one
       misbehaving tenant from starving global worker pools.
    2. Fair queuing: separate queue per tenant, served in round-robin order (Deficit
       Round-Robin with every job costing one unit and a quantum of one).
    3. Connect-time IP Pinning Guard: Resolves DNS once, validates against blocked
       special-purpose CIDRs (RFC 3927, RFC 6890), and pins IP literal.
    4. Strict deadline: one asyncio.timeout around each simulated request (default 50 ms).
    5. Circuit Breaker: Automatically sheds load and trips to OPEN after consecutive
       failures, diverting poisoned jobs to Dead-Letter Queue (DLQ).
    6. Refuses unvetted redirects: Does not blindly follow 3xx locations.
    """

    def __init__(
        self,
        network: SimulatedNetwork,
        resolver: DNSResolver,
        global_worker_count: int = 4,
        max_tenant_concurrency: int = 1,
        connect_timeout_seconds: float = 0.05,
        circuit_failure_threshold: int = 3,
        circuit_cooldown_seconds: float = 0.5,
    ) -> None:
        self.network = network
        self.guard = ConnectTimeSSRFGuard(resolver)
        self.global_worker_count = global_worker_count
        self.max_tenant_concurrency = max_tenant_concurrency
        self.connect_timeout_seconds = connect_timeout_seconds

        # Queues and concurrency tracking
        self.tenant_queues: dict[str, deque[WebhookJob]] = defaultdict(deque)
        self.tenant_in_flight: dict[str, int] = defaultdict(int)
        self._tenant_order: deque[str] = deque()
        self.circuit_breakers: dict[str, CircuitBreaker] = defaultdict(
            lambda: CircuitBreaker(
                failure_threshold=circuit_failure_threshold,
                cooldown_seconds=circuit_cooldown_seconds,
            )
        )

        self.dlq: list[WebhookJob] = []
        self.results: list[DeliveryResult] = []
        self._running = False
        self._workers: list[asyncio.Task[None]] = []
        self._work_available = asyncio.Event()

    async def enqueue(self, job: WebhookJob) -> None:
        """Enqueue job into tenant-partitioned queue."""
        cb = self.circuit_breakers[job.target_url]
        if not cb.allow_request():
            # Circuit breaker OPEN: fast-shed to DLQ without waiting in worker queue
            self.dlq.append(job)
            self.results.append(
                DeliveryResult(
                    job_id=job.job_id,
                    tenant_id=job.tenant_id,
                    success=False,
                    status_code=503,
                    latency_ms=0.0,
                    error="Circuit breaker OPEN: endpoint paused",
                )
            )
            return

        if job.tenant_id not in self.tenant_queues:
            self._tenant_order.append(job.tenant_id)
        self.tenant_queues[job.tenant_id].append(job)
        self._work_available.set()

    async def start(self) -> None:
        self._running = True
        for _ in range(self.global_worker_count):
            self._workers.append(asyncio.create_task(self._worker_loop()))

    async def stop(self) -> None:
        self._running = False
        self._work_available.set()
        for w in self._workers:
            w.cancel()
        await asyncio.gather(*self._workers, return_exceptions=True)
        self._workers.clear()

    def _pick_next_job(self) -> WebhookJob | None:
        """Round-robin over tenants that have queued jobs and a free concurrency slot."""
        for _ in range(len(self._tenant_order)):
            tenant = self._tenant_order[0]
            self._tenant_order.rotate(-1)  # the next call starts after this tenant
            queue = self.tenant_queues[tenant]
            if queue and self.tenant_in_flight[tenant] < self.max_tenant_concurrency:
                self.tenant_in_flight[tenant] += 1
                return queue.popleft()
        return None

    async def _worker_loop(self) -> None:
        while self._running:
            job = self._pick_next_job()
            if job is None:
                self._work_available.clear()
                try:
                    await self._work_available.wait()
                except asyncio.CancelledError:
                    break
                continue

            # Process selected job under tenant bulkhead
            try:
                await self._process_job(job)
            finally:
                self.tenant_in_flight[job.tenant_id] -= 1
                if any(self.tenant_queues.values()):
                    self._work_available.set()

    async def _process_job(self, job: WebhookJob) -> None:
        start_t = time.monotonic()
        cb = self.circuit_breakers[job.target_url]
        if not cb.allow_request():
            self.dlq.append(job)
            self.results.append(
                DeliveryResult(
                    job_id=job.job_id,
                    tenant_id=job.tenant_id,
                    success=False,
                    status_code=503,
                    latency_ms=0.0,
                    error="Circuit breaker OPEN: endpoint paused",
                )
            )
            return

        # 1. SSRF Check: Connect-time DNS resolution and CIDR validation
        try:
            pinned_url, host, pinned_ip = self.guard.sanitize_and_pin_target(job.target_url)
        except SSRFSecurityError as e:
            # Fatal security error: never retry, reject immediately
            self.results.append(
                DeliveryResult(
                    job_id=job.job_id,
                    tenant_id=job.tenant_id,
                    success=False,
                    status_code=403,
                    latency_ms=(time.monotonic() - start_t) * 1000,
                    error=f"ConnectTimeGuard rejected: {e}",
                )
            )
            return

        # 2. Network delivery with strict timeout
        parts = urlsplit(pinned_url)
        port = parts.port or 80
        path = parts.path or "/"

        headers = dict(job.headers)
        headers["Host"] = host  # Preserve original Host for virtual hosting

        try:
            async with asyncio.timeout(self.connect_timeout_seconds):
                status, _resp_headers, body = await self.network.execute_request(
                    ip=pinned_ip,
                    port=port,
                    method="POST",
                    path=path,
                    headers=headers,
                )

            # Refuse unvetted redirects: treat 3xx as non-fatal delivery failure or inspect
            if 300 <= status < 400:
                cb.record_failure()
                self.results.append(
                    DeliveryResult(
                        job_id=job.job_id,
                        tenant_id=job.tenant_id,
                        success=False,
                        status_code=status,
                        latency_ms=(time.monotonic() - start_t) * 1000,
                        error="Webhook refused redirect following (RFC 9110)",
                    )
                )
                return

            if 200 <= status < 300:
                cb.record_success()
                self.results.append(
                    DeliveryResult(
                        job_id=job.job_id,
                        tenant_id=job.tenant_id,
                        success=True,
                        status_code=status,
                        latency_ms=(time.monotonic() - start_t) * 1000,
                        body=body,
                    )
                )
            else:
                cb.record_failure()
                self.results.append(
                    DeliveryResult(
                        job_id=job.job_id,
                        tenant_id=job.tenant_id,
                        success=False,
                        status_code=status,
                        latency_ms=(time.monotonic() - start_t) * 1000,
                        error=f"HTTP {status}",
                    )
                )

        except TimeoutError:
            cb.record_failure()
            self.results.append(
                DeliveryResult(
                    job_id=job.job_id,
                    tenant_id=job.tenant_id,
                    success=False,
                    status_code=504,
                    latency_ms=(time.monotonic() - start_t) * 1000,
                    error="Timeout exceeded (Strict Egress Deadline)",
                )
            )
        except Exception as e:
            cb.record_failure()
            self.results.append(
                DeliveryResult(
                    job_id=job.job_id,
                    tenant_id=job.tenant_id,
                    success=False,
                    status_code=500,
                    latency_ms=(time.monotonic() - start_t) * 1000,
                    error=str(e),
                )
            )
