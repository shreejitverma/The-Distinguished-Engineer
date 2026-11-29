"""Proofs for the double-entry ledger drill: conservation under concurrent retrying clients."""

from __future__ import annotations

import asyncio
import random
import threading
from concurrent.futures import ThreadPoolExecutor
from typing import TYPE_CHECKING, Any

import httpx
import pytest

from api_labs.f25_interview_drills_and_design_reviews.ledger_payments import (
    HOLDING,
    SETTLEMENT,
    WORLD,
    Ledger,
    LockMode,
    OutboxRelay,
    Outcome,
    ProblemError,
    PspGateway,
    PspNetworkDropError,
    SimulatedCrashError,
    TransferRequest,
    WebhookReceiver,
    create_app,
    parse_idempotency_key,
    sign_webhook,
)

if TYPE_CHECKING:
    from pathlib import Path

WALLETS = ("alice", "bob", "carol", "dave", "erin", "frank")
INITIAL = 1_000
MODES: tuple[LockMode, ...] = ("pessimistic", "optimistic", "atomic")
SECRET = b"lab-secret-0123456789abcdef"


@pytest.fixture
def ledger(tmp_path: Path) -> Ledger:
    led = Ledger(str(tmp_path / "ledger.db"), max_attempts=500)
    led.init()
    led.open_account(WORLD, "USD", allow_negative=True)
    led.open_account(HOLDING, "USD")
    led.open_account(SETTLEMENT, "USD")
    for i, name in enumerate(WALLETS):
        led.open_account(name, "USD")
        led.fund(f"seed-{i}", name, INITIAL)
    return led


def req(source: str, destination: str, amount: int) -> TransferRequest:
    return TransferRequest(source, destination, amount, "USD")


def balances(led: Ledger) -> dict[str, int]:
    return {n: led.account(n).balance for n in (*WALLETS, HOLDING, SETTLEMENT, WORLD)}


def assert_conserved(led: Ledger) -> dict[str, Any]:
    report = led.audit()
    assert report["sum"] == 0
    assert report["unbalanced"] == []
    assert report["drift"] == []
    assert sum(balances(led).values()) == 0
    return report


# ---- header parsing ---------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.parametrize(
    ("raw", "expected"),
    [('"abc-123"', "abc-123"), ('"a\\"b"', 'a"b'), ('  "x"  ', "x"), ('"a\\\\b"', "a\\b")],
)
def test_key_header_accepts_rfc9651_strings(raw: str, expected: str) -> None:
    assert parse_idempotency_key(raw) == expected


@pytest.mark.unit
@pytest.mark.parametrize(
    "raw",
    [
        None,
        "bare-token",
        '""',
        '"unterminated',
        '"bad\\xescape"',
        '"tab\there"',
        '"' + "k" * 256 + '"',
    ],
)
def test_key_header_rejects_everything_else(raw: str | None) -> None:
    with pytest.raises(ProblemError) as info:
        parse_idempotency_key(raw)
    assert info.value.status == 400


# ---- single-transaction transfer ----------------------------------------------------------


@pytest.mark.unit
@pytest.mark.parametrize("mode", MODES)
def test_transfer_posts_two_balanced_postings_and_one_event(ledger: Ledger, mode: LockMode) -> None:
    out = ledger.transfer("t1", "k1", req("alice", "bob", 250), mode)
    assert out.status == 201
    assert ledger.account("alice").balance == INITIAL - 250
    assert ledger.account("bob").balance == INITIAL + 250
    report = assert_conserved(ledger)
    assert report["transfers"] == len(WALLETS) + 1
    assert report["events"] == 1


@pytest.mark.unit
@pytest.mark.parametrize("mode", MODES)
def test_replay_returns_stored_response_and_posts_nothing_new(
    ledger: Ledger, mode: LockMode
) -> None:
    first = ledger.transfer("t1", "k1", req("alice", "bob", 100), mode)
    again = ledger.transfer("t1", "k1", req("alice", "bob", 100), mode)
    assert (again.status, again.body, again.replayed) == (first.status, first.body, True)
    assert ledger.account("alice").balance == INITIAL - 100
    assert assert_conserved(ledger)["events"] == 1


