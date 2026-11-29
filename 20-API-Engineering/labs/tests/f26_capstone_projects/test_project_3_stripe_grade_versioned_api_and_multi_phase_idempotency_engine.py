"""Acceptance tests for Project 3: versioned transforms, idempotency phases, retirement headers."""

from __future__ import annotations

import asyncio
import contextlib
import json
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING, Any

import httpx
import pytest

from api_labs.f07_versioning_evolution_and_api_guidelines.date_versioning import (
    ApiVersion,
    VersioningError,
)
from api_labs.f07_versioning_evolution_and_api_guidelines.retirement_headers import (
    FieldParseError,
    RetirementPolicy,
    parse_deprecation,
    parse_http_date,
    sf_date_to_datetime,
)
from api_labs.f26_capstone_projects.versioned_idempotent_api import (
    MAX_BODY_BYTES,
    VERSIONS,
    Acquired,
    Engine,
    FencedError,
    IdempotencyStore,
    InFlight,
    ManualClock,
    Mismatch,
    Replay,
    StoredResponse,
    build_engine,
)

if TYPE_CHECKING:
    from collections.abc import Callable

START = datetime(2025, 11, 15, 12, 0, tzinfo=UTC)
HEAD_BODY: dict[str, Any] = {
    "amount": {"value": 1999, "currency": "usd"},
    "payment_method": "pm_card",
}
V1, V2, V3, V4 = VERSIONS


def make() -> tuple[Engine, ManualClock]:
    clock = ManualClock(START)
    return build_engine(clock), clock


def client(engine: Engine) -> httpx.AsyncClient:
    return httpx.AsyncClient(transport=httpx.ASGITransport(app=engine.app), base_url="http://test")


async def post(
    http: httpx.AsyncClient,
    body: dict[str, Any] | None = None,
    key: str | None = "k1",
    version: str | None = V4,
    bearer: str = "tok-acme",
    path: str = "/v1/payments",
) -> httpx.Response:
    headers = {"Authorization": f"Bearer {bearer}"}
    if key is not None:
        headers["Idempotency-Key"] = f'"{key}"'
    if version is not None:
        headers["Api-Version"] = version
    return await http.post(path, json=HEAD_BODY if body is None else body, headers=headers)


async def wait_until(predicate: Callable[[], bool]) -> None:
    for _ in range(1000):
        if predicate():
            return
        await asyncio.sleep(0)
    raise AssertionError("condition never became true")


# --- the four versions ------------------------------------------------------------------------

HEAD_PAYMENT: dict[str, Any] = {
    "id": "pay_1",
    "object": "payment",
    "amount": {"value": 1999, "currency": "usd"},
    "payment_method": "pm_card",
    "status": "succeeded",
}
SHAPES: dict[str, dict[str, Any]] = {
    V1: {"id": "pay_1", "object": "payment", "amount": 1999, "currency": "usd",
         "source": "pm_card", "status": "succeeded"},
    V2: {"id": "pay_1", "object": "payment", "amount": {"value": 1999, "currency": "usd"},
         "source": "pm_card", "status": "succeeded"},
    V3: HEAD_PAYMENT,
    V4: HEAD_PAYMENT,
}  # fmt: skip
REQUEST_SHAPES: dict[str, dict[str, Any]] = {
    V1: {"amount": 1999, "currency": "usd", "source": "pm_card"},
    V2: {"amount": {"value": 1999, "currency": "usd"}, "source": "pm_card"},
    V3: HEAD_BODY,
    V4: HEAD_BODY,
}


@pytest.mark.unit
def test_registry_has_four_dated_versions_oldest_first() -> None:
    engine, _ = make()
    assert [str(v) for v in engine.registry.versions] == list(VERSIONS)
    assert len(engine.registry.changelog()) == 3


@pytest.mark.unit
@pytest.mark.parametrize("version", VERSIONS)
def test_downgrade_renders_each_dated_shape(version: str) -> None:
    engine, _ = make()
    rendered = engine.registry.downgrade(HEAD_PAYMENT, ApiVersion.parse(version))
    assert rendered == SHAPES[version]


@pytest.mark.unit
@pytest.mark.parametrize("version", VERSIONS)
def test_request_upgrade_lifts_each_dated_shape_to_head(version: str) -> None:
    engine, _ = make()
    lifted = engine.registry.upgrade_request(
        "payment", REQUEST_SHAPES[version], ApiVersion.parse(version)
    )
    assert lifted == HEAD_BODY


