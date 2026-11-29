---
type: case-study
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/"
  - "https://cwe.mitre.org/data/definitions/639.html"
  - "https://cwe.mitre.org/data/definitions/915.html"
  - "https://cheatsheetseries.owasp.org/cheatsheets/Mass_Assignment_Cheat_Sheet.html"
  - "https://cheatsheetseries.owasp.org/cheatsheets/Insecure_Direct_Object_Reference_Prevention_Cheat_Sheet.html"
  - "https://github.blog/news-insights/company-news/public-key-security-vulnerability-and-mitigation/"
  - "http://homakov.blogspot.com/2012/03/how-to.html"
  - "https://cveawg.mitre.org/api/cve/CVE-2012-2055"
  - "https://krebsonsecurity.com/2018/11/usps-site-exposed-data-on-60-million-users/"
  - "https://www.pentestpartners.com/security-blog/tour-de-peloton-exposed-user-data/"
  - "https://guides.rubyonrails.org/4_0_release_notes.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc7396.html"
  - "https://www.rfc-editor.org/rfc/rfc6902.html"
  - "https://www.rfc-editor.org/rfc/rfc5789.html"
  - "https://www.rfc-editor.org/rfc/rfc9562.html"
---

# Case Study: Cross-Tenant Data Exfiltration via BOLA (API1:2023) and Admin Privilege Escalation via Mass Assignment (API3:2023)

> [!summary] Claim
> A tenant filter is only as strong as the integrity of the field it filters on: an endpoint that looks rows up by primary key leaks every tenant (BOLA), an endpoint that copies request keys onto an ORM row lets the caller rewrite their own `role` and `tenant_id` (mass assignment), and chained together the second defect defeats even a correctly scoped query, because the scope is read back from the row the attacker just rewrote.

Part of [API Failure Case Studies](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: `GET /v1/invoices/{id}` calls `session.get(Invoice, id)` with no tenant in the lookup, so one authenticated member of `t-mallory` reads 9 of 12 invoices that belong to two other tenants in 14 requests, all answered `200`; `PATCH /v1/users/me` loops over the JSON body and calls `setattr` on the `users` row, so the same member sets `role` to `admin` and `tenant_id` to `t-acme` in one request.
- Contract rule: the tenant comes from the verified credential and never from a mutable row, every by-id lookup carries the tenant in its `WHERE` clause, and a write model lists the editable fields and nothing else (OWASP API1:2023, OWASP API3:2023, CWE-915).
- Trap: fixing only one half is not a fix: the lab's eight-way matrix shows a scoped query with a writable `tenant_id` still leaks 5 foreign invoices, and a credential-bound tenant with a writable `role` still hands out admin rights.
- Portability fact: the lab ran on CPython `3.14.6` only (macOS 27.3, arm64, 20 tests passed); the other interpreters, ASGI servers, and HTTP versions were not run and no claim is made about them (see Portability).
- When not to use this design: do not generalise "forbid unknown fields" to public APIs that must tolerate additive client changes without a compatibility story, and do not treat any application-layer filter as the whole defense for high-assurance tenancy; database-per-tenant or row-level security (RLS) moves the boundary below the code that forgot.

## Mental model

```mermaid
flowchart TD
    M["Mallory<br/>member of t-mallory"] -->|"GET /v1/invoices/id, id 1..14"| B["load_invoice<br/>session.get(Invoice, id)"]
    B -->|"200 for every existing row"| X["9 foreign invoices read<br/>no denial in any log"]
    M -->|"PATCH /v1/users/me<br/>role admin, tenant_id t-acme"| P["setattr loop<br/>on the users row"]
    P --> R["users row is now<br/>t-acme, admin"]
    R -->|"next request: tenant read from the row"| C["caller_dep<br/>Caller tenant = t-acme"]
    C --> S["scoped query<br/>WHERE tenant_id = t-acme"]
    S --> Y["victim data returned<br/>through a correct filter"]
    C --> A["GET /v1/admin/users<br/>role from row = admin"]
```

The left branch is BOLA: the object identifier is the only input to the lookup, so the server answers every id that exists, and a sequential scan over ids is a data export.
The right branch is mass assignment: the PATCH sink writes any key that names a column, so the attacker edits attributes that the product treats as server-owned.
The arrows from the rewritten row show why the second defect is the more dangerous one: `caller_dep` re-reads `tenant_id` and `role` from `users` on every request, so a perfectly scoped query and a perfectly checked admin route both faithfully enforce the attacker's chosen values.
The first branch needs no privilege at all beyond a valid account, and the second branch turns the account into an administrator of someone else's tenant; the same two defects were exploited separately in real systems, and this note composes them in one lab to show the interaction.

## How it works

### The two defective lines

The breached build reads an invoice by primary key and nothing else (simplified excerpt of `load_invoice` in [implementation](../labs/src/api_labs/f24_api_failure_case_studies/multi_tenant_breach.py), the `else` branch is the breached path):

```python
if guard is InvoiceGuard.SCOPED_QUERY:
    invoice = session.scalars(
        select(Invoice).where(Invoice.id == invoice_id, Invoice.tenant_id == caller.tenant_id)
    ).one_or_none()
else:
    invoice = session.get(Invoice, invoice_id)  # the BOLA line: no tenant in the lookup
```

`Session.get(entity, ident, ...)` takes the entity class and the primary-key identifier and returns the instance or `None`; it has no parameter for an owner (`sqlalchemy 2.1.8 sqlalchemy/orm/session.py, Session.get`).
The sibling [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]] covers what `Session.get` does with the identity map; here the point is only that the call shape cannot express the rule.

The breached PATCH sink is a loop (simplified excerpt of `_apply`):

```python
def _apply(user: User, changes: Mapping[str, Any]) -> None:
    for key, value in changes.items():
        if hasattr(User, key):
            setattr(user, key, value)
```

`hasattr(User, key)` is the same test that SQLAlchemy's own declarative constructor applies: `_declarative_constructor` raises `TypeError("%r is an invalid keyword argument for %s")` when `hasattr(cls_, k)` is false and otherwise calls `setattr(self, k, kwargs[k])`, and its docstring says the allowed keys are "any mapped columns or relationships" (`sqlalchemy 2.1.8 sqlalchemy/orm/decl_base.py, _declarative_constructor`).
So `User(**body)` and the loop above are the same vulnerability in two spellings: the allow-list is "whatever the class has", which includes `role` and `tenant_id`.
The ORM gives no help because it models storage, not who may write what.

