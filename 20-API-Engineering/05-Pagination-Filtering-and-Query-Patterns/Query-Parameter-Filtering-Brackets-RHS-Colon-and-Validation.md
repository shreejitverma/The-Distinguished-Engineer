---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc3986.html"
  - "https://www.rfc-editor.org/rfc/rfc6570.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://url.spec.whatwg.org/"
  - "https://jsonapi.org/format/"
  - "https://google.aip.dev/160"
  - "https://spec.openapis.org/oas/v3.1.1.html"
  - "https://opensource.zalando.com/restful-api-guidelines/"
  - "https://raw.githubusercontent.com/microsoft/api-guidelines/vNext/azure/Guidelines.md"
  - "https://raw.githubusercontent.com/ljharb/qs/main/README.md"
  - "https://raw.githubusercontent.com/rack/rack/main/lib/rack/query_parser.rb"
  - "https://raw.githubusercontent.com/python/cpython/3.14/Lib/urllib/parse.py"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/input/shared.rs"
  - "https://raw.githubusercontent.com/fastapi/fastapi/0.162.0/docs/en/docs/tutorial/query-param-models.md"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2021-23336"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-24999"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-15284"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://www.postgresql.org/docs/current/functions-comparison.html"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/Cargo.toml"
---

# Query Parameter Filtering Patterns: LHS Brackets (price[gte]), Comma Lists, and Type-Safe Pydantic Parsing

> [!summary] Claim
> A filter query string is safe only when a fixed two-level grammar (`field` or `field[op]`, plus an optional `op:value` shorthand) turns it into `{field: {op: value}}` before any typed model sees it, the typed model forbids every name and operator it does not declare and refuses the framework's lax coercions (`"1_000"`, `"yes"`, a raw `+` in an offset), and the SQL layer binds every value, because in the lab the same grammar run through default parsers accepts 10,000 pairs, last-wins duplicates, silent typos, and integers the database driver cannot bind.

