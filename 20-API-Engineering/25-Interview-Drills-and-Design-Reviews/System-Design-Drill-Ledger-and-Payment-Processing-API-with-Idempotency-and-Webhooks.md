---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc9457.txt"
  - "https://www.rfc-editor.org/rfc/rfc9651.txt"
  - "https://www.rfc-editor.org/rfc/rfc8259.txt"
  - "https://www.rfc-editor.org/rfc/rfc7493.txt"
  - "https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-08.txt"
  - "https://docs.stripe.com/api/idempotent_requests.md"
  - "https://docs.stripe.com/webhooks.md"
  - "https://brandur.org/idempotency-keys"
  - "https://raw.githubusercontent.com/standard-webhooks/standard-webhooks/main/spec/standard-webhooks.md"
  - "https://microservices.io/patterns/data/transactional-outbox.html"
  - "https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html"
  - "https://docs.tigerbeetle.com/coding/data-modeling/"
  - "https://docs.tigerbeetle.com/coding/two-phase-transfers/"
  - "https://docs.tigerbeetle.com/concepts/oltp/"
  - "https://www.postgresql.org/docs/18/explicit-locking.html"
  - "https://www.postgresql.org/docs/18/transaction-iso.html"
  - "https://www.postgresql.org/docs/18/sql-select.html"
  - "https://www.postgresql.org/docs/18/sql-insert.html"
  - "https://www.postgresql.org/docs/18/errcodes-appendix.html"
  - "https://www.sqlite.org/lang_transaction.html"
  - "https://www.sqlite.org/rescode.html"
  - "https://docs.python.org/3/library/sqlite3.html"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa6-unrestricted-access-to-sensitive-business-flows/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa7-server-side-request-forgery/"
---

# System Design Drill (L6/L7): Design a Double-Entry Payment and Ledger API with Multi-Phase Idempotency-Keys, Optimistic/Pessimistic Locking, and Transactional Outbox Webhooks

> [!summary] Claim
> A payment API stays correct under client retries, worker crashes, and concurrent writers when one database transaction owns the idempotency key, the balanced postings, the balance writes, and the outbox event, and when every call to a foreign system sits between two such transactions behind a durable recovery point.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: an append-only double-entry ledger where every transfer inserts postings that sum to zero, the key row and the webhook event commit in the same transaction, and a payout is hold, foreign call, settle, with the phase stored on the key row.
- Contract rule: `Idempotency-Key` is scoped per tenant, bound to a fingerprint of the request, and answered from the stored response on replay; the same key with a different body is `422`, and balance decisions are made under a lock, a version compare-and-set, or a guarded `UPDATE`, never on a stale read.
- Trap: a transaction that stays open across the processor call, a balance read that is written back without a version check, and a webhook sent before the commit all look correct in a single-client test and lose or duplicate money under retries.
- Portability fact: the lab runs the same invariants on SQLite 3.53.1 under CPython 3.14.6, where `BEGIN IMMEDIATE` stands in for `SELECT ... FOR UPDATE`; PostgreSQL row locks, `40001` retries, and `40P01` deadlocks are cited from its documentation, not executed here.
- When not to use it: one ledger database per bounded context is the design; across shards or providers you need sagas and reconciliation, and above the throughput of one hot row you need a purpose-built ledger engine or split accounts.

## Mental model

```mermaid
sequenceDiagram
    participant C as Client
    participant A as API worker
    participant D as Ledger DB
    participant P as Processor
    participant R as Outbox relay
    participant W as Merchant webhook
    C->>A: POST /v1/payouts<br/>Idempotency-Key: "k1"
    A->>D: tx 1: key row HELD + hold transfer
    D-->>A: commit
    A->>P: payout(downstream key)
    Note over A,P: crash or timeout here is safe:<br/>retry resumes at HELD
    P-->>A: reference po_1
    A->>D: phase = PSP_DONE (compare-and-set)
    A->>D: tx 3: settle transfer + FINALIZED + outbox row
    D-->>A: commit
    A-->>C: 201 stored response
    C->>A: retry same key
    A-->>C: 201 same body (replayed)
    R->>D: poll unpublished outbox rows
    R->>W: signed POST, at least once
    W-->>R: 2xx or retry later
```

The client sends one logical request, possibly many times.
The first transaction records the key and moves the money into a holding account, so the ledger already says what is in flight before the processor is touched.
The processor call happens outside any transaction and carries a key derived from the client's key, so a repeated call returns the first result instead of paying twice.
The second and third steps move the recovery point forward; whichever worker retries reads the phase and continues from there.
Settlement, the cached response, and the webhook event commit together, so the event exists if and only if the money moved.
The relay then delivers the event at least once, and the receiver deduplicates by event id.

## How it works

### The interview frame and what this note leaves to siblings

The drill is: design a payment and ledger API that handles `POST` retries, double clicks, crashing workers, a flaky processor, and merchants who need to learn the outcome.
The questions to ask first are the ones that change the design: one currency per transfer or conversion, can any account go negative, is the processor idempotent on a caller-supplied key, what is the peak rate on the hottest single account, and how long must a key remain valid.
This note owns the ledger data model, the idempotent write path, the three concurrency-control modes, the multi-phase payout, and the outbox.
It leaves the fan-out delivery platform to [[System-Design-Drill-High-Fan-Out-Webhook-and-Event-Delivery-Platform]], per-tenant throttling to [[System-Design-Drill-Multi-Tenant-Global-Rate-Limiter-and-Quota-Gateway]], contract evolution to [[System-Design-Drill-Ten-Year-API-Versioning-and-Zero-Downtime-Schema-Evolution-Engine]], and the header specification itself to [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]].
It does not repeat the isolation-level catalog in [[Transaction-Isolation-Levels-and-Concurrency-Anomalies-in-APIs]] or the outbox internals in [[Transactional-Outbox-Pattern-Solving-Dual-Writes-Between-DB-and-Events]]; it shows how they compose.

### Double-entry data model

A ledger is three tables and one rule.
`accounts` hold a cached `balance` and a `version`.
`transfers` are immutable and carry a deterministic id.
`postings` are signed rows, one per account touched, and the postings of one transfer sum to zero.
The rule is that nothing updates or deletes a posting; a mistake is corrected by a new transfer that reverses it.

TigerBeetle's data model is the cleanest primary description of the same idea.
It tracks each account's cumulative posted debits and credits, leaves the balance as `debits - credits` or `credits - debits` depending on the account type, makes accounts and transfers immutable once created, and stores amounts as unsigned 128-bit integers in the smallest currency unit, so `123.45 USD` is the integer `12345` at asset scale 2 (TigerBeetle data modeling, "Debits vs Credits", "Fractional Amounts and Asset Scale").
It also states that the primary purpose of an `id` is to serve as an idempotency key, because a client whose reply was lost will retry and the database must not move the money twice (TigerBeetle data modeling, `id`).
The lab borrows both ideas: `derive_id` computes the transfer id from `(scope, key)`, so a crash-and-retry recomputes the same primary key and the `PRIMARY KEY` on `transfers` is a second line of defense behind the key row.

The lab stores one signed `postings.amount` per leg, positive for the account whose balance grows and negative for the account whose balance shrinks, in the account's natural sign.
A customer wallet is a liability of the operator, so crediting it raises the balance, which is the credit-balance convention TigerBeetle describes for liabilities.
The sum of all postings is then zero, which is the executable form of "total debits equal total credits".
The `world` account is the only one allowed to go negative: it is where money enters the system, so a funded system has `world` at minus the total supply and every other account at or above zero.
The `CHECK (allow_negative = 1 OR balance >= 0)` constraint on `accounts` is the last line of defense against overdraft; the application checks first so the client gets a `422` and not an integrity error.

Two derived numbers matter in review.
The balance column is a cache, and `Ledger.audit` recomputes it from postings: `drift` lists any account whose cached balance differs from its postings, and `unbalanced` lists any transfer whose postings do not sum to zero.
A production system runs that query continuously on a replica, because a drift alarm is the only way to learn that a bug or a manual repair broke an invariant.

Money crosses the wire as integers.
RFC 8259 Section 6 allows implementations to limit range and precision and observes that integers in `[-(2**53)+1, (2**53)-1]` are the ones all binary64 implementations agree on; RFC 7493 Section 2.2 tells I-JSON senders not to expect a receiver to treat an integer outside that range as exact.
`TransferRequest.parse` therefore accepts `type(amount) is int` in `1..2**53-1`, rejecting `1.5`, `true` (a `bool` is an `int` subclass in Python), and `2**53`.
An API that needs larger amounts, such as a currency with many minor units or a unit scale finer than cents, sends the amount as a decimal string, never as a float.

### The API surface and the contract

