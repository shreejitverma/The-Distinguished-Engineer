---
type: concept
track: [sde, distinguished, ai-eng]
level:
status: solid
last_reviewed:
sources:
  - "https://modelcontextprotocol.io/specification/2026-07-28"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc8259.html"
  - "https://www.jsonrpc.org/specification"
  - "https://html.spec.whatwg.org/multipage/server-sent-events.html"
  - "https://github.com/modelcontextprotocol/python-sdk"
  - "https://modelcontextprotocol.io/specification/2026-07-28/changelog"
  - "https://modelcontextprotocol.io/specification/2026-07-28/basic"
  - "https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio"
  - "https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http"
  - "https://modelcontextprotocol.io/specification/2026-07-28/server/tools"
  - "https://modelcontextprotocol.io/specification/2026-07-28/server/resources"
  - "https://modelcontextprotocol.io/specification/2026-07-28/server/prompts"
  - "https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization"
  - "https://modelcontextprotocol.io/docs/2026-07-28/tutorials/security/security_best_practices"
  - "https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle"
  - "https://modelcontextprotocol.io/specification/2025-11-25/basic/transports"
  - "https://modelcontextprotocol.io/specification/2025-03-26/changelog"
  - "https://modelcontextprotocol.io/specification/2025-06-18/changelog"
  - "https://github.com/modelcontextprotocol/python-sdk/releases/tag/v2.3.0"
  - "https://pypi.org/project/mcp/2.3.0/"
  - "https://py.sdk.modelcontextprotocol.io/migration/"
  - "https://github.com/modelcontextprotocol/python-sdk/security/advisories/GHSA-9h52-p55h-vw2f"
  - "https://api-security.owasp.org/editions/2023/en/0x11-t10/"
  - "https://docs.python.org/3/howto/free-threading-python.html"
  - "https://blog.python.org/2026/10/python-3152-31410-31318-31216-31118/"
  - "https://fastapi.tiangolo.com/advanced/events/#sub-applications"
  - "https://fastapi.tiangolo.com/advanced/sub-applications/"
  - "https://uvicorn.dev/release-notes/#0540-september-24-2026"
  - "https://hypercorn.readthedocs.io/en/latest/how_to_guides/binds.html"
  - "https://github.com/pgjones/hypercorn"
  - "https://github.com/emmett-framework/granian"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://grpc.io/docs/what-is-grpc/introduction/"
---

# The Model Context Protocol (MCP 2026-07-28, mcp 2.3.0): JSON-RPC 2.0 Lifecycle, Streamable HTTP vs stdio Transports, Tools, Resources, and Prompts

> [!summary] Claim
> MCP gives LLM hosts a JSON-RPC 2.0 contract for tools, resources, and prompts, and the `2026-07-28` revision carries version and capabilities on each request so servers can handle it without a protocol session.

Part of [AI and LLM API Engineering](README.md) in [API Engineering](../README.md).

## TL;DR

- An MCP host connects to servers through clients that exchange JSON-RPC messages over UTF-8 `stdio` or Streamable HTTP.
- Return recoverable tool execution failures in `result` with `isError: true` and enough context for the client to decide whether to retry.
- Reserve the `stdio` wire for newline-delimited JSON-RPC and send diagnostics to `stderr`, since stray `stdout` output can invalidate a message.
- Python SDK `mcp 2.3.0` supports the stateless `2026-07-28` revision and the earlier handshake revisions on the same server (as of 2026-11).
- Choose a service RPC such as gRPC for consumers that need a shared generated interface and have no use for MCP discovery or model-facing tool contracts.

## Mental model

Simplified sequence diagram for `2026-07-28` Streamable HTTP.

```mermaid
sequenceDiagram
    participant Host as Host application
    participant Client as MCP client
    participant Server as MCP server

    opt Discover versions and capabilities
        Client->>Server: POST server/discover with request metadata
        Server-->>Client: supportedVersions and capabilities
    end
    Client->>Server: POST tools/list with request metadata
    Server-->>Client: Tool definitions and input schemas
    Host->>Client: Authorize and invoke selected tool
    Client->>Server: POST tools/call with request metadata
    Server-->>Client: Result with content or input_required
    opt Additional input is required
        Client->>Host: Resolve input request
        Host-->>Client: User input or client-provided data
        Client->>Server: Repeat call with inputResponses
        Server-->>Client: Final result
    end
```