Part of [Pagination Filtering and Query Patterns](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: decode the raw `query_string` bytes once (`parse_qsl`, UTF-8 percent-decoding, `+` becomes a space), match each key against `field` or `field[op]`, optionally peel an `op:` prefix off a bare key's value, split `in` and `nin` values on `,`, and hand `{field: {op: value}}` to a frozen Pydantic model with `extra="forbid"`.
- Contract: JSON:API reserves the `filter` family and says an unrecognized parameter MUST get `400 Bad Request`, so every unknown field, unknown operator, duplicate scalar, and bad value is a `400` with `application/problem+json` that names the parameter the client wrote and never echoes its value.
- Trap: nothing in HTTP defines `price[gte]`, so each layer applies its own rules - `+` is a space, `%2C` is a comma, `[` and `%5B` are the same key to the server and different URIs to a cache, a duplicate key keeps the last value, and Pydantic's lax mode turns `"yes"`, `"1_000"`, and `" 5 "` into values.
- Portability: the lab passes 46 tests on CPython 3.14.6 on macOS 27.3 (arm64) with starlette 1.10.0, pydantic 2.14.3, fastapi 0.162.0, and SQLAlchemy 2.1.8; the other CPython legs, the SQLAlchemy 2.0 leg, PostgreSQL, and Hypercorn and Granian were not run.
- When not to use it: arbitrary boolean composition (`OR`, nesting, `NOT`) and free-form field comparisons belong in a single `filter` expression parsed to an AST (the next note), and relevance search belongs in a search endpoint.

## Mental model

```mermaid
flowchart LR
    Q["raw query_string bytes"] --> L{"size and pair caps<br/>2048 B, 24 pairs"}
    L -- over --> E["400 problem+json"]
    L --> D["parse_qsl decode<br/>+ -> space, %XX -> byte"]
    D --> K{"key regex<br/>field or field[op]"}
    K -- no match --> E
    K --> C["bare key: op: prefix?<br/>list ops: split on comma"]
    C --> T["tree {field: {op: value}}<br/>depth fixed at 2"]
    T --> M{"frozen Pydantic model<br/>extra=forbid, strict types"}
    M -- invalid --> E
    M --> P["bound SQL predicates<br/>one bind per value"]
    P --> R["rows, canonical filter key"]
```

The request never reaches the database as text: the raw bytes are bounded first, then decoded exactly once, then each key is matched against a regular expression that admits one optional bracket pair.
The tree is the only structure the model sees, and its depth is fixed at two, so there is no recursion to bound and no `__proto__` to pollute.
The model is where policy lives: a field that has no `gt` field cannot receive `gt`, and a misspelled field is an `extra_forbidden` error instead of an ignored parameter.
Every failure path ends in the same problem document, and the success path ends in predicates whose values are bind parameters and whose column names are model field names.

## How it works

### Why brackets are a convention, not a standard

The generic URI syntax defines the query as `query = *( pchar / "/" / "?" )` (RFC 3986 Section 3.4), where `pchar = unreserved / pct-encoded / sub-delims / ":" / "@"` (RFC 3986 Section 3.3).
`[` and `]` are in `gen-delims` (RFC 3986 Section 2.2), so by the grammar they must be percent-encoded as `%5B` and `%5D` inside a query.
The same section says "URIs that differ in the replacement of a reserved character with its corresponding percent-encoded octet are not equivalent" (RFC 3986 Section 2.2), so `price[gte]=10` and `price%5Bgte%5D=10` are two different URIs, and a cache or a signature that keys on the URI sees two resources.
Browsers do not enforce the grammar: the WHATWG query percent-encode set is the C0 controls, space, `"`, `#`, `<`, and `>`, so `[` and `]` are sent raw when they appear in a typed or linked URL (WHATWG URL Standard, query percent-encode set).
An HTML form submission or `URLSearchParams` serializes with the `application/x-www-form-urlencoded` percent-encode set instead, which contains `[`, `]`, `,`, `:`, and `+` (WHATWG URL Standard, application/x-www-form-urlencoded percent-encode set), so the same filter from a form arrives as `price%5Bgte%5D=10` or `price=gte%3A10`.
`httpx` shows both behaviors: `params={"price[gte]": "10"}` produces `price%5Bgte%5D=10`, while the URL string `http://test/p?price[gte]=10` is kept raw, and the lab test `test_raw_and_percent_encoded_brackets_are_one_key` pins that the two decode to the same pairs.

The servers' view is the `application/x-www-form-urlencoded` parser, not RFC 3986.
It splits the input on `&`, splits each piece at the first `=`, replaces every `+` with a space in name and value, and then percent-decodes and UTF-8 decodes (WHATWG URL Standard Section 5.1).
Nothing in that algorithm mentions brackets, commas, or colons, so every convention below is a layer on top of `(name, value)` string pairs.

Starlette builds those pairs with `QueryParams(self.scope["query_string"])` (starlette 1.10.0 starlette/requests.py, HTTPConnection.query_params).
`QueryParams.__init__` calls `parse_qsl(value.decode("latin-1"), keep_blank_values=True)` for bytes (starlette 1.10.0 starlette/datastructures.py, QueryParams.__init__), and the multidict base builds `self._dict = {k: v for k, v in _items}`, so `qp["a"]` on `a=1&a=2` is `"2"` and only `getlist("a")` sees both (starlette 1.10.0 starlette/datastructures.py, ImmutableMultiDict.__init__ and getlist; test `test_repeated_list_keys_merge_and_repeated_scalars_are_rejected`).
There is no cap on the number of pairs: the lab parses a 10,000-pair string into 10,000 pairs.

### The notations in the wild

| Notation | Example | Where it is specified or used |
| --- | --- | --- |
| LHS bracket operator | `price[gte]=10` | JSON:API reserves the `filter` family and names its members `filter[x]`, `filter[x][y]`, `filter[x.y]` (JSON:API v1.1, Query Parameter Families); JSON:API is "agnostic about the strategies supported by a server" (JSON:API v1.1, Filtering) |
| Suffix or infix operator | `price__gte=10`, `price_gte=10` | A common convention with no specification (not sourced here); the operator becomes part of the name, so every field-operator pair is a distinct parameter |
| RHS colon operator | `price=gte:10` | A convention, not a standard; the operator is part of the value, so it must be parsed out of it |
| Comma list | `status=open,closed` | Zalando guidelines: a collection is sent either as comma-separated values (`?param=value1,value2`) or as multiple parameters (`?param=value1&param=value2`), and the API description must pick one (`style: form, explode: false` or `explode: true`) (Zalando RESTful API guidelines, MUST define collection format of header and query parameters) |
| Single expression | `filter=price >= 10 AND status = "open"` | Google AIP-160, where "field names must appear on the left-hand side of a comparison operator" (AIP-160, Comparison Operators); Microsoft Azure guidelines use `filter=price lt 10.00` (Microsoft api-guidelines, azure/Guidelines.md, filter) |

OpenAPI 3.1.1 can describe only part of this.
`style: deepObject` "allows objects with scalar properties to be represented using form parameters", and "the representation of array or object properties is not defined" (OpenAPI 3.1.1 Section 4.8.12.3, Style Values), so `filter[price][gte]` (an object whose property is an object) has no defined representation, and its example for an exploded `deepObject` is the percent-encoded `?color%5BR%5D=100&color%5BG%5D=200&color%5BB%5D=150` (OpenAPI 3.1.1 Section 4.8.12.4, Style Examples).
The practical contract is therefore one OpenAPI parameter per `field[op]` name, which is also how FastAPI documents the alias approach below.
JSON:API also constrains the bare names: an implementation-specific parameter's base name "MUST come from a family whose base name is a legal member name and also contains at least one non a-z character" (JSON:API v1.1, Implementation-Specific Query Parameters), so a JSON:API server spells the lab's `status` and `name` as `filter[status]` and `filter[name]`; the lab's flat names follow JSON:API's `400` rule, not its naming rule.

### The lab grammar

The lab accepts two spellings of the same term and rejects everything else:

- `field[op]=value` (bracket form): the value is always a literal.
- `field=value` (bare form): if the text before the first `:` is one of `eq ne gt gte lt lte in nin`, it is the operator; otherwise the whole value is a literal `eq` value.

The key regex is `(?P<field>[a-z][a-z0-9_]{0,31})(?:\[(?P<op>[a-z]{1,8})\])?` matched with `fullmatch` and `re.ASCII`, so `PRICE`, `price[GTE]`, `price[]`, `price[gte][x]`, `price[gte`, and `__proto__[x]` are all `malformed_name`.
The colon rule is deliberately one-directional.
A bracketed value is never re-parsed, so `name[eq]=gte:5` is the literal `gte:5`, while `name=gte:5` is the operator `gte` with value `5`, which `name` does not support and which therefore fails as `unknown_operator` instead of silently matching the string.
The escape for a literal that starts with an operator name is `name=eq:gte:5` or the bracket form.
This is the cost of the RHS-colon shorthand: a value alphabet that includes `:` (times `12:30`, URNs, `host:port`) collides with the operator prefix whenever the text before the first colon is an operator name, and the collision is resolved by a rule the client must know.

List operators (`in`, `nin`) take a comma list, repeated keys, or both, and the lists are concatenated.
A scalar operator given twice is `duplicate_parameter`, whether the two spellings differ (`price_cents=gte:1&price_cents[gte]=2`) or not.
Repeated bare keys are not read as a list: `status=open&status=closed` is `duplicate_parameter`, because the framework default (last value wins) and the other common default (collect into a list) disagree, and the lab refuses to guess.

`%2C` decodes to `,` before the split, so the server cannot tell a literal comma from a separator: `status[in]=a%2Cb` and `status[in]=a,b` produce the same two items (test `test_percent_2c_is_indistinguishable_from_a_comma`).
A comma list therefore cannot carry an item that contains a comma; the fix is repeated keys with a type that forbids the comma, or a different grammar.

### Typed parsing with Pydantic

The tree is validated by one frozen model per resource:

```python
# simplified excerpt of query_filters.py
class Ordered[T](BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True)
    eq: T | None = None
    ne: T | None = None
    gt: T | None = None
    gte: T | None = None
    lt: T | None = None
    lte: T | None = None
    in_: list[T] | None = Field(default=None, alias="in", min_length=1, max_length=MAX_LIST_ITEMS)
    nin: list[T] | None = Field(default=None, min_length=1, max_length=MAX_LIST_ITEMS)

class ProductFilters(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True)
    price_cents: Ordered[Cents] | None = None
    created_at: Ordered[Instant] | None = None
    status: Equality[Status] | None = None
    name: Equality[Name] | None = None
    in_stock: Only[Flag] | None = None
```

Which operators a field supports is a property of its type: `Ordered` has range operators, `Equality` has `eq ne in nin`, and `Only` has `eq`.
So `status[gt]=open` and `in_stock[ne]=true` fail structurally with `extra_forbidden` at location `("status", "gt")`, and the lab maps that to `unknown_operator` (a missing operator) instead of `unknown_field` (a missing field), keeping Pydantic's internal error type strings out of the public contract.
`in` is a Python keyword, so the field is `in_` with `alias="in"`, and `model_validate` takes the alias.

`extra="forbid"` is the line that turns a typo into an error.
FastAPI's query-parameter-model documentation says the same: with `extra="forbid"` any parameter outside the model is rejected, and the model's `extra` setting applies to all query parameters, including ones declared in other models or dependencies (FastAPI 0.162.0 docs/en/docs/tutorial/query-param-models.md, Forbid Extra Query Parameters).
The test `test_extra_forbid_is_what_turns_a_typo_into_an_error` builds a subclass with `extra="ignore"` and shows `statu=open` validating to an empty filter, which matches every row.

The leaf types close the gaps that lax mode leaves:

```python
# simplified excerpt of query_filters.py
_INT = re.compile(r"-?[0-9]{1,18}", re.ASCII)

def _ascii_int(value: object) -> object:
    if isinstance(value, str):
        if _INT.fullmatch(value) is None:
            raise ValueError("expected an optional minus sign and 1 to 18 ASCII digits")
        return int(value)
    return value

type Cents = Annotated[int, BeforeValidator(_ascii_int), Field(ge=0, le=MAX_CENTS)]
type Instant = Annotated[AwareDatetime, Field(ge=MIN_TIME, le=MAX_TIME), AfterValidator(_to_utc)]
type Flag = Annotated[bool, BeforeValidator(_true_false)]
```

Lax `int` is forgiving by construction: `clean_int_str` trims whitespace, a leading `+`, leading zeros, and an all-zero decimal part (`5.0`), and `strip_underscores` exists "so that 1_000 can be parsed to 1000" (pydantic-core 2.50.4 src/input/shared.rs, `clean_int_str` and `strip_underscores`), and the lab test shows `TypeAdapter(int).validate_python` accepting `"1_000"`, `" 5 "`, `"+5"`, `"5.0"`, and `"5\n"` as integers.
Lax `bool` accepts `0 f n no off false` and `1 t y on yes true`, the letters case-insensitively (pydantic-core 2.50.4 src/input/shared.rs, `str_as_bool`), so `in_stock=yes` and `in_stock=T` are `True`; AIP-160 says booleans expect the literal values true and false (AIP-160, Comparison Operators), and `Flag` accepts exactly those two.
The `_INT` pattern uses `fullmatch` and an explicit `[0-9]`: `$` would accept a trailing newline and `\d` would accept non-ASCII digits.
Eighteen digits is a guarantee, not a style: it always fits a signed 64-bit integer, and an unbounded Pydantic `int` happily holds 99999999999999999999999, which `sqlite3` refuses with `OverflowError: Python int too large to convert to SQLite INTEGER` (test `test_integer_bounds_keep_values_inside_what_the_driver_can_bind`, which also triggers that exact error as its control).

`Instant` orders its metadata deliberately: `Field(ge=..., le=...)` runs before `AfterValidator(_to_utc)`.
Without the bounds, `datetime(1, 1, 1, tzinfo=timezone(timedelta(hours=5))).astimezone(UTC)` raises `OverflowError: date value out of range`, which would surface as a `500`; the test triggers the exception as a control and then shows `0001-01-01T00:00:00%2B05:00` is a `400`.
`AwareDatetime` rejects a naive timestamp or a bare date as `timezone_aware`, so the server never guesses a zone, and the `AfterValidator` normalizes every accepted instant to UTC, which is what makes `2026-01-01T02:00:00+02:00` and `2026-01-01T00:00:00Z` equal after parsing.

The `+` in an offset is the classic trap.
The form parser replaces it with a space (WHATWG URL Standard Section 5.1), so `created_at[gte]=2026-01-01T00:00:00+02:00` arrives as `2026-01-01T00:00:00 02:00` and fails, while `%2B02:00` arrives intact; `Z` needs no encoding at all, which is a reason to document UTC-only timestamps for query parameters.

### Errors

Each failure becomes one entry in an `errors` extension member of a problem details object (RFC 9457 Section 3.2 allows extension members).
The lab uses `about:blank` with `title` "Bad Request", because "When 'about:blank' is used, the title SHOULD be the same as the recommended HTTP status phrase for that code" (RFC 9457 Section 4.2.1), and status `400` (RFC 9110 Section 15.5.1) as JSON:API prescribes.
`422 Unprocessable Content` (RFC 9110 Section 15.5.21) is what FastAPI emits by default for a validation failure; either is defensible, and the contract question is only to pick one and to document it.
Each entry has a stable `code` (`unknown_field`, `unknown_operator`, `malformed_name`, `duplicate_parameter`, `invalid_value`, `too_many_values`, `too_many_parameters`, `query_too_long`), the `parameter` spelled exactly as the client wrote it (`price_cents[gte]` for the bracket form, `price_cents` for `price_cents=gte:x`), and a `detail`.
The error list is built with `include_input=False`, so the offending value is not reflected; FastAPI's default 422 body carries `"input": "x"`, which the lab test contrasts (test `test_endpoint_reports_problem_json_without_echoing_input`).

### From model to bound SQL

```python
# simplified excerpt of query_filters.py
def predicates(filters: ProductFilters) -> list[sa.ColumnElement[bool]]:
    out: list[sa.ColumnElement[bool]] = []
    for field in ProductFilters.model_fields:
        group: BaseModel | None = getattr(filters, field)
        if group is None:
            continue
        column = products.c[field]
        for op_field in type(group).model_fields:
            value: object = getattr(group, op_field)
            if value is None:
                continue
            op = "in" if op_field == "in_" else op_field
            ...  # bound = [_bind(v) for v in value] if isinstance(value, list) else _bind(value)
            out.append(_OPS[op](column, bound))
    return out
```

The column comes from `products.c[field]` where `field` is a model field name, the operator comes from a table of `operator.eq`, `operator.gt`, `Column.in_`, and the value is a bind parameter, so no client-supplied text becomes SQL text.
The one exception is a boolean: SQLAlchemy 2.1.8 compiles `column == True` to the SQL literal `true` (see the compiled output below), which is a typed constant chosen by the model, not client text.
SQLAlchemy renders an `IN` list as one expanding parameter marker, `__[POSTCOMPILE_status_1]` (sqlalchemy 2.1.8 sqlalchemy/sql/compiler.py, `_post_compile_pattern`), expanded at execution time.
The lab test compiles a statement with a hostile value and asserts that neither `OR '1'` nor `open` nor `closed` appears in the SQL text and that the value is in `compiled.params`.

### The canonical key

`canonical(filters)` renders `field[op]=value` pairs in model field order and operator order, sorts and de-duplicates list items, writes booleans as `true` or `false`, and serializes instants as UTC, so `status=in:closed&status=in:open&price_cents=gte:1` and `price_cents[gte]=1&status[in]=open,closed` yield `price_cents[gte]=1&status[in]=closed,open`.
That string is the right input for a cache key, a rate-limit bucket, and the filter hash that an opaque cursor binds to ([[Opaque-Cursor-Encoding-HMAC-Integrity-and-Filter-Binding]]), because it does not depend on the spelling the client chose.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Lab query-string cap | 2048 bytes | Lab constant `MAX_QUERY_BYTES`, tested at 2048 + 2 |
| Lab pair cap | 24 | Lab constant `MAX_PAIRS`; `parse_qsl(max_num_fields=...)` counts `1 + qs.count(separator)` before splitting (CPython 3.14 Lib/urllib/parse.py, parse_qsl) |
| Lab list-item cap | 20 per operator, across repeats | Lab constant `MAX_LIST_ITEMS`, tested at 20 and 21 |
| Lab depth | 2, fixed by the key regex | `build_tree` |
| Lab integer width | at most 18 digits, then `0 <= n <= 10**12` | `_INT`, `MAX_CENTS`; 18 digits always fit 64 bits |
| Lab instant range | 2000-01-01 to 2100-01-01 UTC, aware only | `MIN_TIME`, `MAX_TIME` |
| Starlette pair cap | none; 10,000 pairs parsed | Measured by the lab test on CPython 3.14.6 |
| URI length floor to support | 8000 octets recommended | RFC 9110 Section 4.1 |
| h11 default for an incomplete event | 16 KiB (`DEFAULT_MAX_INCOMPLETE_EVENT_SIZE = 16 * 1024`) | h11 0.16.0 h11/_connection.py (installed package) |
| Gunicorn request-line limit | default 4094, maximum 8190, `0` means unlimited | gunicorn 26.2.0 gunicorn/config.py, `LimitRequestLine` (`limit_request_line`); values at or above 8190 are clamped to `MAX_REQUEST_LINE = 8190` in gunicorn/http/message.py (installed package) |
| `qs` limits | depth 5, `parameterLimit` 1000, `arrayLimit` 20; the README says the product of the last two, 20,000 values, is reachable | qs README on main (as of 2026-11); `arrayLimit` also applies to `[]` since v6.14.1 and v6.15.2 |
| Rack limits | `params_limit` 4096, `bytesize_limit` 4194304, depth set by `param_depth_limit` | rack lib/rack/query_parser.rb on main, `PARAMS_LIMIT` and `BYTESIZE_LIMIT`, both overridable by environment variables (as of 2026-11) |
| Pydantic string-to-int input length | a 4300-digit string validates, a 4301-digit string fails as `int_parsing_size`; the source comment says the bound is "checked by jiter" and links CPython's int-conversion limit | pydantic-core 2.50.4 src/input/shared.rs, `str_as_int`; measured with `TypeAdapter(int).validate_python("1" * n)` via `uv run --frozen python`, CPython 3.14.6, macOS 27.3 arm64 (as of 2026-11) |
| Lab suite | 46 tests passed in 1.13 s | `pytest -q`, CPython 3.14.6, macOS 27.3 arm64 (as of 2026-11) |

The lab's caps are policy, not physics: they are chosen small so a test can exceed them, and a real service sizes them from its largest legitimate query and its server's header limits.
The limit that matters first in production is usually the proxy or server request-line limit, which turns a long `in` list into a `414` or `431` before any parser sees it; that is why list operators are capped well below those limits.

## Portability

| Dimension | Result | Proof |
| --- | --- | --- |
| CPython 3.14.6, macOS 27.3 arm64 | 46 tests pass | Ran: `uv run --frozen pytest ... -q` |
| CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t | Not run | Matrix legs paused by the instruction in the job brief; no claim is made |
| `parse_qsl` treats `;` as data | Lab asserts `a=1;b=2` is one pair on 3.14.6 | CVE-2021-23336 (parameter cloaking via `;`) is recorded as affecting CPython before 3.6.13, 3.7.10, 3.8.8, and 3.9.2 (NVD description) |
| pydantic 2.14.3, pydantic-core 2.50.4 | Lax int and bool behavior pinned by tests | Ran on 3.14.6; source cited above |
| starlette 1.10.0, fastapi 0.162.0 | Alias model with `extra="forbid"` rejects typos, accepts `price[gte]` and `price%5Bgte%5D`, does not split commas | Ran on 3.14.6 (`test_fastapi_query_model_can_carry_bracket_aliases_but_not_comma_lists`) |
| SQLAlchemy 2.1.8 and SQLite | Predicates bind and results equal a Python reference on 7 query shapes | Ran on 3.14.6 |
| SQLAlchemy 2.0.57 group, PostgreSQL, MySQL | Not run | No claim |
| Uvicorn, Hypercorn, Granian, Gunicorn query handling | The lab drives the ASGI app in-process; no server was started | The h11 and gunicorn limits above are read from installed source, not exercised |
| HTTP/2 and HTTP/3 | The query travels inside the `:path` pseudo-header, so the grammar and the decoding are unchanged; no HTTP/2 or HTTP/3 server was run | RFC 9113 Section 8.3.1 and RFC 9114 Section 4.3.1: `:path` "includes the path and query parts of the target URI" |
| Browsers and `[`/`]` | Sent raw because they are outside the WHATWG query percent-encode set | WHATWG URL Standard, query percent-encode set |
| Other ecosystems | `qs` and Rack parse brackets into nested structures with limits; Python and Starlette do not | READMEs and source cited in Numbers and limits |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f05_pagination_filtering_and_query_patterns/query_filters.py).
Test: [test](../labs/tests/f05_pagination_filtering_and_query_patterns/test_query_parameter_filtering_brackets_rhs_colon_and_validation.py).

