---
type: case-study
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.postgresql.org/docs/18/transaction-iso.html"
  - "https://www.postgresql.org/docs/19/transaction-iso.html"
  - "https://www.postgresql.org/docs/18/explicit-locking.html"
  - "https://www.postgresql.org/docs/18/index-unique-checks.html"
  - "https://www.postgresql.org/docs/18/sql-insert.html"
  - "https://www.postgresql.org/docs/19/sql-insert.html"
  - "https://www.postgresql.org/docs/18/sql-update.html"
  - "https://www.postgresql.org/docs/18/sql-select.html"
  - "https://www.postgresql.org/docs/18/ddl-constraints.html"
  - "https://www.postgresql.org/docs/18/errcodes-appendix.html"
  - "http://www.bailis.org/papers/acidrain-sigmod2017.pdf"
  - "https://web.archive.org/web/20140304/http://www.flexcoin.com/"
  - "https://sakurity.com/blog/2015/05/21/starbucks.html"
  - "https://docs.stripe.com/api/idempotent_requests"
  - "https://brandur.org/idempotency-keys"
  - "https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-08.txt"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.sqlite.org/isolation.html"
  - "https://www.sqlite.org/lang_transaction.html"
  - "https://www.sqlite.org/lang_upsert.html"
  - "https://owasp.org/API-Security/editions/2023/en/0xa6-unrestricted-access-to-sensitive-business-flows/"
  - "https://web.archive.org/web/20140305073448/http://flexcoin.com/"
  - "https://www.postgresql.org/"
  - "https://www.sqlite.org/changes.html"
  - "https://github.com/postgres/postgres/blob/REL_18_STABLE/src/backend/executor/nodeModifyTable.c"
  - "https://github.com/postgres/postgres/blob/REL_19_STABLE/src/backend/executor/nodeModifyTable.c"
---

# Case Study: Financial Double-Withdrawal Race Condition from Check-Then-Act Balance Validation and Non-Atomic Idempotency Checks

> [!summary] Claim
> A withdrawal API that reads a balance or an idempotency record in one statement and acts on it in a later statement is wrong under `READ COMMITTED` no matter how many `Idempotency-Key` headers or transactions surround it, because each statement sees a fresh snapshot, so both races close only when the key claim is decided by a unique index and the balance check and debit are serialized by a row lock, a guarded `UPDATE`, or a `SERIALIZABLE` retry.