The lab exposes three routes.
`POST /v1/transfers` moves money between two ledger accounts in one transaction.
`POST /v1/payouts` moves money to an external beneficiary through the processor and is the multi-phase flow.
`GET /v1/accounts/{account_id}` returns the balance with a strong `ETag` built from the account `version`.

Status codes follow what the specifications say.
`POST` is neither safe nor idempotent by definition, and a client `SHOULD NOT` automatically retry a request with a non-idempotent method unless it has some means to know the request semantics are actually idempotent or some means to detect that the original request was never applied (RFC 9110 Section 9.2.2, Section 9.3.3); the `Idempotency-Key` is that means.
draft-ietf-httpapi-idempotency-key-header-08 (22 October 2026, an Internet-Draft, so not a standard as of 2026-11) defines the header as a Structured Field String (Section 2.1), requires the key to be unique and not reused with a different payload (Section 2.2), allows a fingerprint of the payload (Section 2.4), and tells the resource to answer a missing key with `400`, a reused key with a different payload with `422` (citing RFC 9110 Section 15.5.21), and a retry that arrives while the original is still running with `409` (Section 2.7).
RFC 9110 Section 15.5.10 describes `409` as a conflict with the current state of the target resource that the user might be able to resolve, and draft-08 Section 2.7 adds that a `409` is the one error where no correction is needed before retrying.
Problem bodies are RFC 9457 `application/problem+json` objects with `type`, `status`, `title`, and `detail` members (RFC 9457 Section 3.1).
Stored business declines are the exception in the lab: `_run_transfer` and `payout` store a body such as `{"type": "insufficient-funds", "status": 422, ...}`, which the route returns, and replays, as plain `application/json` with a relative `type` and no `title`; a production API would store the full problem object and its media type.

Because RFC 9651 Section 3.3.3 serializes a String with double quotes and allows only `\"` and `\\` as escapes, `parse_idempotency_key` accepts `"abc-123"` and rejects the bare token `abc-123` with `400`.
draft-08 Section 2.1 makes the field an Item, and an RFC 9651 Item may carry parameters, so `"abc-123";v=1` is a valid field value that the lab's whole-value regex also rejects; a full Structured Fields parser would accept it and ignore unknown parameters.
That is a deliberate strictness: Stripe's documented examples send a bare key (`Idempotency-Key: KG5LxwFBepaKHyUD`), and a public API that must accept existing SDKs would accept both and document it.
The lab also bounds the key at 255 characters, the limit Stripe documents (Stripe, "Idempotent requests"), because an unbounded key is an unbounded index entry.

What the lab stores and replays matches the Stripe v1 rule: the status code and body of the first request are saved once execution begins, validation failures and concurrent-conflict responses are not saved, and a retry gets the saved response including errors (Stripe, "Idempotent requests").
In the lab, `400` validation errors are raised before any transaction starts, and a `404` for an unknown account or a `422` for a reused key raises inside the write transaction and rolls it back, so in every case the key is not consumed (`test_unknown_account_is_404_and_does_not_burn_the_key`).
A business decline such as insufficient funds is stored and replayed; a client that tops up and retries with the same key keeps getting the decline and must use a new key.
Stripe v1 may prune keys at least 24 hours old, and a reused key after pruning creates a fresh request; Brandur suggests a reaper threshold of about 72 hours so a bad Friday deploy can be repaired by Monday (Brandur, "Designing robust and predictable APIs with idempotency", "The reaper").
The lab has no expiry; draft-08 says a resource SHOULD define an expiration policy and publish it, and that its published idempotency specification MUST include the expiration policy if applicable (draft-08 Sections 2.3 and 2.5.2).

The scope of a key is the tenant.
`idempotency_keys` has `PRIMARY KEY (scope, key)`, so two tenants can use the same string without seeing each other's responses, which Brandur's schema also enforces with a unique index on `(user_id, idempotency_key)`.

### The single-transaction path

For a transfer between two ledger accounts there is no foreign system, so the whole request is one atomic phase.
In Brandur's vocabulary an atomic phase is a set of local mutations that run in a transaction between foreign state mutations, and a recovery point is the named checkpoint reached after an atomic phase or a foreign mutation (Brandur, "Atomic phases", "Recovery points").
With no foreign mutation there is one phase, so the key row can be inserted and finalized inside the same transaction and the `STARTED` phase is never visible to another connection.

Consequences worth stating out loud in an interview:

- A concurrent duplicate does not see an in-flight row, because the first request holds the write lock until it commits; the second request then finds the finalized row and replays it.
  The `409` that draft-08 Section 2.7 describes can arise only when a key row is committed before the work finishes, which is the payout flow; the lab does not return it there either, and instead lets the duplicate drive the same phases (see "Two honest limits" below).
- A crash before `COMMIT` leaves no key row, no postings, no balance change, and no event, so the retry is a first request.
- The response that the client received and the response that is replayed are the same JSON value but not the same bytes.
  `_finalize` stores `json.dumps(body, sort_keys=True)`, while the first response serializes the in-memory dict in insertion order through Starlette's `JSONResponse.render`, which does not sort keys (starlette 1.10.0 starlette/responses.py, `JSONResponse.render`).
  Measured with `httpx.ASGITransport` against the lab app: the first body begins `{"id":"trf_...","source":...` and the replay begins `{"amount":100,"currency":"USD",...`, and `a.content == b.content` is `False` while `a.json() == b.json()` is `True`.
  A client that hashes response bytes would see a difference; an API that promises byte-identical replays stores and returns the exact response bytes.

The write transaction is `BEGIN IMMEDIATE`.
SQLite supports multiple simultaneous read transactions but only one simultaneous write transaction (SQLite, "Transaction", "Read transactions versus write transactions"), `BEGIN IMMEDIATE` starts the write transaction at once instead of at the first write statement, and a `BEGIN DEFERRED` transaction that read first and then tries to write can fail with `SQLITE_BUSY` (SQLite, "Transaction", "DEFERRED, IMMEDIATE, and EXCLUSIVE transactions").
In WAL mode the specific failure is `SQLITE_BUSY_SNAPSHOT`: a connection that read, saw another connection write, and then tried to promote its read transaction to a write transaction gets the error because its view is obsolete (SQLite, "Result and Error Codes", 517).
The lab therefore never upgrades a read transaction; it starts the write transaction first.
Python 3.12 added the `autocommit` parameter to `sqlite3.connect`, and `autocommit=True` leaves transaction control to explicit `BEGIN` and `COMMIT` statements (Python `sqlite3` documentation, "Transaction control via the autocommit attribute"), which is why `Ledger.connect` passes it.

```python
@contextmanager
def write_transaction(conn: sqlite3.Connection) -> Generator[None]:
    """`BEGIN IMMEDIATE` takes SQLite's write lock up front: the lab's `FOR UPDATE`."""
    conn.execute("BEGIN IMMEDIATE")
    try:
        yield
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    conn.execute("COMMIT")
```

### Three ways to decide a balance safely

The anomaly is the lost update: two requests read a balance of 100, both decide that a debit of 60 is allowed, and both write.
PostgreSQL's documentation shows why a single `UPDATE accounts SET balance = balance + 100.00 WHERE acctnum = 12345` is safe in Read Committed: a second updater waits for the first to commit, then re-evaluates the `WHERE` clause on the updated row version and applies its operation to it (PostgreSQL 18 documentation, "Transaction Isolation", Section 13.2.1).
The same section says that Read Committed's partial snapshot makes it unsuitable for commands that involve complex search conditions.
The re-evaluation applies only to the `WHERE` clause of the updating command itself, so a balance the application read in an earlier statement and writes back later is never rechecked; that is an inference from the documented rule, not a sentence in the documentation.
The lab implements the three standard answers behind one `mode` argument and tests the same invariants against each.

**Pessimistic (`mode="pessimistic"`).**
Take the lock first, then read, then write.
On PostgreSQL this is `SELECT ... FOR UPDATE` on both accounts; `NOWAIT` raises an error instead of waiting and `SKIP LOCKED` skips rows that cannot be locked immediately (PostgreSQL 18 documentation, `SELECT`, "The Locking Clause").
Two transactions that lock the same rows in opposite orders deadlock; PostgreSQL detects it and aborts one, and the documented best defense is to acquire locks on multiple objects in a consistent order, with retry on abort as the fallback (PostgreSQL 18 documentation, "Explicit Locking", Section 13.3.4).
`Ledger._load` sorts the account ids before it reads them for exactly that reason: a transfer from `bob` to `alice` and one from `alice` to `bob` lock `alice` first in both cases.
SQLite has no row locks, so the lab's `BEGIN IMMEDIATE` takes a database-wide write lock; the ordering is carried by the code but cannot deadlock here, so the lab does not prove the deadlock property and the note does not claim it.
The cost of pessimism is that the hottest account serializes every transfer that touches it for the length of the transaction, and a transaction that is held open across a network call holds the lock for that call too; so long as no deadlock is detected, a PostgreSQL transaction seeking a row-level lock waits indefinitely for conflicting locks, which the documentation says makes it a bad idea to hold transactions open for long periods (PostgreSQL 18 documentation, Section 13.3.4).

