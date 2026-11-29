"""Strangler Fig routing proxy with per-client telemetry, dual-read, codemod, and cutover gate.

Everything is deterministic and in-process: upstreams are ``httpx.AsyncClient`` objects that the
caller wires to ASGI apps, and every time source is an injected clock.
"""

from __future__ import annotations

import ast
import asyncio
import hashlib
import json
from collections import Counter
from collections.abc import Awaitable, Callable, Mapping, MutableMapping
from dataclasses import dataclass, field
from datetime import UTC, datetime
from email.utils import format_datetime
from enum import StrEnum
from typing import TYPE_CHECKING, Any, Final, cast

if TYPE_CHECKING:
    import httpx

OTHER_CLIENT: Final = "__other__"
UNKNOWN_CLIENT: Final = "unknown"
BUCKETS: Final = 10_000
SAFE_METHODS: Final = frozenset({"GET", "HEAD", "OPTIONS"})
HOP_BY_HOP: Final = frozenset(
    {
        "connection",
        "keep-alive",
        "proxy-authenticate",
        "proxy-authorization",
        "te",
        "trailer",
        "transfer-encoding",
        "upgrade",
        "content-length",
        "content-encoding",
        "host",
    }
)

type Scope = MutableMapping[str, Any]
type Message = MutableMapping[str, Any]
type Receive = Callable[[], Awaitable[Message]]
type Send = Callable[[Message], Awaitable[None]]
type Clock = Callable[[], float]


class Stage(StrEnum):
    """Where one route is in its strangler life cycle."""

    LEGACY = "legacy"
    DUAL_READ = "dual_read"
    CANARY = "canary"
    NEW = "new"
    RETIRED = "retired"


@dataclass(frozen=True, slots=True)
class Route:
    """One migrated resource: a v1 prefix, its v2 prefix, and the rollout state."""

    name: str
    legacy_prefix: str
    new_prefix: str
    stage: Stage = Stage.LEGACY
    canary_bp: int = 0
    to_legacy_shape: Callable[[Any], Any] | None = None
    deprecated_at: datetime | None = None
    sunset_at: datetime | None = None
    ignore_paths: frozenset[str] = frozenset()


def bucket(client: str, route: str, salt: str = "") -> int:
    """Map a client to a stable bucket in ``[0, BUCKETS)``; the route name decorrelates routes."""
    digest = hashlib.sha256(f"{salt}|{route}|{client}".encode()).digest()
    return int.from_bytes(digest[:8], "big") % BUCKETS


def identify_client(headers: Mapping[str, str]) -> str:
    """Prefer an explicit ``x-client-id`` header, then the first User-Agent product token."""
    explicit = headers.get("x-client-id", "").strip()
    if explicit:
        return explicit
    agent = headers.get("user-agent", "").strip()
    if agent:
        return agent.split()[0].split("/")[0] or UNKNOWN_CLIENT
    return UNKNOWN_CLIENT


class UsageTelemetry:
    """Per-client, per-route, per-version call counters with a hard cardinality cap."""

    def __init__(self, clock: Clock, max_clients: int = 100) -> None:
        self._clock = clock
        self._max_clients = max_clients
        self._known: set[str] = set()
        self.calls: Counter[tuple[str, str, str]] = Counter()
        self.last_seen: dict[tuple[str, str, str], float] = {}

    def label(self, client: str) -> str:
        """Return the metric label for a client, folding the tail into ``__other__``."""
        if client in self._known:
            return client
        if len(self._known) < self._max_clients:
            self._known.add(client)
            return client
        return OTHER_CLIENT

    def record(self, client: str, route: str, version: str) -> None:
        key = (self.label(client), route, version)
        self.calls[key] += 1
        self.last_seen[key] = self._clock()

    def legacy_clients(self, route: str, since: float | None = None) -> dict[str, int]:
        """Clients that still called the ``v1`` surface, optionally only since a timestamp."""
        out: dict[str, int] = {}
        for (client, r, version), count in self.calls.items():
            if r != route or version != "v1":
                continue
            if since is not None and self.last_seen[(client, r, version)] < since:
                continue
            out[client] = count
        return out

    def series_count(self) -> int:
        return len(self.calls)


def _as_dict(value: object) -> dict[str, Any] | None:
    return cast("dict[str, Any]", value) if isinstance(value, dict) else None