Part of [API Failure Case Studies](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: ten concurrent `POST` requests each `SELECT` the balance (100) before any of them `UPDATE`s it, each sees `100 >= 30`, and the row ends at `-200`; the same gap lets ten requests with one `Idempotency-Key` all miss the key lookup and each debit once.
- Contract rule: an idempotency key buys at-most-once execution only if a unique index arbitrates the claim, and claiming it first with `INSERT ... ON CONFLICT DO NOTHING` is the form where losers wait and replay instead of failing; the key says nothing about balance, which needs its own atomic step (`SELECT ... FOR UPDATE` or `UPDATE ... WHERE balance >= :amount`).
- Trap: fixing one race and declaring victory; in the lab a unique-index backstop stops the duplicate charge for a single key yet still overdraws `-200` with ten distinct keys, and `FOR UPDATE` alone stops the overdraft yet still charges one key three times.
- Portability: the race needs only statement-level snapshots and no cross-statement lock, so it is the default behavior of PostgreSQL, and per Bailis, the default of Oracle and SAP HANA; the lab reproduces it on its own model and on real SQLite with autocommit statements (CPython 3.14.6 only, other legs not run).
- When not to use: do not reach for `SERIALIZABLE` retry loops or row locks on a single hot account that must exceed the roughly `1 / lock-hold-time` serial rate; partition the account, batch, or move to a single-writer ledger instead.

## Mental model

```mermaid
sequenceDiagram
    participant A as Request A<br/>key-1
    participant B as Request B<br/>key-2
    participant DB as accounts.balance = 100
    A->>DB: SELECT balance
    DB-->>A: 100
    B->>DB: SELECT balance
    DB-->>B: 100
    Note over A,B: both check 100 >= 30 in application code
    A->>DB: UPDATE balance = balance - 30
    DB-->>A: 70 (A commits)
    B->>DB: UPDATE balance = balance - 30
    Note over DB: B waits for A's row lock, then applies to the newest row
    DB-->>B: 40 (B commits)
    Note over DB: ten requests end at -200
```

Each request is correct in isolation: it checks, then acts.
The `SELECT` arrows are the problem, not the `UPDATE` arrows: under `READ COMMITTED` a `SELECT` takes no lock, so it does not stop the other request from reading the same number, and by the time the `UPDATE` runs the number the code compared against is gone.
The database does its part perfectly: the second `UPDATE` waits for the first request's row lock and applies `- 30` to the newest committed value (40, not 70), so no decrement is lost.
What is lost is the guard, because the guard lived in application memory and was computed from a snapshot that expired two statements ago.

## How it works

### The naive handler, statement by statement

The vulnerable flow is the one every tutorial writes.

1. `BEGIN`.
2. `SELECT reply FROM idempotency WHERE key = :key`; a row means replay it.
3. `SELECT balance FROM accounts WHERE id = :id`; compare with the amount in application code.
4. `UPDATE accounts SET balance = balance - :amount WHERE id = :id`.
5. `INSERT INTO ledger ...` (a sequence value names the withdrawal).
6. `INSERT INTO idempotency (key, reply) VALUES (...)`.
7. `COMMIT`.

Nothing in it is wrong in a single-threaded test, and the lab proves it: a sequential retry with the same key replays the stored reply and debits once (`test_a_sequential_retry_replays_even_with_the_naive_handler`).
That is why the bug ships: the unit and integration tests are sequential, and the only concurrency in a test suite is usually the test runner's.

### Why `READ COMMITTED` does not save it

PostgreSQL's default level gives every statement its own snapshot: a `SELECT` "sees only data committed before the query began; it never sees either uncommitted data or changes committed by concurrent transactions during the query's execution", and "two successive SELECT commands can see different data, even though they are within a single transaction" (PostgreSQL 18 docs Section 13.2.1).
The 19 docs, current since 2026-11-19, keep every statement quoted here and add one paragraph about `ON CONFLICT DO SELECT`, covered below.
Statement 3 and statement 4 therefore run against different snapshots, and nothing ties them together.
The same section describes what `UPDATE` does when it meets a row another transaction already changed: it "will wait for the first updating transaction to commit or roll back", then "attempt to apply its operation to the updated version of the row", re-evaluating the `WHERE` clause against that version (Section 13.2.1).
Two consequences follow, and both matter for the fix.

- A relative update (`balance = balance - 30`) never loses a concurrent decrement, so this is an overdraft and not a lost update; an absolute write computed from the stale read (`SET balance = 70`) would also lose the other request's debit.
- The re-evaluated `WHERE` clause is exactly what a guarded update exploits: `WHERE balance >= 30` is checked again against the newest row version after the lock wait, so the check and the act happen on the same version.

Wrapping the flow in a transaction does not change this.
Bailis and Warszawski make the point with a $100 account and two $99 withdrawals: the code in their Figure 1b adds transaction logic and is still "vulnerable to attack at isolation levels at or below Read Committed, unless explicit locking such as SELECT FOR UPDATE is used" (ACIDRain, SIGMOD 2017, Figure 1 caption).
They name the two failure classes: level-based anomalies, where the database's weak default isolation is the cause, and scope-based anomalies, where the application does not put the check and the act in one transaction.
Of the 22 vulnerabilities they found in 12 e-commerce applications, 5 were level-based and 17 scope-based (ACIDRain Section 4.2.5); Magento is their scope-based example, where a `SELECT ... FOR UPDATE` was used but "the read used in the inventory check was made outside of the transaction" (Section 4.2.6).
The lab handler is the level-based kind: one transaction, correct scope, wrong level for a check-then-act.

### Two independent races

The incident has two causes that look like one.

| Race | Concurrent requests | Broken invariant | What the check read |
|---|---|---|---|
| Duplicate execution | same `Idempotency-Key` | at-most-once per key | no idempotency row, because none is committed yet |
| Overdraft | different keys | `balance >= 0` | a balance that other in-flight requests are about to lower |

The first race is the one a client retry produces: the client times out at its deadline and resends with the same key while the first attempt is still running.
The second is the one an attacker produces: Flexcoin's notice describes "thousands of simultaneous requests" that "'move' coins from one user account to another until the sending account was overdrawn, before balances were updated" (Flexcoin notice, update of 2014-03-04, Wayback Machine snapshot of 2014-03-05).
An `Idempotency-Key` does not slow the second race down at all, because an attacker generates a fresh key per request.

The lab runs both races through a real FastAPI app with ten simultaneous `POST /accounts/acct/withdrawals` requests against a balance of 100 with an amount of 30, and measures a strategy matrix.

| Idempotency strategy | Balance strategy | Ten requests, one key | Ten requests, ten keys |
|---|---|---|---|
| `CHECK_THEN_INSERT`, no unique index | `CHECK_THEN_ACT` | ten `201`, ten ledger rows, balance `-200` | ten `201`, balance `-200` |
| `UNIQUE_BACKSTOP` | `CHECK_THEN_ACT` | one `201`, nine `409`, one row, balance 70 | ten `201`, balance `-200` |
| `CLAIM_FIRST` | `CHECK_THEN_ACT` | ten identical `201`, one row, balance 70 | ten `201`, balance `-200` |
| `CHECK_THEN_INSERT` | `FOR_UPDATE` | three `201`, seven `422`, three rows, balance 10 | not run |
| `CLAIM_FIRST` | `FOR_UPDATE` or `GUARDED_UPDATE` | ten identical `201`, one row, balance 70 | three `201`, seven `422`, balance 10 |

The `FOR_UPDATE` row with one key is the instructive one: nobody is overdrawn (balance 10, three debits of 30 fit in 100), yet one logical request was charged three times, because the idempotency lookup ran before the serialization point.
Combinations not listed were not run.

### The atomic idempotency claim

`CLAIM_FIRST` replaces "look, work, record" with "record, work".
The first statement is `INSERT INTO idempotency (key, reply) VALUES (:key, NULL) ON CONFLICT (key) DO NOTHING`, and a result of zero inserted rows means someone else owns the key.
The mechanism is the unique index, not the `ON CONFLICT` clause.
PostgreSQL's b-tree uniqueness check handles three cases when inserting a key: a conflicting row from an uncommitted transaction makes "the would-be inserter ... wait to see if that transaction commits", after which "we just wait for the other transaction to end and then redo the visibility check in toto" (PostgreSQL 18 docs Section 63.5, Index Uniqueness Checks).
The same section explains why this cannot be a separate probe: "there is no obvious way to avoid race conditions unless the conflict check is an integral part of insertion of the new index entry".
`ON CONFLICT DO NOTHING` then turns what would be the loser's unique violation (SQLSTATE `23505`, `unique_violation`) into a skipped row: under Read Committed such an `INSERT` "may have insertion not proceed for a row due to the outcome of another transaction whose effects are not visible to the INSERT snapshot" (PostgreSQL 18 docs Section 13.2.1 and Appendix A, PostgreSQL Error Codes; the `INSERT` reference says `ON CONFLICT DO NOTHING` "simply avoids inserting a row as its alternative action").

Three details decide whether this is correct.

- The claim is inside the same transaction as the work in the lab, so a concurrent same-key request blocks on the uncommitted index entry until the first request commits, then gets zero rows, then reads the winner's committed reply and replays it (`test_claim_first_collapses_same_key_burst_to_one_debit_and_replays`).
- The replay read must be a new statement: under `READ COMMITTED` it takes a fresh snapshot and sees the commit.
  Under `REPEATABLE READ` the snapshot is taken at "the first non-transaction-control statement" (Section 13.2.2), so the follow-up `SELECT` would run on a snapshot taken before the winner committed and could not see the winner's reply.
  The claim `INSERT` itself does not silently skip there: the docs say the skip-on-conflict behavior "is only the case in Read Committed mode" (Section 13.2.1), and the executor enforces it, because on a `DO NOTHING` conflict it calls `ExecCheckTIDVisible`, which for a snapshot-holding isolation level raises `ERRCODE_T_R_SERIALIZATION_FAILURE` with "could not serialize access due to concurrent update" when the conflicting tuple is not visible to the transaction's snapshot (PostgreSQL 18 `src/backend/executor/nodeModifyTable.c`, `ExecCheckTupleVisible`, read on the `REL_18_STABLE` branch).
  So at `REPEATABLE READ` or `SERIALIZABLE` the loser gets SQLSTATE `40001` and must retry the whole transaction, which is the retry loop described below; the lab does not model those levels and this was read from source, not run on a server.
- A request that fails and rolls back releases the claim: the lab's `test_on_conflict_do_nothing_inserts_after_holder_rolls_back` shows a waiter inserting after the holder aborts.

PostgreSQL 19 adds a one-statement alternative that removes the separate replay read.
`INSERT ... ON CONFLICT (key) DO SELECT ... RETURNING ...` "returns the existing row that conflicts with the row proposed for insertion", is described as "an atomic INSERT or SELECT outcome" also known as "idempotent insert or get or create", and requires a `RETURNING` clause (PostgreSQL 19 docs, `INSERT` reference, ON CONFLICT Clause).
Under `READ COMMITTED`, "if a conflict originates in another transaction whose effects are not yet visible to the INSERT, the command will wait for that transaction to commit or roll back, then return the conflicting row if it was committed (even though that row was not visible when the command started)" (PostgreSQL 19 docs Section 13.2.1, as of 2026-11).
The `REL_19_STABLE` executor has a separate `ONCONFLICT_SELECT` branch in `ExecInsert` that calls `ExecOnConflictSelect` (PostgreSQL 19 `src/backend/executor/nodeModifyTable.c`), so the feature exists in the released source.
The lab models the `DO NOTHING` plus follow-up `SELECT` form that works on every supported PostgreSQL version, and does not model `DO SELECT`; the `DO SELECT` behavior in this note comes from the 19 docs and source, and no PostgreSQL 19 server was run.

The unique index without `ON CONFLICT` (`UNIQUE_BACKSTOP`) is a weaker version of the same fix: the loser does all its work, then fails at statement 6 and rolls everything back, so correctness holds but the response is a `409` the client did not cause and the work is wasted.
Without any unique index the table accepts duplicates, "INSERT into tables that lack unique indexes will not be blocked by concurrent activity" (PostgreSQL 18 docs, `INSERT` reference, Description), which is the naive row of the matrix.

The in-transaction claim makes concurrent duplicates wait instead of fail.
The draft idempotency header specification asks for the opposite.
For a request "retried before the original request completed", the resource "SHOULD respond with a resource conflict error", which Section 2.7 specifies as `409 Conflict` when the original "is still being processed".
Key reuse "with a different request payload" gets `422 Unprocessable Content` (draft-ietf-httpapi-idempotency-key-header-08, dated 2026-10-22, Sections 2.6 and 2.7; `409` is RFC 9110 Section 15.5.10 and `422` is Section 15.5.21).
Returning `409` needs an in-flight record that other transactions can see, which means committing the claim in its own short transaction with a lock timestamp, then doing the work in later phases.
That design, and its recovery after a crash between phases, belongs to [[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]] and the header spec to [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]].
Stripe's v1 behavior sits between the two: it "save[s] the status code and body of the first request made with a given idempotency key after endpoint execution begins", returns the saved response on retries "including 500 errors", and does not save a result when the request "conflicts with another request that's executing concurrently" (Stripe API reference, Idempotent requests, as of 2026-11).

