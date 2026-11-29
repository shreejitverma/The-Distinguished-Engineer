---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc3875.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://peps.python.org/pep-0333/"
  - "https://peps.python.org/pep-3333/"
  - "https://peps.python.org/pep-0594/"
  - "https://peps.python.org/pep-0703/"
  - "https://asgi.readthedocs.io/en/latest/specs/main.html"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://asgi.readthedocs.io/en/latest/specs/lifespan.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2016-5387"
  - "https://httpoxy.org/"
  - "https://modwsgi.readthedocs.io/en/develop/user-guides/processes-and-threading.html"
  - "https://modpython.org/live/current/doc-html/introduction.html"
  - "https://modpython.org/live/current/doc-html/directives.html"
  - "https://attic.apache.org/projects/quetzalcoatl.html"
  - "https://channels.readthedocs.io/en/stable/topics/channel_layers.html"
  - "https://man7.org/linux/man-pages/man3/pthread_create.3.html"
  - "https://raw.githubusercontent.com/django/django/main/django/http/response.py"
  - "https://docs.djangoproject.com/en/stable/releases/3.0/"
  - "https://github.com/encode/uvicorn"
  - "https://github.com/django/asgiref"
  - "https://github.com/benoitc/gunicorn"
  - "https://github.com/pgjones/hypercorn"
  - "https://github.com/emmett-framework/granian"
---

# Twenty-Five Years of Python Web Interfaces: CGI, mod_python, PEP 333 (2003), PEP 3333 (Python 3 WSGI), Django Channels, and the ASGI 3.0 Specification

> [!summary] Claim
> Python web server interfaces evolved from fork-and-exec operating system process pipelines (RFC 3875 CGI) and coupled C-extension runtimes (mod_python) into a universal synchronous callable specification (PEP 333 and PEP 3333 WSGI), before fundamental concurrency bottlenecks forced an architectural paradigm shift to asynchronous message-passing state machines over connection scopes (ASGI 3.0).