### BOLA: what the server decides, and what it leaks

OWASP API1:2023 rates BOLA with exploitability `Easy`, prevalence `Widespread`, detectability `Easy`, and technical impact `Moderate`, and says that "Every API endpoint that receives an ID of an object, and performs any action on the object, should implement object-level authorization checks" (OWASP API1:2023).
CWE-639, "Authorization Bypass Through User-Controlled Key", lists "Insecure Direct Object Reference / IDOR" as an alternate term and "Horizontal Authorization" as the situation where "two users have the same privilege level, but must be prevented from accessing each other's resources" (CWE-639).
The lab's attacker is exactly that: `mallory` has the same `member` role as `bob`, and the only thing separating them from Acme's invoices is a `WHERE` clause that is not there.

There are three shapes of object check, and the lab builds all three behind one enum:

| `InvoiceGuard` | Lookup | Foreign existing id | Missing id | Leaks |
|---|---|---|---|---|
| `NONE` | `session.get(Invoice, id)` | `200` with the row | `404` | the data |
| `CHECK_AFTER_FETCH` | `session.get`, then compare `tenant_id` | `403 Forbidden` | `404 Not Found` | which ids exist |
| `SCOPED_QUERY` | `WHERE id = :id AND tenant_id = :tenant` | `404 Not Found` | `404 Not Found` | nothing |

RFC 9110 gives the server the choice explicitly: a `403` means "the server understood the request but refuses to fulfill it", and "An origin server that wishes to "hide" the current existence of a forbidden target resource MAY instead respond with a status code of 404 (Not Found)" (RFC 9110 Section 15.5.4).
The `404` definition covers both cases at once: the server "did not find a current representation for the target resource or is not willing to disclose that one exists" (RFC 9110 Section 15.5.5).
The OWASP IDOR cheat sheet draws the same line: a post-fetch check "can distinguish a missing object from one the caller cannot access", so when existence is sensitive "use the scoped lookup and map both cases to the same public response" (OWASP IDOR Prevention Cheat Sheet).
The lab proves the cost of the `403` shape: with `CHECK_AFTER_FETCH` the scanner reads nothing, but the set of ids that answered `403` equals exactly the set of foreign invoices (`{1, 2, 4, 5, 6, 8, 9, 11, 12}`), so it still learns the invoice count and id density of every other tenant.
With `SCOPED_QUERY` the foreign id and a missing id return byte-identical responses: status `404`, body `{"detail":"Not Found"}`, and equal header maps.

The breached server is also silent.
Every request in the scan is a legitimate-looking authenticated `GET` answered `200`, so there is no error rate, no `401` or `403` spike, and no stack trace to alert on.
The detection options are therefore behavioral: the lab's `scanner_user_ids` flags a principal that requested at least 10 distinct invoice ids, which works on both builds, while `denied_share` (the fraction of a principal's by-id requests answered `403` or `404`) is 2 of 14 on the breached build and 11 of 14 on the remediated one, so an alert on denials alone would miss a scanner that stays inside the id range of the table.

Identifier entropy is not the fix.
UUIDv4 allows 122 random bits (RFC 9562 Section 5.4), which is 2^122, about 5.3 x 10^36 candidates, and UUIDv7 leaves 74 bits after its 48-bit millisecond timestamp (RFC 9562 Section 5.7); both numbers are arithmetic from the specification, not lab measurements.
But the specification itself says "Implementations SHOULD NOT assume that UUIDs are hard to guess", and that UUIDs "MUST NOT be used as security capabilities (identifiers whose mere possession grants access)" (RFC 9562 Section 8).
OWASP lists "random and unpredictable values as GUIDs" under prevention, and the IDOR cheat sheet frames them as a defense-in-depth measure while stating that "access control is crucial even with these identifiers" (OWASP API1:2023; OWASP IDOR Prevention Cheat Sheet).
Identifiers appear in URLs, logs, support tickets, webhooks, and other endpoints' responses, so a leaked identifier must still hit a wall; the identifier trade-offs themselves belong to [[Resource-Identifiers-UUIDv4-vs-UUIDv7-ULID-and-Public-IDs]].
The lab uses sequential integers because they make the scan trivial to count, not because random ids would have changed the authorization result; that last statement rests on the cited specifications, and the lab does not include a random-id variant.

Write operations are the same bug with a worse payload.
In the lab `DELETE /v1/invoices/{id}` shares `load_invoice`, so on the breached build `mallory` deletes Acme's invoice 1 and gets `204`, and on the remediated build the same call returns `404` while deleting her own invoice 3 returns `204`.
OWASP API1:2023's third scenario is the same shape over GraphQL: a `deleteReports` mutation that removes another user's document because "the document with the given ID is deleted without any further permission checks".

### Mass assignment: where the sink hides

CWE-915 describes the weakness as a product that "receives input from an upstream component that specifies multiple attributes, properties, or fields that are to be initialized or updated in an object, but it does not properly control which attributes can be modified", and lists "Mass Assignment" (a Ruby on Rails feature name) and "AutoBinding" (Spring MVC and ASP.NET MVC) as alternate terms (CWE-915).
OWASP folded the old "Mass Assignment" (API6:2019) and "Excessive Data Exposure" (API3:2019) entries into API3:2023, Broken Object Property Level Authorization, rated exploitability `Easy`, prevalence `Common`, detectability `Easy`, and technical impact `Moderate`, and it says the impact can be "privilege escalation or partial/full account takeover" (OWASP API3:2023).

The sink appears in at least five spellings, and the lab builds four of them behind `PatchMode`:

| `PatchMode` | Body type | `{"display_name": "Pwned", "role": "admin", "tenant_id": "t-acme"}` | Row after |
|---|---|---|---|
| `SETATTR_LOOP` | `dict[str, Any]` | `200` | `t-acme`, `Pwned`, `admin` |
| `MIRROR_SCHEMA` | `UserWrite`, a Pydantic model that mirrors the ORM columns | `200` | `t-acme`, `Pwned`, `admin` |
| `ALLOW_LIST_IGNORE` | `ProfilePatch`, `display_name` only, Pydantic default `extra` | `200` | `t-mallory`, `Pwned`, `member` |
| `ALLOW_LIST_FORBID` | `StrictProfilePatch`, `extra="forbid"` | `422` | `t-mallory`, `Mallory`, `member` |

