---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc8452.html"
  - "https://google.aip.dev/151"
  - "https://google.aip.dev/154"
  - "https://google.aip.dev/158"
  - "https://google.aip.dev/160"
  - "https://google.aip.dev/193"
  - "https://raw.githubusercontent.com/googleapis/googleapis/master/google/rpc/code.proto"
  - "https://api-security.owasp.org/editions/2023/en/0x11-t10"
  - "https://nvd.nist.gov/vuln/detail/CVE-2021-35042"
---

# Project 2: Build a Reference Resource-Oriented API in FastAPI (0.162.0) and SQLAlchemy (2.1.8) with AIP-158 Encrypted Cursors, AIP-160 Filter ASTs, AIP-154 ETags, AIP-151 LROs, and RFC 9457 Errors

> [!summary] Claim
> A resource API is five small contracts that must agree with each other: an opaque cursor bound to the query that minted it, a filter compiled from a typed AST into bound parameters, an ETag whose comparison happens inside the `UPDATE` itself, an operation resource that outlives the worker, and one error shape for every failure path including the ones the framework raises for you.

Part of [Capstone Projects](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the repository returns plain snapshots, the ORM `version` column is the optimistic lock (`UPDATE ... WHERE id = ? AND version = ?`), the cursor is an AES-256-GCM-SIV token that authenticates the query context as associated data, and every error is `application/problem+json` carrying AIP-193 `ErrorInfo` members.
- Contract rule: an unsafe write is conditional (`If-Match`, 428 when absent, 412 when stale, strong comparison only), a `List` answers `next_page_token` and nothing else about position, and a long job returns `202 Accepted` plus an `Operation` that a different process can finish.
- The trap: the three specifications disagree at the seams (AIP-154 says a stale etag is `ABORTED` and 409, RFC 9110 says `If-Match` failure is 412, and `google.rpc.Code` `FAILED_PRECONDITION` maps to 400), so you must choose per channel and write the choice down.
- Portability: the lab ran 51 tests on CPython 3.14.6 and SQLAlchemy 2.1.8 on macOS arm64 only; every other CPython, SQLAlchemy 2.0.57, server, and HTTP-version cell is not run in this draft.
- When not to use it: if clients are internal and typed end to end, gRPC with the same AIPs gives the cursor, etag, and operation contracts without the HTTP precondition mapping; if a collection is under about a hundred rows and never grows, a cursor is ceremony.

## Mental model

```mermaid
flowchart LR
    C["Client"] -->|"GET /books?filter&page_token"| R["FastAPI route"]
    R -->|"parse filter -> AST -> canonical text"| F["AIP-160 compiler<br/>allowlist + bound params"]
    R -->|"open token with QueryContext as AAD"| K["AEAD cursor codec<br/>AES-256-GCM-SIV"]
    F --> Q["one SELECT<br/>JOIN author, keyset seek, LIMIT n+1"]
    K --> Q
    Q -->|"snapshots, never ORM rows"| R
    C -->|"PATCH + If-Match"| U["UPDATE ... WHERE id AND version"]
    U -->|"0 rows -> StaleDataError"| E["412 problem+json"]
    C -->|"POST :export"| O["INSERT operations row<br/>202 + Location"]
    W["Worker process"] -->|"chunk by id, commit checkpoint"| O
    R -.->|"any exception"| E
```

A read enters through the filter compiler and the cursor codec, which both turn untrusted strings into typed values before SQL exists, and meet in one `SELECT` whose page size is `limit + 1` so the server can say "there is more" without counting.
A write enters through a precondition check and is then enforced a second time by the `UPDATE` itself, so a request that loses the race between "read the tag" and "write the row" fails the same way as one that was stale from the start.
A long job only inserts a row and returns; a worker in any process advances it a chunk at a time and commits its checkpoint with each chunk.
Every failure, including the ones raised by routing, validation, and the framework's own 500 path, converges on one renderer so a client writes one error parser.

## How it works

### Resource shape and the seams between the specifications

The lab models `publishers/{publisher}/books/{book_id}` with an `Author` many-to-one, user-specified ids on `POST` (the `book_id` query parameter), `PATCH` for partial update, `DELETE`, a keyset `List`, and a `:export` custom method that returns an operation.
The four contracts come from different standards bodies and do not line up perfectly, so the first design act is to record each seam.

| Seam | Source A says | Source B says | The lab's choice |
|---|---|---|---|
| Stale etag status | AIP-154: send `ABORTED`, which maps to 409 | RFC 9110 Sections 13.1.1 and 13.2.2: `If-Match` false means the method MUST NOT be performed, and the evaluation order answers 412 (Precondition Failed) | `If-Match` header -> 412; `etag` body field -> 409 `ABORTED` |
| `FAILED_PRECONDITION` code | `google.rpc.Code`: HTTP mapping 400 | 412 and 428 are the HTTP statuses | `rpc_code` extension says `FAILED_PRECONDITION`, HTTP status stays 412 or 428 |
| Missing etag | AIP-154: service should permit, strong consistency may reject with `INVALID_ARGUMENT` | RFC 6585 Section 3: 428 requires a conditional request | `require_if_match=True` answers 428 |
| Error body | AIP-193: `google.rpc.Status` JSON | RFC 9457: `application/problem+json` | RFC 9457 document with `rpc_code`, `reason`, `domain`, `metadata` extensions |
| Validation status | FastAPI default: 422 `{"detail": [...]}` | AIP-193 and AIP-160: `INVALID_ARGUMENT`, HTTP 400 | override the handler: 400 `invalid-argument` with an `errors` array |

AIP-154 changed its own answer here: its changelog records "Changed the etag error from FAILED_PRECONDITION (which becomes HTTP 400) to ABORTED (409)" on 2021-03-05 (AIP-154 Changelog, as of 2026-11).
The `google.rpc.Code` table gives `FAILED_PRECONDITION` the HTTP mapping `400 Bad Request` and `ABORTED` the mapping `409 Conflict` (googleapis google/rpc/code.proto, `FAILED_PRECONDITION` and `ABORTED`).

### ETags and optimistic concurrency (AIP-154, RFC 9110)

An entity tag is `[ "W/" ] DQUOTE *etagc DQUOTE` (RFC 9110 Section 8.8.3), where `etagc` is `%x21 / %x23-7E / obs-text`; the double quote is excluded, and the RFC advises servers to avoid backslashes.
A strong validator "is unique across all versions of all representations associated with a particular resource over time" (RFC 9110 Section 8.8.1).
That sentence is why a bare version counter is wrong: delete `dune`, re-create it, and the new row is at version 1 again, so a client holding the old tag would pass its `If-Match` against a different resource generation (the ABA case).
The lab stores a per-row `uid` that changes on every create and derives the tag as the first 32 hex characters (128 bits) of `SHA-256("{uid}:{version}")`.
Hashing also means a client cannot predict the next tag from the current one.

`If-Match` is evaluated with the strong comparison function: two tags match only if neither is weak and the opaque-tags are identical character by character (RFC 9110 Sections 13.1.1 and 8.8.3.2).
So `If-Match: W/"abc"` never succeeds, even against `"abc"`.
`If-None-Match`, used by conditional `GET`, uses the weak function (RFC 9110 Section 13.1.2), so `W/"abc"` does match `"abc"` and the server answers 304.
A 304 "MUST generate" the `ETag` and `Cache-Control` that the 200 would have carried (RFC 9110 Section 15.4.5).
The first version of this lab sent a 304 with `ETag` only; the check against the RFC text found the `Cache-Control` omission and the test now pins it.

Order of evaluation matters, and the RFC fixes it: preconditions are evaluated "after it has successfully performed its normal request checks and just before it would process the request content", and a server "MUST ignore all received preconditions if its response to the same request without those conditions, prior to processing the request content, would have been a status code other than a 2xx (Successful) or 412 (Precondition Failed)" (RFC 9110 Section 13.2.1).
So a `PATCH` to a missing book is 404 even with a stale `If-Match`, and it is also 404, not 428, when the header is absent.
The handler's order is: body validation (400) -> resource lookup (404) -> required-precondition check (428) -> malformed header (400) -> strong comparison (412) -> body `etag` field (409).
Body validation runs before the handler because FastAPI validates parameters before calling the endpoint; this is a deliberate reading of "normal request checks", and the sibling note [[Optimistic-Concurrency-Control-If-Match-and-412-Precondition-Failed]] shows the alternative of evaluating preconditions in a dependency.

The comparison alone is a check-then-act race: two requests can both read version 1, both pass, and both write.
The write closes the window.
SQLAlchemy's `version_id_col` mapper option makes the ORM emit `UPDATE books SET ..., version=? WHERE books.id = ? AND books.version = ?` and compare the matched row count; a mismatch raises `StaleDataError` with the message "UPDATE statement on table 'books' expected to update 1 row(s); 0 were matched." (sqlalchemy 2.1.8 sqlalchemy/orm/persistence.py, `_emit_update_statements`).
The repository turns that exception into 412 for a conditional write and 409 `ABORTED` for an unconditional one, because the unconditional caller cannot tell "stale" from "lost" and must re-read either way.

```python
# simplified excerpt: resource_api.py, Book mapping and the conditional write
class Book(Base):
    __tablename__ = "books"
    uid: Mapped[str] = mapped_column(String(32))  # new on every create, so a re-create re-tags
    version: Mapped[int] = mapped_column()
    author: Mapped[Author] = relationship(lazy="raise")
    __mapper_args__ = {"version_id_col": version}

def etag_of(uid: str, version: int) -> str:
    digest = hashlib.sha256(f"{uid}:{version}".encode("ascii")).hexdigest()[:32]
    return f'"{digest}"'

# inside Repository.update, one transaction:
current = etag_of(book.uid, book.version)
if if_match is not None and not strong_match(if_match, current):
    raise PreconditionFailedError
...
try:
    await session.flush()          # UPDATE ... WHERE id = ? AND version = ?
except StaleDataError:
    raise PreconditionFailedError if if_match is not None else EtagAbortedError
```

The 428 case is defined by RFC 6585 Section 3: "The 428 status code indicates that the origin server requires the request to be conditional", responses "SHOULD explain how to resubmit the request successfully", and "MUST NOT be stored by a cache".
Every problem response therefore carries `Cache-Control: no-store`.

### AIP-158 cursors, encrypted

AIP-158 requires `page_size` (not required; unset or 0 means a default the API should document; above the maximum should be coerced down; negative must be `INVALID_ARGUMENT`), `page_token`, and `next_page_token`, where an empty `next_page_token` "is the only way to communicate end-of-collection" (AIP-158 Guidance).
Its sample `ListBooksRequest` comment says "all other parameters provided to `ListBooks` must match the call that provided the page token", and the normative bullet says a service that sees different arguments "should send an `INVALID_ARGUMENT` error" (AIP-158 Guidance).
Tokens "must be opaque (but URL-safe) strings" and "must not provide any form of authorization to the underlying resources" (AIP-158 Opacity).
AIP-158 explicitly warns that base64 encoding a transparent token "is not a sufficient obfuscation mechanism".

The lab goes further than the AIP and encrypts, composing the codec from [[Opaque-Cursor-Encoding-HMAC-Integrity-and-Filter-Binding]].
Wire layout, before unpadded base64url (RFC 4648 Section 5), 54 bytes and 72 characters:

```text
version=2:u8 | key_id:u8 | nonce[12] | ciphertext[24] | tag[16]
plaintext (24 B) = issued_at:u64 | create_time_us:i64 | row_id:i64
associated data  = u16(len(purpose)) | purpose | SHA-256(principal, parent, filter, order_by) | version | key_id
```

The associated data is authenticated but never transmitted, so replaying a token against a different parent, filter, ordering, or principal fails exactly like a forged one.
`page_size` is deliberately not in the context, because AIP-158 says "if the user changes the page_size in a request for subsequent pages, the service must honor the new page size".
The filter in the context is the canonical rendering of the parsed AST, not the raw string, so `status="draft"` and `status   =   "draft"` share a token.

AES-GCM-SIV (RFC 8452) is chosen over AES-GCM because it is nonce-misuse resistant: "encrypting two messages with the same nonce only discloses whether the messages were equal or not" (RFC 8452 Section 1), whereas AES-GCM suffers "catastrophic failures of confidentiality and/or integrity" on nonce reuse (RFC 8452 Section 1).
The nonce is 96 bits and the RFC says it is "RECOMMENDED" that nonces be randomly generated (RFC 8452 Sections 1 and 9).
Implementation: `cryptography` 50.0.2 `cryptography/hazmat/primitives/ciphers/aead.py`, `AESGCMSIV`, which is `rust_openssl.aead.AESGCMSIV`.
A decrypt failure raises `InvalidTag`, which the codec maps to one `InvalidPageToken`, and the route maps every `InvalidPageToken` (malformed, forged, expired, wrong query) to a single `invalid-page-token` problem so the endpoint is not an oracle for which check failed.
Keys are looked up by the one-byte `key_id`, so rotation means minting with the new id while every older id still verifies until its tokens' three-day lifetime (AIP-158's rule of thumb) has passed.