### The atomic balance step

Three correct ways to make the check and the act one step, all in the lab.

| Strategy | SQL | What serializes |
|---|---|---|
| `FOR_UPDATE` | `SELECT balance ... FOR UPDATE`, compare, `UPDATE` | the row lock, held until commit |
| `GUARDED_UPDATE` | `UPDATE ... SET balance = balance - :a WHERE id = :id AND balance >= :a RETURNING balance` | the row lock taken by the `UPDATE`, plus `WHERE` re-evaluation |
| `SERIALIZABLE` plus retry | the naive flow under the strictest level | the engine aborts one of the conflicting transactions with SQLSTATE `40001` |

`FOR UPDATE` "prevents [rows] from being locked, modified or deleted by other transactions until the current transaction ends", and "SELECT FOR UPDATE will wait for a concurrent transaction that has run any of those commands on the same row, and will then lock and return the updated row" (PostgreSQL 18 docs Section 13.3.2).
Row-level locks "do not affect data querying; they block only writers and lockers to the same row", are released "at transaction end or during savepoint rollback", and PostgreSQL has no in-memory limit on locked rows, though "locking a row might cause a disk write" (Section 13.3.2).
The guarded `UPDATE` is one statement, so there is no gap to race in: its row lock is taken inside the statement, and if the first updater committed, the `WHERE` clause "is re-evaluated to see if the updated version of the row still matches the search condition" (Section 13.2.1).
Zero rows returned means insufficient funds, and the application never compares a stale number.
The third strategy is covered in [[Transaction-Isolation-Levels-and-Concurrency-Anomalies-in-APIs]]; under `REPEATABLE READ` or `SERIALIZABLE` a concurrent update raises `could not serialize access due to concurrent update` (Section 13.2.2), so every endpoint using it needs a bounded retry that re-reads and re-decides.

A `CHECK (balance >= 0)` constraint is the last line of defense, not a substitute: a violating `UPDATE` raises SQLSTATE `23514` (`check_violation`), which turns silent overdraft into a loud `500` or a mapped `422`, but PostgreSQL only supports check constraints that reference "the new or updated row being checked" (PostgreSQL 18 docs Section 5.5.1), so it can guard a balance column but not "sum of ledger rows".

### Why the lab is deterministic

A race test that depends on sleeps or thread timing is itself a flaky test, so the lab removes timing.
Every model statement awaits `asyncio.sleep(0)`, which CPython implements as a bare `yield` that returns control to the event loop for one cycle (CPython 3.14.6 `Lib/asyncio/tasks.py`, `__sleep0` and `sleep`).
The loop's `_run_once` drains its ready queue in FIFO order, running "all currently scheduled callbacks, but not any callbacks scheduled by callbacks run this time around" (3.14.6 `Lib/asyncio/base_events.py`, `BaseEventLoop._run_once`), and `asyncio.Lock` "implement[s] fair scheduling, where thread always waits its turn" (3.14.6 `Lib/asyncio/locks.py`, `Lock.acquire`).
Ten tasks started together therefore execute statement k in submission order before any executes statement k + 1, so all ten `SELECT`s precede the first `UPDATE`.
That is a property of the CPython event loop's implementation, not a documented guarantee, and the lab runs only on the default asyncio loop, and the note makes no claim about other event loops.
The SQLite legs use `asyncio.Barrier` instead, because real connections run on their own threads.