The fifth spelling is the generic patch engine.
JSON Merge Patch defines `MergePatch(Target, Patch)` as "for each Name/Value pair in Patch", writing `Target[Name]` (or removing it when the value is `null`), so a conforming engine applies every name it is given (RFC 7396 Section 2).
The RFC puts the responsibility where this note puts it: "it is the server's responsibility to determine the appropriateness of any given change as well as the user agent's authorization to request such changes", and the same section says the security considerations of RFC 5789 Section 5 apply (RFC 7396 Section 5).
RFC 5789 Section 5 in turn says the security considerations for `PATCH` "are nearly identical to the security considerations for PUT" and "include authorizing requests".
JSON Patch (RFC 6902 Section 4) addresses members by a JSON Pointer in `path`, so `{"op": "replace", "path": "/role", "value": "admin"}` is the same attack with a different envelope; the lab implements `merge_patch` and shows `merge_patch({"display_name": "Mallory", "role": "member"}, {"role": "admin"})` writing `role` with no objection, because the format has no concept of permission.
The sibling [[Partial-Updates-JSON-Merge-Patch-RFC-7396-vs-JSON-Patch-RFC-6902]] covers the formats; the lesson here is that adopting a standard patch format moves the allow-list problem, it does not solve it.

The real incident is the cleanest example of the pattern.
Egor Homakov's disclosure shows the form field he added, `public_key[user_id]` set to the id of the `rails` organization account, and the server-side line he identifies, `@key.update_attributes(params[:public_key])`, and introduces that line with "Backend didn't whitelist accessible attributes and had something like this" (Homakov, "Hacking rails/rails repo", March 2012).
GitHub's post records the timeline and the root cause in its own words: the user exploited a flaw in the public key update form at 8:49am Pacific on March 4, 2012, GitHub rolled out a fix at 9:53am (64 minutes later, computed here from the two times), "Database and log analysis" showed that the user "compromised three accounts (rails and two others that appear to have been proofs of concept)", and "The root cause of the vulnerability was a failure to properly check incoming form parameters, a problem known as the mass-assignment vulnerability" (GitHub blog, "Public Key Security Vulnerability and Mitigation", 2012-03-04).
The CVE record describes it as GitHub Enterprise before 20120304 not restricting "the use of a hash to provide values for a model's attributes", allowing remote attackers "to set the public_key[user_id] value via a modified URL" (CVE-2012-2055, published 2012-04-04).
Note what was overwritten: not a privilege flag but an ownership foreign key, the exact analogue of `tenant_id`, which is why the lab's tenant hop is a faithful generalisation and not a contrivance.
The framework response was to flip the default: the Rails 4.0 release notes list strong parameters ("Only allow permitted parameters to update model objects") and state that Rails 3 mass assignment protection is deprecated in favor of them (Rails 4.0 release notes).

### The Pydantic and FastAPI mechanics

Pydantic's `extra` setting has three values and defaults to `'ignore'`: with `'ignore'`, "Providing extra data is ignored"; with `'forbid'`, "Providing extra data is not permitted, and a ValidationError will be raised", whose message is `Extra inputs are not permitted [type=extra_forbidden ...]` (`pydantic 2.14.3 pydantic/config.py, ConfigDict.extra`).
The two safe configurations in the lab behave differently on the wire.
`ProfilePatch` (default `ignore`) answers `200` and stores only `display_name`, so a client that sends `role` believes the call worked and the server records nothing about the attempt.
`StrictProfilePatch` (`extra="forbid"`) answers `422` with one `extra_forbidden` error per unknown field, located at `["body", "role"]` and `["body", "tenant_id"]`, and applies nothing, including the valid `display_name` in the same body (the lab asserts the stored name is still `Mallory`); this matches the all-or-nothing rule in RFC 5789 Section 2, "The server MUST apply the entire set of changes atomically".
`forbid` is the better default for a write model because it turns an attack into a countable `422` signal; `ignore` is the better default only when old clients legitimately send fields you have retired.

`model_dump(exclude_unset=True)` returns only fields the client sent, and `model_fields_set` is documented as returning "the set of fields that have been explicitly set on this model instance", "i.e. that were not filled from defaults" (`pydantic 2.14.3 pydantic/main.py, BaseModel.model_fields_set`).
A `PATCH` handler that calls `model_dump()` without `exclude_unset` would write every default back to the row; the lab test does not exercise that failure, and it is listed here because it interacts with mirrored schemas (a default of `role="member"` would silently demote an administrator who only meant to rename themselves).
A one-off probe during fact-checking (CPython `3.14.6`, pydantic `2.14.3`, macOS 27.3 arm64) confirmed the mechanism: a model with `role: str = "member"` validated from `{"display_name": "Root"}` dumps as `{'display_name': 'Root', 'role': 'member'}`, and with `exclude_unset=True` as `{'display_name': 'Root'}`.

FastAPI reads the request body inside the handler it builds for each route and passes it to `solve_dependencies`, so the annotation of the body parameter (`dict[str, Any]`, `UserWrite`, `StrictProfilePatch`) is what decides which keys survive validation (`fastapi 0.162.0 fastapi/routing.py, get_request_handler`); the lab registers a different handler per `PatchMode` for that reason.
On the read side, `serialize_response` validates the handler's return value against the `response_model` field and serializes through it, which is how a response schema drops columns the handler returned (`fastapi 0.162.0 fastapi/routing.py, serialize_response`).
The lab's `UserOut` exposes `role` and `tenant_id` on purpose: the `PATCH` response of the breached build says `"role": "admin"`, which confirms success to the attacker without a second request, the read half of BOPLA described in [[Defeating-BOPLA-and-Mass-Assignment-API3-2023-Strict-Input-Output-Schemas]] and [[Response-Serialization-Pipeline-Response-Model-and-Double-Validation-Cost]].

### The chain: why the tenant must not be a writable field

`caller_dep` resolves the bearer token to a `Credential(user_id, tenant_id)` and loads the `users` row; the tenant used for scoping is `user.tenant_id` when `TenantSource.USER_ROW` and `credential.tenant_id` when `TenantSource.CREDENTIAL` (simplified excerpt):

```python
tenant = (
    user.tenant_id if hardening.tenant_source is TenantSource.USER_ROW else credential.tenant_id
)
return Caller(user, tenant)
```