The position is a keyset, never an offset.
The sort key is `(create_time, id)`, where `id` is the internal autoincrement primary key and exists only to break ties, so rows with equal timestamps are neither repeated nor skipped.
For descending order the seek predicate is `create_time < :t OR (create_time = :t AND id < :id)`, written with explicit `or_` and `and_` rather than a row-value `tuple_` comparison so each bind parameter takes the column's `DateTime` type and no untyped `datetime` reaches the sqlite3 adapter.
The query asks for `limit + 1` rows; the extra row proves a next page exists and is dropped before the response, so no `COUNT(*)` runs and no `total_size` is promised (AIP-158 makes `total_size` optional and says it may be an estimate).
The index `(publisher, create_time, id)` covers the filter on the parent and both sort directions.

### AIP-160 filters, compiled

AIP-160 filters are "a string field with a structured syntax" and the grammar has a rule that surprises programmers: "the OR operator has higher precedence than AND ... `a AND b OR c` evaluates: `a AND (b OR c)`" (AIP-160 Logical Operators).
Comparison operators `=`, `!=`, `<`, `>`, `<=`, `>=` are for string, numeric, timestamp, and duration fields, "but should not provide them for booleans or enums" (AIP-160 Comparison Operators), `:` is the has operator, and `*` inside a string on `=` is a wildcard.
On validation failure the API "should error with `INVALID_ARGUMENT`", where the conditions are musts: fields must exist, values must match the field type, enum values must be members, and standardized types must conform (AIP-160 Validation).