@pytest.mark.unit
@pytest.mark.parametrize("version", VERSIONS)
def test_upgrade_then_downgrade_is_lossless_for_lossless_changes(version: str) -> None:
    engine, _ = make()
    target = ApiVersion.parse(version)
    head = engine.registry.upgrade_request("payment", REQUEST_SHAPES[version], target)
    echoed = {"id": "pay_1", "object": "payment", **head, "status": "succeeded"}
    assert engine.registry.downgrade(echoed, target) == SHAPES[version]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_old_client_request_reaches_handler_in_head_shape() -> None:
    engine, _ = make()
    async with client(engine) as http:
        response = await post(http, REQUEST_SHAPES[V1], version=V1)
    assert response.status_code == 201
    assert engine.handler_inputs == [HEAD_BODY]
    body = response.json()
    assert body["amount"] == 1999
    assert body["currency"] == "usd"
    assert body["source"] == "pm_card"
    assert "payment_method" not in body
    assert response.headers["api-version"] == V1
    assert response.headers["vary"] == "Api-Version"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_status_downgrade_is_lossy_before_the_widening_version() -> None:
    engine, _ = make()
    big = {**HEAD_BODY, "amount": {"value": 250_000, "currency": "usd"}}
    async with client(engine) as http:
        modern = await post(http, big, key="a", version=V4)
        older = await post(http, big, key="b", version=V3)
    assert modern.json()["status"] == "requires_action"
    assert older.json()["status"] == "pending"
    assert engine.payments["pay_2"]["status"] == "requires_action"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_first_request_pins_account_to_latest_version() -> None:
    engine, _ = make()
    async with client(engine) as http:
        first = await post(http, version=None)
    assert first.headers["api-version"] == V4
    assert str(engine.directory.accounts["acct_acme"].pinned) == V4


@pytest.mark.unit
@pytest.mark.asyncio
async def test_error_body_embeds_a_downgraded_resource() -> None:
    engine, _ = make()
    declined = {**HEAD_BODY, "payment_method": "pm_declined"}
    async with client(engine) as http:
        old_shape = {"amount": 1999, "currency": "usd", "source": "pm_declined"}
        response = await post(http, old_shape, version=V1)
        head = await post(http, declined, key="k2", version=V4)
    assert response.status_code == 402
    assert response.headers["content-type"] == "application/problem+json"
    assert response.json()["payment"]["amount"] == 1999
    assert response.json()["payment"]["source"] == "pm_declined"
    assert head.json()["payment"]["amount"] == {"value": 1999, "currency": "usd"}


# --- idempotency: the request contract (draft-08 Sections 2.1, 2.6, 2.7) ----------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_missing_key_is_400_problem_json_and_does_not_execute() -> None:
    engine, _ = make()
    async with client(engine) as http:
        response = await post(http, key=None)
    assert response.status_code == 400
    assert response.headers["content-type"] == "application/problem+json"
    assert response.json()["type"].endswith("/idempotency-key-missing")
    assert engine.gateway.calls == 0
    assert len(engine.store) == 0


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    "lines",
    [
        ["abc"],  # an sf-token, not an sf-string (draft-08 Section 2.1)
        ["123"],  # an sf-integer
        ['""'],  # empty string
        ['"' + "k" * 256 + '"'],  # one over the 255 limit
        ['"a"', '"b"'],  # two field lines combine into a list: RFC 9651 Section 4.2 fails
        ['"unterminated'],
    ],
)
async def test_malformed_key_is_400_invalid(lines: list[str]) -> None:
    engine, _ = make()
    headers = [("Authorization", "Bearer tok-acme"), *[("Idempotency-Key", v) for v in lines]]
    async with client(engine) as http:
        response = await http.post("/v1/payments", json=HEAD_BODY, headers=headers)
    assert response.status_code == 400
    assert response.json()["type"].endswith("/idempotency-key-invalid")
    assert engine.gateway.calls == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_key_of_exactly_255_characters_is_accepted() -> None:
    engine, _ = make()
    async with client(engine) as http:
        response = await post(http, key="k" * 255)
    assert response.status_code == 201


@pytest.mark.unit
@pytest.mark.asyncio
async def test_retry_replays_the_stored_bytes_without_executing_again() -> None:
    engine, _ = make()
    async with client(engine) as http:
        first = await post(http)
        second = await post(http)
    assert first.status_code == second.status_code == 201
    assert first.content == second.content
    assert "idempotent-replayed" not in first.headers
    assert second.headers["idempotent-replayed"] == "true"
    assert engine.gateway.calls == 1
    assert len(engine.payments) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_respaced_and_reordered_json_is_the_same_request() -> None:
    engine, _ = make()
    reordered = {"payment_method": "pm_card", "amount": {"currency": "usd", "value": 1999}}
    pretty = json.dumps(reordered, indent=4)
    headers = {
        "Authorization": "Bearer tok-acme",
        "Idempotency-Key": '"k1"',
        "Api-Version": V4,
        "Content-Type": "application/json",
    }
    async with client(engine) as http:
        first = await post(http)
        second = await http.post("/v1/payments", content=pretty, headers=headers)
    assert second.status_code == 201
    assert second.headers["idempotent-replayed"] == "true"
    assert second.content == first.content