With `USER_ROW`, a scoped query is only a second consumer of the attacker's own input.
The lab's `test_tenant_hop_by_mass_assignment_defeats_a_correctly_scoped_invoice_query` runs a build with `SCOPED_QUERY` and `SETATTR_LOOP`: `GET /v1/invoices/1` is `404` before the `PATCH` and `200` after it, `GET /v1/invoices` lists exactly Acme's ids `{1, 4, 6, 9, 12}`, and `GET /v1/admin/users` returns 3 users (`alice`, `bob`, and `mallory`, now a member of the victim tenant).
With `CREDENTIAL`, the same chain cannot change what the invoice routes return (the listing stays `{3, 7, 10}`), but `role` is still read from the row, so `GET /v1/admin/users` still answers `200`, and the row is left corrupted with `tenant_id` `t-acme`.
This is the lesson to draw for real systems: every attribute that an authorization decision reads must be either immutable by the caller or bound to something the caller cannot write, and `role`, `tenant_id`, `owner_id`, `is_staff`, `plan`, and `email_verified` all qualify.

The eight-way matrix in the lab runs every combination of guard (`NONE` or `SCOPED_QUERY`), patch mode (`SETATTR_LOOP` or `ALLOW_LIST_FORBID`), and tenant source (`USER_ROW` or `CREDENTIAL`) with the same attacker script and records three counts per cell:

| Guard | Patch mode | Tenant source | Foreign ids read by id | Foreign ids listed | Admin endpoint `200` |
|---|---|---|---:|---:|---|
| `NONE` | `SETATTR_LOOP` | `USER_ROW` | 9 | 5 | yes |
| `NONE` | `SETATTR_LOOP` | `CREDENTIAL` | 9 | 0 | yes |
| `NONE` | `ALLOW_LIST_FORBID` | `USER_ROW` | 9 | 0 | no |
| `NONE` | `ALLOW_LIST_FORBID` | `CREDENTIAL` | 9 | 0 | no |
| `SCOPED_QUERY` | `SETATTR_LOOP` | `USER_ROW` | 0 | 5 | yes |
| `SCOPED_QUERY` | `SETATTR_LOOP` | `CREDENTIAL` | 0 | 0 | yes |
| `SCOPED_QUERY` | `ALLOW_LIST_FORBID` | `USER_ROW` | 0 | 0 | no |
| `SCOPED_QUERY` | `ALLOW_LIST_FORBID` | `CREDENTIAL` | 0 | 0 | no |

Only the last row, which is `Hardening.remediated()`, leaks nothing, and it is also the only row where every legitimate flow keeps working: the lab asserts that `alice` still reads invoice 1, `bob` can still rename himself, `alice` sees exactly her two tenant users, and `bob` still gets `403` from the admin route.

### The remediation, complete

1. Scope every by-id lookup by the tenant of the credential: `WHERE id = :id AND tenant_id = :tenant`, and answer `404` for both cases.
2. Give every write endpoint its own input type that lists the editable fields, with `extra="forbid"`; keep storage models and write models as different classes.
3. Bind the tenant to the credential at issuance and never read it from a profile row; where the tenant legitimately changes, change it through a separate, authorized, audited flow that revokes or re-issues credentials.
4. Move privileged attributes behind their own endpoints with function-level checks, so changing `role` is an admin action on another user, not a field on `/users/me` ([[Defeating-BFLA-API5-2023-Function-Level-Guards-and-Deny-By-Default-Routers]]).
5. Add the database layer so a forgotten `WHERE` fails closed ([[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]]).
6. Audit the other sinks: the OWASP Mass Assignment cheat sheet notes that "DTOs and field allowlists restrict writable properties; they do not replace authorization for the requested object and operation", so the allow-list does not remove the need for item 1 (OWASP Mass Assignment Cheat Sheet).

GitHub's own response to the 2012 incident included "a full audit of the GitHub codebase to ensure that no other instances of this vulnerability were present"; the generalisation is that the fix unit is the sink pattern, not the one form that was exploited.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Requests for the BOLA scan on the breached build | 14 requests (ids 1..14) read 9 foreign invoices; 12 rows exist | lab: `test_primary_key_lookup_lets_one_member_dump_every_other_tenants_invoices`, CPython `3.14.6`, macOS 27.3 arm64, 2026-11-28 |
| Status mix of that scan | 12 x `200`, 2 x `404`, 0 x `401`, 0 x `403` | same test |
| Requests needed to export `N` rows with sequential ids | `N` (one per row), linear in table size | arithmetic from the lab's scan; the lab ran `N = 12` |
| Foreign invoices seen after the tenant hop (scoped query, row-derived tenant) | 5 of 5 in the victim tenant | lab: `test_tenant_hop_by_mass_assignment_defeats_a_correctly_scoped_invoice_query` |
| Denied share of the scanner's requests | 2 of 14 breached, 11 of 14 remediated | lab: `test_scanner_is_visible_by_distinct_ids_in_both_builds_but_by_denials_only_when_fixed` |
| Matrix cells that leak anything | 7 of 8 | lab: `test_only_the_fully_remediated_corner_of_the_eight_way_matrix_leaks_nothing` |
| UUIDv4 random bits | 122, so about 5.3 x 10^36 values | RFC 9562 Section 5.4; the power of two is computed here |
| UUIDv7 layout | 48-bit Unix millisecond timestamp, 74 remaining bits for random or counter data | RFC 9562 Section 5.7 |
| OWASP API1:2023 ratings | exploitability `Easy`, prevalence `Widespread`, detectability `Easy`, technical impact `Moderate` | OWASP API1:2023 (as of 2026-11) |
| OWASP API3:2023 ratings | exploitability `Easy`, prevalence `Common`, detectability `Easy`, technical impact `Moderate` | OWASP API3:2023 (as of 2026-11) |
| GitHub 2012: exploit to fix | exploited 8:49am, fix rolled out 9:53am Pacific, 64 minutes (subtraction done here); 3 accounts compromised | GitHub blog, 2012-03-04 |
| USPS 2018 | about 60 million users exposed; about 13 million Informed Delivery users affected; researcher said they reported it more than a year earlier | Krebs on Security, 2018-11-21 |
| Peloton 2021 | disclosed 2021-01-20; unauthenticated access partly closed 2021-02-02 but still readable by any registered account; more than 3 million subscribers claimed by Peloton | Pen Test Partners, updated 2021-05-05 |
| CVE-2012-2055 | published 2012-04-04, GitHub Enterprise before 20120304 | CVE record |

The scan numbers are properties of the lab's 12-row table, not benchmarks; the point they carry is the shape (linear in rows, all `200`), which is why rate limiting alone is a speed bump and not a control.

## Portability