The pipeline in the lab, composed from [[Structured-Filter-Expressions-and-AST-Compilation-AIP-160]]:

1. Tokenize and parse with a recursive-descent parser under budgets (1024 characters, depth 24, 32 restrictions) so a hostile filter cannot exhaust the stack or build a query of death (AIP-160 Limitations permits such limits if documented).
2. Walk the AST against a schema allowlist: each filter path maps to an application-owned SQLAlchemy column and a type (`title`, `status` enum, `page_count`, `create_time`, `author.display_name`).
   A path not in the map is rejected before any SQL exists, which is also the defense against filtering on a column the caller must not see.
3. Coerce every right-hand side to the field type (int64 range, RFC 3339 timestamps normalized to naive UTC, enum membership) and emit a `ColumnElement` whose values are bound parameters.
   A wildcard value becomes `LIKE` with `autoescape=True`, so a `%` or `_` in user data matches itself.
4. Render the canonical text of the AST for the cursor context.

`author.display_name` works because the list statement always joins `Author`; the traversal is an allowlist entry, not generic dotted-path resolution, which is what keeps it from becoming a way to walk the ORM graph.
One observed edge: the lexer treats `:` as a delimiter, so an unquoted timestamp such as `2026-01-01T00:00:03Z` is a syntax error and must be written as a quoted string (`create_time >= "2026-01-01T00:00:03Z"`), which the test pins.

### AIP-151 long-running operations

AIP-151 says an `Operation` replaces the response for a method that "might take a significant amount of time" (rule of thumb 10 seconds), operations may expire (rule of thumb 30 days), a resource that refuses parallel operations "must return ABORTED", "errors that prevent a long-running operation from starting must return an error response", and failures during execution go in `Operation.error` as a `google.rpc.Status` (AIP-151 Guidance, Parallel operations, Expiration, Errors).
HTTP-wise, `202 Accepted` is "intentionally noncommittal" and its representation "ought to describe the request's current status and point to (or embed) a status monitor" (RFC 9110 Section 15.3.3), so the lab returns the `Operation` body with a `Location` header, and `Retry-After` in delay-seconds form while `done` is false (RFC 9110 Section 10.2.3).

The design choice that matters is durability.
The `operations` row holds `last_id`, `processed`, and `page_sum`, and `ExportWorker.step` reads a chunk of matching books with `id > last_id`, adds them up, and commits the new checkpoint in the same transaction as the progress counters.
A worker that dies between chunks loses nothing: a new `ExportWorker` over the same database resumes at `last_id`, and the test asserts the final count is 5 with no row counted twice.
`FastAPI`'s `BackgroundTasks` would run the work inside the web process and lose it on restart; [[BackgroundTasks-vs-Durable-Task-Queues-Celery-and-Dramatiq]] covers that trade-off, and [[Long-Running-Operations-202-Accepted-and-Operation-Resources-AIP-151]] covers cancellation and waiters, which this note leaves to it.
A failing chunk marks the operation `done` with `error.code = 13` (`INTERNAL`) and a fixed message; the exception text, which can carry SQL or paths, goes to the log only.

### RFC 9457 errors, including the ones the framework raises

Problem details are a JSON object with `type` (a URI reference, default `about:blank`), `title`, `status`, `detail`, `instance`, and extension members (RFC 9457 Section 3.1).
Consumers "MUST use the type URI ... as the problem type's primary identifier" (RFC 9457 Section 3.1.1), `title` "SHOULD NOT change from occurrence to occurrence", `detail` "ought to focus on helping the client correct the problem", and `status` "is only advisory" while generators "MUST use the same status code in the actual HTTP response" (RFC 9457 Sections 3.1.2 to 3.1.4).
A new problem type MUST document a URI, a title, and a status; extension names "SHOULD start with a letter", use `ALPHA / DIGIT / "_"`, and be "three characters or longer" (RFC 9457 Section 4).
The lab turns the SHOULD into a constructor check via `ProblemType` from [[Problem-Details-for-HTTP-APIs-RFC-9457]].

