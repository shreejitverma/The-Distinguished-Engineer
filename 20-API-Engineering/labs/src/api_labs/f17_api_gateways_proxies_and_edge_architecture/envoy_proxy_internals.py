"""Deterministic model of the Envoy v1.40.2 request path.

This is a model of decisions read in the Envoy v1.40.2 source, not Envoy itself: no socket,
no thread, no clock, no xDS.
It covers the listener filter chain descent, the terminal-filter rule, HTTP filter ordering,
virtual host and route selection, the router's decision order, upstream circuit-breaker
admission, and a bootstrap checker built on the documented defaults and edge guidance.
Each function names the Envoy symbol it mirrors; the note lists what is left out.
"""

from __future__ import annotations

import ipaddress
from dataclasses import dataclass, field
from enum import Enum
from typing import TYPE_CHECKING, Literal

if TYPE_CHECKING:
    from collections.abc import Callable, Sequence

KIB = 1024
MIB = 1024 * 1024

# Defaults read in Envoy v1.40.2 (api/ protos and source/ at that tag).
DEFAULT_ROUTE_TIMEOUT_S = 15.0  # route_components.proto, RouteAction.timeout
DEFAULT_STREAM_IDLE_TIMEOUT_S = 300.0  # http_connection_manager.proto, stream_idle_timeout
DEFAULT_CONN_IDLE_TIMEOUT_S = 3600.0  # protocol.proto, HttpProtocolOptions.idle_timeout
DEFAULT_DRAIN_TIMEOUT_S = 5.0  # http_connection_manager.proto, drain_timeout
DEFAULT_DELAYED_CLOSE_TIMEOUT_S = 1.0  # config.cc, delayed_close_timeout default 1000 ms
DEFAULT_CONNECT_TIMEOUT_S = 5.0  # cluster.proto, connect_timeout
DEFAULT_LISTENER_FILTERS_TIMEOUT_S = 15.0  # listener_impl.cc, listener_filters_timeout 15000 ms
DEFAULT_BUFFER_LIMIT_BYTES = 1 * MIB  # listener.proto and cluster.proto
DEFAULT_H2_MAX_CONCURRENT_STREAMS = 1024  # protocol.proto, Http2ProtocolOptions
DEFAULT_H2_STREAM_WINDOW = 16 * MIB
DEFAULT_H2_CONNECTION_WINDOW = 24 * MIB

NETWORK_TERMINAL = frozenset(
    {"envoy.filters.network.http_connection_manager", "envoy.filters.network.tcp_proxy"}
)
HTTP_TERMINAL = frozenset({"envoy.filters.http.router"})
HCM_NAME = "envoy.filters.network.http_connection_manager"

# Router-honoured request headers that Envoy strips from non-internal requests
# (conn_manager_utility.cc, cleanInternalHeaders); names as documented in router_filter.rst.
UNTRUSTED_REQUEST_HEADERS = (
    "x-envoy-upstream-rq-timeout-ms",
    "x-envoy-upstream-rq-per-try-timeout-ms",
    "x-envoy-max-retries",
    "x-envoy-retry-on",
    "x-envoy-retry-grpc-on",
    "x-envoy-expected-rq-timeout-ms",
)


class ConfigError(ValueError):
    """A configuration Envoy would reject when it is loaded."""


# ---------------------------------------------------------------------------------------------
# 1. Listener: filter chain selection (filter_chain_manager_impl.cc, findFilterChain)
# ---------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class ConnectionAttrs:
    """What the kernel and the listener filters know about an accepted connection."""

    destination_ip: str
    destination_port: int
    server_name: str = ""
    transport_protocol: str = "raw_buffer"
    application_protocols: tuple[str, ...] = ()


@dataclass(frozen=True)
class FilterChainMatch:
    """The first five criteria of FilterChainMatch; source criteria are not modelled."""

    destination_port: int | None = None
    prefix_ranges: tuple[str, ...] = ()
    server_names: tuple[str, ...] = ()
    transport_protocol: str = ""
    application_protocols: tuple[str, ...] = ()


@dataclass(frozen=True)
class FilterChain:
    name: str
    match: FilterChainMatch
    network_filters: tuple[str, ...]


type _Net = ipaddress.IPv4Network | ipaddress.IPv6Network
type _Addr = ipaddress.IPv4Address | ipaddress.IPv6Address