**Optimistic (`mode="optimistic"`).**
Read without a lock, remember the `version`, and make every balance write a compare-and-set: `UPDATE accounts SET balance = ?, version = ? WHERE id = ? AND version = ?`.
A `rowcount` of zero means someone else changed the row after the read, and the whole attempt is abandoned and retried.
A decline needs the same protection as a write, because "insufficient funds" decided on a stale balance is a wrong answer that would then be stored under the key; `_check_versions` re-reads the versions inside the write transaction before any decision is made.
Under PostgreSQL Repeatable Read the database does the equivalent for you and raises `could not serialize access due to concurrent update`, and the application must retry the whole transaction; Serializable does the same for read/write dependencies, and its failures always carry SQLSTATE `40001` (PostgreSQL 18 documentation, Sections 13.2.2 and 13.2.3; SQLSTATE names in "PostgreSQL Error Codes").
Optimistic control is the right default when conflicts are rare and the decision needs reads of several rows; it degrades to livelock-prone retries on a hot account, which is the measurement in "Numbers and limits".
The HTTP form of the same idea is `If-Match` with a strong entity tag, which makes the method conditional on the current representation matching, and a failed precondition is `412` (RFC 9110 Section 13.1.1, Section 15.5.13); the lab's `GET /v1/accounts/{id}` returns `ETag: "<version>"` so that a client editing account metadata can send `If-Match`.
A money movement does not take `If-Match`, because the client does not know the balance and the server can retry internally; see [[Optimistic-Concurrency-Control-If-Match-and-412-Precondition-Failed]] and [[Optimistic-vs-Pessimistic-Locking-Version-ID-Col-and-FOR-UPDATE-SKIP-LOCKED]].

**Guarded delta update (`mode="atomic"`).**
Do not read the balance at all: `UPDATE accounts SET balance = balance - ?, version = version + 1 WHERE id = ? AND (allow_negative = 1 OR balance >= ?)`.
The `WHERE` clause is the funds check, evaluated against the current row under the row lock the `UPDATE` takes, and a `rowcount` of zero is the decline.
There is no stale decision to retry, so there are no version conflicts; the price is that the check logic lives in SQL and more complex rules (a daily limit, a fee tier) do not fit.
The two `UPDATE` statements run in sorted account order for the lock-ordering reason above, and the whole decision runs inside a `SAVEPOINT`, because if the debit is second and fails, the credit already written must be undone before the decline is stored; catching the decline and returning the `422` without `ROLLBACK TO decision` would commit the half-applied credit together with the stored decline, while re-raising instead would roll back the whole transaction and store no decline at all.
The test `test_decline_after_the_credit_leg_was_written_leaves_no_partial_write` targets that bug by choosing accounts whose sort order puts the credit leg first; no mutation run recorded here confirms it fails without the `SAVEPOINT` (see the end of "Worked example").

```python
    def _post(
        self,
        conn: sqlite3.Connection,
        transfer_id: str,
        kind: str,
        currency: str,
        amount: int,
        source: AccountRow,
        destination: AccountRow,
        *,
        check_funds: bool = True,
    ) -> None:
        """Insert one balanced transfer; every balance write is a compare-and-set on version."""
        if source.currency != currency or destination.currency != currency:
            raise ProblemError(422, "currency-mismatch", "Accounts must hold the transfer currency")
        if check_funds and not source.allow_negative and source.balance < amount:
            raise ProblemError(422, "insufficient-funds", f"{source.id} holds {source.balance}")
        conn.execute(
            "INSERT INTO transfers (id, kind, currency, amount) VALUES (?, ?, ?, ?)",
            (transfer_id, kind, currency, amount),
        )
        for row, delta in sorted(((source, -amount), (destination, amount)), key=lambda p: p[0].id):
            conn.execute(
                "INSERT INTO postings (transfer_id, account_id, amount) VALUES (?, ?, ?)",
                (transfer_id, row.id, delta),
            )
            cur = conn.execute(
                "UPDATE accounts SET balance = ?, version = ? WHERE id = ? AND version = ?",
                (row.balance + delta, row.version + 1, row.id, row.version),
            )
            if cur.rowcount != 1:
                raise StaleVersionError(row.id)

    def _post_atomic(
        self, conn: sqlite3.Connection, transfer_id: str, req: TransferRequest
    ) -> None:
        """Guarded delta update: no read, so no stale decision to retry."""
        src = self._load(conn, (req.source,))[req.source]
        dst = self._load(conn, (req.destination,))[req.destination]
        if src.currency != req.currency or dst.currency != req.currency:
            raise ProblemError(422, "currency-mismatch", "Accounts must hold the transfer currency")
        for account_id in sorted((req.source, req.destination)):  # same lock order for everyone
            if account_id == req.source:
                cur = conn.execute(
                    "UPDATE accounts SET balance = balance - ?, version = version + 1 "
                    "WHERE id = ? AND (allow_negative = 1 OR balance >= ?)",
                    (req.amount, account_id, req.amount),
                )
                if cur.rowcount != 1:
                    raise ProblemError(422, "insufficient-funds", f"{account_id} holds too little")
            else:
                conn.execute(
                    "UPDATE accounts SET balance = balance + ?, version = version + 1 WHERE id = ?",
                    (req.amount, account_id),
                )
        conn.execute(
            "INSERT INTO transfers (id, kind, currency, amount) VALUES (?, 'transfer', ?, ?)",
            (transfer_id, req.currency, req.amount),
        )
        for account_id, delta in ((req.source, -req.amount), (req.destination, req.amount)):
            conn.execute(
                "INSERT INTO postings (transfer_id, account_id, amount) VALUES (?, ?, ?)",
                (transfer_id, account_id, delta),
            )
```

### Multi-phase payout: hold, foreign call, settle

A call to a processor is a foreign state mutation, and a local ACID database cannot roll it back (Brandur, "Foreign state mutations").
The design rules from that source are: commit the atomic phase before the foreign call so a failed call leaves a record you can retry from, give the foreign call its own recovery point, and make the foreign call idempotent with a key you control.
The lab's `Ledger.payout` has three phases.

1. Phase 1, one transaction: insert the key row with phase `HELD` and post a `hold` transfer from the customer account to the `holding` account.
   If the customer cannot cover it, the key row is finalized with a stored `422` in the same transaction and no processor call is made.
2. Foreign call, no transaction open: `psp.payout(downstream_key, amount)` with `downstream_key` derived from the client's key.
   The outcome is recorded by a compare-and-set on the phase, `UPDATE ... SET phase = ? WHERE ... AND phase = 'HELD'`, committed alone: `PSP_DONE` with the processor's reference, or `PSP_DECLINED` for a definitive refusal.
3. Phase 3, one transaction: re-read the key row inside the transaction.
   If it is already `FINALIZED`, replay.
   If it is `PSP_DONE`, post `settle` from `holding` to `settlement`, store the `201`, and insert the `payout.succeeded` event.
   If it is `PSP_DECLINED`, post `release` from `holding` back to the customer, store a `422`, and insert `payout.failed`.

The hold is a real ledger transfer, so money is conserved at every instant: after phase 1 the customer has less, `holding` has more, and `Ledger.audit` still sums to zero.
TigerBeetle's native version is the two-phase transfer: a `pending` transfer reserves the amount in `debits_pending` and `credits_pending`, and a later `post_pending_transfer` or `void_pending_transfer` resolves it, each as a new immutable transfer, with an optional timeout that expires an unresolved reservation (TigerBeetle, "Two-Phase Transfers").
The difference matters: a native pending transfer expires on its own, while the lab's `holding` balance has no timer.
A stuck hold needs a background process that finds key rows older than a threshold whose phase is not `FINALIZED` and drives them forward, which is what Brandur calls the completer; his reaper is a different process that deletes keys once they are old (about 72 hours); the lab omits both (Brandur, "The completer", "The reaper").

The crash matrix, with the tests that exercise each row:

