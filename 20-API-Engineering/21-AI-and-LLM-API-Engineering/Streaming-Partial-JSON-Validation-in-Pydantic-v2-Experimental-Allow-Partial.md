---
type: pattern
track: [sde, distinguished, ai-eng]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc8259.html"
  - "https://www.rfc-editor.org/rfc/rfc3629.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://html.spec.whatwg.org/multipage/server-sent-events.html"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://github.com/pydantic/pydantic/releases/tag/v2.10.0"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/experimental.md"
  - "https://files.pythonhosted.org/packages/9c/0f/34f9ce4ba701dd0b815033ef94d99b56f66200e578ee6052aa3ac26f064e/pydantic_core-2.50.4.tar.gz"
  - "https://static.crates.io/crates/jiter/jiter-0.18.0.crate"
  - "https://github.com/pydantic/jiter/pull/208"
  - "https://github.com/pydantic/jiter/pull/211"
  - "https://pypi.org/project/pydantic_core/2.50.4/#files"
  - "https://docs.python.org/3/howto/free-threading-python.html"
  - "https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://github.com/pydantic/pydantic/pull/10748"
  - "https://github.com/pydantic/pydantic/pull/10825"
  - "https://github.com/pydantic/pydantic-core/issues/1633"
  - "https://pypi.org/pypi/pydantic-core/2.50.4/json"
---

# Validating Incomplete Streaming JSON Payloads on the Fly with pydantic-core (2.50.4) experimental_allow_partial

> [!summary] Claim
> Use `TypeAdapter.validate_json(..., experimental_allow_partial="trailing-strings")` to preview an incomplete JSON document, then validate the accumulated bytes with the final schema and partial mode disabled after the producer confirms completion.

Part of [AI and LLM API Engineering](README.md) in [API Engineering](../README.md).

## TL;DR

- Each partial pass parses the cumulative bytes with `jiter` and validates the recovered value tree with `pydantic-core`.
- `"trailing-strings"` exposes an unfinished string value, and validators such as `list[T]` may omit an invalid last item even in a closed array.
- Preview fields can change or disappear as a token grows, and revalidating every small delta can cost quadratic work.
- Pydantic introduced this experimental `TypeAdapter` API in `2.10.0`, and the pinned `pydantic-core 2.50.4` release ships wheels for both CPython `3.15` ABIs (as of 2026-11).
- Use complete, individually framed records when consumers need to commit each item as it arrives.

## Mental model

```mermaid
flowchart TD
    A["HTTP body bytes"] --> B["Decode SSE events<br/>Extract and route each JSON delta"]
    B --> C["Append to one document buffer"]
    C --> D["Preview pass<br/>jiter parses the prefix"]
    D --> E["CoreSchema validates<br/>supported validators may omit tail errors"]
    E --> F["Publish a replaceable preview"]
    C --> G["Producer confirms completion"]
    G --> H["Validate all bytes with the final schema<br/>Partial mode off"]
    H --> I["Apply domain and authorization checks"]
    I --> J["Commit or dispatch"]
    C --> K["Stream aborts"]
    K --> L["Discard preview and buffer"]
```

The HTTP and SSE decoders deliver application deltas, which the consumer appends in order to one buffer per logical document.
Each preview pass builds a fresh parse tree and runs the preview schema, so a newer snapshot can replace or withdraw values from an earlier one.
On producer-confirmed completion, the consumer validates all original bytes with the final schema, then applies the checks required for the intended action.
An abort discards the preview even when the accumulated bytes happen to parse as a complete JSON value.

## How it works

### Frame before you parse

