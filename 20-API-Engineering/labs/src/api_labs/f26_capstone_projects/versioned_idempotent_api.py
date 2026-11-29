"""Project 3: a date-versioned API with an idempotency middleware and retirement headers.

Three pure-ASGI layers wrap one handler that speaks only the newest (head) schema.
Outermost first: `RetirementLayer` -> `IdempotencyLayer` -> `VersionLayer` -> handler.

* `VersionLayer` resolves the caller's dated version, upgrades the request body to head,
  and downgrades the response body (success and error) back to the caller's version.
* `IdempotencyLayer` implements the draft-ietf-httpapi-idempotency-key-header-08 request
  contract plus a lease, a fencing epoch, and named recovery points.
* `RetirementLayer` adds RFC 9745 `Deprecation`, RFC 8594 `Sunset`, and `Link` headers from
  the policy of the version the response was rendered at, on every response including replays.

The version registry and the RFC 9651 / RFC 9745 / RFC 8594 codecs are reused from the
Versioning labs; everything here is the composition and the new state machine.
"""

from __future__ import annotations

import contextlib
import enum
import hashlib
import json
import uuid
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING, Any, Final, cast

from starlette.applications import Starlette
from starlette.responses import JSONResponse
from starlette.routing import Route

from api_labs.f07_versioning_evolution_and_api_guidelines.date_versioning import (
    Account,
    ApiVersion,
    Credential,
    JSONObject,
    VersionChange,
    VersioningError,
    VersionRegistry,
    header_values,
    select_version,
)
from api_labs.f07_versioning_evolution_and_api_guidelines.retirement_headers import (
    FieldParseError,
    RetirementPolicy,
    parse_sf_item,
)

if TYPE_CHECKING:
    import asyncio
    from collections.abc import Callable, Mapping

    from starlette.requests import Request
    from starlette.types import ASGIApp, Message, Receive, Scope, Send

type Clock = Callable[[], datetime]

VERSION_HEADER: Final = "Api-Version"
KEY_HEADER: Final = "Idempotency-Key"
REPLAYED_HEADER: Final = "Idempotent-Replayed"
MAX_KEY_LENGTH: Final = 255
MAX_BODY_BYTES: Final = 1 << 20
KEY_TTL: Final = timedelta(hours=24)
LEASE: Final = timedelta(seconds=30)
PROBLEM_BASE: Final = "https://api.example.test/problems/"
HEAD_PAYMENT_LIMIT: Final = 100_000


class ManualClock:
    """A deterministic clock the tests move by hand."""

    def __init__(self, start: datetime) -> None:
        self.now = start

    def __call__(self) -> datetime:
        return self.now

    def advance(self, delta: timedelta) -> None:
        self.now += delta


# --- Four dated versions of the `payment` resource -------------------------------------------


def _rename(obj: JSONObject, old: str, new: str) -> JSONObject:
    if old not in obj:
        return obj
    return {(new if key == old else key): value for key, value in obj.items()}


def _flatten_amount(obj: JSONObject) -> JSONObject:
    amount = obj.get("amount")
    if not isinstance(amount, dict):
        return obj
    nested = cast("JSONObject", amount)
    flat = {key: value for key, value in obj.items() if key != "amount"}
    return {**flat, "amount": nested.get("value"), "currency": nested.get("currency")}


def _nest_amount(params: JSONObject) -> JSONObject:
    amount = params.get("amount")
    if isinstance(amount, dict):
        return params
    rest = {key: value for key, value in params.items() if key not in ("amount", "currency")}
    nested: JSONObject = {"value": amount}
    if "currency" in params:
        nested["currency"] = params["currency"]
    return {**rest, "amount": nested} if "amount" in params else params


def _narrow_status(obj: JSONObject) -> JSONObject:
    if obj.get("status") == "requires_action":
        return {**obj, "status": "pending"}
    return obj


