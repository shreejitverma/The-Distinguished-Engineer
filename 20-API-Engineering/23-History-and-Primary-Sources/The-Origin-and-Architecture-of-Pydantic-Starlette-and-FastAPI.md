---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://peps.python.org/pep-0484/"
  - "https://peps.python.org/pep-0526/"
  - "https://peps.python.org/pep-0563/"
  - "https://peps.python.org/pep-0593/"
  - "https://peps.python.org/pep-0649/"
  - "https://peps.python.org/pep-0749/"
  - "https://asgi.readthedocs.io/en/latest/specs/main.html"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://github.com/encode/uvicorn/tree/0.54.0"
  - "https://github.com/encode/starlette/tree/1.10.0"
  - "https://github.com/encode/httpx/tree/0.28.1"
  - "https://github.com/pydantic/pydantic/tree/v2.14.3"
  - "https://github.com/fastapi/fastapi/tree/0.162.0"
  - "https://spec.openapis.org/oas/v3.1.0"
  - "https://json-schema.org/draft/2020-12/json-schema-core.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://github.com/advisories/GHSA-74m5-2c7w-9w3x"
  - "https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://asgi.readthedocs.io/en/latest/specs/lifespan.html"
  - "https://channels.readthedocs.io/en/latest/asgi.html"
  - "https://docs.pydantic.dev/latest/concepts/json/"
  - "https://docs.pydantic.dev/latest/concepts/json_schema/"
  - "https://docs.pydantic.dev/latest/concepts/strict_mode/"
  - "https://docs.python.org/3.14/howto/free-threading-extensions.html"
  - "https://fastapi.tiangolo.com/alternatives/"
  - "https://github.com/Kludex/python-multipart/security/advisories/GHSA-2jv5-9r88-3w3p"
  - "https://github.com/Kludex/starlette/blob/1.10.0/docs/middleware.md#limitations"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/routing.py"
  - "https://github.com/Kludex/starlette/security/advisories/GHSA-74m5-2c7w-9w3x"
  - "https://github.com/Kludex/starlette/security/advisories/GHSA-f96h-pmfr-66vw"
  - "https://github.com/MagicStack/httptools/blob/v0.9.0/setup.py"
  - "https://github.com/advisories/GHSA-v5gw-mw7f-84px"
  - "https://github.com/agronholm/anyio/tree/4.16.0"
  - "https://github.com/fastapi/fastapi/releases/tag/0.100.0"
  - "https://github.com/fastapi/fastapi/releases/tag/0.95.0"
  - "https://github.com/fastapi/fastapi/releases/tag/0.99.0"
  - "https://github.com/pydantic/pydantic/blob/v2.14.3/pydantic-core/Cargo.toml"
  - "https://github.com/pydantic/pydantic/blob/v2.14.3/pydantic-core/src/errors/types.rs"
  - "https://github.com/pydantic/pydantic/blob/v2.14.3/pydantic-core/src/validators/mod.rs"
  - "https://github.com/pydantic/pydantic/blob/v2.14.3/pydantic-core/src/validators/with_default.rs"
  - "https://github.com/pydantic/pydantic/tree/v2.14.3/pydantic-core"
  - "https://github.com/python-hyper/h11/tree/v0.16.0"
  - "https://grpc.io/docs/what-is-grpc/core-concepts/"
  - "https://owasp.org/projects/api-security-project/"
  - "https://peps.python.org/pep-0333/"
  - "https://peps.python.org/pep-3333/"
  - "https://pydantic.dev/articles/company-announcement"
  - "https://pydantic.dev/articles/pydantic-v2"
  - "https://pydantic.dev/articles/pydantic-v2-final"
  - "https://pypi.org/project/Hypercorn/0.18.0/"
  - "https://pypi.org/project/fastapi/0.1.0/"
  - "https://pypi.org/project/fastapi/0.162.0/"
  - "https://pypi.org/project/granian/2.8.7/"
  - "https://pypi.org/project/httpx/0.6.7/"
  - "https://pypi.org/project/pydantic-core/2.50.4/#files"
  - "https://pypi.org/project/pydantic/0.0.1/"
  - "https://pypi.org/project/pydantic/1.10.27/#files"
  - "https://pypi.org/project/pydantic/2.14.3/"
  - "https://pypi.org/project/starlette/0.1.0/"
  - "https://pypi.org/project/starlette/1.10.0/"
  - "https://pypi.org/project/uvicorn/0.1.0/"
  - "https://pypi.org/project/uvicorn/0.54.0/"
  - "https://www.python.org/doc/versions/"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://docs.rs/crate/jiter/0.18.0/source/src/errors.rs"
  - "https://docs.rs/crate/jiter/0.18.0/source/src/value.rs"
  - "https://fastapi.tiangolo.com/advanced/advanced-dependencies/"
  - "https://github.com/fastapi/fastapi/pull/14099"
---

# How Type Hints Reshaped Python APIs: PEP 484, Tom Christie's encode/Starlette/Uvicorn/httpx Ecosystem, Samuel Colvin's Pydantic v1 to Rust v2 Rewrite, and Sebastian Ramirez's FastAPI

> [!summary] Claim
> FastAPI turns Python type annotations and route metadata into request validation, dependency injection, response serialization, and OpenAPI, using Starlette for ASGI and Pydantic for the data contract.

Part of [History and Primary Sources](README.md) in [API Engineering](../README.md).

## TL;DR

FastAPI builds route and dependency descriptors from endpoint signatures, and Pydantic builds reusable validators and serializers from the declared types.
Validation covers the fields declared at each boundary, while authentication, authorization, resource limits, and business invariants require their own controls.
Blocking I/O inside an `async def` endpoint stalls its event loop, while FastAPI dispatches ordinary `def` endpoints through AnyIO's worker API.
ASGI decouples HTTP and WebSocket applications from the server, while native extensions have interpreter and platform ABI requirements.
For large pass-through bodies or latency-sensitive services, measure buffering and object construction against the service budget before choosing a model-driven request path.

## Mental model