### The wire

The request is an ordinary non-idempotent `POST`; RFC 9110 defines idempotent methods as `PUT`, `DELETE`, and the safe methods, so `POST` is retry-unsafe by definition (RFC 9110 Section 9.2.2).

```http
POST /accounts/acct/withdrawals HTTP/1.1
Host: api.example.com
Content-Type: application/json
Idempotency-Key: "8e03978e-40d5-43e8-bc93-6894a57f9324"

{"amount": 30}
```

The draft specifies the header value as an RFC 9651 String, so the quotes are part of the value (draft-08 Section 2.1 requires a String, and the Section 2.2 example shows the quotes); the lab's `Idempotency-Key` header is a plain opaque string because key parsing is the subject of [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]].
The lab replies `201` with `{"withdrawal_id": 1, "balance": 70}`, `422` with `{"error": "insufficient_funds"}`, or `409` with `{"error": "idempotency_key_conflict"}`.
FastAPI 0.162.0 reads the header into `idempotency_key` because `Header` converts underscores to hyphens by default (`convert_underscores: bool = True` in fastapi 0.162.0 `fastapi/params.py`, `Header.__init__`).

### Library forms

In SQLAlchemy 2.1.8 the three statements are `Select.with_for_update()` (defined on `GenerativeSelect` in `sqlalchemy/sql/selectable.py`), `sqlalchemy.dialects.postgresql.insert(...).on_conflict_do_nothing(index_elements=[...])` (`sqlalchemy/dialects/postgresql/dml.py`, `Insert.on_conflict_do_nothing`), and a Core `update(...).where(...).returning(...)`.
SQLite has the same `ON CONFLICT DO NOTHING` since 3.24.0 (2018-06-04) (SQLite UPSERT documentation), and `sqlalchemy/dialects/sqlite/dml.py` exposes `Insert.on_conflict_do_nothing` as well.
Sibling mechanics are in [[Optimistic-vs-Pessimistic-Locking-Version-ID-Col-and-FOR-UPDATE-SKIP-LOCKED]].

### Two more real incidents

Flexcoin is the canonical exchange failure.
The notice reports 896 BTC taken on 2014-03-02 and the exchange shut down on 2014-03-03; the attacker deposited coins from a new account, waited for 6 confirmations, then used "thousands of simultaneous requests" against the user-to-user transfer code, "snowballing the amount" across accounts before withdrawing (Flexcoin notice, Wayback Machine snapshot of 2014-03-05).
Flexcoin's own wording is "a flaw within the front-end"; the notice does not name the database or the isolation level, so the `READ COMMITTED` reading of the incident is an inference from the described behavior, not a disclosed root cause.
Egor Homakov's 2015 write-up of Starbucks gift cards is the small-scale demonstration: with three $5 cards he sent two simultaneous `step2` confirmations from two sessions, needed six attempts, and the sixth "created two $5 transfers from wallet1 with 5 dollars balance", leaving 20 dollars across the cards (Homakov, sakurity.com, 2015-05-21).
He also reports that a session-bound two-step flow is not a defense because a second browser has a second session, and that rate limits, random delays, or misused transactions are "poor protections"; his claim that "The only right way to do it is a pessimistic lock (FOR UPDATE clause)" is the author's opinion, and the guarded `UPDATE` in this note is an equally atomic alternative.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Lab scenario | balance 100, amount 30, 10 concurrent requests | `test_*` constants `OPENING`, `AMOUNT`, `BURST` |
| Naive final balance, 10 distinct keys | `-200`, ten `201` | measured: `pytest` command below, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0), rerun by the fact-checker on 2026-11-28 |
| Naive ledger rows, 1 key sent 10 times | 10 (`max_rows_per_key == 10`) | measured, same run |
| Complete fix, 10 distinct keys | 3 `201`, 7 `422`, balance 10 | measured, same run, `FOR_UPDATE` and `GUARDED_UPDATE` |
| Complete fix, 1 key sent 10 times | 10 identical `201`, 1 ledger row, balance 70 | measured, same run |
| Real SQLite, naive, 10 workers | 10 approved, balance `-200` | measured, SQLite 3.53.1 via CPython `sqlite3`, same run |
| Real SQLite, guarded `UPDATE` | 3 approved, balance 10 | measured, same run |
| Real SQLite, check-then-insert key | 10 executions; `ON CONFLICT DO NOTHING`: 1 | measured, same run |
| Whole test module | 27 passed in 2.42 s | measured, same run |
| Round trips per request, naive | 6 (select key, select balance, update, ledger insert, key insert, commit) | counted from `double_spend_race.py` `_run` and `_debit` |
| Round trips per request, `CLAIM_FIRST` + `FOR_UPDATE` | 6 (claim, lock, update, ledger insert, set reply, commit) | counted from the same code |
| Round trips per request, `CLAIM_FIRST` + `GUARDED_UPDATE` | 5 | counted from the same code |
| Serial rate on one hot row | at most `1 / (lock hold time)` | arithmetic: the lock is held from the locking statement to `COMMIT`, so with 1 ms per round trip and about 4 trailing statements the ceiling is on the order of 200 per second per account; assumed latency, not measured |
| Stripe v1 key length and retention | up to 255 characters; keys may be removed after at least 24 hours | Stripe API reference, Idempotent requests (as of 2026-11) |
| ACIDRain study | 22 vulnerabilities in 12 applications, 5 level-based and 17 scope-based, over 2M sites; 18 reported to developers | Warszawski and Bailis, SIGMOD 2017, Sections 1, 4.2.5, 4.2.7 |
| Flexcoin loss | 896 BTC, shut down 2014-03-03 | Flexcoin notice, Wayback Machine snapshot of 2014-03-05 |
| Idempotency draft | draft-08, 2026-10-22, expires 2027-04-25 | draft-ietf-httpapi-idempotency-key-header-08 (as of 2026-11) |
| PostgreSQL current release | 19, released 2026-11-19; this note cites the 18 docs; Section 13.2.1 differs in 19 only by one added paragraph on `ON CONFLICT DO SELECT` | postgresql.org banner and a line diff of both pages, as of 2026-11 |

The lab's 2.42 s is wall time for 27 in-process tests on one machine, not a throughput claim.

## Portability

