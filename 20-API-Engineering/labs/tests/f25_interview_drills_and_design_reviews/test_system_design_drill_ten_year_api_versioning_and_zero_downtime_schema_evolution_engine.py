"""Lab for the ten-year API versioning and zero-downtime schema evolution drill."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import UTC, date, datetime
from itertools import count
from typing import TYPE_CHECKING, Any

import httpx
import pytest

from api_labs.f25_interview_drills_and_design_reviews.version_schema_engine import (
    V2024,
    V2025,
    V2026,
    Backfill,
    Deploy,
    DropColumn,
    Fleet,
    Mode,
    Release,
    Repository,
    SchemaError,
    ServiceState,
    Step,
    Table,
    VersionChange,
    VersionError,
    VersionRegistry,
    accounts_still_on,
    backfill_read,
    backfill_steps,
    backfill_write,
    build_registry,
    execute_plan,
    initial_table,
    make_app,
    plan_violations,
    point_of_no_return,
    safe_plan,
    split_name,
)

if TYPE_CHECKING:
    from collections.abc import Iterator

NOW = datetime(2026, 11, 27, 12, 0, tzinfo=UTC)
EPOCH = int(NOW.timestamp())
ISO = "2026-11-27T12:00:00Z"
VERSIONS = (V2024, V2025, V2026)


def at(version: date, account: str = "acct_a") -> dict[str, str]:
    return {"Api-Version": version.isoformat(), "X-Account-Id": account}


def new_state(
    table: Table, mode: Mode, size: int = 3, clock: datetime = NOW
) -> tuple[ServiceState, httpx.AsyncClient]:
    state = ServiceState(build_registry(), Fleet(table, size, mode), lambda: clock)
    client = httpx.AsyncClient(
        transport=httpx.ASGITransport(app=make_app(state)), base_url="http://test"
    )
    return state, client


def migrated_table() -> Table:
    return Table({"given_name": True, "family_name": True, "status": False, "created": False})


@dataclass
class Rec:
    given: str
    family: str
    status: str
    created: int = EPOCH

    def expected(self, version: date) -> dict[str, Any]:
        """Independent oracle: what each API version must show, written without the engine."""
        status = "closed" if version < V2026 and self.status == "suspended" else self.status
        body: dict[str, Any] = {"object": "customer", "status": status}
        if version < V2025:
            body["name"] = f"{self.given} {self.family}".strip()
        else:
            body["given_name"], body["family_name"] = self.given, self.family
        if version < V2026:
            body["created"] = self.created
        else:
            body["created_at"] = ISO
        return body


@dataclass
class Harness:
    """Drives traffic from all three API versions and records everything that goes wrong."""

    client: httpx.AsyncClient
    truth: dict[str, Rec] = field(default_factory=lambda: {})
    failures: list[str] = field(default_factory=lambda: [])
    legacy: list[str] = field(default_factory=lambda: [])
    _n: Iterator[int] = field(default_factory=lambda: count(1))

    def seed(self, table: Table, rows: list[tuple[str, str, str]]) -> None:
        repo = Repository(table, Mode.OLD)
        for given, family, status in rows:
            cid = repo.create(given, family, status, EPOCH)
            self.truth[cid] = Rec(given, family, status)
            self.legacy.append(cid)

    async def verify(self, ids: list[str] | None = None) -> None:
        for cid in ids or list(self.truth):
            for version in VERSIONS:
                got = await self.client.get(f"/customers/{cid}", headers=at(version))
                body = got.json()
                if got.status_code != 200:
                    self.failures.append(f"GET {cid} {version}: {got.status_code} {body}")
                    continue
                body.pop("id", None)
                if body != self.truth[cid].expected(version):
                    self.failures.append(f"GET {cid} {version}: {body}")

    async def tick(self) -> None:
        n = next(self._n)
        for version in VERSIONS:
            payload: dict[str, Any] = (
                {"name": f"G{n}v{version.year} F{n}"}
                if version < V2025
                else {"given_name": f"G{n}v{version.year}", "family_name": f"F{n}"}
            )
            resp = await self.client.post("/customers", json=payload, headers=at(version))
            if resp.status_code != 201:
                self.failures.append(f"POST {version}: {resp.status_code} {resp.json()}")
                continue
            self.truth[resp.json()["id"]] = Rec(f"G{n}v{version.year}", f"F{n}", "active")
        # Pre-migration rows are the ones a premature read switch leaves stale: check them too.
        await self.verify([*self.legacy, *list(self.truth)[-4:]])

    async def drive(self, steps: Iterator[str], limit: int = 120) -> None:
        """Run one tick of traffic per checkpoint; a plan that never finishes is a failure.

        A backfill that starts while no live release writes the new columns chases a tail that
        grows faster than it drains, so the bound is what turns that livelock into a verdict.
        """
        for taken, _ in enumerate(steps, start=1):
            if taken > limit:
                self.failures.append(f"plan did not converge within {limit} checkpoints")
                return
            await self.tick()


SEED = [
    ("Plato", "", "active"),
    ("Ada", "King", "active"),
    ("Mary Ann", "Smith", "suspended"),
    ("Grace", "Hopper", "closed"),
    ("Alan", "Turing", "active"),
]


# --------------------------------------------------------------- the transformation axis


def _renamer(old: str, new: str) -> VersionChange:
    def down(obj: dict[str, Any]) -> dict[str, Any]:
        return {(old if k == new else k): v for k, v in obj.items()}

    def up(params: dict[str, Any], _current: dict[str, Any] | None) -> dict[str, Any]:
        return {(new if k == old else k): v for k, v in params.items()}

    return VersionChange(f"{old}_to_{new}", "widget", "rename", down, up)


def _chain() -> VersionRegistry:
    return VersionRegistry(
        [
            Release(date(2020, 1, 1)),
            Release(date(2021, 1, 1), (_renamer("a", "b"),)),
            Release(date(2022, 1, 1), (_renamer("b", "c"),)),
        ]
    )


@pytest.mark.unit
def test_downgrade_walks_newest_first_and_stops_at_the_target() -> None:
    registry, head = _chain(), {"object": "widget", "c": 1}
    assert registry.downgrade(head, date(2020, 1, 1)) == {"object": "widget", "a": 1}
    assert registry.downgrade(head, date(2021, 1, 1)) == {"object": "widget", "b": 1}
    assert registry.downgrade(head, date(2022, 1, 1)) == head


@pytest.mark.unit
def test_upgrade_request_walks_oldest_first_and_starts_after_the_source() -> None:
    registry = _chain()
    assert registry.upgrade_request("widget", {"a": 1}, date(2020, 1, 1), None) == {"c": 1}
    assert registry.upgrade_request("widget", {"b": 1}, date(2021, 1, 1), None) == {"c": 1}
    assert registry.upgrade_request("widget", {"c": 1}, date(2022, 1, 1), None) == {"c": 1}


_HEAD = {"object": "customer", "created_at": "2026-01-01T00:00:00Z"}


@pytest.mark.unit
def test_downgrade_reaches_nested_resources_and_never_mutates_the_head_body() -> None:
    head = {
        "object": "list",
        "data": [
            {**_HEAD, "given_name": "A", "family_name": "B", "status": "suspended"},
            {**_HEAD, "given_name": "C", "family_name": "", "status": "active"},
        ],
    }
    snapshot = repr(head)
    out = build_registry().downgrade(head, V2025)
    assert [c["status"] for c in out["data"]] == ["closed", "active"]
    assert out["data"][0]["given_name"] == "A"
    assert repr(head) == snapshot
    old = build_registry().downgrade(head, V2024)
    assert [c["name"] for c in old["data"]] == ["A B", "C"]


@pytest.mark.unit
def test_registry_rejects_a_sunset_that_is_not_after_its_deprecation() -> None:
    day = datetime(2026, 1, 1, tzinfo=UTC)
    with pytest.raises(ValueError, match="needs an earlier deprecation"):
        VersionRegistry([Release(V2024, sunset_at=day)])
    with pytest.raises(ValueError, match="needs an earlier deprecation"):
        VersionRegistry(
            [Release(V2024, deprecated_at=datetime(2026, 2, 1, tzinfo=UTC), sunset_at=day)]
        )
    VersionRegistry([Release(V2024, deprecated_at=day, sunset_at=day)])


@pytest.mark.unit
def test_resolve_is_exact_and_rejects_malformed_and_unknown_versions() -> None:
    registry = build_registry()
    assert registry.resolve("2025-03-01") == V2025
    for bad in ("2025-03-02", "v2025", "2025-13-01", "2025-3-1"):
        with pytest.raises(VersionError):
            registry.resolve(bad)


# ----------------------------------------------------------------------- the HTTP face


@pytest.mark.unit
@pytest.mark.asyncio
async def test_one_stored_record_is_rendered_at_three_versions() -> None:
    _state, client = new_state(migrated_table(), Mode.NEW)
    async with client:
        made = await client.post(
            "/customers",
            json={"given_name": "Ada", "family_name": "King", "status": "suspended"},
            headers=at(V2026),
        )
        cid = made.json()["id"]
        bodies = {
            v: (await client.get(f"/customers/{cid}", headers=at(v))).json() for v in VERSIONS
        }
    assert made.status_code == 201
    assert bodies[V2026] == {
        "object": "customer",
        "id": cid,
        "given_name": "Ada",
        "family_name": "King",
        "status": "suspended",
        "created_at": ISO,
    }
    assert bodies[V2025] == {
        "object": "customer",
        "id": cid,
        "given_name": "Ada",
        "family_name": "King",
        "status": "closed",
        "created": EPOCH,
    }
    assert bodies[V2024] == {
        "object": "customer",
        "id": cid,
        "name": "Ada King",
        "status": "closed",
        "created": EPOCH,
    }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_old_writes_are_lifted_to_head_and_foreign_fields_are_rejected() -> None:
    table = migrated_table()
    _state, client = new_state(table, Mode.NEW)
    async with client:
        old = await client.post("/customers", json={"name": "Mary Ann Smith"}, headers=at(V2024))
        stale = await client.post("/customers", json={"name": "Mary Ann Smith"}, headers=at(V2025))
        ahead = await client.post("/customers", json={"given_name": "Mary"}, headers=at(V2024))
    assert old.status_code == 201
    assert table.rows[1]["given_name"] == "Mary Ann"
    assert table.rows[1]["family_name"] == "Smith"
    assert stale.status_code == 400
    assert stale.json() == {"error": {"message": "unknown parameter: name"}}
    assert ahead.status_code == 400
    assert ahead.json() == {"error": {"message": "unknown parameter: given_name"}}
    assert len(table.rows) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_echoing_the_joined_name_keeps_the_stored_split_but_a_real_change_resplits() -> None:
    table = migrated_table()
    _state, client = new_state(table, Mode.NEW)
    async with client:
        made = await client.post(
            "/customers",
            json={"given_name": "Mary", "family_name": "Ann Smith"},
            headers=at(V2026),
        )
        cid = made.json()["id"]
        await client.patch(f"/customers/{cid}", json={"name": "Mary Ann Smith"}, headers=at(V2024))
        assert (table.rows[1]["given_name"], table.rows[1]["family_name"]) == ("Mary", "Ann Smith")
        await client.patch(f"/customers/{cid}", json={"name": "Mary Jo Smith"}, headers=at(V2024))
    assert (table.rows[1]["given_name"], table.rows[1]["family_name"]) == ("Mary Jo", "Smith")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_lossy_status_downgrade_never_turns_suspension_into_closure_by_echo() -> None:
    table = migrated_table()
    _state, client = new_state(table, Mode.NEW)
    async with client:
        made = await client.post(
            "/customers",
            json={"given_name": "Ada", "status": "suspended"},
            headers=at(V2026),
        )
        cid = made.json()["id"]
        seen = (await client.get(f"/customers/{cid}", headers=at(V2025))).json()["status"]
        echo = await client.patch(f"/customers/{cid}", json={"status": seen}, headers=at(V2025))
        assert table.rows[1]["status"] == "suspended"
        reopen = await client.patch(
            f"/customers/{cid}", json={"status": "active"}, headers=at(V2025)
        )
    assert seen == "closed"
    assert echo.status_code == 200
    assert echo.json()["status"] == "closed"
    assert reopen.json()["status"] == "active"
    assert table.rows[1]["status"] == "active"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_lifecycle_headers_follow_rfc_9745_and_rfc_8594_then_410_after_sunset() -> None:
    table = migrated_table()
    state, client = new_state(table, Mode.NEW)
    async with client:
        old = await client.post("/customers", json={"name": "A B"}, headers=at(V2024))
        head = await client.post("/customers", json={"given_name": "A"}, headers=at(V2026))
    deprecated = int(datetime(2026, 9, 1, tzinfo=UTC).timestamp())
    assert old.status_code == 201
    assert old.headers["Deprecation"] == f"@{deprecated}"
    assert old.headers["Sunset"] == "Mon, 01 Mar 2027 00:00:00 GMT"
    assert old.headers["Vary"] == "Api-Version"
    assert old.headers["Api-Version"] == "2024-03-01"
    assert "Deprecation" not in head.headers
    assert "Sunset" not in head.headers

    after = datetime(2027, 3, 1, tzinfo=UTC)
    state.clock = lambda: after
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=make_app(state)), base_url="http://test"
    ) as late:
        gone = await late.get("/customers/cus_1", headers=at(V2024))
        still = await late.get("/customers/cus_1", headers=at(V2025))
    assert gone.status_code == 410
    assert gone.headers["Sunset"] == "Mon, 01 Mar 2027 00:00:00 GMT"
    assert still.status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unversioned_calls_follow_the_account_pin_set_on_the_first_request() -> None:
    state, client = new_state(migrated_table(), Mode.NEW)
    state.pins["legacy"] = V2024
    async with client:
        first = await client.post(
            "/customers", json={"given_name": "A"}, headers={"X-Account-Id": "fresh"}
        )
        legacy = await client.post(
            "/customers", json={"name": "A B"}, headers={"X-Account-Id": "legacy"}
        )
        bad = await client.post("/customers", json={"given_name": "A"})
        dup = await client.post(
            "/customers",
            json={"given_name": "A"},
            headers=[
                ("X-Account-Id", "fresh"),
                ("Api-Version", "2024-03-01"),
                ("Api-Version", "2025-03-01"),
            ],
        )
    assert first.headers["Api-Version"] == "2026-03-01"
    assert state.pins["fresh"] == V2026
    assert legacy.headers["Api-Version"] == "2024-03-01"
    assert legacy.status_code == 201
    assert bad.status_code == 401
    assert dup.status_code == 400


@pytest.mark.unit
@pytest.mark.asyncio
async def test_usage_telemetry_lists_the_accounts_that_block_retirement() -> None:
    table = migrated_table()
    state, client = new_state(table, Mode.NEW)
    async with client:
        for account in ("acct_a", "acct_b"):
            await client.post("/customers", json={"name": "A B"}, headers=at(V2024, account))
        await client.post("/customers", json={"given_name": "C"}, headers=at(V2025, "acct_c"))
    assert state.usage[V2024] == 2
    assert accounts_still_on(state, V2024, NOW) == ["acct_a", "acct_b"]
    assert accounts_still_on(state, V2025, NOW) == ["acct_c"]
    assert accounts_still_on(state, V2024, datetime(2026, 11, 28, tzinfo=UTC)) == []


# ------------------------------------------------------------------- the storage axis


@pytest.mark.unit
def test_table_rejects_missing_columns_and_not_null_violations() -> None:
    table = initial_table()
    with pytest.raises(SchemaError, match="does not exist"):
        table.insert({"name": "A", "status": "active", "created": 1, "given_name": "A"})
    with pytest.raises(SchemaError, match="not-null"):
        table.insert({"status": "active", "created": 1})
    row = table.insert({"name": "A", "status": "active", "created": 1})
    with pytest.raises(SchemaError, match="does not exist"):
        table.read(row, ["given_name"])
    with pytest.raises(SchemaError, match="NOT NULL"):
        table.add_column("flag", nullable=False)


@pytest.mark.unit
def test_split_name_is_not_the_inverse_of_join() -> None:
    assert split_name("Plato") == ("Plato", "")
    assert split_name("  Mary   Ann  Smith ") == ("Mary Ann", "Smith")
    assert split_name("") == ("", "")
    assert split_name("Mary Ann Smith") != ("Mary", "Ann Smith")


@pytest.mark.unit
def test_backfill_is_batched_keyset_resumable_and_idempotent() -> None:
    table = initial_table()
    old = Repository(table, Mode.OLD)
    for name in ("A One", "B Two", "C Three", "D Four", "E Five"):
        old.create(*split_name(name), "active", 1)
    table.add_column("given_name")
    table.add_column("family_name")
    steps = backfill_steps(table, size=2)
    checkpoints = 0
    for _ in steps:
        checkpoints += 1
        if checkpoints == 1:
            break
    assert checkpoints == 1
    assert [r["given_name"] for r in table.rows.values()] == [None] * 5  # read, not yet written
    for _ in backfill_steps(table, size=2):
        checkpoints += 1
    assert checkpoints == 4  # 1 interrupted + 3 batches of 2, 2, 1
    assert [r["given_name"] for r in table.rows.values()] == ["A", "B", "C", "D", "E"]
    families = [r["family_name"] for r in table.rows.values()]
    assert families == ["One", "Two", "Three", "Four", "Five"]
    assert backfill_read(table, 0, 10) == []
    assert list(backfill_steps(table)) == []


@pytest.mark.unit
@pytest.mark.parametrize(("guarded", "expected"), [(True, "Grace"), (False, "Ada")])
def test_only_a_guarded_backfill_survives_a_concurrent_dual_write(
    guarded: bool, expected: str
) -> None:
    table = initial_table()
    Repository(table, Mode.OLD).create("Ada", "King", "active", 1)
    table.add_column("given_name")
    table.add_column("family_name")
    table.drop_not_null("name")
    dual = Repository(table, Mode.DUAL_READ_OLD)
    for _ in backfill_steps(table, guarded=guarded):  # the batch was read as "Ada King"
        dual.update("cus_1", {"given_name": "Grace", "family_name": "Hopper"})
    assert table.rows[1]["name"] == "Grace Hopper"
    assert table.rows[1]["given_name"] == expected
    assert backfill_write(table, [(1, "Zed Zed")], guarded=True) == 0


# -------------------------------------------------------- plans against the simulation


async def run(plan: list[Step], mode_before: Mode = Mode.OLD) -> Harness:
    table = initial_table()
    state, client = new_state(table, mode_before)
    assert state.fleet.modes == [mode_before] * 3
    harness = Harness(client)
    harness.seed(table, SEED)
    async with client:
        await harness.tick()
        try:
            await harness.drive(execute_plan(plan, table, state.fleet))
        except SchemaError as exc:  # pragma: no cover - plans fail through the API, not here
            harness.failures.append(str(exc))
        await harness.verify()
    return harness


def _bad_plans() -> dict[str, tuple[list[Step], str]]:
    safe = safe_plan()
    assert [type(s) for s in safe][-2:] == [Deploy, DropColumn]
    return {
        "drop_before_switch": ([*safe[:6], safe[7], safe[6]], "uses missing column name"),
        "switch_before_backfill": (
            [safe[0], safe[1], safe[2], safe[3], safe[5], safe[4], safe[6], safe[7]],
            "reads new columns before backfill",
        ),
        "forgot_not_null": ([*safe[:2], *safe[3:]], "inserts without NOT NULL name"),
        "skip_read_switch": (
            [*safe[:5], *safe[6:]],
            "reads rows a live release leaves stale: name",
        ),
        "big_bang": (
            [safe[0], safe[1], Backfill(), Deploy(Mode.NEW), safe[7]],
            "a live release does not write the new columns",
        ),
    }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_the_safe_plan_serves_every_version_through_the_whole_migration() -> None:
    assert plan_violations(safe_plan()) == []
    harness = await run(safe_plan())
    assert harness.failures == []
    assert len(harness.truth) >= len(SEED) + 3 * 20


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize("name", sorted(_bad_plans()))
async def test_every_unsafe_plan_is_flagged_and_really_fails_under_traffic(name: str) -> None:
    plan, reason = _bad_plans()[name]
    violations = plan_violations(plan)
    assert any(reason in v for v in violations), violations
    harness = await run(plan)
    assert harness.failures, f"{name} was flagged but the simulation saw no failure"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_rollback_works_until_the_column_drop_and_not_after() -> None:
    plan = safe_plan()
    assert point_of_no_return(plan) == 7
    assert point_of_no_return(plan[:7]) is None
    before = await run([*plan[:7], Deploy(Mode.DUAL_READ_NEW)])
    assert before.failures == []
    assert plan_violations([*plan[:7], Deploy(Mode.DUAL_READ_NEW)]) == []
    after_plan = [*plan, Deploy(Mode.DUAL_READ_NEW)]
    assert any("uses missing column name" in v for v in plan_violations(after_plan))
    after = await run(after_plan)
    assert after.failures