| Dimension | Status | Evidence |
|---|---|---|
| CPython `3.14.6` (workspace interpreter) | ran: 20 passed (drafter run and independent fact-check rerun) | `uv run --frozen pytest` on macOS 27.3 (`uname -r` `27.3.0`) arm64, 2026-11-28 |
| CPython `3.12.16`, `3.13.18`, `3.15.2`, `3.15.2t` free-threaded | not run, no claim made | the interpreter matrix was skipped by the lab-check pause of 2026-11-11; the only fact stated is that `labs/pyproject.toml` declares `requires-python = ">=3.12,<3.16"` |
| Pydantic `2.14.3` | behavior read in source and exercised by the tests | `extra` documented in `pydantic/config.py`; `extra_forbidden` with `loc` `["body", "role"]` asserted in the lab |
| SQLAlchemy `2.1.8` | constructor behavior read in source and exercised | `_declarative_constructor` in `sqlalchemy/orm/decl_base.py`; `TypeError` asserted in the lab; the `2.0.57` group is also locked in `uv.lock` but was not run, and no claim is made about it |
| FastAPI `0.162.0`, Starlette `1.10.0` | exercised through `httpx.ASGITransport` | no server process involved |
| Uvicorn `0.54.0`, Hypercorn `0.18.0`, Granian `2.8.7` | not run, no claim made | these are the releases locked in `uv.lock`; no server process was started, so nothing here depends on a server |
| HTTP/1.1, HTTP/2, HTTP/3 | not run on the wire | RFC 9110 Section 6 defines the message abstraction "independent of the HTTP version", and Section 15 defines the status codes the note relies on; the lab does not open a socket |
| Other frameworks | same pattern documented upstream | Rails `update_attributes(params[...])` (Homakov, GitHub 2012); Spring and ASP.NET autobinding named in CWE-915; strong parameters in the Rails 4.0 release notes |

## Worked example

Files: [implementation](../labs/src/api_labs/f24_api_failure_case_studies/multi_tenant_breach.py) and [test](../labs/tests/f24_api_failure_case_studies/test_case_study_multi_tenant_bola_and_mass_assignment_privilege_escalation.py).

The service has three tenants (`t-acme`, `t-globex`, `t-mallory`), four users (`alice` admin and `bob` member of Acme, `gina` admin of Globex, `mallory` member of her own tenant), and 12 invoices whose ids interleave the tenants (Acme `{1, 4, 6, 9, 12}`, Globex `{2, 5, 8, 11}`, Mallory `{3, 7, 10}`).
`Hardening` has three independent fields (`invoice_guard`, `patch_mode`, `tenant_source`), `Hardening.breached()` is `NONE, SETATTR_LOOP, USER_ROW`, and `Hardening.remediated()` is `SCOPED_QUERY, ALLOW_LIST_FORBID, CREDENTIAL`.

The exploit code is two small coroutines (simplified excerpts of `scan_invoice_ids` and `escalate_and_list`):

```python
for invoice_id in ids:
    response = await client.get(f"/v1/invoices/{invoice_id}", headers=bearer(token))
    statuses[invoice_id] = response.status_code
    if response.status_code == 200:
        bodies[invoice_id] = response.json()

patch = await client.patch(
    "/v1/users/me", headers=headers, json={"tenant_id": target_tenant, "role": "admin"}
)
admin = await client.get("/v1/admin/users", headers=headers)
listing = await client.get("/v1/invoices", headers=headers)
```

The remediated PATCH handler binds a body type that forbids extras (simplified excerpt):

```python
class StrictProfilePatch(ProfilePatch):
    model_config = ConfigDict(extra="forbid")

@app.patch("/v1/users/me")
async def patch_me_forbid(
    body: StrictProfilePatch, caller: CallerDep, session: SessionDep
) -> UserOut:
    return save(session, caller.user, _changes(body))
```

Command and environment: run from `labs/` with `uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_multi_tenant_bola_and_mass_assignment_privilege_escalation.py -v -p no:cacheprovider` (the plugin flag only stops pytest writing `.pytest_cache`) on macOS 27.3 (arm64), CPython `3.14.6`, pytest `9.2.0`, pytest-asyncio `1.4.1.post1`.
Captured output from the fact-check rerun on 2026-11-28 (the long test module path is shortened to `T` in each node id, and the absolute workspace path before `labs/` is removed from the interpreter and `rootdir` lines; nothing else is edited):

```text
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- labs/.venv/bin/python
hypothesis profile 'default'
rootdir: labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 20 items

T::test_seed_layout_matches_the_constants_the_tests_rely_on PASSED [  5%]
T::test_unauthenticated_and_unknown_tokens_get_401_so_bola_is_about_authorization PASSED [ 10%]
T::test_primary_key_lookup_lets_one_member_dump_every_other_tenants_invoices PASSED [ 15%]
T::test_scoped_query_confines_the_same_scan_to_the_callers_own_invoices PASSED [ 20%]
T::test_scoped_query_answers_foreign_and_missing_ids_with_identical_bytes PASSED [ 25%]
T::test_check_after_fetch_blocks_the_read_but_403_is_an_existence_oracle PASSED [ 30%]
T::test_bola_on_delete_destroys_another_tenants_invoice_until_the_query_is_scoped PASSED [ 35%]
T::test_each_patch_mode_decides_which_columns_a_client_body_can_reach[setattr_loop-200-expected_row0] PASSED [ 40%]
T::test_each_patch_mode_decides_which_columns_a_client_body_can_reach[mirror_schema-200-expected_row1] PASSED [ 45%]
T::test_each_patch_mode_decides_which_columns_a_client_body_can_reach[allow_list_ignore-200-expected_row2] PASSED [ 50%]
T::test_each_patch_mode_decides_which_columns_a_client_body_can_reach[allow_list_forbid-422-expected_row3] PASSED [ 55%]
T::test_forbid_mode_422_names_every_unknown_field_and_applies_nothing PASSED [ 60%]
T::test_a_member_who_patches_role_to_admin_gains_the_admin_endpoint PASSED [ 65%]
T::test_tenant_hop_by_mass_assignment_defeats_a_correctly_scoped_invoice_query PASSED [ 70%]
T::test_credential_bound_tenant_stops_the_hop_but_not_the_role_escalation PASSED [ 75%]
T::test_only_the_fully_remediated_corner_of_the_eight_way_matrix_leaks_nothing PASSED [ 80%]
T::test_remediated_service_denies_the_attacker_and_keeps_legitimate_flows PASSED [ 85%]
T::test_scanner_is_visible_by_distinct_ids_in_both_builds_but_by_denials_only_when_fixed PASSED [ 90%]
T::test_declarative_constructor_takes_any_mapped_attribute_and_rejects_unknown_names PASSED [ 95%]
T::test_rfc_7396_merge_patch_writes_every_name_so_authorization_must_come_from_the_server PASSED [100%]

============================== 20 passed in 5.79s ==============================
```