| Crash or fault point | State on disk | What the retry does | Proof |
|---|---|---|---|
| Before phase 1 commits | nothing | runs as a first request | no payout test; phase 1 is one `write_transaction`, and the same rollback is proven for transfers by `test_failure_after_postings_rolls_back_everything` |
| After phase 1 | `HELD`, funds in `holding` | calls the processor | `test_payout_resumes_from_its_recovery_point_after_a_crash[after_hold-1]` |
| Processor executed, reply lost | `HELD` | calls again with the same downstream key, gets the same reference | `test_unknown_processor_outcome_is_resolved_by_retrying_the_same_key` |
| After the call, before the phase record | `HELD` | same as the previous row; the test asserts two processor calls and one execution | `test_payout_resumes_from_its_recovery_point_after_a_crash[after_psp-2]` |
| After `PSP_DONE` | `PSP_DONE` | phase 3 only, no processor call; the test asserts one processor call in total | `test_payout_resumes_from_its_recovery_point_after_a_crash[after_record-1]` |
| After phase 3 commits | `FINALIZED` | replays the stored `201` | `test_payout_runs_hold_foreign_call_settle` |
| Ten concurrent duplicates | one key row | one settlement, one event | `test_concurrent_duplicate_payouts_settle_once` |

Two honest limits.
First, the lab has no lease and no fencing token: two workers can both drive the same key, and it stays correct only because the processor is idempotent on the downstream key and phase 3 re-reads the phase inside a write transaction.
If the processor were not idempotent, a lease with a monotonically increasing token that the storage layer checks would be required, because a paused worker can wake up after its lease expired and still write; Kleppmann's argument is that a fencing token must accompany every write so the resource can reject the stale holder (Kleppmann, "How to do distributed locking").
The sibling lab [[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]] implements the lease and epoch.
Second, the unknown-outcome case surfaces to the client as `503` with a problem body, and the lab maps `PspNetworkDropError` to it; the retry with the same key is what resolves the ambiguity, which only works because the downstream key is deterministic.

A production API usually answers a payout with `202 Accepted` and an operation resource instead of holding the connection open for the processor (RFC 9110 Section 15.3.3; see [[Long-Running-Operations-202-Accepted-and-Operation-Resources-AIP-151]]), and the third phase runs in a worker.
The recovery-point logic is identical; only the caller of the phases changes.

```python
    def payout(
        self,
        scope: str,
        key: str,
        req: TransferRequest,
        psp: PspGateway,
        crash_at: str | None = None,
    ) -> Outcome:
        """Atomic phase, foreign mutation, atomic phase, each behind a recovery point."""
        request_hash = fingerprint("POST", "/v1/payouts", req.canonical())
        base = derive_id("pay", scope, key)
        downstream_key = f"{base}:psp"
        with closing(self.connect()) as conn:
            with write_transaction(conn):  # atomic phase 1: key row and hold commit together
                row = self._existing(conn, scope, key, request_hash)
                if row is None:
                    conn.execute(
                        "INSERT INTO idempotency_keys (scope, key, request_hash, phase) "
                        "VALUES (?, ?, ?, 'HELD')",
                        (scope, key, request_hash),
                    )
                    rows = self._load(conn, (req.source, HOLDING))
                    try:
                        self._post(
                            conn,
                            f"{base}_hold",
                            "hold",
                            req.currency,
                            req.amount,
                            rows[req.source],
                            rows[HOLDING],
                        )
                    except ProblemError as exc:
                        if exc.status != 422:
                            raise
                        body = {"type": exc.code, "status": 422, "detail": exc.detail}
                        return self._finalize(conn, scope, key, 422, body)
                elif row["phase"] == "FINALIZED":
                    return self._cached(row)
            if crash_at == "after_hold":
                raise SimulatedCrashError(crash_at)
            row = conn.execute(
                "SELECT phase, external_ref FROM idempotency_keys WHERE scope = ? AND key = ?",
                (scope, key),
            ).fetchone()
            if row["phase"] == "HELD":  # foreign state mutation: never inside a transaction
                try:
                    reference = psp.payout(downstream_key, req.amount)
                    phase = "PSP_DONE"
                except PspDeclinedError:
                    reference, phase = None, "PSP_DECLINED"
                if crash_at == "after_psp":
                    raise SimulatedCrashError(crash_at)
                conn.execute(  # compare-and-set on the phase, committed alone
                    "UPDATE idempotency_keys SET phase = ?, external_ref = ? "
                    "WHERE scope = ? AND key = ? AND phase = 'HELD'",
                    (phase, reference, scope, key),
                )
                if crash_at == "after_record":
                    raise SimulatedCrashError(crash_at)
            with write_transaction(conn):  # atomic phase 3: settle or release, then finish
                row = conn.execute(
                    "SELECT * FROM idempotency_keys WHERE scope = ? AND key = ?", (scope, key)
                ).fetchone()
                if row["phase"] == "FINALIZED":
                    return self._cached(row)
                rows = self._load(conn, (req.source, HOLDING, SETTLEMENT))
                if row["phase"] == "PSP_DONE":
                    self._post(
                        conn,
                        f"{base}_settle",
                        "settle",
                        req.currency,
                        req.amount,
                        rows[HOLDING],
                        rows[SETTLEMENT],
                    )
                    body = {
                        "id": base,
                        "amount": req.amount,
                        "currency": req.currency,
                        "status": "paid",
                        "psp_reference": row["external_ref"],
                    }
                    self._emit(conn, f"evt_{base}", "payout.succeeded", body)
                    return self._finalize(conn, scope, key, 201, body)
                self._post(
                    conn,
                    f"{base}_release",
                    "release",
                    req.currency,
                    req.amount,
                    rows[HOLDING],
                    rows[req.source],
                )
                body = {"type": "payout-declined", "status": 422, "id": base}
                self._emit(conn, f"evt_{base}", "payout.failed", body)
                return self._finalize(conn, scope, key, 422, body)
```

### Transactional outbox and signed webhooks

The dual-write problem is that updating the database and telling a broker or a customer are two systems with no shared transaction; sending inside the transaction is not reliable because the transaction may not commit, and sending after the commit is not reliable because the process may crash first (microservices.io, "Transactional outbox", Problem).
The solution is to store the message in the database as part of the same transaction that updates the business entities and let a separate relay send it (microservices.io, "Transactional outbox", Solution).
In the lab, `_emit` inserts into `outbox` inside `_run_transfer` and inside phase 3 of the payout, so the event exists if and only if the postings do, and `test_failure_after_postings_rolls_back_everything` proves a failure after the postings leaves neither.

`OutboxRelay.drain` is a polling publisher: it selects unpublished rows that are due, in id order, delivers each, and marks it published afterwards.
Delivery and marking are two steps, so a crash between them leaves `published = 0` and the event is delivered again; the guarantee is at-least-once, and `test_crash_between_send_and_mark_duplicates_and_receiver_dedupes` shows two deliveries and one handled event.
The receiver is where exactly-once effect is manufactured: Stripe tells integrators to log the event ids they have processed and skip those, and not to use the `created` timestamp, which is recorded in seconds and can be shared by distinct events (Stripe, "Webhooks", "Handle duplicate events" and "Event ordering").
Stripe also warns that in some cases two separate Event objects are generated for one change, and says to identify those by the id of the object in `data.object` together with `event.type`, so dedup by event id alone is not sufficient against Stripe.
Standard Webhooks says the `webhook-id` stays the same across retries and is often used as an idempotency key, and its verification guidance says to use it as one (Standard Webhooks specification, "Webhook metadata", "Verifying signatures").

Ordering is the second thing that breaks.
Stripe states that it does not guarantee delivery in the order events were generated and that integrations must not depend on it.
The lab's relay does not block the queue behind a failing event, so an event that fails and is retried after a later one has been delivered arrives out of order; each body therefore carries `sequence`, the outbox row id, so a receiver that cares can detect gaps and reorder.
Strict per-aggregate ordering needs a head-of-line rule per aggregate, with the cost that one dead endpoint stalls everything behind it; the fan-out drill treats that trade-off.

Signing follows the Standard Webhooks symmetric scheme: the signed content is `msg_id.timestamp.payload`, the algorithm is HMAC-SHA256, the header value is `v1,` followed by the base64 digest, and the three metadata headers are `webhook-id`, `webhook-timestamp`, and `webhook-signature` (Standard Webhooks specification, "Signature scheme", "Webhook headers").
The spec says the payload sent must be the same as the payload signed, warns that parse-then-reserialize breaks verification, and asks consumers to compare signatures in constant time and to check the timestamp against a tolerance to stop replays ("Signature scheme", "Verifying signatures").
`WebhookReceiver.receive` does the tolerance check first (300 seconds in the lab, a lab constant and not a value from the spec, which says only "some allowable tolerance"), then `hmac.compare_digest` over each space-separated signature, then dedupes.
The lab does not implement the HTTP layer of delivery, the `whsec_` secret serialization, or key rotation with multiple signatures; the receiver accepts a space-delimited list, which is the rotation hook.