@pytest.mark.unit
def test_same_key_with_other_payload_is_rejected_and_changes_nothing(ledger: Ledger) -> None:
    ledger.transfer("t1", "k1", req("alice", "bob", 100))
    with pytest.raises(ProblemError) as info:
        ledger.transfer("t1", "k1", req("alice", "bob", 101))
    assert (info.value.status, info.value.code) == (422, "idempotency-key-reused")
    assert ledger.account("alice").balance == INITIAL - 100


@pytest.mark.unit
def test_keys_are_scoped_per_tenant(ledger: Ledger) -> None:
    one = ledger.transfer("tenant-a", "k1", req("alice", "bob", 10))
    two = ledger.transfer("tenant-b", "k1", req("alice", "bob", 20))
    assert not one.replayed
    assert not two.replayed
    assert ledger.account("alice").balance == INITIAL - 30


@pytest.mark.unit
@pytest.mark.parametrize("mode", MODES)
def test_insufficient_funds_is_declined_stored_and_posts_nothing(
    ledger: Ledger, mode: LockMode
) -> None:
    out = ledger.transfer("t1", "k1", req("alice", "bob", INITIAL + 1), mode)
    assert (out.status, out.body["type"]) == (422, "insufficient-funds")
    assert ledger.transfer("t1", "k1", req("alice", "bob", INITIAL + 1), mode).replayed
    assert ledger.account("alice").balance == INITIAL
    assert assert_conserved(ledger)["events"] == 0


@pytest.mark.unit
@pytest.mark.parametrize("mode", MODES)
def test_decline_after_the_credit_leg_was_written_leaves_no_partial_write(
    ledger: Ledger, mode: LockMode
) -> None:
    # "alice" sorts before "frank", so the atomic mode writes the credit leg first.
    out = ledger.transfer("t1", "k1", req("frank", "alice", INITIAL + 1), mode)
    assert out.status == 422
    assert ledger.account("alice").balance == INITIAL
    assert ledger.account("alice").version == 1
    assert ledger.account("frank").version == 1
    assert_conserved(ledger)


@pytest.mark.unit
def test_unknown_account_is_404_and_does_not_burn_the_key(ledger: Ledger) -> None:
    with pytest.raises(ProblemError) as info:
        ledger.transfer("t1", "k1", req("alice", "nobody", 10))
    assert info.value.status == 404
    assert ledger.transfer("t1", "k1", req("alice", "bob", 10)).status == 201


@pytest.mark.unit
def test_database_check_constraint_is_the_last_line_against_overdraft(ledger: Ledger) -> None:
    import sqlite3
    from contextlib import closing

    with closing(ledger.connect()) as conn, pytest.raises(sqlite3.IntegrityError):
        conn.execute("UPDATE accounts SET balance = -1 WHERE id = 'alice'")


@pytest.mark.unit
def test_failure_after_postings_rolls_back_everything(
    ledger: Ledger, monkeypatch: pytest.MonkeyPatch
) -> None:
    def boom(*_: object) -> None:
        raise RuntimeError("process died before COMMIT")

    monkeypatch.setattr(Ledger, "_emit", staticmethod(boom))
    with pytest.raises(RuntimeError):
        ledger.transfer("t1", "k1", req("alice", "bob", 100))
    monkeypatch.undo()
    assert ledger.account("alice").balance == INITIAL
    assert assert_conserved(ledger)["transfers"] == len(WALLETS)
    assert ledger.transfer("t1", "k1", req("alice", "bob", 100)).status == 201


@pytest.mark.unit
def test_audit_detects_a_corrupted_balance(ledger: Ledger) -> None:
    from contextlib import closing

    with closing(ledger.connect()) as conn:
        conn.execute("UPDATE accounts SET balance = balance + 1 WHERE id = 'alice'")
    assert ledger.audit()["drift"] == ["alice"]


# ---- locking modes under contention -------------------------------------------------------


@pytest.mark.unit
def test_optimistic_mode_detects_a_stale_read_and_retries_once(ledger: Ledger) -> None:
    barrier = threading.Barrier(2, timeout=10)
    waited: set[int] = set()

    def hook() -> None:
        ident = threading.get_ident()
        if ident not in waited:
            waited.add(ident)
            barrier.wait()

    ledger.read_hook = hook
    jobs: list[tuple[str, str]] = [("k1", "bob"), ("k2", "carol")]

    def run(job: tuple[str, str]) -> Outcome:
        return ledger.transfer("t1", job[0], req("alice", job[1], 100), "optimistic")

    with ThreadPoolExecutor(max_workers=2) as pool:
        outs = list(pool.map(run, jobs))
    assert [o.status for o in outs] == [201, 201]
    assert sum(o.conflicts for o in outs) == 1
    assert ledger.account("alice").balance == INITIAL - 200
    assert_conserved(ledger)