def _as_list(value: object) -> list[object] | None:
    return cast("list[object]", value) if isinstance(value, list) else None


def diff_json(
    legacy: object, new: object, ignore: frozenset[str] = frozenset(), path: str = "$"
) -> list[str]:
    """Return the JSON paths where two documents differ; ``True`` never equals ``1``."""
    if path in ignore:
        return []
    if isinstance(legacy, bool) or isinstance(new, bool):
        return [] if legacy is new else [path]
    left, right = _as_dict(legacy), _as_dict(new)
    if left is not None and right is not None:
        paths: list[str] = []
        for key in sorted(set(left) | set(right)):
            child = f"{path}.{key}"
            if child in ignore:
                continue
            if key not in left or key not in right:
                paths.append(child)
            else:
                paths.extend(diff_json(left[key], right[key], ignore, child))
        return paths
    items_l, items_r = _as_list(legacy), _as_list(new)
    if items_l is not None and items_r is not None:
        if len(items_l) != len(items_r):
            return [f"{path}.length"]
        out: list[str] = []
        for i, (a, b) in enumerate(zip(items_l, items_r, strict=True)):
            out.extend(diff_json(a, b, ignore, f"{path}[{i}]"))
        return out
    if isinstance(legacy, (int, float)) and isinstance(new, (int, float)):
        return [] if legacy == new else [path]
    return [] if _same_scalar(legacy, new) else [path]


def _same_scalar(a: object, b: object) -> bool:
    return type(a) is type(b) and a == b


@dataclass(slots=True)
class DualReadStats:
    """Shadow comparison counters; ``noise_*`` compares legacy against itself (Diffy style)."""

    samples: int = 0
    mismatches: int = 0
    candidate_errors: int = 0
    noise_samples: int = 0
    noise_mismatches: int = 0
    by_path: Counter[str] = field(default_factory=lambda: Counter[str]())

    def excess_rate(self) -> float:
        """Candidate mismatch rate minus the legacy-vs-legacy noise rate, floored at zero."""
        if self.samples == 0:
            return 1.0
        raw = self.mismatches / self.samples
        noise = self.noise_mismatches / self.noise_samples if self.noise_samples else 0.0
        return max(0.0, raw - noise)

    def ready(self, min_samples: int, max_excess: float = 0.0) -> bool:
        return (
            self.samples >= min_samples
            and self.candidate_errors == 0
            and self.excess_rate() <= max_excess
        )


def cutover_blockers(
    route: Route,
    telemetry: UsageTelemetry,
    stats: DualReadStats,
    now: float,
    quiet_seconds: float,
    min_samples: int,
) -> list[str]:
    """Reasons the legacy surface cannot be retired yet; an empty list means safe to cut over."""
    reasons: list[str] = []
    if route.stage is not Stage.NEW:
        reasons.append(f"stage is {route.stage.value}, not new")
    if not stats.ready(min_samples):
        reasons.append(
            f"dual-read not clean: samples={stats.samples} excess={stats.excess_rate():.4f}"
            f" errors={stats.candidate_errors}"
        )
    recent = telemetry.legacy_clients(route.name, since=now - quiet_seconds)
    for client in sorted(recent):
        reasons.append(f"client {client} called v1 in the last {quiet_seconds:g}s")
    return reasons


def _http_date(moment: datetime) -> str:
    return format_datetime(moment.astimezone(UTC), usegmt=True)


def _problem_gone(route: Route) -> bytes:
    return json.dumps(
        {
            "type": "about:blank",
            "title": "Gone",
            "status": 410,
            "detail": f"The v1 {route.name} API was retired; use {route.new_prefix}.",
        }
    ).encode()