```mermaid
flowchart TD
    Client["HTTP client"] -->|"HTTP/1.x byte stream"| Uvicorn["Uvicorn<br/>h11 or httptools"]
    Uvicorn -->|"scope and http.request events"| Starlette["Starlette<br/>middleware, request and routing"]
    Starlette --> FastAPI["FastAPI/APIRoute<br/>decode body and resolve dependencies"]
    FastAPI -->|"Parsed values via validate_python"| Pydantic["Pydantic TypeAdapter<br/>pydantic-core validator"]
    Pydantic -->|"Request validation errors"| Error["FastAPI exception handler<br/>422 with detail"]
    Pydantic -->|"Validated arguments"| Dispatch{"Endpoint callable"}
    Dispatch -->|"async def"| Loop["Await on event-loop thread"]
    Dispatch -->|"def"| Worker["AnyIO worker thread"]
    Loop --> Response["FastAPI response handling"]
    Worker --> Response
    Response -->|"Default response field: JSON bytes"| Send["ASGI response messages"]
    Response -->|"Custom response class or no response field"| Send
    Response -->|"Explicit Response: call it directly"| Send
    Error --> Send
    Send --> Uvicorn
    Uvicorn -->|"HTTP/1.x response bytes"| Client
```

Uvicorn decodes HTTP/1.x framing and gives the Starlette-based FastAPI application an ASGI scope and event callables.
Routing selects the route, then FastAPI extracts parameter values, decodes an ordinary JSON body through Starlette, and recursively resolves dependencies.
Pydantic validates the resulting Python values, and FastAPI aggregates input errors before deciding whether to call the endpoint.
The endpoint runs on the event-loop thread or in an AnyIO worker, depending on the callable.
For a normal return value with a response field and default response class, FastAPI validates the output and serializes it directly to JSON bytes before emitting ASGI response messages.

## How it works

### The Typing Revolution: PEP 484 to PEP 649