@pytest.mark.unit
@pytest.mark.asyncio
async def test_same_key_with_different_payload_is_422_and_not_executed() -> None:
    engine, _ = make()
    other = {**HEAD_BODY, "amount": {"value": 2000, "currency": "usd"}}
    async with client(engine) as http:
        await post(http)
        second = await post(http, other)
    assert second.status_code == 422
    assert second.json()["type"].endswith("/idempotency-key-reused")
    assert "idempotent-replayed" not in second.headers
    assert engine.gateway.calls == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_same_key_and_body_at_another_api_version_is_a_different_request() -> None:
    engine, _ = make()
    async with client(engine) as http:
        await post(http, version=V4)
        second = await post(http, version=V3)
    assert second.status_code == 422
    assert engine.gateway.calls == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_concurrent_duplicate_is_409_then_the_retry_replays() -> None:
    engine, _ = make()
    engine.gateway.gate = asyncio.Event()
    async with client(engine) as http:
        original = asyncio.create_task(post(http))
        await wait_until(lambda: engine.gateway.calls == 1)
        duplicate = await post(http)
        assert duplicate.status_code == 409
        assert duplicate.json()["type"].endswith("/idempotency-key-in-flight")
        engine.gateway.gate.set()
        first = await original
        retry = await post(http)
    assert first.status_code == 201
    assert retry.content == first.content
    assert engine.gateway.calls == 1
    assert len(engine.payments) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_keys_are_scoped_to_the_account() -> None:
    engine, _ = make()
    async with client(engine) as http:
        acme = await post(http, bearer="tok-acme")
        globex = await post(http, bearer="tok-globex")
        acme_again = await post(http, bearer="tok-acme")
    assert acme.json()["id"] != globex.json()["id"]
    assert acme_again.content == acme.content
    assert engine.gateway.calls == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unauthenticated_request_creates_no_record() -> None:
    engine, _ = make()
    async with client(engine) as http:
        response = await http.post(
            "/v1/payments", json=HEAD_BODY, headers={"Idempotency-Key": '"k1"'}
        )
    assert response.status_code == 401
    assert len(engine.store) == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_get_ignores_the_idempotency_key() -> None:
    engine, _ = make()
    async with client(engine) as http:
        await post(http)
        response = await http.get(
            "/v1/payments/pay_1",
            headers={
                "Authorization": "Bearer tok-acme",
                "Idempotency-Key": "junk",
                "Api-Version": V4,
            },
        )
    assert response.status_code == 200
    assert len(engine.store) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_key_expires_after_24_hours_and_the_request_runs_again() -> None:
    engine, clock = make()
    async with client(engine) as http:
        await post(http)
        clock.advance(timedelta(hours=23, minutes=59))
        replay = await post(http)
        clock.advance(timedelta(minutes=2))
        again = await post(http)
    assert replay.headers["idempotent-replayed"] == "true"
    assert "idempotent-replayed" not in again.headers
    assert engine.gateway.calls == 2
    assert len(engine.payments) == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_oversize_body_is_413_before_any_record_exists() -> None:
    engine, _ = make()
    async with client(engine) as http:
        response = await http.post(
            "/v1/payments",
            content=b"x" * (MAX_BODY_BYTES + 1),
            headers={"Authorization": "Bearer tok-acme", "Idempotency-Key": '"big"'},
        )
    assert response.status_code == 413
    assert len(engine.store) == 0


# --- idempotency: what is stored, what is not --------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unknown_version_is_not_stored_so_the_key_stays_usable() -> None:
    engine, _ = make()
    async with client(engine) as http:
        bad = await post(http, version="2099-01-01")
        assert bad.status_code == 400
        assert len(engine.store) == 0
        good = await post(http)
    assert good.status_code == 201