Delivery policy from the spec: a delivery succeeds on `2xx` and a `3xx` is a failure, not a redirect to follow; `410 Gone` means disable the endpoint; `429`, `502`, and `504` mean throttle; a `retry-after` header should be taken into account ("Delivery success and failure"); the recommended request timeout is 15 to 30 seconds ("Request timeouts"); and retries should follow a schedule spanning multiple days with exponential backoff and jitter ("Deliverability and reliability").
Its example schedule is immediate, 5 seconds, 5 minutes, 30 minutes, 2 hours, 5 hours, 10 hours, 14 hours, 20 hours, 24 hours, which sums to 75 hours 35 minutes 5 seconds after the first attempt.
Stripe retries live-mode deliveries for up to three days with exponential backoff and sandbox deliveries three times over a few hours (Stripe, "Webhooks", "Automatic retries").
`RETRY_DELAYS` in the lab is a shortened tuple `(0, 5, 300, 1800, 7200)` seconds so the tests can walk it, and `test_failed_delivery_backs_off_and_is_retried_when_due` checks that an event is not retried before its `next_attempt_at`.

```python
    def drain(self, after_send: Callable[[str], None] | None = None, limit: int = 100) -> int:
        """Deliver due events in id order; a failure delays that event, not the ones after it."""
        delivered = 0
        with closing(self.ledger.connect()) as conn:
            now = self.clock()
            due = conn.execute(
                "SELECT * FROM outbox WHERE published = 0 AND next_attempt_at <= ? "
                "ORDER BY id LIMIT ?",
                (now, limit),
            ).fetchall()
            for ev in due:
                body = json.dumps(
                    {
                        "id": ev["event_id"],
                        "type": ev["event_type"],
                        "sequence": ev["id"],
                        "data": json.loads(ev["payload"]),
                    },
                    sort_keys=True,
                    separators=(",", ":"),
                ).encode()
                stamp = int(now)
                try:
                    self.receiver(
                        ev["event_id"],
                        stamp,
                        sign_webhook(self.secret, ev["event_id"], stamp, body),
                        body,
                    )
                except ProblemError:
                    delay: float = RETRY_DELAYS[min(int(ev["attempts"]) + 1, len(RETRY_DELAYS) - 1)]
                    conn.execute(
                        "UPDATE outbox SET attempts = attempts + 1, "
                        "next_attempt_at = ? WHERE id = ?",
                        (now + delay, ev["id"]),
                    )
                    continue
                if after_send is not None:
                    after_send(ev["event_id"])  # a crash here leaves published = 0: a duplicate
                conn.execute("UPDATE outbox SET published = 1 WHERE id = ?", (ev["id"],))
                delivered += 1
        return delivered
```

### Reconciliation, auditing, and what the audit cannot see

`Ledger.audit` proves internal consistency: postings sum to zero and cached balances equal their postings.
It cannot prove that the ledger matches the world.
A processor can settle a payout the ledger recorded as declined, or decline one the ledger recorded as paid, because the processor is a different administrative domain.
The control is a daily reconciliation that compares the processor's settlement report to the `settlement` account's postings by `psp_reference`, with every mismatch becoming a correcting transfer, never an edit.
That follows from immutability: the only way to repair a ledger is to append.

### Scaling and where it breaks

Design arithmetic, not a measurement: each transfer writes one key row, one transfer row, two postings, two account updates, and one outbox row, which is seven row writes in one transaction.
If a transaction holds the hot account's lock for 5 ms, that account tops out at about 200 transfers per second in pessimistic or guarded modes, however many workers exist; the 5 ms is an assumption to be replaced by a measurement on the real database.
The standard mitigations are to split a hot account into N sub-accounts and sum them on read, to batch postings per account per interval, or to move the hot path to an engine built for it; TigerBeetle's documentation names contention on hot accounts as the problem it is built for and says it provides strong consistency without row locks (TigerBeetle documentation, "OLTP", "High Contention on Hot Accounts").
Across shards a transfer is no longer one transaction; the options are a saga with compensating transfers, a pending-then-post pattern between shards, or a single-writer ledger service.
The decision is covered under "The principal's view".

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Interoperable JSON integer range | `-(2**53)+1` to `2**53-1` | RFC 8259 Section 6; RFC 7493 Section 2.2 |
| Largest TigerBeetle amount | `2^128 - 1` | amounts are unsigned 128-bit integers (TigerBeetle, "Data Modeling", "Fractional Amounts and Asset Scale"); "Two-Phase Transfers" names this value `AMOUNT_MAX` as the sentinel that posts the full pending amount (as of 2026-11) |
| Idempotency key length | up to 255 characters | Stripe, "Idempotent requests" (as of 2026-11); the lab enforces 255 |
| Stripe v1 key retention | keys may be removed once at least 24 hours old | Stripe, "Idempotent requests" (as of 2026-11) |
| Brandur's reaper threshold | about 72 hours | Brandur, "The reaper" |
| Stripe live webhook retry window | up to three days, exponential backoff | Stripe, "Webhooks", "Automatic retries" (as of 2026-11) |
| Standard Webhooks example schedule | 10 attempts over 75 h 35 min 5 s | Standard Webhooks specification, "Deliverability and reliability" |
| Standard Webhooks consumer timeout | 15 to 30 seconds | same specification, "Request timeouts" |
| Standard Webhooks symmetric secret | 24 to 64 bytes, `whsec_` prefix | same specification, "Signature scheme" table |
| PostgreSQL serialization failure | SQLSTATE `40001` `serialization_failure` | PostgreSQL 18, "PostgreSQL Error Codes" |
| PostgreSQL deadlock | SQLSTATE `40P01` `deadlock_detected` | same |
| PostgreSQL `NOWAIT` failure | SQLSTATE `55P03` `lock_not_available` | same |
| PostgreSQL unique violation | SQLSTATE `23505` `unique_violation` | same |
| anyio default worker threads | 40 (`CapacityLimiter(40)`) | (anyio 4.16.0 anyio/_backends/_asyncio.py, `AsyncIOBackend.current_default_thread_limiter`) |
| Lab test count and time | 57 passed in 2.63 s | measured once: `uv run --frozen pytest` below, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0), SQLite 3.53.1 |
| Lab workload | 50 clients x 3 copies = 150 requests, 6 accounts, 24 threads | measured, one run per mode, below |
| Lab version conflicts, optimistic mode | 16 in one run (pessimistic 0, atomic 0) | measured once; the value depends on thread scheduling, so read it as "nonzero", not as a constant |
| Lab elapsed time per mode | 0.109 s to 0.173 s | measured once; SQLite in WAL mode on a laptop, not a PostgreSQL number and not a benchmark |

The anyio limit matters for the HTTP tests: `anyio.to_thread.run_sync` runs the blocking SQLite calls on at most 40 worker threads by default, which bounds concurrent in-flight database calls in the ASGI test to 40.

## Portability

| Dimension | Result | Evidence |
|---|---|---|
| CPython 3.14.6 on macOS 27.3 arm64 | 57 tests pass | ran: `uv run --frozen pytest` below |
| CPython 3.12.16, 3.13.18, 3.15.2, 3.15.2t | not run | the matrix run was paused by the user's instruction of 2026-11-11; the code uses `sqlite3.connect(autocommit=...)`, which the Python documentation marks "Changed in version 3.12: Added the autocommit parameter", so 3.12 is the floor; the same documentation says "Changed in version 3.15: All parameters except database are now keyword-only", which the lab already satisfies because `Ledger.connect` passes `timeout` and `autocommit` by keyword |
| Free-threaded 3.15.2t | not run | no claim is made; the matrix run was paused by the user's instruction of 2026-11-11, and no result from 3.14.6 is carried over to it |
| CPython 3.14.10 | not run | the workspace virtualenv provides 3.14.6, so every result above is from 3.14.6 |
| SQLite 3.53.1 | ran | `sqlite3.sqlite_version` from the same interpreter |
| PostgreSQL 18 | not run | semantics cited from the PostgreSQL 18 documentation: `FOR UPDATE`, `NOWAIT`, `SKIP LOCKED`, Read Committed `UPDATE` re-evaluation, `40001`, `40P01` |
| MySQL, other engines | not covered | out of scope; the note makes no claim about them, and every locking and error-code statement names PostgreSQL 18 or SQLite |
| SQLAlchemy 2.0 vs 2.1 | not used | the lab uses the standard library `sqlite3` so that the SQL is visible |
| Starlette 1.10.0, httpx 0.28.1, anyio 4.16.0 | ran | pinned in `labs/pyproject.toml`; `JSONResponse` and `ASGITransport` exist in the installed packages (`starlette/responses.py`, `httpx/_transports/asgi.py`) |
| Uvicorn, Hypercorn, Granian | not run | the tests drive the ASGI app in process, with no server |
| HTTP/1.1, HTTP/2, HTTP/3 | semantics shared | the `Idempotency-Key` and `Retry-After` fields and the status codes are RFC 9110 semantics that every HTTP version carries; the lab does not exercise any wire framing |
| Container legs (Debian Trixie, Alpine musl) | not run | paused with the matrix; nothing in the lab depends on libc beyond SQLite |

