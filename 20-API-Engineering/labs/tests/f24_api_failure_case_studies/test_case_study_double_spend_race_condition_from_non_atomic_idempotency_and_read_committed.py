"""Lab for the double-spend case study: the race, each partial fix, and the complete fix."""

from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING

import httpx
import pytest

from api_labs.f24_api_failure_case_studies.double_spend_race import (
    FIXED,
    NAIVE,
    BalanceStrategy,
    IdempotencyStrategy,
    Strategy,
    UniqueViolation,
    audit,
    build_app,
    new_database,
    sqlite_idempotency_race,
    sqlite_overdraft_race,
)

if TYPE_CHECKING:
    from collections.abc import Sequence
    from pathlib import Path

    from api_labs.f24_api_failure_case_studies.double_spend_race import Database

ACCOUNT = "acct"
OPENING = 100
AMOUNT = 30
BURST = 10


async def burst(
    db: Database, strategy: Strategy, requests: Sequence[tuple[str, int]]
) -> list[httpx.Response]:
    """Fire every request at once through the real ASGI app and wait for all replies."""
    app = build_app(db, strategy)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        return list(
            await asyncio.gather(
                *(
                    client.post(
                        f"/accounts/{ACCOUNT}/withdrawals",
                        json={"amount": amount},
                        headers={"Idempotency-Key": key},
                    )
                    for key, amount in requests
                )
            )
        )


def same_key(n: int = BURST) -> list[tuple[str, int]]:
    return [("key-1", AMOUNT)] * n


def distinct_keys(n: int = BURST) -> list[tuple[str, int]]:
    return [(f"key-{i}", AMOUNT) for i in range(n)]


def statuses(responses: Sequence[httpx.Response]) -> list[int]:
    return [r.status_code for r in responses]


# --- the model: each behavior the failure depends on -------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_read_committed_select_ignores_uncommitted_writes_then_sees_the_commit() -> None:
    db = new_database(NAIVE, {ACCOUNT: OPENING})
    writer, reader = db.begin(), db.begin()
    await writer.debit(ACCOUNT, 40)
    assert await reader.select_balance(ACCOUNT) == OPENING
    await writer.commit()
    assert await reader.select_balance(ACCOUNT) == OPENING - 40


@pytest.mark.unit
@pytest.mark.asyncio
async def test_second_updater_waits_for_the_row_lock_then_applies_to_the_newest_value() -> None:
    db = new_database(NAIVE, {ACCOUNT: OPENING})
    first, second = db.begin(), db.begin()
    await first.debit(ACCOUNT, 10)
    pending = asyncio.ensure_future(second.debit(ACCOUNT, 10))
    for _ in range(5):
        await asyncio.sleep(0)
    assert not pending.done()
    await first.commit()
    assert await pending == OPENING - 20
    await second.commit()
    assert db.balances[ACCOUNT] == OPENING - 20


@pytest.mark.unit
@pytest.mark.asyncio
async def test_select_for_update_blocks_the_second_locker_until_the_first_finishes() -> None:
    db = new_database(NAIVE, {ACCOUNT: OPENING})
    first, second = db.begin(), db.begin()
    await first.select_balance_for_update(ACCOUNT)
    pending = asyncio.ensure_future(second.select_balance_for_update(ACCOUNT))
    for _ in range(5):
        await asyncio.sleep(0)
    assert not pending.done()
    first.rollback()
    assert await pending == OPENING


@pytest.mark.unit
@pytest.mark.asyncio
async def test_on_conflict_do_nothing_waits_for_an_open_claim_then_loses() -> None:
    db = new_database(FIXED, {ACCOUNT: OPENING})
    winner, loser = db.begin(), db.begin()
    assert await winner.insert_idempotency("k", None, on_conflict_do_nothing=True)
    pending = asyncio.ensure_future(
        loser.insert_idempotency("k", None, on_conflict_do_nothing=True)
    )
    for _ in range(5):
        await asyncio.sleep(0)
    assert not pending.done()
    await winner.commit()
    assert await pending is False


@pytest.mark.unit
@pytest.mark.asyncio
async def test_on_conflict_do_nothing_inserts_after_holder_rolls_back() -> None:
    db = new_database(FIXED, {ACCOUNT: OPENING})
    holder, waiter = db.begin(), db.begin()
    assert await holder.insert_idempotency("k", None, on_conflict_do_nothing=True)
    pending = asyncio.ensure_future(
        waiter.insert_idempotency("k", None, on_conflict_do_nothing=True)
    )
    for _ in range(5):
        await asyncio.sleep(0)
    holder.rollback()
    assert await pending is True