With `Transfer-Encoding: chunked`, an HTTP/1.1 data chunk carries a hexadecimal byte count, optional extensions, a `CRLF`, that many payload bytes, and another `CRLF` (RFC 9112 Section 7.1).
A zero-size chunk marks the end of the data, followed by any trailers and a final empty line.
An ASGI server removes HTTP chunk framing before delivering `http.request` body bytes, and the application concatenates successive bodies while `more_body` is true (ASGI HTTP and WebSocket specification 2.5, HTTP section "Request - receive event").
HTTP/2 and HTTP/3 use their own `DATA` frames for body bytes (RFC 9113 Section 6.1 and RFC 9114 Section 7.2.1).
These transport boundaries can split a UTF-8 character, an SSE line, or the JSON delta carried inside that event.

SSE uses UTF-8, line-oriented fields and an empty line to dispatch each event (HTML Living Standard Sections 9.2.5 and 9.2.6).
Multiple `data` lines within one event are joined with line feeds, and EOF discards pending event data when there is no final empty line.
Decode each complete event envelope, pull out the provider's actual delta, and append exactly that delta to the correct document.
For example, an event can carry a complete JSON envelope whose `delta` string is `{"title":"Su` after envelope decoding.
A heartbeat, provider completion event, or tool-call delta on a different ID has different semantics and must be routed before this parser sees any bytes.
On retries or reconnects, resume from the last applied position only when the producer defines a replay contract, since duplicated or interleaved deltas change the document.

### Two separate decisions in one call

Pydantic's `TypeAdapter.validate_json()` forwards `experimental_allow_partial` as `allow_partial` to `SchemaValidator.validate_json()` (Pydantic 2.14.3 `pydantic/type_adapter.py`, `TypeAdapter.validate_json`).
The pinned source distribution resolves `jiter 0.18.0` (pydantic-core 2.50.4 `Cargo.toml` and `Cargo.lock`).
The core first calls `JsonValue::parse_with_config` on the byte slice and then validates the resulting Rust `JsonValue` under `InputType::Json` with the same mode (pydantic-core 2.50.4 `src/validators/mod.rs`, `SchemaValidator::_validate_json`).
A parser error surfaces as a `ValidationError` with type `json_invalid`, while schema errors can report field and index paths (pydantic-core 2.50.4 `src/validators/json.rs`, `map_json_err`).
The parser and its container stacks start fresh for every prefix.

| Flag | Parser behavior | Schema behavior |
| --- | --- | --- |
| `False` or `"off"` | Requires a complete value and checks for trailing non-whitespace bytes. | Disables partial error omission. |
| `True` or `"on"` | Recovers available container contents and drops unclosed string values in containers. | Enables tail omission in validators that implement partial mode. |
| `"trailing-strings"` | Also exposes the decodable portion of an unfinished string value. | Uses the same partial validation rules as `"on"`. |

`JsonValue::parse_with_config` calls `parse_borrowed`, which only runs `Parser::finish` with partial mode off (jiter 0.18.0 `src/value.rs`, `parse_borrowed`).
A recovered root value can therefore hide trailing bytes, as when a partial pass receives `[1] [2]` and returns `[1]`.
Container recovery also permits certain expected-comma-or-end errors along with EOF, while invalid escapes and invalid literal bytes can still raise (jiter 0.18.0 `src/errors.rs`, `JsonError::allowed_if_partial`).
Use `pydantic_core.from_json(..., allow_partial=...)` when you only need deserialization, since it returns Python data without applying an application `CoreSchema` (pydantic-core 2.50.4 `src/lib.rs`, `from_json`).
`TypeAdapter.validate_python()` and `TypeAdapter.validate_strings()` accept the same experimental flag for already decoded objects, where the flag controls validation of the supplied object (Pydantic 2.14.3 `pydantic/type_adapter.py`, `TypeAdapter.validate_python` and `TypeAdapter.validate_strings`).
The Python `BaseModel.model_validate_json()` entry point exposes no partial flag, and passing `experimental_allow_partial` to it raises `TypeError` (Pydantic 2.14.3 `pydantic/main.py`, `BaseModel.model_validate_json`, and the experimental documentation, TypeAdapter only).

### What a prefix can reveal