@dataclass(frozen=True)
class _Row:
    port: int
    net: _Net | None
    server_name: str
    transport: str
    alpn: str
    chain: FilterChain

    @property
    def key(self) -> tuple[int, str, str, str, str]:
        return (self.port, str(self.net), self.server_name, self.transport, self.alpn)

    @property
    def prefix_len(self) -> int:
        return 0 if self.net is None else self.net.prefixlen


def _contains(net: _Net, ip: _Addr) -> bool:
    return net.version == ip.version and int(net.network_address) <= int(ip) <= int(
        net.broadcast_address
    )


def validate_terminal_filters(
    names: Sequence[str], terminal: frozenset[str], chain_type: str
) -> None:
    """Terminal filters must be last and the last filter must be terminal.

    Mirrors Config::Utility::validateTerminalFilters (source/common/config/utility.cc), which
    rejects both directions with distinct messages.
    """
    for index, name in enumerate(names):
        is_last = index == len(names) - 1
        if name in terminal and not is_last:
            raise ConfigError(
                f"Error: terminal filter named {name} of type {name} must be the "
                f"last filter in a {chain_type} filter chain."
            )
        if name not in terminal and is_last:
            raise ConfigError(
                f"Error: non-terminal filter named {name} of type {name} is the "
                f"last filter in a {chain_type} filter chain."
            )


def _sni_candidates(server_name: str) -> list[str]:
    """Exact name, then each wildcard suffix from most to least specific, then no name."""
    out = [server_name]
    pos = server_name.find(".", 1)
    while pos != -1 and pos < len(server_name) - 1:
        out.append(server_name[pos:])
        pos = server_name.find(".", pos + 1)
    out.append("")
    return out


class AcceptOutcome(Enum):
    ACCEPTED = "accepted"
    NO_FILTER_CHAIN_MATCH = "no_filter_chain_match"
    NO_FILTERS = "no_filters"


class FilterChainIndex:
    """The match index of one listener, built the way FilterChainManagerImpl builds it."""

    def __init__(
        self, chains: Sequence[FilterChain], default_chain: FilterChain | None = None
    ) -> None:
        self.default_chain = default_chain
        self._rows: list[_Row] = []
        seen_matches: dict[FilterChainMatch, str] = {}
        for chain in chains:
            validate_terminal_filters(chain.network_filters, NETWORK_TERMINAL, "network")
            if chain.match in seen_matches:
                raise ConfigError(
                    f"filter chain '{chain.name}' has the same matching rules defined as "
                    f"'{seen_matches[chain.match]}'"
                )
            seen_matches[chain.match] = chain.name
            self._add(chain)
        if default_chain is not None:
            validate_terminal_filters(default_chain.network_filters, NETWORK_TERMINAL, "network")

    def _add(self, chain: FilterChain) -> None:
        match = chain.match
        names: list[str] = []
        for name in match.server_names:
            if "*" in name and not name.startswith("*."):
                raise ConfigError('partial wildcards are not supported in "server_names"')
            lowered = name.lower()
            names.append(lowered[1:] if lowered.startswith("*.") else lowered)
        nets: list[_Net | None] = (
            [ipaddress.ip_network(cidr, strict=False) for cidr in match.prefix_ranges]
            if match.prefix_ranges
            else [None]
        )
        for net in nets:
            for server_name in names or [""]:
                for alpn in match.application_protocols or ("",):
                    row = _Row(
                        match.destination_port or 0,
                        net,
                        server_name,
                        match.transport_protocol,
                        alpn,
                        chain,
                    )
                    if any(existing.key == row.key for existing in self._rows):
                        raise ConfigError("multiple filter chains with overlapping matching rules")
                    self._rows.append(row)

    def find(self, conn: ConnectionAttrs) -> FilterChain | None:
        """Descend port, destination IP, server name, transport, ALPN, without backtracking."""
        ports = {row.port for row in self._rows}
        if conn.destination_port in ports:
            found = self._descend([r for r in self._rows if r.port == conn.destination_port], conn)
            # A specific-port bucket that fails deeper falls to the default chain, never to
            # the catch-all port 0 bucket (findFilterChain comment).
            return found if found is not None else self.default_chain
        if 0 in ports:
            found = self._descend([r for r in self._rows if r.port == 0], conn)
            return found if found is not None else self.default_chain
        return self.default_chain

    @staticmethod
    def _descend(rows: list[_Row], conn: ConnectionAttrs) -> FilterChain | None:
        ip = ipaddress.ip_address(conn.destination_ip)
        covering = [r for r in rows if r.net is None or _contains(r.net, ip)]
        if not covering:
            return None
        best = max(r.prefix_len for r in covering)
        rows = [r for r in covering if r.prefix_len == best]

        names = {r.server_name for r in rows}
        sni = next((c for c in _sni_candidates(conn.server_name.lower()) if c in names), None)
        if sni is None:
            return None
        rows = [r for r in rows if r.server_name == sni]

        transports = {r.transport for r in rows}
        transport = (
            conn.transport_protocol
            if conn.transport_protocol in transports
            else ("" if "" in transports else None)
        )
        if transport is None:
            return None
        rows = [r for r in rows if r.transport == transport]

        alpns = {r.alpn for r in rows}
        chosen = next(
            (p for p in conn.application_protocols if p in alpns), "" if "" in alpns else None
        )
        if chosen is None:
            return None
        rows = [r for r in rows if r.alpn == chosen]
        return rows[0].chain