@pytest.mark.unit
@pytest.mark.asyncio
async def test_plain_unique_insert_raises_after_holder_commits() -> None:
    db = new_database(FIXED, {ACCOUNT: OPENING})
    holder, other = db.begin(), db.begin()
    await holder.insert_idempotency("k", None, on_conflict_do_nothing=False)
    pending = asyncio.ensure_future(
        other.insert_idempotency("k", None, on_conflict_do_nothing=False)
    )
    await asyncio.sleep(0)
    await holder.commit()
    with pytest.raises(UniqueViolation):
        await pending


@pytest.mark.unit
@pytest.mark.asyncio
async def test_an_index_less_table_accepts_duplicate_keys() -> None:
    db = new_database(NAIVE, {ACCOUNT: OPENING})
    first, second = db.begin(), db.begin()
    assert await first.insert_idempotency("k", None, on_conflict_do_nothing=False)
    assert await second.insert_idempotency("k", None, on_conflict_do_nothing=False)
    await first.commit()
    await second.commit()
    assert [row.key for row in db.idempotency_rows] == ["k", "k"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_sequence_is_not_rolled_back_so_a_failed_transaction_leaves_a_gap() -> None:
    db = new_database(NAIVE, {ACCOUNT: OPENING})
    failed = db.begin()
    assert await failed.insert_ledger(ACCOUNT, 1, "k") == 1
    failed.rollback()
    ok = db.begin()
    assert await ok.insert_ledger(ACCOUNT, 1, "k") == 2


# --- the failure: sequential tests pass, concurrent traffic does not ---------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_sequential_retry_replays_even_with_the_naive_handler() -> None:
    db = new_database(NAIVE, {ACCOUNT: OPENING})
    first = (await burst(db, NAIVE, same_key(1)))[0]
    retry = (await burst(db, NAIVE, same_key(1)))[0]
    assert first.status_code == retry.status_code == 201
    assert first.json() == retry.json()
    assert audit(db, ACCOUNT).ledger_rows == 1
    assert db.balances[ACCOUNT] == OPENING - AMOUNT


@pytest.mark.unit
@pytest.mark.asyncio
async def test_naive_handler_charges_ten_times_for_one_key_sent_ten_times_at_once() -> None:
    db = new_database(NAIVE, {ACCOUNT: OPENING})
    responses = await burst(db, NAIVE, same_key())
    report = audit(db, ACCOUNT)
    assert statuses(responses) == [201] * BURST
    assert report.ledger_rows == BURST
    assert report.max_rows_per_key == BURST
    assert report.balance == OPENING - BURST * AMOUNT == -200
    assert report.overdrawn
    assert report.conserved


@pytest.mark.unit
@pytest.mark.asyncio
async def test_naive_handler_overdraws_with_ten_distinct_keys() -> None:
    db = new_database(NAIVE, {ACCOUNT: OPENING})
    responses = await burst(db, NAIVE, distinct_keys())
    report = audit(db, ACCOUNT)
    assert statuses(responses) == [201] * BURST
    assert report.balance == -200
    assert report.max_rows_per_key == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_the_race_is_deterministic_across_repeated_runs() -> None:
    balances: set[int] = set()
    for _ in range(5):
        db = new_database(NAIVE, {ACCOUNT: OPENING})
        await burst(db, NAIVE, distinct_keys())
        balances.add(db.balances[ACCOUNT])
    assert balances == {-200}


# --- partial fixes: each closes one hole and leaves the other open ------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unique_index_backstop_stops_the_duplicate_charge_with_nine_conflicts() -> None:
    strategy = Strategy(IdempotencyStrategy.UNIQUE_BACKSTOP, BalanceStrategy.CHECK_THEN_ACT)
    db = new_database(strategy, {ACCOUNT: OPENING})
    responses = await burst(db, strategy, same_key())
    report = audit(db, ACCOUNT)
    assert sorted(statuses(responses)) == [201] + [409] * (BURST - 1)
    assert report.ledger_rows == 1
    assert report.balance == OPENING - AMOUNT
    assert report.conserved


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unique_index_backstop_does_not_stop_overdraft_across_distinct_keys() -> None:
    strategy = Strategy(IdempotencyStrategy.UNIQUE_BACKSTOP, BalanceStrategy.CHECK_THEN_ACT)
    db = new_database(strategy, {ACCOUNT: OPENING})
    responses = await burst(db, strategy, distinct_keys())
    assert statuses(responses) == [201] * BURST
    assert db.balances[ACCOUNT] == -200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_claim_first_collapses_same_key_burst_to_one_debit_and_replays() -> None:
    strategy = Strategy(IdempotencyStrategy.CLAIM_FIRST, BalanceStrategy.CHECK_THEN_ACT)
    db = new_database(strategy, {ACCOUNT: OPENING})
    responses = await burst(db, strategy, same_key())
    report = audit(db, ACCOUNT)
    assert statuses(responses) == [201] * BURST
    assert len({r.text for r in responses}) == 1
    assert report.ledger_rows == 1
    assert report.balance == OPENING - AMOUNT
    later = (await burst(db, strategy, same_key(1)))[0]
    assert later.json() == responses[0].json()
    assert audit(db, ACCOUNT).ledger_rows == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_claim_first_alone_does_not_stop_overdraft_across_distinct_keys() -> None:
    strategy = Strategy(IdempotencyStrategy.CLAIM_FIRST, BalanceStrategy.CHECK_THEN_ACT)
    db = new_database(strategy, {ACCOUNT: OPENING})
    responses = await burst(db, strategy, distinct_keys())
    assert statuses(responses) == [201] * BURST
    assert db.balances[ACCOUNT] == -200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_for_update_alone_stops_overdraft_but_charges_one_key_three_times() -> None:
    strategy = Strategy(IdempotencyStrategy.CHECK_THEN_INSERT, BalanceStrategy.FOR_UPDATE)
    db = new_database(strategy, {ACCOUNT: OPENING})
    responses = await burst(db, strategy, same_key())
    report = audit(db, ACCOUNT)
    assert not report.overdrawn
    assert report.ledger_rows == OPENING // AMOUNT == 3
    assert report.max_rows_per_key == 3
    assert sorted(statuses(responses)) == [201] * 3 + [422] * (BURST - 3)


# --- the complete fix ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize("balance", [BalanceStrategy.FOR_UPDATE, BalanceStrategy.GUARDED_UPDATE])
async def test_claim_first_plus_serialized_balance_admits_floor_balance_over_amount(
    balance: BalanceStrategy,
) -> None:
    strategy = Strategy(IdempotencyStrategy.CLAIM_FIRST, balance)
    db = new_database(strategy, {ACCOUNT: OPENING})
    responses = await burst(db, strategy, distinct_keys())
    report = audit(db, ACCOUNT)
    assert sorted(statuses(responses)) == [201] * 3 + [422] * (BURST - 3)
    assert report.balance == OPENING - 3 * AMOUNT == 10
    assert report.ledger_rows == 3
    assert not report.overdrawn
    assert report.conserved


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize("balance", [BalanceStrategy.FOR_UPDATE, BalanceStrategy.GUARDED_UPDATE])
async def test_complete_fix_charges_once_for_a_same_key_burst(balance: BalanceStrategy) -> None:
    strategy = Strategy(IdempotencyStrategy.CLAIM_FIRST, balance)
    db = new_database(strategy, {ACCOUNT: OPENING})
    responses = await burst(db, strategy, same_key())
    report = audit(db, ACCOUNT)
    assert statuses(responses) == [201] * BURST
    assert len({r.text for r in responses}) == 1
    assert report.ledger_rows == 1
    assert report.balance == OPENING - AMOUNT


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_rejected_request_is_replayed_for_the_same_key_not_retried() -> None:
    db = new_database(FIXED, {ACCOUNT: 10})
    first = (await burst(db, FIXED, same_key(1)))[0]
    db.balances[ACCOUNT] = 1000  # a deposit lands between the retries
    retry = (await burst(db, FIXED, same_key(1)))[0]
    assert first.status_code == retry.status_code == 422
    assert audit(db, ACCOUNT).ledger_rows == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unknown_account_is_404_and_missing_key_never_reaches_the_database() -> None:
    db = new_database(FIXED, {ACCOUNT: OPENING})
    app = build_app(db, FIXED)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        unknown = await client.post(
            "/accounts/nope/withdrawals", json={"amount": 1}, headers={"Idempotency-Key": "k"}
        )
        missing = await client.post(f"/accounts/{ACCOUNT}/withdrawals", json={"amount": 1})
    assert unknown.status_code == 404
    assert missing.status_code == 422
    assert db.ledger == []


# --- the same two races against a real engine (SQLite, autocommit statements) -------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sqlite_check_then_act_overdraws_a_real_database(tmp_path: Path) -> None:
    outcome = await sqlite_overdraft_race(
        tmp_path / "naive.db", workers=BURST, amount=AMOUNT, initial=OPENING, guarded=False
    )
    assert outcome.approved == BURST
    assert outcome.final_balance == OPENING - BURST * AMOUNT == -200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sqlite_guarded_update_admits_exactly_floor_balance_over_amount(
    tmp_path: Path,
) -> None:
    outcome = await sqlite_overdraft_race(
        tmp_path / "guarded.db", workers=BURST, amount=AMOUNT, initial=OPENING, guarded=True
    )
    assert outcome.approved == 3
    assert outcome.final_balance == 10


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sqlite_check_then_insert_runs_the_side_effect_ten_times(tmp_path: Path) -> None:
    path = tmp_path / "plain.db"
    executed = await sqlite_idempotency_race(path, workers=BURST, claim_first=False)
    assert executed == BURST


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sqlite_on_conflict_do_nothing_lets_exactly_one_worker_run(tmp_path: Path) -> None:
    path = tmp_path / "claim.db"
    executed = await sqlite_idempotency_race(path, workers=BURST, claim_first=True)
    assert executed == 1