Guido van Rossum, Jukka Lehtosalo, and Lukasz Langa created [PEP 484](https://peps.python.org/pep-0484/) in September 2014 for Python 3.5.
Its primary goal is static analysis, and the interpreter leaves enforcement to third-party tools or libraries.
[PEP 526](https://peps.python.org/pep-0526/) added variable annotation syntax in Python 3.6, with runtime introspection for simple module and class annotations and different rules for function locals.
[PEP 593](https://peps.python.org/pep-0593/) added `typing.Annotated` in Python 3.9.
A tool that does not understand particular metadata treats the annotation as the underlying type.
At runtime `typing.get_type_hints(..., include_extras=True)` preserves that metadata, and FastAPI's `analyze_param()` inspects `Annotated` arguments for markers such as `Path()`, `Query()`, `Header()`, and `Depends()` (fastapi 0.162.0 fastapi/dependencies/utils.py, analyze_param).
FastAPI introduced `Annotated` support for parameters and dependencies in [0.95.0](https://github.com/fastapi/fastapi/releases/tag/0.95.0).

```python
# Simplified excerpt showing the order route's path constraint and tenant query.
order_id: Annotated[int, Path(ge=1, le=999999, description="Order identifier")]
tenant: Annotated[str, Query(min_length=2)] = "default"
```

[PEP 563](https://peps.python.org/pep-0563/) introduced opt-in stringification of annotations in Python 3.7 through `from __future__ import annotations`.
A consumer that evaluates a string later may lack the local namespace or names guarded by `TYPE_CHECKING`.
[PEP 649](https://peps.python.org/pep-0649/) and [PEP 749](https://peps.python.org/pep-0749/) made deferred evaluation the default in Python 3.14.
The compiler generates a callable `__annotate__` for annotated objects, and a successful value evaluation through the `__annotations__` descriptor is cached.
The generated callable can capture relevant lexical bindings, while evaluation can still fail when a referenced name is unavailable.
PEP 749 also defines `annotationlib` formats for values, forward references, and strings, and retains stringification for modules using the future import.

### Tom Christie and the encode Ecosystem: ASGI 3.0, Uvicorn, Starlette, and HTTPX

[PEP 333](https://peps.python.org/pep-0333/) and [PEP 3333](https://peps.python.org/pep-3333/) define WSGI as a synchronous HTTP application interface with an iterable response.
That iterable can stream an HTTP response such as server-sent events, while WebSocket messaging and HTTP/2 stream multiplexing have no WSGI application interface of their own.
Django Channels and Daphne helped establish the [ASGI interface](https://channels.readthedocs.io/en/latest/asgi.html), and the [ASGI 3.0 specification](https://asgi.readthedocs.io/en/latest/specs/main.html) standardized the single-callable application in March 2019.
Tom Christie's releases of [Uvicorn 0.1.0](https://pypi.org/project/uvicorn/0.1.0/) in April 2018 and [Starlette 0.1.0](https://pypi.org/project/starlette/0.1.0/) in June 2018 illustrate the separation between server and application toolkit.

```python
# Simplified excerpt of the ASGI 3.0 application signature.
async def app(scope: Scope, receive: Receive, send: Send) -> None:
    ...
```

Under the [ASGI HTTP and WebSocket sub-specification](https://asgi.readthedocs.io/en/latest/specs/www.html), an HTTP scope lives for one request, including each request on a reused or multiplexed connection.
For HTTP, `scope["type"]` is `"http"`, `path` is decoded, `query_string` is bytes, and headers are byte pairs that preserve duplicates.
A WebSocket scope lives for the socket and carries events such as `websocket.connect` and `websocket.receive`.
A [lifespan scope](https://asgi.readthedocs.io/en/latest/specs/lifespan.html) lets the application initialize and tear down resources for the server's event loop.
The application calls `await receive()` to read events such as `http.request` with `body` and `more_body`, and calls `await send(message)` to emit `http.response.start` and `http.response.body`.

HTTP/1.1 supplies a request line ending in `\r\n`, header lines ending in `\r\n`, an empty line, and a body when framing calls for one (RFC 9112 Sections 2.1, 3, and 6).
`Content-Length` can delimit a body in octets, and chunked transfer coding uses a hexadecimal chunk size and `\r\n` delimiters (RFC 9112 Sections 6.2, 6.3, and 7.1).
The ASGI server removes chunk framing before passing body bytes to the application, and ASGI event boundaries need not align with network reads or wire chunks.

Uvicorn 0.54.0 selects its loop and HTTP parser independently (as of 2026-11).
Automatic selection tries `uvloop` and falls back to `asyncio`, while the HTTP choice tries `httptools` and falls back to the pure-Python `h11` implementation (uvicorn 0.54.0 uvicorn/loops/auto.py, auto_loop_factory) (uvicorn 0.54.0 uvicorn/protocols/http/auto.py, AutoHTTPProtocol).
The `httptools` 0.9.0 request parser wraps `llhttp`, while its URL parser uses the older `http-parser` library. [httptools build source](https://github.com/MagicStack/httptools/blob/v0.9.0/setup.py)
Uvicorn fills in the HTTP scope through parser callbacks, accumulates request body data, and applies read backpressure as the buffer grows (uvicorn 0.54.0 uvicorn/protocols/http/httptools_impl.py, HttpToolsProtocol.on_headers_complete and HttpToolsProtocol.on_body).
When enabled, its lifespan handler sends `lifespan.startup` and waits for the startup outcome before the server starts accepting requests, including when sockets were supplied already open (uvicorn 0.54.0 uvicorn/lifespan/on.py, LifespanOn.startup) (uvicorn 0.54.0 uvicorn/server.py, Server.startup).

Starlette compiles route templates to regular expressions with named captures and calls converters on the captures before merging them into `scope["path_params"]` (starlette 1.10.0 starlette/routing.py, compile_path and Route.matches).

```python
# Simplified excerpt from Starlette's routing source.
PARAM_REGEX = re.compile("{([a-zA-Z_][a-zA-Z0-9_]*)(:[a-zA-Z_][a-zA-Z0-9_]*)?}")

def compile_path(
    path: str,
) -> tuple[Pattern[str], str, dict[str, Convertor[Any]]]:
    ...
```

`PARAM_REGEX` recognizes template tokens, and the chosen converter determines which characters the corresponding URL segment can match.
For example, the default `str` converter uses `[^/]+` and `int` uses `[0-9]+` (starlette 1.10.0 starlette/convertors.py, StringConvertor and IntegerConvertor).
`Request.stream()` consumes ASGI body events, `Request.body()` joins and caches them, and `Request.json()` calls `json.loads()` on the resulting bytes (starlette 1.10.0 starlette/requests.py, Request).
`Response.init_headers()` fills in applicable `Content-Type` and `Content-Length` headers, and `Response.__call__()` sends headers and a complete body (starlette 1.10.0 starlette/responses.py, Response.init_headers and Response.__call__).
Multi-event response streaming uses `StreamingResponse` (starlette 1.10.0 starlette/responses.py, StreamingResponse).
Starlette's signed cookie sessions are an explicit middleware feature (starlette 1.10.0 starlette/middleware/sessions.py, SessionMiddleware).

Christie's [HTTPX](https://pypi.org/project/httpx/0.6.7/) appeared on PyPI in 2019.
HTTPX 0.28.1 offers synchronous and asynchronous clients and optional HTTP/2 via the network transport (httpx 0.28.1 httpx/_client.py, Client.__init__ and AsyncClient.__init__).
`ASGITransport.handle_async_request()` instead builds an HTTP scope and calls the app in process, collecting response chunks without exercising a socket, protocol parser, or lifespan startup (httpx 0.28.1 httpx/_transports/asgi.py, ASGITransport.handle_async_request).

### Samuel Colvin's Pydantic: The Python v1 Era to the Rust v2 Revolution

Samuel Colvin published [Pydantic 0.0.1](https://pypi.org/project/pydantic/0.0.1/) in May 2017.
Pydantic v1 used Python model and field machinery, with Cython-compiled distributions available. [Pydantic v1 release files](https://pypi.org/project/pydantic/1.10.27/#files)
Its `ModelMetaclass` builds `__fields__`, and the default JSON path in `BaseModel.parse_raw()` decodes input with the configured loader, `json.loads()` by default, before validating the Python object graph (pydantic 2.14.3 pydantic/v1/main.py, ModelMetaclass and BaseModel.parse_raw) (pydantic 2.14.3 pydantic/v1/config.py, BaseConfig).
V1 already supported strict field types such as `StrictInt` (pydantic 2.14.3 pydantic/v1/types.py, StrictInt).

Colvin announced the [company](https://pydantic.dev/articles/company-announcement) in February 2023, after sharing the [v2 design](https://pydantic.dev/articles/pydantic-v2) in July 2022.
[Pydantic 2.0](https://pydantic.dev/articles/pydantic-v2-final) was released in June 2023.
V2 puts Python class introspection and schema generation in `pydantic` and delegates validation and serialization to the Rust/PyO3 `pydantic-core` extension.
`CoreSchema` is a structured Python mapping describing fields, constraints, and hooks.
`GenerateSchema` produces it, and `complete_model_class()` installs the schema, validator, and serializer on a completed model class (pydantic 2.14.3 pydantic/_internal/_generate_schema.py, GenerateSchema) (pydantic 2.14.3 pydantic/_internal/_model_construction.py, complete_model_class).

```python
# Simplified excerpt of the relevant BaseModel class attributes.
class BaseModel(metaclass=_model_construction.ModelMetaclass):
    __pydantic_core_schema__: ClassVar[CoreSchema]
    __pydantic_serializer__: ClassVar[SchemaSerializer]
    __pydantic_validator__: ClassVar[SchemaValidator | PluggableSchemaValidator]
```

Pydantic can defer schema construction or rebuild a model after a forward reference becomes resolvable (pydantic 2.14.3 pydantic/main.py, BaseModel and BaseModel.model_rebuild).
On the Rust side, `SchemaValidator` builds a graph of specialized validators, such as `ModelFieldsValidator` and `IntValidator`, and `SchemaSerializer` builds the serialization machinery (pydantic-core 2.50.4 src/validators/mod.rs, SchemaValidator and build_validator) (pydantic-core 2.50.4 src/validators/model_fields.rs, ModelFieldsValidator) (pydantic-core 2.50.4 src/validators/int.rs, IntValidator) (pydantic-core 2.50.4 src/serializers/mod.rs, SchemaSerializer).
Python validators and model construction can still call Python code.

Current direct JSON validation builds a Rust `jiter::JsonValue` before walking it with the schema validator (pydantic-core 2.50.4 src/validators/mod.rs, SchemaValidator.validate_json and SchemaValidator._validate_json).
This avoids the up-front Python tree from `json.loads()` for a model, while field values and final objects can still allocate in Python.
The v2.0 release introduced the direct JSON validation API, and the [JSON documentation](https://docs.pydantic.dev/latest/concepts/json/) dates the switch to `jiter` to v2.5.
The direct path can reduce parsing and allocation overhead, with gains depending on payload shape and custom Python validators.

V2 supports per-call, per-field, and model-level strictness.
For an integer target, lax Python validation accepts `"123"` and strict Python validation rejects it.
[Strict JSON validation](https://docs.pydantic.dev/latest/concepts/strict_mode/) can still accept JSON strings for types such as `date` because JSON has no date token.
`TypeAdapter` can validate and serialize standalone types such as `list[dict[str, int]]` without a wrapper model (pydantic 2.14.3 pydantic/type_adapter.py, TypeAdapter).
Its JSON Schema output targets Draft 2020-12, the basis of the OpenAPI 3.1 Schema Object dialect (OpenAPI 3.1.0, Schema Object). [Pydantic JSON Schema documentation](https://docs.pydantic.dev/latest/concepts/json_schema/)

### Sebastian Ramirez's FastAPI: The Architectural Synthesis

Sebastian Ramirez published [FastAPI 0.1.0](https://pypi.org/project/fastapi/0.1.0/) in December 2018.
His [account of the design](https://fastapi.tiangolo.com/alternatives/) traces APIStar's type-driven validation and OpenAPI, Pydantic's Python type declarations, and Starlette's ASGI foundation.
The first FastAPI release predates the Pydantic v2 Rust rewrite.
FastAPI [0.99.0](https://github.com/fastapi/fastapi/releases/tag/0.99.0) moved to OpenAPI 3.1, and [0.100.0](https://github.com/fastapi/fastapi/releases/tag/0.100.0) added Pydantic v2 support.

A route signature supports static type checking, runtime extraction and validation, and generation of API documentation.
FastAPI assembles OpenAPI from routes, parameter and response fields, dependency metadata, and API configuration (fastapi 0.162.0 fastapi/applications.py, FastAPI.openapi) (fastapi 0.162.0 fastapi/openapi/utils.py, get_openapi).
The default `/openapi.json` document advertises OpenAPI 3.1.0, and `/docs` and `/redoc` serve Swagger UI and ReDoc (fastapi 0.162.0 fastapi/applications.py, FastAPI.__init__ and FastAPI.setup).
OpenAPI's Schema Object extends a JSON Schema 2020-12 dialect, while operation metadata supplies HTTP semantics beyond the schemas (OpenAPI 3.1.0, Path Item Object, Operation Object, and Schema Object).

#### 1. Routing and Handler Generation

`FastAPI` subclasses Starlette's `Starlette` and delegates path operation registration to its router (fastapi 0.162.0 fastapi/applications.py, FastAPI).
The default route class is `APIRoute`, whose handler is constructed with `get_request_handler()` (fastapi 0.162.0 fastapi/routing.py, APIRoute and get_request_handler).
`get_dependant()` analyzes the endpoint signature and populates a `Dependant` with dependency nodes and fields grouped by input location (fastapi 0.162.0 fastapi/dependencies/utils.py, get_dependant) (fastapi 0.162.0 fastapi/dependencies/models.py, Dependant).
Request and response objects can be injected directly.
Parameters that need validation use a `ModelField` backed by a Pydantic `TypeAdapter` (fastapi 0.162.0 fastapi/_compat/v2.py, ModelField).

#### 2. Wire Extraction and Dependency Resolution

For a normal body field, `get_request_handler()` reads the buffered request body, using Starlette's `Request.json()` for `application/json` and `application/*+json`.
With the default `strict_content_type=True`, a missing `Content-Type` leaves a nonempty body as bytes.
Form fields use `request.form()` and a close callback for parsed files (fastapi 0.162.0 fastapi/routing.py, get_request_handler).
`solve_dependencies()` walks dependencies recursively and collects parameter and body validation errors (fastapi 0.162.0 fastapi/dependencies/utils.py, solve_dependencies).
The per-request cache key is the callable, the sorted unique effective OAuth scopes when relevant, and the computed dependency scope or `""` (fastapi 0.162.0 fastapi/dependencies/models.py, _get_cache_key).
`use_cache=False` bypasses lookup for that occurrence, and the solver still stores the result if the key has no entry.
Generator and async-generator dependencies enter an `AsyncExitStack` through `_solve_generator()` (fastapi 0.162.0 fastapi/dependencies/utils.py, _solve_generator).
The function-level stack exits before the response is sent, and the default request-level stack exits after the response callable finishes (fastapi 0.162.0 fastapi/routing.py, request_response).
Each stack unwinds in reverse order.
FastAPI 0.118.0 restored cleanup after response sending for generator dependencies so a `StreamingResponse` could keep using the resource. [Upstream regression fix](https://github.com/fastapi/fastapi/pull/14099)
FastAPI 0.121.0 added explicit `Depends(scope="function")` for early generator cleanup. [Advanced dependencies](https://fastapi.tiangolo.com/advanced/advanced-dependencies/)

```python
# Simplified excerpt of FastAPI's ModelField.validate error handling.
try:
    return (
        self._type_adapter.validate_python(value, from_attributes=True),
        [],
    )
except ValidationError as exc:
    return None, _regenerate_error_with_loc(
        errors=exc.errors(include_url=False), loc_prefix=loc
    )
```

FastAPI's default `RequestValidationError` handler emits `422` with a `detail` array, and the validation location can include a list index such as `["body", "items", 0, "quantity"]` (fastapi 0.162.0 fastapi/exception_handlers.py, request_validation_exception_handler).
RFC 9110 Section 15.5.21 names the status `422 Unprocessable Content` and describes syntactically valid content whose instructions cannot be processed.
FastAPI also uses `422` for input errors outside that description, including invalid path parameters and JSON decode errors.

#### 3. Execution Offloading: Async vs Sync

FastAPI dispatches the endpoint in `run_endpoint_function()` (fastapi 0.162.0 fastapi/routing.py, run_endpoint_function).

```python
# Simplified excerpt of FastAPI's endpoint dispatch.
if is_coroutine:
    with _operation(name="endpoint", function=dependant.call):
        return await dependant.call(**values)
else:
    return await run_in_threadpool(
        _run_sync_endpoint, function=dependant.call, arguments=values
    )
```

An `async def` endpoint runs on the event-loop thread.
A `def` endpoint uses Starlette's `run_in_threadpool()`, which delegates to `anyio.to_thread.run_sync()` (starlette 1.10.0 starlette/concurrency.py, run_in_threadpool).
This keeps blocking synchronous work off the event-loop thread while introducing worker scheduling and capacity-limiter contention.
Synchronous functions called directly by application code inside an `async def` handler still run on the event-loop thread.

#### 4. Response Serialization and Filtering

FastAPI can derive a response field from an explicit `response_model` or an eligible return annotation (fastapi 0.162.0 fastapi/routing.py, _populate_api_route_state).
`serialize_response()` validates a normal return value against that field and raises `ResponseValidationError` on a mismatch (fastapi 0.162.0 fastapi/routing.py, serialize_response).
With a response field and the default response class, FastAPI uses Pydantic's `dump_json()` path and puts JSON bytes in a Starlette `Response` (fastapi 0.162.0 fastapi/_compat/v2.py, ModelField.serialize_json) (fastapi 0.162.0 fastapi/routing.py, get_request_handler).
An explicitly configured response class can receive JSON-compatible Python values, and a normal return value without a response field falls back to `jsonable_encoder()`.
When an endpoint returns a `Response` instance, FastAPI uses that response directly.
In the lab, the response model omits internal record keys, so clients receive only the declared subset.

## Numbers and limits

These are pinned source defaults and protocol contracts (as of 2026-11).

| Parameter / Metric | Value | Unit | Boundary Type | Operational Consequence and Source |
|---|---|---|---|---|
| Default AnyIO asyncio worker limiter | `40` | capacity tokens | Concurrency default | Limits concurrent worker calls sharing the default limiter (anyio 4.16.0 anyio/_backends/_asyncio.py, AsyncIOBackend.current_default_thread_limiter) |
| Starlette multipart text fields | `1000` | fields per form | Count default | Configurable via `Request.form()` (starlette 1.10.0 starlette/requests.py, Request.form) |
| Starlette multipart files | `1000` | files per form | Count default | Separate from text field count (starlette 1.10.0 starlette/formparsers.py, MultiPartParser.on_headers_finished) |
| Starlette multipart text part size | `1024 * 1024` (1 MiB) | bytes per text part | Size default | Checked during non-file part accumulation (starlette 1.10.0 starlette/formparsers.py, MultiPartParser.__init__ and MultiPartParser.on_part_data) |
| Starlette multipart file spool threshold | `1024 * 1024` (1 MiB) | bytes per file | Disk rollover threshold | `SpooledTemporaryFile` rolls over above this size (starlette 1.10.0 starlette/formparsers.py, MultiPartParser) |
| Uvicorn `h11` incomplete-event buffer | `16 * 1024` (16 KiB) | bytes | Parser default | Limits an incomplete event's buffer, with override `--h11-max-incomplete-event-size` (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.__init__) (h11 0.16.0 h11/_connection.py, DEFAULT_MAX_INCOMPLETE_EVENT_SIZE and Connection.next_event) |
| Uvicorn request read high-water mark | `65536` (64 KiB) | bytes | Backpressure threshold | A larger buffered body pauses transport reads until consumption resumes them (uvicorn 0.54.0 uvicorn/protocols/http/flow_control.py, HIGH_WATER_LIMIT) |
| Direct JSON parser recursion guard | `200` | internal depth limit | Parser default | The pinned core uses `jiter` 0.18.0 with `DEFAULT_RECURSION_LIMIT` in value parsing. [Constant](https://docs.rs/crate/jiter/0.18.0/source/src/errors.rs), [parser](https://docs.rs/crate/jiter/0.18.0/source/src/value.rs) |
| FastAPI dependency cache lifetime | One request | request | Lifecycle bound | Shared across the resolver for that request (fastapi 0.162.0 fastapi/dependencies/utils.py, solve_dependencies) |

## Portability

The table distinguishes published runtime and protocol support from the single in-process lab run (as of 2026-11).
The [CPython release index](https://www.python.org/doc/versions/) establishes the matrix target versions, and the [Pydantic core release files](https://pypi.org/project/pydantic-core/2.50.4/#files) establish wheel availability.
The review executed the workspace interpreter row only.

| Runtime / Engine | Target Version | Status | Evidence / Verification Method | Technical Caveat / Invariant |
|---|---|---|---|---|
| CPython 3.12 | `3.12.16` | Published support | [FastAPI](https://pypi.org/project/fastapi/0.162.0/), [Starlette](https://pypi.org/project/starlette/1.10.0/), and `cp312` core wheels | Wheel tags identify the minor-version ABI |
| CPython 3.13 | `3.13.18` | Published support | FastAPI and Starlette classifiers and `cp313` core wheels | Free-threaded builds use a separate ABI |
| CPython 3.14 | `3.14.10` | Published support | FastAPI and Starlette classifiers and `cp314` core wheels | Deferred annotations per PEP 649 and PEP 749 |
| Workspace CPython | `3.14.6` | Lab run captured | See Worked example | macOS arm64 with in-process HTTP transport |
| CPython 3.15 | `3.15.2` | Packaging evidence | Starlette and [Pydantic](https://pypi.org/project/pydantic/2.14.3/) list 3.15 and core publishes `cp315` wheels | FastAPI 0.162.0 metadata lists classifiers through 3.14 |
| CPython 3.15 free-threaded | `3.15.2t` matrix label | Packaging evidence | Core release includes `cp315t` ABI wheels and [CPython documents extension requirements](https://docs.python.org/3.14/howto/free-threading-extensions.html) | An extension without a free-threading declaration can re-enable the GIL |
| Uvicorn | `0.54.0` | Published implementation | [Release](https://pypi.org/project/uvicorn/0.54.0/) and pinned configuration | HTTP/1.x and WebSockets, with optional `uvloop` and `httptools` |
| Hypercorn | `0.18.0` | Published implementation | [Release](https://pypi.org/project/Hypercorn/0.18.0/) and pinned configuration | HTTP/1, HTTP/2, and optional HTTP/3 via the `h3` extra and QUIC listener |
| Granian | `2.8.7` | Published implementation | [Release](https://pypi.org/project/granian/2.8.7/) and pinned HTTP modes | Rust/PyO3 server with ASGI and HTTP/1 and HTTP/2 modes |
| HTTP/1.1 | RFC 9112 | Uvicorn, Hypercorn, Granian | Server releases above and RFC 9112 Sections 2.1 and 7.1 | Message framing uses a byte stream |
| HTTP/2 | RFC 9113 | Hypercorn, Granian | Server releases above and RFC 9113 Sections 3 and 5 | Streams multiplex over a single connection |
| HTTP/3 over QUIC | RFC 9114 | Hypercorn with optional QUIC support | Hypercorn release above and RFC 9114 Section 3.1 | QUIC over UDP with a TLS handshake and `h3` ALPN |
| Debian Trixie and Alpine musl | Contract container legs | Packaging evidence | Core release publishes `manylinux` and `musllinux` wheels | Neither container leg was executed in this review |

## Worked example

The [implementation](../labs/src/api_labs/f23_history_and_primary_sources/type_driven_api_stack.py) contains a raw ASGI app and a FastAPI order endpoint, and the [pytest module](../labs/tests/f23_history_and_primary_sources/test_the_origin_and_architecture_of_pydantic_starlette_and_fastapi.py) exercises them in memory.
The excerpt contrasts the explicit direct-JSON entry point with the normal FastAPI request path and shows the response model boundary.

```python
# Simplified excerpt from type_driven_api_stack.py (imports and dependency definitions omitted).
class OrderItem(BaseModel):
    """Line item in an order."""

    sku: str = Field(..., min_length=3, max_length=32)
    quantity: int = Field(..., gt=0, le=1000)
    unit_price: float = Field(..., gt=0.0)


class OrderCreate(BaseModel):
    """Input payload for order creation."""

    customer_id: str = Field(..., min_length=1)
    items: list[OrderItem] = Field(..., min_length=1)
    priority: bool = False

    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class OrderResponse(BaseModel):
    """Serialized output schema for an order."""

    order_id: int
    customer_id: str
    items_count: int
    total_amount: float
    status: str

    model_config = ConfigDict(from_attributes=True)


def parse_order_direct_json(raw_json: bytes) -> OrderCreate:
    """Validate raw JSON bytes directly via SchemaValidator without intermediate dicts."""
    adapter = TypeAdapter(OrderCreate)
    return adapter.validate_json(raw_json)


def create_app() -> FastAPI:
    """Build and configure the FastAPI application."""
    app = FastAPI(
        title="Type-Driven API Engine",
        version="1.0.0",
        lifespan=lifespan,
    )

    @app.post(
        "/orders/{order_id}",
        response_model=OrderResponse,
        status_code=status.HTTP_201_CREATED,
    )
    async def create_order_endpoint(
        order_id: Annotated[int, Path(ge=1, le=999999, description="Order identifier")],
        payload: OrderCreate,
        _session: Annotated[dict[str, Any], Depends(get_db_session)],
        auth: Annotated[dict[str, str], Depends(get_auth_context)],
        tenant_check: Annotated[str, Depends(get_tenant_id)],  # Shared cache
    ) -> dict[str, Any]:
        total = sum(item.quantity * item.unit_price for item in payload.items)
        record = {
            "order_id": order_id,
            "customer_id": payload.customer_id,
            "items_count": len(payload.items),
            "total_amount": round(total, 2),
            "status": "pending",
            "internal_secret": "do_not_leak",
            "tenant": tenant_check,
            "role": auth["role"],
        }
        order_db[order_id] = record
        return record

    return app
```

The suite checks raw ASGI messages, path regexes, direct validation and strictness, FastAPI input errors and response filtering, generator cleanup, thread dispatch, and OpenAPI generation.
The route reaches `get_tenant_id` through `get_auth_context` and directly, and the test asserts that it ran once per request and that the generator dependency opened before it closed.
The final single run used an Apple M3 Pro (`Mac15,7`, arm64), macOS 27.3 (Darwin `27.3.0`), and the installed CPython `3.14.6` environment (as of 2026-11).
Run from `labs/` with `PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -m pytest -p no:cacheprovider tests/f23_history_and_primary_sources/test_the_origin_and_architecture_of_pydantic_starlette_and_fastapi.py -q`.

```text
.......                                                                  [100%]
7 passed in 0.47s
```

## Pitfalls

> [!warning] Event loop starvation via blocking I/O in `async def` endpoints
> - Trigger is a blocking synchronous call such as `time.sleep()` on the event-loop thread.
> - Symptom is delayed work for other requests on that event loop while the call runs.
> - Fix is an async driver, a sync endpoint, or explicit offloading with a bounded worker policy.

> [!warning] Upstream ContextVar propagation across `BaseHTTPMiddleware`
> - Trigger is setting a `ContextVar` in an endpoint and reading it upstream after `call_next()`.
> - Symptom is that the middleware reads its original context because Starlette runs the downstream application in a child task (starlette 1.10.0 starlette/middleware/base.py, BaseHTTPMiddleware.__call__).
> - Fix is to use pure ASGI middleware for same-task propagation or put request-local state in `scope` when it must be shared explicitly, as described in the [middleware limitations](https://github.com/Kludex/starlette/blob/1.10.0/docs/middleware.md#limitations).

> [!warning] Shared mutable state via `Depends(..., use_cache=True)`
> - Trigger is returning a mutable value that multiple branches resolve under the same dependency cache key.
> - Symptom is that one branch sees mutations made by another branch within the request.
> - Fix is to treat cached values as immutable or use `Depends(dependency_factory, use_cache=False)` where a fresh value is required.

> [!warning] Annotation evaluation failure with `from __future__ import annotations`
> - Trigger is a forward annotation whose referenced name is absent from the namespace used for resolution.
> - Symptom can be an unresolved model or adapter and a `PydanticUserError` when validation is attempted (pydantic 2.14.3 pydantic/_internal/_mock_val_ser.py, MockValSer).
> - Fix is to make the referenced type available at runtime and rebuild the model or adapter when necessary.

> [!warning] Multipart resource exhaustion and header parsing
> - Trigger is allowing unbounded upload work or using affected parser releases on form endpoints.
> - The [Starlette multipart count advisory](https://github.com/Kludex/starlette/security/advisories/GHSA-74m5-2c7w-9w3x) records excessive resource use from unlimited parts, fixed in Starlette 0.25.0, and the [non-file part advisory](https://github.com/Kludex/starlette/security/advisories/GHSA-f96h-pmfr-66vw) covers CVE-2024-47874, fixed in 0.40.0.
> - The separate [python-multipart advisory](https://github.com/Kludex/python-multipart/security/advisories/GHSA-2jv5-9r88-3w3p) records `Content-Type` parsing ReDoS, CVE-2024-24762, fixed in python-multipart 0.0.7.
> - Fix is to use patched parsers and enforce an overall request size limit in addition to per-part bounds.

> [!warning] Mutable defaults during a Pydantic v1 to v2 migration
> - Trigger is assuming that a model, a handwritten constructor, and a custom default object all have identical default allocation semantics.
> - Both Pydantic versions handle ordinary list defaults by creating independent copies, while a factory makes the intended construction explicit (pydantic 2.14.3 pydantic/v1/fields.py, ModelField.get_default) (pydantic-core 2.50.4 src/validators/with_default.rs, WithDefaultValidator.default_value).
> - Use `Field(default_factory=list)` when each instance should start with a fresh list.

## Security and robustness

The HTTP server controls parsing and backpressure, Starlette manages the ASGI request, and FastAPI applies declared validation and application-supplied policies.

### Threat Model and Boundary Enforcement

- Mass assignment is part of OWASP API3:2023.
  A request schema using `extra="forbid"` rejects undeclared fields, while a separate response model limits the public representation.
  The write path still needs an explicit mapping and property-level authorization.
- Type confusion is controlled at each parsing boundary.
  For an integer identifier, choose strictness to fit the wire representation, since a query parameter normally arrives as text.
  Enforce business rules after validation and use parameterized database queries independently of the validator.
- Broken Object Level Authorization is OWASP API1:2023.
  A `Depends()` guard can resolve the authenticated principal and enforce access to the requested object before handler execution.
  Include the tenant or owner constraint in the resource lookup so a valid identifier alone grants no access. [OWASP API Security Top 10](https://owasp.org/projects/api-security-project/)

### Resource Exhaustion and Algorithmic Complexity Attacks (OWASP API4:2023)

1. Decoding and validation both consume resources.
   The `jiter` guard applies to direct Pydantic JSON validation, while the ordinary FastAPI path decodes with the standard library before schema validation.
2. `Request.body()` buffers the complete ordinary body in memory, while multipart file parts can roll over to temporary storage.
   Set a request size policy before decoding with Starlette's `RequestBodyLimitMiddleware` or at ingress (starlette 1.10.0 starlette/middleware/body_limit.py, RequestBodyLimitMiddleware).
   Set separate file, disk, and concurrency budgets where uploads are allowed.
3. Bound string lengths, list sizes, and expensive downstream operations according to the endpoint's actual cost.
   A field bound applies after parsing and pairs with an earlier byte limit.
   FastAPI validation errors can contain submitted values under `input`, so scrub sensitive fields before logging error details. [OWASP API4:2023](https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption/)

## The principal's view

Use FastAPI when a common schema pipeline can keep API behavior, generated documentation, and client integration aligned across teams.
Treat OpenAPI as a versioned public contract, and review schema diffs when changing aliases, required fields, response models, or serialization rules.
Measure the trade-off with real payloads and deployment topology, including network and proxy behavior, tail latency, worker contention, and memory under concurrent load.
An in-process HTTPX test is a contract check that exercises the application without those deployment costs.

1. For public or partner JSON APIs, shared models and OpenAPI shorten integration cycles, while independent compatibility review still matters for consumers that upgrade less often.
2. For I/O-heavy paths, asynchronous drivers let the event loop make progress while requests wait.
   Sync adapters can be useful for legacy callers, with throughput constrained by worker capacity and downstream pools.
   CPU-heavy Python work on the event loop still delays unrelated requests.
3. For streaming gateways, use a streaming response or a mounted ASGI application where buffering and model construction are unnecessary.
   Evaluate a native server or service implementation when measured resource use exceeds the service budget.
   Use gRPC and Protobuf for a service contract that benefits from typed stubs and streaming across languages, while accounting for the client and operational cost of a different protocol. [gRPC core concepts](https://grpc.io/docs/what-is-grpc/core-concepts/)

## Interview questions

> [!question] L5: What happens when an endpoint is declared with `def` instead of `async def` in FastAPI?
>
> > [!success]- Answer
> > FastAPI classifies the callable while building the request handler.
> > It awaits an async endpoint on the event-loop thread and delegates an ordinary sync endpoint to Starlette's `run_in_threadpool()`.
> > AnyIO's asyncio backend defaults to `40` capacity tokens for concurrent calls sharing the default worker limiter.
> >
> > Follow-up: Why does a blocking database call inside an `async def` endpoint still stall other requests?

> [!question] L5: How can Pydantic v2's `validate_json` reduce work compared with v1's `parse_raw`?
>
> > [!success]- Answer
> > The v1 default loader made a Python object tree with `json.loads()` before model validation.
> > V2 direct validation parses the bytes into a Rust `jiter::JsonValue` and validates that tree, producing Python values as the schema requires.
> > This removes eager conversion of the whole input into a Python tree and leaves the cost of model construction and custom Python hooks.
> >
> > Follow-up: Why can a strict JSON validator accept a string for a `date` field?

> [!question] L6: Explain how FastAPI resolves a tree of nested dependencies declared via `Depends()`.
>
> > [!success]- Answer
> > FastAPI builds `Dependant` nodes from signatures when it configures the route.
> > Per request it recursively resolves the dependencies and can reuse cached values for matching callable, relevant OAuth scopes, and computed scope.
> > Generator dependencies register on a function or request exit stack according to their declared scope.
> > A function-scoped dependency cleans up before response sending, and the default request-scoped generator can remain alive through response streaming.
> >
> > Follow-up: What can go wrong if two dependencies receive the same mutable value?

> [!question] L6: Predict the output for `POST /users/abc` with `Content-Type: application/json` and body `{"name": "Alice"}`.
>
> ```python
> # Simplified excerpt illustrating an unconstrained Starlette path converter.
> @app.post("/users/{user_id}")
> async def create_user(user_id: int, payload: dict[str, str]):
>     return {"user_id": user_id, "data": payload}
> ```
>
> > [!success]- Answer
> > The route matches, and FastAPI returns `422` before calling the endpoint.
> > The response is `{"detail": [{"type": "int_parsing", "loc": ["path", "user_id"], "msg": "Input should be a valid integer, unable to parse string as an integer", "input": "abc"}]}` (pydantic-core 2.50.4 src/errors/types.rs, ErrorType.message_template_python).
> > With `"/users/{user_id:int}"` the converter would reject the path at routing time and an otherwise unmatched request would receive `404 Not Found` (RFC 9110 Section 15.5.5).
> >
> > Follow-up: How would you customize the request validation status and response shape globally?

> [!question] L6: Debug this API: Why does logging middleware read the original tracing ID after `await call_next(request)`?
>
> > [!success]- Answer
> > The endpoint updates a `ContextVar` in the child task created by `BaseHTTPMiddleware`.
> > That mutation stays in the child context, so the upstream middleware observes its previous value.
> > A pure ASGI middleware that awaits the app in the same task can observe the change if no intervening component introduces a task boundary.
> >
> > Follow-up: How can the middleware pass an explicit request-local value through the ASGI scope?

> [!question] L7: How does PEP 593's `Annotated` combine static typing and runtime metadata?
>
> > [!success]- Answer
> > A tool that has no interpretation for the metadata treats `Annotated[T, ...]` as `T`.
> > At runtime `__metadata__` exposes metadata and `typing.get_args()` also includes the underlying type as its first element.
> > FastAPI examines the extra arguments for `Path()`, `Depends()`, and similar markers when it builds the route.
> >
> > Follow-up: What changes for runtime inspection when a module still uses PEP 563 stringification on Python 3.14?

> [!question] L7: Trace an HTTP/1.1 request through Uvicorn, Starlette, and FastAPI.
>
> > [!success]- Answer
> > Uvicorn's selected HTTP parser frames the message, exposes the request metadata in an ASGI scope, and sends dechunked body bytes in ASGI events.
> > Starlette route matching performs converter-level checks and populates `path_params`.
> > For a JSON request body FastAPI uses Starlette's `Request.json()`, then resolves dependencies and validates the Python values with Pydantic.
> > FastAPI dispatches the callable, validates a modeled return value, and can serialize that value directly into JSON bytes before the response emits ASGI events.
> >
> > Follow-up: Which buffering decisions are made independently by the ingress proxy, Uvicorn, `Request.body()`, and the multipart file parser?

> [!question] L7+: How would you reduce allocation and tail latency on a hot route while retaining FastAPI for the rest of the service?
>
> > [!success]- Answer
> > Start with production-like measurements that identify body buffering, validation, serialization, or downstream work as the bottleneck.
> > For raw byte transfers, stream where possible or mount a specialized ASGI application with explicit limits and authorization.
> > An explicit `Response` can carry already serialized bytes, and the application then owns the advertised response contract.
> > Compare those changes and server choices under the same load, payload distribution, and concurrency budget.
> >
> > Follow-up: Which measurements would justify moving the route into a separate Rust or Go service?

## Related

Prerequisites: [[History-of-Async-Python-Select-Twisted-Tornado-Gevent-Yield-From-and-Asyncio]]

Next: [[The-Evolution-of-SQLAlchemy-From-0-1-to-1-4-Future-and-the-2-0-2-1-Typed-Async-Era]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]], [[History-of-Python-Web-Interfaces-CGI-Mod-Python-WSGI-PEP-333-3333-and-ASGI]], [[History-of-JSON-JSON-Schema-and-the-OpenAPI-Specification-Swagger-to-3-2]], [[Annotated-Primary-Source-Reading-Canon-for-Distinguished-API-Engineers]]

- Lab: `labs/tests/f23_history_and_primary_sources/test_the_origin_and_architecture_of_pydantic_starlette_and_fastapi.py`

## Further reading

- [PEP 484: Type Hints](https://peps.python.org/pep-0484/)
  Defines the static type-hinting conventions that runtime frameworks reuse.
- [PEP 526: Syntax for Variable Annotations](https://peps.python.org/pep-0526/)
  Defines where annotation syntax is valid and what is available at runtime.
- [PEP 593: Flexible Function and Variable Annotations](https://peps.python.org/pep-0593/)
  Defines how metadata travels with a type.
- [PEP 649: Deferred Evaluation of Annotations Using Descriptors](https://peps.python.org/pep-0649/)
  Defines the deferred execution model used in Python 3.14.
- [PEP 749: Implementing PEP 649](https://peps.python.org/pep-0749/)
  Specifies the implementation and `annotationlib` formats.
- [ASGI 3.0 Specification](https://asgi.readthedocs.io/en/latest/specs/main.html)
  Defines the server and application interface.
- [Starlette routing source](https://github.com/Kludex/starlette/blob/1.10.0/starlette/routing.py)
  Shows how route templates become compiled patterns and parameters.
- [Pydantic v2 design](https://pydantic.dev/articles/pydantic-v2)
  Records the architecture of the rewrite from its author.
- [FastAPI design influences](https://fastapi.tiangolo.com/alternatives/)
  Records how APIStar, Starlette, and Pydantic informed FastAPI.
- [RFC 9110: HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html)
  Defines the status codes and HTTP semantics exposed to clients.
- [OpenAPI 3.1.0](https://spec.openapis.org/oas/v3.1.0)
  Defines the API document structure and its JSON Schema dialect.