The endpoint reads the raw bytes, parses once, and returns the ids plus the canonical key:

```python
# simplified excerpt of query_filters.py, create_app
async def list_products(request: Request) -> Response:
    try:
        filters = parse_filters(request.scope["query_string"])
    except FilterError as error:
        return problem_response(error.problems)
    with engine.connect() as conn:  # sync driver on the loop: acceptable for an in-memory lab
        ids = list(conn.execute(select_ids(filters)).scalars())
    return JSONResponse({"count": len(ids), "ids": ids, "filter": canonical(filters)})
```

The SQL this module compiled in a scratch run (not part of the test) for `status[in]=open,closed&price_cents[gte]=100&in_stock=true&created_at[lt]=2026-02-01T00:00:00%2B02:00`, with CPython 3.14.6 and SQLAlchemy 2.1.8:

```text
SELECT products.id  FROM products  WHERE products.price_cents >= :price_cents_1 AND products.created_at < :created_at_1 AND products.status IN (__[POSTCOMPILE_status_1]) AND products.in_stock = true ORDER BY products.id
{'price_cents_1': 100, 'created_at_1': datetime.datetime(2026, 1, 31, 22, 0), 'status_1': ['open', 'closed']}
```

The `+02:00` offset was normalized to UTC (22:00 on 31 January) before binding, the `IN` list is one expanding parameter, and no client text is in the statement.