NEST_AMOUNT: Final = VersionChange(
    name="nest_amount",
    description="`amount` is an object `{value, currency}`; `currency` is no longer top level.",
    resource="payment",
    downgrade_response=_flatten_amount,
    upgrade_request=_nest_amount,
)
RENAME_SOURCE: Final = VersionChange(
    name="rename_source_to_payment_method",
    description="`source` is renamed to `payment_method`.",
    resource="payment",
    downgrade_response=lambda obj: _rename(obj, "payment_method", "source"),
    upgrade_request=lambda params: _rename(params, "source", "payment_method"),
)
WIDEN_STATUS: Final = VersionChange(
    name="widen_status",
    description="`status` gains `requires_action`; older versions see `pending` (lossy).",
    resource="payment",
    downgrade_response=_narrow_status,
)

VERSIONS: Final = ("2024-01-15", "2024-06-01", "2024-09-30", "2025-03-20")


def build_registry() -> VersionRegistry:
    return VersionRegistry(
        [
            (VERSIONS[0], []),
            (VERSIONS[1], [NEST_AMOUNT]),
            (VERSIONS[2], [RENAME_SOURCE]),
            (VERSIONS[3], [WIDEN_STATUS]),
        ]
    )


def build_policies() -> dict[str, RetirementPolicy]:
    """Two retired-or-retiring versions; the two newest carry no policy."""
    return {
        VERSIONS[0]: RetirementPolicy(
            deprecated_at=datetime(2025, 4, 1, tzinfo=UTC),
            sunset_at=datetime(2026, 1, 1, tzinfo=UTC),
            deprecation_doc="https://api.example.test/docs/deprecation",
            sunset_doc="https://api.example.test/docs/sunset",
        ),
        VERSIONS[1]: RetirementPolicy(
            deprecated_at=datetime(2025, 10, 1, tzinfo=UTC),
            sunset_at=datetime(2026, 4, 1, tzinfo=UTC),
            deprecation_doc="https://api.example.test/docs/deprecation",
        ),
    }


# --- HTTP helpers ----------------------------------------------------------------------------


@dataclass(frozen=True, slots=True)
class StoredResponse:
    status: int
    headers: tuple[tuple[bytes, bytes], ...]
    body: bytes


def problem_body(status: int, title: str, detail: str, slug: str) -> bytes:
    """RFC 9457 Section 3.1: `type`, `title`, `status`, `detail` as `application/problem+json`."""
    document = {"type": f"{PROBLEM_BASE}{slug}", "title": title, "status": status, "detail": detail}
    return json.dumps(document, separators=(",", ":")).encode("ascii")


def problem(status: int, title: str, detail: str, slug: str) -> StoredResponse:
    body = problem_body(status, title, detail, slug)
    headers = (
        (b"content-type", b"application/problem+json"),
        (b"content-length", str(len(body)).encode("ascii")),
    )
    return StoredResponse(status, headers, body)


async def send_stored(
    send: Send, response: StoredResponse, extra: tuple[bytes, bytes] | None = None
) -> None:
    headers = list(response.headers)
    if extra is not None:
        headers.append(extra)
    await send({"type": "http.response.start", "status": response.status, "headers": headers})
    await send({"type": "http.response.body", "body": response.body, "more_body": False})


class ClientGoneError(Exception):
    """The client disconnected before the request body was complete."""


async def read_body(receive: Receive, limit: int) -> bytes | None:
    """Buffer the request body; `None` means it exceeded `limit` bytes."""
    chunks: list[bytes] = []
    size = 0
    while True:
        message = await receive()
        if message["type"] == "http.disconnect":
            raise ClientGoneError
        chunk: bytes = message.get("body", b"")
        size += len(chunk)
        if size > limit:
            return None
        chunks.append(chunk)
        if not message.get("more_body", False):
            return b"".join(chunks)


def replay_receive(body: bytes, receive: Receive) -> Receive:
    """A `receive` that yields the buffered body once, then defers to the real one."""
    delivered = False

    async def inner() -> Message:
        nonlocal delivered
        if not delivered:
            delivered = True
            return {"type": "http.request", "body": body, "more_body": False}
        return await receive()

    return inner