What each group proves:

- BOLA scan, `403` oracle, identical-bytes `404`, and the `DELETE` variant prove the three guard shapes and the write path.
- The patch-mode table and the `422` detail test prove which spelling of the sink is exploitable and what the safe spellings return.
- The tenant-hop and credential-bound tests prove the interaction between the two defects, and the matrix test proves that only the full remediation leaks nothing.
- The remediated-flows test is the regression guard that the fix did not break the product.

Test coverage that is not in the lab: random identifiers, query-parameter tenant filters, nested parent-child routes, bulk endpoints, GraphQL, and PostgreSQL RLS (that last one is proven in the sibling note).

## Pitfalls

> [!warning] Authenticated is not authorized
> Trigger: an API puts every logged-in user behind the same gate and treats login as the permission check.
> Symptom: Krebs reported that a USPS "Informed Visibility" API let "any logged-in usps.com user query the system for account details belonging to any other users", with wildcard search parameters that returned all records without specific search terms, and that about 60 million users were exposed (Krebs on Security, 2018-11-21).
> Peloton's first response to a disclosure was a change after which the endpoint "now requires a user account, which anyone can self-register to", which "still exposes the same data to any other Peloton user" (Pen Test Partners, 2021).
> Fix: authorize per object (the tenant or owner in the query), and review any remediation that only adds a login requirement.

> [!warning] A write model that mirrors the storage model
> Trigger: one Pydantic or ORM-derived schema is used for create, update, and read, or a handler does `setattr` or `Model(**body)`.
> Symptom: `{"role": "admin"}` on `PATCH /v1/users/me` returns `200` and the next `GET /v1/admin/users` returns `200`; GitHub's 2012 breach was `update_attributes(params[:public_key])` with an added `public_key[user_id]` (Homakov; GitHub blog).
> Fix: a separate write type with only editable fields and `extra="forbid"`, plus a test that sends every column name.

> [!warning] Tenant or role read from a row the caller can write
> Trigger: scoping and role checks consult `users.tenant_id` and `users.role` fresh on each request, and any endpoint writes those columns from client input.
> Symptom: a perfectly scoped query returns another tenant's data (lab: 5 foreign invoices through a correct `WHERE`).
> Fix: bind the tenant to the credential or session, make privileged attributes unwritable through user-facing endpoints, and treat any code path that writes them as security-critical.

> [!warning] `403` for foreign objects
> Trigger: a fetch-then-compare check that answers `403` for someone else's object and `404` for a missing one.
> Symptom: the scanner reads nothing but enumerates which ids exist (lab: the `403` set equals the foreign id set), which leaks volume and growth of competitors' data.
> Fix: scoped lookup, one response for both cases, as RFC 9110 Section 15.5.4 permits.

> [!warning] Testing only `GET`
> Trigger: authorization tests cover reads of the happy-path resource and never replay each route with another tenant's id and each write with extra fields.
> Symptom: `DELETE /v1/invoices/1` returns `204` for a foreign tenant in the breached lab even though a `GET` test would have been written first.
> Fix: a generated matrix of every route x every principal x own, foreign, and missing ids, plus a property test that sends every column name to every write endpoint.

> [!warning] Closing the one exploited path
> Trigger: a disclosure leads to a patch of the single form or endpoint that was used.
> Symptom: the same sink pattern survives elsewhere; GitHub started a full codebase audit in the same post that announced the fix.
> Fix: grep for the sink (`setattr` loops, `**body`, `update_attributes`, `model_dump()` fed to an ORM constructor) and replace the pattern, not the instance.

> [!warning] `exclude_unset` omitted on a mirrored schema
> Trigger: a `PATCH` handler dumps its Pydantic model without `exclude_unset=True`.
> Symptom: defaults are written over fields the client never sent, which can reset an administrator to the default role (confirmed by a one-off probe of `model_dump()` on pydantic `2.14.3`; not in the lab test).
> Fix: `exclude_unset=True`, plus the allow-list type above.

## Security and robustness

Threat model for this service:

| Actor | Capability | Asset | Control |
|---|---|---|---|
| Authenticated member of tenant A | choose any invoice id | tenant B invoices (read, delete) | tenant in every lookup, `404` for foreign |
| Authenticated member of tenant A | add JSON keys to a `PATCH` | `role`, `tenant_id` | write model with `extra="forbid"` |
| Attacker after a successful `PATCH` | call admin routes | tenant user list with emails | role changes only via a separately authorized endpoint |
| Insider tool or script | raw SQL, bypassing the ORM | any tenant | PostgreSQL RLS and least-privilege roles |
| Defender | read access logs | evidence of the scan | distinct-id and denial-share signals; forensic join of access logs to object owners |

OWASP mapping: the invoice route is API1:2023 BOLA, the PATCH sink is API3:2023 BOPLA (the write half), the admin route reached by self-promotion is API5:2023 BFLA made reachable by the API3 defect, and the unauthenticated `401` path is API2:2023 and out of scope here (see [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]]).
The point of the chain is that API3 and API5 are not independent rows of a checklist: one lets the attacker choose the identity that the other two checks then trust.

Input validation edge cases specific to this surface:

- JSON `null` for a writable field: the lab's helper drops `None` values because the columns are `NOT NULL`; without that, `{"display_name": null}` is a write of `NULL`, and under RFC 7396 a `null` value means "remove the Name/Value pair from Target" (RFC 7396 Section 2).
- Unknown keys: `forbid` rejects them, `ignore` hides them; in both cases log the rejected key names, since a `422` burst on `/users/me` naming `role` is a high-signal alert.
- Identifier forms: the lab path parameter is an `int`, so a non-integer id is answered by FastAPI path validation with a `422` instead of a `404` (not in the lab test; a one-off probe of the remediated build during fact-checking returned `422` with error type `int_parsing` for `GET /v1/invoices/abc`, FastAPI `0.162.0`); keep validation and not-found responses from becoming an oracle about which ids are real.
- Nested objects: a body-to-ORM binder that recurses (the OWASP cheat sheet says to "review which inputs the binding mechanism exposes, including nested objects") needs the allow-list at every level; the lab has no nested writes and does not test this.