The tests prove each claim by comparing to a control or a reference:

- `test_endpoint_matches_a_python_reference_filter` runs seven query shapes (bracket form, colon form, `in`, `nin`, ranges, UTC and offset instants, booleans) against 500 deterministic rows and compares the ids to a Python filter, requiring a non-empty, non-total result so a vacuous match cannot pass.
- `test_lax_int_accepts_what_the_wire_guard_rejects` and `test_lax_bool_accepts_what_the_flag_type_rejects` assert that Pydantic's lax types accept the input (the control) and that the lab rejects it.
- `test_extra_forbid_is_what_turns_a_typo_into_an_error` builds the `extra="ignore"` twin and shows the silent failure.
- `test_caps_apply_before_model_validation` shows Starlette parsing 10,000 pairs while the lab refuses before building a model.

Captured run (CPython 3.14.6, macOS 27.3 arm64, `uv run --frozen pytest tests/f05_pagination_filtering_and_query_patterns/test_query_parameter_filtering_brackets_rhs_colon_and_validation.py -q` from `labs/`, re-run in the fact check, as of 2026-11-29):

```text
..............................................                           [100%]
46 passed in 1.13s
```

The drafter reported `ruff format --check`, `ruff check`, `mypy`, and `pyright` clean on the two files; the fact check did not re-run them because lab checks are paused.