class StranglerProxy:
    """ASGI facade that routes by stage, sticky bucket, and client, and records telemetry."""

    def __init__(
        self,
        routes: list[Route],
        legacy: httpx.AsyncClient,
        new: httpx.AsyncClient,
        telemetry: UsageTelemetry,
        *,
        salt: str = "",
        max_body: int = 1_048_576,
        shadow_timeout: float = 2.0,
        noise_baseline: bool = True,
    ) -> None:
        self._routes = {r.name: r for r in routes}
        self._legacy = legacy
        self._new = new
        self.telemetry = telemetry
        self.stats: dict[str, DualReadStats] = {r.name: DualReadStats() for r in routes}
        self._salt = salt
        self.max_body = max_body
        self._shadow_timeout = shadow_timeout
        self._noise = noise_baseline
        self._background: set[asyncio.Task[None]] = set()

    def set_route(self, route: Route) -> None:
        """Replace a route's configuration; the flip is one dictionary assignment."""
        self._routes[route.name] = route

    async def drain(self) -> None:
        """Wait for in-flight shadow comparisons (tests and graceful shutdown)."""
        while self._background:
            await asyncio.gather(*list(self._background), return_exceptions=True)

    def _match(self, path: str) -> tuple[Route, str] | None:
        for route in self._routes.values():
            for version, prefix in (("v1", route.legacy_prefix), ("v2", route.new_prefix)):
                if path == prefix or path.startswith(prefix + "/"):
                    return route, version
        return None

    def pick(self, route: Route, version: str, client: str) -> str:
        """Return ``legacy``, ``new``, or ``gone`` for one request."""
        if version == "v2":
            return "new"
        if route.stage is Stage.RETIRED:
            return "gone"
        if route.stage is Stage.NEW:
            return "new"
        if route.stage is Stage.CANARY and bucket(client, route.name, self._salt) < route.canary_bp:
            return "new"
        return "legacy"

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            raise RuntimeError("StranglerProxy handles only http scopes")
        path: str = scope["path"]
        method: str = scope["method"]
        headers = {k.decode("latin-1").lower(): v.decode("latin-1") for k, v in scope["headers"]}
        match = self._match(path)
        if match is None:
            await self._respond(send, 404, [], b'{"title":"Not Found"}')
            return
        route, version = match
        client = identify_client(headers)
        self.telemetry.record(client, route.name, version)
        target = self.pick(route, version, client)
        if target == "gone":
            await self._respond(send, 410, [(b"cache-control", b"no-store")], _problem_gone(route))
            return
        body = await self._read_body(receive)
        if body is None:
            await self._respond(send, 413, [], b'{"title":"Payload Too Large"}')
            return
        query = scope.get("query_string", b"")
        dropped = HOP_BY_HOP | _connection_options(headers.get("connection", ""))
        fwd = {k: v for k, v in headers.items() if k not in dropped}
        fwd["via"] = ", ".join(x for x in (headers.get("via"), "1.1 strangler") if x)
        if target == "new" and version == "v1":
            upstream_path = route.new_prefix + path[len(route.legacy_prefix) :]
        else:
            upstream_path = path
        client_http = self._new if target == "new" else self._legacy
        response = await client_http.request(
            method, upstream_path, params=query.decode() or None, headers=fwd, content=body
        )
        payload = response.content
        if target == "new" and version == "v1" and route.to_legacy_shape is not None:
            payload = _adapt(payload, route.to_legacy_shape)
        resp_dropped = HOP_BY_HOP | _connection_options(response.headers.get("connection", ""))
        out = [
            (k.encode("latin-1"), v.encode("latin-1"))
            for k, v in response.headers.items()
            if k.lower() not in resp_dropped
        ]
        out.append((b"via", b"1.1 strangler"))
        out.append((b"x-upstream-version", b"v2" if target == "new" else b"v1"))
        if version == "v1" and route.deprecated_at is not None:
            out.append((b"deprecation", f"@{int(route.deprecated_at.timestamp())}".encode()))
        if version == "v1" and route.sunset_at is not None:
            out.append((b"sunset", _http_date(route.sunset_at).encode()))
        await self._respond(send, response.status_code, out, payload)
        if (
            route.stage is Stage.DUAL_READ
            and version == "v1"
            and target == "legacy"
            and method in SAFE_METHODS
            and response.status_code < 500
        ):
            task = asyncio.create_task(
                self._shadow(
                    route, method, upstream_path, query, fwd, response.status_code, payload
                )
            )
            self._background.add(task)
            task.add_done_callback(self._background.discard)

    async def _shadow(
        self,
        route: Route,
        method: str,
        legacy_path: str,
        query: bytes,
        headers: dict[str, str],
        legacy_status: int,
        legacy_payload: bytes,
    ) -> None:
        stats = self.stats[route.name]
        new_path = route.new_prefix + legacy_path[len(route.legacy_prefix) :]
        params = query.decode() or None
        try:
            async with asyncio.timeout(self._shadow_timeout):
                cand = await self._new.request(method, new_path, params=params, headers=headers)
                twin = await self._legacy.request(
                    method, legacy_path, params=params, headers=headers
                )
        except Exception:
            stats.candidate_errors += 1
            return
        shaped = cand.content
        if route.to_legacy_shape is not None:
            shaped = _adapt(shaped, route.to_legacy_shape)
        stats.samples += 1
        diffs = _compare(
            legacy_status, legacy_payload, cand.status_code, shaped, route.ignore_paths
        )
        if diffs:
            stats.mismatches += 1
            stats.by_path.update(diffs)
        if self._noise:
            stats.noise_samples += 1
            if _compare(
                legacy_status, legacy_payload, twin.status_code, twin.content, route.ignore_paths
            ):
                stats.noise_mismatches += 1

    async def _read_body(self, receive: Receive) -> bytes | None:
        chunks: list[bytes] = []
        total = 0
        while True:
            message = await receive()
            if message["type"] != "http.request":
                return b""
            chunk: bytes = message.get("body", b"")
            total += len(chunk)
            if total > self.max_body:
                return None
            chunks.append(chunk)
            if not message.get("more_body", False):
                return b"".join(chunks)

    @staticmethod
    async def _respond(
        send: Send, status: int, headers: list[tuple[bytes, bytes]], body: bytes
    ) -> None:
        names = {k for k, _ in headers}
        out = list(headers)
        if b"content-type" not in names:
            ctype = b"application/problem+json" if status >= 400 else b"application/json"
            out.append((b"content-type", ctype))
        out.append((b"content-length", str(len(body)).encode()))
        await send({"type": "http.response.start", "status": status, "headers": out})
        await send({"type": "http.response.body", "body": body})