@dataclass(slots=True)
class Captured:
    status: int = 0
    headers: list[tuple[bytes, bytes]] = field(default_factory=list[tuple[bytes, bytes]])
    chunks: list[bytes] = field(default_factory=list[bytes])

    @property
    def body(self) -> bytes:
        return b"".join(self.chunks)

    def header(self, name: str) -> str | None:
        wanted = name.lower().encode("latin-1")
        for key, value in self.headers:
            if key.lower() == wanted:
                return value.decode("latin-1")
        return None


def capturing(captured: Captured) -> Send:
    async def send(message: Message) -> None:
        if message["type"] == "http.response.start":
            captured.status = message["status"]
            captured.headers = list(message.get("headers", []))
        elif message["type"] == "http.response.body":
            captured.chunks.append(message.get("body", b""))

    return send


def canonical_fingerprint(
    method: str, path: str, query: bytes, version: str, content_type: str, body: bytes
) -> str:
    """Hash the request the client meant: JSON bodies are canonicalized, other bytes are not.

    Draft-08 Section 2.4 allows a checksum of the whole payload; hashing re-serialized JSON
    keeps a retry that merely re-spaced or re-ordered its keys from looking like a new request.
    """
    canonical = body
    if "json" in content_type.lower():
        try:
            canonical = json.dumps(
                json.loads(body), sort_keys=True, separators=(",", ":"), ensure_ascii=True
            ).encode("ascii")
        except ValueError:
            canonical = body
    digest = hashlib.sha256()
    for part in (method.upper().encode(), path.encode(), query, version.encode(), canonical):
        digest.update(len(part).to_bytes(8, "big"))
        digest.update(part)
    return digest.hexdigest()


def downstream_key(scope_id: str, key: str, step: str) -> str:
    """A stable key for a downstream call, so a resumed attempt repeats it exactly."""
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"urn:idem:{scope_id}:{key}:{step}"))


# --- The idempotency store: reservation, lease, fencing, recovery points ---------------------


class Phase(enum.StrEnum):
    STARTED = "STARTED"
    COMPLETED = "COMPLETED"


class FencedError(Exception):
    """A worker whose lease was taken over (or whose record is gone) tried to write."""


@dataclass(slots=True)
class Record:
    scope: str
    key: str
    fingerprint: str
    epoch: int
    lease_expires: datetime
    expires_at: datetime
    phase: Phase = Phase.STARTED
    checkpoints: dict[str, str] = field(default_factory=dict[str, str])
    response: StoredResponse | None = None


@dataclass(frozen=True, slots=True)
class Acquired:
    record: Record
    epoch: int
    resumed: bool


@dataclass(frozen=True, slots=True)
class Replay:
    response: StoredResponse


@dataclass(frozen=True, slots=True)
class InFlight:
    pass


@dataclass(frozen=True, slots=True)
class Mismatch:
    pass


type Reservation = Acquired | Replay | InFlight | Mismatch


class IdempotencyStore:
    """In-memory store. Every method is synchronous, so each check-and-set is atomic on the loop.

    A shared store replaces `reserve` with one `INSERT ... ON CONFLICT` (SQL) or `SET NX` (Redis)
    and every write with a conditional update on `(scope, key, epoch)`.
    """

    def __init__(self, clock: Clock, lease: timedelta = LEASE, ttl: timedelta = KEY_TTL) -> None:
        self._clock = clock
        self._lease = lease
        self._ttl = ttl
        self._records: dict[tuple[str, str], Record] = {}

    def __len__(self) -> int:
        return len(self._records)

    def get(self, scope: str, key: str) -> Record | None:
        return self._records.get((scope, key))

    def reserve(self, scope: str, key: str, fingerprint: str) -> Reservation:
        now = self._clock()
        record = self._records.get((scope, key))
        if record is not None and now >= record.expires_at:
            record = None
        if record is None:
            record = Record(scope, key, fingerprint, 1, now + self._lease, now + self._ttl)
            self._records[(scope, key)] = record
            return Acquired(record, 1, resumed=False)
        if record.fingerprint != fingerprint:
            return Mismatch()
        if record.response is not None:
            return Replay(record.response)
        if now < record.lease_expires:
            return InFlight()
        record.epoch += 1
        record.lease_expires = now + self._lease
        return Acquired(record, record.epoch, resumed=True)

    def _own(self, record: Record, epoch: int) -> None:
        live = self._records.get((record.scope, record.key))
        if live is not record or record.epoch != epoch or record.phase is Phase.COMPLETED:
            raise FencedError(f"epoch {epoch} no longer owns {record.key!r}")

    def checkpoint(self, record: Record, epoch: int, name: str, value: str) -> None:
        self._own(record, epoch)
        record.checkpoints[name] = value

    def complete(self, record: Record, epoch: int, response: StoredResponse) -> None:
        self._own(record, epoch)
        record.response = response
        record.phase = Phase.COMPLETED

    def unlock(self, record: Record, epoch: int) -> None:
        """Give the lease up now but keep the recovery points, so a retry can resume."""
        self._own(record, epoch)
        record.lease_expires = self._clock()

    def discard(self, record: Record, epoch: int) -> None:
        """Forget a reservation whose request never executed anything."""
        self._own(record, epoch)
        del self._records[(record.scope, record.key)]


