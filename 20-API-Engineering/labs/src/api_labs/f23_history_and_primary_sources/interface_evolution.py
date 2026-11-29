"""Twenty-five years of Python web interfaces: CGI, mod_python, WSGI, and ASGI.

This module provides executable reference implementations for:
1. RFC 3875 Common Gateway Interface (CGI 1.1) environment mapping and execution.
2. PEP 333 / PEP 3333 Web Server Gateway Interface (WSGI 1.0.1) server driver
   and application contract.
3. ASGI 3.0 asynchronous callable specification (scope, receive, send) for HTTP and lifespan.
4. A deterministic WSGI-to-ASGI bridge demonstrating synchronous-to-asynchronous translation.
"""

from __future__ import annotations

import io
from collections.abc import Callable, Iterable, Iterator, MutableMapping
from dataclasses import dataclass
from typing import Any, BinaryIO

import anyio
import anyio.to_thread

Scope = MutableMapping[str, Any]
Message = MutableMapping[str, Any]
Receive = Callable[[], Any]  # Awaitable[Message]
Send = Callable[[Message], Any]  # Callable[[Message], Awaitable[None]]
ASGIApp = Callable[[Scope, Receive, Send], Any]

WSGIEnvironment = dict[str, Any]
StartResponse = Callable[
    [str, list[tuple[str, str]], tuple[type[BaseException], BaseException, Any] | None],
    Callable[[bytes], None],
]
WSGIApplication = Callable[[WSGIEnvironment, StartResponse], Iterable[bytes]]


# ============================================================================
# 1. RFC 3875: Common Gateway Interface (CGI 1.1)
# ============================================================================


@dataclass(frozen=True)
class CGIResponse:
    """Parsed output of a CGI script execution (RFC 3875 Section 6)."""

    status_code: int
    reason: str
    headers: list[tuple[str, str]]
    body: bytes


def build_cgi_environment(
    method: str,
    uri: str,
    headers: list[tuple[str, str]],
    body_length: int,
    *,
    server_name: str = "localhost",
    server_port: int = 80,
    sanitize_httpoxy: bool = True,
) -> dict[str, str]:
    """Map an HTTP request to RFC 3875 CGI environment variables.

    Implements RFC 3875 Section 4.1 (Request Meta-Variables) and Section 4.1.18
    (Protocol-Specific Meta-Variables).

    If sanitize_httpoxy is True, strips or ignores the Proxy header to mitigate
    CVE-2016-5387 (the httpoxy namespace collision with HTTP_PROXY).
    """
    path, _, query = uri.partition("?")
    env: dict[str, str] = {
        "GATEWAY_INTERFACE": "CGI/1.1",
        "SERVER_PROTOCOL": "HTTP/1.1",
        "SERVER_SOFTWARE": "DistinguishedCGI/1.0",
        "REQUEST_METHOD": method.upper(),
        "SCRIPT_NAME": "",
        "PATH_INFO": path,
        "QUERY_STRING": query,
        "SERVER_NAME": server_name,
        "SERVER_PORT": str(server_port),
    }

    if body_length > 0:
        env["CONTENT_LENGTH"] = str(body_length)

    for raw_name, value in headers:
        normalized = raw_name.upper().replace("-", "_")
        if normalized == "CONTENT_TYPE":
            env["CONTENT_TYPE"] = value
        elif normalized == "CONTENT_LENGTH":
            env["CONTENT_LENGTH"] = value
        elif normalized == "PROXY":
            if not sanitize_httpoxy:
                # Vulnerable behavior: RFC 3875 Section 4.1.18 creates HTTP_PROXY
                env["HTTP_PROXY"] = value
            # When sanitized, Proxy header is dropped to prevent httpoxy hijack
        else:
            env[f"HTTP_{normalized}"] = value

    return env


def run_cgi_script(
    env: dict[str, str],
    stdin_bytes: bytes,
    script_entrypoint: Callable[[dict[str, str], BinaryIO, BinaryIO], int],
) -> CGIResponse:
    """Execute a CGI script entrypoint using emulated stdin/stdout streams.

    Simulates the process boundary execution where the script consumes
    environment variables and stdin, then writes CGI headers and body to stdout.
    """
    stdin_stream = io.BytesIO(stdin_bytes)
    stdout_stream = io.BytesIO()

    exit_code = script_entrypoint(env, stdin_stream, stdout_stream)
    if exit_code != 0:
        return CGIResponse(
            status_code=500,
            reason="Internal Server Error",
            headers=[("Content-Type", "text/plain; charset=utf-8")],
            body=b"CGI Process Failed",
        )

    raw_output = stdout_stream.getvalue()
    header_bytes, _, body = raw_output.partition(b"\r\n\r\n")
    if not header_bytes and b"\n\n" in raw_output:
        header_bytes, _, body = raw_output.partition(b"\n\n")

    status_code = 200
    reason = "OK"
    parsed_headers: list[tuple[str, str]] = []

    for line in header_bytes.splitlines():
        decoded_line = line.decode("latin1").strip()
        if not decoded_line:
            continue
        key, sep, val = decoded_line.partition(":")
        if not sep:
            continue
        k_clean = key.strip()
        v_clean = val.strip()
        if k_clean.lower() == "status":
            parts = v_clean.split(None, 1)
            status_code = int(parts[0])
            reason = parts[1] if len(parts) > 1 else ""
        else:
            parsed_headers.append((k_clean, v_clean))

    return CGIResponse(
        status_code=status_code,
        reason=reason,
        headers=parsed_headers,
        body=body,
    )