| Dimension | Result | Evidence |
|---|---|---|
| CPython 3.14.6 | 27 passed | ran here, `labs/.venv` |
| CPython 3.12, 3.13, 3.14.10, 3.15.2, 3.15 free-threaded | not run | checks are paused by the 2026-11-11 instruction; only the workspace interpreter ran |
| asyncio FIFO lock-step | holds on the CPython 3.14.6 loop; implementation detail | read `base_events.py`, `tasks.py`, `locks.py` in 3.14.6 |
| uvloop, other loops | no claim made | the lab uses the default asyncio loop only; lock-step ordering is an implementation detail of that loop |
| PostgreSQL `REPEATABLE READ` and `SERIALIZABLE` | a conflicting `ON CONFLICT DO NOTHING` insert raises `40001` instead of skipping | read in 18 `nodeModifyTable.c`, `ExecCheckTupleVisible`; not run on a server |
| PostgreSQL 18 and 19 | the `READ COMMITTED` snapshot and re-evaluation text is the same; 19 adds `ON CONFLICT DO SELECT`, which the lab does not model | both Section 13.2.1 pages fetched and diffed, and the 19 `INSERT` reference read |
| Oracle, SAP HANA, MySQL | default isolation is Read Committed or weaker for the studied applications, so level-based anomalies remain | ACIDRain Table 2 and footnote 6 (MySQL "purports to provide Repeatable Read" but showed Lost Updates) |
| SQLite, autocommit statements | race reproduces: separate statements see the latest commit | ran here (`sqlite_overdraft_race`, SQLite 3.53.1) |
| SQLite, explicit transactions | behaves differently: transactions are `SERIALIZABLE` by serializing writers, and a write after a read can fail with `SQLITE_BUSY` | SQLite isolation and transaction docs; not run here |
| Uvicorn, Hypercorn, Granian | not run; the race is in the database, not the server, and the lab uses an in-process ASGI transport | reasoning, no test |
| HTTP/1.1, HTTP/2, HTTP/3 | not run; any HTTP version lets a client open many connections or streams | reasoning, no test |
| SQLAlchemy 2.1.8 and 2.0.57 | statement builders exist in 2.1.8; the 2.0 leg was not run | source symbols read in 2.1.8 only |

## Worked example

The implementation is [implementation](../labs/src/api_labs/f24_api_failure_case_studies/double_spend_race.py) and the test is [test](../labs/tests/f24_api_failure_case_studies/test_case_study_double_spend_race_condition_from_non_atomic_idempotency_and_read_committed.py).

The model has one transaction type with Read Committed reads, row locks that release at commit or rollback, and a unique-index insert that waits for an uncommitted holder.
The handler is one function parameterized by a `Strategy`.

```python
# simplified excerpt of double_spend_race.py: the debit step per balance strategy
async def _debit(tx, strategy, account, amount):
    match strategy:
        case BalanceStrategy.CHECK_THEN_ACT:
            if await tx.select_balance(account) < amount:
                return None
            return await tx.debit(account, amount)
        case BalanceStrategy.FOR_UPDATE:
            if await tx.select_balance_for_update(account) < amount:
                return None
            return await tx.debit(account, amount)
        case BalanceStrategy.GUARDED_UPDATE:
            return await tx.debit(account, amount, guard=True)
```

```python
# simplified excerpt of double_spend_race.py: the idempotency step per strategy
async def _run(tx, strategy, account, key, amount):
    claim_first = strategy.idempotency is IdempotencyStrategy.CLAIM_FIRST
    if claim_first:
        if not await tx.insert_idempotency(key, None, on_conflict_do_nothing=True):
            stored = await tx.select_idempotency(key)  # a new statement sees the winner's commit
            return stored
    elif (stored := await tx.select_idempotency(key)) is not None:
        return stored

    new_balance = await _debit(tx, strategy.balance, account, amount)
    # ... ledger insert and reply construction omitted ...
    if claim_first:
        await tx.set_idempotency_reply(key, reply)
    else:
        await tx.insert_idempotency(key, reply, on_conflict_do_nothing=False)
    return reply
```

The decisive model statement is the debit: it takes the row lock, then reads the newest value, which is what PostgreSQL's `UPDATE` does after a lock wait.

```python
# simplified excerpt of double_spend_race.py: Transaction.debit
async def debit(self, account, amount, *, guard=False):
    await self._round_trip()
    await self._lock_row(account)
    current = self._visible_balance(account)
    if guard and current < amount:
        return None
    self._balances[account] = current - amount
    return current - amount
```

The tests fire the burst through the real ASGI app.

```python
# simplified excerpt of the test module: ten simultaneous requests through ASGI
app = build_app(db, strategy)
async with httpx.AsyncClient(
    transport=httpx.ASGITransport(app=app), base_url="http://test"
) as client:
    responses = await asyncio.gather(*(client.post(...) for key, amount in requests))
```

Command, run once from `labs/` on CPython 3.14.6 (Clang 22.1.3), macOS 27.3 (Darwin 27.3.0, arm64), `uv 0.11.26`, `pytest 9.2.0`, SQLite 3.53.1 (rerun by the fact-checker on 2026-11-28; wall time varies by run):

```console
$ uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_double_spend_race_condition_from_non_atomic_idempotency_and_read_committed.py -q
...........................                                              [100%]
27 passed in 2.42s
```

What the 27 tests establish, grouped by the claim each one would fail without.

- Model fidelity (8 tests): uncommitted writes are invisible to other readers and visible after commit; a second updater waits for the row lock and applies to the newest value (80, not 90); `FOR UPDATE` blocks a second locker until the first finishes; `ON CONFLICT DO NOTHING` waits for an open claim and loses after the commit, and inserts after a rollback; a plain unique insert raises `UniqueViolation` after the holder commits; an index-less table accepts duplicate keys; a sequence leaves a gap after rollback.
- The failure (4 tests): a sequential retry replays correctly even on the naive handler; ten same-key requests charge ten times; ten distinct keys overdraw to `-200`; five repeated runs all end at `-200`.
- Partial fixes (5 tests): the unique-index backstop yields one `201` and nine `409` for one key but still overdraws with distinct keys; `CLAIM_FIRST` replays one identical reply and still overdraws with distinct keys; `FOR_UPDATE` alone stops the overdraft but charges one key three times.
- The complete fix (6 test cases, two of the four tests parametrized over `FOR_UPDATE` and `GUARDED_UPDATE`): three of ten distinct-key requests succeed and the balance is 10; a same-key burst debits once; a rejected request is replayed, not retried, after a later deposit; an unknown account is `404` and a missing key is `422` before the database is touched.
- Real engine (4 tests): SQLite overdraws to `-200` with check-then-act, admits exactly 3 with a guarded `UPDATE`, runs a check-then-insert key 10 times, and runs an `ON CONFLICT DO NOTHING` key once.