@dataclass(slots=True)
class IdempotencyContext:
    """What a handler sees: its recovery points and the way to say 'nothing happened'."""

    store: IdempotencyStore
    record: Record
    epoch: int
    resumed: bool
    abandoned: bool = False

    @property
    def scope_id(self) -> str:
        return self.record.scope

    @property
    def key(self) -> str:
        return self.record.key

    def recall(self, name: str) -> str | None:
        return self.record.checkpoints.get(name)

    def checkpoint(self, name: str, value: str) -> None:
        self.store.checkpoint(self.record, self.epoch, name, value)

    def abandon(self) -> None:
        """No side effect happened: do not store this response, let the key be used again."""
        self.abandoned = True


def _context_of(scope: Scope) -> IdempotencyContext | None:
    state: Mapping[str, Any] = scope.get("state", {})
    value = state.get("idempotency")
    return value if isinstance(value, IdempotencyContext) else None


# --- Accounts and credentials ----------------------------------------------------------------


@dataclass(slots=True)
class Directory:
    credentials: dict[str, Credential] = field(default_factory=dict[str, Credential])
    accounts: dict[str, Account] = field(default_factory=dict[str, Account])

    def credential_of(self, scope: Scope) -> Credential | None:
        values = header_values(scope["headers"], "Authorization")
        if len(values) != 1 or not values[0].startswith("Bearer "):
            return None
        return self.credentials.get(values[0].removeprefix("Bearer "))

    def account_of(self, credential: Credential) -> Account:
        return self.accounts.setdefault(credential.account_id, Account(credential.account_id))


# --- Layer 1 (innermost of the three): version resolution and body migration -----------------