## Pitfalls

> [!warning] A raw `+` in a timezone offset becomes a space
> Trigger: a client builds the URL by string concatenation and sends `created_at[gte]=2026-01-01T00:00:00+02:00`.
> Symptom: a `400` on a timestamp that looks valid, because the form parser turned `+` into a space (WHATWG URL Standard Section 5.1) and the value is `2026-01-01T00:00:00 02:00`.
> Fix: document `%2B`, accept only `Z` in query parameters, or use a client library that encodes query values; the lab test pins both decodings with `QueryParams`.

> [!warning] A comma list cannot carry a comma
> Trigger: `status[in]=a%2Cb` meant as one item.
> Symptom: two items, because `%2C` is decoded before the split, so the two spellings are the same string (test `test_percent_2c_is_indistinguishable_from_a_comma`).
> Fix: repeated keys with a value type that forbids commas, or a body-based filter for arbitrary text; do not invent an escape that only some of your clients and proxies preserve.

> [!warning] A misspelled filter silently returns everything
> Trigger: `GET /orders?statu=open` against a handler that reads only the names it knows.
> Symptom: `200` with an unfiltered page, and the client concludes there are no closed orders to exclude; the lab's `extra="ignore"` twin validates the typo to an empty filter.
> Fix: `extra="forbid"` at every level, which JSON:API requires in spirit ("If a server encounters a query parameter that does not follow the naming conventions above, or the server does not know how to process it as a query parameter from this specification, it MUST return 400 Bad Request", JSON:API v1.1, Implementation-Specific Query Parameters) and which FastAPI exposes for query models.