@dataclass
class Listener:
    """Accept path: select a chain, close on no match or on an empty chain."""

    index: FilterChainIndex
    stats: dict[str, int] = field(default_factory=lambda: {"no_filter_chain_match": 0})

    def accept(self, conn: ConnectionAttrs) -> tuple[AcceptOutcome, FilterChain | None]:
        chain = self.index.find(conn)
        if chain is None:
            self.stats["no_filter_chain_match"] += 1
            return AcceptOutcome.NO_FILTER_CHAIN_MATCH, None
        if not chain.network_filters:
            return AcceptOutcome.NO_FILTERS, chain
        return AcceptOutcome.ACCEPTED, chain


# ---------------------------------------------------------------------------------------------
# 2. HCM: HTTP filter chain (filter_manager.cc, FilterManager::decodeHeaders, encodeHeaders)
# ---------------------------------------------------------------------------------------------


class Status(Enum):
    CONTINUE = "continue"
    STOP_ITERATION = "stop_iteration"


@dataclass(frozen=True)
class LocalReply:
    status: int
    body: str = ""
    details: str = ""


type Decision = Status | LocalReply


@dataclass
class Request:
    method: str
    host: str | None
    path: str
    headers: dict[str, str] = field(default_factory=dict[str, str])


@dataclass
class Response:
    status: int
    headers: dict[str, str] = field(default_factory=dict[str, str])
    body: str = ""
    flags: str = "-"
    details: str = ""


@dataclass(frozen=True)
class HttpFilter:
    name: str
    decode: Callable[[Request], Decision] | None = None
    encode: Callable[[Response], None] | None = None


def run_http_chain(
    filters: Sequence[HttpFilter],
    request: Request,
    router: Callable[[Request], Response],
) -> tuple[Response | None, list[str]]:
    """Decoders in configured order, encoders in reverse, router last.

    A local reply stops decoding and runs through the whole encoder chain from its start, as
    commonEncodePrefix(nullptr, ...) does; `STOP_ITERATION` parks the request with no response.
    """
    trace: list[str] = []
    response: Response | None = None
    for http_filter in filters:
        if http_filter.decode is None:
            continue
        trace.append(f"decode:{http_filter.name}")
        decision = http_filter.decode(request)
        if isinstance(decision, LocalReply):
            response = Response(decision.status, body=decision.body, details=decision.details)
            break
        if decision is Status.STOP_ITERATION:
            return None, trace
    if response is None:
        trace.append("decode:envoy.filters.http.router")
        response = router(request)
    for http_filter in reversed(filters):
        if http_filter.encode is not None:
            trace.append(f"encode:{http_filter.name}")
            http_filter.encode(response)
    return response, trace


# ---------------------------------------------------------------------------------------------
# 3. Routes (config_impl.cc, RouteMatcher::findVirtualHost, VirtualHostImpl::getRouteFromEntries)
# ---------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class Route:
    cluster: str = ""
    prefix: str | None = None
    path: str | None = None
    timeout_s: float = DEFAULT_ROUTE_TIMEOUT_S
    direct_status: int | None = None
    cluster_not_found_status: int = 503

    def matches(self, request_path: str) -> bool:
        bare = request_path.split("?", 1)[0]
        if self.path is not None:
            return bare == self.path
        return self.prefix is not None and bare.startswith(self.prefix)