@pytest.mark.unit
@pytest.mark.parametrize("mode", MODES)
def test_concurrent_debits_never_overdraw(ledger: Ledger, mode: LockMode) -> None:
    def one(i: int) -> Outcome:
        return ledger.transfer("t1", f"k{i}", req("alice", "bob", 300), mode)

    with ThreadPoolExecutor(max_workers=10) as pool:
        outs = list(pool.map(one, range(10)))
    assert sorted(o.status for o in outs) == [201] * 3 + [422] * 7
    assert ledger.account("alice").balance == INITIAL - 900
    assert_conserved(ledger)


@pytest.mark.unit
@pytest.mark.parametrize("mode", MODES)
def test_fifty_retrying_clients_conserve_money(ledger: Ledger, mode: LockMode) -> None:
    rng = random.Random(25)  # noqa: S311 - seeded for a reproducible workload, not security
    plans: list[tuple[str, TransferRequest]] = []
    for i in range(50):
        src, dst = rng.sample(WALLETS, 2)
        plans.append((f"client-{i}", req(src, dst, rng.randint(1, 400))))

    def attempt(job: tuple[str, TransferRequest, int]) -> tuple[str, Outcome]:
        key, request, _copy = job
        return key, ledger.transfer("t1", key, request, mode)

    jobs: list[tuple[str, TransferRequest, int]] = [
        (k, r, c) for k, r in plans for c in range(3)
    ]  # every client sends 3 copies
    with ThreadPoolExecutor(max_workers=24) as pool:
        results = list(pool.map(attempt, jobs))

    by_key: dict[str, list[Outcome]] = {}
    for key, outcome in results:
        by_key.setdefault(key, []).append(outcome)
    assert len(by_key) == 50
    for outcomes in by_key.values():
        assert len({(o.status, str(sorted(o.body.items()))) for o in outcomes}) == 1
        assert sum(not o.replayed for o in outcomes) == 1
    posted = sum(outs[0].status == 201 for outs in by_key.values())
    assert 0 < posted <= 50
    report = assert_conserved(ledger)
    assert report["transfers"] == len(WALLETS) + posted
    assert report["events"] == posted
    assert all(v >= 0 for n, v in balances(ledger).items() if n != WORLD)
    assert balances(ledger)[WORLD] == -INITIAL * len(WALLETS)
    if mode == "pessimistic":
        assert sum(o.conflicts for _, o in results) == 0


# ---- multi-phase payout -------------------------------------------------------------------


@pytest.mark.unit
def test_payout_runs_hold_foreign_call_settle(ledger: Ledger) -> None:
    psp = PspGateway()
    out = ledger.payout("t1", "p1", req("alice", "bank-1", 400), psp)
    assert (out.status, out.body["status"]) == (201, "paid")
    assert psp.executed.keys() == {next(iter(psp.executed))}
    b = balances(ledger)
    assert (b["alice"], b[HOLDING], b[SETTLEMENT]) == (INITIAL - 400, 0, 400)
    assert assert_conserved(ledger)["events"] == 1
    again = ledger.payout("t1", "p1", req("alice", "bank-1", 400), psp)
    assert again.replayed
    assert psp.calls == 1


@pytest.mark.unit
@pytest.mark.parametrize(
    ("crash_at", "total_calls"),
    [("after_hold", 1), ("after_psp", 2), ("after_record", 1)],
)
def test_payout_resumes_from_its_recovery_point_after_a_crash(
    ledger: Ledger, crash_at: str, total_calls: int
) -> None:
    psp = PspGateway()
    with pytest.raises(SimulatedCrashError):
        ledger.payout("t1", "p1", req("alice", "bank-1", 400), psp, crash_at=crash_at)
    mid = balances(ledger)
    assert mid[HOLDING] == 400  # funds are parked, never lost, while the worker is dead
    assert_conserved(ledger)
    out = ledger.payout("t1", "p1", req("alice", "bank-1", 400), psp)
    assert out.status == 201
    # after_psp re-calls the processor (phase still HELD); after_record resumes at PSP_DONE.
    assert psp.calls == total_calls
    assert len(psp.executed) == 1
    assert (balances(ledger)[HOLDING], balances(ledger)[SETTLEMENT]) == (0, 400)
    assert_conserved(ledger)