RFC 8259 Sections 2 through 8 define the delimiters, literals, number grammar and string encoding.
A partially read object key such as `{"nam` or a key without its colon and value such as `{"name"` contributes no member to the recovered object.
Inside an object, a boolean such as `tru` or null literal such as `nul` contributes no value until its spelling is complete.
At the root, an incomplete literal such as `tru` fails because there is no containing object or array that can omit it (jiter 0.18.0 `src/value.rs`, `take_value` and `take_value_recursive`).

A number can disappear and reappear as bytes arrive.
With an optional float field, the prefixes `{"score":3`, `{"score":3.` and `{"score":3.14` yield a present, absent and present `score`, respectively.
A decimal point or exponent marker can turn a previously parseable scalar into an incomplete number (RFC 8259 Section 6).
Even a parseable root scalar such as `1` may become `12`, so a successful full-JSON check on accumulated bytes says nothing about whether the producer has finished.

For strings, `U+20AC` occupies the three bytes `E2 82 AC` under the `0800-FFFF` row of the encoding table (RFC 3629 Section 3).
If a prefix ends with `E2 82` in an open string, the decoder returns the string up to the last complete UTF-8 code point and leaves those two bytes in the caller's buffer for the next pass.
The decoder checks `Utf8Error::error_len().is_none()` before taking `valid_up_to()`, so malformed bytes differ from an incomplete suffix (jiter 0.18.0 `src/string_decoder.rs`, `to_str`).
The escape path keeps decoded characters before a dangling backslash, an unfinished `\u` escape, or an incomplete surrogate pair at EOF, while an invalid escape such as `\q` raises (jiter 0.18.0 `src/string_decoder.rs`, `decode_to_tape` and `parse_escape`).
For a raw byte stream, keep the bytes or use an incremental UTF-8 decoder so a split code point survives the read boundary.

### Where schema validation omits errors

For `list[T]`, `validate_iter_to_vec` passes partial mode only into the last parsed item and may omit its schema line errors (pydantic-core 2.50.4 `src/validators/list.rs`, `ListValidator::validate`, and `src/input/return_enums.rs`, `validate_iter_to_vec`).
For `TypeAdapter(list[int])`, partial mode can turn the complete JSON `[1,"bad"]` into `[1]`, while `[1,"bad",2]` reports an error at index `1`.
The last item is determined from the parsed collection, so the previous item can become subject to ordinary validation when a new item appears.
List length constraints also have their own checks, which can reject the resulting preview.

For a `TypedDict`, partial mode propagates to the value whose input key matches the last parsed key.
A failing non-required last field can be omitted, while a required field still surfaces its validation errors and a missing required field still produces `missing` (pydantic-core 2.50.4 `src/validators/typed_dict.rs`, `TypedDictValidator::validate`).
A trailing `items` field in the lab's `CatalogState` can therefore pass partial mode into `list[CatalogItem]`, while an earlier `items` field would validate under ordinary rules.

`ModelFieldsValidator::validate_fields` disables partial validation for ordinary `BaseModel` fields and their descendants (pydantic-core 2.50.4 `src/validators/model_fields.rs`).
The upstream parser can still recover a truncated string that satisfies the model or a prefix containing every required field.
In the lab, a trailing `CatalogItem` lacking its required `name` fails model validation and the enclosing partial list omits it.
With `"trailing-strings"`, a recovered `name` can satisfy the model even before the string closes, and a default such as `price=0.0` can appear before any price arrives.
Defaulted fields can make previews available sooner, at the cost of displaying values the producer has yet to send.
The documented collection support also includes `dict[K, V]`, `set[T]` and `frozenset[T]` (Pydantic 2.14.3 experimental documentation, Types supported).

### Snapshot and completion semantics