@dataclass(frozen=True)
class VirtualHost:
    name: str
    domains: tuple[str, ...]
    routes: tuple[Route, ...]


def _strip_port(host: str) -> str:
    if host.startswith("["):
        end = host.find("]")
        return host if end == -1 else host[: end + 1]
    head, sep, tail = host.rpartition(":")
    return head if sep and tail.isdigit() and ":" not in head else host


class RouteTable:
    def __init__(
        self,
        vhosts: Sequence[VirtualHost],
        *,
        ignore_port_in_host_matching: bool = False,
        known_clusters: frozenset[str] | None = None,
        name: str = "route_config",
    ) -> None:
        self.ignore_port = ignore_port_in_host_matching
        self._exact: dict[str, VirtualHost] = {}
        self._suffix: dict[str, VirtualHost] = {}
        self._prefix: dict[str, VirtualHost] = {}
        self._default: VirtualHost | None = None
        for vhost in vhosts:
            for raw in vhost.domains:
                domain = raw.lower()
                if domain == "*":
                    if self._default is not None:
                        raise ConfigError(
                            f"Only a single wildcard domain is permitted in route {name}"
                        )
                    self._default = vhost
                    continue
                if domain.startswith("*"):
                    table, key = self._suffix, domain[1:]
                elif domain.endswith("*"):
                    table, key = self._prefix, domain[:-1]
                else:
                    table, key = self._exact, domain
                if key in table:
                    raise ConfigError(
                        f"Only unique values for domains are permitted. "
                        f"Duplicate entry of domain {domain} in route {name}"
                    )
                table[key] = vhost
            if known_clusters is not None:
                for route in vhost.routes:
                    if route.cluster and route.cluster not in known_clusters:
                        raise ConfigError(
                            f"route to unknown cluster '{route.cluster}' in virtual host "
                            f"'{vhost.name}' (validate_clusters)"
                        )

    def find_virtual_host(self, host: str | None) -> VirtualHost | None:
        """Exact, then longest suffix wildcard, then longest prefix wildcard, then `*`."""
        if host is None:
            return None
        value = (_strip_port(host) if self.ignore_port else host).lower()
        if value in self._exact:
            return self._exact[value]
        for key in sorted(self._suffix, key=len, reverse=True):
            if len(key) < len(value) and value.endswith(key):
                return self._suffix[key]
        for key in sorted(self._prefix, key=len, reverse=True):
            if len(key) < len(value) and value.startswith(key):
                return self._prefix[key]
        return self._default

    def find_route(self, request: Request) -> Route | None:
        vhost = self.find_virtual_host(request.host)
        if vhost is None:
            return None
        for route in vhost.routes:
            if route.matches(request.path):
                return route
        return None


# ---------------------------------------------------------------------------------------------
# 4. Upstream cluster: circuit breakers and the connection pool
#    (conn_pool_base.cc, newStreamImpl, attachStreamToClient, tryCreateNewConnections)
# ---------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class Thresholds:
    max_connections: int = 1024
    max_pending_requests: int = 1024
    max_requests: int = 1024
    max_retries: int = 3


@dataclass(frozen=True)
class ClusterConfig:
    name: str
    connect_timeout_s: float = DEFAULT_CONNECT_TIMEOUT_S
    thresholds: Thresholds = field(default_factory=Thresholds)
    http2: bool = False
    max_concurrent_streams: int = DEFAULT_H2_MAX_CONCURRENT_STREAMS


class StreamOutcome(Enum):
    ATTACHED = "attached"
    PENDING = "pending"
    OVERFLOW_PENDING = "overflow_pending"
    OVERFLOW_REQUESTS = "overflow_requests"


@dataclass
class _Conn:
    ready: bool = False
    active: int = 0