## Worked example

The implementation is [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/ledger_payments.py) and the test is [test](../labs/tests/f25_interview_drills_and_design_reviews/test_system_design_drill_ledger_and_payment_processing_api_with_idempotency_and_webhooks.py).
The excerpts in this note are whole functions copied from the implementation file without change.
`Ledger.transfer` is the single-transaction path, and `Ledger._run_transfer` is where the three modes diverge.

```python
    def transfer(
        self, scope: str, key: str, req: TransferRequest, mode: LockMode = "pessimistic"
    ) -> Outcome:
        """Key row, postings, balances, and outbox event commit together or not at all."""
        request_hash = fingerprint("POST", "/v1/transfers", req.canonical())
        transfer_id = derive_id("trf", scope, key)
        conflicts = 0
        for _ in range(self.max_attempts):
            with closing(self.connect()) as conn:
                snapshot = None
                if mode == "optimistic":
                    snapshot = self._load(conn, (req.source, req.destination))
                    if self.read_hook is not None:
                        self.read_hook()
                try:
                    with write_transaction(conn):
                        done = self._existing(conn, scope, key, request_hash)
                        if done is not None:
                            return replace(self._cached(done), conflicts=conflicts)
                        conn.execute(
                            "INSERT INTO idempotency_keys (scope, key, request_hash, phase) "
                            "VALUES (?, ?, ?, 'STARTED')",
                            (scope, key, request_hash),
                        )
                        rows = snapshot or self._load(conn, (req.source, req.destination))
                        status, body = self._run_transfer(conn, transfer_id, req, rows, mode)
                        out = self._finalize(conn, scope, key, status, body)
                        return Outcome(out.status, out.body, conflicts=conflicts)
                except StaleVersionError:
                    conflicts += 1
        raise ProblemError(409, "contention", f"{conflicts} version conflicts; retry later")

    def _run_transfer(
        self,
        conn: sqlite3.Connection,
        transfer_id: str,
        req: TransferRequest,
        rows: dict[str, AccountRow],
        mode: LockMode,
    ) -> tuple[int, dict[str, Any]]:
        conn.execute(
            "SAVEPOINT decision"
        )  # a decline must undo any partial writes, not commit them
        try:
            if mode == "atomic":
                self._post_atomic(conn, transfer_id, req)
            else:
                self._check_versions(conn, rows)
                self._post(
                    conn,
                    transfer_id,
                    "transfer",
                    req.currency,
                    req.amount,
                    rows[req.source],
                    rows[req.destination],
                )
        except ProblemError as exc:
            if exc.status != 422:
                raise
            conn.execute("ROLLBACK TO decision")
            conn.execute("RELEASE decision")
            return 422, {"type": exc.code, "status": 422, "detail": exc.detail}
        conn.execute("RELEASE decision")
        body = {
            "id": transfer_id,
            "source": req.source,
            "destination": req.destination,
            "amount": req.amount,
            "currency": req.currency,
            "status": "posted",
        }
        self._emit(conn, f"evt_{transfer_id}", "transfer.posted", body)
        return 201, body
```

The test suite is organized around the invariants, not the functions:

| Invariant | Tests |
|---|---|
| Money is conserved: every transfer sums to zero, cached balances equal postings | `assert_conserved` after every scenario; `test_audit_detects_a_corrupted_balance` proves the audit can fail |
| 50 concurrent clients post each key once | `test_fifty_retrying_clients_conserve_money[...]` (three modes, 3 copies per client, 24 threads) and `test_http_fifty_clients_with_retries_conserve_money[...]` (three modes, 2 copies per client over ASGI) |
| No overdraft under contention | `test_concurrent_debits_never_overdraw[...]`: ten debits of 300 against 1000 produce exactly three `201` and seven `422` |
| Optimistic detection | `test_optimistic_mode_detects_a_stale_read_and_retries_once`: a barrier forces two stale readers, exactly one conflict |
| Replay and fingerprint | `test_replay_returns_stored_response_and_posts_nothing_new[...]`, `test_same_key_with_other_payload_is_rejected_and_changes_nothing`, `test_keys_are_scoped_per_tenant` |
| Atomicity | `test_failure_after_postings_rolls_back_everything`, `test_decline_after_the_credit_leg_was_written_leaves_no_partial_write[...]` |
| Multi-phase recovery | the four `payout` tests in the crash matrix above, plus `test_declined_payout_releases_the_hold` |
| Outbox and webhooks | `test_relay_delivers_signed_events_in_commit_order`, the duplicate and backoff tests, `test_receiver_rejects_tampered_body_and_stale_timestamp` |
| HTTP contract | problem details, header strictness, `503` on unknown outcome, `ETag` |

Command, run once from `labs/` on CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0, Apple silicon), SQLite 3.53.1:

```text
$ uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_system_design_drill_ledger_and_payment_processing_api_with_idempotency_and_webhooks.py -q
.........................................................                [100%]
57 passed in 2.63s
```

The workload behind the "Numbers and limits" rows was a one-off script, not kept in the lab, that replays the seeded workload of `test_fifty_retrying_clients_conserve_money` (`random.Random(25)`, 50 clients x 3 copies, 24 threads, six wallets funded with 1000) against each mode, times the `ThreadPoolExecutor` run with `time.perf_counter`, and prints the audit.
One run, same machine and interpreter, output copied as printed:

```text
pessimistic requests 150 201 144 422 6 replayed 100 conflicts 0 elapsed_s 0.109 audit {'sum': 0, 'unbalanced': [], 'drift': [], 'transfers': 54, 'events': 48}
optimistic requests 150 201 147 422 3 replayed 100 conflicts 16 elapsed_s 0.111 audit {'sum': 0, 'unbalanced': [], 'drift': [], 'transfers': 55, 'events': 49}
atomic requests 150 201 144 422 6 replayed 100 conflicts 0 elapsed_s 0.173 audit {'sum': 0, 'unbalanced': [], 'drift': [], 'transfers': 54, 'events': 48}
```

Read it as: 150 requests, 50 distinct keys, so exactly 100 replays in every mode; `sum` is zero, no transfer is unbalanced, no account drifted; `transfers` is the six funding transfers plus the posted transfers (`54 = 6 + 48` in `pessimistic` and `atomic`, `55 = 6 + 49` in `optimistic`), and `events` equals the posted transfers.
The `201` and `422` counts differ between modes, and can differ between runs of the same mode, because the order in which concurrent requests win differs, so which requests find insufficient funds differs; the invariants, not the counts, are what must hold.
No mutation tests were run for this note, by the user's instruction of 2026-11-11, so the claim that each test fails when its mechanism is removed rests on the design of the tests (a barrier to force the stale read, a corrupted balance for the audit, a debit order that makes the credit leg first) and not on a recorded mutation run.

## Pitfalls

> [!warning] Read-modify-write on a balance without a lock or a version
> Trigger: the handler does `SELECT balance`, checks it in application code, and writes `UPDATE ... SET balance = :new`, under Read Committed.
> Symptom: two concurrent debits both pass the check and one is lost, so the account is overdrawn or credits vanish, with no error anywhere.
> Fix: use a locking read, a version compare-and-set, or a guarded delta `UPDATE`; PostgreSQL's documentation describes re-evaluation only for the `WHERE` clause of the updating command on a row another transaction updated, so a value your code read in an earlier statement is never rechecked (PostgreSQL 18 documentation, Section 13.2.1).
> See the case study [[Case-Study-Double-Spend-Race-Condition-from-Non-Atomic-Idempotency-and-Read-Committed]].

> [!warning] Check-then-insert idempotency
> Trigger: the code does `SELECT` the key, and if absent runs the work and then `INSERT`s the key afterwards.
> Symptom: two retries both see no key, both run the work, one insert fails or both succeed, and the customer is charged twice.
> Fix: insert the key row first under a unique constraint on `(scope, key)` in the same transaction as the work, as `Ledger.transfer` does; the loser of the race must block or conflict, and then replay.

> [!warning] A transaction held open across the processor call
> Trigger: the payout handler opens a transaction, calls the processor, then writes the result.
> Symptom: row locks are held for the processor's latency, the pool drains under a slow processor, and a crash after the call but before the commit loses the record that the call happened.
> Fix: phase boundaries, as in `Ledger.payout`; commit the hold before the call, record the outcome after it (Brandur, "Atomic phases").
> See [[Request-Scoped-Transaction-Patterns-Commit-As-You-Go-vs-Unit-of-Work]].