The host owns model integration and permissions, each client handles communication with a server, and the server advertises and executes its capabilities.
An optional `server/discover` exchange provides a version and capability inventory, and each subsequent request repeats the version and client capabilities in `params._meta`.
The host uses `tools/list` to present available tools to the model and applies policy before dispatching a selected call.
If the server needs more input, the client collects it and sends a fresh request carrying the continuation data.
The same request pattern works on `stdio`, where one subprocess pipe carries messages for multiple request IDs. [MCP base protocol](https://modelcontextprotocol.io/specification/2026-07-28/basic), [Streamable HTTP binding](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http)

## How it works

### 1. JSON-RPC 2.0 Wire Framing and Message Types

MCP uses UTF-8 JSON-RPC 2.0 messages (RFC 8259 Section 8.1 and JSON-RPC 2.0 Specification Sections 4 and 5).
The MCP transport determines message boundaries, so there is one JSON-RPC object per `stdio` line or HTTP `POST` body, and an SSE event carries one JSON-RPC message in its data.

1. **Requests** carry `jsonrpc: "2.0"`, a string `method`, a string or integer `id`, and an optional object `params` at the MCP base-message level.
   MCP forbids a null request ID and reuse of an ID while that request is outstanding in `2026-07-28`.
   A `2026-07-28` request needs an object `params._meta` even when its method takes no arguments.
2. **Notifications** carry a method and optional parameters and omit `id`.
   A receiver sends no JSON-RPC reply to a notification.
   HTTP acknowledges an accepted notification with an empty `202 Accepted` response.
   The `2026-07-28` core defines no client-sent notification over HTTP, and the `stdio` binding uses `notifications/cancelled` to cancel an in-flight call.
3. **Responses** carry `jsonrpc: "2.0"`, the request ID, and exactly one of `result` or `error`.
   Base JSON-RPC uses `id: null` when a parse error or invalid request prevents the receiver from identifying an ID.
   Modern MCP ordinary operation results carry `resultType: "complete"`, and an interim input request carries `resultType: "input_required"`. [MCP base protocol](https://modelcontextprotocol.io/specification/2026-07-28/basic), [Revision changelog](https://modelcontextprotocol.io/specification/2026-07-28/changelog)

JSON-RPC 2.0 Section 5.1 defines `-32700` for malformed JSON, `-32600` for an invalid RPC request, `-32601` for an unavailable RPC method, `-32602` for invalid method parameters, and `-32603` for an internal JSON-RPC error.
The modern SDK maps parse and invalid-request errors to HTTP `400 Bad Request` and method-not-found to `404 Not Found` (mcp 2.3.0 mcp/shared/inbound.py, ERROR_CODE_HTTP_STATUS).
The legacy Streamable HTTP implementation can use `REQUEST_CANCELLED = -32800` to settle a request whose stream would otherwise lack a terminal response (mcp 2.3.0 mcp/server/streamable_http.py, StreamableHTTPServerTransport._terminate_unanswered_request).

### 2. Transport Architecture: stdio vs Streamable HTTP

The standard transports carry the same JSON-RPC messages with different framing, cancellation, and failure modes. [MCP transport overview](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports)

#### Standard Input/Output (`stdio`) Transport

The client launches the server as a subprocess and writes UTF-8 JSON-RPC objects to its `stdin`.
The pinned server serializes each outgoing object compactly, appends `"\n"`, and flushes the UTF-8 stream.
Escaped newlines inside JSON strings stay inside the message as JSON escape bytes, while a literal newline splits the wire frame.
Unsolicited diagnostic output can cause a local parse or validation failure in the SDK client, which logs the failure and returns the exception to its message stream (mcp 2.3.0 mcp/client/stdio.py, _parse_line).

With its default OS-backed streams, `stdio_server` tries to duplicate the original pipe descriptors for the protocol, redirect descriptor `0` to the null device and descriptor `1` to OS descriptor `2`, and restore the original descriptors on exit.
If duplicating descriptor `2` fails, stdout diversion uses the null device.
Explicit streams skip descriptor diversion, and OS errors in duplication or diversion can leave the original stream buffer in use.
Keep application diagnostics on `stderr`, since buffered output may flush after the original descriptors are restored (mcp 2.3.0 mcp/server/stdio.py, stdio_server).

#### Streamable HTTP Transport

MCP `2025-03-26` introduced Streamable HTTP to replace the `2024-11-05` HTTP+SSE transport, whose SSE `endpoint` event directs the client to a separate URL for sending messages.
Revisions `2025-03-26` through `2025-11-25` allow a standalone SSE `GET` and optional sessions on the Streamable HTTP endpoint.
The `2026-07-28` binding uses a new `POST` per message, with unary JSON or request-scoped SSE responses. [2025-03-26 changelog](https://modelcontextprotocol.io/specification/2025-03-26/changelog), [2026-07-28 Streamable HTTP](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http)

1. **Client-to-server requests.**
   Send a single JSON-RPC object with `Content-Type: application/json` and `Accept: application/json, text/event-stream`.
   Modern requests mirror the body version in `MCP-Protocol-Version` and the RPC method in `Mcp-Method`.
   For `tools/call`, `prompts/get`, and `resources/read`, `Mcp-Name` mirrors the corresponding tool name, prompt name, or resource URI.
   A tool's `x-mcp-header` schema annotation can also map an argument to an `Mcp-Param-*` header.
   Header and body values must agree, and the modern validator rejects mismatches with HTTP `400 Bad Request` and JSON-RPC `-32020` (`HeaderMismatch`) (mcp 2.3.0 mcp/shared/inbound.py, classify_inbound_request).
   In `mcp 2.3.0`, a missing version header selects the legacy Streamable HTTP handler, and a supplied version outside the handshake set enters the modern validator (mcp 2.3.0 mcp/server/streamable_http_manager.py, StreamableHTTPSessionManager._handle_request).
2. **Server-to-client streams.**
   The client must handle both `application/json` and `text/event-stream` for a `POST` response.
   The SDK formats a modern SSE event as `event: message\r\ndata: <JSON>\r\n\r\n`, where the blank line terminates the event (mcp 2.3.0 mcp/server/_streamable_http_modern.py, _sse_event).
   HTTP chunks and HTTP/2 or HTTP/3 frames may split an SSE event, so parse SSE after HTTP framing (RFC 9112 Section 7.1 and WHATWG HTML, Server-sent events).
   Modern change notifications arrive on the response to `subscriptions/listen`, while request progress arrives on the corresponding request stream.
   The modern handler returns `405 Method Not Allowed` with `Allow: POST` for methods such as `GET` and `DELETE` (RFC 9110 Section 15.5.6) (mcp 2.3.0 mcp/server/_streamable_http_modern.py, handle_modern_request).
   In earlier revisions, the optional SSE `GET` can carry server-initiated messages, and an event store can support replay using `Last-Event-ID`.
3. **Cancellation and teardown.**
   In the modern binding, closing the response stream signals cancellation, a cancelled request gets no further messages, and a lost stream cannot be resumed with `Last-Event-ID`.
   For an older stateful session, a client includes the server-issued `Mcp-Session-Id` on subsequent requests and should submit `DELETE` when finished.
   The SDK's legacy transport returns `200 OK` on successful deletion, and its manager returns `404 Not Found` if the client reuses that ID.
   The earlier specification allows a server to decline client termination with `405 Method Not Allowed` (mcp 2.3.0 mcp/server/streamable_http.py, StreamableHTTPServerTransport._handle_delete_request). [2025-11-25 transport](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports)

### 3. Session Lifecycle and Negotiation

Simplified excerpt of the two protocol flows.

```text
2026-07-28: [Optional discovery] -> [Independently versioned request] -> [Response]
2025-11-25: [Initialize] -> [Initialized notification] -> [Operation] -> [Shutdown]
```

1. **Protocol negotiation.**
   On the modern path, `server/discover` advertises `supportedVersions` and server capabilities, and a client can select a supported revision before its first operation.
   A recognized `UnsupportedProtocolVersionError` advertises the server's supported versions for a corrected modern request.
   In the older handshake, the server honors a supported offer or counteroffers a version it supports, and the client disconnects if it cannot use the counteroffer.
   The pinned SDK accepts the four handshake revisions listed below and counteroffers `2025-11-25` for an unsupported handshake offer (mcp 2.3.0 mcp/server/runner.py, ServerRunner._negotiate_initialize).
   The public `mcp.types.version` module re-exports the registry and its `SUPPORTED_PROTOCOL_VERSIONS` compatibility union (mcp-types 2.3.0 mcp_types/version.py, SUPPORTED_PROTOCOL_VERSIONS).
2. **Capability exchange.**
   The modern request carries `io.modelcontextprotocol/protocolVersion` and `io.modelcontextprotocol/clientCapabilities` in `params._meta`, and can identify the client via `io.modelcontextprotocol/clientInfo`.
   A server can advertise `tools`, `resources`, and `prompts` through discovery and identify itself under `io.modelcontextprotocol/serverInfo` in result `_meta`.
   Capability declarations describe protocol features such as elicitation and list-change notifications, while authorization controls what the caller may invoke.
   Roots, sampling, and logging are deprecated in `2026-07-28`, and modern server-to-client interactions use multi-round requests.
3. **Initialization acknowledgement.**
   The older client must send `notifications/initialized` after a successful `initialize` response.
   The pinned SDK's inbound request gate opens once it records successful initialization, and the later notification separately marks the connection ready for server-initiated traffic (mcp 2.3.0 mcp/server/connection.py, Connection.initialize_accepted).
   Modern requests carry their own metadata, so there is no initialized notification or protocol session ID. [2025-11-25 lifecycle](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle), [2026-07-28 changelog](https://modelcontextprotocol.io/specification/2026-07-28/changelog)

### 4. Tool Contracts: Pydantic inputSchema and isError Recovery Hints

A tool definition requires `name` and an object `inputSchema`, and can advertise `description`, annotations, and `outputSchema`.
The default dialect is JSON Schema 2020-12 when a schema omits `$schema`.
In the pinned Python SDK, the registered function signature supplies the Pydantic argument model and its JSON Schema (mcp 2.3.0 mcp/server/mcpserver/tools/base.py, Tool.from_function).
A published output schema describes `structuredContent`, so a server should keep the selected schema and actual success payload aligned. [MCP tool definitions and output schemas](https://modelcontextprotocol.io/specification/2026-07-28/server/tools)

- **Protocol error.**
  A malformed `tools/call` envelope or an unknown operation can prevent dispatch and yield a top-level JSON-RPC `error`.
  The specification gives `-32602` as an example for an unknown tool, which is distinct from the RPC method `tools/call` itself being unavailable.
- **Execution error.**
  A tool that encounters an out-of-range business input or a failed upstream operation returns a `CallToolResult` with `isError: true`.
  A client can give that result to the model and decide whether a corrected retry is appropriate.
  In the pinned `MCPServer`, application exceptions, argument-model errors, and unknown tool names resolved by the high-level tool manager become execution errors (mcp 2.3.0 mcp/server/mcpserver/tools/tool_manager.py, ToolManager.call_tool).
  An explicit `MCPError` raised during tool dispatch propagates to the RPC error layer (mcp 2.3.0 mcp/server/mcpserver/server.py, MCPServer._handle_call_tool).

Structured tool output was introduced in `2025-06-18`, and `2026-07-28` admits any JSON value in `structuredContent`.
Include readable `content` where clients need a textual representation.
An `input_required` reply represents a pending interaction, such as a request for clarification through elicitation.
The client retries the original method with a fresh JSON-RPC ID and supplies the matching `inputResponses` and any returned `requestState`.
Design checks and side effects so retrying the request cannot apply the same mutation twice. [2025-06-18 changelog](https://modelcontextprotocol.io/specification/2025-06-18/changelog), [2026-07-28 changelog](https://modelcontextprotocol.io/specification/2026-07-28/changelog)

### 5. Resources and Prompts

- **Resources.**
  `resources/list` lists concrete URIs, `resources/templates/list` advertises URI templates, and `resources/read` returns URI-addressed text or binary content.
  Modern clients can ask for resource updates through `resourceSubscriptions` in `subscriptions/listen`.
  The server acknowledges the subset it will deliver and tags subsequent notifications with the subscription ID.
  The older `resources/subscribe` and `resources/unsubscribe` RPCs served that role in handshake revisions. [MCP resources](https://modelcontextprotocol.io/specification/2026-07-28/server/resources), [2026-07-28 changelog](https://modelcontextprotocol.io/specification/2026-07-28/changelog)
- **Prompts.**
  `prompts/list` advertises reusable templates and their arguments, and `prompts/get` renders a sequence of messages with roles and content.
  Clients can expose these templates in a user-controlled picker or slash-command menu.
  A server publishes capabilities for optional change notifications, and clients can use explicit pagination cursors where returned. [MCP prompts](https://modelcontextprotocol.io/specification/2026-07-28/server/prompts)
- On `2026-07-28`, `server/discover`, the tool, resource, resource-template, and prompt lists, and `resources/read` carry `ttlMs` and `cacheScope`.
  Use the freshness hint and invalidate relevant entries on change notifications.
  Keep private entries scoped to the caller's authorization context. [2026-07-28 changelog](https://modelcontextprotocol.io/specification/2026-07-28/changelog)

## Numbers and limits

The values below apply to the cited protocol revisions and the pinned SDK (as of 2026-11).

| Parameter | Value | Source and scope |
|---|---|---|
| Handshake revisions | `2024-11-05`, `2025-03-26`, `2025-06-18`, `2025-11-25` | (mcp-types 2.3.0 mcp_types/version.py, HANDSHAKE_PROTOCOL_VERSIONS) |
| Per-request revision | `2026-07-28` | (mcp-types 2.3.0 mcp_types/version.py, MODERN_PROTOCOL_VERSIONS) |
| Maximum HTTP request body | 4,194,304 bytes (4 MiB) by default | Both HTTP paths reject larger bodies with `413 Content Too Large` (RFC 9110 Section 15.5.14) (mcp 2.3.0 mcp/server/transport_security.py, DEFAULT_MAX_REQUEST_BODY_SIZE). |
| Maximum stateful sessions | 10,000 per manager by default | Legacy session admission returns `503 Service Unavailable` at the cap (mcp 2.3.0 mcp/server/streamable_http_manager.py, DEFAULT_MAX_SESSIONS). |
| Stateful session idle timeout | 1,800 seconds (30 minutes) by default | Applies with no HTTP request in flight, including no open SSE `GET` (mcp 2.3.0 mcp/server/streamable_http_manager.py, DEFAULT_SESSION_IDLE_TIMEOUT). |
| Legacy session ID characters | Visible ASCII `0x21` through `0x7E` | [2025-11-25 transport, Session Management](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports#session-management) |
| Legacy response queue | 16 messages | Capacity of the transport's per-stream message buffer (mcp 2.3.0 mcp/server/streamable_http.py, REQUEST_STREAM_BUFFER_SIZE). |
| Client SSE event cap | 1,048,576 bytes (1 MiB) by default | Bytes buffered for a single event (mcp 2.3.0 mcp/client/streamable_http.py, DEFAULT_MAX_SSE_EVENT_SIZE). |
| Legacy SSE retry delay | 1,000 ms fallback | Used when the server supplies no SSE `retry` value (mcp 2.3.0 mcp/client/streamable_http.py, DEFAULT_RECONNECTION_DELAY_MS). |
| Legacy SSE retry cap | 2 attempts | Client request-stream retry budget, also used as the consecutive-error ceiling on the standalone `GET` loop (mcp 2.3.0 mcp/client/streamable_http.py, MAX_RECONNECTION_ATTEMPTS). |
| `stdio` graceful exit wait | 2 seconds | Begins after closing child `stdin` (mcp 2.3.0 mcp/client/stdio.py, PROCESS_TERMINATION_TIMEOUT). |
| `stdio` POSIX escalation wait | 2 seconds | Grace period between `SIGTERM` and `SIGKILL` (mcp 2.3.0 mcp/client/stdio.py, FORCE_KILL_TIMEOUT). |
| `stdio` writer flush wait | 0.5 seconds | Time to flush accepted outgoing messages before closing child `stdin` (mcp 2.3.0 mcp/client/stdio.py, _WRITER_FLUSH_TIMEOUT). |
| JSON-RPC standard errors | `-32700`, `-32600`, `-32601`, `-32602`, `-32603` | [JSON-RPC 2.0 Section 5.1](https://www.jsonrpc.org/specification#error_object) |
| Legacy stream cancellation | `-32800` | SDK error on a settled legacy request without a response (mcp 2.3.0 mcp/server/streamable_http.py, REQUEST_CANCELLED). |
| Lab suite duration | 10 tests in 0.34 seconds | Single pytest execution on macOS 27.3 arm64 with CPython 3.14.6, using the command below. |

## Portability

This is an in-process ASGI lab with upstream references for the deployment matrix (as of 2026-11). [CPython release announcement](https://blog.python.org/2026/10/python-3152-31410-31318-31216-31118/)
The shell matrix, containers, and live network server runs were paused for this verification.

| Environment / Component | Evidence | Notes and Failure Modes |
|---|---|---|
| CPython `3.12.16` and `3.13.18` | [SDK release metadata](https://pypi.org/project/mcp/2.3.0/) | `mcp 2.3.0` declares `Requires-Python: >=3.10` and lists both minor versions. |
| CPython `3.14.6` and `3.14.10` | Local `3.14.6` run and [SDK release metadata](https://pypi.org/project/mcp/2.3.0/) | The local run used an asyncio test client and exercised neither a subprocess nor HTTP sockets. |
| CPython `3.15.2` and `3.15.2t` | [SDK release metadata](https://pypi.org/project/mcp/2.3.0/), [CPython free-threading guide](https://docs.python.org/3/howto/free-threading-python.html) | The SDK's minimum admits these versions, and free-threaded use depends on the ABI support and GIL behavior of installed dependencies. |
| Debian Trixie and Alpine musl | Container execution paused | Runtime and wheel availability depend on the target image, CPU architecture, and libc. |
| `stdio` | [MCP stdio transport](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio) | EOF on the child's `stdin` provides the portable shutdown signal, and forced termination is OS-specific. |
| Streamable HTTP and legacy HTTP+SSE | [MCP HTTP bindings and backward compatibility](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http#backward-compatibility) | Probe the server and use the request shape for the selected revision. |
| Starlette `1.10.0` and FastAPI `0.162.0` | Local Starlette ASGI run and [FastAPI mount and lifespan docs](https://fastapi.tiangolo.com/advanced/events/#sub-applications) | `MCPServer.streamable_http_app()` returns a Starlette app, and a parent app mounting it must arrange the required session-manager lifespan. |
| Uvicorn `0.54.0` | [Uvicorn release notes](https://uvicorn.dev/release-notes/#0540-september-24-2026) | Experimental HTTP/2 requires `zttp` with `--http zttp --http2`. |
| Hypercorn `0.18.0` | [Hypercorn upstream](https://github.com/pgjones/hypercorn) and installed `hypercorn/config.py` | HTTP/3 requires QUIC support via `aioquic`, a UDP bind, and TLS configuration. |
| Granian `2.8.7` | [Granian server options](https://github.com/emmett-framework/granian) and installed `granian/constants.py` | Select ASGI with lifespan support and an HTTP/1 or HTTP/2 mode. |
| HTTP/1.1 | RFC 9112 Sections 6.3 and 7.1 | A request with content needs a valid `Content-Length` or a transfer coding ending in `chunked`. |
| HTTP/2 and HTTP/3 over QUIC | RFC 9113 Section 5 and RFC 9114 Section 2 | Both multiplex streams, with version negotiation and flow control handled by the client, listener, and proxies. |

## Worked example

The lab serves simulated query results and a ratio calculator that returns a structured recovery hint for division by zero.
It also exposes a URI-addressed resource and a parameterized incident-triage prompt.
The tests drive modern requests through the ASGI interface and exercise legacy initialization, acknowledgement, and deletion separately.

See the [implementation](../labs/src/api_labs/f21_ai_and_llm_api_engineering/mcp_server.py) and [test](../labs/tests/f21_ai_and_llm_api_engineering/test_model_context_protocol_mcp_architecture_json_rpc_transports_and_tool_contracts.py).

```python
"""Model Context Protocol (MCP 2026-07-28, mcp 2.3.0) reference server implementation.

Exposes typed tool contracts with Pydantic inputSchema, structured content responses,
isError recovery hints, resources, prompts, and Streamable HTTP transport bindings
with DNS rebinding defense.
"""

from typing import Annotated, Any

import mcp.types as t
from mcp.server.mcpserver import MCPServer, UserMessage
from mcp.server.transport_security import TransportSecuritySettings
from pydantic import Field
from starlette.applications import Starlette


def build_mcp_server(name: str = "distinguished-mcp-server") -> MCPServer:
    """Build and configure an MCPServer instance with tools, resources, and prompts."""
    server = MCPServer(name)

    @server.tool(
        name="execute_query",
        description="Return simulated records for a query string.",
    )
    def execute_query(
        query: Annotated[str, Field(description="Query label for the simulated records.")],
        limit: Annotated[int, Field(ge=1, le=100, description="Maximum rows to return.")] = 5,
    ) -> t.CallToolResult:
        if not query.strip():
            return t.CallToolResult(
                is_error=True,
                content=[
                    t.TextContent(
                        type="text",
                        text=(
                            "InvalidParameterError: Query string must not be empty. "
                            "Action: provide a non-blank search query."
                        ),
                    )
                ],
                structured_content={
                    "error_code": "EMPTY_QUERY",
                    "retryable": True,
                    "remedy": "Provide non-blank query string.",
                },
            )

        simulated_records: list[dict[str, Any]] = [
            {"id": idx, "query": query, "status": "active"} for idx in range(1, limit + 1)
        ]
        return t.CallToolResult(
            is_error=False,
            content=[
                t.TextContent(
                    type="text",
                    text=f"Generated {limit} simulated record(s).",
                )
            ],
            structured_content={
                "query": query,
                "count": limit,
                "records": simulated_records,
            },
        )

    @server.tool(
        name="compute_ratio",
        description="Compute ratio of numerator to denominator with actionable error hints.",
    )
    def compute_ratio(numerator: float, denominator: float) -> t.CallToolResult:
        if denominator == 0.0:
            return t.CallToolResult(
                is_error=True,
                content=[
                    t.TextContent(
                        type="text",
                        text=(
                            "ZeroDivisionError: Denominator must not be 0. "
                            "Action: Adjust tool arguments to supply a non-zero denominator."
                        ),
                    )
                ],
                structured_content={
                    "error_code": "DIVISION_BY_ZERO",
                    "retryable": True,
                    "suggested_fix": "Provide non-zero denominator parameter.",
                },
            )

        ratio = numerator / denominator
        return t.CallToolResult(
            is_error=False,
            content=[t.TextContent(type="text", text=f"Computed ratio: {ratio}")],
            structured_content={"numerator": numerator, "denominator": denominator, "ratio": ratio},
        )

    @server.resource(
        uri="system://specs/protocol",
        name="Protocol Specification",
        description="Current server protocol metadata and capabilities.",
        mime_type="application/json",
    )
    def get_protocol_spec() -> str:
        return (
            '{"protocol_version": "2026-07-28", "transport": "streamable_http", "status": "active"}'
        )

    @server.prompt(
        name="incident_triage",
        description="Prompt template for investigating automated alerts.",
    )
    def triage_prompt(alert_name: str, severity: str = "P1") -> UserMessage:
        return UserMessage(
            f"Incident triage requested for alert '{alert_name}' at severity "
            f"'{severity}'. Inspect logs, check health, and summarize root cause."
        )

    return server


def create_mcp_app(
    server: MCPServer | None = None,
    allowed_hosts: list[str] | None = None,
    json_response: bool = True,
) -> Starlette:
    """Create a Starlette ASGI app exposing Streamable HTTP for the given MCPServer."""
    if server is None:
        server = build_mcp_server()

    hosts = allowed_hosts if allowed_hosts is not None else ["testserver", "localhost", "127.0.0.1"]
    security_settings = TransportSecuritySettings(
        enable_dns_rebinding_protection=True,
        allowed_hosts=hosts,
    )
    return server.streamable_http_app(
        json_response=json_response,
        transport_security=security_settings,
    )
```

From `labs/` on macOS 27.3 arm64 (Darwin kernel `27.3.0`) with CPython `3.14.6`, the in-process test command was `PYTHONDONTWRITEBYTECODE=1 PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 PYTHONPATH=src .venv/bin/python -m pytest -p pytest_asyncio.plugin -p no:cacheprovider -q tests/f21_ai_and_llm_api_engineering/test_model_context_protocol_mcp_architecture_json_rpc_transports_and_tool_contracts.py`.
Pytest reported an elapsed suite duration that includes test overhead.

```text
..........                                                               [100%]
10 passed in 0.34s
```

## Pitfalls

> [!warning] Pitfall 1: DNS rebinding on local HTTP servers
> **Trigger** An unauthenticated loopback HTTP server accepts requests with an untrusted authority or browser origin.
> **Symptom** A browser can reach private MCP capabilities across the intended local trust boundary.
> The maintainers documented this default on affected Python SDK releases before `1.23.0` as `CVE-2025-66416`.
> **Fix** Upgrade affected servers and configure the allowed `Host` and `Origin` values at the HTTP boundary.
> The pinned SDK app factory supplies loopback defaults when no settings are supplied and its configured `host` is loopback, while bare transport middleware without settings disables the checks (mcp 2.3.0 mcp/server/lowlevel/server.py, Server.streamable_http_app).
> A failed host check in the lab returns `421 Misdirected Request` (RFC 9110 Section 15.5.20). [Python SDK security advisory](https://github.com/modelcontextprotocol/python-sdk/security/advisories/GHSA-9h52-p55h-vw2f)

> [!warning] Pitfall 2: Losing recovery context on tool failures
> **Trigger** A tool raises a generic exception for a correctable input or domain failure.
> **Symptom** The pinned high-level `MCPServer` returns `isError: true`, but the generic exception path exposes a generic tool failure message to the client.
> **Fix** Return an intentional `CallToolResult` with a safe remediation and avoid exposing stack traces or rejected secret values (mcp 2.3.0 mcp/server/mcpserver/server.py, MCPServer._handle_call_tool).

> [!warning] Pitfall 3: Logging to the stdio protocol pipe
> **Trigger** An application or dependency writes diagnostic text to the original `stdout` wire.
> **Symptom** The client sees a malformed or invalid JSON-RPC line and may lose the response it was waiting for.
> **Fix** Send logs to `stderr` and ensure any custom stream or subprocess setup keeps diagnostics outside the protocol pipe (mcp 2.3.0 mcp/server/stdio.py, stdio_server).

> [!warning] Pitfall 4: Offering only one response media type
> **Trigger** A client sends `Accept: application/json` on a `POST` for an SSE-enabled SDK server or to start a modern `subscriptions/listen`.
> **Symptom** The pinned SDK can return `406 Not Acceptable` (RFC 9110 Section 15.5.7).
> Ordinary requests in the SDK's `json_response=True` mode accept JSON alone, while the specification requires clients to offer both types on request `POST`s.
> **Fix** Advertise both types on `POST` and route the response to a decoder using `Content-Type` (mcp 2.3.0 mcp/server/_streamable_http_modern.py, handle_modern_request). [MCP Streamable HTTP, Sending Messages](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http#sending-messages)

> [!warning] Pitfall 5: Upgrading the official FastMCP import to mcp 2.x
> **Trigger** A project retains `from mcp.server.fastmcp import FastMCP` after moving to the official SDK's v2 line.
> **Symptom** Startup fails because the old module path was removed.
> **Fix** Use `from mcp.server.mcpserver import MCPServer` and migrate any context or transport APIs the application used. [Python SDK v2 migration guide](https://py.sdk.modelcontextprotocol.io/migration/)

## Security and robustness

The host, MCP server, and downstream systems each enforce a trust boundary because tool calls can read private data and trigger actions.

1. **HTTP authority, origin, and authorization.**
   With protection enabled, the SDK rejects missing or unlisted `Host` values with `421 Misdirected Request` and disallowed nonempty `Origin` values with `403 Forbidden`.
   The allowlists support exact matches and entries ending in `:*`, and a missing `Origin` is permitted (mcp 2.3.0 mcp/server/transport_security.py, TransportSecurityMiddleware).
   A deployment must carry the intended authority through its trusted ingress and configure these checks for the public endpoint.
   Authenticate remote callers, validate that access tokens are issued for the MCP server, and use separate appropriately scoped credentials for downstream services. [MCP HTTP authorization](https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization), [MCP security best practices](https://modelcontextprotocol.io/docs/2026-07-28/tutorials/security/security_best_practices)
2. **Indirect prompt injection.**
   Treat resource contents, tool output, and third-party tool annotations as untrusted input at the host.
   Keep output as data in the host's message structure and require the application's policy or user approval for sensitive actions that follow.
   See [[Designing-Agent-Friendly-APIs-AXI-Principles-Token-Efficiency-and-Next-Step-Hints|Designing Agent-Friendly APIs]] for result formatting. [MCP tools, Security Considerations](https://modelcontextprotocol.io/specification/2026-07-28/server/tools#security-considerations)
3. **Object and function authorization.**
   A schema can bound shape, length, and numeric range, while a separate policy must authorize the authenticated caller's actual operation and object (OWASP `API1:2023` and `API5:2023`).
   For filesystem tools, resolve paths against server-owned allowed directories and enforce containment during the actual file open to account for symlink races.
   Legacy client-provided roots describe workspace intent, while access enforcement belongs to the process and the server's authorization policy.
   Authenticate and expire continuation state that a client echoes, bind it to the caller and operation, and authorize server-minted handles on every use. [OWASP API Security Top 10](https://api-security.owasp.org/editions/2023/en/0x11-t10/), [MCP security best practices](https://modelcontextprotocol.io/docs/2026-07-28/tutorials/security/security_best_practices)
4. **Resource exhaustion.**
   Limit HTTP input bytes before parsing, bound schema depth and validation cost, and keep network `$ref` resolution opt-in.
   Independently cap tool invocation rate, concurrent streams, execution time, and bytes or tokens returned to the host (OWASP `API4:2023`).
   Page broad results and return an opaque cursor or resource URI when the caller needs more data. [MCP JSON Schema Usage](https://modelcontextprotocol.io/specification/2026-07-28/basic#json-schema-usage), [OWASP API Security Top 10](https://api-security.owasp.org/editions/2023/en/0x11-t10/)

## The principal's view

Adopt MCP when application capabilities need to be discoverable across multiple agent hosts and when the organization can maintain the same permission and versioning policy across those clients.

1. **Interoperability.**
   Publish a narrow set of well-described tools and resources with stable schemas, examples, and access policies.
   Hosts still own approval and presentation, and their supported revisions and optional capabilities determine what users can actually invoke.
2. **Operational trade-offs.**
   A stateless MCP request can reach any replica that advertises the same capabilities and can access the application data it needs.
   Legacy sessions can require stable routing to the process holding the session, and the SDK's `stateless_http=True` option disables legacy session tracking without changing the modern request format.
   Modern `subscriptions/listen` also occupies a connection and may need an application notification bus across replicas.
   Scope shared caches to the contract in `cacheScope` and enforce the caller's authorization before using private cached results.
   For non-idempotent writes, make application-level retries safe with an idempotency key distinct from the JSON-RPC `id`.
3. **When to choose other protocols.**
   - For controlled service-to-service calls with generated contracts, consider gRPC with Protocol Buffers and HTTP/2 and measure the actual workload. [gRPC introduction](https://grpc.io/docs/what-is-grpc/introduction/)
   - For bidirectional media, use a transport designed for frames, backpressure, and real-time delivery.
     See [[Multimodal-API-Design-Chunked-Audio-WebSockets-and-Content-Addressed-Blobs|Multimodal API Design]].
   - For a general-purpose web API, an HTTP resource interface fits clients that primarily need URLs, HTTP caching, and ordinary browser or SDK integration.

## Interview questions

> [!question] L5. Explain the difference between an MCP tool, an MCP resource, and an MCP prompt.
>
> > [!success]- Answer
> > A tool is an executable operation with a JSON Schema argument contract and may have side effects.
> > A resource exposes URI-addressed context via a read operation, and a prompt renders a reusable sequence of conversation messages from named arguments.
> >
> > Follow-up. How does a client learn that a resource changed or that a tool list is stale?

> [!question] L5. Predict the output when an ordinary Python `ValueError` escapes a tool registered with `MCPServer` in `mcp 2.3.0`.
>
> > [!success]- Answer
> > The SDK wraps the exception and places a generic diagnostic in the JSON-RPC `result` with `isError: true`.
> > Raising `MCPError` explicitly follows the top-level JSON-RPC error path (mcp 2.3.0 mcp/server/mcpserver/server.py, MCPServer._handle_call_tool).
> >
> > Follow-up. What recovery information is safe to return for a known validation failure?

> [!question] L6. What changed between HTTP+SSE, the first Streamable HTTP revision, and the 2026 Streamable HTTP revision?
>
> > [!success]- Answer
> > HTTP+SSE uses a receive stream and an endpoint URL announced on that stream for outgoing messages.
> > Streamable HTTP began in `2025-03-26` with a single MCP endpoint, supporting `POST` and an optional SSE `GET` for server-initiated traffic.
> > In `2026-07-28`, the client uses `POST` for its requests, with separate `subscriptions/listen` requests for change streams. [Transport compatibility](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports#backward-compatibility)
> >
> > Follow-up. If an SSE response is buffered at an ingress, what would you inspect before blaming the tool handler?

> [!question] L6. Debug this API. A request to a loopback MCP app with an unlisted `Host` returns `421 Misdirected Request`.
>
> > [!success]- Answer
> > The SDK's enabled DNS rebinding protection rejected the requested authority at the `allowed_hosts` check.
> > Check the value forwarded by the ingress against the configured host and port patterns before changing the allowlist (mcp 2.3.0 mcp/server/transport_security.py, TransportSecurityMiddleware).
> >
> > Follow-up. How does the middleware handle a supplied but unlisted `Origin`?

> [!question] L6. What does `notifications/initialized` do, and which protocol revisions use it?
>
> > [!success]- Answer
> > On the older handshake path, it tells the server that the client has processed the `initialize` result and is ready to operate.
> > The pinned SDK records successful initialization before that notification and uses the notification to mark readiness for outbound requests.
> > In `2026-07-28`, each request carries its own version and capabilities. [2025-11-25 lifecycle](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle), [2026-07-28 changelog](https://modelcontextprotocol.io/specification/2026-07-28/changelog)
> >
> > Follow-up. Why is it a notification, and how does an accepted HTTP notification get acknowledged?

> [!question] L7. Design an MCP service for tens of thousands of concurrent clients across multiple replicas.
>
> > [!success]- Answer
> > Route modern requests for the same service to interchangeable replicas and keep application state in a shared backend behind explicit, authorized handles.
> > Budget concurrent subscription streams separately from unary calls, and deliver updates through a shared notification bus if the publisher and stream owner can differ.
> > Route legacy sessions to their owning workers when those workers keep in-memory session state.
> > Size the deployment from mixed-load measurements that include long-lived connections, slow readers, and reconnections.
> >
> > Follow-up. How would you propagate cancellation to an upstream inference worker while making retries safe?

> [!question] L7. How do you prevent a file-reading MCP tool from becoming a confused deputy?
>
> > [!success]- Answer
> > Bind file access to authenticated principal and server-owned policy every time a file is opened.
> > Treat model-supplied parameters and legacy workspace roots as caller input, and enforce allowed-directory containment and OS permissions independently of the agent prompt.
> > If reading on behalf of the caller through another service, keep the MCP token audience distinct from the downstream credential. [MCP security best practices](https://modelcontextprotocol.io/docs/2026-07-28/tutorials/security/security_best_practices)
> >
> > Follow-up. Where would you enforce containment if a symlink can be changed between validation and opening the file?

> [!question] L7. Compare failure modes and performance costs of local `stdio` and Streamable HTTP.
>
> > [!success]- Answer
> > `stdio` avoids HTTP header processing and shares the lifetime of a subprocess and its pipes, so a process crash or corrupted line can interrupt outstanding requests.
> > HTTP adds connection and framing work but allows independent server deployment and per-request response streams.
> > Modern SSE drops require a fresh request or subscription, while old sessions may support replay if the server stores events.
> >
> > Follow-up. Under which conditions does `stdio_server` divert stray writes to descriptor `1` in the pinned SDK?

## Related

Prerequisites: [[Multimodal-API-Design-Chunked-Audio-WebSockets-and-Content-Addressed-Blobs]]

Next: [[Designing-Agent-Friendly-APIs-AXI-Principles-Token-Efficiency-and-Next-Step-Hints]]

See also:
- [[Structured-Output-Contracts-JSON-Schema-Subsets-for-Constrained-Decoding]]
- [[Streaming-LLM-Token-APIs-SSE-Framing-Heartbeats-and-Mid-Stream-Errors]]
- [[Propagating-Client-Disconnects-to-Cancel-Upstream-GPU-Inference]]
- [[AI-Gateway-Engineering-Semantic-Caching-Provider-Fallbacks-and-Guardrail-Pipelines]]
- [[Token-Aware-Rate-Limiting-Pre-Flight-Reservation-and-Post-Stream-Reconciliation]]

- Lab: `labs/tests/f21_ai_and_llm_api_engineering/test_model_context_protocol_mcp_architecture_json_rpc_transports_and_tool_contracts.py`

## Further reading

- [MCP Specification (2026-07-28)](https://modelcontextprotocol.io/specification/2026-07-28) covers the stateless core, discovery, and standard transports.
- [MCP Streamable HTTP (2025-11-25)](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports) documents optional session identifiers and SSE replay on the older binding.
- [RFC 9110, HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html) defines `Accept` in Section 12.5.1 and HTTP status codes in Section 15.
- [RFC 9112, HTTP/1.1](https://www.rfc-editor.org/rfc/rfc9112.html) explains request body length in Section 6.3 and chunked transfer coding in Section 7.1.
- [RFC 8259, JSON](https://www.rfc-editor.org/rfc/rfc8259.html) defines the JSON grammar and UTF-8 requirement in Section 8.1.
- [JSON-RPC 2.0 Specification](https://www.jsonrpc.org/specification) defines requests, notifications, response IDs, and error objects.
- [WHATWG HTML, Server-sent events](https://html.spec.whatwg.org/multipage/server-sent-events.html) specifies `text/event-stream` framing and `Last-Event-ID`.
- [Model Context Protocol Python SDK v2.3.0](https://github.com/modelcontextprotocol/python-sdk/releases/tag/v2.3.0) identifies the pinned release whose code implements both MCP revision families.