class UpstreamPool:
    """One connection pool for one host, with cluster-wide breaker limits.

    `auto_connect` completes a connect as soon as it is created; turn it off to observe
    queueing while a connect is in flight.
    """

    def __init__(self, config: ClusterConfig, *, auto_connect: bool = True) -> None:
        self.config = config
        self.auto_connect = auto_connect
        self.conns: list[_Conn] = []
        self.pending = 0
        self.active_requests = 0
        self.stats: dict[str, int] = {
            "upstream_cx_total": 0,
            "upstream_cx_overflow": 0,
            "upstream_rq_pending_overflow": 0,
            "upstream_rq_active_overflow": 0,
        }

    @property
    def streams_per_connection(self) -> int:
        return self.config.max_concurrent_streams if self.config.http2 else 1

    def _free_conn(self) -> _Conn | None:
        for conn in self.conns:
            if conn.ready and conn.active < self.streams_per_connection:
                return conn
        return None

    def _attach(self, conn: _Conn) -> bool:
        if self.active_requests >= self.config.thresholds.max_requests:
            self.stats["upstream_rq_active_overflow"] += 1
            return False
        conn.active += 1
        self.active_requests += 1
        return True

    def _drain_pending(self) -> list[StreamOutcome]:
        results: list[StreamOutcome] = []
        while self.pending > 0:
            conn = self._free_conn()
            if conn is None:
                break
            self.pending -= 1
            results.append(
                StreamOutcome.ATTACHED if self._attach(conn) else StreamOutcome.OVERFLOW_REQUESTS
            )
        return results

    def _maybe_create_connection(self) -> None:
        connecting_capacity = sum(self.streams_per_connection for c in self.conns if not c.ready)
        if self.pending <= connecting_capacity:
            return
        can_create = len(self.conns) < self.config.thresholds.max_connections
        if not can_create:
            self.stats["upstream_cx_overflow"] += 1
        # A host with no connection at all always gets one, so queued streams can drain.
        if can_create or not self.conns:
            self.conns.append(_Conn())
            self.stats["upstream_cx_total"] += 1

    def new_stream(self) -> StreamOutcome:
        conn = self._free_conn()
        if conn is not None:
            return StreamOutcome.ATTACHED if self._attach(conn) else StreamOutcome.OVERFLOW_REQUESTS
        if self.pending >= self.config.thresholds.max_pending_requests:
            self.stats["upstream_rq_pending_overflow"] += 1
            return StreamOutcome.OVERFLOW_PENDING
        self.pending += 1
        self._maybe_create_connection()
        if not self.auto_connect:
            return StreamOutcome.PENDING
        for new_conn in self.conns:
            new_conn.ready = True
        drained = self._drain_pending()
        return drained[-1] if drained and self.pending == 0 else StreamOutcome.PENDING

    def connection_established(self) -> list[StreamOutcome]:
        for conn in self.conns:
            if not conn.ready:
                conn.ready = True
                break
        return self._drain_pending()

    def finish_stream(self) -> list[StreamOutcome]:
        for conn in self.conns:
            if conn.active > 0:
                conn.active -= 1
                self.active_requests -= 1
                break
        return self._drain_pending()


# ---------------------------------------------------------------------------------------------
# 5. HCM request pipeline and router decision order
#    (conn_manager_impl.cc, ActiveStream::decodeHeaders; router.cc, Filter::decodeHeaders)
# ---------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class UpstreamScript:
    status: int = 200
    service_time_s: float = 0.0


@dataclass
class Cluster:
    config: ClusterConfig
    healthy_hosts: int = 1
    script: UpstreamScript = field(default_factory=UpstreamScript)
    pool: UpstreamPool = field(init=False)

    def __post_init__(self) -> None:
        self.pool = UpstreamPool(self.config)


@dataclass(frozen=True)
class ProxyResult:
    status: int | None
    flags: str
    details: str
    headers: dict[str, str]
    trace: tuple[str, ...]

    def access_log(self, request: Request) -> str:
        code = "-" if self.status is None else str(self.status)
        return f'"{request.method} {request.path}" {code} {self.flags} {self.details or "-"}'