def _connection_options(value: str) -> frozenset[str]:
    """Header names nominated by ``Connection``, which an intermediary must remove."""
    return frozenset(t.strip().lower() for t in value.split(",") if t.strip())


def _adapt(payload: bytes, shape: Callable[[Any], Any]) -> bytes:
    try:
        return json.dumps(shape(json.loads(payload))).encode()
    except ValueError:
        return payload


def _compare(
    status_a: int, body_a: bytes, status_b: int, body_b: bytes, ignore: frozenset[str]
) -> list[str]:
    if status_a != status_b:
        return ["$status"]
    try:
        return diff_json(json.loads(body_a), json.loads(body_b), ignore)
    except ValueError:
        return [] if body_a == body_b else ["$body"]


@dataclass(frozen=True, slots=True)
class CodemodResult:
    """Rewritten source plus the string literals the codemod refused to touch."""

    source: str
    rewritten: int
    manual: tuple[int, ...]


def migrate_source(source: str, legacy_prefix: str, new_prefix: str) -> CodemodResult:
    """Rewrite string literals that start with ``legacy_prefix``, preserving every comment.

    ``ast`` columns are UTF-8 byte offsets, so edits splice into the encoded bytes of each line.
    A bare string statement (a docstring) is skipped; a literal whose raw text does not contain
    the prefix (implicit concatenation, escapes) is reported in ``manual`` by line number.
    """
    tree = ast.parse(source)
    docstrings = {
        id(node.value)
        for node in ast.walk(tree)
        if isinstance(node, ast.Expr) and isinstance(node.value, ast.Constant)
    }
    lines = source.splitlines(keepends=True)
    encoded = [line.encode() for line in lines]
    edits: list[tuple[int, int, int, bytes]] = []
    manual: list[int] = []
    for node in ast.walk(tree):
        if not (isinstance(node, ast.Constant) and isinstance(node.value, str)):
            continue
        if id(node) in docstrings or not node.value.startswith(legacy_prefix):
            continue
        if node.end_lineno != node.lineno or node.end_col_offset is None:
            manual.append(node.lineno)
            continue
        raw = encoded[node.lineno - 1][node.col_offset : node.end_col_offset]
        needle = legacy_prefix.encode()
        index = raw.find(needle)
        if index < 0:
            manual.append(node.lineno)
            continue
        start = node.col_offset + index
        edits.append((node.lineno - 1, start, start + len(needle), new_prefix.encode()))
    for row, start, end, repl in sorted(edits, reverse=True):
        encoded[row] = encoded[row][:start] + repl + encoded[row][end:]
    return CodemodResult(b"".join(encoded).decode(), len(edits), tuple(sorted(set(manual))))