AIP-193 says "All error responses must include an `ErrorInfo` within `details`" of the `google.rpc.Status`, with `reason` (which "must be at most 63 characters and match a regular expression of `[A-Z][A-Z0-9_]+[A-Z0-9]`"), `domain`, and `metadata` (AIP-193 Status.details and ErrorInfo).
The lab carries those as extension members `reason`, `domain`, and `metadata`, plus `rpc_code` for the `google.rpc.Code` name, on an RFC 9457 body, and `aip_problem` rejects a `reason` that violates the regex at construction.
This is a stated divergence: AIP-193 defines the HTTP/1.1+JSON body as a `{"error": {...}}` object, so a Google-style client would need a content negotiation shim; RFC 9457 allows serving different representations by `Accept` ([[Google-AIP-193-Error-Model-and-Rich-Error-Details]] has the native form).

Wiring is where capstones fail, because most error responses are not raised by your code:

- A `ProblemError` handler renders domain failures.
- FastAPI registers a default `RequestValidationError` handler that answers 422 `{"detail": [...]}` (fastapi 0.162.0 fastapi/exception_handlers.py, `request_validation_exception_handler`; registered in fastapi/applications.py); the lab replaces it so validation is 400 `invalid-argument` with `errors` entries holding a JSON Pointer fragment for body fields and a `parameter` name otherwise, and the handler never echoes `input`, so a rejected secret is not reflected.
- Unknown routes and wrong methods are `starlette.exceptions.HTTPException`; the handler maps them to `about:blank` with the status phrase as `title` and keeps `exc.headers`, which is how `405` keeps its `Allow` header (starlette 1.10.0 starlette/_exception_handler.py, `wrap_app_handling_exceptions` and `_lookup_exception_handler`, which walks `type(exc).__mro__`).
- The catch-all `Exception` handler is installed on `ServerErrorMiddleware` (fastapi 0.162.0 fastapi/applications.py, `FastAPI.build_middleware_stack`, which routes a handler keyed `500` or `Exception` there), which sends the response and then re-raises: "We always continue to raise the exception" (starlette 1.10.0 starlette/middleware/errors.py, `ServerErrorMiddleware.__call__`).
  A test client must therefore be built with `httpx.ASGITransport(raise_app_exceptions=False)` or the test sees the exception instead of the 500 body (httpx 0.28.1 `httpx/_transports/asgi.py`, `ASGITransport`).

Each occurrence gets `instance = urn:uuid:<uuid4>`, so a support ticket can quote one value and the log line carries the same identifier.

### The N+1 guard

`Book.author` is `relationship(lazy="raise")`, so touching an unloaded `author` raises `InvalidRequestError` instead of silently issuing one `SELECT` per row, and under async SQLAlchemy a lazy load would otherwise surface as `MissingGreenlet` (covered in [[Async-SQLAlchemy-Under-the-Hood-Greenlet-Bridge-and-MissingGreenlet]]).
The list statement is `select(Book).join(Book.author).options(contains_eager(Book.author))`, one statement that also lets `author.display_name` appear in a filter.
`raiseload` is the per-query form of the same idea (sqlalchemy 2.1.8 sqlalchemy/orm/strategy_options.py, `raiseload`); the mapper-level `lazy="raise"` is the strategy `_LazyLoader` registered for `lazy="raise"` (sqlalchemy/orm/strategies.py).
The full treatment of loader strategies is [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]].
The test counts statements through the `before_cursor_execute` engine event and asserts one `SELECT` for page sizes 1, 5, and 40.

### Transaction shape

Every repository method opens its own `AsyncSession` and its own transaction and returns a frozen dataclass snapshot (`BookView`, `OperationView`), so no ORM instance leaves its session and nothing is shared across concurrent requests ([[Why-Sharing-an-AsyncSession-Across-Concurrent-Tasks-Corrupts-State]]).
`expire_on_commit=False` is set because the snapshot is built before the block exits.
The lab uses SQLite through `aiosqlite` so it is hermetic; PostgreSQL behaviors (row locks, `SERIALIZABLE`, constraint names in `IntegrityError`) are not exercised, and `Repository.create` distinguishes the duplicate-key violation by matching the SQLite column list or the constraint name in the message, which is the weakest line in the module.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Entity tag size | 32 hex characters, 128 bits of SHA-256 | lab constant, `etag_of` |
| Cursor token | 54 bytes, 72 base64url characters, fixed for every position | asserted in `test_cursor_is_opaque_fixed_length_and_leaks_no_position`, CPython 3.14.6 |
| AES-GCM-SIV nonce, tag, key | 12 bytes, 16 bytes, 32 bytes | RFC 8452 Sections 4 and 6 (nonce 12, plaintext and AAD each up to 2^36 bytes) and lab keyring check |
| Cursor lifetime | 3 days default | AIP-158 "good rule of thumb is three days" (as of 2026-11); sibling codec constant |
| `page_size` | default 50, maximum 100, 0 means default, negative is 400 | lab constants, asserted by tests; AIP-158 example maximum is 1000 |
| Filter budgets | 1024 characters, depth 24, 32 restrictions | sibling `Limits` defaults |
| `If-Match` list | at most 16 tags | sibling `MAX_IF_MATCH_TAGS`, a lab choice, not an RFC limit |
| SQL statements for `List` | 1 `SELECT` for page sizes 1, 5, 40 | asserted in `test_list_issues_one_select_whatever_the_page_size` |
| Operation retry hint | `Retry-After: 1` while `done` is false | lab constant; AIP-151 rule of thumb for "long" is 10 seconds |
| `ErrorInfo.reason` | at most 63 characters, `[A-Z][A-Z0-9_]+[A-Z0-9]` | AIP-193 ErrorInfo; enforced in `aip_problem` |
| Operation expiry | 30 days suggested; not implemented in the lab | AIP-151 Expiration (as of 2026-11) |
| Test suite | 51 tests, 3.20 s wall time | `uv run --frozen pytest ... -v -p no:cacheprovider`, CPython 3.14.6, macOS 27.3 (Darwin 27.3.0) arm64, one run by the verifier (as of 2026-11); the drafter's run reported 2.45 s, so treat the figure as run-to-run noisy |

## Portability

Lab checks were paused by the user on 2026-11-11, so this table records what ran and what did not rather than claiming the matrix.