@dataclass
class HttpConnectionManager:
    """The per-request pipeline after a connection has been given to the HCM."""

    routes: RouteTable
    http_filters: tuple[HttpFilter, ...]
    clusters: dict[str, Cluster]
    shed_load: bool = False
    trusted_peer: bool = False
    stats: dict[str, int] = field(default_factory=dict[str, int])

    def _bump(self, name: str) -> None:
        self.stats[name] = self.stats.get(name, 0) + 1

    def handle(self, request: Request) -> ProxyResult:
        # 1. Checks that run before any HTTP filter exists (decodeHeaders).
        if self.shed_load:
            return self._early(503, "Overload")
        if request.host is None:
            return self._early(400, "MissingHost")
        if not request.path:
            return self._early(404, "MissingPath")
        if not request.path.startswith("/"):
            self._bump("downstream_rq_non_relative_path")
            return self._early(404, "AbsolutePath")
        # 2. Header sanitation for requests that are not from a trusted internal peer.
        if not self.trusted_peer:
            for name in UNTRUSTED_REQUEST_HEADERS:
                request.headers.pop(name, None)
        # 3. Route is resolved and cached before the filters run; the router acts on it last.
        route = self.routes.find_route(request)

        def router(req: Request) -> Response:
            return self._router(req, route)

        response, trace = run_http_chain(self.http_filters, request, router)
        if response is None:
            return ProxyResult(None, "-", "", {}, tuple(trace))
        return ProxyResult(
            None if response.status == 0 else response.status,
            response.flags,
            response.details,
            response.headers,
            tuple(trace),
        )

    @staticmethod
    def _early(status: int, details: str) -> ProxyResult:
        return ProxyResult(status, "-", details, {}, ())

    def _router(self, request: Request, route: Route | None) -> Response:
        if route is None:
            return Response(404, flags="NR", details="RouteNotFound")
        if route.direct_status is not None:
            return Response(route.direct_status, details="DirectResponse")
        cluster = self.clusters.get(route.cluster)
        if cluster is None:
            return Response(route.cluster_not_found_status, flags="NC", details="ClusterNotFound")
        timeout = route.timeout_s
        override = request.headers.pop("x-envoy-upstream-rq-timeout-ms", None)
        if override is not None and override.isdigit():
            timeout = int(override) / 1000.0
        if cluster.healthy_hosts == 0:
            return Response(503, flags="UH", details="NoHealthyUpstream")
        outcome = cluster.pool.new_stream()
        if outcome in (StreamOutcome.OVERFLOW_PENDING, StreamOutcome.OVERFLOW_REQUESTS):
            return Response(
                503, {"x-envoy-overloaded": "true"}, flags="UO", details="UpstreamOverflow"
            )
        if outcome is StreamOutcome.PENDING:
            return Response(0, details="QueuedForConnection")
        try:
            if timeout > 0 and cluster.script.service_time_s > timeout:
                return Response(504, flags="UT", details="UpstreamRequestTimeout")
            return Response(cluster.script.status)
        finally:
            cluster.pool.finish_stream()


# ---------------------------------------------------------------------------------------------
# 6. Bootstrap checker: errors Envoy raises at load, and warnings from the edge guidance
# ---------------------------------------------------------------------------------------------

type JsonValue = bool | int | float | str | list[JsonValue] | dict[str, JsonValue] | None

LOOPBACK = frozenset({"127.0.0.1", "::1", "localhost"})
Severity = Literal["error", "warn", "info"]


@dataclass(frozen=True)
class Finding:
    severity: Severity
    rule: str
    where: str
    source: str


def _obj(value: JsonValue) -> dict[str, JsonValue]:
    return value if isinstance(value, dict) else {}


def _arr(value: JsonValue) -> list[JsonValue]:
    return value if isinstance(value, list) else []


def _str(value: JsonValue, default: str = "") -> str:
    return value if isinstance(value, str) else default


def _int(value: JsonValue, default: int) -> int:
    return default if isinstance(value, bool) or not isinstance(value, int) else value


def parse_duration_s(value: JsonValue, default: float) -> float:
    """Protobuf JSON durations: a number of seconds with an `s` suffix, for example `0.25s`."""
    if value is None:
        return default
    if isinstance(value, bool):
        raise ConfigError("a duration cannot be a boolean")
    if isinstance(value, int | float):
        return float(value)
    if isinstance(value, str) and value.endswith("s"):
        try:
            return float(value[:-1])
        except ValueError as exc:
            raise ConfigError(f"bad duration {value!r}") from exc
    raise ConfigError(f"bad duration {value!r}")


@dataclass(frozen=True)
class HcmTimeouts:
    request_timeout_s: float
    request_headers_timeout_s: float
    stream_idle_timeout_s: float
    idle_timeout_s: float
    drain_timeout_s: float
    delayed_close_timeout_s: float
    max_connection_duration_s: float