Defense in depth, in order of how late each layer catches a bug: schema allow-list (400/422 at the edge of the handler), scoped repository (query layer), credential-bound tenant (identity layer), RLS (database layer), response schemas that omit server-owned fields, audit logging with the actor, object, and tenant on every privileged read or change ([[Audit-Logging-for-Regulated-APIs-Tamper-Evident-Hash-Chains-and-Who-Did-What]]), and structured logs that make the scan visible ([[Structured-Logging-with-Structlog-and-Stripe-Canonical-Log-Lines]]).
Rate limiting slows the scan but does not change the verdict: the cost of exporting `N` rows is `N` requests at any rate, and a patient attacker stays under a threshold.

## The principal's view

The decision is to make the wrong code hard to write instead of asking every author to remember a rule.
Concretely: the tenant is part of the request context object that the framework hands to handlers, repositories require that context to construct (so a handler cannot form an unscoped query without bypassing the abstraction), and write endpoints accept only generated, reviewed input types.
Pair that with a database policy so a bypass of the abstraction fails closed rather than open.

The trade-offs to name:

- A credential-bound tenant makes a user's tenant change an event that needs re-issued tokens or a revocation, so a user moved between tenants keeps the old tenant until the token expires or is revoked (see [[Refresh-Token-Rotation-Reuse-Detection-and-Token-Revocation-Architectures]]); the alternative, re-reading the row, is what the lab shows turning an attacker's write into authority.
- `extra="forbid"` on public write models breaks clients that send unknown fields; ship it with a published schema ([[Request-Parameter-Validation-Path-Query-Header-Cookie-and-Body-Models]]) and a version policy, or accept `ignore` for compatibility and compensate with logging of dropped keys.
- RLS and scoped repositories add a predicate to every query and convert mistakes into empty results rather than errors, which is safer and harder to debug.
- Generated authorization tests (route x principal x object) cost CI time and pay for themselves the first time a new route ships without a scope.

When to choose a different design: database-per-tenant or schema-per-tenant isolation when contractual assurance requires that a code bug cannot cross tenants, at the cost of migration and connection overhead; field-level authorization in the schema layer for GraphQL, where clients choose the shape of the response; and a capability-style design only with long, unguessable, revocable tokens that are treated as secrets, never with plain resource identifiers, which RFC 9562 Section 8 says must not be used as security capabilities.
Organizationally, treat "the tenant column" and "the role column" as security-owned attributes: changes to the code that writes them need review from the team that owns authorization, the same way schema migrations need review from the data owners.

## Interview questions

> [!question] L5: An endpoint compares the user id in the JWT with the `{user_id}` path parameter and returns the object if they match.
> Does that stop BOLA?
>
> > [!success]- Answer
> > Only for the narrow case where the object is keyed by the user id itself.
> > OWASP API1:2023 says comparing the session user id with the vulnerable id parameter is not a sufficient solution and addresses only a small subset of cases.
> > Most objects (invoices, orders, documents) have their own ids, so the check has to be about the object: the query must include the owner or tenant.
> >
> > Follow-up: how would you test that every route in a service has that property?

> [!question] L5: A user requests an invoice that belongs to another tenant.
> Should the API answer `403` or `404`?
>
> > [!success]- Answer
> > Prefer `404` through a scoped lookup when the existence of the object is sensitive.
> > RFC 9110 Section 15.5.4 explicitly allows a server that wants to hide a forbidden resource to answer `404` instead of `403`.
> > In the lab, `CHECK_AFTER_FETCH` returns `403` for exactly the foreign ids, so a scanner learns which ids exist without reading a byte.
> >
> > Follow-up: when is `403` the right answer anyway?

> [!question] L5: Predict the output.
> The service uses `ProfilePatch` (Pydantic default `extra`) with a single field `display_name`.
> The user `mallory` sends `PATCH /v1/users/me` with `{"display_name": "Pwned", "role": "admin", "tenant_id": "t-acme"}`.
> What is the status code and what is stored?
>
> > [!success]- Answer
> > The status is `200`.
> > The stored row is `("t-mallory", "Pwned", "member")`: the default `extra='ignore'` drops `role` and `tenant_id` and keeps `display_name`.
> > With `extra="forbid"` the same request returns `422` with two `extra_forbidden` errors at `["body", "role"]` and `["body", "tenant_id"]`, and nothing is stored, not even the name.
> >
> > Follow-up: which of the two would you ship on a public API, and what do you log?

> [!question] L6: Debug this API.
> Invoice lookups use `WHERE id = :id AND tenant_id = :tenant`, with the tenant taken from `current_user.tenant_id` loaded from the `users` table on each request.
> `PATCH /v1/users/me` does `for k, v in body.items(): setattr(user, k, v)`.
> A security researcher reports cross-tenant reads.
> What is the bug and what do you change?
>
> > [!success]- Answer
> > The invoice query is correct, and the tenant it receives is attacker-controlled: the researcher `PATCH`es their own `tenant_id` to the victim's value, and the next request scopes to it.
> > In the lab this makes `GET /v1/invoices` list all 5 of the victim tenant's invoices through a correct `WHERE`.
> > Fix the sink with an allow-listed write model and `extra="forbid"`, bind the tenant to the credential, and make `tenant_id` and `role` impossible to write through user-facing endpoints.
> > Then audit rows already changed: look for users whose `tenant_id` differs from the tenant on their credentials or that changed outside an admin flow.
> >
> > Follow-up: what does the lab show if you fix only the credential binding?

> [!question] L6: `extra="forbid"` or `extra="ignore"` on a write model?
>
> > [!success]- Answer
> > `forbid` turns an attack or a client bug into a `422` that names the offending fields, applies nothing atomically (RFC 5789 Section 2), and can be counted and alerted on.
> > `ignore` is Pydantic's default and is safe from the escalation, but it answers `200` and the caller believes the field was changed.
> > Choose `forbid` for a model you control the clients of, and `ignore` plus logging of dropped keys when old clients legitimately send retired fields.
> >
> > Follow-up: what do you do about a mobile client that must keep working for two years?

