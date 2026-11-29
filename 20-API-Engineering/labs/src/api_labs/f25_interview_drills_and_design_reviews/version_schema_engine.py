"""Ten-year API versioning engine coupled with an expand-and-contract schema simulator.

Two independent axes meet in one request path:

* the API axis: every breaking change is a dated `VersionChange`; handlers speak only the
  head shape, requests are lifted oldest -> newest, responses are lowered newest -> oldest;
* the storage axis: a `Table` whose columns change through expand, backfill, switch, and
  contract steps while a `Fleet` of app instances at mixed releases serves live traffic.

`plan_violations` is a symbolic checker for a migration plan; the fleet simulation is the
ground truth it is tested against.
"""

from __future__ import annotations

import enum
import json
import re
from collections import Counter
from collections.abc import Callable, Generator, Iterator, Sequence
from dataclasses import dataclass, field
from datetime import UTC, date, datetime
from email.utils import format_datetime
from itertools import pairwise
from typing import TYPE_CHECKING, Any, Final, Literal, cast

from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

if TYPE_CHECKING:
    from starlette.requests import Request

JSON = dict[str, Any]
VERSION_HEADER: Final = "Api-Version"
ACCOUNT_HEADER: Final = "X-Account-Id"
STATUSES: Final = frozenset({"active", "closed", "suspended"})
WRITABLE: Final = frozenset({"given_name", "family_name", "status"})
_VERSION_RE: Final = re.compile(r"^\d{4}-\d{2}-\d{2}$")


class VersionError(Exception):
    """A version header is malformed, unknown, or the version is retired."""

    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.status_code = status_code


class SchemaError(Exception):
    """A statement references a missing column or violates NOT NULL."""


# --------------------------------------------------------------------------- API axis


Downgrade = Callable[[JSON], JSON]
Upgrade = Callable[[JSON, JSON | None], JSON]


@dataclass(frozen=True)
class VersionChange:
    """One breaking change: how to render it for older callers and lift their writes."""

    name: str
    resource: str
    description: str
    downgrade_response: Downgrade | None = None
    upgrade_request: Upgrade | None = None
    request_fields: frozenset[str] = frozenset()  # request params that exist only from here on


@dataclass(frozen=True)
class Release:
    version: date
    changes: tuple[VersionChange, ...] = ()
    deprecated_at: datetime | None = None
    sunset_at: datetime | None = None


Lifecycle = Literal["supported", "deprecated", "retired"]


def _walk(node: Any, resource: str, transform: Downgrade) -> Any:
    """Rebuild the tree, applying `transform` to every dict whose `object` is `resource`."""
    if isinstance(node, dict):
        rebuilt = {k: _walk(v, resource, transform) for k, v in cast("JSON", node).items()}
        return transform(rebuilt) if rebuilt.get("object") == resource else rebuilt
    if isinstance(node, list):
        return [_walk(v, resource, transform) for v in cast("list[object]", node)]
    return node