def resolve_hcm_timeouts(hcm: dict[str, JsonValue]) -> HcmTimeouts:
    """Apply the v1.40.2 defaults; a value of 0 means disabled, not default."""
    common = _obj(hcm.get("common_http_protocol_options"))
    return HcmTimeouts(
        request_timeout_s=parse_duration_s(hcm.get("request_timeout"), 0.0),
        request_headers_timeout_s=parse_duration_s(hcm.get("request_headers_timeout"), 0.0),
        stream_idle_timeout_s=parse_duration_s(
            hcm.get("stream_idle_timeout"), DEFAULT_STREAM_IDLE_TIMEOUT_S
        ),
        idle_timeout_s=parse_duration_s(common.get("idle_timeout"), DEFAULT_CONN_IDLE_TIMEOUT_S),
        drain_timeout_s=parse_duration_s(hcm.get("drain_timeout"), DEFAULT_DRAIN_TIMEOUT_S),
        delayed_close_timeout_s=parse_duration_s(
            hcm.get("delayed_close_timeout"), DEFAULT_DELAYED_CLOSE_TIMEOUT_S
        ),
        max_connection_duration_s=parse_duration_s(common.get("max_connection_duration"), 0.0),
    )


def effective_thresholds(cluster: dict[str, JsonValue]) -> Thresholds:
    """The first `DEFAULT`-priority entry wins (circuit_breaker.proto); unset fields default."""
    breakers = _obj(cluster.get("circuit_breakers"))
    for entry in _arr(breakers.get("thresholds")):
        item = _obj(entry)
        if _str(item.get("priority"), "DEFAULT") == "DEFAULT":
            base = Thresholds()
            return Thresholds(
                max_connections=_int(item.get("max_connections"), base.max_connections),
                max_pending_requests=_int(
                    item.get("max_pending_requests"), base.max_pending_requests
                ),
                max_requests=_int(item.get("max_requests"), base.max_requests),
                max_retries=_int(item.get("max_retries"), base.max_retries),
            )
    return Thresholds()


def _routes_from_config(route_config: dict[str, JsonValue]) -> list[VirtualHost]:
    vhosts: list[VirtualHost] = []
    for raw_vhost in _arr(route_config.get("virtual_hosts")):
        vhost = _obj(raw_vhost)
        routes: list[Route] = []
        for raw_route in _arr(vhost.get("routes")):
            route = _obj(raw_route)
            match = _obj(route.get("match"))
            action = _obj(route.get("route"))
            routes.append(
                Route(
                    cluster=_str(action.get("cluster")),
                    prefix=_str(match.get("prefix")) if "prefix" in match else None,
                    path=_str(match.get("path")) if "path" in match else None,
                    timeout_s=parse_duration_s(action.get("timeout"), DEFAULT_ROUTE_TIMEOUT_S),
                )
            )
        domains = tuple(_str(d) for d in _arr(vhost.get("domains")))
        vhosts.append(VirtualHost(_str(vhost.get("name")), domains, tuple(routes)))
    return vhosts