@pytest.mark.unit
def test_unknown_processor_outcome_is_resolved_by_retrying_the_same_key(ledger: Ledger) -> None:
    psp = PspGateway()
    psp.drop_after_execute = True
    with pytest.raises(PspNetworkDropError):
        ledger.payout("t1", "p1", req("alice", "bank-1", 400), psp)
    assert len(psp.executed) == 1
    assert ledger.payout("t1", "p1", req("alice", "bank-1", 400), psp).status == 201
    assert len(psp.executed) == 1
    assert balances(ledger)[SETTLEMENT] == 400
    assert_conserved(ledger)


@pytest.mark.unit
def test_declined_payout_releases_the_hold(ledger: Ledger) -> None:
    psp = PspGateway()
    psp.decline_next = True
    out = ledger.payout("t1", "p1", req("alice", "bank-1", 400), psp)
    assert (out.status, out.body["type"]) == (422, "payout-declined")
    b = balances(ledger)
    assert (b["alice"], b[HOLDING], b[SETTLEMENT]) == (INITIAL, 0, 0)
    assert_conserved(ledger)


@pytest.mark.unit
def test_concurrent_duplicate_payouts_settle_once(ledger: Ledger) -> None:
    psp = PspGateway()

    def run(_: int) -> Outcome:
        return ledger.payout("t1", "p1", req("alice", "bank-1", 400), psp)

    with ThreadPoolExecutor(max_workers=10) as pool:
        outs = list(pool.map(run, range(10)))
    assert {o.status for o in outs} == {201}
    assert len(psp.executed) == 1
    assert balances(ledger)[SETTLEMENT] == 400
    assert assert_conserved(ledger)["events"] == 1


# ---- outbox and webhooks ------------------------------------------------------------------


class Clock:
    def __init__(self) -> None:
        self.now = 1_800_000_000.0

    def __call__(self) -> float:
        return self.now


@pytest.mark.unit
def test_relay_delivers_signed_events_in_commit_order(ledger: Ledger) -> None:
    clock = Clock()
    receiver = WebhookReceiver(SECRET, clock)
    relay = OutboxRelay(ledger, receiver.receive, SECRET, clock)
    for i in range(3):
        ledger.transfer("t1", f"k{i}", req("alice", "bob", 10))
    assert relay.drain() == 3
    assert [e["sequence"] for e in receiver.handled] == [1, 2, 3]
    assert relay.drain() == 0


@pytest.mark.unit
def test_crash_between_send_and_mark_duplicates_and_receiver_dedupes(ledger: Ledger) -> None:
    clock = Clock()
    receiver = WebhookReceiver(SECRET, clock)
    relay = OutboxRelay(ledger, receiver.receive, SECRET, clock)
    ledger.transfer("t1", "k1", req("alice", "bob", 10))

    def die(_: str) -> None:
        raise SimulatedCrashError("after send")

    with pytest.raises(SimulatedCrashError):
        relay.drain(after_send=die)
    assert relay.drain() == 1
    assert receiver.deliveries == 2
    assert len(receiver.handled) == 1


@pytest.mark.unit
def test_failed_delivery_backs_off_and_is_retried_when_due(ledger: Ledger) -> None:
    clock = Clock()
    receiver = WebhookReceiver(b"wrong-secret-wrong-secret-xx", clock)
    relay = OutboxRelay(ledger, receiver.receive, SECRET, clock)
    ledger.transfer("t1", "k1", req("alice", "bob", 10))
    assert relay.drain() == 0
    assert relay.drain() == 0  # not due yet: 5 s backoff
    receiver.secret = SECRET
    clock.now += 4
    assert relay.drain() == 0
    clock.now += 2
    assert relay.drain() == 1


@pytest.mark.unit
def test_receiver_rejects_tampered_body_and_stale_timestamp() -> None:
    clock = Clock()
    receiver = WebhookReceiver(SECRET, clock)
    body = b'{"amount":1}'
    stamp = int(clock.now)
    good = sign_webhook(SECRET, "evt_1", stamp, body)
    assert good.startswith("v1,")
    with pytest.raises(ProblemError, match="signature"):
        receiver.receive("evt_1", stamp, good, b'{"amount":9}')
    with pytest.raises(ProblemError, match="timestamp"):
        receiver.receive(
            "evt_1", stamp - 301, sign_webhook(SECRET, "evt_1", stamp - 301, body), body
        )
    receiver.receive("evt_1", stamp, good, body)
    assert len(receiver.handled) == 1