Part of [History and Primary Sources](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: Python web interfaces progressed from process-isolated standard I/O streams in CGI to synchronous callable interfaces with response iterables in WSGI, and ultimately to asynchronous coroutine callables driven by bidirectional FIFO event channels (`receive` and `send`) over a per-connection `scope` dictionary in ASGI 3.0.
- Contract rule: WSGI binds a synchronous application to an `environ` dictionary and a `start_response` callback returning an iterable whose `close()` method must be invoked by the server, whereas ASGI 3.0 binds an asynchronous coroutine to a connection `scope` dictionary and two asynchronous message channels.
- Trap: Executing blocking synchronous operations or unadapted WSGI applications directly on an ASGI event loop starves the single-threaded asyncio runner, freezing all concurrent requests and health check probes.
- Portability fact: PEP 3333 mandates that `environ` keys and HTTP header strings be native Python `str` decoded strictly using ISO-8859-1 (Latin-1) to preserve raw byte fidelity without `UnicodeDecodeError`, whereas ASGI 3.0 operates directly on raw lowercased byte-pair tuples (`list[tuple[bytes, bytes]]`) for headers and raw `bytes` for stream bodies.
- When not to use it: Do not migrate battle-tested, CPU-bound, or synchronous relational database workloads to ASGI when Gunicorn with synchronous pre-forked WSGI workers provides simpler operational isolation, zero async context-switching overhead, and robust process recycling.

## Mental model

The diagram below contrasts the architectural execution models of CGI, WSGI, and ASGI across process boundaries, thread allocation, and event-driven concurrency.

```mermaid
flowchart TD
    subgraph CGI["CGI 1.1 (RFC 3875)"]
        A1["HTTP Request"] --> B1["Web Server (Apache httpd)"]
        B1 --> C1["fork() + execve() per request"]
        C1 --> D1["OS Child Process<br/>Py_InitializeEx() + Imports"]
        D1 --> E1["stdin (Body) / stdout (Headers + Body)"]
        E1 --> F1["Process Exits (no state kept)"]
    end

    subgraph WSGI["WSGI 1.0.1 (PEP 3333)"]
        A2["HTTP Request"] --> B2["WSGI Server (Gunicorn/uWSGI)"]
        B2 --> C2["Worker Process / Thread Pool"]
        C2 --> D2["app(environ, start_response)"]
        D2 --> E2["Synchronous Blocking Execution"]
        E2 --> F2["Iterable Yields Chunks -> iterable.close()"]
    end

    subgraph ASGI["ASGI 3.0 (asgiref spec, 2019)"]
        A3["HTTP / WS / Lifespan"] --> B3["ASGI Server (Uvicorn/Hypercorn/Granian)"]
        B3 --> C3["Event Loop (asyncio/uvloop, or Rust Tokio in Granian)"]
        C3 --> D3["await app(scope, receive, send)"]
        D3 --> E3["receive() <- http.request / disconnect"]
        D3 --> F3["send() -> http.response.start / body"]
    end
```

In CGI, every incoming HTTP request crosses an operating system process boundary: the web server calls `fork()` and `execve()`, forcing the CPython interpreter to cold-start, import modules, compile bytecode, allocate memory, and exit immediately upon writing to standard output.
In WSGI, the server eliminates process-spawn overhead by embedding a pool of long-lived worker processes or threads, invoking a synchronous application callable with an `environ` dictionary and a `start_response` callback, and pulling response chunks through an iterable until invoking its `close()` hook.
In ASGI 3.0, the server abandons the thread-per-request model entirely: a single-threaded asynchronous event loop manages thousands of concurrent connection scopes, dispatching each request to an asynchronous coroutine that reads discrete events from a non-blocking `receive` channel and pushes response events into an asynchronous `send` channel.

## How it works

### 1. The Common Gateway Interface (RFC 3875) and the Process Boundary

The Common Gateway Interface (CGI) 1.1 was published as the informational RFC 3875 in October 2004 to let HTTP servers delegate dynamic response generation to standalone executables.
Under RFC 3875 Section 3.1 (Server Responsibilities), the web server acts as an intermediary gateway between the network client and an independent script.
RFC 3875 Section 3.4 says only that the script "is invoked in a system-defined manner" and "will be invoked as an executable program", so `fork()` followed by `execve()` is how POSIX servers conventionally do it, not a wire-level requirement.
The server starts one script process per request and the process exits when the response is complete.

The request metadata is transferred to the child process via operating system environment variables (RFC 3875 Section 4.1).
The server parses the HTTP request line and maps components to standardized meta-variables:
- `REQUEST_METHOD`: The HTTP verb in uppercase (e.g., `GET`, `POST`).
- `SCRIPT_NAME`: The virtual path portion identifying the executing CGI script.
- `PATH_INFO`: The trailing resource path beyond `SCRIPT_NAME`.
- `QUERY_STRING`: The raw URL-encoded query string following the `?` delimiter.
- `CONTENT_LENGTH`: The decimal length of the request body in octets (RFC 3875 Section 4.1.2).
- `CONTENT_TYPE`: The MIME type of the entity body (RFC 3875 Section 4.1.3).
- `SERVER_NAME` and `SERVER_PORT`: The destination host and TCP port.
- `SERVER_PROTOCOL`: The HTTP version string (e.g., `HTTP/1.1`).

Incoming HTTP request headers are converted into environment variables according to RFC 3875 Section 4.1.18.
The server transforms each header name to uppercase, replaces all hyphens with underscores, and prepends the prefix `HTTP_`.
For example, the header `User-Agent: Mozilla/5.0` becomes `HTTP_USER_AGENT=Mozilla/5.0`, and `X-Request-ID: 42` becomes `HTTP_X_REQUEST_ID=42`.

The request payload and response stream are mapped directly to standard POSIX file descriptors:
- Standard Input (`sys.stdin` / file descriptor 0): RFC 3875 Section 4.2 specifies that when a request message-body is present (`CONTENT_LENGTH` is non-zero), the web server pipes the `<CONTENT_LENGTH>` body octets into the child process's standard input stream.
- Standard Output (`sys.stdout` / file descriptor 1): RFC 3875 Section 6 specifies that the script writes its response to standard output.
The output begins with a CGI header block composed of header lines (e.g., `Content-Type: text/html` or `Status: 404 Not Found`), each ended by the newline `NL` (RFC 3875 Section 2.2 says `NL` "need not be a single control character", and Section 7.2 sets it to `LF` on UNIX with servers also accepting `CR LF`), followed by an empty line, followed by the raw response body octets.
- Standard Error (`sys.stderr` / file descriptor 2): RFC 3875 does not define standard error handling (the text never mentions it), so where `stderr` goes is server-specific; servers commonly log it.

The fatal limitation of CGI is its operating system execution overhead.
Spawning a process for every HTTP hit triggers dynamic linking of `libpython`, execution of `Py_InitializeEx()`, loading of `site.py`, filesystem stat calls, parsing and compiling Python bytecode into `.pyc` caches, and establishing fresh TCP handshakes to database engines.
On an Apple M3 Pro (macOS 27.3, Darwin 27.3.0 arm64) under CPython 3.14.6, spawning a minimal `python3 -c "pass"` child process consumes `16.81 ms` per invocation (`10.32 ms` with `-S` omitting `site.py`).
Sequential single-core throughput is therefore bounded at `~59.5` requests per second for the interpreter start alone, before any application code runs.
Because the script process exits after each response, nothing survives across requests: connection pools, loaded modules, and caches are rebuilt every time.
The client-facing keep-alive connection is owned by the web server, not by the script, so the cost of CGI is per-request interpreter and connection setup, not an inability to keep the client socket open.

### 2. Embedded In-Process Accelerators: mod_python and Apache C Modules

To eliminate process spawning latency, `mod_python` (authored by Gregory Trubetskoy, copyright Apache Software Foundation and Trubetskoy per its documentation footer) embedded the Python interpreter in the Apache httpd process.
Instead of forking a child process per request, the Apache module loaded `libpython` into the Apache child processes' address space (mod_python 3.5.0 documentation, Introduction).

Apache processed requests through a structured C hook pipeline known as the Apache Request Processing Cycle.
`mod_python` exposed Python entry points for every phase of this pipeline:
- `PythonAuthenHandler`: Authentication against Apache user databases.
- `PythonAuthzHandler`: Authorization and group permission checks.
- `PythonAccessHandler`: IP-based host access control.
- `PythonHeaderParserHandler`: Early inspection of incoming HTTP headers.
- `PythonHandler`: Primary content generation handler (generating the response).
- `PythonLogHandler`: Custom transaction logging.
- `PythonCleanupHandler`: Post-request resource reclamation.

Within the content handler, `mod_python` passed a wrapped Apache C `request_rec` pointer into the Python runtime as the `req` object.
Developers interacted directly with Apache's internal memory structures: `req.write(string)` pushed bytes into Apache's output bucket brigades, `req.read(n)` drained input filters, `req.headers_in` exposed Apache table structures, and `req.status` set the response status integer.

The mod_python 3.5.0 documentation reports a deliberately crude benchmark (1.2 GHz Pentium, Red Hat Linux 7.3, `ab`, 10000 requests, concurrency 1, every script importing the `cgi` module and printing `Hello!`): standard CGI `23` requests/s, `cgihandler` `385`, `publisher` `476`, and a raw `mod_python` handler `1203`, so roughly 17x to 52x over CGI on that hardware (mod_python 3.5.0 documentation, Introduction, Performance).
The in-process model also introduced architectural costs:
- Process and thread model coupling: the interpreter lives inside Apache's child processes, so the Apache MPM (`prefork`, `worker`, `event`) decides how many interpreters exist and whether application code must be thread-safe.
The mod_wsgi documentation, describing the same embedded model, recommends running applications in daemon mode under the `event` MPM because daemon mode "keeps the WSGI application out of the Apache child processes" and "isolates the Python runtime from the rest of Apache" (modwsgi processes-and-threading guide, Multi-Processing Modules).
- Sub-interpreter hazards: to isolate virtual hosts in one Apache process, `mod_python` named CPython sub-interpreters by server name by default, or by directory with `PythonInterpPerDirectory` and `PythonInterpPerDirective` (mod_python 3.5.0 documentation, Directives).
The mod_wsgi documentation, which uses the same sub-interpreter mechanism, states that "some C extension modules (most prominently NumPy, SciPy and modules built on top of them) do not work correctly outside the main Python interpreter" and must run in the main interpreter or a daemon process group.
- Coupled lifecycle and crash domains: Because Python code executed inside Apache's memory space, an unhandled segfault in a C extension terminated the entire Apache worker process, severing all concurrent HTTP connections on that worker.
Updating application code required reloading or restarting the Apache daemon (`apachectl graceful`), stalling traffic.
- Framework balkanization: PEP 333 states the problem directly: Python had "a wide variety of web application frameworks, such as Zope, Quixote, Webware, SkunkWeb, PSO, and Twisted Web", and "their choice of web framework will limit their choice of usable web servers, and vice versa", whether a framework was written for a server API such as `mod_python` or for a gateway protocol such as CGI or FastCGI (PEP 333, Rationale and Goals).
An application written against the `mod_python` request object could not move to another server without rewriting its request and response handling.

The Apache Attic records that Quetzalcoatl, the Apache project "mainly formed around the mod_python subproject", became a top level project in June 2007, was retired in June 2010, and had its move to the Attic completed in July 2010 because it "didn't have activity in the mod_python community to drive the larger project along" (attic.apache.org/projects/quetzalcoatl.html).
The mod_python website and downloads remain available.

### 3. PEP 333 and PEP 3333: The Universal WSGI Standard

In December 2003, Phillip J. Eby published PEP 333 ("Python Web Server Gateway Interface v1.0"), establishing a clean, universal contract separating web servers from web frameworks.
PEP 333 states its goal as separating the choice of framework from the choice of server, in the way the Java servlet API does for Java (PEP 333, Rationale and Goals).
In September 2010, PEP 3333 updated the specification to resolve the string versus bytes split introduced by Python 3.

The fundamental WSGI contract is deceptively simple:
```python
def application(environ: dict[str, Any], start_response: Callable) -> Iterable[bytes]:
    ...
```

The application is an arbitrary Python callable accepting exactly two positional arguments:
1. `environ`: A mutable dictionary containing CGI-style environment variables and WSGI-specific keys.
2. `start_response`: A callback provided by the server used to establish the HTTP status line and response headers.

The `environ` dictionary must contain standard CGI meta-variables inherited from RFC 3875 (`REQUEST_METHOD`, `SCRIPT_NAME`, `PATH_INFO`, `QUERY_STRING`, `SERVER_NAME`, `SERVER_PORT`, `SERVER_PROTOCOL`, and `HTTP_*` headers), alongside mandatory WSGI-specific keys:
- `wsgi.version`: The tuple `(1, 0)` indicating WSGI 1.0 / 1.0.1 compliance.
- `wsgi.url_scheme`: A string representing the URL scheme (`"http"` or `"https"`).
- `wsgi.input`: A readable binary input stream supporting `.read(size)`, `.readline([size])`, `.readlines([hint])`, and `__iter__()`, used to read the raw HTTP request body.
- `wsgi.errors`: A writable text stream supporting `.flush()`, `.write(str)`, and `.writelines(seq)`, used for application error logging.
- `wsgi.multithread`: A boolean indicating whether the application may be invoked simultaneously by multiple threads in the same process.
- `wsgi.multiprocess`: A boolean indicating whether equivalent application objects are invoked concurrently in separate worker processes.
- `wsgi.run_once`: A boolean indicating whether the server expects the application callable to be invoked only once during the lifetime of the process (e.g., in a CGI gateway).

The `start_response` callable has the following signature:
```python
def start_response(
    status: str,
    response_headers: list[tuple[str, str]],
    exc_info: tuple[type[BaseException], BaseException, Any] | None = None,
) -> Callable[[bytes], None]:
    ...
```
- `status`: A native string formatted as a status code followed by an explanatory reason phrase (e.g., `"200 OK"`, `"404 Not Found"`).
- `response_headers`: A list of `(header_name, header_value)` tuples of native strings.
PEP 3333 forbids applications and middleware from using HTTP/1.1 "hop-by-hop" features or headers (such as `Connection`, `Transfer-Encoding`, and `Keep-Alive`), because these are "the exclusive province of the actual web server", and says a server or gateway "should consider it a fatal error" and raise an error if they are supplied to `start_response()` (PEP 3333, The start_response() Callable).
- `exc_info`: An optional 3-tuple returned by `sys.exc_info()`.
PEP 3333 specifies a strict error-handling protocol: if `exc_info` is supplied and the server has not yet transmitted HTTP headers to the client, the server replaces the pending status and headers with the error state (e.g., `"500 Internal Server Error"`).
However, if headers have already been written to the socket, `start_response` MUST re-raise the exception:
`raise exc_info[1].with_traceback(exc_info[2])`
This aborts the connection and prevents transmitting corrupted payloads under a falsely committed status.
- Return value: `start_response` returns a `write(data: bytes)` callable.
This callable was included to accommodate legacy streaming frameworks, but PEP 3333 explicitly discourages its use in favor of the return iterable.

The response body contract relies on Python's iterable protocol.
The application returns an iterable yielding chunks of `bytes`.
Crucially, PEP 3333 mandates the resource cleanup rule:
"If the iterable returned by the application has a `close()` method, the server or gateway must call that method upon completion of the current request, whether the request was completed normally, or terminated early due to an application error during iteration or an early disconnect of the browser."
This single invariant forms the bedrock of resource management in the WSGI ecosystem: database session scopes, SQLAlchemy connection check-ins, and file descriptors are closed deterministically in `iterable.close()`.

The Python 3 transition exposed a critical flaw in PEP 333.
In Python 2, `str` represented raw 8-bit octets, while `unicode` represented text.
Python 3 separated `bytes` (octets) from `str` (Unicode code points).
HTTP headers and URLs are transmitted over TCP as octets, but applications expect to manipulate strings.
If the gateway decoded wire octets using UTF-8, headers containing arbitrary Latin-1 bytes or legacy encoding crashed with `UnicodeDecodeError`.
If the gateway exposed raw `bytes` in `environ`, standard library routing and string operations broke.

PEP 3333 solved this with the ISO-8859-1 (Latin-1) bijective mapping:
- All `environ` keys, CGI variable values, and HTTP header names and values MUST be native Python `str`.
- The gateway decodes wire bytes to `str` using ISO-8859-1 (PEP 3333 uses `surrogateescape` only in its CGI example, to turn operating-system environment strings back into bytes before re-decoding them as `iso-8859-1`).
Because ISO-8859-1 maps all 256 octet values (0x00 through 0xFF) one-to-one to Unicode code points U+0000 through U+00FF, decoding can never raise `UnicodeDecodeError`, and encoding back to Latin-1 reconstructs the exact wire bytes.
- Request body stream `wsgi.input.read()` yields raw `bytes`.
- The response iterable MUST yield chunks of `bytes`.
Yielding `str` chunks is an immediate protocol violation.

WSGI enabled the "Middleware Onion" architecture.
Because WSGI is symmetric (an application takes `environ` and `start_response` and returns an iterable), a middleware component can act simultaneously as a server to an inner application and as an application to an outer server:

```python
class TimingMiddleware:
    def __init__(self, app: Callable) -> None:
        self.app = app

    def __call__(self, environ: dict[str, Any], start_response: Callable) -> Iterable[bytes]:
        start_time = time.perf_counter()

        def custom_start_response(status: str, headers: list[tuple[str, str]], exc_info: Any = None) -> Callable:
            duration = time.perf_counter() - start_time
            headers.append(("X-Runtime-Seconds", f"{duration:.6f}"))
            return start_response(status, headers, exc_info)

        return self.app(environ, custom_start_response)
```

This pattern fueled an explosion of decoupled web frameworks (Django, Flask, Pyramid, Bottle, Falcon) and modular middleware pipelines (Werkzeug, Paste, repoze).

### 4. The Concurrency Crisis: WebSockets, Multiplexing, and Django Channels

By 2015, the modern web demanded long-lived full-duplex communication: WebSockets (RFC 6455), Server-Sent Events (SSE), and multiplexed HTTP/2 (RFC 7540).
WSGI proved architecturally incapable of supporting these protocols due to three fundamental design constraints:
1. Synchronous, blocking execution model: In WSGI, an application thread blocks on `wsgi.input.read()` waiting for incoming client bytes, and blocks during response iteration.
Handling 10,000 concurrent idle WebSocket connections in a thread-per-connection WSGI server requires 10,000 OS threads (the C10K problem).
Each thread reserves its own call stack (the default is platform-specific: on Linux it derives from `RLIMIT_STACK`, typically 8 MiB of virtual address space per `pthread_create(3)`), and the scheduler must switch among them.
2. Unidirectional response streaming: A WSGI application callable is invoked once per request.
After `start_response` is called, the application yields outbound byte chunks through an iterable.
There is no mechanism in WSGI to simultaneously listen for incoming WebSocket frames while awaiting database notifications or asynchronously streaming outbound chunks.
3. Inability to handle multiplexed transports: HTTP/2 and HTTP/3 multiplex dozens of independent bidirectional request/response streams over a single TCP connection or QUIC session.
Mapping multiplexed streams onto synchronous blocking WSGI worker threads introduces severe head-of-line blocking or requires unbounded thread spawning.

Early async solutions relied on greenlet monkey-patching (`gevent.pywsgi`, `eventlet`).
These libraries patched CPython's standard library `socket`, `select`, and `time` modules to yield control cooperatively inside a single thread.
However, cooperative scheduling has a structural limit: any native C extension that performs a blocking OS call without going through the patched modules (a database driver without async support, for example) blocks the whole thread and every greenlet scheduled on it.

Andrew Godwin's Django Channels project brought WebSockets, background tasks, and event-driven execution to Django, and `asgiref` 1.0.0 (PyPI, 2016-11-04) and `channels` 1.0.0 with `daphne` 1.0.0 (PyPI, 2017-01-09) are the first releases of the original ASGI design.
That design was a distributed message-queue architecture:
- A protocol server (Daphne, built on Twisted) terminated TCP, TLS, and HTTP/WebSocket connections.
- Daphne serialized incoming HTTP requests and WebSocket frames into JSON/msgpack messages and pushed them onto named queues in an external message broker (typically Redis via `channels_redis`).
- Standalone worker processes (`python manage.py runworker`) popped messages from Redis, executed Django business logic, and published response messages back to client-specific reply channels in Redis.
- Daphne read the response messages from Redis and transmitted raw frames back to the client over the socket.

While Channels 1.0 proved that Python could orchestrate WebSockets, its distributed message-bus design suffered from severe performance penalties:
- Extreme latency and CPU overhead: Every basic HTTP request incurred at least two network round-trips through Redis, plus serialization and deserialization overhead.
- Buffering and backpressure: request and response bodies traveled as messages through the shared broker, so flow control across the broker needed its own mechanisms.

`channels` 2.0.0 (PyPI, 2018-02-02) moved request handling in-process on `asyncio`; the Channels documentation now calls channel layers "an entirely optional part of Channels" used for talking between application instances (Channels documentation, Channel Layers).
The ASGI 2 interface was two-stage: a callable took `scope` and returned a second coroutine function taking `(receive, send)`, which is what the ASGI 3.0 specification calls the "prior two-callable format" now documented under "Legacy Applications" (ASGI main specification, Applications).

### 5. The ASGI 3.0 Specification: Modern Asynchronous Web Architecture

The ASGI specification is versioned 3.0 and dated 2019-03-20, the same day `asgiref` 3.0.0 was released on PyPI.
ASGI 3.0 replaced the two-callable format with a single asynchronous callable:

```python
async def application(
    scope: dict[str, Any],
    receive: Callable[[], Awaitable[dict[str, Any]]],
    send: Callable[[dict[str, Any]], Awaitable[None]],
) -> None:
    ...
```

The contract centers around three primary abstractions:
1. `scope`: A mutable dictionary containing connection metadata.
The scope represents a single logical connection lifespan.
The `scope` is created once when the connection (or, for HTTP/2 and HTTP/3, the request) is set up and lives until it closes.
Key elements of the `scope` dictionary include:
   - `type`: The protocol discriminator string.
   Core specifications define `"http"`, `"websocket"`, and `"lifespan"`.
   - `asgi`: A dictionary specifying version metadata, for example `{"version": "3.0", "spec_version": "2.3"}` as sent by Uvicorn 0.54.0 (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.handle_events); the HTTP and WebSocket specification itself is at version 2.5 (2024-06-05).
   - `http_version`: A string representing the wire protocol: `"1.0"`, `"1.1"`, `"2"`, or `"3"`.
   - `method`: The uppercase HTTP request method (`"GET"`, `"POST"`).
   - `scheme`: The URL scheme (`"http"`, `"https"`, `"ws"`, `"wss"`).
   - `path`: The HTTP URL path string (URL-decoded).
   - `raw_path`: The original path bytes as received, excluding the query string; optional, and `None` when the server cannot provide it.
   - `query_string`: The URL query string as raw `bytes` (excluding the leading `?`).
   - `headers`: An iterable of 2-item tuples of raw bytes: `[(b"host", b"api.example.com"), (b"content-type", b"application/json")]`.
   All header names MUST be lowercased by the server.
   Pseudo-headers (e.g., `:method`, `:path` in HTTP/2 and HTTP/3) MUST NOT appear in the headers list.
   - `client`: A 2-tuple `(host: str, port: int)` of the remote network socket.
   - `server`: A 2-tuple `(host: str, port: int)` of the listening socket.
   - `state`: Optional namespace populated from the lifespan protocol: the application persists state in the `lifespan` scope's `state` dictionary at startup, and the server hands each request a copy (ASGI lifespan specification, Lifespan Scope).
   - `extensions`: A dictionary exposing optional server-specific capabilities (e.g., `http.response.early_hints`, `websocket.http.response`).

2. `receive`: An asynchronous awaitable callable `await receive() -> Message`.
The application awaits `receive()` to pull incoming event dictionaries emitted by the server or client.

3. `send`: An asynchronous awaitable callable `await send(message: Message) -> None`.
The application awaits `send(dict)` to push outbound event dictionaries back to the server.

ASGI 3.0 defines strict protocol state machines for each connection type:

#### HTTP Protocol State Machine

The HTTP lifecycle operates over discrete event dictionaries:
- Inbound events received via `await receive()`:
  - `http.request`: Carries request body chunks.
  Keys: `body` (`bytes`, chunk data), `more_body` (`bool`, `False` if this is the final body chunk).
  - `http.disconnect`: Emitted by the server if the client closes the TCP connection or terminates the HTTP stream before the response completes.
  This allows async applications to cancel ongoing database queries and background tasks immediately.
- Outbound events pushed via `await send(message)`:
  - `http.response.start`: Initiates the response.
  Keys: `status` (`int`, e.g. `200`), `headers` (`list[tuple[bytes, bytes]]`), `trailers` (`bool`, optional flag for HTTP trailers).
  - `http.response.body`: Transmits body chunks.
  Keys: `body` (`bytes`), `more_body` (`bool`, defaults to `False`).
  - `http.response.trailers`: Transmits trailing headers if `trailers=True` was declared in `http.response.start`.

The server enforces strict sequencing: `http.response.start` MUST precede any `http.response.body`.
Sending body chunks after `more_body=False` has already been sent is a protocol violation.
If the application callable exits normally without sending `http.response.start`, Uvicorn logs `"ASGI callable returned without starting response."` and emits an HTTP `500 Internal Server Error` response (`await self.send_500_response()`); if it exits after `http.response.start` without sending a final `http.response.body` with `more_body=False`, Uvicorn logs `"ASGI callable returned without completing response."` and closes the transport (`self.transport.close()`) (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, RequestResponseCycle.run_asgi).

#### WebSocket Protocol State Machine

The WebSocket lifecycle provides full-duplex message passing:
- Inbound:
  - `websocket.connect`: Sent by the server when the client initiates the HTTP Upgrade handshake.
  - `websocket.receive`: Sent when the client transmits a frame.
  Keys: either `bytes` (`bytes`) or `text` (`str`).
  - `websocket.disconnect`: Sent when the socket is closed.
  Keys: `code` (`int`, RFC 6455 status code, defaulting to `1005`) and `reason` (`str | None`, optional close reason).
- Outbound:
  - `websocket.accept`: Accepts the upgrade handshake.
  Keys: `subprotocol` (`str | None`), `headers` (`Iterable[tuple[bytes, bytes]]`).
  - `websocket.send`: Transmits a frame.
  Keys: either `bytes` (`bytes`) or `text` (`str`).
  - `websocket.close`: Rejects the connection or closes the socket cleanly.
  Keys: `code` (`int`, defaulting to `1000`) and `reason` (`str | None`, optional close reason).

#### The Lifespan Protocol

WSGI has no startup or shutdown hook, so pool setup happens at import time or in server-specific hooks, and process forking adds a hazard.
When Gunicorn is run with `preload_app` (the application imported in the master before `os.fork()`), a connection pool created at module scope is inherited by every worker as the same file descriptors, which interleaves traffic on one database socket; without preload each worker imports the application after the fork.

ASGI 3.0 solved this by introducing the Lifespan protocol:
- `scope["type"] == "lifespan"`.
- During server startup, the server sends `{"type": "lifespan.startup"}` (Uvicorn runs this before it creates its listening sockets).
- The application executes asynchronous initialization (connecting to PostgreSQL via `asyncpg`, populating connection pools, launching background `asyncio` tasks) and sends `{"type": "lifespan.startup.complete"}`.
If startup fails, it sends `{"type": "lifespan.startup.failed", "message": "..."}`, causing the server to abort immediately with an exit code (`STARTUP_FAILURE = 3` in `uvicorn 0.54.0 uvicorn/config.py, STARTUP_FAILURE`).
- During graceful shutdown (`SIGTERM`), the server stops accepting new connections, drains in-flight requests, and sends `{"type": "lifespan.shutdown"}`.
- The application cleanly drains pools, flushes telemetry buffers, and returns `{"type": "lifespan.shutdown.complete"}` (or `{"type": "lifespan.shutdown.failed", "message": "..."}`).

#### Bridging WSGI and ASGI

Because vast enterprise codebases remain written in synchronous WSGI (Django, Flask), `asgiref.wsgi.WsgiToAsgi` provides a deterministic bridge.
As implemented in (asgiref 3.13.0 asgiref/wsgi.py, WsgiToAsgiInstance):
1. The adapter receives the ASGI `scope`, draining all `http.request` messages from `receive()` into a `SpooledTemporaryFile(max_size=65536)` that buffers up to 65,536 bytes (64 KiB) in memory before spilling to disk.
This buffering is mandatory because WSGI's `environ["wsgi.input"]` is a blocking synchronous stream that cannot await asynchronous events.
2. In `WsgiToAsgiInstance.build_environ`, the adapter constructs the WSGI `environ` dictionary, decoding `query_string` as ASCII and `scope["headers"]` names and values as Latin-1 while enforcing `duplicate_header_limit=100` (returning `400 Bad Request` if any header appears more than 100 times).
3. The adapter offloads the blocking WSGI application onto a worker thread via `@sync_to_async` on `WsgiToAsgiInstance.run_wsgi_app`; Uvicorn's own `_WSGIMiddleware` instead uses a `concurrent.futures.ThreadPoolExecutor` with a default of `10` workers (uvicorn 0.54.0 uvicorn/middleware/wsgi.py, _WSGIMiddleware.__init__).
4. The ASGI `send` coroutine is wrapped in `self.sync_send = AsyncToSync(send)` so the worker thread can marshal `http.response.start` (emitted upon the first yielded body chunk or at completion if the iterable is empty) and `http.response.body` events back onto the event loop thread.

This bridge allows legacy synchronous applications to run inside ASGI servers (Uvicorn, Hypercorn, Granian), albeit with the memory and concurrency bounds of worker thread pools.
Gunicorn 26.2.0 also ships a native ASGI worker (`gunicorn/workers/gasgi.py`) next to its WSGI workers, so "Gunicorn" no longer implies WSGI only.

## Numbers and limits

The table below contrasts the verified configuration defaults, buffer and concurrency limits, and lab-measured execution latencies across Python web server interfaces (as of 2026-11).

| Interface / Implementation | Concurrency Architecture | Default Workers / Threads | Connection / Stream Limits | Keep-Alive / Timeout Defaults | Buffer / Spool Limits | Lab-Measured Latency & Throughput (CPython 3.14.6) | Source / Authority |
|---|---|---|---|---|---|---|---|
| CGI 1.1 (`RFC 3875`) / CPython subprocess | Multi-process `fork()` + `execve()` per request | 1 OS child process per request | 1 request per process (`CONTENT_LENGTH` octets on `stdin`) | Client keep-alive is the server's concern; the script process exits after each response | Stream-piped `stdin`/`stdout` (`<CONTENT_LENGTH>OCTET`) | `16.81 ms/req` (`59.5 req/s`) full `python3 -c pass`; `10.32 ms/req` (`96.9 req/s`) with `-S` | RFC 3875 Sections 3.1, 4.2, 6 |
| WSGI 1.0.1 (`PEP 3333`) / Gunicorn 26.2.0 `sync` | Pre-forked synchronous worker processes (1 request / worker) | `workers = 1`, `threads = 1` | `backlog = 2048`; 1 active request per `SyncWorker` | `resp.force_close()` disables HTTP/1.1 keep-alive; `timeout = 30 s`, `graceful_timeout = 30 s` | `FileWrapper.blksize = 8192` B (8 KiB); `BLKSIZE = 0x3FFFFFFF` (1 GiB max `sendfile`) | `1.19 us/req` (`838,598 req/s`) in-process `WSGIDriver.handle_request` | PEP 3333; (gunicorn 26.2.0 gunicorn/workers/sync.py, SyncWorker) |
| WSGI 1.0.1 (`PEP 3333`) / Gunicorn 26.2.0 `gthread` | Selector poller + `ThreadPoolExecutor` (`ThreadWorker`) | `workers = 1`, `threads = 1` | `worker_connections = 1000`, `max_keepalived = worker_connections - threads` | `keepalive = 2 s`, `DEFAULT_WORKER_DATA_TIMEOUT = 5.0 s` before `_DEFER` to poller | Thread stack size: `threading.stack_size()` returns `0` (platform default; run on CPython 3.14.6, macOS arm64); on Linux the default derives from `RLIMIT_STACK` (`pthread_create(3)`) | Not measured here | (gunicorn 26.2.0 gunicorn/workers/gthread.py, ThreadWorker); (gunicorn 26.2.0 gunicorn/config.py, Backlog, WorkerConnections, Keepalive) |
| ASGI 3.0 / Uvicorn 0.54.0 (`H11Protocol` / `HttpToolsProtocol`) | Single-threaded `asyncio` / `uvloop` event loop | `workers = 1` (or `$WEB_CONCURRENCY`) | `backlog = 2048`, `limit_concurrency = None`, `ws_max_queue = 32` | `timeout_keep_alive = 5 s`, `ws_ping_interval = 20.0 s`, `ws_ping_timeout = 20.0 s` | `HIGH_WATER_LIMIT = 65536` B (64 KiB), `DEFAULT_MAX_INCOMPLETE_EVENT_SIZE = 16384` B (16 KiB `h11`), `ws_max_size = 16777216` B (16 MiB) | `0.65 us/req` (`1,536,747 req/s`) in-process `asgi_streaming_echo_app`; `1,020.9 KiB` (`1,045 B/task`) per 1k idle `asyncio.Task` objects | (uvicorn 0.54.0 uvicorn/config.py, Config); (uvicorn 0.54.0 uvicorn/protocols/http/flow_control.py, HIGH_WATER_LIMIT) |
| ASGI 3.0 / Hypercorn 0.18.0 | `asyncio` / `uvloop` / `trio` worker loops (`h11`, `h2`, `aioquic`) | `workers = 1`, `worker_class = "asyncio"` | `backlog = 100`, `h2_max_concurrent_streams = 100`, `max_app_queue_size = 10`, `keep_alive_max_requests = 1000` | `keep_alive_timeout = 5.0 s`, `graceful_timeout = 3.0 s`, `startup_timeout = 60.0 s`, `shutdown_timeout = 60.0 s` | `h11_max_incomplete_size = 16384` B (16 KiB), `h2_max_header_list_size = 65536` B, `h2_max_inbound_frame_size = 16384` B, `websocket_max_message_size = 16777216` B, `wsgi_max_body_size = 16777216` B | Not measured here | (hypercorn 0.18.0 hypercorn/config.py, Config) |
| ASGI 3.0 / Granian 2.8.7 (Rust Tokio + Hyper) | Multi-threaded Rust Tokio event loops + Hyper HTTP/1.1 & HTTP/2 | `workers = 1`, `runtime_threads = 1`, `runtime_blocking_threads = 512`, `blocking_threads = 1` (ASGI) | `backlog = 1024`, `backpressure = backlog // workers` (`1024`), `HTTP2Settings.max_concurrent_streams = 200` | `HTTP1Settings.header_read_timeout = 30000 ms`, `HTTP2Settings.keep_alive_timeout = 20 s`, `blocking_threads_idle_timeout = 30 s` | `HTTP1Settings.max_buffer_size = 417792` B (`8192 + 4096 * 100`), `HTTP2Settings.max_frame_size = 16384` B, `max_send_buffer_size = 409600` B, `initial_connection_window_size = 1048576` B | Not measured here | (granian 2.8.7 granian/server/common.py, AbstractServer); (granian 2.8.7 granian/http.py, HTTP1Settings) |
| `asgiref.wsgi.WsgiToAsgi` 3.13.0 Bridge | Event-loop body spooling + `@sync_to_async` thread offload + `AsyncToSync(send)` | 1 executor thread per active WSGI call (`max_workers = 10` in Uvicorn `_WSGIMiddleware`) | `duplicate_header_limit = 100` per header name (`400 Bad Request` on overflow) | Inherited from hosting ASGI server | `SpooledTemporaryFile(max_size=65536)` (64 KiB in-memory threshold before disk spill) | `157.92 us/req` (`6,332 req/s`) in-process `WsgiToAsgi` round-trip (~243x slower than direct ASGI coroutine due to spooling + thread hops) | (asgiref 3.13.0 asgiref/wsgi.py, WsgiToAsgiInstance) |

The `req/s` figures for `WSGIDriver`, `asgi_streaming_echo_app`, and `WsgiToAsgi` are in-process dispatch costs with no socket, parser, or event-loop server in the path, so they bound framework overhead and say nothing about end-to-end server throughput.
All lab-measured numbers were captured on an Apple M3 Pro (macOS 27.3, Darwin 27.3.0 arm64) under CPython 3.14.6 using `cd labs && uv run --frozen python -c ...` with `time.perf_counter()` and `tracemalloc` against `subprocess.run([sys.executable, "-c", "pass"])`, `WSGIDriver`, `asgi_streaming_echo_app`, and `asgiref.wsgi.WsgiToAsgi` (as of 2026-11).

## Portability

The portability matrix below details runtime support, standard adherence, and execution characteristics across Python runtimes, servers, and HTTP protocol revisions (as of 2026-11).

| Interface / Component | CPython 3.14.6 (run here) | CPython 3.12, 3.13, 3.15, 3.15t | HTTP/1.1 | HTTP/2 | HTTP/3 over QUIC | Evidence |
|---|---|---|---|---|---|---|
| CGI 1.1 (`build_cgi_environment`) | Lab test passes | Not run in this pass | `SERVER_PROTOCOL` carries the version string | Not defined; RFC 3875 (2004) predates HTTP/2 | Not defined | RFC 3875 Section 4.1.16 |
| Standard library `cgi` module | `import cgi` fails with `ModuleNotFoundError` (run here) | `cgi` present but deprecated in 3.12; removed in 3.13 and later (schedule from PEP 594, not run) | N/A | N/A | N/A | PEP 594, Standard Library Removals |
| WSGI 1.0.1 (`WSGIDriver`) | Lab test passes | Not run in this pass | Defined by PEP 3333 | Outside PEP 3333; Gunicorn 26.2.0 `ThreadWorker.handle_http2` serves HTTP/2 from a worker thread (source read) | Outside PEP 3333; Gunicorn 26.2.0 `config.py` lists `h3` as "Future" | PEP 3333; (gunicorn 26.2.0 gunicorn/workers/gthread.py, ThreadWorker.handle_http2); (gunicorn 26.2.0 gunicorn/config.py, line 2441) |
| ASGI 3.0 (`asgi_streaming_echo_app`) | Lab test passes (in-process, through `httpx`) | Not run in this pass | `http_version` may be `"1.0"` or `"1.1"` | `http_version` may be `"2"` | `http_version` may be `"3"` | ASGI HTTP and WebSocket specification 2.5, HTTP Connection Scope |
| Uvicorn 0.54.0 | Installed in the lab venv; no server was started | Not run in this pass | `h11` or `httptools` protocol classes | Only with `--http2` and `--http zttp`, which needs the separate `zttp` package | No HTTP/3 code in the package (searched `uvicorn/` for `quic` and `http3`: no match) | (uvicorn 0.54.0 uvicorn/config.py, Config.load) |
| Hypercorn 0.18.0 | Installed in the lab venv; no server was started | Not run in this pass | `h11` | `h2` is a dependency (`h2 4.4.1` in the venv) and `h2_max_concurrent_streams` is a `Config` field | `Config` has `quic_bind` and `quic_sockets` fields and `aioquic 1.7.2` is installed | (hypercorn 0.18.0 hypercorn/config.py, Config) |
| Granian 2.8.7 | Installed in the lab venv; no server was started | Not run in this pass | `--http` accepts `1` | `--http` accepts `2`; `HTTP2Settings` exists | `--http` accepts only `auto`, `1`, `2`; no HTTP/3 option | (granian 2.8.7 granian/constants.py, HTTPModes); (granian 2.8.7 granian/http.py, HTTP2Settings) |
| `asgiref.wsgi.WsgiToAsgi` 3.13.0 | Lab test passes (in-process) | Not run in this pass | Inherited from the hosting ASGI server | Inherited from the hosting ASGI server | Inherited from the hosting ASGI server | (asgiref 3.13.0 asgiref/wsgi.py, WsgiToAsgiInstance) |

Notes on portability:
- Only the workspace interpreter, CPython 3.14.6 on macOS (Darwin 27.3.0 arm64), was run in this verification pass.
The user paused the lab matrix on 2026-11-11, so the 3.12, 3.13, 3.15, and free-threaded 3.15t legs, and the Debian Trixie and Alpine musl container legs, were not run and are not claimed.
- No ASGI server was started over a real socket in this pass, so every HTTP/2 and HTTP/3 cell is a statement about source code and configuration read in the pinned release, not about a wire exchange.
- Python 3.13 removed the standard library `cgi` and `cgitb` modules under PEP 594, and `import cgi` fails on 3.14.6 here.
Applications parsing multi-part form data in CGI or WSGI must rely on external packages such as `python-multipart` or `werkzeug.formparser`.
- Free-threaded CPython (PEP 703) removes the GIL so threads can run Python code in parallel, which matters for thread-based WSGI servers; whether each server and library above runs on a free-threaded build was not tested here.
Free-threading does not change the per-thread stack cost of thread-per-connection designs.

## Worked example

The worked example below presents the verified reference implementations for the WSGI 1.0.1 execution driver (with guaranteed `close()` resource tracking) and the raw ASGI 3.0 streaming echo application.
The full runnable implementation is available at [implementation](../labs/src/api_labs/f23_history_and_primary_sources/interface_evolution.py), and the complete test suite is available at [test](../labs/tests/f23_history_and_primary_sources/test_history_of_python_web_interfaces_cgi_mod_python_wsgi_pep_333_3333_and_asgi.py).

```python
# Simplified excerpt from labs/src/api_labs/f23_history_and_primary_sources/interface_evolution.py

class WSGIDriver:
    """Deterministic server-side WSGI 1.0.1 (PEP 3333) invocation harness."""

    def __init__(self, application: WSGIApplication) -> None:
        self.application = application

    def handle_request(
        self,
        method: str,
        path: str,
        headers: list[tuple[str, str]],
        body: bytes = b"",
    ) -> tuple[int, str, list[tuple[str, str]], bytes, bool]:
        path_info, _, query_string = path.partition("?")

        # PEP 3333: environ keys and values must be native str, decoded via Latin-1
        environ: WSGIEnvironment = {
            "REQUEST_METHOD": method.upper(),
            "SCRIPT_NAME": "",
            "PATH_INFO": path_info,
            "QUERY_STRING": query_string,
            "SERVER_NAME": "127.0.0.1",
            "SERVER_PORT": "8000",
            "SERVER_PROTOCOL": "HTTP/1.1",
            "wsgi.version": (1, 0),
            "wsgi.url_scheme": "http",
            "wsgi.input": io.BytesIO(body),
            "wsgi.errors": io.StringIO(),
            "wsgi.multithread": False,
            "wsgi.multiprocess": False,
            "wsgi.run_once": True,
        }

        response_status: str | None = None
        response_headers: list[tuple[str, str]] | None = None
        headers_sent = False

        def start_response(
            status: str,
            resp_headers: list[tuple[str, str]],
            exc_info: tuple[type[BaseException], BaseException, Any] | None = None,
        ) -> Callable[[bytes], None]:
            nonlocal response_status, response_headers, headers_sent
            if exc_info:
                try:
                    if headers_sent:
                        raise exc_info[1].with_traceback(exc_info[2])
                finally:
                    exc_info = None
            elif response_status is not None:
                raise AssertionError("start_response called twice without exc_info")

            response_status = status
            response_headers = list(resp_headers)

            def write(data: bytes) -> None:
                nonlocal headers_sent
                headers_sent = True

            return write

        iterable = self.application(environ, start_response)
        body_chunks: list[bytes] = []
        was_closed = False

        try:
            for raw_chunk in iterable:
                headers_sent = True
                chunk_obj: Any = raw_chunk
                if not isinstance(chunk_obj, bytes):
                    raise AssertionError(
                        f"PEP 3333 violation: response chunk must be bytes, got {type(raw_chunk)}"
                    )
                body_chunks.append(chunk_obj)
        finally:
            # PEP 3333 Section: 'The iterable must be closed'
            close_method: Any = getattr(iterable, "close", None)
            if callable(close_method):
                close_method()
                was_closed = True

        status_code_str, _, reason = response_status.partition(" ")
        return int(status_code_str), reason, response_headers, b"".join(body_chunks), was_closed


async def asgi_streaming_echo_app(scope: Scope, receive: Receive, send: Send) -> None:
    """Raw ASGI 3.0 HTTP streaming application validating event state transitions."""
    if scope["type"] == "lifespan":
        while True:
            msg = await receive()
            if msg["type"] == "lifespan.startup":
                await send({"type": "lifespan.startup.complete"})
            elif msg["type"] == "lifespan.shutdown":
                await send({"type": "lifespan.shutdown.complete"})
                return

    if scope["type"] != "http":
        raise ASGIContractError(f"Unsupported scope type: {scope['type']}")

    received_body = bytearray()
    more_body = True
    while more_body:
        event = await receive()
        if event["type"] == "http.disconnect":
            return
        if event["type"] != "http.request":
            raise ASGIContractError(f"Expected http.request, got {event['type']}")
        received_body.extend(event.get("body", b""))
        more_body = event.get("more_body", False)

    headers: list[tuple[bytes, bytes]] = [
        (b"content-type", b"application/octet-stream"),
        (b"x-processed-by", b"asgi-3.0-reference"),
    ]
    await send({"type": "http.response.start", "status": 200, "headers": headers})

    # Stream the body in two discrete chunks to prove streaming support
    half = len(received_body) // 2
    await send({"type": "http.response.body", "body": bytes(received_body[:half]), "more_body": True})
    await send({"type": "http.response.body", "body": bytes(received_body[half:]), "more_body": False})
```

Running the test suite against CPython 3.14.6 confirms that all seven contract specifications pass deterministically:

```text
$ cd labs && uv run --frozen pytest tests/f23_history_and_primary_sources/test_history_of_python_web_interfaces_cgi_mod_python_wsgi_pep_333_3333_and_asgi.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/History-of-Python-Web-Interfaces-CGI-Mod-Python-WSGI-PEP-333-3333-and-ASGI/verify/labs/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/History-of-Python-Web-Interfaces-CGI-Mod-Python-WSGI-PEP-333-3333-and-ASGI/verify/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 7 items

tests/f23_history_and_primary_sources/test_history_of_python_web_interfaces_cgi_mod_python_wsgi_pep_333_3333_and_asgi.py::test_cgi_environment_mapping_and_execution PASSED [ 14%]
tests/f23_history_and_primary_sources/test_history_of_python_web_interfaces_cgi_mod_python_wsgi_pep_333_3333_and_asgi.py::test_cgi_httpoxy_mitigation_cve_2016_5387 PASSED [ 28%]
tests/f23_history_and_primary_sources/test_history_of_python_web_interfaces_cgi_mod_python_wsgi_pep_333_3333_and_asgi.py::test_wsgi_pep_3333_contract_and_resource_cleanup PASSED [ 42%]
tests/f23_history_and_primary_sources/test_history_of_python_web_interfaces_cgi_mod_python_wsgi_pep_333_3333_and_asgi.py::test_wsgi_start_response_error_handling PASSED [ 57%]
tests/f23_history_and_primary_sources/test_history_of_python_web_interfaces_cgi_mod_python_wsgi_pep_333_3333_and_asgi.py::test_asgi_3_0_streaming_lifecycle_with_httpx PASSED [ 71%]
tests/f23_history_and_primary_sources/test_history_of_python_web_interfaces_cgi_mod_python_wsgi_pep_333_3333_and_asgi.py::test_asgi_lifespan_startup_and_shutdown PASSED [ 85%]
tests/f23_history_and_primary_sources/test_history_of_python_web_interfaces_cgi_mod_python_wsgi_pep_333_3333_and_asgi.py::test_wsgi_to_asgi_bridge_in_process PASSED [100%]

============================== 7 passed in 0.10s ===============================
```

## Pitfalls

> [!warning] Pitfall 1: The httpoxy Environment Variable Injection (CVE-2016-5387, CVE-2016-1000110)
> - Trigger: A client sends a request containing a `Proxy: http://attacker.com` HTTP header to Python code running under CGI or a CGI-like gateway (for example `wsgiref.handlers.CGIHandler`).
> The httpoxy advisory lists `CVE-2016-5387` for Apache HTTP Server and `CVE-2016-1000110` for Python; the NVD entry for `CVE-2016-5387` describes Apache HTTP Server through 2.4.23 following RFC 3875 Section 4.1.18 and notes that the ID covers a vendor mitigation rather than a flaw in one library.
> - Symptom: The gateway applies RFC 3875 Section 4.1.18 and prefixes the header with `HTTP_`, populating `HTTP_PROXY="http://attacker.com"` in `os.environ`.
> Any outgoing HTTP client that honours `HTTP_PROXY` then routes the application's outbound requests, and any credentials in them, through the attacker's server.
> The advisory says Python code "must be deployed under CGI to be vulnerable" and that WSGI or FastCGI deployments are not affected.
> - Fix: Strip the `Proxy` request header at the edge before it reaches a CGI-style backend (`proxy_set_header Proxy "";` in Nginx, or `RequestHeader unset Proxy` in Apache `mod_headers`), or drop `HTTP_PROXY` from the environment in the gateway, as the lab's `sanitize_httpoxy` option does.

> [!warning] Pitfall 2: Silent Database Connection Leaks from Ignoring WSGI Iterable close()
> - Trigger: A developer writes custom WSGI middleware that consumes an inner application's response iterable (e.g., to transform JSON or log content length) but returns a new generator without delegating the `close()` hook.
> - Symptom: If an uncaught exception occurs during response iteration, or if the client drops the TCP connection prematurely, the server invokes `close()` on the outer middleware generator.
> Because the middleware failed to invoke `inner_iterable.close()`, scoped database sessions (e.g., SQLAlchemy `scoped_session.remove()`) and transactional locks are never released, rapidly exhausting the database connection pool.
> - Fix: Always wrap response iterables in a conforming proxy class or use `try...finally` blocks that guarantee `hasattr(iterable, "close") and iterable.close()` is executed upon completion or exception.

> [!warning] Pitfall 3: Event Loop Starvation via Synchronous Calls in ASGI Applications
> - Trigger: Invoking synchronous blocking I/O (such as standard `time.sleep()`, synchronous database drivers like standard `psycopg2`, or unadapted WSGI applications) directly inside an ASGI `async def` application.
> - Symptom: The single-threaded asyncio event loop freezes entirely for the duration of the synchronous call.
> All concurrent connections, incoming WebSocket frames, and health check probes (`/healthz`) stop being processed, causing Kubernetes liveness probes to fail and triggering cascading container restarts.
> - Fix: Offload all blocking synchronous functions to an operating system thread pool using `anyio.to_thread.run_sync` or `asgiref.sync.sync_to_async(thread_sensitive=False)`.

> [!warning] Pitfall 4: C Extensions That Break Outside the Main Interpreter (mod_python and mod_wsgi Embedded Mode)
> - Trigger: Hosting several Python applications or virtual hosts in one Apache process through sub-interpreters (the default naming by server, or `PythonInterpPerDirective` and `PythonInterpPerDirectory` in `mod_python`) while importing a C extension such as NumPy or SciPy.
> - Symptom: The mod_wsgi documentation, which describes the same sub-interpreter mechanism, states that "some C extension modules (most prominently NumPy, SciPy and modules built on top of them) do not work correctly outside the main Python interpreter".
> Data inside one sub-interpreter is separate from the others, but C-level state is not isolated by sub-interpreters, so isolation between applications is not a security boundary.
> - Fix: Do not treat in-process CPython sub-interpreters as tenant isolation.
> Enforce strict process boundaries using multi-process daemon architectures such as `mod_wsgi` daemon mode or independent containerized Gunicorn/Uvicorn processes.

> [!warning] Pitfall 5: Full-Body Buffering Before the WSGI Application Starts
> - Trigger: Streaming large file uploads (e.g., 2 GB video or ISO files) to a legacy WSGI application wrapped inside an ASGI server via `asgiref.wsgi.WsgiToAsgi`.
> - Symptom: `WsgiToAsgi` loops on `receive()` and writes every `http.request` body into a `SpooledTemporaryFile(max_size=65536)` until `more_body` is false, and only then calls the WSGI application (asgiref 3.13.0 asgiref/wsgi.py, WsgiToAsgiInstance).
> Everything above 64 KiB lands in a temporary file, so concurrent large uploads cost disk space and I/O, and the application sees no byte until the whole upload has arrived.
> - Fix: For large file uploads and streaming endpoints, rewrite the upload path as a pure ASGI 3.0 coroutine that consumes and drains `http.request` chunks sequentially with backpressure.

> [!warning] Pitfall 6: Premature Response Header Commitment Preventing 500 Error Handlers
> - Trigger: A WSGI application or middleware yields its first byte chunk or invokes the legacy `write()` callback before completing input validation or database operations.
> - Symptom: The gateway flushes the HTTP status line and response headers (e.g., `200 OK`) to the network socket immediately.
> When a subsequent database error or runtime exception is raised mid-stream, the application invokes `start_response("500 Internal Server Error", ..., exc_info)`.
> Following PEP 3333 Section "The start_response() Callable", the gateway cannot replace the headers and re-raises the exception, resulting in a truncated response body under an already-committed `200 OK` status.
> - Fix: Complete all critical business logic, database transactions, and potential error triggers before calling `start_response` or yielding the initial response byte chunk.

## Security and robustness

The evolution of Python web interfaces reflects an ongoing effort to harden boundary contracts against injection, denial of service, and smuggling attacks:

### Environment Variable Injection and Namespace Collisions

In RFC 3875 CGI, client-controlled HTTP headers are converted directly into process environment variables (`HTTP_*`).
This design violated the security principle of privilege and namespace separation.
The `httpoxy` family of vulnerabilities (CVE-2016-5387 for Apache HTTP Server, CVE-2016-1000110 for Python) showed that mapping a client-controlled `Proxy` header onto the `HTTP_PROXY` environment variable lets a remote client redirect an application's outbound HTTP traffic.
ASGI keeps request headers out of the process environment: they arrive in an explicit `scope["headers"]` list of byte pairs, and the specification requires header names to be lowercased by the server.
That removes this particular collision, but it does not make header values trustworthy, and ASGI does not promise that a server strips hop-by-hop headers.

### Denial of Service via Connection Starvation: Slowloris and Slow Post

Where a server dedicates one blocked thread or worker process to each connection, an attacker can hold that many workers hostage by opening connections and sending headers or body bytes very slowly (Slowloris), so a pool of 200 threads is exhausted by about 200 slow connections.
An event-loop server does not tie a thread to an idle socket: a suspended `asyncio.Task` measured about `1.05 KB` of traced heap memory on CPython 3.14.6 (see Numbers and limits), so the same attack costs memory instead of threads.
That is not a complete defence.
In Uvicorn 0.54.0 the only timer in `h11_impl.py` is the keep-alive timer armed after a response completes (`timeout_keep_alive`, default `5` seconds), so it does not bound a client that dribbles request headers; Granian exposes `HTTP1Settings.header_read_timeout` (default `30000` ms) for that case (granian 2.8.7 granian/http.py, HTTP1Settings).
Put a buffering reverse proxy with its own header and body read timeouts in front of any of these servers.

### HTTP Request Smuggling and Gateway Desynchronization

When a reverse proxy and a backend parse message boundaries differently, a client can smuggle a second request through the pair (RFC 9112 Section 11.2, Request Smuggling).
The framing rules at stake are the length rules of RFC 9112 Section 6.3, including that `Transfer-Encoding` overrides `Content-Length` and that such a message ought to be handled as an error.
Wire parsing is the HTTP server's job in both WSGI and ASGI deployments; the interface itself says nothing about it.
As verified in (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.handle_events) and (uvicorn 0.54.0 uvicorn/protocols/http/httptools_impl.py, HttpToolsProtocol.data_received), Uvicorn delegates wire parsing to `h11` or `httptools` (C binding to Node.js `llhttp`).
Any request raising `h11.RemoteProtocolError` or `httptools.HttpParserError` due to conflicting framing headers, invalid chunk encodings, or CRLF injections in header values is rejected immediately via `send_400_response("Invalid HTTP request received.")` with a `400 Bad Request` prior to invoking the ASGI application callable.

### Backpressure and Memory Protection in Streaming Protocols

In full-duplex WebSocket and HTTP streaming connections, an application producing data faster than a slow client can consume it makes the server's outbound buffer grow.
In WSGI a blocking socket write stalls the producing thread, so backpressure exists but costs one blocked thread per slow client.
In ASGI the server pushes it onto the event loop: `asyncio` transports call the protocol's `pause_writing()` when the write buffer passes its high-water mark (64 KiB by default, CPython 3.14.6 `asyncio/transports.py`, `_set_write_buffer_limits`) and `resume_writing()` once it drains.
Uvicorn forwards these to `FlowControl`, which sets `write_paused` and clears `_is_writable_event` (uvicorn 0.54.0 uvicorn/protocols/http/flow_control.py, FlowControl).
The next `await send(...)` begins with `if self.flow.write_paused: await self.flow.drain()`, so the producing coroutine suspends until `resume_writing()` fires (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, RequestResponseCycle.send).
`HIGH_WATER_LIMIT = 65536` is a separate, inbound limit: when the request body buffered for the application exceeds it, Uvicorn calls `pause_reading()` (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.handle_events).

## The principal's view

From a principal systems engineer's perspective, the history of Python web interfaces is a study in how transport-layer impedance mismatches dictate application architecture.
Choosing between WSGI and ASGI in 2026 is an architectural boundary decision that impacts concurrency, latency, operational complexity, and fault isolation:

### The Case for Remaining on WSGI

For standard synchronous CRUD APIs backed by traditional relational databases (PostgreSQL, MySQL via synchronous SQLAlchemy or Django ORM), WSGI running on Gunicorn with pre-forked synchronous workers remains an extraordinarily robust architecture:
- Fault isolation: If a request triggers a segmentation fault in a C library, an infinite loop, or a memory leak, only that single worker process dies.
Gunicorn detects the process exit and immediately spawns a clean replacement worker without impacting concurrent traffic on other workers.
- Predictable performance: Synchronous code has no event loop overhead, no async task allocation, and no risk of accidental event loop starvation caused by third-party blocking libraries.
- Operational simplicity: Profiling CPU and memory on synchronous WSGI workers using standard tooling (`py-spy`, `cProfile`, Linux `perf`) is straightforward and yields deterministic stack traces, whereas async event loops obscure execution traces behind complex coroutine trampolines.

### The Case for Mandating ASGI

ASGI 3.0 is non-negotiable for systems characterized by:
- Full-duplex messaging: WebSockets, collaborative editing canvases, live chat, and notification multiplexing.
- High-concurrency I/O and streaming: Server-Sent Events (SSE), large file uploads with chunked backpressure, and Generative AI LLM token-streaming gateways where thousands of connections remain open waiting for tokens.
- Multiplexed wire protocols: Native HTTP/2 and HTTP/3 support over QUIC, where a single connection carries concurrent streams that would overwhelm thread-per-request architectures.

### The Hybrid Anti-Pattern and Edge Data Planes

A frequent architectural mistake is attempting to modernize a large legacy synchronous WSGI codebase by blindly wrapping it in `asgiref.wsgi.WsgiToAsgi` and deploying on Uvicorn.
This introduces the worst of both paradigms:
1. The system incurs the memory and async scheduling overhead of the ASGI event loop.
2. The synchronous application logic remains bounded by the OS thread pool size.
3. Every incoming request must be fully buffered into memory or disk before execution can begin.

The distinguished engineer enforces clean protocol boundaries:
- Maintain synchronous CRUD microservices on pure WSGI (Gunicorn).
- Deploy real-time, streaming, and AI token gateways as native ASGI 3.0 applications (FastAPI, Starlette, Litestar) on high-performance runtimes like Granian or Uvicorn.
- Where raw network throughput and connection density are paramount (e.g., terminating 100,000 idle WebSockets or enforcing token-bucket rate limiting), terminate connections at an edge data plane (Envoy, Nginx, or a dedicated Go/Rust proxy) and route authenticated, multiplexed requests to Python backend workers via internal gRPC or HTTP/1.1 keep-alive pools.

## Interview questions

> [!question] L5: Why does a CGI-deployed Python API open a new database connection on every request even though the web server keeps client connections alive, and what changes that cost model?
>
> > [!success]- Answer
> > RFC 3875 binds each request to one script invocation: the server sets the meta-variables, feeds the body on standard input, and reads the response from standard output (RFC 3875 Sections 3.4, 4.2, and 6).
> > The client-facing TCP connection, including any HTTP keep-alive, belongs to the web server and is unaffected by the script.
> > What the script cannot keep is its own state: when it finishes writing the response the process exits, so imported modules, caches, and database connections are gone and the next request pays the interpreter start (`16.81 ms` in the lab measurement) and a new connection again.
> > A long-lived worker process (mod_python embedded in Apache, a WSGI server, or an ASGI server) changes the cost model because the application object and its pools outlive a request.
> >
> > Follow-up: How did FastCGI and SCGI keep the application process alive without embedding the Python interpreter inside the web server?

> [!question] L5: Why did PEP 3333 mandate ISO-8859-1 (Latin-1) string decoding for WSGI environ headers in Python 3 instead of UTF-8?
>
> > [!success]- Answer
> > In Python 3, strings are Unicode code points while network sockets transmit raw 8-bit octets.
> > HTTP headers historically permit arbitrary byte values (such as legacy character encodings or binary tokens) that are not guaranteed to be valid UTF-8 sequences.
> > If a WSGI gateway decoded incoming wire bytes using UTF-8, any request containing non-UTF-8 octets would raise a fatal `UnicodeDecodeError` before reaching application routing logic.
> > ISO-8859-1 (Latin-1) defines a bijective 1-to-1 mapping where every byte value from 0x00 to 0xFF maps directly to the identical Unicode code point from U+0000 to U+00FF.
> > Decoding via Latin-1 can never raise `UnicodeDecodeError`, and encoding the resulting native `str` back to Latin-1 reconstructs the exact original wire bytes without data loss.
> >
> > Follow-up: What type must the response chunks yielded by a PEP 3333 application iterable have, and what happens if an application yields a native `str`?

> [!question] L6: Predict the output and behavior of the following WSGI application when executed by a conforming server:
> ```python
> def broken_app(environ, start_response):
>     start_response("200 OK", [("Content-Type", "text/plain")])
>     yield b"First chunk sent.\n"
>     try:
>         raise ValueError("Database transaction aborted")
>     except ValueError:
>         import sys
>         start_response("500 Internal Error", [("Content-Type", "text/plain")], sys.exc_info())
>         yield b"Error occurred.\n"
> ```
>
> > [!success]- Answer
> > The application will raise an unhandled `ValueError: Database transaction aborted` out of the server's response iteration loop.
> > When the application yields `b"First chunk sent.\n"`, the WSGI server commits and flushes the status line (`HTTP/1.1 200 OK`) and headers to the network client.
> > When the exception occurs and the application invokes `start_response` a second time with `exc_info`, PEP 3333 explicitly mandates that if headers have already been sent, `start_response` MUST re-raise the exception via `raise exc_info[1].with_traceback(exc_info[2])`.
> > The second `start_response` call does not replace the status code with `500`; instead, it raises the original `ValueError`, causing the server to abort the HTTP connection or close the chunked stream prematurely.
> >
> > Follow-up: How must a WSGI application structure its execution to guarantee that an internal error properly emits a `500 Internal Server Error` status?

> [!question] L6: Debug this API: An engineer observes that under high load, their database connection pool is completely exhausted, even though average request latency is under 50 ms; review this custom WSGI middleware:
> ```python
> class ContentTransformerMiddleware:
>     def __init__(self, app):
>         self.app = app
>
>     def __call__(self, environ, start_response):
>         app_iter = self.app(environ, start_response)
>         for chunk in app_iter:
>             yield chunk.replace(b"ALPHA", b"BETA")
> ```
>
> > [!success]- Answer
> > The middleware introduces a critical resource leak by failing to implement and forward the WSGI `close()` lifecycle method.
> > When the middleware executes `yield chunk.replace(...)`, it returns a generator object to the WSGI server.
> > When the request completes normally, or if the client disconnects prematurely, the WSGI server invokes `.close()` on the generator returned by the middleware.
> > However, the generator does not implement a `close()` method that forwards the call to `app_iter.close()`.
> > Frameworks hang per-request cleanup on that hook: Django, for example, runs its registered resource closers and sends `request_finished` from `HttpResponseBase.close()` (django django/http/response.py at the main branch, HttpResponseBase.close), so a middleware that never forwards `close()` to the inner iterable skips that cleanup and anything hung on it, such as per-request connection handling, is left to garbage collection.
> >
> > Follow-up: Rewrite the middleware using a generator wrapper or conforming class that deterministically guarantees `app_iter.close()` execution.

> [!question] L6: Explain why WebSockets cannot be implemented within the standard WSGI (PEP 3333) specification without relying on proprietary server extensions.
>
> > [!success]- Answer
> > WSGI enforces a strictly unidirectional, synchronous request-response execution lifecycle.
> > The server passes an input stream (`wsgi.input`) to read the request body, and the application returns a single iterable yielding outbound byte chunks after invoking `start_response`.
> > WebSockets require a full-duplex, bidirectional framing protocol over a persistent, upgraded TCP connection where incoming and outgoing frames occur concurrently and asynchronously.
> > In WSGI, once `start_response` is called, the application cannot read from `wsgi.input` while simultaneously yielding frames from its response iterable without blocking the calling thread.
> > Furthermore, WSGI provides no standardized mechanism to perform the HTTP `101 Switching Protocols` handshake, access raw underlying socket transports, or receive asynchronous frame events.
> >
> > Follow-up: How did servers like uWSGI support WebSockets in the pre-ASGI era, and what was the drawback?

> [!question] L7: In an ASGI 3.0 application, explain how event backpressure is propagated from a slow network client back to an upstream data producer.
>
> > [!success]- Answer
> > ASGI 3.0 achieves backpressure by leveraging the awaitable completion of the `send` callable in conjunction with server-side transport flow control.
> > When an ASGI application streams response data via `await send({"type": "http.response.body", "body": chunk, "more_body": True})`, the call delegates to the ASGI server's socket transport.
> > If the remote client is slow, the kernel socket buffer fills and the `asyncio` transport's own write buffer grows until it passes its high-water mark (64 KiB by default), at which point the transport calls the protocol's `pause_writing()`.
> > Uvicorn forwards that to `FlowControl.pause_writing`, which sets `write_paused = True` and clears `_is_writable_event` (uvicorn 0.54.0 uvicorn/protocols/http/flow_control.py, FlowControl).
> > The next `await send(...)` enters `RequestResponseCycle.send`, which starts with `await self.flow.drain()` while writing is paused, so the application's coroutine suspends at that await and stops pulling from its database, disk, or generator until the transport drains below the low-water mark and calls `resume_writing()`.
> > The inbound `HIGH_WATER_LIMIT = 65536` in the same module is a different limit that pauses reading of the request body.
> >
> > Follow-up: What happens if an async application schedules multiple `send()` calls concurrently using `asyncio.gather()` or `asyncio.create_task()` without awaiting them sequentially?

> [!question] L7: Contrast the resource initialization patterns of the ASGI 3.0 Lifespan protocol with traditional WSGI module-level startup under multi-process Gunicorn.
>
> > [!success]- Answer
> > WSGI has no startup hook, so resources are created at import time or in server-specific hooks.
> > Under Gunicorn with `preload_app`, module-scope initialization runs in the master before `os.fork()`, so every worker inherits the same file descriptors for a connection pool and their traffic interleaves on shared sockets; without preload each worker imports the application after the fork and the problem does not arise.
> > Operators therefore used server hooks such as `post_fork` to build pools per worker.
> > ASGI 3.0 standardizes the lifecycle with the Lifespan protocol (`scope["type"] == "lifespan"`): each server process sends `lifespan.startup` inside its own event loop, so asynchronous pools, caches, and background tasks are created there, and Uvicorn does this before it creates its listening sockets (uvicorn 0.54.0 uvicorn/server.py, Server.startup).
> >
> > Follow-up: How does the ASGI Lifespan protocol handle a failure during application startup, and how does this affect orchestrators like Kubernetes?

> [!question] L7: An enterprise architecture team plans to migrate a legacy Django/Flask WSGI application with 500 endpoints to an ASGI runtime; outline the migration strategy, key failure modes, and performance trade-offs.
>
> > [!success]- Answer
> > A phased migration must avoid the naive wrap-everything-in-`WsgiToAsgi` trap.
> > Phase 1 isolates workloads: maintain Gunicorn with synchronous workers for traditional relational CRUD endpoints, while deploying a dedicated ASGI cluster (Uvicorn or Granian) behind an API gateway (e.g., Envoy) specifically for WebSockets, SSE, and LLM streaming endpoints.
> > Phase 2 introduces dual-routing: configure Django's native ASGI handler (added in Django 3.0 per its release notes), keeping synchronous ORM endpoints running within `sync_to_async(thread_sensitive=True)` thread pools to prevent thread-local database connection corruption.
> > Phase 3 selectively converts high-throughput I/O-bound endpoints to pure async coroutines using modern async database drivers (`asyncpg` or `psycopg 3` async).
> > The primary failure mode during migration is event loop starvation caused by un-instrumented synchronous logging, legacy cache clients, or blocking third-party SDK calls executing on the main thread.
> >
> > Follow-up: What telemetry metrics should be monitored to detect event loop starvation during the migration?

## Related

Prerequisites: [[Evolution-of-API-Identity-From-HTTP-Basic-and-OAuth-1-0a-to-OAuth-2-1-OIDC-and-DPoP]]

Next: [[History-of-Async-Python-Select-Twisted-Tornado-Gevent-Yield-From-and-Asyncio]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]]
[[The-Origin-and-Architecture-of-Pydantic-Starlette-and-FastAPI]]
[[History-of-HTTP-From-HTTP-0-9-and-RFC-2616-to-RFC-9110-9114-and-RFC-10008]]
[[Annotated-Primary-Source-Reading-Canon-for-Distinguished-API-Engineers]]
- Lab: `labs/tests/f23_history_and_primary_sources/test_history_of_python_web_interfaces_cgi_mod_python_wsgi_pep_333_3333_and_asgi.py`