> [!warning] Locks acquired in different orders
> Trigger: transfer A to B locks A then B, and B to A locks B then A, on a database with row locks.
> Symptom: PostgreSQL aborts one transaction with SQLSTATE `40P01`, and a client sees a sporadic `500` that disappears on retry.
> Fix: sort the account ids and lock in that order, and retry on `40P01` as a fallback (PostgreSQL 18 documentation, Section 13.3.4); the lab's `_load` and the two updates in `_post_atomic` are sorted for this reason, although SQLite cannot demonstrate the deadlock.
> See [[Preventing-and-Recovering-from-Database-Deadlocks-in-API-Transactions]].

> [!warning] Deciding a decline on a stale read and storing it
> Trigger: optimistic mode reads balances outside the transaction and stores a `422` computed from that read.
> Symptom: a customer with enough money is declined, and because the decline is stored under the key, every retry replays the wrong answer.
> Fix: revalidate versions inside the write transaction before any decision, as `_check_versions` does, or use the guarded delta update.

> [!warning] Webhook sent before the commit, or without an outbox
> Trigger: the handler posts the webhook after `COMMIT` in the same request, or inside the transaction.
> Symptom: a crash between commit and send loses the event forever, or the event announces a transfer that rolled back.
> Fix: write the event to the outbox in the transaction and send it from a relay (microservices.io, "Transactional outbox").

> [!warning] Relying on webhook order or on `created`
> Trigger: a consumer processes `payout.failed` and `payout.succeeded` as they arrive and uses the timestamp to decide which is newer.
> Symptom: a retried event arrives after a later one and overwrites newer state; Stripe documents that order is not guaranteed and that `created` is in seconds, so distinct events can share it.
> Fix: dedupe by event id, carry a sequence, and fetch the current object instead of trusting the payload order (Stripe, "Webhooks", "Event ordering").

> [!warning] Floats and large integers in money fields
> Trigger: `amount` is parsed as a JSON number in a language that uses binary64.
> Symptom: values above `2**53` silently lose their low bits, and `0.1 + 0.2` appears in a ledger.
> Fix: integers in minor units, bounded by `2**53 - 1`, or decimal strings for larger values (RFC 8259 Section 6).

> [!warning] SQLite read transaction upgraded to a write
> Trigger: a connection runs `BEGIN`, a `SELECT`, then an `UPDATE` in WAL mode while another connection commits in between.
> Symptom: `SQLITE_BUSY_SNAPSHOT` (extended code 517) because the read snapshot is obsolete, not merely locked (SQLite, "Result and Error Codes", 517); measured once with a two-connection probe on CPython 3.14.6 and SQLite 3.53.1, Python raises `sqlite3.OperationalError('database is locked')` with `sqlite_errorname` `SQLITE_BUSY_SNAPSHOT` immediately, although the connection had `timeout=2`, so a longer busy timeout does not help.
> Fix: `BEGIN IMMEDIATE` for any transaction that will write, as `write_transaction` does.

## Security and robustness

The lab has no authentication or authorization, and the note says so because the largest real risk is missing from it.
A `POST /v1/transfers` whose `source` the caller does not own is broken object level authorization, OWASP API1:2023, which the OWASP page describes as an attacker manipulating the ID of an object sent in the path, query, headers, or payload; the control is to authorize the `source` against the authenticated tenant on every request and to scope every query by tenant.
See [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]].

Threats and the control for each:

- Cross-tenant replay: a key is only unique within a scope, and the scope must come from the authenticated principal, never from a header the client chooses.
  The lab reads `X-Tenant` for convenience, which is a test shortcut, not a design.
- Key as an oracle: replaying returns the stored body, so a stolen key from the same tenant replays that tenant's response; keys must not be derived from secrets, and Stripe advises against using sensitive data such as email addresses as keys.
- Unbounded key storage: a client that creates a new key for every request grows the table without limit, which is API4:2023 Unrestricted Resource Consumption; bound the key length, expire keys, and rate limit per tenant ([[System-Design-Drill-Multi-Tenant-Global-Rate-Limiter-and-Quota-Gateway]]).
- Abuse of the business flow: payouts and transfers are the sensitive business flow in API6:2023, where the damage comes from automating legitimate calls, not from a code bug; add velocity limits, per-beneficiary limits, and step-up approval above thresholds.
- Webhook endpoint SSRF: the relay makes outbound requests to customer-supplied URLs, which is API7:2023 Server Side Request Forgery, whose page names webhooks as a feature that encourages it and recommends isolating the fetching mechanism, allow lists, and disabling HTTP redirections; Standard Webhooks recommends sending through an egress proxy that filters internal IP addresses (it names Stripe's smokescreen) and placing webhook workers in a subnet that cannot reach internal services.
  See [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]].
- Webhook forgery and replay: sign the exact bytes, include the id and timestamp in the signed content, compare in constant time, and reject stale timestamps; Standard Webhooks says the message id and timestamp should not be user controlled, or at the very least must not include a `.`.
- Integer abuse: negative, zero, float, boolean, and above-`2**53` amounts are rejected before any database work, and the `CHECK (amount > 0)` and `CHECK (amount != 0)` constraints repeat the rule in the schema.
- Fingerprint confusion: the fingerprint is computed over validated, canonicalized fields, not raw bytes, so reordering JSON keys or adding whitespace does not defeat idempotency, while changing any field does (draft-08 Section 2.4 allows a checksum of selected elements).
- Secrets: the lab's signing secret is an obviously fake test value; real secrets live in a secret store and are rotated by signing with two keys during the overlap (Standard Webhooks, "Webhook headers").

## The principal's view

The decision a staff-plus engineer makes is where the ledger invariants live and who owns them.
The default is one relational ledger per bounded context, with the invariants in the database (constraints, a single write path, an audit job), because that gives atomicity for free and keeps the failure modes enumerable.
The alternative is a purpose-built ledger engine, which TigerBeetle documents as designed for debit-credit workloads and which moves the invariants (balance bounds, two-phase transfers, immutability) into the engine, at the price of a second system, a control-plane database for everything that is not a balance, and an integration for reconciliation.
Choose the engine when a single account's contention, not total volume, is the limit, or when regulators want invariants that cannot be bypassed by a SQL client; choose the relational ledger when transfers need to join against business tables and volume fits one primary.

Choose the concurrency mode by the shape of the contention, not by taste.
Guarded delta updates for balance checks on hot accounts, pessimistic locks when a decision needs several rows to be stable together, optimistic versions when conflicts are rare and a retry is cheap, and Serializable with a retry loop when the rules are too complex to enumerate.
Whatever the choice, the API contract is the same, so a mode can be changed without a client noticing; that is the reason the lab keeps `mode` behind one argument.

The organizational trade-off is that a ledger team becomes a bottleneck unless the write path is a narrow, versioned API with a published idempotency policy, and every product team that bypasses it with direct SQL silently weakens the audit.
The processor integration should be owned by a different boundary from the ledger, with the downstream key derivation and the recovery points as the contract between them.
For anything that cannot be a single transaction, such as a payout across providers, accept eventual consistency, name the intermediate accounts (`holding`), and spend the engineering effort on the completer, the reaper, and the reconciliation, because that is where money is actually lost.
Do not build this when a hosted payments product already provides the ledger and idempotency; build it when the ledger is the product or the compliance boundary.

## Interview questions

> [!question] L5: What does an `Idempotency-Key` give a client that retries a `POST`, and what must the server store to provide it?
>
> > [!success]- Answer
> > It lets the client resend the same logical request after a timeout or connection loss without causing the operation to happen twice.
> > The server stores the key under a tenant scope, a fingerprint of the request, and the status and body of the first response.
> > A retry with the same key and fingerprint gets the stored response; the same key with a different body gets `422`.
> > A retry that arrives while the first is still running gets `409` if the key row is visible before the work completes (draft-08 Section 2.7); the lab never shows such a row for transfers, and its payout flow lets the duplicate continue instead of returning `409`.
> >
> > Follow-up: why must the key be scoped per tenant?

> [!question] L5: Why does a double-entry ledger store postings that sum to zero instead of just updating two balances?
>
> > [!success]- Answer
> > The postings are the immutable source of truth and the balance is a cache that can be recomputed and compared.
> > If every transfer sums to zero, total supply is constant, so a bug or a partial write shows up as a nonzero sum or a drifting balance.
> > Corrections are new transfers, so history is never edited.
> >
> > Follow-up: which account is allowed to go negative, and why?

> [!question] L5: Predict the output when a client sends `POST /v1/transfers` with the header `Idempotency-Key: abc-123` and a valid body: what status does the lab return, and why?
>
> > [!success]- Answer
> > `400` with a problem whose `type` ends in `idempotency-key-malformed`.
> > draft-08 Section 2.1 makes the field a Structured Field String, and RFC 9651 Section 3.3.3 serializes a String in double quotes, so the compliant value is `"abc-123"`.
> > The lab is strict on purpose; a public API that must accept existing SDKs would also accept the bare token and document it.
> >
> > Follow-up: what does the lab return for `Idempotency-Key: "abc-123"` sent twice with the same body?