# ---- HTTP surface -------------------------------------------------------------------------


def client(led: Ledger, psp: PspGateway, mode: LockMode = "pessimistic") -> httpx.AsyncClient:
    transport = httpx.ASGITransport(app=create_app(led, psp, mode))
    return httpx.AsyncClient(transport=transport, base_url="http://test")


PAYLOAD = {"source": "alice", "destination": "bob", "amount": 100, "currency": "USD"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_http_problem_details_for_missing_malformed_and_reused_keys(ledger: Ledger) -> None:
    async with client(ledger, PspGateway()) as http:
        missing = await http.post("/v1/transfers", json=PAYLOAD)
        bare = await http.post("/v1/transfers", json=PAYLOAD, headers={"Idempotency-Key": "abc"})
        ok = await http.post("/v1/transfers", json=PAYLOAD, headers={"Idempotency-Key": '"abc"'})
        other = {**PAYLOAD, "amount": 101}
        reused = await http.post("/v1/transfers", json=other, headers={"Idempotency-Key": '"abc"'})
    assert (missing.status_code, bare.status_code, ok.status_code, reused.status_code) == (
        400,
        400,
        201,
        422,
    )
    assert reused.headers["content-type"] == "application/problem+json"
    assert reused.json()["type"].endswith("/idempotency-key-reused")


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    "bad",
    [
        {**PAYLOAD, "amount": 1.5},
        {**PAYLOAD, "amount": True},
        {**PAYLOAD, "amount": 2**53},
        {**PAYLOAD, "currency": "usd"},
        {**PAYLOAD, "destination": "alice"},
    ],
)
async def test_http_validation_rejects_bad_money_before_any_work(
    ledger: Ledger, bad: dict[str, Any]
) -> None:
    async with client(ledger, PspGateway()) as http:
        resp = await http.post("/v1/transfers", json=bad, headers={"Idempotency-Key": '"v"'})
    assert resp.status_code == 400
    assert assert_conserved(ledger)["events"] == 0


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize("mode", MODES)
async def test_http_fifty_clients_with_retries_conserve_money(
    ledger: Ledger, mode: LockMode
) -> None:
    rng = random.Random(7)  # noqa: S311 - seeded workload
    plans: list[tuple[str, dict[str, Any]]] = []
    for i in range(50):
        src, dst = rng.sample(WALLETS, 2)
        plans.append(
            (
                f'"c{i}"',
                {
                    "source": src,
                    "destination": dst,
                    "amount": rng.randint(1, 300),
                    "currency": "USD",
                },
            )
        )
    async with client(ledger, PspGateway(), mode) as http:
        calls = [
            http.post("/v1/transfers", json=body, headers={"Idempotency-Key": key})
            for key, body in plans
            for _ in range(2)
        ]
        responses = await asyncio.gather(*calls)
    assert {r.status_code for r in responses} <= {201, 422}
    replayed = sum(r.headers.get("Idempotent-Replayed") == "true" for r in responses)
    assert replayed == 50
    posted = sum(r.status_code == 201 for r in responses) // 2
    report = assert_conserved(ledger)
    assert report["events"] == posted


@pytest.mark.unit
@pytest.mark.asyncio
async def test_http_payout_maps_unknown_outcome_to_503_then_resolves_on_retry(
    ledger: Ledger,
) -> None:
    psp = PspGateway()
    psp.drop_after_execute = True
    body = {**PAYLOAD, "destination": "bank-1", "amount": 400}
    async with client(ledger, psp) as http:
        first = await http.post("/v1/payouts", json=body, headers={"Idempotency-Key": '"p1"'})
        second = await http.post("/v1/payouts", json=body, headers={"Idempotency-Key": '"p1"'})
        account = await http.get("/v1/accounts/alice")
        missing = await http.get("/v1/accounts/nobody")
    assert (first.status_code, second.status_code) == (503, 201)
    assert len(psp.executed) == 1
    assert account.json()["balance"] == INITIAL - 400
    assert account.headers["etag"].startswith('"')
    assert missing.status_code == 404