> [!question] L6: A teammate says "Our ids are UUIDv4, so BOLA is not a problem".
> How do you respond?
>
> > [!success]- Answer
> > UUIDv4 has 122 random bits (RFC 9562 Section 5.4), so blind guessing is infeasible, but the specification says implementations must not use UUIDs as security capabilities (RFC 9562 Section 8).
> > Identifiers leak through URLs, logs, referrers, emails, and other API responses, and once an attacker has one, only the authorization check stops them.
> > OWASP and its IDOR cheat sheet treat random identifiers as defense in depth, not as the control.
> >
> > Follow-up: which endpoints in a typical system hand out other users' ids?

> [!question] L6: The scan returned `200` for every request, so the error dashboards were green.
> How do you detect a BOLA scan in production?
>
> > [!success]- Answer
> > Alert on behavior of the principal, not on error rates: distinct object ids requested per principal in a window, sequential or dense id patterns, and the share of requests that hit objects outside the principal's tenant.
> > Compute that last signal by joining the access log to object ownership at write time or offline, because the server did not treat the access as a denial.
> > In the lab, `scanner_user_ids` flags the scanner on both the breached and remediated builds, while the denied share is only 2 of 14 on the breached build and 11 of 14 on the remediated one.
> >
> > Follow-up: how do you avoid flagging an export job or a support agent?

> [!question] L7+: Design the platform so this class of bug cannot ship across 200 services.
>
> > [!success]- Answer
> > Make the tenant part of a request context that only the authentication layer can create, and require it in every repository constructor so an unscoped query is a type error.
> > Add RLS with a non-owner application role so a missed `WHERE` returns nothing.
> > Generate write models from a reviewed schema (allow-list by construction) and forbid direct `setattr` or `**body` into ORM constructors with a lint rule.
> > Run a generated authorization matrix (every route x every principal x own, foreign, and missing ids) in CI, and fail the build on any route without a declared policy.
> > Own the residue explicitly: raw SQL, batch jobs, and BI tools bypass the ORM layer and need the database layer.
> >
> > Follow-up: how do you roll this out without a flag day for existing services?

> [!question] L7+: After the fix ships, how do you scope the incident?
>
> > [!success]- Answer
> > Treat the sink, not the endpoint, as the unit: search all services for the same pattern (`setattr` loops, `**body`, mirrored schemas).
> > For the data exposure, reconstruct from access logs which principals requested ids outside their tenant, which needs a join to object ownership at the time of access, and decide notification obligations from the row set rather than the request count.
> > For the privilege escalation, query for rows whose `role` or `tenant_id` changed outside an admin flow, and review actions taken by those principals while elevated.
> > GitHub's 2012 response combined a one-hour fix, database and log analysis that identified three compromised accounts, and a codebase-wide audit, which is the right shape.
> >
> > Follow-up: what if the logs never recorded the object id?

> [!question] L7+: A user legitimately moves from tenant A to tenant B.
> You bound the tenant to the credential.
> What breaks and how do you handle it?
>
> > [!success]- Answer
> > Existing tokens still carry tenant A, so the user either keeps access to A or cannot reach B until the token expires or is replaced.
> > Handle the move as an explicit admin flow that updates membership, revokes or rotates the user's tokens, and records an audit event; do not expose it as a profile field.
> > The cost is token churn and a short window controlled by token lifetime and revocation latency, which is the price of removing the row from the trust path.
> >
> > Follow-up: how does the design change for users who belong to several tenants at once?

## Related

Prerequisites: [[Case-Study-JWT-Key-Confusion-and-Unverified-Header-KID-SSRF-Breaches]]

Next: [[Case-Study-HTTP-Request-Smuggling-and-H2C-H2-Downgrade-Desync]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/07-Auth-and-Security]]

See also: [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]], [[Defeating-BOPLA-and-Mass-Assignment-API3-2023-Strict-Input-Output-Schemas]], [[Defeating-BFLA-API5-2023-Function-Level-Guards-and-Deny-By-Default-Routers]], [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]], [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]], [[Partial-Updates-JSON-Merge-Patch-RFC-7396-vs-JSON-Patch-RFC-6902]], [[Resource-Identifiers-UUIDv4-vs-UUIDv7-ULID-and-Public-IDs]], [[HTTP-Status-Code-Taxonomy-and-Selection-Decision-Trees]], [[Enterprise-SSO-Integration-Multi-Tenant-OIDC-and-SCIM-Provisioning]], [[Case-Study-CDN-Cache-Leak-of-Authenticated-PII-Responses]]

- Lab: `labs/tests/f24_api_failure_case_studies/test_case_study_multi_tenant_bola_and_mass_assignment_privilege_escalation.py`

## Further reading

- OWASP API Security Top 10 2023, API1:2023 Broken Object Level Authorization: the definition, the three scenarios, and the statement that a user-id comparison is insufficient.
- OWASP API Security Top 10 2023, API3:2023 Broken Object Property Level Authorization: the merged mass-assignment and excessive-exposure risk with the host-approval and `blocked` flag examples.
- CWE-639 Authorization Bypass Through User-Controlled Key: the weakness class behind BOLA and IDOR.
- CWE-915 Improperly Controlled Modification of Dynamically-Determined Object Attributes: the weakness class for mass assignment, with CVE-2012-2055 among its observed examples.
- OWASP Mass Assignment Cheat Sheet: DTO and allow-list guidance and the caveat that allow-lists do not replace object authorization.
- OWASP Insecure Direct Object Reference Prevention Cheat Sheet: scoped lookups, uniform responses, and the role of random identifiers.
- RFC 9110 Sections 15.5.4 and 15.5.5: the `403` and `404` definitions, including the permission to hide a forbidden resource.
- RFC 7396 Sections 2 and 5: the exact merge algorithm and the statement that authorization is the server's job.
- RFC 6902 Section 4: JSON Patch operations and `path` addressing, the same sink in a different envelope.
- RFC 5789 Sections 2 and 5: `PATCH` atomicity and its security considerations.
- RFC 9562 Sections 5.4, 5.7, and 8: UUID bit layouts and the rule against using UUIDs as security capabilities.
- GitHub blog, "Public Key Security Vulnerability and Mitigation" (2012-03-04): the primary incident statement for the mass-assignment breach.
- Egor Homakov, "Hacking rails/rails repo" (2012): the exploit form field and the server-side line that caused it.
- CVE-2012-2055 record: the official description of the GitHub Enterprise flaw.
- Krebs on Security, "USPS Site Exposed Data on 60 Million Users" (2018-11-21): an authenticated API with no object-level check, at national scale.
- Pen Test Partners, "Tour de Peloton: exposed user data" (2021): a vendor fix that only added a login requirement.
- Rails 4.0 release notes, strong parameters: the framework-level response to mass assignment.