| Axis | Cell | Status |
|---|---|---|
| CPython | 3.14.6 (workspace interpreter, `labs/.python-version` is `3.14`) | 51 passed, Darwin 27.3.0 arm64 |
| CPython | 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t | not run: checks paused; the module has no `from __future__ import annotations` precisely so FastAPI resolves annotations on 3.12 and 3.13 too, but that is design intent, not a result |
| SQLAlchemy | 2.1.8 | 51 passed (default dependency group) |
| SQLAlchemy | 2.0.57 compatibility leg | not run, but every ORM symbol the lab uses was read in the 2.0.57 wheel (sqlalchemy 2.0.57 sqlalchemy/orm/persistence.py, `_emit_update_statements`, raises `StaleDataError` with the same "expected to update %d row(s); %d were matched." text; sqlalchemy/orm/strategy_options.py defines `contains_eager` and `raiseload`; sqlalchemy/orm/strategies.py registers `_LazyLoader` for `lazy="raise"`; `Mapper(version_id_col=...)` in sqlalchemy/orm/mapper.py; `Mapped`, `async_sessionmaker`, `StaleDataError` import from the same paths), so the leg is expected to work, but no test ran against it (as of 2026-11) |
| Library pins | fastapi 0.162.0, starlette 1.10.0, pydantic 2.14.3, cryptography 50.0.2, httpx 0.28.1, aiosqlite 0.22.1 | exercised by the one run; other point releases not run |
| ASGI servers | Uvicorn 0.54.0, Hypercorn 0.18.0, Granian 2.8.7 | not run: every test uses `httpx.ASGITransport`, so no server code executed |
| HTTP versions | HTTP/1.1, HTTP/2, HTTP/3 | not run; RFC 9110 Section 6 says each major version defines its own message syntax while the field and status semantics used here are defined once in RFC 9110; the lab never exercises HTTP/2 or HTTP/3 framing |
| Database | SQLite via aiosqlite | exercised; PostgreSQL not run |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f26_capstone_projects/resource_api.py).
Test: [test](../labs/tests/f26_capstone_projects/test_project_2_google_aip_compliant_resource_api_with_cursors_filtering_etags_and_rfc_9457.py).
The module composes four sibling labs (`opaque_page_token`, `aip160_filter`, `if_match_preconditions`, `problem_details`) and adds the schema, repository, worker, and wiring; the excerpts below are simplified from it.

```python
# simplified excerpt: the keyset page, one statement, no COUNT
stmt = select(Book).join(Book.author).options(contains_eager(Book.author))
stmt = stmt.where(Book.publisher == publisher)
if predicate is not None:
    stmt = stmt.where(predicate)                       # compiled AIP-160 AST, bound params
if after is not None:                                  # descending seek
    seen = from_micros(after.create_time)
    stmt = stmt.where(or_(Book.create_time < seen,
                          and_(Book.create_time == seen, Book.id < after.row_id)))
rows = (await session.execute(
    stmt.order_by(Book.create_time.desc(), Book.id.desc()).limit(limit + 1)
)).scalars().all()
views = [_view(r) for r in rows]
return views[:limit], len(views) > limit               # has_more without counting
```

```python
# simplified excerpt: one problem builder, AIP-193 ErrorInfo on an RFC 9457 body
def aip_problem(problem_type, *, rpc_code, reason, detail, metadata=None, errors=None):
    if len(reason) > 63 or _REASON.fullmatch(reason) is None:
        raise ValueError(f"AIP-193 reason must match [A-Z][A-Z0-9_]+[A-Z0-9], got {reason!r}")
    extensions = {"rpc_code": rpc_code, "reason": reason, "domain": DOMAIN,
                  "metadata": metadata or {}}
    if errors is not None:
        extensions["errors"] = errors
    return Problem(problem_type, detail=detail, extensions=extensions)
```

A captured session against the real app (a throwaway script driving `build_app` through `httpx.ASGITransport`, a temporary SQLite file, a clock ticking one second per call from 2026-01-01, and the default random `uid`, so `etag` values, operation ids, and `instance` UUIDs differ per run), rerun by the verifier on CPython 3.14.6, macOS 27.3 arm64.
Create, headers and body:

```text
HTTP 201
location: /v1/publishers/acme/books/dune
etag: "2a4879a7dd966bbdaff89378caa9fdd3"
content-type: application/json
cache-control: private, no-cache
{"name":"publishers/acme/books/dune","title":"Dune","author":"Frank Herbert","page_count":412,"status":"draft","create_time":"2026-01-01T00:00:00.000000Z","update_time":"2026-01-01T00:00:00.000000Z","etag":"\"2a4879a7dd966bbdaff89378caa9fdd3\""}
```

`PATCH` without `If-Match`, which the server requires:

```text
HTTP 428
content-type: application/problem+json
cache-control: no-store
{"type":"https://library.example.com/problems/precondition-required","title":"This request must be conditional.","status":428,"detail":"GET the resource, then resend with If-Match set to its ETag.","instance":"urn:uuid:be27777c-24a0-4aba-a963-283e200c5b59","rpc_code":"FAILED_PRECONDITION","reason":"IF_MATCH_REQUIRED","domain":"library.example.com","metadata":{}}
```

The same script also created `emma` (100 pages) and `hobbit` (101 pages).
A `PATCH` with the create-time tag returned `200`, and resending that now-stale tag returned `412` with `reason` `ETAG_MISMATCH`.
A list page with `page_size=2` returned a 72-character `next_page_token`, and replaying it with a different `filter` returned `400` `invalid-page-token`.
`POST /v1/publishers/acme/books:export` returned `202` with `location: /v1/operations/...`, `cache-control: no-store`, and `retry-after: 1`.
Polling between worker steps showed `processedCount` 0, then 2, of `totalCount` 3, and the final poll showed `processedCount` 3, `done: true`, `exportedCount: 3`, and `pageCountSum: 613`.

Captured test run, from `labs/` (trimmed to the head and tail of the `-v` listing, which has one `PASSED` line per test):

```text
$ uv run --frozen pytest tests/f26_capstone_projects/test_project_2_google_aip_compliant_resource_api_with_cursors_filtering_etags_and_rfc_9457.py -v -p no:cacheprovider
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 51 items
...::test_create_returns_201_location_and_matching_strong_etag PASSED [  1%]
...::test_concurrent_conditional_patches_exactly_one_wins PASSED [ 21%]
...::test_recreated_resource_gets_a_new_etag_even_at_version_one PASSED [ 25%]
...::test_cursor_is_bound_to_parent_filter_order_and_principal PASSED [ 49%]
...::test_or_binds_tighter_than_and_as_aip_160_specifies PASSED [ 54%]
...::test_list_issues_one_select_whatever_the_page_size PASSED [ 72%]
...::test_unhandled_exception_becomes_a_generic_500_without_leaking PASSED [ 82%]
...::test_a_new_worker_resumes_from_the_committed_checkpoint PASSED [ 96%]
============================== 51 passed in 3.20s ==============================
```