class VersionRegistry:
    """Ordered releases; the first is the base version and carries no changes."""

    def __init__(self, releases: Sequence[Release]) -> None:
        if not releases or releases[0].changes:
            raise ValueError("the first release is the base version and has no changes")
        for older, newer in pairwise(releases):
            if older.version >= newer.version:
                raise ValueError("release dates must be strictly increasing")
        for release in releases:
            # RFC 9745 Section 4: Sunset MUST NOT be earlier than Deprecation.
            if release.sunset_at is not None and (
                release.deprecated_at is None or release.sunset_at < release.deprecated_at
            ):
                raise ValueError(f"{release.version}: sunset needs an earlier deprecation")
        self._releases = tuple(releases)

    @property
    def latest(self) -> date:
        return self._releases[-1].version

    def release(self, version: date) -> Release:
        return next(r for r in self._releases if r.version == version)

    def resolve(self, text: str) -> date:
        """Exact match only: a public API that waterfalls hides client typos."""
        if not _VERSION_RE.match(text):
            raise VersionError(f"malformed {VERSION_HEADER}: {text!r}")
        try:
            wanted = date.fromisoformat(text)
        except ValueError:
            raise VersionError(f"malformed {VERSION_HEADER}: {text!r}") from None
        if all(r.version != wanted for r in self._releases):
            raise VersionError(f"unknown {VERSION_HEADER}: {text}")
        return wanted

    def lifecycle(self, version: date, now: datetime) -> Lifecycle:
        release = self.release(version)
        if release.sunset_at is not None and now >= release.sunset_at:
            return "retired"
        if release.deprecated_at is not None and now >= release.deprecated_at:
            return "deprecated"
        return "supported"

    def downgrade(self, body: JSON, target: date) -> JSON:
        """Render a head-shaped body at `target`: newest release first, stop at the target."""
        out: Any = body
        for release in reversed(self._releases):
            if release.version <= target:
                break
            for change in reversed(release.changes):
                if change.downgrade_response is not None:
                    out = _walk(out, change.resource, change.downgrade_response)
        return cast("JSON", out)

    def future_fields(self, resource: str, params: JSON, source: date) -> list[str]:
        """Params the caller's own version does not define: reject them, never lift them."""
        newer = {
            field
            for release in self._releases
            if release.version > source
            for change in release.changes
            if change.resource == resource
            for field in change.request_fields
        }
        return sorted(newer & params.keys())

    def upgrade_request(
        self, resource: str, params: JSON, source: date, current: JSON | None
    ) -> JSON:
        """Lift params written at `source` to head: oldest newer release first."""
        out = params
        for release in self._releases:
            if release.version <= source:
                continue
            for change in release.changes:
                if change.resource == resource and change.upgrade_request is not None:
                    out = change.upgrade_request(out, current)
        return out


def split_name(name: str) -> tuple[str, str]:
    """`name` -> (given, family): the last token is the family name."""
    parts = name.split()
    if not parts:
        return "", ""
    if len(parts) == 1:
        return parts[0], ""
    return " ".join(parts[:-1]), parts[-1]


def join_name(given: str, family: str) -> str:
    return " ".join(p for p in (given, family) if p)


def _name_down(obj: JSON) -> JSON:
    out = {k: v for k, v in obj.items() if k not in ("given_name", "family_name")}
    out["name"] = join_name(obj["given_name"], obj["family_name"])
    return out


def _name_up(params: JSON, current: JSON | None) -> JSON:
    if "name" not in params:
        return params
    out = {k: v for k, v in params.items() if k != "name"}
    unchanged = current is not None and params["name"] == join_name(
        current["given_name"], current["family_name"]
    )
    if not unchanged:  # echoing the joined name back must not re-split a stored value
        out["given_name"], out["family_name"] = split_name(str(params["name"]))
    return out


def _created_down(obj: JSON) -> JSON:
    out = {k: v for k, v in obj.items() if k != "created_at"}
    out["created"] = int(datetime.fromisoformat(obj["created_at"]).timestamp())
    return out


def _status_down(obj: JSON) -> JSON:
    return {**obj, "status": "closed" if obj["status"] == "suspended" else obj["status"]}


def _status_up(params: JSON, current: JSON | None) -> JSON:
    # A caller that only ever saw `closed` echoes it back for a `suspended` record: keep the
    # stored value instead of silently turning suspension into closure.
    if "status" in params and current is not None:
        seen = "closed" if current["status"] == "suspended" else current["status"]
        if params["status"] == seen:
            return {k: v for k, v in params.items() if k != "status"}
    return params


SPLIT_NAME: Final = VersionChange(
    "split_name",
    "customer",
    "`name` is replaced by `given_name` and `family_name`.",
    downgrade_response=_name_down,
    upgrade_request=_name_up,
    request_fields=frozenset({"given_name", "family_name"}),
)
CREATED_ISO: Final = VersionChange(
    "created_iso",
    "customer",
    "`created` (epoch seconds) is replaced by `created_at` (RFC 3339 UTC).",
    downgrade_response=_created_down,
)
STATUS_SUSPENDED: Final = VersionChange(
    "status_suspended",
    "customer",
    "`status` gains the value `suspended`; older versions see `closed`.",
    downgrade_response=_status_down,
    upgrade_request=_status_up,
)

V2024: Final = date(2024, 3, 1)
V2025: Final = date(2025, 3, 1)
V2026: Final = date(2026, 3, 1)