> [!warning] Lax coercion widens the grammar
> Trigger: a Pydantic `int` or `bool` field used directly on string input.
> Symptom: `"1_000"`, `" 5 "`, `"+5"`, `"5.0"`, `"5\n"` become integers and `yes`, `on`, `y`, `1`, `T` become `True`; two spellings of one filter now have two cache keys, and an unbounded `int` reaches the driver (`OverflowError` on SQLite).
> Fix: validate the wire text with an anchored ASCII pattern in a `BeforeValidator`, bound the range, and keep the model strict about what the grammar admits.

> [!warning] Duplicate keys: last value wins, or a list appears
> Trigger: `?status=open&status=closed` against Starlette's `request.query_params["status"]`.
> Symptom: `"closed"` only; a proxy or WAF that reads the first value sees `open`, which is the HTTP parameter pollution shape.
> Fix: read `getlist` and decide per operator: lists for `in` and `nin`, `duplicate_parameter` for scalars.

> [!warning] Semicolons as separators poison caches
> Trigger: a Python server before the fixed releases treating `;` as a separator while the cache in front does not.
> Symptom: CVE-2021-23336 describes web cache poisoning through `urllib.parse.parse_qsl` and `parse_qs` by "parameter cloaking" when an attacker separates parameters with `;` (NVD description), fixed in the 3.6.13, 3.7.10, 3.8.8, and 3.9.2 lines; current `parse_qsl` has `separator='&'` as the default (CPython 3.14 Lib/urllib/parse.py).
> Fix: patched Python, an explicit `separator`, and one canonical parse; the lab test asserts `a=1;b=2` is a single pair.

> [!warning] Nested-bracket parsers have been a denial-of-service and pollution surface
> Trigger: parsing `a[__proto__]=b&a[__proto__]&a[length]=100000000` with an unpatched `qs`, or an `a[999999999]=x` index.
> Symptom: CVE-2022-24999 (qs before 6.10.3, with backports to earlier lines) allowed a Node process hang through a `__proto__` key in the query string (NVD description); CVE-2025-15284 (qs before 6.14.1) records that `arrayLimit` was enforced for indexed but not for bracket notation (NVD description).
> Fix: do not parse arbitrary depth: the lab's key regex admits one bracket pair, so there is no nested structure and no property name that is not a model field.

> [!warning] Parser differentials between the validator and the consumer
> Trigger: a gateway validates or signs the query with one parser and the service consumes it with another.
> Symptom: the `qs` README warns that "validating, authorizing, filtering, or signing a query string with one parser and then consuming it with another is unsafe" and says to parse once and check the resulting object.
> Fix: one shared `parse_filters` (or one canonical key) at the edge, and forward the canonical form or the typed object, not the raw string.

> [!warning] Bracket and percent-encoded bracket are different cache keys
> Trigger: two clients send `price[gte]=10` and `price%5Bgte%5D=10`.
> Symptom: the server treats them as one request; a CDN keyed on the URI treats them as two (RFC 3986 Section 2.2: such URIs "are not equivalent"), so the hit rate falls.
> Fix: key caches on `canonical(filters)` behind the application, or normalize at the edge before the cache lookup.

> [!warning] A framework's own 422 reflects the input
> Trigger: FastAPI's default validation error for `price[gte]=x`.
> Symptom: the body carries `"input": "x"`; a hostile value is echoed into a response that a log viewer or a browser may render.
> Fix: build the error list with `include_input=False` as the lab does, or install a custom handler, and keep `detail` to the rule that failed.

> [!warning] Two spellings for one parameter
> Trigger: a FastAPI query model with an alias `price[gte]` and `populate_by_name=True`.
> Symptom: in a scratch run, `price_gte=3` returned `200` as well as `price[gte]=10`, so the documented name and an undocumented one are both live; with the default (`False`) the test shows `price_gte=3` is a `422`.
> Fix: leave `populate_by_name` off for query models, and add a contract test that the OpenAPI parameter names equal the accepted names.

## Security and robustness

Threat model: the query string is attacker-controlled text that reaches a parser, a type system, and a database, and it is visible in logs and caches.

- Resource consumption: OWASP API4:2023 lists the missing limits that make an API vulnerable, among them the number of records per page and the number of operations per request; the lab adds the byte, pair, and item caps that bound the work before validation, since Starlette's parser alone is unbounded.
- Injection: column names come from model fields, operators from a fixed table, values from bind parameters; `ORDER BY` and similar structural SQL is covered in [[Multi-Column-Sorting-Order-By-Whitelisting-and-Index-Coverage]].
- Object-level authorization: a filter narrows a result set and never widens it.
  OWASP API1:2023 (Broken Object Level Authorization) is the reason the tenant or owner predicate is added by the server, ANDed with the client's predicates, and never taken from a filter parameter; a `?owner_id=` that the model does not declare is `unknown_field`.
- Property-level exposure: a filter on a field is an oracle for that field's value, so it needs the same read authorization as returning it (OWASP API3:2023, Broken Object Property Level Authorization, covers exposure of properties the user should not read); the model's field list is the allowlist, and sensitive columns are simply not in it.
  The Microsoft Azure guidelines draw the same line for results: omit resources "for which the filter expression evaluates to false or to null, or references properties that are unavailable due to permissions" (Microsoft api-guidelines, azure/Guidelines.md, filter).