What the lab does not prove: a real PostgreSQL server's lock queue, deadlock detector, `EvalPlanQual` internals, or fsync cost, and the model is row-granular with a single account lock.
Each test asserts a value that differs when its mechanism is removed (for example the guarded-update test expects exactly 3 approvals and balance 10, which an unguarded `UPDATE` would not give), but mutation runs were not performed for this draft or its fact-check (lab checks paused since 2026-11-11), so that discriminating power is by construction, not by experiment.

## Pitfalls

> [!warning] Idempotency lookup before the serialization point
> - Trigger: a handler runs `SELECT ... FROM idempotency` first and `FOR UPDATE` second, or records the key at the end of the transaction.
> - Symptom: no overdraft and passing balance checks, but one logical request charges several times; the lab's `FOR_UPDATE` plus `CHECK_THEN_INSERT` row charges one key 3 times.
> - Fix: claim the key with `INSERT ... ON CONFLICT DO NOTHING` as the first statement, or perform the lookup after the lock that serializes the work; Stripe describes saving a result only once execution begins and not saving when a request "conflicts with another request that's executing concurrently".

> [!warning] A unique index as the only defense
> - Trigger: adding `UNIQUE (key)` to an existing table and keeping check-then-insert.
> - Symptom: duplicate charges stop, but every loser does the full work first, returns a `409` the client did not cause, and burns a sequence value; the model's `nextval` is never rolled back, matching the PostgreSQL docs warning that "changes made to a sequence ... are not rolled back if the transaction that made the changes aborts" (PostgreSQL 18 docs Section 13.2).
> - Fix: claim first, so a loser does no work.

> [!warning] Fixing the idempotency race and calling the overdraft fixed
> - Trigger: a postmortem that blames the retry, ships `Idempotency-Key` handling, and closes the incident.
> - Symptom: an attacker rotates keys; the lab's `CLAIM_FIRST` plus `CHECK_THEN_ACT` still ends at `-200` with ten distinct keys.
> - Fix: test both races on every money-moving endpoint; Flexcoin's attacker used "thousands of simultaneous requests" and needed no retries at all.

> [!warning] Check outside the transaction, or lock the wrong thing
> - Trigger: the read that decides is made before `BEGIN`, or `FOR UPDATE` locks a row other than the one that is debited.
> - Symptom: the lock exists and protects nothing; ACIDRain reports Magento used `SELECT FOR UPDATE` while "the read used in the inventory check was made outside of the transaction".
> - Fix: the decision read, the lock, and the write share one transaction, and a code review checks that the locked row is the written row.

> [!warning] Raising isolation without a retry loop
> - Trigger: switching the endpoint to `REPEATABLE READ` or `SERIALIZABLE` to "make it safe".
> - Symptom: overdrafts stop and a burst of `500`s starts, with `could not serialize access due to concurrent update` (SQLSTATE `40001`); PostgreSQL's docs say applications at these levels "must be prepared to retry transactions due to serialization failures" (Sections 13.2.2 and 13.2.3).
> - Fix: a bounded retry that re-reads and re-decides, with the idempotency claim inside the retried block; see [[Transaction-Isolation-Levels-and-Concurrency-Anomalies-in-APIs]].

> [!warning] Locks acquired in inconsistent order across accounts
> - Trigger: a transfer endpoint that locks the source then the destination, hit by two opposite transfers.
> - Symptom: deadlock; PostgreSQL detects it and aborts one transaction with SQLSTATE `40P01` (`deadlock_detected`); the docs advise acquiring locks "in a consistent order" (Section 13.3.4).
> - Fix: lock rows in ascending id order; see [[Preventing-and-Recovering-from-Database-Deadlocks-in-API-Transactions]].

> [!warning] Holding the row lock across slow work
> - Trigger: the `FOR UPDATE` is taken first and an outbound call, a fraud check, or a long computation follows.
> - Symptom: every withdrawal on that account queues behind the slowest one, and each waiter holds a pooled connection; the PostgreSQL docs note a waiting transaction "will wait indefinitely for conflicting locks to be released" (Section 13.3.4).
> - Fix: take the lock as late as possible (guarded `UPDATE` last), never across network I/O, and set `lock_timeout`; see [[Case-Study-Connection-Pool-Exhaustion-from-Holding-DB-Sessions-Across-Slow-Outbound-HTTP-Calls]].

> [!warning] Replaying a stale failure
> - Trigger: storing the `422` for a key and replaying it forever.
> - Symptom: the lab's `test_a_rejected_request_is_replayed_for_the_same_key_not_retried`: after a deposit the same key still returns `422`; this is the correct at-most-once behavior and a product surprise.
> - Fix: document that a key names one decision, tell clients to use a new key for a new attempt, and expire keys (Stripe v1 allows removal after 24 hours).

## Security and robustness

The threat model is a client that controls both timing and keys.
Flexcoin's attacker opened a fresh account, deposited, waited for confirmations, and then fired the race; Homakov needed two sessions and six attempts; Bailis and Warszawski observe that "a third party can programmatically trigger database-backed behavior at a much higher rate than normal" and that triggering and verifying each attack took about two hours (ACIDRain Sections 1 and 4.2).
Mapped to OWASP API Security 2023, this is mostly API6:2023, Unrestricted Access to Sensitive Business Flows, whose exploitation "usually involves understanding the business model backed by the API, finding sensitive business flows, and automating access to these flows".

Defense in depth, in order of strength.