def _check_hcm(
    hcm: dict[str, JsonValue], clusters: frozenset[str], where: str, out: list[Finding]
) -> None:
    if not _str(hcm.get("stat_prefix")):
        out.append(Finding("error", "stat_prefix is required (min_len 1)", where, "hcm.proto"))
    filter_names = [_str(_obj(f).get("name")) for f in _arr(hcm.get("http_filters"))]
    try:
        validate_terminal_filters(filter_names, HTTP_TERMINAL, "http")
    except ConfigError as exc:
        out.append(Finding("error", str(exc), where, "config/utility.cc"))
    route_config = _obj(hcm.get("route_config"))
    routed_vhosts: list[VirtualHost] = []
    if route_config:
        try:
            # A static route_config validates cluster names by default (route.proto).
            routed_vhosts = _routes_from_config(route_config)
            RouteTable(routed_vhosts, known_clusters=clusters)
        except ConfigError as exc:
            out.append(Finding("error", str(exc), where, "route.proto, config_impl.cc"))
    timeouts = resolve_hcm_timeouts(hcm)
    edge = "best_practices/edge.rst"
    if hcm.get("use_remote_address") is not True:
        out.append(Finding("warn", "use_remote_address is not true", where, edge))
    if timeouts.request_timeout_s == 0:
        out.append(Finding("warn", "request_timeout is disabled (default)", where, edge))
    if timeouts.request_headers_timeout_s == 0:
        out.append(
            Finding(
                "info",
                "request_headers_timeout is disabled (default)",
                where,
                "faq/configuration/timeouts.rst",
            )
        )
    if timeouts.stream_idle_timeout_s == 0:
        out.append(Finding("warn", "stream_idle_timeout is explicitly disabled", where, edge))
    h2 = _obj(hcm.get("http2_protocol_options"))
    if _int(h2.get("max_concurrent_streams"), DEFAULT_H2_MAX_CONCURRENT_STREAMS) > 100:
        out.append(Finding("warn", "http2 max_concurrent_streams above 100", where, edge))
    if _int(h2.get("initial_stream_window_size"), DEFAULT_H2_STREAM_WINDOW) > 64 * KIB:
        out.append(Finding("warn", "http2 initial_stream_window_size above 64 KiB", where, edge))
    if _int(h2.get("initial_connection_window_size"), DEFAULT_H2_CONNECTION_WINDOW) > MIB:
        out.append(Finding("warn", "http2 initial_connection_window_size above 1 MiB", where, edge))
    common = _obj(hcm.get("common_http_protocol_options"))
    if _str(common.get("headers_with_underscores_action"), "ALLOW") != "REJECT_REQUEST":
        out.append(
            Finding("warn", "headers_with_underscores_action is not REJECT_REQUEST", where, edge)
        )
    if hcm.get("normalize_path") is not True or hcm.get("merge_slashes") is not True:
        out.append(
            Finding("warn", "normalize_path and merge_slashes are not both true", where, edge)
        )
    if _str(hcm.get("path_with_escaped_slashes_action"), "KEEP_UNCHANGED") == "KEEP_UNCHANGED":
        out.append(
            Finding("warn", "path_with_escaped_slashes_action keeps escaped slashes", where, edge)
        )
    for vhost in routed_vhosts:
        for route in vhost.routes:
            if route.timeout_s == 0:
                out.append(
                    Finding("info", "route timeout 0 disables the route timeout", where, edge)
                )


def check_bootstrap(cfg: JsonValue) -> list[Finding]:
    """Errors Envoy raises at load, plus warnings drawn from the edge best-practices page."""
    out: list[Finding] = []
    root = _obj(cfg)
    edge = "best_practices/edge.rst"
    admin = _obj(root.get("admin"))
    if admin:
        address = _str(_obj(_obj(admin.get("address")).get("socket_address")).get("address"))
        if address not in LOOPBACK:
            out.append(Finding("warn", "admin is not bound to loopback", "admin", edge))
    if "overload_manager" not in root:
        out.append(Finding("warn", "no overload_manager configured", "bootstrap", edge))
    static = _obj(root.get("static_resources"))
    raw_clusters = [_obj(c) for c in _arr(static.get("clusters"))]
    cluster_names = frozenset(_str(c.get("name")) for c in raw_clusters)
    for listener in (_obj(x) for x in _arr(static.get("listeners"))):
        lname = _str(listener.get("name"), "listener")
        limit = _int(listener.get("per_connection_buffer_limit_bytes"), DEFAULT_BUFFER_LIMIT_BYTES)
        if limit > 32 * KIB:
            out.append(Finding("warn", "listener buffer limit above 32 KiB", lname, edge))
        for chain in (_obj(x) for x in _arr(listener.get("filter_chains"))):
            names = [_str(_obj(f).get("name")) for f in _arr(chain.get("filters"))]
            try:
                validate_terminal_filters(names, NETWORK_TERMINAL, "network")
            except ConfigError as exc:
                out.append(Finding("error", str(exc), lname, "config/utility.cc"))
            for raw_filter in (_obj(x) for x in _arr(chain.get("filters"))):
                if _str(raw_filter.get("name")) == HCM_NAME:
                    _check_hcm(_obj(raw_filter.get("typed_config")), cluster_names, lname, out)
    for cluster in raw_clusters:
        cname = _str(cluster.get("name"), "cluster")
        if (
            _int(cluster.get("per_connection_buffer_limit_bytes"), DEFAULT_BUFFER_LIMIT_BYTES)
            > 32 * KIB
        ):
            out.append(Finding("warn", "cluster buffer limit above 32 KiB", cname, edge))
        if "circuit_breakers" not in cluster:
            out.append(
                Finding(
                    "info", "default circuit breakers in effect", cname, "circuit_breaker.proto"
                )
            )
    return out