- Error content: stable codes, the parameter name, no echoed value; the parameter name itself is client text, so it is length-bounded by the query cap and JSON-encoded by the response layer.
- Logging: query strings land in access logs, so a filter must not carry secrets; put tokens in headers.
- Null semantics: ordinary comparison operators "yield null (signifying 'unknown'), not true or false, when either input is null" (PostgreSQL documentation, Comparison Functions and Operators), so `status[ne]=open` excludes rows whose `status` is NULL; a scratch run on SQLite 3.53.1 (CPython 3.14.6) returned only the `closed` row for `status != 'open'` over `open`, `closed`, and NULL.
  The lab columns are `NOT NULL`, so the lab test does not exercise it; a nullable field needs an explicit `IS DISTINCT FROM` or a documented `null` operator.

## The principal's view

The decision is how much query language to put in the URL, and it is a one-way door because every accepted spelling becomes a public contract.
The bracket-and-colon grammar is a good fit for conjunctions of per-field comparisons on a small, indexed set of fields: it is typed, cacheable, easy to put in OpenAPI as one parameter per `field[op]`, and trivially bounded.
It is the wrong tool the moment a product asks for `OR`, parentheses, or a negated group: encoding that in brackets gives you a worse AST with no precedence rules, and the right move is a single `filter` expression with a published grammar ([[Structured-Filter-Expressions-and-AST-Compilation-AIP-160]]).
The organizational trade-off is fleet consistency: with forty services, one shared `parse_filters` library and one error shape is worth more than the elegance of any one grammar, and the unknown-name `400` is what lets you add an operator later without breaking clients that never sent it.
Prefer one spelling in the documentation and accept the other only if a real client needs it; each accepted spelling doubles the test surface, and the canonical key is the proof that they agree.
Every field and operator pair you accept is an index commitment: the filter surface and the sort surface ([[Multi-Column-Sorting-Order-By-Whitelisting-and-Index-Coverage]]) together decide which plans the database can use, and a cursor must bind to the canonical filter ([[Opaque-Cursor-Encoding-HMAC-Integrity-and-Filter-Binding]], [[Keyset-Seek-Pagination-and-Composite-Tie-Breaker-Cursors]]).
Choose a different paradigm when clients need ad hoc analytics (export or a warehouse, [[Streaming-Exports-and-NDJSON-for-Unbounded-Collections]]), relevance ranking ([[Search-Endpoints-vs-List-Endpoints-and-Full-Text-Ranking]]), or a graph of related data (GraphQL or [[Subresource-Expansion-and-Include-Directives]]).

## Interview questions

> [!question] L5: Why does `GET /orders?status=open,closed` and `GET /orders?status=open&status=closed` need a documented choice, and what breaks if the value contains a comma?
>
> > [!success]- Answer
> > Both forms are valid collection encodings, and a framework reads one as a single string and the other as a list, so the API description must pick `explode: false` or `explode: true`.
> > The server decodes `%2C` to `,` before splitting, so a literal comma and a separator are the same bytes and an item that contains a comma becomes two items.
> > Repeated keys avoid the split but need a type that forbids commas, or the item is ambiguous again in logs and proxies.
> >
> > Follow-up: Which OpenAPI `style` and `explode` values describe each form?

> [!question] L5: Why use `extra="forbid"` on a query-parameter model?
>
> > [!success]- Answer
> > Without it a misspelled parameter is dropped and the request succeeds with no filter, so the client believes it filtered and receives everything.
> > With it the typo is an `extra_forbidden` error at the offending name, which the API maps to a `400`.
> > JSON:API says a server that does not know how to process a parameter MUST return `400 Bad Request`, and the same rule lets new operators ship without changing the meaning of old requests.
> >
> > Follow-up: What does the lab's `extra="ignore"` twin return for `statu=open`?

> [!question] L5: Predict the output: what does the lab return for `price_cents=gte:100&price_cents[gte]=50`?
>
> > [!success]- Answer
> > A `400` problem document with one error, code `duplicate_parameter` and parameter `price_cents[gte]`.
> > The colon form on the bare key resolves to the operator `gte`, so both terms target the same `(field, op)` slot, and the second one seen is reported with its own spelling.
> > The lab refuses to pick a winner; the framework default would keep the last value without telling anyone.
> >
> > Follow-up: What changes if the second term is `price_cents[lte]=500`?

> [!question] L6: Debug this API: why does `created_at[gte]=2026-01-01T00:00:00+02:00` return `400 invalid_value` while the same timestamp with `%2B` works, and how do you fix it without changing the server?
>
> > [!success]- Answer
> > The server is correct: the form parser replaces `+` with a space (WHATWG URL Standard Section 5.1), so the value is `2026-01-01T00:00:00 02:00`, which is not a timestamp.
> > The client builds the URL by hand; it must percent-encode query values (`%2B`) or use a library that does, or send `Z`.
> > On the server side, document UTC-only or `%2B` in the OpenAPI description, and return a `detail` that says the offset must be encoded without echoing the value.
> >
> > Follow-up: Why does a bare date like `2026-01-01` also fail in the lab?

> [!question] L6: Why does the lab validate integers with an anchored ASCII pattern instead of declaring `price_cents: int`?
>
> > [!success]- Answer
> > Lax `int` accepts `"1_000"`, `" 5 "`, `"+5"`, `"5.0"`, and `"5\n"`, and it has no upper bound, so a 23-digit value reaches SQLite, which raises `OverflowError`.
> > The wire grammar should admit one spelling per value, because every extra spelling is another cache key and another test case.
> > The pattern uses `fullmatch` and `[0-9]` because `$` allows a trailing newline and `\d` matches non-ASCII digits, and eighteen digits guarantees the value fits a signed 64-bit integer.
> >
> > Follow-up: Why is `Field(ge=..., le=...)` placed before `AfterValidator(_to_utc)` on `Instant`?