1. Make the check and the act one statement or one lock: guarded `UPDATE`, or `FOR UPDATE` over the row that is debited.
2. Claim the idempotency key atomically and scope it to the authenticated principal and the operation; an unscoped key lets tenant A replay tenant B's stored reply, which is the object-level authorization class in [[Case-Study-Multi-Tenant-BOLA-and-Mass-Assignment-Privilege-Escalation]].
3. A `CHECK (balance >= 0)` constraint so that a future code path that forgets the guard fails loudly with `23514`.
4. Bind the key to a request fingerprint and reject mismatches with `422`, as the draft specifies, so the same key cannot be reused for a larger amount (draft-08 Section 2.7).
5. Rate limits and per-flow quotas to shrink the blast radius, never as the primary control: they bound how fast an attacker can exploit a race, not whether the race exists.
6. An invariant monitor that recomputes `balance + sum(ledger) == opening` and flags `max_rows_per_key > 1` and negative balances (the lab's `Audit` computes exactly these), so a regression pages someone before an auditor finds it.
7. A concurrency test in CI that fires N simultaneous requests at every money-moving endpoint, with distinct and with identical keys.

Input validation edge cases: the lab validates `amount` as a positive integer and the key as 1 to 255 characters; money is an integer minor unit because floating-point sums make `conserved` checks unreliable, and key length follows Stripe's 255-character limit (as of 2026-11).
Failure paths must also be atomic: a request that dies after the debit and before the key row is stored must not leave a debit without a reply, which is why the lab commits the balance, ledger, and key row in one transaction.

## The principal's view

The decision is where the invariant lives.
There are four places, each with a cost.

- In the statement: guarded `UPDATE` and `CHECK` constraints are cheap, local, and survive refactors; they scale to one row's lock queue.
- In the transaction: `FOR UPDATE` or `SERIALIZABLE` plus retry is general (multi-row invariants) but adds lock hold time or retry complexity.
- In a single writer: partition accounts onto one worker or queue, so there is no concurrency to race; throughput scales by partition count, and the cost is an operational component and head-of-line blocking per partition.
- In the data model: an append-only ledger with balances as a derived view makes overdraft a query over entries instead of a mutable cell; the cost is read amplification and a harder migration.

My default for a payments-adjacent endpoint is a guarded `UPDATE` as the last statement of a short transaction that begins with an atomic key claim, a `CHECK` constraint, and the concurrency test in CI.
The downside to name: a hot account has a hard serial ceiling set by lock hold time, and the fix for that is architectural (partition, batch, or reserve-and-settle), not a faster lock.
Choose a different paradigm when the money crosses a service boundary: a transaction cannot span two services, so use a transactional outbox and sagas, see [[Transactional-Outbox-Pattern-Solving-Dual-Writes-Between-DB-and-Events]], and let the ledger service own the invariant.

Organizationally, idempotency is usually built as shared middleware and the balance invariant belongs to the domain team, so each team can truthfully say the other half is handled.
The review checklist that closes that seam: who claims the key, in which statement; what serializes the balance; which test fires concurrent requests; what the monitor asserts.
Client behavior feeds the first race: aggressive timeouts and retries make same-key concurrency the common case, not the rare one; see [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]].

## Interview questions

> [!question] L5: Why does wrapping a read and a write in a transaction not prevent a double withdrawal under PostgreSQL's default isolation?
>
> > [!success]- Answer
> > The default is `READ COMMITTED`, where each statement takes its own snapshot.
> > The `SELECT` takes no lock, so another transaction can read the same balance and both pass the check.
> > The `UPDATE` then waits for the row lock and applies to the newest row, so both debits land.
> > The check and the act need one atomic step: `FOR UPDATE` or a guarded `UPDATE ... WHERE balance >= :a`.
> >
> > Follow-up: what changes if you run the same code at `REPEATABLE READ`?

> [!question] L5: Which two distinct races exist in a withdrawal API that accepts an `Idempotency-Key`, and which concurrent traffic triggers each?
>
> > [!success]- Answer
> > A duplicate-execution race fires when the same key arrives concurrently, usually from a client retrying after a timeout.
> > An overdraft race fires when different keys arrive concurrently, usually from an attacker or a burst of unrelated requests.
> > The key stops only the first, and only if it is claimed atomically.
> >
> > Follow-up: in the lab's matrix, which strategy still overdraws with distinct keys?

> [!question] L5: Predict the output of printing the balance and the status codes after ten simultaneous `POST` requests of 30 with distinct keys hit the naive handler on a balance of 100.
>
> > [!success]- Answer
> > The balance is `-200` and all ten responses are `201`, because every request reads 100 and passes `100 >= 30` before any `UPDATE` runs.
> > The `UPDATE`s are serialized by the row lock and each subtracts 30 from the newest value, so ten debits land: `100 - 300 = -200`.
> > This is the lab's `test_naive_handler_overdraws_with_ten_distinct_keys`.
> >
> > Follow-up: what are the balance and the status mix with `CLAIM_FIRST` plus `FOR_UPDATE`?

> [!question] L6: Debug this API, where a customer is charged three times for one logical request and no account is overdrawn, given a handler that selects the idempotency row, then locks the account with `FOR UPDATE`, then debits, then inserts the key row.
>
> > [!success]- Answer
> > The idempotency lookup runs before the serialization point and the key table has no unique index, so all concurrent same-key requests find no row.
> > They then queue on the account lock and each debits in turn until the balance cannot cover the amount, which for 100 and 30 is three debits.
> > The balance invariant holds, so nothing looks wrong on the account, but the at-most-once invariant is broken.
> > Fix it by claiming the key first with `INSERT ... ON CONFLICT DO NOTHING` against a unique index, so only one request proceeds.
> >
> > Follow-up: what does the loser return, and why must that read be a separate statement?

> [!question] L6: Compare `SELECT ... FOR UPDATE` with `UPDATE ... WHERE balance >= :a RETURNING balance` for the balance step.
>
> > [!success]- Answer
> > Both serialize on the row lock and both are correct under `READ COMMITTED`.
> > The guarded `UPDATE` is one statement, takes the lock as late as possible, needs no comparison in application code, and signals insufficient funds by returning zero rows.
> > `FOR UPDATE` suits multi-step decisions that read several values before writing, at the cost of holding the lock across the extra round trips.
> > Neither helps if the decision read happens outside the transaction.
> >
> > Follow-up: how do you keep a hot account from becoming a throughput ceiling?

> [!question] L6: Why is `INSERT ... ON CONFLICT DO NOTHING` the right claim, and what must follow it?
>
> > [!success]- Answer
> > The unique index check is part of the index insertion, and an insert that meets an uncommitted conflicting key waits for that transaction to end and then re-checks, so exactly one inserter wins.
> > `DO NOTHING` converts the loser's unique violation into zero rows, which the handler treats as "already claimed".
> > The loser then reads the stored reply in a new statement, which under `READ COMMITTED` sees the winner's commit, and replays it.
> > If the claim and the work are in one transaction, the loser blocks until the winner commits.
> >
> > Follow-up: how does returning `409` for an in-flight request, as the draft header specification says, change the design?