class VersionLayer:
    def __init__(
        self,
        app: ASGIApp,
        registry: VersionRegistry,
        directory: Directory,
        policies: Mapping[str, RetirementPolicy],
        clock: Clock,
        request_resources: Mapping[str, str],
    ) -> None:
        self.app = app
        self.registry = registry
        self.directory = directory
        self.policies = policies
        self.clock = clock
        self.request_resources = request_resources

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        credential = self.directory.credential_of(scope)
        if credential is None:
            await send_stored(
                send, problem(401, "Unauthorized", "A valid bearer token is required.", "auth")
            )
            return
        try:
            version, _ = select_version(
                self.registry,
                self.directory.account_of(credential),
                header_values(scope["headers"], VERSION_HEADER),
                credential,
            )
        except VersioningError as exc:
            await self._reject(
                scope, send, problem(400, "Unknown API version", str(exc), "version")
            )
            return
        echo = (VERSION_HEADER.lower().encode(), str(version).encode())
        policy = self.policies.get(str(version))
        if policy is not None and policy.sunset_at is not None and self.clock() >= policy.sunset_at:
            gone = problem(410, "Version retired", f"{version} is past its Sunset.", "sunset")
            await self._reject(scope, send, gone, echo)
            return
        try:
            body = await read_body(receive, MAX_BODY_BYTES)
        except ClientGoneError:
            return
        if body is None:
            await self._reject(scope, send, problem(413, "Too large", "Body too large.", "size"))
            return
        upgraded = body
        resource = self.request_resources.get(scope["path"])
        if body and resource is not None:
            try:
                parsed: Any = json.loads(body)
            except ValueError:
                await self._reject(scope, send, problem(400, "Bad JSON", "Not JSON.", "json"), echo)
                return
            if not isinstance(parsed, dict):
                await self._reject(
                    scope, send, problem(400, "Bad JSON", "Not an object.", "json"), echo
                )
                return
            head = self.registry.upgrade_request(resource, cast("JSONObject", parsed), version)
            upgraded = json.dumps(head, separators=(",", ":")).encode()
        inner_scope: Scope = dict(scope)
        inner_scope["headers"] = [
            (k, v) for k, v in scope["headers"] if k.lower() != b"content-length"
        ] + [(b"content-length", str(len(upgraded)).encode())]
        captured = Captured()
        await self.app(inner_scope, replay_receive(upgraded, receive), capturing(captured))
        await send_stored(send, self._render(captured, version), echo)

    def _render(self, captured: Captured, version: ApiVersion) -> StoredResponse:
        body = captured.body
        content_type = captured.header("content-type") or ""
        if "json" in content_type and body:
            body = json.dumps(
                self.registry.downgrade(json.loads(body), version), separators=(",", ":")
            ).encode()
        headers = [
            (k, v) for k, v in captured.headers if k.lower() not in (b"content-length", b"vary")
        ]
        headers += [
            (b"content-length", str(len(body)).encode()),
            (b"vary", VERSION_HEADER.encode()),
        ]
        return StoredResponse(captured.status, tuple(headers), body)

    async def _reject(
        self,
        scope: Scope,
        send: Send,
        response: StoredResponse,
        echo: tuple[bytes, bytes] | None = None,
    ) -> None:
        context = _context_of(scope)
        if context is not None:
            context.abandon()
        await send_stored(send, response, echo)


# --- Layer 2: idempotency --------------------------------------------------------------------


