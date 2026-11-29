---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9745.html"
  - "https://www.rfc-editor.org/rfc/rfc8594.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9111.html"
  - "https://stripe.com/blog/api-versioning"
  - "https://stripe.com/blog/online-migrations"
  - "https://martinfowler.com/bliki/ParallelChange.html"
  - "https://docs.gitlab.com/development/migration_style_guide/"
  - "https://www.postgresql.org/docs/current/sql-altertable.html"
  - "https://google.aip.dev/180"
  - "https://google.aip.dev/185"
  - "https://raw.githubusercontent.com/zmievsa/cadwyn/8.2.1/cadwyn/structure/versions.py"
  - "https://github.com/zmievsa/cadwyn/tree/9.1.0/cadwyn/structure/versions"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://www.postgresql.org/docs/current/runtime-config-client.html"
  - "https://www.postgresql.org/docs/current/sql-createindex.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://raw.githubusercontent.com/emmett-framework/granian/v2.8.7/src/asgi/utils.rs"
  - "https://docs.python.org/3/library/datetime.html"
  - "https://docs.python.org/3/library/itertools.html"
---

# System Design Drill (L7/L8+): Design an Organizational API Versioning, Rolling Request/Response Transformation, and Zero-Downtime Database Migration Architecture

> [!summary] Claim
> Run two independent compatibility machines and never let one leak into the other: a dated chain of version changes that rewrites requests up and responses down so handlers only ever speak the head shape, and an expand, backfill, switch, contract schema plan that is valid only if every mixed fleet of old and new application releases can serve every live API version at every intermediate step.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: handlers and storage speak only the head shape; each breaking change is a dated `VersionChange` that lowers responses newest-first and lifts requests oldest-first, and the schema moves through expand, dual write, backfill, switch reads, stop old writes, contract.
- Contract rule: a published version never changes behavior, so a breaking change ships as a new dated release plus a transformation, and a column is dropped only after no live release and no rollback target reads it.
- Trap: the two axes are coupled only through the head shape, and the failures live in the seams: a lossy downgrade echoed back by a client, a split of a joined `name` that is not its inverse, a backfill that overwrites a newer dual write, and a column drop that strands the previous release.
- Portability: the lab is pure Python on Starlette 1.10.0 and ran only on CPython 3.14.6 here; the header semantics are HTTP-level (RFC 9110, RFC 9745, RFC 8594) and independent of the HTTP version and the ASGI server.
- Do not use it for an API with a handful of internal callers you can upgrade in lockstep: a `/v2` path prefix or a coordinated flag day is cheaper than a transformation chain you must keep correct for ten years.

## Mental model

```mermaid
flowchart LR
    C24["Client pinned 2024-03-01"] --> R["Version resolver<br/>header, then account pin"]
    C25["Client pinned 2025-03-01"] --> R
    C26["Client pinned 2026-03-01"] --> R
    R --> UP["Lift request<br/>oldest change first"]
    UP --> H["Head handler<br/>one shape only"]
    H --> REPO["Repository<br/>owns column names"]
    REPO --> DB[("Table<br/>expand and contract")]
    DB --> REPO
    H --> DOWN["Lower response<br/>newest change first"]
    DOWN --> R
    FLEET["Fleet of releases<br/>OLD, DUAL, NEW"] -.-> REPO
```

A request enters with a version that is either on the wire or pinned to the account on its first call.
The resolver rejects malformed, unknown, and retired versions before any handler runs.
The request body is lifted one release at a time, oldest change first, until it is in head shape, so the handler never sees a legacy field.
The handler talks to a repository, which is the only code that knows column names and which behaves differently depending on which release of the application is serving this particular request.
The response comes back in head shape and is lowered one release at a time, newest change first, until it reaches the caller's version.
The dotted arrow is the second axis: the fleet is a mix of releases during a rollout, so the repository must be correct for every pair of adjacent releases, not just for the final one.

## How it works

### Axis 1: dated versions as a chain of transformations