> [!question] L6: Two requests debit the same account at the same moment, so compare pessimistic locking, an optimistic version check, and a guarded `UPDATE`.
>
> > [!success]- Answer
> > Pessimistic: lock the rows first (`SELECT ... FOR UPDATE` in a fixed order), then read and write; no retries, but the hot row serializes everything and a held transaction holds the lock.
> > Optimistic: read, then write with `WHERE version = ?`; a zero `rowcount` means retry, which is cheap when conflicts are rare and wasteful on a hot account.
> > Guarded update: `UPDATE ... SET balance = balance - x WHERE balance >= x`; the row lock the statement takes makes the check and the write one atomic step, with no retry, at the cost of putting the rule in SQL.
> > In all three, the idempotency key row is inserted in the same transaction.
> >
> > Follow-up: which of the three would you choose for a payroll run that debits one corporate account 100,000 times, and what would you change in the data model?

> [!question] L6: A worker crashes after the processor accepted the payout but before the ledger recorded it, so how does the design recover without paying twice?
>
> > [!success]- Answer
> > The key row is at phase `HELD` and the funds are parked in `holding`, so the ledger is consistent and nothing is lost.
> > The client retries with the same `Idempotency-Key`, and the worker derives the same downstream key, so the processor returns the first result instead of paying again.
> > The worker records `PSP_DONE` with a compare-and-set on the phase and runs the settlement transaction.
> > This only works because the processor is idempotent on the downstream key; if it were not, you would need a lease and a fencing token, and a way to query the processor by your own reference.
> >
> > Follow-up: what does the client see in the unknown-outcome window, and what status does the lab use?

> [!question] L6: Why is the webhook event written to an outbox table instead of being sent at the end of the request handler?
>
> > [!success]- Answer
> > Sending after the commit can be lost by a crash, and sending before it can announce a transfer that rolls back; the database and the receiver have no shared transaction.
> > Writing the event row in the same transaction ties its existence to the postings, and a relay sends it afterwards.
> > The relay is at-least-once because it sends and then marks the row, so receivers dedupe by event id.
> >
> > Follow-up: what ordering guarantee does the relay give, and what would you add if a consumer needs per-account order?

> [!question] L6: Debug this API: customers report some payouts paid twice after a network blip, and the handler runs `BEGIN`, `SELECT balance`, `if balance >= amount`, `psp.payout(amount)`, `UPDATE accounts SET balance = :new`, `INSERT idempotency_keys`, `COMMIT`; what is wrong, and what is the fix?
>
> > [!success]- Answer
> > Four defects.
> > The idempotency row is inserted last, so two retries both pass the check and both call the processor.
> > The processor call has no idempotency key derived from the client's, so the processor cannot recognize the retry.
> > The balance is read and later written back, so concurrent requests lose updates.
> > The processor call sits inside the transaction, so the lock is held for its latency and a crash after the call loses the record of it.
> > Fix: insert the key row first under a unique constraint; commit a hold transfer; call the processor with a derived key outside any transaction; record the outcome by compare-and-set on the phase; settle and store the response in a final transaction.
> >
> > Follow-up: which of these four would still be a bug if the processor were perfectly idempotent?

> [!question] L7+: Design the same system for 20,000 transfers per second with one account receiving 30 percent of them, so what changes?
>
> > [!success]- Answer
> > One row cannot absorb 6,000 serialized updates per second under any locking mode, because each update holds the row for the length of a transaction.
> > Options: split the hot account into N sub-accounts, route each transfer to one by a hash of the idempotency key, and read the balance as the sum; batch postings and apply one balance update per batch; or move the hot path to an engine designed for debit-credit workloads and keep the relational database for everything else.
> > Idempotency must still be a single decision per key, so the key table shards by key, and a transfer between shards becomes a saga with a holding account and a reaper, not a distributed transaction.
> > State the assumptions as arithmetic and verify with a load test on the real database before committing to a design.
> >
> > Follow-up: what invariant check can you still run continuously after sharding the hot account?

> [!question] L7+: Your reconciliation job finds a payout the ledger marks `FINALIZED` as declined but the processor settled it, so how do you repair it and stop it recurring?
>
> > [!success]- Answer
> > Never edit postings: append a correcting transfer from `world` or an adjustment account to `settlement` with a reference to the original transfer, and emit an event so downstream systems learn it.
> > Root cause candidates are a processor that returned a definitive decline before a later settlement, a timeout treated as a decline, or a retry with a different downstream key; the design rule is that a timeout is unknown, not a decline, and unknown outcomes stay at `HELD` for a completer to resolve by querying the processor.
> > Prevent recurrence with a per-payout state machine that has no path from unknown to declined without a processor confirmation, and with daily reconciliation by `psp_reference`.
> >
> > Follow-up: what does the customer-facing API show while the payout is `HELD`?

> [!question] L7+: Where would you expect this design to break first, and what evidence would you gather before changing it?
>
> > [!success]- Answer
> > The first limit is the hottest single account, then the outbox relay if it polls one table, then the key table size.
> > Gather the lock wait time per account, the optimistic retry count per request, the age of the oldest unpublished outbox row, and the number of key rows in a non-final phase older than the reaper threshold.
> > Every one of those is a number the lab can produce in miniature (`conflicts`, `attempts`, `phase`), and none of them is visible from request latency alone.
> >
> > Follow-up: which of these is the leading indicator and which is the lagging one?

## Related

Prerequisites: [[API-Design-Review-Drill-Critiquing-and-Fixing-a-Flawed-REST-OpenAPI-Spec]]

Next: [[System-Design-Drill-Multi-Tenant-Global-Rate-Limiter-and-Quota-Gateway]]

See also: [[API-Fundamentals]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]], [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]], [[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]], [[Transactional-Outbox-Pattern-Solving-Dual-Writes-Between-DB-and-Events]], [[Optimistic-vs-Pessimistic-Locking-Version-ID-Col-and-FOR-UPDATE-SKIP-LOCKED]], [[Webhook-Sender-Architecture-Standard-Webhooks-Signatures-and-Fan-Out]], [[Webhook-Consumer-Engineering-Signature-Verification-Replay-Windows-and-Idempotency]], [[Idempotent-Event-Consumers-Inbox-Pattern-and-Poison-Message-DLQs]], [[System-Design-Drill-High-Fan-Out-Webhook-and-Event-Delivery-Platform]], [[Problem-Details-for-HTTP-APIs-RFC-9457]], [[HTTP-Method-Semantics-Safety-and-Idempotency-Invariants]]

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_system_design_drill_ledger_and_payment_processing_api_with_idempotency_and_webhooks.py`

## Further reading

- RFC 9110 HTTP Semantics, Sections 9.2.2, 9.3.3, 13.1.1, 15.3.3, 15.5.10, 15.5.13, 15.5.21: idempotent methods, `POST`, `If-Match`, `202`, `409`, `412`, `422`.
- RFC 9457 Problem Details for HTTP APIs, Section 3: the error body format the lab returns.
- RFC 9651 Structured Field Values for HTTP, Section 3.3.3: why the key is a quoted String.
- RFC 8259 Section 6 and RFC 7493 Section 2.2: the interoperable integer range that bounds money fields.
- draft-ietf-httpapi-idempotency-key-header-08: the header, fingerprint, and error contract this lab follows; an Internet-Draft, check for a newer revision.
- Stripe API reference, "Idempotent requests", and "Webhooks": the production rules for key length, retention, replay, retries, and ordering.
- Brandur Leach, "Designing robust and predictable APIs with idempotency": atomic phases, recovery points, the completer and the reaper.
- Standard Webhooks specification: signature scheme, headers, retry and failure handling.
- microservices.io, "Transactional outbox": the pattern definition and its forces.
- TigerBeetle documentation, "Data Modeling", "Two-Phase Transfers", and "OLTP": a primary description of ledgers, immutable transfers, pending, post, and void, and the hot-account contention problem.
- PostgreSQL 18 documentation, "Explicit Locking", "Transaction Isolation", `SELECT`, `INSERT`, and "PostgreSQL Error Codes": row locks, deadlock avoidance, serialization failures, and `ON CONFLICT`.
- SQLite documentation, "Transaction" and "Result and Error Codes": `BEGIN IMMEDIATE` and `SQLITE_BUSY_SNAPSHOT`.
- Martin Kleppmann, "How to do distributed locking": why a lease needs a fencing token.
- OWASP API Security Top 10 2023, API1, API4, API6, API7: the threat model for the ledger endpoints and the webhook relay.