def build_registry() -> VersionRegistry:
    """v2024 is deprecated since 2026-09-01 and sunsets 2027-03-01 (lab policy dates)."""
    return VersionRegistry(
        [
            Release(
                V2024,
                deprecated_at=datetime(2026, 9, 1, tzinfo=UTC),
                sunset_at=datetime(2027, 3, 1, tzinfo=UTC),
            ),
            Release(V2025, (SPLIT_NAME,)),
            Release(V2026, (CREATED_ISO, STATUS_SUSPENDED)),
        ]
    )


# ------------------------------------------------------------------------ storage axis


class Table:
    """A one-table database that rejects what Postgres would reject: missing and NOT NULL."""

    def __init__(self, columns: dict[str, bool]) -> None:
        self.nullable = dict(columns)  # column -> nullable
        self.rows: dict[int, JSON] = {}
        self._next_id = 1

    def add_column(self, name: str, nullable: bool = True) -> None:
        if not nullable and self.rows:
            raise SchemaError(f"cannot add NOT NULL column {name} to a populated table")
        self.nullable[name] = nullable
        for row in self.rows.values():
            row[name] = None

    def drop_not_null(self, name: str) -> None:
        self.nullable[name] = True

    def drop_column(self, name: str) -> None:
        del self.nullable[name]
        for row in self.rows.values():
            row.pop(name, None)

    def insert(self, values: JSON) -> int:
        for column in values:
            if column not in self.nullable:
                raise SchemaError(f"column {column} does not exist")
        for column, nullable in self.nullable.items():
            if not nullable and values.get(column) is None:
                raise SchemaError(f"null value in column {column} violates not-null constraint")
        row_id = self._next_id
        self._next_id += 1
        self.rows[row_id] = {c: values.get(c) for c in self.nullable}
        return row_id

    def read(self, row_id: int, columns: Sequence[str]) -> JSON | None:
        for column in columns:
            if column not in self.nullable:
                raise SchemaError(f"column {column} does not exist")
        row = self.rows.get(row_id)
        return None if row is None else {c: row[c] for c in columns}

    def update(self, row_id: int, values: JSON) -> None:
        for column in values:
            if column not in self.nullable:
                raise SchemaError(f"column {column} does not exist")
        self.rows[row_id].update(values)


COMMON: Final = frozenset({"status", "created"})
NEW_COLS: Final = frozenset({"given_name", "family_name"})


class Mode(enum.Enum):
    """Which columns an application release reads and writes during the migration."""

    OLD = "old"
    DUAL_READ_OLD = "dual_read_old"
    DUAL_READ_NEW = "dual_read_new"
    NEW = "new"

    @property
    def writes(self) -> frozenset[str]:
        if self is Mode.OLD:
            return COMMON | {"name"}
        if self is Mode.NEW:
            return COMMON | NEW_COLS
        return COMMON | NEW_COLS | {"name"}

    @property
    def reads_new(self) -> bool:
        return self in (Mode.DUAL_READ_NEW, Mode.NEW)

    @property
    def reads(self) -> frozenset[str]:
        return COMMON | (NEW_COLS if self.reads_new else frozenset({"name"}))

    @property
    def writes_new(self) -> bool:
        return self.writes >= NEW_COLS

    @property
    def columns_used(self) -> frozenset[str]:
        return self.reads | self.writes