class IdempotencyLayer:
    """Draft-08 request handling for `POST` and `PATCH`, with a lease and recovery points."""

    METHODS: Final = frozenset({"POST", "PATCH"})

    def __init__(self, app: ASGIApp, store: IdempotencyStore, directory: Directory) -> None:
        self.app = app
        self.store = store
        self.directory = directory

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http" or scope["method"] not in self.METHODS:
            await self.app(scope, receive, send)
            return
        credential = self.directory.credential_of(scope)
        if credential is None:
            await self.app(scope, receive, send)  # the inner layer answers 401; no record is made
            return
        key_or_problem = self._parse_key(scope)
        if isinstance(key_or_problem, StoredResponse):
            await send_stored(send, key_or_problem)
            return
        try:
            body = await read_body(receive, MAX_BODY_BYTES)
        except ClientGoneError:
            return
        if body is None:
            await send_stored(send, problem(413, "Too large", "Body too large.", "size"))
            return
        content_type = (header_values(scope["headers"], "Content-Type") or [""])[0]
        version_header = ", ".join(header_values(scope["headers"], VERSION_HEADER))
        fingerprint = canonical_fingerprint(
            scope["method"],
            scope["path"],
            scope["query_string"],
            version_header,
            content_type,
            body,
        )
        scope_id = credential.account_id
        reservation = self.store.reserve(scope_id, key_or_problem, fingerprint)
        if isinstance(reservation, Replay):
            await send_stored(
                send, reservation.response, (REPLAYED_HEADER.lower().encode(), b"true")
            )
        elif isinstance(reservation, Mismatch):
            await send_stored(
                send,
                problem(
                    422,
                    "Idempotency-Key is already used",
                    "The key was first used with a different request.",
                    "idempotency-key-reused",
                ),
            )
        elif isinstance(reservation, InFlight):
            await send_stored(
                send,
                problem(
                    409,
                    "A request is outstanding for this Idempotency-Key",
                    "A request with the same key is still being processed.",
                    "idempotency-key-in-flight",
                ),
            )
        else:
            await self._execute(scope, receive, send, body, reservation)

    def _parse_key(self, scope: Scope) -> str | StoredResponse:
        lines = header_values(scope["headers"], KEY_HEADER)
        if not lines:
            return problem(
                400,
                "Idempotency-Key is missing",
                "This operation requires an Idempotency-Key header.",
                "idempotency-key-missing",
            )
        invalid = problem(
            400,
            "Idempotency-Key is invalid",
            f"The value must be one sf-string of 1 to {MAX_KEY_LENGTH} characters.",
            "idempotency-key-invalid",
        )
        try:
            item = parse_sf_item(", ".join(lines))  # RFC 9110 Section 5.3 combining
        except FieldParseError:
            return invalid
        if not isinstance(item.value, str) or not 1 <= len(item.value) <= MAX_KEY_LENGTH:
            return invalid
        return item.value

    async def _execute(
        self, scope: Scope, receive: Receive, send: Send, body: bytes, won: Acquired
    ) -> None:
        context = IdempotencyContext(self.store, won.record, won.epoch, won.resumed)
        inner_scope: Scope = dict(scope)
        inner_scope["state"] = {**scope.get("state", {}), "idempotency": context}
        captured = Captured()
        try:
            await self.app(inner_scope, replay_receive(body, receive), capturing(captured))
        except Exception:
            # A crash we can see: free the lease, keep the recovery points, answer 500 uncached.
            self._safely(self.store.unlock, won)
            await send_stored(
                send, problem(500, "Internal error", "The request crashed.", "internal")
            )
            return
        # A BaseException (task cancellation) is a crash we cannot see: the lease stays held
        # until it expires, exactly as after a process kill.
        response = StoredResponse(captured.status, tuple(captured.headers), captured.body)
        try:
            if context.abandoned:
                self.store.discard(won.record, won.epoch)
            else:
                self.store.complete(won.record, won.epoch, response)
        except FencedError:
            await send_stored(
                send,
                problem(409, "Lease lost", "Another worker took over this key.", "lease-lost"),
            )
            return
        await send_stored(send, response)

    def _safely(self, action: Callable[[Record, int], None], won: Acquired) -> None:
        with contextlib.suppress(FencedError):
            action(won.record, won.epoch)


# --- Layer 3 (outermost): RFC 9745 / RFC 8594 headers ----------------------------------------


class RetirementLayer:
    """Add `Deprecation`, `Sunset`, `Link` for the version a response was rendered at.

    Outside the idempotency layer on purpose: the schedule is current state, so it must never
    be frozen into a stored response that is replayed for 24 hours.
    """

    def __init__(self, app: ASGIApp, policies: Mapping[str, RetirementPolicy]) -> None:
        self.app = app
        self.policies = policies

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        async def send_with_policy(message: Message) -> None:
            if message["type"] == "http.response.start":
                headers: list[tuple[bytes, bytes]] = list(message.get("headers", []))
                echoed = header_values(headers, VERSION_HEADER)
                policy = self.policies.get(echoed[0]) if echoed else None
                if policy is not None:
                    headers += [
                        (name.lower().encode(), value.encode())
                        for name, value in policy.header_items()
                    ]
                message = {**message, "headers": headers}
            await send(message)

        await self.app(scope, receive, send_with_policy)


# --- The handler (head schema only) and a fake gateway ---------------------------------------


class SimulatedCrashError(Exception):
    """Raised by `Faults` to stand in for a process dying at a named point."""


@dataclass(slots=True)
class Faults:
    once: set[str] = field(default_factory=set[str])

    def hit(self, point: str) -> None:
        if point in self.once:
            self.once.discard(point)
            raise SimulatedCrashError(point)


@dataclass(slots=True)
class FakeGateway:
    """An external processor that is itself idempotent on its own key."""

    charges: dict[str, str] = field(default_factory=dict[str, str])
    calls: int = 0
    gate: asyncio.Event | None = None

    async def charge(self, key: str, method: str) -> str | None:
        self.calls += 1
        if self.gate is not None:
            await self.gate.wait()
        if method == "pm_declined":
            return None
        return self.charges.setdefault(key, f"ch_{len(self.charges) + 1}")