The lab's `feed()` returns the last good snapshot when validation raises, including when the current prefix contains malformed input.
A successful preview that omits a previous field replaces the cached snapshot, so this fallback provides neither field-level merging nor monotonic results.
`stream_partial_json()` suppresses equal successive snapshots by default and ends when the iterable ends.
Callers that need a final result drive a `StreamingJSONBuffer` directly and call `finish()` after the producer reports success, since `stream_partial_json()` never calls it and does not expose its internal buffer.
`is_complete()` asks whether the current bytes pass full-input validation with the configured schema and can repeat the same work as `finish()`.
In production, use a permissive preview schema for display and a separate final schema for required fields and cross-field invariants when those contracts differ.

## Numbers and limits

| Quantity | Value | Basis |
| --- | --- | --- |
| Maximum UTF-8 code point width | `4` bytes | A split code point can leave `1` to `3` bytes pending (RFC 3629 Section 3). |
| Width of one JSON Unicode escape | `6` ASCII bytes | `\u` and four hexadecimal digits, with two escapes for a supplementary code point represented as a surrogate pair (RFC 8259 Section 7). |
| Default parser nesting counter | `200` | The guard checks the explicit stack on descent into a nonempty nested container and raises `RecursionLimitExceeded`, which core maps to `json_invalid` (jiter 0.18.0 `src/errors.rs`, `DEFAULT_RECURSION_LIMIT`, and `src/value.rs`, `take_value_recursive`). Measured with `TypeAdapter(object).validate_json`: `200` nested arrays around `1` parse and `201` raise `recursion limit exceeded`, while an empty innermost array allows `201` (CPython `3.14.6`, macOS `27.3`, Apple M3 Pro). |
| Reparse work for `N` equal deltas of `b` bytes | `b * N * (N + 1) / 2` cumulative prefix bytes | One full scan per delta gives `10,005,000` prefix bytes for `2,000` deltas of `5` bytes, before the final pass and schema costs. |
| Reparse work if preview passes are capped at `P` | At most `P * B` prefix bytes plus a final pass over at most `B` bytes | `B` is the configured cap on decoded document bytes, and parse trees, validation output and queues add memory beyond that cap. |
| API introduction | Pydantic `2.10.0`, November 2024 | The release introduced both partial validation and the trailing-string option. [Release notes](https://github.com/pydantic/pydantic/releases/tag/v2.10.0) |
| Pinned implementation (as of 2026-11) | Pydantic `2.14.3`, core `2.50.4`, `jiter 0.18.0` | The lab's `uv.lock` and the core source distribution's `Cargo.lock`. |

A fixed byte stride reduces the frequency of preview work, but the number of passes still grows with a document of unbounded size.
A hard cap on document bytes and preview passes gives an explicit work bound, while time-based scheduling limits how frequently the consumer can publish updates.
Track decoded bytes per stream, total prefix bytes submitted for validation, parser time, preview-to-final divergence and final failure rate to size the budgets against your own traffic.

## Portability

The lab exercised the parser and validators in-process on CPython `3.14.6` and macOS `27.3`.
No other matrix leg or container was run, since lab matrix checks are paused (as of 2026-11), so the other CPython rows rest only on the published wheel list.
Wheel availability comes from the published file list (as of 2026-11). [Core release files](https://pypi.org/project/pydantic_core/2.50.4/#files)
The server rows describe the contract at the ASGI boundary (as of 2026-11). [ASGI HTTP specification](https://asgi.readthedocs.io/en/latest/specs/www.html)

| Environment | Evidence |
| --- | --- |
| CPython `3.12.16` | The core release lists `cp312` wheels. |
| CPython `3.13.18` | The core release lists `cp313` wheels. |
| CPython `3.14.10` | The release lists `cp314` wheels, and the lab ran on `3.14.6`. |
| CPython `3.15.2` | The release lists `cp315-cp315` wheels, including macOS ARM64 and Linux targets. |
| CPython `3.15.2t` | The release lists `cp315-cp315t` wheels, including macOS ARM64 and Linux targets. |
| Pydantic and core point releases | The `2.10.0` release introduced the flags, and the cited implementation is `2.14.3` with core `2.50.4`. |
| Uvicorn `0.54.0` | For its ASGI HTTP interface, consume application body bytes per the ASGI HTTP specification. |
| Hypercorn `0.18.0` | The same ASGI body-byte contract applies across HTTP versions exposed to the application. |
| Granian `2.8.7` | The contract applies when using its ASGI interface. |
| HTTP/1.1 | Chunk lengths and terminators belong to the transport (RFC 9112 Section 7.1). |
| HTTP/2 | `DATA` frame payload boundaries can divide the body anywhere (RFC 9113 Section 6.1). |
| HTTP/3 over QUIC | HTTP/3 `DATA` frames carry arbitrary byte sequences in the request or response body (RFC 9114 Section 7.2.1). |

Give each mutable buffer one owner or serialize access even when the interpreter and extension support free threading.

## Worked example

The [implementation](../labs/src/api_labs/f21_ai_and_llm_api_engineering/streaming_partial_json_validation_in_pydantic_v2_experimental_allow_partial.py) accumulates decoded JSON fragments and exposes both a preview and a full-input validation call.
The [test](../labs/tests/f21_ai_and_llm_api_engineering/test_streaming_partial_json_validation_in_pydantic_v2_experimental_allow_partial.py) exercises those paths plus tail omission, nested model behavior and the split UTF-8 boundary.

Simplified excerpt from the implementation, showing the two validation calls.

```python
validated = self.adapter.validate_json(
    self._buffer,
    experimental_allow_partial=allow_partial_arg,
)

final = self.adapter.validate_json(self._buffer, experimental_allow_partial=False)
```

Simplified excerpt from the test, showing the raw byte split and both preview assertions.

```python
# U+20AC (EURO SIGN) encodes as b'\xe2\x82\xac'.
chunk1 = b'{"summary": "Price: 15\xe2\x82'
chunk2 = b'\xac special"}'

state1 = buffer.feed(chunk1)
# The incomplete 2 bytes of the 3-byte Euro sign are truncated by jiter's partial decoder
assert state1 is not None
assert state1 == {"summary": "Price: 15"}

state2 = buffer.feed(chunk2)
assert state2 is not None
assert state2 == {"summary": "Price: 15\u20ac special"}
```

Run from `labs/` with the existing locked environment on CPython `3.14.6`, macOS `27.3` (Darwin `27.3.0`), Apple M3 Pro (ARM64).

```sh
PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -m pytest -p no:cacheprovider tests/f21_ai_and_llm_api_engineering/test_streaming_partial_json_validation_in_pydantic_v2_experimental_allow_partial.py -q
```

```text
..........                                                               [100%]
10 passed in 0.18s
```

## Pitfalls

> [!warning] A closed array can still lose its last item
> Passing `[1,"bad"]` through a partial `list[int]` adapter drops the invalid final element even though the array closed.
> If a consumer persists that preview, it loses input silently.
> Run the final validator over the original bytes with partial mode off. [Upstream partial-validation limitations](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/experimental.md#limitations-of-partial-validation)

> [!warning] A model default can hide an unfinished record
> A preview model can supply `price=0.0` before the producer has sent `price`, while a missing required `name` can omit the entire last item through the enclosing list validator.
> Preserve the distinction between absent values and defaults in the preview contract, and require the intended fields at completion.

> [!warning] A retained snapshot can conceal a failed parse
> If the current bytes contain malformed syntax, the lab's `feed()` returns the earlier snapshot and the UI can appear current.
> Have the caller identify provisional or stale previews explicitly, and surface completion failures separately.
> The upstream fixes document recoverable string boundaries that deserve regression cases. [Split UTF-8](https://github.com/pydantic/jiter/pull/211), [unfinished escapes](https://github.com/pydantic/jiter/pull/208)
> Before the split UTF-8 fix, partial parsing from bytes failed outright when the final bytes ended mid code point. [pydantic-core issue 1633](https://github.com/pydantic/pydantic-core/issues/1633)

> [!warning] Small chunks can amplify parse work
> Validating every small append rereads most of the already processed document and can delay unrelated work on an event loop.
> Keep a bounded input buffer and coalesce preview requests into a bounded number of passes.
> Arrange for the final pass to run after completion even if the next preview would have been skipped.

## Security and robustness

Treat model-generated structured output as untrusted input, including output that passed a provider's constrained-decoding schema.
Preview data can contain sensitive text or untrusted markup, so render it with the product's normal escaping and data exposure rules.
Dispatch tools and authorize reads and writes only with the final validated arguments, since even a read can disclose data or incur costs.

A producer can keep an object open indefinitely, feed many tiny deltas, or create a large shallow value.
Cap decoded bytes before append, bound input queues and validation work per stream, and enforce an idle timeout, an overall deadline and concurrency limits (OWASP API4:2023).
A parser nesting limit still permits wide arrays and large string allocations.
Only keep the latest pending preview if the UI can tolerate skipped intermediate states, and preserve all input required for final validation.
On caps, malformed completion, cancellation or refusal, terminate the document and release its buffer.
Log outcomes and counts without dumping model output or full validation error payloads into shared logs.

`experimental_allow_partial=False` requires a complete parse, and `strict=True` independently changes type coercion.
The pinned validator still passes `allow_inf_nan=true` to `jiter`, so use a finite-number schema constraint where the contract requires it (pydantic-core 2.50.4 `src/validators/mod.rs`, `SchemaValidator::_validate_json`, and RFC 8259 Section 6).
RFC 8259 Section 4 recommends unique object names, and one concrete conversion that keeps the last value is core's `JsonValue::as_kwargs` (pydantic-core 2.50.4 `src/input/input_json.rs`).
If the protocol forbids duplicates, reject them on the original bytes before a conversion that loses them.
Apply the same name, number and unknown-field policies in producer-facing validation and downstream processing.
Send downstream the validated representation used for the authorization decision.

## The principal's view

Use partial validation when users benefit from seeing meaningful content before one bounded document completes and can tolerate a preview being corrected.
Define the producer's success, refusal, retry and cancellation signals, the preview revision semantics, and the final schema as explicit parts of the API contract.
Measure time to first meaningful preview alongside final failure rate and total validation cost to see whether earlier rendering pays for the extra passes.

A service that controls both ends can emit independently framed, complete JSON records for entities that need to be validated and committed one at a time.
This shifts responsibility to record identity, ordering and replay, and any invariant across records still needs an explicit finalization step.
For a single bounded response with little preview value, buffer once and validate once, trading earlier display for simpler semantics and lower parse work.
For a high-volume stream with a fixed single-document format, an incremental parser can avoid rescanning the prefix, at the cost of maintaining parser state and specifying when each token or element becomes stable.

## Interview questions

> [!question] L5: What changes when you switch from `"on"` to `"trailing-strings"`?
>
> > [!success]- Answer
> > The parser can return the decodable prefix of an unclosed string value.
> > Both modes allow omission of errors at supported positions in the schema.
> >
> > Follow-up: Why does an unclosed object key still contribute no member?

> [!question] L5: Predict the output for `TypeAdapter(list[int])` in partial mode on `[1,"bad"]` and `[1,"bad",2]`.
>
> > [!success]- Answer
> > The first returns `[1]` because the failing item is last.
> > The second raises a `ValidationError` at index `1` because the failing item is now followed by a successfully parsed item.
> >
> > Follow-up: What happens to the first array with partial mode off?

> [!question] L5: What does the parser do with an open string ending in `E2 82`?
>
> > [!success]- Answer
> > Trailing-string mode returns the text before that incomplete code point.
> > The caller keeps the original bytes so a later `AC` can complete the character.
> >
> > Follow-up: How does that differ from a byte sequence that is already invalid?

> [!question] L6: Debug this API where the preview `score` disappears on prefix `{"score":3.` and returns on `{"score":3.14`.
>
> > [!success]- Answer
> > A decimal point requires a following digit, so the parser omits that unfinished value from the recovered object.
> > The successful empty preview replaces the previous snapshot, since the lab only falls back on a raised validation error.
> >
> > Follow-up: How would you show the previous value without suggesting it is current?

> [!question] L6: Why does a trailing list work inside the lab's `TypedDict` but fail inside its `BaseModel`?
>
> > [!success]- Answer
> > The `TypedDict` passes partial mode to the last parsed key's validator.
> > Ordinary model-field validation clears the flag, so its child list reports the missing field in its last model.
> >
> > Follow-up: When can a `BaseModel` still be constructed from a partial JSON prefix?

> [!question] L6: Is `is_complete()` sufficient to trigger a tool call?
>
> > [!success]- Answer
> > The method checks the accumulated bytes under one schema, while the producer can still extend a valid prefix or terminate with an error.
> > Tool dispatch follows producer-confirmed success, final validation and authorization.
> >
> > Follow-up: How should the consumer handle a reconnect that repeats an already applied delta?

> [!question] L7+: How do you bound preview work for a service with many simultaneous streams?
>
> > [!success]- Answer
> > Bound decoded bytes, preview passes and concurrent parses, and coalesce superseded preview requests.
> > With document limit `B` and at most `P` preview passes, the total prefix volume is at most `P * B` before final validation.
> >
> > Follow-up: Which metric distinguishes aggregate parse pressure from one abnormally slow pass?

> [!question] L7+: When would you replace partial JSON with complete records?
>
> > [!success]- Answer
> > Use independently framed records when each item needs a stable validation or commit boundary.
> > Define how consumers deduplicate and order the records, and how they finalize any document-level invariant.
> >
> > Follow-up: What would an aborted stream mean for records that have already committed?

## Related

Prerequisites: [[Structured-Output-Contracts-JSON-Schema-Subsets-for-Constrained-Decoding]]

Next: [[Batch-and-Asynchronous-Inference-APIs-JSONL-Uploads-and-LRO-Completion]]

See also: [[Streaming-LLM-Token-APIs-SSE-Framing-Heartbeats-and-Mid-Stream-Errors]], [[Designing-Agent-Friendly-APIs-AXI-Principles-Token-Efficiency-and-Next-Step-Hints]], [[AI-Gateway-Engineering-Semantic-Caching-Provider-Fallbacks-and-Guardrail-Pipelines]], [[Propagating-Client-Disconnects-to-Cancel-Upstream-GPU-Inference]]

- Lab: `labs/tests/f21_ai_and_llm_api_engineering/test_streaming_partial_json_validation_in_pydantic_v2_experimental_allow_partial.py`

## Further reading

- JSON token grammar, UTF-8 interoperability and permissible parser limits. [RFC 8259](https://www.rfc-editor.org/rfc/rfc8259.html)
- The UTF-8 byte sequences that can encode a code point. [RFC 3629](https://www.rfc-editor.org/rfc/rfc3629.html)
- Event framing, line joining and EOF behavior. [HTML Living Standard, Server-Sent Events](https://html.spec.whatwg.org/multipage/server-sent-events.html)
- Supported schemas and examples of error omission on complete input. [Pydantic 2.14.3 experimental features](https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/docs/concepts/experimental.md)
- Validator implementation, regression cases and resolved Rust dependencies. [pydantic-core 2.50.4 source distribution](https://files.pythonhosted.org/packages/9c/0f/34f9ce4ba701dd0b815033ef94d99b56f66200e578ee6052aa3ac26f064e/pydantic_core-2.50.4.tar.gz)
- Prefix recovery rules and UTF-8 and escape decoding paths. [jiter 0.18.0 crate source](https://static.crates.io/crates/jiter/jiter-0.18.0.crate)
- Extension support and the GIL behavior of free-threaded builds. [CPython free-threading guide](https://docs.python.org/3/howto/free-threading-python.html)