def _iso(epoch: int) -> str:
    return datetime.fromtimestamp(epoch, UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


class Repository:
    """The only code that knows column names; it always returns head-shaped records."""

    def __init__(self, table: Table, mode: Mode) -> None:
        self.table = table
        self.mode = mode

    def get(self, customer_id: str) -> JSON | None:
        row = self.table.read(int(customer_id.removeprefix("cus_")), sorted(self.mode.reads))
        if row is None:
            return None
        if self.mode.reads_new:
            given, family = row["given_name"], row["family_name"]
        else:
            given, family = split_name(row["name"] or "")
        return {
            "object": "customer",
            "id": customer_id,
            "given_name": given,
            "family_name": family,
            "status": row["status"],
            "created_at": _iso(row["created"]),
        }

    def create(self, given: str, family: str, status: str, created: int) -> str:
        values: JSON = {"status": status, "created": created}
        if "name" in self.mode.writes:
            values["name"] = join_name(given, family)
        if self.mode.writes_new:
            values["given_name"], values["family_name"] = given, family
        return f"cus_{self.table.insert(values)}"

    def update(self, customer_id: str, changes: JSON) -> None:
        current = self.get(customer_id)
        if current is None:
            raise KeyError(customer_id)
        merged = {**current, **changes}
        values: JSON = {}
        if "status" in changes:
            values["status"] = changes["status"]
        if "given_name" in changes or "family_name" in changes:
            if "name" in self.mode.writes:
                values["name"] = join_name(merged["given_name"], merged["family_name"])
            if self.mode.writes_new:
                values["given_name"] = merged["given_name"]
                values["family_name"] = merged["family_name"]
        self.table.update(int(customer_id.removeprefix("cus_")), values)


def backfill_read(table: Table, after_id: int, size: int) -> list[tuple[int, str]]:
    """Keyset batch of rows that still need `given_name`: id > after_id, ordered by id."""
    batch: list[tuple[int, str]] = []
    for row_id in sorted(table.rows):
        row = table.rows[row_id]
        if row_id > after_id and row.get("given_name") is None and row.get("name") is not None:
            batch.append((row_id, row["name"]))
            if len(batch) == size:
                break
    return batch


def backfill_write(table: Table, batch: Sequence[tuple[int, str]], guarded: bool = True) -> int:
    """Write derived values; guarded is `UPDATE ... WHERE given_name IS NULL`. Returns writes."""
    written = 0
    for row_id, name in batch:
        row = table.rows[row_id]
        if guarded and row.get("given_name") is not None:
            continue  # a dual-writing app got there first and its value is newer
        row["given_name"], row["family_name"] = split_name(name)
        written += 1
    return written


def backfill_steps(table: Table, size: int = 2, guarded: bool = True) -> Generator[str, None, int]:
    """Resumable keyset loop; yields after each batch is read and before it is written.

    The yield is the race window: a dual-writing app can update a row there.
    """
    after, total = 0, 0
    while batch := backfill_read(table, after, size):
        yield f"backfill batch after id {after}"
        total += backfill_write(table, batch, guarded)
        after = batch[-1][0]
    return total


class Fleet:
    """App instances at mixed releases sharing one table; requests are round-robined."""

    def __init__(self, table: Table, size: int, mode: Mode) -> None:
        self.table = table
        self.modes = [mode] * size
        self._cursor = 0

    def pick(self) -> Repository:
        mode = self.modes[self._cursor % len(self.modes)]
        self._cursor += 1
        return Repository(self.table, mode)

    def roll(self, mode: Mode) -> Iterator[str]:
        """Replace instances one at a time, yielding after each so traffic can interleave."""
        for index in range(len(self.modes)):
            self.modes[index] = mode
            yield f"swap instance {index} to {mode.value}"


# ------------------------------------------------------------------------- plan checker


@dataclass(frozen=True)
class AddColumn:
    name: str
    nullable: bool = True


@dataclass(frozen=True)
class DropNotNull:
    column: str


@dataclass(frozen=True)
class Deploy:
    mode: Mode


@dataclass(frozen=True)
class Backfill:
    guarded: bool = True


@dataclass(frozen=True)
class DropColumn:
    column: str


Step = AddColumn | DropNotNull | Deploy | Backfill | DropColumn


def initial_table() -> Table:
    return Table({"name": False, "status": False, "created": False})


def plan_violations(plan: Sequence[Step]) -> list[str]:
    """Symbolic check; during a Deploy the old and new releases are both live."""
    schema = dict(initial_table().nullable)
    live = {Mode.OLD}
    backfilled = False
    problems: list[str] = []

    def check(label: str, modes: set[Mode]) -> None:
        for mode in sorted(modes, key=lambda m: m.value):
            for column in sorted(mode.columns_used - schema.keys()):
                problems.append(f"{label}: {mode.value} uses missing column {column}")
            for column, nullable in schema.items():
                if not nullable and column not in mode.writes:
                    problems.append(f"{label}: {mode.value} inserts without NOT NULL {column}")
            if mode.reads_new and not backfilled:
                problems.append(f"{label}: {mode.value} reads new columns before backfill")
            # A column one live release reads and another live release does not write goes
            # stale in both directions: new columns under OLD, and `name` under NEW.
            stale = sorted({column for m in modes for column in mode.reads - m.writes})
            if stale:
                problems.append(
                    f"{label}: {mode.value} reads rows a live release leaves stale: "
                    + ", ".join(stale)
                )

    for index, step in enumerate(plan):
        label = f"step {index} {type(step).__name__}"
        if isinstance(step, AddColumn):
            schema[step.name] = step.nullable
            check(label, live)
        elif isinstance(step, DropNotNull):
            schema[step.column] = True
            check(label, live)
        elif isinstance(step, Deploy):
            check(label, live | {step.mode})
            live = {step.mode}
            check(label, live)
        elif isinstance(step, Backfill):
            if any(not m.writes_new for m in live):
                problems.append(f"{label}: a live release does not write the new columns")
            backfilled = True
        else:
            del schema[step.column]
            check(label, live)
    return problems


def point_of_no_return(plan: Sequence[Step]) -> int | None:
    """Index of the first step that destroys data; rollback past it needs a restore."""
    for index, step in enumerate(plan):
        if isinstance(step, DropColumn):
            return index
    return None


def safe_plan() -> list[Step]:
    return [
        AddColumn("given_name"),
        AddColumn("family_name"),
        DropNotNull("name"),
        Deploy(Mode.DUAL_READ_OLD),
        Backfill(),
        Deploy(Mode.DUAL_READ_NEW),
        Deploy(Mode.NEW),
        DropColumn("name"),
    ]


def execute_plan(plan: Sequence[Step], table: Table, fleet: Fleet) -> Iterator[str]:
    """Run the plan, yielding a checkpoint after every step and instance swap."""
    for step in plan:
        if isinstance(step, AddColumn):
            table.add_column(step.name, step.nullable)
        elif isinstance(step, DropNotNull):
            table.drop_not_null(step.column)
        elif isinstance(step, Deploy):
            yield from fleet.roll(step.mode)
        elif isinstance(step, Backfill):
            yield from backfill_steps(table, guarded=step.guarded)
        else:
            table.drop_column(step.column)
        yield f"after {type(step).__name__}"


# -------------------------------------------------------------------------- HTTP face


@dataclass
class ServiceState:
    registry: VersionRegistry
    fleet: Fleet
    clock: Callable[[], datetime]
    pins: dict[str, date] = field(default_factory=lambda: {})
    usage: Counter[date] = field(default_factory=lambda: Counter[date]())
    last_seen: dict[tuple[date, str], datetime] = field(default_factory=lambda: {})


def select_version(state: ServiceState, account: str, header: Sequence[str]) -> date:
    """Header first, then the account pin, which the first request sets to the latest."""
    if len(header) > 1:
        raise VersionError(f"{VERSION_HEADER} must appear at most once")
    if header:
        return state.registry.resolve(header[0].strip())
    return state.pins.setdefault(account, state.registry.latest)


def _error(status: int, message: str) -> JSONResponse:
    return JSONResponse({"error": {"message": message}}, status_code=status)


def _lifecycle_headers(state: ServiceState, version: date, response: Response) -> None:
    release = state.registry.release(version)
    response.headers[VERSION_HEADER] = version.isoformat()
    response.headers["Vary"] = VERSION_HEADER
    response.headers["Cache-Control"] = "private"
    if release.deprecated_at is not None:  # RFC 9745 Section 2.1: Structured Field Date
        response.headers["Deprecation"] = f"@{int(release.deprecated_at.timestamp())}"
    if release.sunset_at is not None:  # RFC 8594 Section 3: HTTP-date
        response.headers["Sunset"] = format_datetime(release.sunset_at, usegmt=True)


def _need_id(customer_id: str | None) -> str:
    if customer_id is None:
        raise RuntimeError("route without a customer_id path parameter")
    return customer_id


def _present(repo: Repository, customer_id: str) -> JSON:
    record = repo.get(customer_id)
    if record is None:
        raise RuntimeError(f"{customer_id} vanished inside one request")
    return record


Operation = Callable[[Repository, date, JSON, str | None], tuple[int, JSON]]


def make_app(state: ServiceState) -> Starlette:
    async def serve(request: Request, operation: Operation) -> Response:
        account = request.headers.get(ACCOUNT_HEADER.lower())
        if not account:
            return _error(401, f"missing {ACCOUNT_HEADER}")
        try:
            sent = request.headers.getlist(VERSION_HEADER.lower())
            version = select_version(state, account, sent)
        except VersionError as exc:
            return _error(exc.status_code, str(exc))
        now = state.clock()
        state.usage[version] += 1
        state.last_seen[(version, account)] = now
        if state.registry.lifecycle(version, now) == "retired":
            response: Response = _error(410, f"{VERSION_HEADER} {version} was retired")
            _lifecycle_headers(state, version, response)
            return response
        params: JSON = {}
        if request.method in ("POST", "PATCH"):
            try:
                raw: Any = await request.json()
            except ValueError:
                return _error(400, "request body must be JSON")
            if not isinstance(raw, dict):
                return _error(400, "request body must be a JSON object")
            params = cast("JSON", raw)
        try:
            status, body = operation(
                state.fleet.pick(), version, params, request.path_params.get("customer_id")
            )
        except SchemaError as exc:
            status, body = 500, {"error": {"message": str(exc)}}
        response = JSONResponse(
            state.registry.downgrade(body, version) if status < 300 else body, status_code=status
        )
        _lifecycle_headers(state, version, response)
        return response

    def create(repo: Repository, version: date, params: JSON, _id: str | None) -> tuple[int, JSON]:
        bad = state.registry.future_fields("customer", params, version)
        params = state.registry.upgrade_request("customer", params, version, None)
        bad = bad or sorted(set(params) - WRITABLE)
        if bad:
            return 400, {"error": {"message": f"unknown parameter: {bad[0]}"}}
        status = params.get("status", "active")
        given = params.get("given_name", "")
        if status not in STATUSES or not isinstance(given, str) or not given:
            return 400, {"error": {"message": "given_name and a valid status are required"}}
        created = int(state.clock().timestamp())
        new_id = repo.create(given, str(params.get("family_name", "")), status, created)
        return 201, _present(repo, new_id)

    def patch(repo: Repository, version: date, params: JSON, cid: str | None) -> tuple[int, JSON]:
        cid = _need_id(cid)
        current = repo.get(cid)
        if current is None:
            return 404, {"error": {"message": f"no such customer: {cid}"}}
        bad = state.registry.future_fields("customer", params, version)
        params = state.registry.upgrade_request("customer", params, version, current)
        bad = bad or sorted(set(params) - WRITABLE)
        if bad:
            return 400, {"error": {"message": f"unknown parameter: {bad[0]}"}}
        if params.get("status", "active") not in STATUSES:
            return 400, {"error": {"message": "invalid status"}}
        repo.update(cid, params)
        return 200, _present(repo, cid)

    def fetch(repo: Repository, version: date, params: JSON, cid: str | None) -> tuple[int, JSON]:
        cid = _need_id(cid)
        record = repo.get(cid)
        if record is None:
            return 404, {"error": {"message": f"no such customer: {cid}"}}
        return 200, record

    async def post_customer(request: Request) -> Response:
        return await serve(request, create)

    async def patch_customer(request: Request) -> Response:
        return await serve(request, patch)

    async def get_customer(request: Request) -> Response:
        return await serve(request, fetch)

    return Starlette(
        routes=[
            Route("/customers", post_customer, methods=["POST"]),
            Route("/customers/{customer_id}", get_customer, methods=["GET"]),
            Route("/customers/{customer_id}", patch_customer, methods=["PATCH"]),
        ]
    )


def accounts_still_on(state: ServiceState, version: date, since: datetime) -> list[str]:
    """Accounts that called `version` at or after `since`: the retirement blocker list."""
    return sorted(a for (v, a), seen in state.last_seen.items() if v == version and seen >= since)


def dumps(body: JSON) -> str:
    return json.dumps(body, sort_keys=True, separators=(",", ":"))