> [!question] L6: After your fix raised the isolation level to `SERIALIZABLE` the overdrafts stopped but the error rate rose, so what happened and what is missing?
>
> > [!success]- Answer
> > Conflicting transactions are now aborted with SQLSTATE `40001` instead of being allowed to commit anomalies.
> > The handler has no retry loop, so each abort surfaces as a `500`.
> > Add a bounded retry that restarts the whole transaction, re-reads, and re-decides, and keep the idempotency claim inside the retried unit.
> > Retries multiply load under contention, so cap attempts and add jitter.
> >
> > Follow-up: why is the idempotency claim part of the retried transaction rather than outside it?

> [!question] L7+: Which options exist for the withdrawal path of one account that receives 5,000 requests per second, and which do you pick?
>
> > [!success]- Answer
> > A single row lock serializes at about one over the lock hold time, which at a millisecond round trip is on the order of hundreds per second, so one hot row cannot absorb 5,000.
> > Options are partitioning the account into sub-balances or buckets, reserve-and-settle where reservations are cheap and settlement is batched, a single-writer queue per account, and an append-only ledger with a periodically materialized balance.
> > I would pick a single-writer or sharded design with an atomic idempotency claim at the front and a database `CHECK` as a backstop, because it removes the contention instead of managing it.
> > The cost is operational complexity and ordering semantics that must be specified.
> >
> > Follow-up: what does the client see while a reservation is not yet settled?

> [!question] L7+: How do you critique a postmortem whose only action item is "we will add idempotency keys"?
>
> > [!success]- Answer
> > Keys address duplicate execution by one client and do nothing against an adversary who rotates keys or against two legitimate requests that together exceed the balance.
> > The root cause is a non-atomic check and act on balance, so the action item is an atomic balance step plus a database invariant.
> > Add a concurrency test that fires identical and distinct keys, an invariant monitor, and key scoping to the authenticated principal.
> > Keys are still worth adding for retry safety, but the postmortem should record that they were never the control for the overdraft.
> >
> > Follow-up: how would you prove in CI that the overdraft is closed and not just less likely?

> [!question] L7+: Defend or attack: "`READ COMMITTED` is fine because PostgreSQL re-evaluates `WHERE` clauses after a lock wait."
>
> > [!success]- Answer
> > The re-evaluation is the reason a guarded `UPDATE` is safe and a relative `UPDATE` never loses a decrement, so the claim is true for single statements.
> > It is false for check-then-act across statements, because the first statement's snapshot is gone before the second runs.
> > The documentation says Read Committed is "unsuitable for commands that involve complex search conditions; however, it is just right for simpler cases", such as updating a predetermined row.
> > The engineering rule is to express the invariant inside one statement or under one lock, and to stop relying on application-side comparisons of values read earlier.
> >
> > Follow-up: which invariants cannot be expressed in one statement, and what do you use for them?

## Related

Prerequisites: [[Case-Study-Database-Migration-ACCESS-EXCLUSIVE-Lock-Convoy-Taking-Down-an-API]]

Next: [[Case-Study-Webhook-Self-DDoS-and-Cloud-Metadata-SSRF-Exploit]]

See also: [[API-Fundamentals]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/17-Concurrency-in-Web-Services-and-Coding]], [[Transaction-Isolation-Levels-and-Concurrency-Anomalies-in-APIs]], [[Optimistic-vs-Pessimistic-Locking-Version-ID-Col-and-FOR-UPDATE-SKIP-LOCKED]], [[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]], [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]], [[Preventing-and-Recovering-from-Database-Deadlocks-in-API-Transactions]], [[Transactional-Outbox-Pattern-Solving-Dual-Writes-Between-DB-and-Events]], [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]], [[Case-Study-Connection-Pool-Exhaustion-from-Holding-DB-Sessions-Across-Slow-Outbound-HTTP-Calls]], [[Case-Study-Multi-Tenant-BOLA-and-Mass-Assignment-Privilege-Escalation]]

- Lab: `labs/tests/f24_api_failure_case_studies/test_case_study_double_spend_race_condition_from_non_atomic_idempotency_and_read_committed.py`

## Further reading

- https://www.postgresql.org/docs/19/transaction-iso.html - Section 13.2.1 is the authoritative statement of per-statement snapshots, lock-wait behavior, and `WHERE` re-evaluation that this whole failure depends on.
- https://www.postgresql.org/docs/18/index-unique-checks.html - Section 63.5 explains why a unique index insert waits for an uncommitted conflicting key, the basis of the atomic claim.
- https://www.postgresql.org/docs/18/explicit-locking.html - Sections 13.3.2 and 13.3.4 define row-level lock modes and the consistent-order deadlock advice.
- https://www.postgresql.org/docs/18/sql-insert.html - the `ON CONFLICT` clause semantics used for the claim.
- https://github.com/postgres/postgres/blob/REL_18_STABLE/src/backend/executor/nodeModifyTable.c - `ExecCheckTupleVisible` shows why a `DO NOTHING` claim raises `40001` above `READ COMMITTED`.
- http://www.bailis.org/papers/acidrain-sigmod2017.pdf - Warszawski and Bailis, "ACIDRain": level-based versus scope-based anomalies, 22 vulnerabilities, and the Flexcoin incident.
- https://web.archive.org/web/20140304/http://www.flexcoin.com/ - the primary Flexcoin notice and its 2014-03-04 update.
- https://sakurity.com/blog/2015/05/21/starbucks.html - a first-person gift-card race with the exact attack shape.
- https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-08.txt - the in-progress specification of `Idempotency-Key`, its `409` and `422` behaviors.
- https://www.rfc-editor.org/rfc/rfc9110.txt - Sections 9.2.2, 15.5.10, and 15.5.21 define idempotent methods, `409`, and `422`.
- https://docs.stripe.com/api/idempotent_requests - a production idempotency contract: saved status and body, concurrent-request handling, and key retention.
- https://brandur.org/idempotency-keys - atomic phases and key locking as a worked design.
- https://www.sqlite.org/isolation.html - why SQLite's transaction behavior differs from `READ COMMITTED`.