# ============================================================================
# 2. PEP 333 / PEP 3333: Web Server Gateway Interface (WSGI 1.0.1)
# ============================================================================


class ClosableResourceIterable:
    """WSGI response iterable with guaranteed close() lifecycle tracking.

    PEP 3333 specifies: 'If the iterable returned by the application has a
    close() method, the server or gateway must call that method upon completion
    of the current request'.
    """

    def __init__(self, chunks: Iterable[bytes]) -> None:
        self._chunks = list(chunks)
        self.closed: bool = False
        self._iter = iter(self._chunks)

    def __iter__(self) -> Iterator[bytes]:
        return self

    def __next__(self) -> bytes:
        if self.closed:
            raise StopIteration
        return next(self._iter)

    def close(self) -> None:
        self.closed = True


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
        *,
        server_name: str = "127.0.0.1",
        server_port: int = 8000,
    ) -> tuple[int, str, list[tuple[str, str]], bytes, bool]:
        """Invoke WSGI app and enforce start_response / iterable close() contract."""
        path_info, _, query_string = path.partition("?")

        # PEP 3333: environ keys and values must be native str, decoded via Latin-1
        environ: WSGIEnvironment = {
            "REQUEST_METHOD": method.upper(),
            "SCRIPT_NAME": "",
            "PATH_INFO": path_info,
            "QUERY_STRING": query_string,
            "SERVER_NAME": server_name,
            "SERVER_PORT": str(server_port),
            "SERVER_PROTOCOL": "HTTP/1.1",
            "wsgi.version": (1, 0),
            "wsgi.url_scheme": "http",
            "wsgi.input": io.BytesIO(body),
            "wsgi.errors": io.StringIO(),
            "wsgi.multithread": False,
            "wsgi.multiprocess": False,
            "wsgi.run_once": True,
        }

        if body:
            environ["CONTENT_LENGTH"] = str(len(body))

        for key, value in headers:
            norm_key = key.upper().replace("-", "_")
            if norm_key == "CONTENT_TYPE":
                environ["CONTENT_TYPE"] = value
            elif norm_key == "CONTENT_LENGTH":
                environ["CONTENT_LENGTH"] = value
            else:
                environ[f"HTTP_{norm_key}"] = value

        response_status: str | None = None
        response_headers: list[tuple[str, str]] | None = None
        headers_sent = False
        pushed_chunks: list[bytes] = []

        def start_response(
            status: str,
            resp_headers: list[tuple[str, str]],
            exc_info: tuple[type[BaseException], BaseException, Any] | None = None,
        ) -> Callable[[bytes], None]:
            nonlocal response_status, response_headers, headers_sent
            if exc_info:
                try:
                    if headers_sent:
                        # PEP 3333: if headers already sent, re-raise original exception
                        raise exc_info[1].with_traceback(exc_info[2])
                finally:
                    exc_info = None  # Prevent circular reference
            elif response_status is not None:
                raise AssertionError("start_response called twice without exc_info")

            response_status = status
            response_headers = list(resp_headers)

            def write(data: bytes) -> None:
                nonlocal headers_sent
                headers_sent = True
                pushed_chunks.append(data)

            return write

        iterable = self.application(environ, start_response)
        body_chunks: list[bytes] = list(pushed_chunks)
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

        if response_status is None or response_headers is None:
            raise AssertionError("WSGI application terminated without calling start_response")

        status_code_str, _, reason = response_status.partition(" ")
        status_code = int(status_code_str)
        return status_code, reason, response_headers, b"".join(body_chunks), was_closed


# ============================================================================
# 3. ASGI 3.0: Specification & Implementations
# ============================================================================


class ASGIContractError(RuntimeError):
    """Raised when an application breaks the ASGI 3.0 event protocol."""


async def asgi_streaming_echo_app(scope: Scope, receive: Receive, send: Send) -> None:
    """Raw ASGI 3.0 HTTP streaming application.

    Validates scope, streams request chunks via receive(), and streams response
    via send().
    """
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

    # Send response status and headers
    headers: list[tuple[bytes, bytes]] = [
        (b"content-type", b"application/octet-stream"),
        (b"x-processed-by", b"asgi-3.0-reference"),
    ]
    await send(
        {
            "type": "http.response.start",
            "status": 200,
            "headers": headers,
        }
    )

    # Stream the echoed body in two discrete chunks to prove streaming support
    half = len(received_body) // 2
    first_chunk = bytes(received_body[:half])
    second_chunk = bytes(received_body[half:])

    await send(
        {
            "type": "http.response.body",
            "body": first_chunk,
            "more_body": True,
        }
    )
    await send(
        {
            "type": "http.response.body",
            "body": second_chunk,
            "more_body": False,
        }
    )