Stripe's design is the reference: the API names versions by release date, pins an account to the newest version on its first request, lets a per-request `Stripe-Version` header override it, and keeps old behavior out of core code paths in "version change modules" that define documentation, a transformation, and the resource types the transformation may touch (Stripe, "APIs as infrastructure: future-proofing Stripe with versioning").
The post states that version changes "expect to be automatically applied backwards from the current API version and in order", and that each one assumes the data it receives looks as it did when the change was written.
The post also names the escape hatch, `has_side_effects`, for changes that leak out of the module; those become a no-op transformation plus an explicit `VersionChanges.active?` check elsewhere, and the authors call them harder to maintain.
Cadwyn, a FastAPI library built on the same idea, implements the same walk: `_migrate_response` iterates `self.versions[:end]` (newest first, stopping at the caller's version) and applies each change's response migrations, and `_migrate_request` iterates `self.reversed_versions[start + 1 :]` (oldest newer version first) (cadwyn 8.2.1 cadwyn/structure/versions.py, `VersionBundle._migrate_response` and `VersionBundle._migrate_request`).
In cadwyn 9.1.0 (released 2026-11-21) that module became the package `cadwyn/structure/versions/`, and `_migrate_request` is a module-level function in `_requests.py`.

The lab reproduces the shape in a small registry.
A `VersionChange` carries `downgrade_response`, `upgrade_request`, and `request_fields` (parameters that only exist from that release on).
A `Release` is a date plus the changes that arrived with it, and optional `deprecated_at` and `sunset_at`.

Simplified excerpt of `VersionRegistry` from the [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/version_schema_engine.py):

```python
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
```

Three details carry the correctness:

- **Order.** Downgrades run newest to oldest because each change was written against the shape produced by everything before it; running them oldest-first would feed a change a shape it was never written for.
  Upgrades run the other way for the same reason.
  The test `test_downgrade_walks_newest_first_and_stops_at_the_target` uses three releases that rename `a` to `b` and `b` to `c`, which only round-trips in the right order.
- **Tree walk.** `_walk` rebuilds the tree and applies a change to every dict whose `object` field equals the change's resource, so a list of customers, an expanded customer inside an invoice, and a webhook payload all lower correctly, and the head body is never mutated (checked by comparing `repr(head)` before and after).
- **The upgrade needs the current record.** `upgrade_request` takes `current` because an old client's write is only meaningful against the state it last saw.
  That is how `_name_up` decides that an echoed `name` equal to the joined stored value must not be re-split, and how `_status_up` keeps `suspended` when a v2024 or v2025 client echoes back the `closed` it was shown.

The lab's three changes show the three kinds of breakage that a transformation can and cannot hide:

| Change | Release | Downgrade | Upgrade | Lossy |
| --- | --- | --- | --- | --- |
| `split_name` | 2025-03-01 | `given_name` + `family_name` -> `name` | `name` -> split at the last token | yes: the split is a heuristic and not the inverse of the join |
| `created_iso` | 2026-03-01 | `created_at` ISO string -> `created` epoch seconds | none, because `created` is server-set | no |
| `status_suspended` | 2026-03-01 | `suspended` -> `closed` | echo of the downgraded value is dropped | yes: two states collapse into one |

Google takes the opposite stance for its own APIs: AIP-185 requires a major version number only (`v1`, never `v1.4.2`), lets new functionality arrive in place, and requires that "different versions of the same API must be able to work at the same time within a single client application for a reasonable transition period" (AIP-185, Guidance), and AIP-180 forbids removing or renaming a field inside a major version, treating a rename as "remove and add" (AIP-180, Removing or renaming components).
The two are not rivals: AIP-180 is the compatibility rule for what you may do without a new version, and the dated chain is the mechanism for the changes AIP-180 forbids.

### Lifecycle signalling: `Deprecation`, `Sunset`, `Vary`, and `410`

- `Deprecation` is an Item Structured Field whose value MUST be a Date, written `Deprecation: @1688169599` (RFC 9745 Section 2.1).
- Deprecation does not change behavior; it is a hint (RFC 9745 Section 5 and Section 7).
- `Sunset` carries an HTTP-date, "SHOULD be a timestamp in the future", and clients "SHOULD treat Sunset timestamps as hints" (RFC 8594 Section 3).
- When both are present, the `Sunset` time MUST NOT be earlier than the `Deprecation` time (RFC 9745 Section 4).
  The lab enforces this at registry construction, so a misconfigured release fails at boot instead of in a client's log.
  The lab is stricter than the RFCs: it also refuses a `Sunset` with no `Deprecation`, which RFC 8594 alone permits.
- After the sunset time the resource may answer with a `4xx`, a `3xx`, or nothing at all, and the header does not say which (RFC 8594 Section 3).
  The lab picks `410 Gone`, which RFC 9110 Section 15.5.11 defines as "no longer available ... likely to be permanent" and heuristically cacheable.
- The version selector is a request header, so responses carry `Vary: Api-Version` and the cache must not reuse a stored response unless the nominated request headers match, with an absent header matching only another absent header (RFC 9110 Section 12.5.5, RFC 9111 Section 4.1).
  The lab also sets `Cache-Control: private`, which tells a shared cache not to store the response (RFC 9111 Section 5.2.2.7), because a version resolved from the account pin has no `Api-Version` on the request for `Vary` to key on.

### Version selection and pinning

`select_version` takes the header first and otherwise the account pin, which `setdefault` creates on the account's first request at the latest version, the Stripe behavior.
The resolver is exact-match: `resolve("2025-03-02")` is an error, not a waterfall to `2025-03-01`, because a silent fallback turns a client typo into a behavior change.
A repeated `Api-Version` header is a `400` because the field is not a comma-separated list, so a sender MUST NOT repeat it (RFC 9110 Section 5.3); it is read with `request.headers.getlist` (starlette 1.10.0 starlette/datastructures.py, `Headers.getlist`, which returns every value whose lowercase name matches).
A missing account identity is a `401`; in a real system this is the authenticated principal, not a self-declared header.

### Axis 2: expand, backfill, switch, contract

Martin Fowler's name for the pattern is parallel change, "also known as expand and contract": add the new interface, migrate consumers, remove the old interface (Fowler, "Parallel Change").
Stripe's description of a large online migration names the four phases for data: dual write, change all read paths, change all write paths to the new store only, remove the old data (Stripe, "Online migrations at scale").
The lab's `safe_plan` is that sequence for splitting `name` into `given_name` and `family_name`:

```python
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
```

Each application release is one `Mode`, defined by the columns it reads and writes.

| Mode | Reads | Writes | Role |
| --- | --- | --- | --- |
| `OLD` | `name` | `name` | the release in production before the migration |
| `DUAL_READ_OLD` | `name` | `name`, `given_name`, `family_name` | expand: every new write also fills the new columns |
| `DUAL_READ_NEW` | `given_name`, `family_name` | all three | switch: reads move after the backfill |
| `NEW` | `given_name`, `family_name` | `given_name`, `family_name` | stop writing the old column |

Why this order, step by step:

1. **Add nullable columns.** In PostgreSQL, `ADD COLUMN` with no default or with a non-volatile default stores the default in metadata and needs no table rewrite (PostgreSQL docs, `ALTER TABLE`, Notes).
   A volatile default, a stored generated column, an identity column, or a constrained domain type rewrites the table and its indexes, so a plan for a large table must not hide such a column inside an expand step.
2. **Drop the old `NOT NULL`.** Otherwise `NEW`, which no longer writes `name`, cannot insert.
   The checker's rule is exactly that: a column that is `NOT NULL` and not written by a live mode is a violation.
   The new columns are added nullable for the mirror-image reason, and `Table.add_column` refuses a `NOT NULL` column on a populated table.
3. **Deploy the dual writer before the backfill.** If the backfill runs while some live release still writes only `name`, that release's updates leave already backfilled rows with stale new columns, and its inserts keep landing behind the cursor, so the loop may never converge.
   The `big_bang` plan below does exactly that.
4. **Backfill with a keyset loop and a guard.** `backfill_read` returns rows with `id > after_id` ordered by id and still lacking `given_name`; `backfill_write` is the equivalent of `UPDATE ...
   WHERE given_name IS NULL`.
   Within one run the keyset cursor means each batch starts where the last ended instead of rescanning; the lab does not persist the cursor, so a restarted job begins at id 0 and the `given_name IS NULL` predicate is what skips the finished rows (a production job would also persist the cursor).
   The guard means a row that a dual-writing app updated between the batch read and the batch write keeps its newer value.
5. **Switch reads, then stop the old writes.** Switching reads before the backfill finished serves nulls for old rows.
   Stopping writes to `name` before every reader has switched leaves `name` stale for any instance still reading it, which is why the checker flags "reads rows a live release leaves stale" for any column one live release reads and another live release does not write.
   The drafted checker only tested that rule for the new columns, so it passed a plan that skips `DUAL_READ_NEW` and rolls straight from `DUAL_READ_OLD` to `NEW`, while the simulation showed `DUAL_READ_OLD` instances returning `given_name: ""` for rows the `NEW` instances wrote; the rule is now symmetric and that plan is the `skip_read_switch` case below.
6. **Contract last.** `DropColumn` is the first step that destroys data.
   In PostgreSQL, `DROP COLUMN` "does not physically remove the column, but simply makes it invisible", and the space is reclaimed only as rows are rewritten (PostgreSQL docs, `ALTER TABLE`, Notes), so the statement is fast but is the point of no return for rollback.

For the real database the lock levels matter more than the logical order.
`ALTER TABLE` takes `ACCESS EXCLUSIVE` unless the subform says otherwise.
`SET NOT NULL` normally scans the whole table under that lock, unless `NOT VALID` is specified or a valid `CHECK` constraint already proves no nulls exist.
`ADD CONSTRAINT ...
NOT VALID` skips the scan and commits immediately, and a later `VALIDATE CONSTRAINT` takes only `SHARE UPDATE EXCLUSIVE`, so concurrent writes continue (PostgreSQL docs, `ALTER TABLE`, `ADD table_constraint` and Notes; the page I read was labelled documentation version 19, as of 2026-11).
Indexes on the new columns follow the same rule.
A plain `CREATE INDEX` "locks out writes (but not reads)" until it finishes, while `CREATE INDEX CONCURRENTLY` builds without blocking writes, needs two table scans and a wait for older transactions, cannot run inside a transaction block, allows only one concurrent build per table, and on failure leaves an `INVALID` index that still costs update overhead and must be dropped and retried (PostgreSQL docs, `CREATE INDEX`, "Building Indexes Concurrently", documentation version 19, as of 2026-11).
The lab's in-memory `Table` has no indexes, so none of this is modeled; it is the reason an index belongs in its own migration step and not in the expand step.
GitLab's migration guide encodes the operational consequence: regular migrations "should be relatively fast, no more than a few minutes", post-deployment migrations are for clean-ups such as removing unused columns, and data migrations that exceed the timing limit become batched background migrations that "should not change the schema" (GitLab Migration Style Guide, "Choose an appropriate migration type").
The same guide says migrations are "not allowed to require GitLab installations to be taken offline ever", and that the old `DOWNTIME` constant "was in place for 4 years without ever being used".

### The plan checker and the simulation

`plan_violations` is a symbolic checker: for every step it asks, for each release that can be live (the old and the new mode both, during a `Deploy`), whether the schema supports it.
It reports a missing column, an uninserted `NOT NULL` column, a read of new columns before the backfill, a read of any column that another live release does not write, and a backfill while a live release does not write the new columns.
A checker is a model, and a model can be wrong, so the lab tests it against ground truth: `Fleet` holds three instances whose modes change one at a time (`Fleet.roll` yields after each swap), `Harness.tick` sends a create from each API version and then verifies the newest rows plus every pre-migration row through all three versions against an independent oracle (`Rec.expected`), and a plan is only accepted as a counterexample when the checker flags it and the simulated traffic really fails.

### The coupling point

The repository always returns head-shaped records, whatever the mode (simplified excerpt of `Repository.get`, the trailing record construction elided):

```python
def get(self, customer_id: str) -> JSON | None:
    row = self.table.read(int(customer_id.removeprefix("cus_")), sorted(self.mode.reads))
    if row is None:
        return None
    if self.mode.reads_new:
        given, family = row["given_name"], row["family_name"]
    else:
        given, family = split_name(row["name"] or "")
    ...
```

This is the discipline that keeps the axes independent: API versions are translated at the HTTP edge, storage versions are translated at the repository, and neither knows the other exists.
A handler that reads a column directly, or a version change that inspects a database mode, couples them, and the ten-year cost of that coupling is what Stripe's "Minimizing change" section warns about (dozens of checks "littered throughout the project").

## Numbers and limits

| Quantity | Value | Source or measurement |
| --- | --- | --- |
| `Deprecation` value type | Structured Field Date, `@` + integer seconds | RFC 9745 Section 2.1 |
| `Sunset` value type | HTTP-date, a single timestamp | RFC 8594 Section 3 |
| Order constraint | `Sunset` >= `Deprecation` | RFC 9745 Section 4 |
| Google beta-channel deprecation period | 180 days recommended | AIP-185, "Deprecating API functionality" (as of 2026-11) |
| Stripe backwards-incompatible upgrades | "almost a hundred ... over the past six years" | Stripe versioning post, page metadata `datePublished` 2017-08-05, so the window is roughly 2011 to 2017 |
| Naive sequential migration | 1 s per object x 100 million objects is "over three years" | Stripe online migrations post (page metadata `datePublished` 2017-02-02); arithmetic: 10^8 s is about 3.17 years |
| GitLab regular migration | <= 3 minutes | GitLab Migration Style Guide (as of 2026-11) |
| GitLab post-deployment migration | <= 10 minutes, concurrent index creation 20 minutes | same |
| GitLab background migration single query | < 1 s with cold caches | same |
| Lab fleet size | 3 instances | `new_state(..., size=3)` in the test |
| Lab backfill batch | 2 rows | `backfill_steps(size=2)` default |
| Lab harness bound | 120 checkpoints per plan | `Harness.drive(limit=120)` |
| Lab release dates | 2024-03-01, 2025-03-01, 2026-03-01 | lab policy, not a real product |
| Lab deprecation policy | v2024 deprecated 2026-09-01 (`@1788220800`), sunset 2027-03-01 | lab policy dates, `build_registry` |
| Lab suite | 24 tests, 1.60 s reported by pytest (3.19 s in the earlier verifier run, so treat the time as load-dependent) | measured once on 2026-11-28, command below: CPython 3.14.6, macOS 27.3 (Darwin 27.3.0) arm64 |

There is no performance number here on purpose.
The transformation cost is O(releases between the caller's version and head) per request plus a tree walk over the body; no benchmark was run, so measure with a representative payload before promising a latency budget.

## Portability

| Axis | Claim | Evidence |
| --- | --- | --- |
| CPython 3.14.6 | all 24 tests pass | ran here: `uv run --frozen pytest ...`, Darwin 27.3.0 arm64 |
| CPython 3.12, 3.13 | not run, no pass claimed | `requires-python = ">=3.12,<3.16"` in `labs/pyproject.toml`; the matrix run was paused by the user's instruction on 2026-11-11; the stdlib names the lab imports exist from the versions the Python documentation gives: `datetime.UTC` "Added in version 3.11", `itertools.pairwise` "Added in version 3.10" (docs.python.org, `datetime` and `itertools`, read 2026-11-28) |
| CPython 3.15, 3.15t free-threaded | not run, no pass claimed | same pause; the lab keeps a plain `Counter` and plain dicts in `ServiceState`, so it is single-threaded by construction and is not a statement about thread safety |
| Starlette | 1.10.0, `Headers.getlist` lowercases the key and compares it with the raw header keys by equality | read in `labs/.venv/.../starlette/datastructures.py`, `Headers.getlist`; pinned in `pyproject.toml` |
| httpx | 0.28.1, `ASGITransport` used in process | pinned in `pyproject.toml`; no sockets |
| ASGI servers (Uvicorn 0.54.0, Hypercorn 0.18.0, Granian 2.8.7) | not run; the lab never starts a server, but each server hands the app lowercase header names, which is what `Headers.getlist` needs | ASGI HTTP scope: header names "should be lowercased, but it is not required" and duplicates "must be preserved in the message as received" (asgi.readthedocs.io, HTTP scope, read 2026-11-28); Uvicorn `protocols/http/httptools_impl.py` `on_header` does `name = name.lower()` and appends one tuple per header line, and `h11_impl.py` does `[(key.lower(), value) for key, value in event.headers]`; Hypercorn `protocol/http_stream.py` passes the h11 event headers into the scope and h11 `_headers.py` lowercases names; Granian `src/asgi/utils.rs` at tag v2.8.7 builds the scope list from the hyper `HeaderMap`, whose `HeaderName` values are lowercase |
| HTTP/1.1 | the version selector is one field line | RFC 9110 Section 5.3: a sender MUST NOT generate multiple field lines with one name unless the field is a comma-separated list, and `Api-Version` is not, so a repeated header is malformed and the lab's `400` is the safe answer, even if a proxy already joined the lines into `a, b` (RFC 9110 Section 5.3) |
| HTTP/2 and HTTP/3 | header semantics are unchanged; field names arrive lowercase | RFC 9113 Section 8.2: "Field names MUST be converted to lowercase when constructing an HTTP/2 message"; RFC 9114 Section 4.2: names MUST be lowercased before encoding and a request with uppercase names MUST be treated as malformed; ASGI requires pseudo-headers to be removed from the scope headers; `Vary`, `Deprecation`, `Sunset`, and `410` are defined once in RFC 9110, RFC 9111, and RFC 9745; no HTTP/2 or HTTP/3 run here |
| PostgreSQL | the lock and rewrite claims come from the documentation page only | no database was run; the in-memory `Table` models "missing column" and `NOT NULL` and nothing else (no locks, no MVCC, no transactions) |

## Worked example

Files:

- [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/version_schema_engine.py)
- [test](../labs/tests/f25_interview_drills_and_design_reviews/test_system_design_drill_ten_year_api_versioning_and_zero_downtime_schema_evolution_engine.py)

The implementation has four layers: the registry and changes (Axis 1), `Table`, `Repository`, `Fleet`, and the backfill (Axis 2), `plan_violations` and `execute_plan`, and a Starlette app exposing `POST /customers`, `GET /customers/{id}`, and `PATCH /customers/{id}`.

### A stored record at three versions

The first lab test creates a `suspended` customer at 2026-03-01 and reads it at all three versions.
Simplified excerpt of the expected bodies:

```python
bodies[V2026] == {"object": "customer", "id": cid, "given_name": "Ada", "family_name": "King",
                  "status": "suspended", "created_at": "2026-11-27T12:00:00Z"}
bodies[V2025] == {"object": "customer", "id": cid, "given_name": "Ada", "family_name": "King",
                  "status": "closed", "created": 1795780800}
bodies[V2024] == {"object": "customer", "id": cid, "name": "Ada King",
                  "status": "closed", "created": 1795780800}
```

### The lossy downgrade and the echo

A v2025 client reads `closed`, then `PATCH`es `{"status": "closed"}` back unchanged.
A naive upgrade would write `closed` and silently turn a suspension into a closure.
`_status_up` compares the incoming value to what that client was shown and drops the field when they match (simplified excerpt, one comment removed):

```python
def _status_up(params: JSON, current: JSON | None) -> JSON:
    if "status" in params and current is not None:
        seen = "closed" if current["status"] == "suspended" else current["status"]
        if params["status"] == seen:
            return {k: v for k, v in params.items() if k != "status"}
    return params
```

The same shape handles `name`: echoing `Mary Ann Smith` for a stored `("Mary", "Ann Smith")` keeps the stored split, while a real edit to `Mary Jo Smith` re-splits to `("Mary Jo", "Smith")`.

### The guarded backfill under a concurrent dual write

The backfill generator yields after each batch is read and before it is written; that yield is the race window.
The test writes a newer value through a dual-writing repository in that window and runs it twice (simplified excerpt, signature and body trimmed):

```python
@pytest.mark.parametrize(("guarded", "expected"), [(True, "Grace"), (False, "Ada")])
def test_only_a_guarded_backfill_survives_a_concurrent_dual_write(guarded, expected): ...
```

With `guarded=False` the backfill writes the stale `Ada` over the dual write's `Grace`, and the row ends with `name == "Grace Hopper"` but `given_name == "Ada"`.
That is silent corruption that no constraint catches.

### Plans against live traffic

`_bad_plans` builds five mutations of `safe_plan`, and each must be both flagged by the checker and observed failing in the simulation:

| Plan | What is wrong | Checker message (substring) |
| --- | --- | --- |
| `drop_before_switch` | drops `name` before the fleet is on `NEW` | `uses missing column name` |
| `switch_before_backfill` | `DUAL_READ_NEW` before `Backfill` | `reads new columns before backfill` |
| `forgot_not_null` | omits `DropNotNull("name")` | `inserts without NOT NULL name` |
| `skip_read_switch` | omits `Deploy(Mode.DUAL_READ_NEW)`, so `DUAL_READ_OLD` and `NEW` are live together | `reads rows a live release leaves stale: name` |
| `big_bang` | backfills and switches with no dual-writing release | `a live release does not write the new columns` |

Two harness bugs while building the lab are worth keeping as lessons.
First, `big_bang` made the first run of the suite hang for more than five minutes: the backfill runs while the whole fleet is still `OLD`, each tick of traffic adds three rows with only `name`, and a batch drains only two, so the backfill never converges.
That is a real failure mode (a backfill that chases a tail growing faster than it drains), so the harness now bounds a plan at 120 checkpoints and records "plan did not converge" as a failure.
Second, `switch_before_backfill` initially passed the simulation because the harness only re-read the newest rows, and the stale rows are the pre-migration ones; the harness now also verifies every seeded row on every tick.
The lesson for a real migration is the same: verify old rows, not only the rows you just wrote.
The independent review found a third gap the other way round: the tests proved that every flagged plan really fails, but nothing proved that a really failing plan is flagged, and `skip_read_switch` was such a plan until the stale-read rule was made symmetric.

### Captured output

Command, run once on 2026-11-28 after the checker fix and the last edit of the lab, from `labs/`:

```text
$ uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_system_design_drill_ten_year_api_versioning_and_zero_downtime_schema_evolution_engine.py -q
........................                                                 [100%]
24 passed in 1.60s
```

Environment: Python 3.14.6 (main, Jun 23 2026, 15:46:31) [Clang 22.1.3], macOS-27.3-arm64 (Darwin 27.3.0), uv with `--frozen`, Starlette 1.10.0, httpx 0.28.1.
The 24 tests are five registry and transformation tests, seven HTTP-face tests, five storage tests, and seven plan tests (the guarded backfill is parametrized twice and the unsafe plans five times).
Mutation tests, the interpreter matrix, ruff, mypy, and pyright were not run, by the user's instruction of 2026-11-11.

## Pitfalls

> [!warning] A downgrade that loses information, echoed back as a write
> Trigger: a version change collapses two values (`suspended` to `closed`) or joins two fields (`given_name`, `family_name` to `name`).
> Symptom: a client does a read-modify-write and silently destroys the distinction; the lab proves the `PATCH` with the echoed `closed` leaves `suspended` intact only because the upgrade compares against what that client was shown.
> Fix: write the upgrade with the current record, treat "unchanged from what you were shown" as no change, and prefer additive changes that do not need a lossy downgrade at all (AIP-180, Adding components).

> [!warning] A backfill that overwrites a newer write
> Trigger: backfill batch read, a dual-writing instance updates the row, backfill batch write.
> Symptom: the new columns disagree with the old one and no constraint fires; the unguarded lab run ends with `given_name == "Ada"` next to `name == "Grace Hopper"`.
> Fix: make the write conditional (`WHERE given_name IS NULL`) and keep the loop keyset-resumable; Stripe also compares both stores continuously in production with GitHub's Scientist before switching reads (Stripe, "Online migrations at scale", Part 2).

> [!warning] Dropping the column while the previous release is still a rollback target
> Trigger: `DROP COLUMN name` as the last deploy step, then a rollback to the release that reads `name`.
> Symptom: every request on the rolled-back release fails with a missing column, and `point_of_no_return` says the plan is irreversible at that step.
> Fix: contract in a later release, after the rollback window closes; the lab test `test_rollback_works_until_the_column_drop_and_not_after` shows the rollback to `DUAL_READ_NEW` passes before the drop and fails after it.
> GitLab runs clean-ups such as removing unused columns as post-deployment migrations for the same reason (GitLab Migration Style Guide, "Post-deployment migrations").

> [!warning] A version waterfall hides client typos
> Trigger: resolving an unknown `Api-Version` to the nearest older release.
> Symptom: a client that sends `2025-03-02` silently gets 2025-03-01 behavior, and a later release that adds a change on the 2nd changes that client's responses without a version bump.
> Fix: exact match and a `400`, as `resolve` does.

> [!warning] Caches keyed on the wrong thing
> Trigger: version selected by the account pin, so the request has no `Api-Version` header.
> Symptom: `Vary: Api-Version` matches an absent header only with another absent header (RFC 9111 Section 4.1), so two accounts pinned to different versions can share a stored response through a shared cache.
> Fix: `Cache-Control: private` (set by the lab, which makes a shared cache refuse to store the response, RFC 9111 Section 5.2.2.7) or a `Vary` that names the identity header.
> If the identity travels in `Authorization` instead of the lab's `X-Account-Id`, a shared cache already may not reuse the response unless it carries `must-revalidate`, `public`, or `s-maxage` (RFC 9111 Section 3.5), so never add those to a pin-dependent response.
> The lab does not test a shared cache, so this is reasoned from the RFCs, not demonstrated.

> [!warning] Sunset without evidence
> Trigger: retiring a version on the calendar date with no usage data.
> Symptom: the first `410` is the first time a large customer learns the version existed.
> Fix: record usage per version and per account (`ServiceState.usage` and `last_seen`), publish `Deprecation` and `Sunset` early, and block retirement on `accounts_still_on`; the headers are hints and clients may not read them (RFC 8594 Section 3, RFC 9745 Section 7).

## Security and robustness

- **Version header as input (OWASP API Security Top 10 2023, API8:2023 Security Misconfiguration and API9:2023 Improper Inventory Management).** Validate the shape with an anchored regex before parsing, reject duplicates, reject unknown versions, and never use the raw value in a file path or a log format string.
  Retired versions must still be inventory: an old version that is merely forgotten is an unpatched attack surface.
- **Mass assignment (OWASP API3:2023 Broken Object Property Level Authorization).** The lab rejects any parameter outside `WRITABLE` after the lift, and rejects a parameter newer than the caller's own version before the lift, so a v2024 caller cannot send `given_name` and a v2025 caller cannot send `name`.
  Without the second check, a transformation chain widens the writable surface of every old version to the union of all fields.
- **Authorization must not depend on the version.** The transformation sits before and after the handler; authorization and tenant scoping belong in the head handler or its dependencies, where they run once for every version.
  A per-version authorization check is a future bypass.
- **Error bodies are not transformed.** The lab lowers only `status < 300`; Cadwyn's `_migrate_response` likewise applies a migration only when `response_info.status_code < 300 or migration.migrate_http_errors` (cadwyn 8.2.1 cadwyn/structure/versions.py, `VersionBundle._migrate_response`).
  If error shapes are part of the contract, version them deliberately.
- **Migration safety.** A `SchemaError` becomes a `500` in the lab, which is what a rolling deploy against a wrong schema looks like to a client.
  Give the migration session `lock_timeout`, which aborts a statement that waits longer than the limit for any lock, and `statement_timeout`, which aborts a statement that runs longer than the limit; both default to `0`, meaning disabled (PostgreSQL docs, "Client Connection Defaults", as of 2026-11).
  Stop on the first error and retry; the specific values are a judgment call that this lab, which runs no database, does not test.
- **Backfill as an attacker's lever.** A backfill that parses free text (`split_name`) is a parser of attacker-controlled data; bound its input and never let it raise out of a batch.
- **`410` as a signal.** A `410` for a retired version is heuristically cacheable (RFC 9110 Section 15.5.11), so an intermediary may keep serving it after a rollback of the retirement; give it explicit `Cache-Control` if reversal matters.

## The principal's view

The decision is how many compatibility problems you take on and who pays for them.
A path prefix such as `/v2` makes the cost visible and the changes large, and the Stripe post argues that large major-version jumps leave a class of users "trapped on old API versions".
Rolling dated versions make each upgrade small and push the cost into a transformation chain that your organization must keep correct, tested, and documented for as long as the oldest pinned version lives.
The trade-off is therefore: pay per change, forever, in transformation code and tests; or pay per major version, rarely, in migration pain and a long tail of stranded clients.

What I would decide:

- Make the version a first-class, declared object (name, date, description, affected resources), so the changelog, the reference docs, and the usage report are generated from the same list; Stripe calls this "declarative changes".
- Hold a hard budget on the chain: every new breaking change needs an owner, a review, and an answer to "can this be additive instead" (AIP-180).
  Stripe routes outgoing changes through a lightweight review for this reason.
- Make retirement an organizational process with an owner and a dashboard, not a date: usage per version and account, a published policy, `Deprecation` and `Sunset` headers, a `Link` with `rel="deprecation"` (RFC 9745 Section 3) pointing at the migration guide, and a person who calls the last accounts.
- Treat the schema plan as code: a plan is a list of typed steps checked by a model, and the model is validated against a simulation, as in the lab, before anyone runs it against production.
- Separate roles for the schema and the API: a column rename is never an API change, and an API field rename is never a schema change; the repository and the transformation chain are the only two places that know about each.
- Choose differently when the shape of the problem is different: for internal callers you can upgrade in lockstep, use a flag day; for a Protocol Buffers surface where field numbers carry compatibility, follow AIP-180 and avoid transformations; for event streams, version the schema and the topic instead of transforming in flight.

Where I would not copy Stripe: the transformation chain is expensive to keep right, so I would not adopt it before the API has external callers you cannot move, and I would not pin by account without a self-service upgrade path and a dry-run mode that shows an account what would change.

## Interview questions

> [!question] L5: Why does the lab roll the application fleet before running the backfill, and not after?
>
> > [!success]- Answer
> > The backfill fills the new columns for rows that exist now, and it only converges if every row written after that also fills them.
> > Deploying the dual-writing release first guarantees that new and updated rows carry both shapes, so the backfill chases a finite set.
> > In the `big_bang` plan the fleet is still `OLD`, each tick of traffic adds rows with only `name`, and the backfill never finishes.
> >
> > Follow-up: What would you monitor in production to prove the backfill is converging and not just running?

> [!question] L5: What do `Deprecation` and `Sunset` each mean, and which must come first?
>
> > [!success]- Answer
> > `Deprecation` carries the date from which the resource is deprecated, as a Structured Field Date such as `@1688169599` (RFC 9745 Section 2.1).
> > `Sunset` carries the HTTP-date at which the resource is expected to become unresponsive (RFC 8594 Section 3).
> > The `Sunset` time MUST NOT be earlier than the `Deprecation` time (RFC 9745 Section 4).
> > Both are hints and do not change behavior.
> >
> > Follow-up: What status code would you return after the sunset, and what does RFC 8594 promise about it?

> [!question] L6: Order the response and request transformations in a dated-version chain and justify it.
>
> > [!success]- Answer
> > Responses are lowered newest change first, stopping at the caller's version; requests are lifted oldest newer change first, ending at head.
> > Each change was written against the shape produced by the changes before it, so applying it in any other order feeds it a shape it never saw.
> > The lab's rename chain `a` to `b` to `c` round-trips only in that order.
> >
> > Follow-up: What breaks if two changes in the same release touch the same field, and how would you order them?

> [!question] L6: Predict the output of a backfill that races a dual write.
> The backfill reads the batch `[(1, "Ada King")]`.
> Then a dual-writing app sets `given_name` to `Grace` and `family_name` to `Hopper`.
> Then the batch is written.
> What are `name` and `given_name` after the run for `guarded=True` and `guarded=False`?
>
> > [!success]- Answer
> > `name` is `Grace Hopper` in both runs, because the dual write also updates `name`.
> > With `guarded=True` the write is skipped for a row whose `given_name` is already set, so `given_name` is `Grace`.
> > With `guarded=False` the stale `Ada` overwrites it, so `given_name` is `Ada` and the row disagrees with itself.
> > This is exactly the parametrized test `test_only_a_guarded_backfill_survives_a_concurrent_dual_write`.
> >
> > Follow-up: How would the guard change if the new column were not nullable and had a default?

> [!question] L6: A v2025 client reads `status: "closed"` and sends it back in a `PATCH` while the stored value is `suspended`; what should the server do, and why is it hard?
>
> > [!success]- Answer
> > It must leave the stored `suspended` alone, because the client did not change anything it could see.
> > The upgrade compares the incoming value to what that client was shown (`closed` for `suspended`) and drops the field on a match.
> > The difficulty is that a lossy downgrade makes the read model non-invertible, so the write path needs the current record to tell an echo from a deliberate change.
> > A client that really wants to close a suspended account loses the ability to say so at that version, which is a design cost of the change.
> >
> > Follow-up: How would you let a v2025 client deliberately close a suspended account without leaking `suspended`?

> [!question] L7+: Debug this API.
> After a deploy, v2024 clients see `"name": ""` for old customers and v2025 clients see `"given_name": null`, while newly created customers are fine.
> The fleet is on `DUAL_READ_NEW`.
> What happened, how do you confirm, and how do you recover?
>
> > [!success]- Answer
> > The read switch ran before the backfill finished, or the backfill never ran, so pre-migration rows have `NULL` in `given_name` and `family_name`.
> > `join_name(None, None)` filters falsy parts and returns an empty string, which is why v2024 sees `""` and v2025 sees `null`.
> > Confirm with a count of rows where `given_name IS NULL AND name IS NOT NULL`, and by checking that the failing ids are all older than the expand deploy.
> > Recover by rolling reads back to `DUAL_READ_OLD`, which is safe because the old column is still written and read, then finishing the guarded backfill, then switching again.
> > The plan checker flags this as `reads new columns before backfill`, and the lab's `switch_before_backfill` case fails only because the harness re-verifies pre-migration rows.
> >
> > Follow-up: What would you add to the rollout so this fails a canary and not 100 percent of traffic?

> [!question] L7+: Design the retirement process for a version that still has traffic after its `Sunset` date.
>
> > [!success]- Answer
> > Do not retire by calendar alone: gate on measured usage per account, as `accounts_still_on(state, version, since)` does.
> > Contact the named accounts, offer a dry-run that shows what changes for them, and consider a brownout (short scheduled `410` windows) before the final shutdown.
> > Keep the `Sunset` header on every response of that version from the start, and link the migration guide with a `deprecation` relation (RFC 9745 Section 3).
> > Make the retirement reversible for a defined window: a `410` is heuristically cacheable (RFC 9110 Section 15.5.11), so set explicit cache controls on it.
> > Brownouts are an operational practice I am describing, not something the lab implements.
> >
> > Follow-up: A customer with a contractual guarantee cannot move; what do you do with the transformation chain they depend on?

> [!question] L7+: Why does the checker treat a `Deploy` as live-old plus live-new, and what class of bug does that find that a final-state check does not?
>
> > [!success]- Answer
> > During a rolling deploy both releases serve traffic at once, so every intermediate pair must be valid, not only the end state.
> > `check(label, live | {step.mode})` evaluates the union, which finds a dropped column that the old release still reads, a `NOT NULL` column that the new release does not write, or a column one release reads that the other no longer writes (`skip_read_switch`).
> > A final-state check passes both mistakes because at the end only the new release exists.
> > The lab shows the failure under real interleaved traffic and not just symbolically.
> >
> > Follow-up: What extra live set does a canary or a rollback add to the checker's model?

> [!question] L7+: Argue for or against adopting Stripe-style rolling versions for a new internal-and-partner API with 20 external integrators.
>
> > [!success]- Answer
> > For: external integrators cannot be upgraded in lockstep, small dated changes keep each upgrade cheap, and generating the changelog and docs from the change list pays back (Stripe's "declarative changes").
> > Against: the transformation chain, its tests, and the usage tracking are a permanent maintenance cost, and with 20 integrators a `/v2` with a negotiated migration window may be cheaper.
> > My default is additive changes under AIP-180 first, a dated chain only once a breaking change is unavoidable and the callers cannot move, and a hard budget on how many changes the chain may hold.
> >
> > Follow-up: What metric tells you the chain has become too expensive?

## Related

Prerequisites: [[System-Design-Drill-Multi-Model-Streaming-AI-Gateway-with-TPM-Quotas]]

Next: [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]]

See also: [[API-Fundamentals]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]], [[API-Design-Review-Drill-Critiquing-and-Fixing-a-Flawed-REST-OpenAPI-Spec]], [[Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy]], [[System-Design-Drill-High-Fan-Out-Webhook-and-Event-Delivery-Platform]], [[System-Design-Drill-Ledger-and-Payment-Processing-API-with-Idempotency-and-Webhooks]]

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_system_design_drill_ten_year_api_versioning_and_zero_downtime_schema_evolution_engine.py`

## Further reading

- RFC 9745, The Deprecation HTTP Response Header Field: the `Deprecation` date syntax, the `Sunset` ordering rule, and the `deprecation` link relation.
- RFC 8594, The Sunset HTTP Header Field: the retirement timestamp and why it is only a hint.
- RFC 9110, HTTP Semantics, Section 12.5.5 (`Vary`) and Section 15.5.11 (`410 Gone`): what a version-selecting header does to caches and what a retired version should answer.
- RFC 9111, HTTP Caching, Section 4.1: the cache-key rules that decide whether `Vary: Api-Version` protects you.
- Stripe, "APIs as infrastructure: future-proofing Stripe with versioning": the version change module design this note's chain is modeled on.
- Stripe, "Online migrations at scale": the four-phase dual-write pattern and the Scientist-based verification of read and write paths.
- Martin Fowler, "Parallel Change": the general expand and contract pattern and its three phases.
- GitLab Migration Style Guide: the operational rules for no-downtime migrations, timing limits, and background migrations.
- PostgreSQL documentation, `ALTER TABLE`: lock levels, table rewrites, `NOT VALID`, and `VALIDATE CONSTRAINT`.
- RFC 9113 Section 8.2 and RFC 9114 Section 4.2: HTTP/2 and HTTP/3 field names are lowercase on the wire, which is why the version selector reads the same on every HTTP version.
- ASGI HTTP connection scope specification: what an ASGI server must hand the application (header names, duplicates, removed pseudo-headers).
- PostgreSQL documentation, `CREATE INDEX`: `CONCURRENTLY`, its two scans, and the `INVALID` index it leaves on failure.
- Google AIP-180 and AIP-185: what counts as a backwards-compatible change and the major-version-only versioning policy.