@pytest.mark.unit
@pytest.mark.asyncio
async def test_handler_validation_failure_is_abandoned_not_stored() -> None:
    engine, _ = make()
    async with client(engine) as http:
        invalid = await post(http, {"amount": HEAD_BODY["amount"]})
        assert invalid.status_code == 400
        assert len(engine.store) == 0
        corrected = await post(http)
    assert corrected.status_code == 201
    assert "idempotent-replayed" not in corrected.headers


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_returned_failure_after_execution_is_stored_and_replayed() -> None:
    engine, _ = make()
    declined = {**HEAD_BODY, "payment_method": "pm_declined"}
    async with client(engine) as http:
        first = await post(http, declined)
        second = await post(http, declined)
    assert first.status_code == second.status_code == 402
    assert second.content == first.content
    assert second.headers["idempotent-replayed"] == "true"
    assert engine.gateway.calls == 1


# --- idempotency: recovery points, lease, fencing -----------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_crash_after_checkpoint_resumes_without_calling_the_gateway_again() -> None:
    engine, _ = make()
    engine.faults.once.add("after_checkpoint")
    async with client(engine) as http:
        crashed = await post(http)
        assert crashed.status_code == 500
        assert "idempotent-replayed" not in crashed.headers
        record = engine.store.get("acct_acme", "k1")
        assert record is not None
        assert set(record.checkpoints) == {"payment_id", "charge_id"}
        retried = await post(http)
    assert retried.status_code == 201
    assert engine.gateway.calls == 1
    assert list(engine.payments) == ["pay_1"]
    assert record.epoch == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_crash_before_checkpoint_repeats_the_call_with_the_same_downstream_key() -> None:
    engine, _ = make()
    engine.faults.once.add("after_gateway_call")
    async with client(engine) as http:
        crashed = await post(http)
        assert crashed.status_code == 500
        retried = await post(http)
    assert retried.status_code == 201
    assert engine.gateway.calls == 2
    assert len(engine.gateway.charges) == 1
    assert retried.json()["charge"] == "ch_1"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_killed_request_holds_the_lease_until_it_expires_then_resumes() -> None:
    engine, clock = make()
    engine.gateway.gate = asyncio.Event()
    async with client(engine) as http:
        doomed = asyncio.create_task(post(http))
        await wait_until(lambda: engine.gateway.calls == 1)
        doomed.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await doomed
        engine.gateway.gate = None
        blocked = await post(http)
        assert blocked.status_code == 409
        clock.advance(timedelta(seconds=31))
        resumed = await post(http)
    assert resumed.status_code == 201
    assert resumed.json()["id"] == "pay_1"
    assert list(engine.payments) == ["pay_1"]
    record = engine.store.get("acct_acme", "k1")
    assert record is not None
    assert record.epoch == 2


@pytest.mark.unit
def test_a_taken_over_worker_is_fenced_out() -> None:
    clock = ManualClock(START)
    store = IdempotencyStore(clock, lease=timedelta(seconds=10))
    zombie = store.reserve("acct", "k", "fp")
    assert isinstance(zombie, Acquired)
    assert isinstance(store.reserve("acct", "k", "fp"), InFlight)
    clock.advance(timedelta(seconds=11))
    successor = store.reserve("acct", "k", "fp")
    assert isinstance(successor, Acquired)
    assert successor.resumed
    assert successor.epoch == 2
    winner = StoredResponse(201, (), b"winner")
    store.complete(successor.record, successor.epoch, winner)
    with pytest.raises(FencedError):
        store.complete(zombie.record, zombie.epoch, StoredResponse(201, (), b"zombie"))
    with pytest.raises(FencedError):
        store.checkpoint(zombie.record, zombie.epoch, "charge_id", "ch_zombie")
    again = store.reserve("acct", "k", "fp")
    assert isinstance(again, Replay)
    assert again.response.body == b"winner"
    assert isinstance(store.reserve("acct", "k", "other"), Mismatch)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_replay_returns_the_original_version_even_after_the_account_upgrades() -> None:
    engine, clock = make()
    account = engine.directory.account_of(engine.directory.credentials["tok-acme"])
    account.pinned = ApiVersion.parse(V2)
    async with client(engine) as http:
        first = await post(http, REQUEST_SHAPES[V2], version=None)
        account.upgrade(ApiVersion.parse(V4), clock())
        replay = await post(http, REQUEST_SHAPES[V2], version=None)
        fresh = await http.get("/v1/payments/pay_1", headers={"Authorization": "Bearer tok-acme"})
    assert first.json()["source"] == "pm_card"
    assert replay.content == first.content
    assert replay.headers["api-version"] == V2
    assert fresh.headers["api-version"] == V4
    assert fresh.json()["payment_method"] == "pm_card"