# ============================================================================
# 4. WSGI-to-ASGI Adapter: Bridging Synchronous & Asynchronous Paradigms
# ============================================================================


class DeterministicWsgiToAsgiAdapter:
    """In-process WSGI-to-ASGI 3.0 adapter demonstrating synchronous offloading.

    Illustrates how ASGI servers (or asgiref.wsgi.WsgiToAsgi) bridge blocking
    WSGI applications:
    1. Buffers all incoming ASGI http.request messages into a byte stream
       because WSGI's wsgi.input is a synchronous blocking read interface.
    2. Dispatches the WSGI application onto a worker thread via anyio.to_thread
       to prevent blocking the ASGI event loop.
    3. Translates start_response and chunk yields into asynchronous
       http.response.start and http.response.body messages.
    """

    def __init__(self, wsgi_app: WSGIApplication) -> None:
        self.wsgi_app = wsgi_app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            raise ASGIContractError("WsgiToAsgi adapter only supports 'http' scope")

        # Step 1: Drain request body from async receive stream into in-memory buffer
        body_buffer = io.BytesIO()
        more_body = True
        while more_body:
            message = await receive()
            if message["type"] != "http.request":
                raise ASGIContractError(f"Unexpected receive message: {message['type']}")
            body_buffer.write(message.get("body", b""))
            more_body = message.get("more_body", False)

        body_buffer.seek(0)
        request_body_bytes = body_buffer.getvalue()

        # Step 2: Build WSGI environ from ASGI scope
        path = scope["path"]
        query_string = scope.get("query_string", b"").decode("latin1")
        environ: WSGIEnvironment = {
            "REQUEST_METHOD": scope["method"],
            "SCRIPT_NAME": scope.get("root_path", ""),
            "PATH_INFO": path,
            "QUERY_STRING": query_string,
            "SERVER_PROTOCOL": f"HTTP/{scope.get('http_version', '1.1')}",
            "wsgi.version": (1, 0),
            "wsgi.url_scheme": scope.get("scheme", "http"),
            "wsgi.input": io.BytesIO(request_body_bytes),
            "wsgi.errors": io.StringIO(),
            "wsgi.multithread": True,
            "wsgi.multiprocess": False,
            "wsgi.run_once": False,
        }

        server = scope.get("server")
        if server:
            environ["SERVER_NAME"] = server[0]
            environ["SERVER_PORT"] = str(server[1])
        else:
            environ["SERVER_NAME"] = "localhost"
            environ["SERVER_PORT"] = "80"

        for raw_name, raw_value in scope.get("headers", []):
            name_str = raw_name.decode("latin1").lower()
            val_str = raw_value.decode("latin1")
            if name_str == "content-type":
                environ["CONTENT_TYPE"] = val_str
            elif name_str == "content-length":
                environ["CONTENT_LENGTH"] = val_str
            else:
                environ[f"HTTP_{name_str.upper().replace('-', '_')}"] = val_str

        # Step 3: Run WSGI application in worker thread and collect results
        def run_sync_app() -> tuple[int, list[tuple[bytes, bytes]], list[bytes]]:
            captured_status: int = 500
            captured_headers: list[tuple[bytes, bytes]] = []

            def start_response(
                status: str,
                headers: list[tuple[str, str]],
                exc_info: tuple[type[BaseException], BaseException, Any] | None = None,
            ) -> Callable[[bytes], None]:
                nonlocal captured_status, captured_headers
                code_str, _, _ = status.partition(" ")
                captured_status = int(code_str)
                captured_headers = [
                    (h_name.lower().encode("latin1"), h_val.encode("latin1"))
                    for h_name, h_val in headers
                ]

                def dummy_write(_: bytes) -> None:
                    pass

                return dummy_write

            iterable = self.wsgi_app(environ, start_response)
            chunks: list[bytes] = []
            try:
                for chunk in iterable:
                    chunks.append(chunk)
            finally:
                close_method: Any = getattr(iterable, "close", None)
                if callable(close_method):
                    close_method()

            return captured_status, captured_headers, chunks

        # Offload blocking WSGI execution to worker thread pool
        status_code, resp_headers, body_chunks = await anyio.to_thread.run_sync(run_sync_app)

        # Step 4: Emit ASGI send messages back on the event loop
        await send(
            {
                "type": "http.response.start",
                "status": status_code,
                "headers": resp_headers,
            }
        )

        full_body = b"".join(body_chunks)
        await send(
            {
                "type": "http.response.body",
                "body": full_body,
                "more_body": False,
            }
        )