OS: macOS 27.3 (Darwin 27.3.0) arm64, verifier's run (as of 2026-11); the `platform` line is trimmed of the interpreter path and plugin list, and the test ids of the `PASSED` lines are shortened to `...::`.
Honest limit: mutation testing (break the mechanism, confirm the test fails) was not run because lab checks were paused, so "every test can fail" is a design property of the assertions, not a measured result.
The assertions that carry the claims are the exactly-one-winner race (statuses `[200, 412]` and the stored title equals the winner's), the ABA re-create, the keyset walk over equal timestamps, the single `SELECT`, and the `lazy='raise'` error.

## Pitfalls

> [!warning] A check-then-write PATCH loses updates under concurrency
> Trigger: the handler compares `If-Match` in Python, awaits (any I/O), then writes unconditionally.
> Symptom: two clients holding the same tag both get 200 and one edit silently disappears; RFC 9110 Section 13.1.1 names this the "lost update" problem.
> Fix: make the write itself conditional (`WHERE version = :seen`, here via `version_id_col`) and map zero matched rows to 412; the lab's barrier test forces the interleaving and asserts `[200, 412]`.

> [!warning] A version counter is not a strong validator
> Trigger: `ETag` derived from a per-row integer that restarts at 1 after delete and re-create.
> Symptom: a stale client's `If-Match` matches a brand-new resource and overwrites it; RFC 9110 Section 8.8.1 requires uniqueness "across all versions of all representations ... over time".
> Fix: mix a per-generation identifier into the tag, as `uid` does here.

> [!warning] A 304 that drops the headers the 200 carried
> Trigger: returning `Response(status_code=304)` with only `ETag`.
> Symptom: caches and clients lose `Cache-Control` updates; RFC 9110 Section 15.4.5 says the server "MUST generate" `ETag`, `Cache-Control`, `Vary`, and others that the 200 would have sent.
> Fix: build the 304 headers from the same function as the 200 headers; this lab shipped the bug in its first draft and the test now pins it.

> [!warning] FastAPI's default 422 body breaks the error contract
> Trigger: leaving the default `RequestValidationError` handler in place.
> Symptom: validation failures arrive as `{"detail": [...]}` with status 422 and `application/json` while every other error is `application/problem+json`, and `input` values are echoed back.
> Fix: install your own handler, emit a pointer and message per error, and never include `input`; `ServerErrorMiddleware` re-raising after it responds is also why the 500 handler needs `raise_app_exceptions=False` in tests.

> [!warning] Reporting 409 where the client sent `If-Match`
> Trigger: copying AIP-154's `ABORTED` mapping onto the HTTP precondition header.
> Symptom: generic HTTP clients, caches, and libraries that special-case 412 for conditional requests do not recognize the failure; `google.rpc.Code` `FAILED_PRECONDITION` would map it to 400, which is also wrong.
> Fix: 412 for the header, 409 `ABORTED` for the body `etag` field, `rpc_code` in the body so Google-style clients can still switch on it, and the choice in the API guide.

> [!warning] Unquoted colons in AIP-160 values
> Trigger: `create_time >= 2026-01-01T00:00:03Z` in a filter handled by a lexer that treats `:` as the has operator.
> Symptom: 400 `invalid-filter` "expected EOF, found ':'" at the first colon.
> Fix: quote timestamps and document it; this was observed in the lab, and AIP-160 itself lists RFC 3339 timestamps as an accepted literal without a quoting rule, so the behavior is an implementation choice to document.

> [!warning] Client-supplied field names reach the ORM or SQL
> Trigger: a `filter` or `order_by` field name from the client is passed straight to the query layer instead of being mapped through an application-owned allowlist.
> Symptom: SQL injection through the sort or filter field; NVD CVE-2021-35042 records exactly this in Django: "QuerySet.order_by SQL injection if order_by is untrusted input from a client of a web application" (Django 3.1.x before 3.1.13 and 3.2.x before 3.2.5, published 2021-07-02).
> Fix: resolve every field path to a column through the schema allowlist and bind every value as a parameter, as the AIP-160 compiler here does; reject unknown fields with 400 before any SQL exists.
>
> The other pitfalls above are tied to an RFC clause, an AIP clause, or a library source symbol; this is the only one in this note backed by a CVE record, and no postmortem was fetched for the rest.

## Security and robustness

- BOLA and tenant isolation: AIP-158 says a page token "must not provide any form of authorization", so authorization runs on every page; here the cursor is bound to `parent` and a stand-in `principal` (the `X-Principal` header), and real identity belongs to [[Project-4-Zero-Trust-OAuth-2-1-DPoP-and-Tenant-Isolated-Resource-Server]].
- Operation ownership: operation ids are unguessable `uuid4().hex` values, but nothing yet checks that the caller owns the operation, which is the same BOLA gap one level up.
- Cursor forgery and replay: AES-256-GCM-SIV authenticates the whole context as associated data, so a modified byte, a different parent, filter, order, or principal all fail; expiry is checked after authentication; one generic error avoids an oracle.
- A token is not a capability: a leaked token still needs a valid, authorized request.
- Cursor confidentiality: the position (a timestamp and an internal row id) is encrypted, so clients cannot infer row counts, creation rate, or ids; an HMAC-only token (the sibling codec's version 1) would be forgery-proof but readable.
- Filter injection and denial of service: values are bound parameters, fields are an allowlist, wildcards are `autoescape`d, and parse budgets cap length, depth, and restriction count. `LIKE '%x%'` still cannot use an index, so a filter on `title` with leading wildcards is a scan; bound it with the index and `page_size`.
- Unrestricted resource consumption: `page_size` is capped at 100, `If-Match` lists at 16 tags, bodies have `max_length` fields, and an export refuses a second concurrent run for the same parent.
- Rate limiting is [[Project-5-Transactional-Outbox-and-Signed-Webhook-Delivery-Engine-with-OpenTelemetry]] territory.
- Error leakage: RFC 9457 Section 4 warns about "exposing implementation internals through error messages" and Section 5 says to avoid making "a stack dump available through the HTTP interface"; the 500 handler returns `about:blank` with no detail, the operation error message is fixed text, and the test feeds an exception containing a connection string and asserts it never appears in the body.
- Information in 404 versus 403: AIP-193 says permission is checked before existence ("must error with PERMISSION_DENIED"); the lab has no authorization layer, so every missing resource is 404.
- ETag side channels: a hashed tag does not reveal how many edits a resource has had; a plain version counter would.
- OWASP API Security Top 10 2023 mapping: the cursor's principal binding and the missing operation-ownership check sit under API1:2023 Broken Object Level Authorization, the `extra="forbid"` request models and the allowlisted filter fields under API3:2023 Broken Object Property Level Authorization, and the page, filter, and `If-Match` budgets under API4:2023 Unrestricted Resource Consumption (OWASP API Security Top 10 2023, as of 2026-11).

## The principal's view

The decision is whether the organization adopts a published resource-oriented style (AIPs) or invents its own conventions, and the cost of adoption is real: you inherit AIP-193's `google.rpc.Status`, field masks, `etag` fields, and operation resources, and every one of them has an HTTP spelling you must pin down because the AIPs are written against protobuf and gRPC first.
The seam table above is the artifact a staff engineer produces: one page, reviewed once, that says which status code each failure uses, so forty teams do not decide it forty times.

Organizational trade-offs:

- Cursors versus offsets: encrypted keyset cursors let storage change (re-index, re-shard, switch ordering internals) without breaking clients, which is the point of AIP-158's opacity rule, but they cost a key-management story and forbid "jump to page 40".
- Strong ETags on every mutable resource versus last-write-wins: required `If-Match` prevents a class of data-loss bugs at the cost of one extra `GET` per write and a 428 that clients must handle; make it a per-resource decision and write it in the contract.
- Operations versus synchronous calls: an operation resource costs a table, a worker, a poller, and expiry, so reserve it for work that genuinely exceeds the client timeout budget; AIP-151 suggests about 10 seconds as the threshold.
- Error format: RFC 9457 is the HTTP-native and tooling-friendly choice, `google.rpc.Status` is the gRPC-native one; serve both only if you have both kinds of client, because every extra representation doubles the conformance tests.
- Different protocol: if all clients are services you own, gRPC with the same AIPs removes the HTTP mapping seams entirely; if clients want to shape responses, GraphQL changes the pagination and N+1 problems rather than removing them.

Where this capstone stops: [[Project-3-Stripe-Grade-Versioned-API-and-Multi-Phase-Idempotency-Engine]] adds versioning and idempotency keys (a retried `POST :export` here would create a second operation if the first lost its response), [[Project-4-Zero-Trust-OAuth-2-1-DPoP-and-Tenant-Isolated-Resource-Server]] owns authentication and tenancy, and [[Project-6-Contract-First-Governance-CI-Pipeline-Linter-Breaking-Diff-and-Schemathesis-Harness]] owns the stateful Schemathesis fuzzing that the original seed plan placed here.

## Interview questions

> [!question] L5: Why does the lab compare the `If-Match` tag in Python and also rely on `version_id_col`?
>
> > [!success]- Answer
> > The Python comparison gives a fast, well-named 412 for the common case where the client was stale when it arrived.
> > It is not safe alone, because two requests can both read version 1, both pass the check, and both write.
> > `version_id_col` makes the `UPDATE` carry `WHERE version = :seen`, so the database decides the race and the loser sees `StaleDataError`.
> > The repository maps that to 412 for a conditional request and 409 `ABORTED` for an unconditional one.
> >
> > Follow-up: What would you change for PostgreSQL if the write needed to read other rows consistently?

> [!question] L5: What is the difference between strong and weak comparison, and which does each header use?
>
> > [!success]- Answer
> > Strong comparison requires both tags to be non-weak and the opaque-tags to be identical (RFC 9110 Section 8.8.3.2).
> > `If-Match` MUST use strong comparison because it guards against any change to the representation data (RFC 9110 Section 13.1.1).
> > `If-None-Match` MUST use weak comparison because weak tags are valid for cache validation (RFC 9110 Section 13.1.2).
> > So `If-Match: W/"abc"` never matches, while `If-None-Match: W/"abc"` can produce a 304.
> >
> > Follow-up: Why does gzip-compressing the response break a strong ETag, and what do servers do about it?

> [!question] L6: Why is a page token tied to the filter, and why is `page_size` excluded?
>
> > [!success]- Answer
> > AIP-158 says all other parameters must match the call that minted the token.
> > A token minted for `status = "draft"` that is replayed with another filter would continue from a position that is meaningless for the new query.
> > Binding the canonical filter, the parent, the ordering, and the principal into the AEAD associated data makes any mismatch an authentication failure.
> > `page_size` is excluded because AIP-158 says the service must honor a changed page size on later pages.
> >
> > Follow-up: What breaks if the canonical filter is replaced by the raw query string in the context?

> [!question] L6: Predict the output: with `ticking` timestamps `a`, `b`, `c`, `d` created in order, what does `GET /books?order_by=create_time desc&page_size=3` return, and how does the second request look?
>
> > [!success]- Answer
> > The first page is `d`, `c`, `b` with a non-empty `next_page_token`, because the server fetched four rows and found a fourth.
> > The second request sends that token and the same parameters; it returns `a` and an empty `next_page_token`, the only end-of-collection signal AIP-158 allows.
> > If all four rows had the same `create_time`, the order would still be descending by internal `id`, and no row would repeat or be skipped.
> >
> > Follow-up: What would the first response contain if exactly three rows existed?

> [!question] L6: Debug this API: `PATCH /books/dune` with a stale `If-Match` returns 200 and the other writer's change vanishes, and the handler reads the row, compares tags, awaits an audit-log call, then runs `UPDATE books SET title = :t WHERE id = :id`; what is wrong and how do you fix it without a lock?
>
> > [!success]- Answer
> > The comparison and the write are separated by an `await`, and the `UPDATE` has no version predicate, so another request can commit in the gap.
> > Add the version to the `WHERE` clause, or map the ORM `version_id_col`, and treat zero matched rows as 412.
> > Test it by forcing both requests to read before either writes (a barrier between the read and the flush) and asserting one 200 and one 412.
> > The ABA variant is also worth checking: if the tag is only the version, delete and re-create resets it to 1.
> >
> > Follow-up: Which isolation level would let you skip the version column, and what would it cost?

> [!question] L6: Why does the API answer 428 for a missing `If-Match` but 404 for a missing resource when the header is also missing?
>
> > [!success]- Answer
> > RFC 9110 Section 13.2.1 says preconditions are evaluated after the normal request checks and ignored if the response without them would be a status other than 2xx or 412.
> > A missing resource is a 404 before any precondition matters, so 428 would be a lie about what the client must fix.
> > RFC 6585 Section 3 defines 428 as "the origin server requires the request to be conditional", which is only meaningful for a resource that exists.
> >
> > Follow-up: AIP-193 says check permission before existence; where in this order does authorization go?

> [!question] L7+: AIP-154 says a stale etag is `ABORTED` (409) while RFC 9110 says `If-Match` failure is 412, so which do you ship?
>
> > [!success]- Answer
> > Both, by channel, and document it.
> > The `If-Match` header is an HTTP feature, so 412 is what proxies, SDKs, and caches expect.
> > The `etag` field on the body (AIP-154's request-message form) has no HTTP semantics, so it uses the AIP's `ABORTED` and 409.
> > Put the `google.rpc.Code` name in an `rpc_code` extension, because `FAILED_PRECONDITION` maps to HTTP 400 in `google/rpc/code.proto` and a client that switches on the body must not depend on the status code alone.
> > The cost is two code paths to test; the benefit is that neither audience is surprised.
> >
> > Follow-up: How would you migrate clients if you had shipped 409 on the header first?

> [!question] L7+: Design the failure semantics of the export operation when the worker crashes after committing three chunks of a ten-chunk job.
>
> > [!success]- Answer
> > State is the `operations` row: `last_id`, `processed`, and `page_sum` are committed with each chunk, so a new worker resumes at `last_id` and cannot double count.
> > The operation stays `done = false`, so a second `:export` for the parent still gets 409 `ABORTED` and a `Location` for the running one.
> > If the worker keeps failing, mark the operation `done` with `error.code = 13` and fixed text so the parent is unblocked, and log the real exception.
> > Add a lease or heartbeat before running multiple workers, because two workers stepping the same operation would both read the same `last_id`; the lab's single `drain()` loop does not need one and does not provide one.
> >
> > Follow-up: How do you expire finished operations without breaking a poller that is mid-flight?

> [!question] L7+: Is it a bug that a client who tampers with one character of `page_token` and a client who sends a valid but expired token both get the same 400 body?
>
> > [!success]- Answer
> > No, it is intended: the route maps every `InvalidPageToken` reason (malformed, forged, expired, wrong query) to one problem so the endpoint does not reveal which check failed.
> > The cost is that a legitimately expired token looks like corruption, so the `detail` text names all causes and the client should restart from the first page.
> > If product needs a distinct expiry signal, add a separate `reason` only for tokens that authenticate and then fail the age check, because that reveals nothing to a forger.
> >
> > Follow-up: What does key rotation do to tokens minted with the retired key id?

## Related

Prerequisites: [[Project-1-Minimal-ASGI-3-0-Server-and-Router-from-Asyncio-Sockets-and-H11]]

Next: [[Project-3-Stripe-Grade-Versioned-API-and-Multi-Phase-Idempotency-Engine]]

See also: [[REST-APIs]], [[Pagination-Strategies]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]], [[Optimistic-Concurrency-Control-If-Match-and-412-Precondition-Failed]], [[Strong-vs-Weak-Validators-ETag-and-Last-Modified]], [[Opaque-Cursor-Encoding-HMAC-Integrity-and-Filter-Binding]], [[Keyset-Seek-Pagination-and-Composite-Tie-Breaker-Cursors]], [[Structured-Filter-Expressions-and-AST-Compilation-AIP-160]], [[Long-Running-Operations-202-Accepted-and-Operation-Resources-AIP-151]], [[Problem-Details-for-HTTP-APIs-RFC-9457]], [[Google-AIP-193-Error-Model-and-Rich-Error-Details]], [[Mapping-Pydantic-Validation-Errors-to-RFC-9457-Problem-Details]], [[Exception-Handling-in-FastAPI-HTTPException-vs-RequestValidationError]], [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]], [[Optimistic-vs-Pessimistic-Locking-Version-ID-Col-and-FOR-UPDATE-SKIP-LOCKED]], [[Project-6-Contract-First-Governance-CI-Pipeline-Linter-Breaking-Diff-and-Schemathesis-Harness]]

- Lab: `labs/tests/f26_capstone_projects/test_project_2_google_aip_compliant_resource_api_with_cursors_filtering_etags_and_rfc_9457.py`

## Further reading

- RFC 9110 Sections 8.8.1, 8.8.3, 13.1.1, 13.1.2, 13.2.1, 13.2.2, 15.3.3, 15.4.5, and 15.5.13: validators, entity tags, the preconditions, their evaluation order, `202`, `304`, and `412`.
- RFC 6585 Section 3: defines `428 Precondition Required`, the status for "this resource only accepts conditional writes".
- RFC 9457 Sections 3 to 5: the problem details object, its members, extension naming, and the security considerations.
- RFC 8452: AES-GCM-SIV, the nonce-misuse-resistant AEAD used for the cursor, with the Section 9 security discussion.
- [AIP-154](https://google.aip.dev/154): the `etag` field, the `ABORTED` mismatch rule, and strong versus weak tags.
- [AIP-158](https://google.aip.dev/158): pagination fields, opacity, token expiry, and skip behavior.
- [AIP-160](https://google.aip.dev/160): the filter language, the `OR`-over-`AND` precedence, and validation requirements.
- [AIP-151](https://google.aip.dev/151): long-running operations, parallel operation rules, and validate-only behavior.
- [AIP-193](https://google.aip.dev/193): `google.rpc.Status`, `ErrorInfo` rules, and the permission-before-existence rule.
- [googleapis google/rpc/code.proto](https://raw.githubusercontent.com/googleapis/googleapis/master/google/rpc/code.proto): the canonical codes and their HTTP mappings.
- [NVD CVE-2021-35042](https://nvd.nist.gov/vuln/detail/CVE-2021-35042): the record for Django `QuerySet.order_by` SQL injection from untrusted client input, the incident behind the field-allowlist pitfall.
- sqlalchemy 2.1.8 `sqlalchemy/orm/persistence.py`, `_emit_update_statements`: where the versioned `UPDATE` and `StaleDataError` come from.
- starlette 1.10.0 `starlette/middleware/errors.py`, `ServerErrorMiddleware.__call__`: why the 500 handler responds and then re-raises.