# --- RFC 9745 Deprecation and RFC 8594 Sunset ---------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_deprecated_version_carries_exact_deprecation_sunset_and_link() -> None:
    engine, _ = make()
    async with client(engine) as http:
        response = await post(http, REQUEST_SHAPES[V1], version=V1)
    assert response.headers["deprecation"] == "@1743465600"
    assert response.headers["sunset"] == "Thu, 01 Jan 2026 00:00:00 GMT"
    assert response.headers["link"] == (
        '<https://api.example.test/docs/deprecation>; rel="deprecation"; type="text/html", '
        '<https://api.example.test/docs/sunset>; rel="sunset"; type="text/html"'
    )


@pytest.mark.unit
@pytest.mark.asyncio
async def test_supported_versions_carry_no_retirement_headers() -> None:
    engine, _ = make()
    async with client(engine) as http:
        response = await post(http, version=V4)
    for name in ("deprecation", "sunset", "link"):
        assert name not in response.headers


@pytest.mark.unit
@pytest.mark.asyncio
async def test_replay_gets_the_current_schedule_not_the_one_stored_with_the_body() -> None:
    engine, _ = make()
    async with client(engine) as http:
        first = await post(http, REQUEST_SHAPES[V1], version=V1)
        engine.policies[V1] = RetirementPolicy(
            deprecated_at=datetime(2025, 4, 1, tzinfo=UTC),
            sunset_at=datetime(2027, 1, 1, tzinfo=UTC),
        )
        replay = await post(http, REQUEST_SHAPES[V1], version=V1)
    assert replay.headers["idempotent-replayed"] == "true"
    assert replay.content == first.content
    assert first.headers["sunset"] == "Thu, 01 Jan 2026 00:00:00 GMT"
    assert replay.headers["sunset"] == "Fri, 01 Jan 2027 00:00:00 GMT"
    assert "link" not in replay.headers


@pytest.mark.unit
@pytest.mark.asyncio
async def test_in_flight_409_carries_no_retirement_headers_because_no_version_resolved() -> None:
    engine, _ = make()
    engine.gateway.gate = asyncio.Event()
    async with client(engine) as http:
        original = asyncio.create_task(post(http, REQUEST_SHAPES[V1], version=V1))
        await wait_until(lambda: engine.gateway.calls == 1)
        conflict = await post(http, REQUEST_SHAPES[V1], version=V1)
        engine.gateway.gate.set()
        await original
    assert conflict.status_code == 409
    assert "deprecation" not in conflict.headers


@pytest.mark.unit
@pytest.mark.asyncio
async def test_past_sunset_the_version_is_410_with_headers_and_not_stored() -> None:
    engine, clock = make()
    clock.now = datetime(2026, 1, 2, tzinfo=UTC)
    async with client(engine) as http:
        gone = await post(http, REQUEST_SHAPES[V1], version=V1)
        still = await post(http, version=V4)
    assert gone.status_code == 410
    assert gone.headers["sunset"] == "Thu, 01 Jan 2026 00:00:00 GMT"
    assert gone.headers["deprecation"] == "@1743465600"
    assert engine.gateway.calls == 1
    assert still.status_code == 201
    assert len(engine.store) == 1


@pytest.mark.unit
def test_every_policy_sunsets_no_earlier_than_it_deprecates() -> None:
    engine, _ = make()
    for policy in engine.policies.values():
        assert policy.sunset_at is not None
        assert policy.sunset_at >= policy.deprecated_at
    with pytest.raises(ValueError, match="RFC 9745 Section 4"):
        RetirementPolicy(
            deprecated_at=datetime(2026, 1, 1, tzinfo=UTC),
            sunset_at=datetime(2025, 1, 1, tzinfo=UTC),
        )


@pytest.mark.unit
def test_rfc_9745_examples_epoch_and_the_utc_zone_name_in_its_sunset_example() -> None:
    deprecated = sf_date_to_datetime(parse_deprecation("@1688169599"))
    assert deprecated == datetime(2023, 6, 30, 23, 59, 59, tzinfo=UTC)
    # RFC 9745 Section 4 prints `Sunset: Sun, 30 Jun 2024 23:59:59 UTC`; RFC 9110
    # Section 5.6.7 requires the zone name GMT, so a strict parser refuses the example.
    with pytest.raises(FieldParseError):
        parse_http_date("Sun, 30 Jun 2024 23:59:59 UTC", now=START)
    assert parse_http_date("Sun, 30 Jun 2024 23:59:59 GMT", now=START).year == 2024


@pytest.mark.unit
def test_unknown_version_text_is_a_versioning_error() -> None:
    engine, _ = make()
    with pytest.raises(VersioningError):
        engine.registry.resolve("2024-01-16")