> [!question] L6: Which would you standardize on, bracket form `price[gte]=10` or RHS colon form `price=gte:10`, and why?
>
> > [!success]- Answer
> > The bracket form keeps the operator in the name, so the value is never re-parsed and values may contain colons; it is also one OpenAPI parameter per `field[op]`.
> > The colon form is shorter and fits a single parameter per field, but it puts the operator in the value, so any value that starts with an operator name followed by `:` is ambiguous and needs an escape such as `eq:`.
> > I would standardize on the bracket form, accept the colon shorthand only if an existing client needs it, and prove they agree with a canonical key.
> >
> > Follow-up: What does `name=gte:5` do in the lab, and why is that not a literal match?

> [!question] L7+: In a design for forty services with different fields and indexes, what in the filter contract is shared and what is local?
>
> > [!success]- Answer
> > Share the grammar, the error shape, the caps, the canonical key, and the typed leaf validators in one library; keep the field-to-operator table and the column mapping local to each service as a typed model.
> > Every accepted `field[op]` is an index commitment, so the model is reviewed like a schema, and a field with no usable index is not exposed.
> > Unknown names return `400`, which lets a service add an operator without breaking old clients, and a contract test compares the OpenAPI parameter names to the accepted names.
> > When a service needs `OR` or nesting, it moves to a single expression grammar rather than extending the brackets.
> >
> > Follow-up: How do you roll out a new operator to a gateway that validates before the service?

> [!question] L7+: Where do query-string semantics contribute to a cached list endpoint with a low hit rate and stale filters after a deploy?
>
> > [!success]- Answer
> > Equivalent requests have different URIs: `[` versus `%5B`, parameter order, list order, `Z` versus an offset, and colon versus bracket spelling are all different keys to a URI-keyed cache (RFC 3986 Section 2.2 says such URIs are not equivalent).
> > Normalize at the edge or key on a canonical form computed from the typed filters, and bind pagination cursors to the same canonical form so a cursor cannot cross filters.
> > Stale filters after a deploy usually mean a cache key that omitted a parameter the new version reads, which is another reason to key on the full canonical string.
> >
> > Follow-up: What must the canonical form exclude so it does not leak secrets into a shared cache key?

> [!question] L7+: What goes wrong when a gateway enforces a deny list on `qs`-parsed parameter names and the service uses a different parser, and what do you change?
>
> > [!success]- Answer
> > The two parsers can map one string to different names and values: bracket nesting, duplicate handling, `;` handling, and `+` handling differ, and the `qs` README warns that validating or signing with one parser and consuming with another is unsafe.
> > An attacker finds a spelling the gateway reads as harmless and the service reads as the forbidden filter.
> > Parse once at the edge with the service's own grammar, forward the typed result or the canonical string, and make the service the authority on what a name means.
> >
> > Follow-up: Which of the lab's limits would you enforce at the gateway, and which only in the service?

## Related

Prerequisites: [[Total-Count-Antipattern-and-Estimated-Counts]]

Next: [[Structured-Filter-Expressions-and-AST-Compilation-AIP-160]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[Opaque-Cursor-Encoding-HMAC-Integrity-and-Filter-Binding]], [[Multi-Column-Sorting-Order-By-Whitelisting-and-Index-Coverage]], [[Keyset-Seek-Pagination-and-Composite-Tie-Breaker-Cursors]], [[Search-Endpoints-vs-List-Endpoints-and-Full-Text-Ranking]], [[Sparse-Fieldsets-Partial-Responses-and-Read-Masks-AIP-157]], [[Subresource-Expansion-and-Include-Directives]]

- Lab: `labs/tests/f05_pagination_filtering_and_query_patterns/test_query_parameter_filtering_brackets_rhs_colon_and_validation.py`

## Further reading

- [RFC 3986 Sections 2.2 and 3.4](https://www.rfc-editor.org/rfc/rfc3986.html): which characters are reserved and what the query grammar admits, and why `[` is not allowed raw.
- [WHATWG URL Standard Section 5.1](https://url.spec.whatwg.org/): the form-urlencoded parser servers actually run, including `+` to space.
- [RFC 6570 Section 3.2.8](https://www.rfc-editor.org/rfc/rfc6570.html): form-style query expansion, the origin of `explode` for lists.
- [JSON:API v1.1, Filtering and Query Parameter Families](https://jsonapi.org/format/): the only widely cited naming rule for `filter[...]`, and the `400` rule for unknown parameters.
- [Google AIP-160](https://google.aip.dev/160): the single-expression alternative, with field names on the left-hand side.
- [OpenAPI 3.1.1 Parameter Object](https://spec.openapis.org/oas/v3.1.1.html): what `deepObject` and `explode` do and do not describe.
- [RFC 9457 Sections 3.2 and 4.2.1](https://www.rfc-editor.org/rfc/rfc9457.html): extension members and the `about:blank` title rule used for the error body.
- [FastAPI query parameter models](https://raw.githubusercontent.com/fastapi/fastapi/0.162.0/docs/en/docs/tutorial/query-param-models.md): `extra="forbid"` for query models.
- [pydantic-core src/input/shared.rs at the v2.14.3 tag](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/input/shared.rs): the exact lax rules for `str_as_bool` and `str_as_int`.
- [qs README](https://raw.githubusercontent.com/ljharb/qs/main/README.md): depth, parameter, and array limits and the parser-differential warning.
- NVD records CVE-2021-23336, CVE-2022-24999, and CVE-2025-15284: the incident record for `;` separators, `__proto__` keys, and `arrayLimit` bypass.
- OWASP API Security Top 10 2023, API1, API3, and API4: the authorization and resource-consumption risks a filter surface touches.