@dataclass(slots=True)
class Engine:
    app: ASGIApp
    registry: VersionRegistry
    directory: Directory
    store: IdempotencyStore
    policies: dict[str, RetirementPolicy]
    gateway: FakeGateway
    faults: Faults
    payments: dict[str, JSONObject]
    handler_inputs: list[JSONObject]


def build_engine(clock: Clock) -> Engine:
    registry = build_registry()
    directory = Directory(
        credentials={
            "tok-acme": Credential("acct_acme"),
            "tok-globex": Credential("acct_globex"),
        }
    )
    store = IdempotencyStore(clock)
    policies = build_policies()
    gateway = FakeGateway()
    faults = Faults()
    payments: dict[str, JSONObject] = {}
    handler_inputs: list[JSONObject] = []

    def error(request: Request, status: int, message: str) -> JSONResponse:
        context = _context_of(request.scope)
        if context is not None:
            context.abandon()  # validation ran before any side effect: do not store this
        return JSONResponse({"error": {"message": message}}, status_code=status)

    async def create_payment(request: Request) -> JSONResponse:
        params = cast("JSONObject", await request.json())
        handler_inputs.append(params)
        amount: Any = params.get("amount")
        method: Any = params.get("payment_method")
        if set(params) - {"amount", "payment_method"}:
            return error(request, 400, "unknown parameter")
        if not isinstance(amount, dict) or not isinstance(method, str) or not method:
            return error(request, 400, "amount and payment_method are required")
        money = cast("JSONObject", amount)
        value: Any = money.get("value")
        if not isinstance(value, int) or isinstance(value, bool) or value <= 0:
            return error(request, 400, "amount.value must be a positive integer")
        context = _context_of(request.scope)
        scope_id = context.scope_id if context else "anonymous"
        key = context.key if context else uuid.uuid4().hex
        payment_id = context.recall("payment_id") if context else None
        if payment_id is None:
            payment_id = f"pay_{len(payments) + 1}"
            if context:
                context.checkpoint("payment_id", payment_id)  # recovery point 1
        charge_id = context.recall("charge_id") if context else None
        if charge_id is None:
            charge_id = await gateway.charge(downstream_key(scope_id, key, "charge"), method)
            faults.hit("after_gateway_call")  # the processor saw the charge; we did not record it
            if charge_id is not None and context:
                context.checkpoint("charge_id", charge_id)  # recovery point 2
        faults.hit("after_checkpoint")
        if charge_id is None:
            body: JSONObject = {
                "type": f"{PROBLEM_BASE}payment-declined",
                "title": "Payment failed",
                "status": 402,
                "payment": {
                    "id": payment_id,
                    "object": "payment",
                    "amount": money,
                    "payment_method": method,
                    "status": "failed",
                },
            }
            return JSONResponse(body, status_code=402, media_type="application/problem+json")
        status = "requires_action" if value >= HEAD_PAYMENT_LIMIT else "succeeded"
        payment: JSONObject = {
            "id": payment_id,
            "object": "payment",
            "amount": money,
            "payment_method": method,
            "status": status,
            "charge": charge_id,
        }
        payments[payment_id] = payment  # idempotent upsert: a resumed attempt rewrites the same row
        return JSONResponse(payment, status_code=201)

    async def get_payment(request: Request) -> JSONResponse:
        payment = payments.get(request.path_params["payment_id"])
        if payment is None:
            return JSONResponse({"error": {"message": "no such payment"}}, status_code=404)
        return JSONResponse(payment)

    routes = [
        Route("/v1/payments", create_payment, methods=["POST"]),
        Route("/v1/payments/{payment_id}", get_payment, methods=["GET"]),
    ]
    stack: ASGIApp = Starlette(routes=routes)
    stack = VersionLayer(stack, registry, directory, policies, clock, {"/v1/payments": "payment"})
    stack = IdempotencyLayer(stack, store, directory)
    stack = RetirementLayer(stack, policies)
    return Engine(
        stack, registry, directory, store, policies, gateway, faults, payments, handler_inputs
    )