## Further reading

- [RFC 3875: The Common Gateway Interface (CGI) Version 1.1](https://www.rfc-editor.org/rfc/rfc3875.html)
The primary specification defining environment meta-variables, standard I/O stream piping, and process boundary execution.
- [PEP 333: Python Web Server Gateway Interface v1.0](https://peps.python.org/pep-0333/)
Phillip J. Eby's foundational 2003 proposal establishing the synchronous application callable and decoupling servers from frameworks.
- [PEP 3333: Python Web Server Gateway Interface v1.0.1](https://peps.python.org/pep-3333/)
The updated WSGI standard for Python 3 resolving the Unicode text versus octet byte boundary using Latin-1 bijective decoding.
- [ASGI 3.0 Main Specification](https://asgi.readthedocs.io/en/latest/specs/main.html)
The official standard defining connection scopes, asynchronous receive/send channels, and protocol state transitions.
- [ASGI 3.0 HTTP and WebSocket Protocol Specification](https://asgi.readthedocs.io/en/latest/specs/www.html)
The event dictionary contracts governing HTTP request/response streaming, disconnection handling, and full-duplex WebSocket frames.
- [ASGI 3.0 Lifespan Protocol Specification](https://asgi.readthedocs.io/en/latest/specs/lifespan.html)
The event contract governing deterministic asynchronous application startup and graceful shutdown hooks.
- [httpoxy advisory](https://httpoxy.org/)
The disclosure of the RFC 3875 `HTTP_PROXY` namespace collision, with the per-implementation CVE list (`CVE-2016-5387` for Apache HTTP Server, `CVE-2016-1000110` for Python).
- [NVD: CVE-2016-5387](https://nvd.nist.gov/vuln/detail/CVE-2016-5387)
The record that ties the Apache HTTP Server behavior to RFC 3875 Section 4.1.18.
- [RFC 9112: HTTP/1.1](https://www.rfc-editor.org/rfc/rfc9112.html)
Section 6.3 message body length and Section 11.2 request smuggling, the framing rules a parser behind any Python interface must enforce.
- [PEP 594: Removing dead batteries from the standard library](https://peps.python.org/pep-0594/)
The schedule that deprecated `cgi` and `cgitb` in 3.11 and removed them in 3.13.
- [PEP 703: Making the Global Interpreter Lock Optional in CPython](https://peps.python.org/pep-0703/)
The specification behind free-threaded builds, relevant to thread-based WSGI servers.
- [mod_python 3.5.0 documentation: Introduction](https://modpython.org/live/current/doc-html/introduction.html)
The maintainers' own benchmark of CGI against `mod_python` handlers and the description of the handler phases.
- [Apache Attic: Quetzalcoatl](https://attic.apache.org/projects/quetzalcoatl.html)
The record of when the project that housed `mod_python` was created, retired, and moved to the Attic.
- [mod_wsgi: Processes and Threading](https://modwsgi.readthedocs.io/en/develop/user-guides/processes-and-threading.html)
The maintainer documentation on Apache MPM execution models, sub-interpreters, C extension limits, and daemon-mode isolation.
- [Channels documentation: Channel Layers](https://channels.readthedocs.io/en/stable/topics/channel_layers.html)
The maintainers' statement that channel layers are optional, which marks the move away from the original broker-centered design.
