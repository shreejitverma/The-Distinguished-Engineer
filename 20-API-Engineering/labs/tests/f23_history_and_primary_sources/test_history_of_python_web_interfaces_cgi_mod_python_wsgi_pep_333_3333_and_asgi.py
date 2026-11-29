"""Tests for the evolution of Python web interfaces: CGI, WSGI, and ASGI 3.0.

Validates RFC 3875 (CGI 1.1), PEP 333 / PEP 3333 (WSGI 1.0.1), and the ASGI 3.0
specification contracts, including httpoxy mitigation and the WSGI-to-ASGI bridge.
"""

from __future__ import annotations

import typing
from typing import BinaryIO

import httpx
import pytest

from api_labs.f23_history_and_primary_sources.interface_evolution import (
    CGIResponse,
    ClosableResourceIterable,
    DeterministicWsgiToAsgiAdapter,
    StartResponse,
    WSGIDriver,
    WSGIEnvironment,
    asgi_streaming_echo_app,
    build_cgi_environment,
    run_cgi_script,
)


@pytest.mark.unit
def test_cgi_environment_mapping_and_execution() -> None:
    """Test RFC 3875 CGI environment generation and script execution."""
    raw_headers = [
        ("Content-Type", "application/json"),
        ("X-Correlation-ID", "req-12345"),
    ]
    env = build_cgi_environment(
        method="POST",
        uri="/api/v1/resource?action=sync",
        headers=raw_headers,
        body_length=18,
        server_name="api.example.com",
        server_port=443,
    )

    assert env["GATEWAY_INTERFACE"] == "CGI/1.1"
    assert env["REQUEST_METHOD"] == "POST"
    assert env["PATH_INFO"] == "/api/v1/resource"
    assert env["QUERY_STRING"] == "action=sync"
    assert env["CONTENT_TYPE"] == "application/json"
    assert env["CONTENT_LENGTH"] == "18"
    assert env["HTTP_X_CORRELATION_ID"] == "req-12345"

    def dummy_script(environ: dict[str, str], stdin: BinaryIO, stdout: BinaryIO) -> int:
        req_body = stdin.read(int(environ.get("CONTENT_LENGTH", "0")))
        stdout.write(b"Status: 201 Created\r\n")
        stdout.write(b"Content-Type: application/json\r\n")
        stdout.write(
            b"X-Echo-ID: " + environ["HTTP_X_CORRELATION_ID"].encode("ascii") + b"\r\n\r\n"
        )
        stdout.write(b'{"received": ' + req_body + b"}")
        return 0

    response = run_cgi_script(env, b'{"status": "ok"}', dummy_script)
    assert isinstance(response, CGIResponse)
    assert response.status_code == 201
    assert response.reason == "Created"
    assert ("Content-Type", "application/json") in response.headers
    assert ("X-Echo-ID", "req-12345") in response.headers
    assert response.body == b'{"received": {"status": "ok"}}'


@pytest.mark.unit
def test_cgi_httpoxy_mitigation_cve_2016_5387() -> None:
    """Validate RFC 3875 Proxy header namespace collision and its mitigation."""
    headers_with_proxy = [
        ("Proxy", "http://evil-attacker.com:8080"),
        ("X-Safe-Header", "allowed"),
    ]

    # Vulnerable configuration: Proxy header mapped to HTTP_PROXY
    vuln_env = build_cgi_environment(
        method="GET",
        uri="/test",
        headers=headers_with_proxy,
        body_length=0,
        sanitize_httpoxy=False,
    )
    assert vuln_env.get("HTTP_PROXY") == "http://evil-attacker.com:8080"

    # Sanitized configuration: Proxy header stripped
    safe_env = build_cgi_environment(
        method="GET",
        uri="/test",
        headers=headers_with_proxy,
        body_length=0,
        sanitize_httpoxy=True,
    )
    assert "HTTP_PROXY" not in safe_env
    assert "PROXY" not in safe_env
    assert safe_env.get("HTTP_X_SAFE_HEADER") == "allowed"


@pytest.mark.unit
def test_wsgi_pep_3333_contract_and_resource_cleanup() -> None:
    """Validate PEP 3333 WSGI driver, Latin-1 headers, and close() resource cleanup."""
    cleaned_up = False

    class MonitoredIterable(ClosableResourceIterable):
        def close(self) -> None:
            nonlocal cleaned_up
            super().close()
            cleaned_up = True

    def wsgi_app(environ: WSGIEnvironment, start_response: StartResponse) -> typing.Iterable[bytes]:
        assert environ["REQUEST_METHOD"] == "POST"
        assert environ["PATH_INFO"] == "/orders"
        assert environ["QUERY_STRING"] == "filter=active"
        assert environ["wsgi.version"] == (1, 0)

        input_body = environ["wsgi.input"].read()
        assert input_body == b"payload-123"

        status = "200 OK"
        headers = [
            ("Content-Type", "text/plain; charset=latin-1"),
            ("X-Custom-Token", "xyz789"),
        ]
        start_response(status, headers, None)
        return MonitoredIterable([b"Chunk-A;", b"Chunk-B"])

    driver = WSGIDriver(wsgi_app)
    status_code, reason, resp_headers, body, was_closed = driver.handle_request(
        method="POST",
        path="/orders?filter=active",
        headers=[("Content-Type", "text/plain")],
        body=b"payload-123",
    )

    assert status_code == 200
    assert reason == "OK"
    assert ("Content-Type", "text/plain; charset=latin-1") in resp_headers
    assert body == b"Chunk-A;Chunk-B"
    assert was_closed is True
    assert cleaned_up is True


@pytest.mark.unit
def test_wsgi_start_response_error_handling() -> None:
    """Validate PEP 3333 start_response duplicate invocation and exc_info rules."""

    # 1. Calling start_response twice without exc_info must raise an error
    def broken_app(
        environ: WSGIEnvironment, start_response: StartResponse
    ) -> typing.Iterable[bytes]:
        start_response("200 OK", [("Content-Type", "text/plain")], None)
        start_response("500 Internal Error", [("Content-Type", "text/plain")], None)
        return [b"Never reach"]

    driver = WSGIDriver(broken_app)
    with pytest.raises(AssertionError, match="start_response called twice without exc_info"):
        driver.handle_request("GET", "/", [])

    # 2. When exc_info is supplied after transmission started, server must re-raise
    class SimulatedTransmissionError(RuntimeError):
        pass

    def error_after_write_app(
        environ: WSGIEnvironment, start_response: StartResponse
    ) -> typing.Iterable[bytes]:
        write = start_response("200 OK", [("Content-Type", "text/plain")], None)
        write(b"Initial output already transmitted")
        try:
            raise SimulatedTransmissionError("Simulated mid-stream failure")
        except SimulatedTransmissionError:
            import sys

            exc = sys.exc_info()
            start_response("500 Internal Error", [], exc)  # type: ignore[arg-type]
        return []

    driver_err = WSGIDriver(error_after_write_app)
    with pytest.raises(SimulatedTransmissionError, match="Simulated mid-stream failure"):
        driver_err.handle_request("GET", "/", [])


@pytest.mark.unit
@pytest.mark.asyncio
async def test_asgi_3_0_streaming_lifecycle_with_httpx() -> None:
    """Validate ASGI 3.0 streaming echo app over httpx ASGITransport."""
    transport = httpx.ASGITransport(app=asgi_streaming_echo_app)
    async with httpx.AsyncClient(transport=transport, base_url="http://testserver") as client:
        response = await client.post(
            "/stream",
            content=b"abcdefghijklmnopqrstuvwxyz",
            headers={"Content-Type": "application/octet-stream"},
        )

    assert response.status_code == 200
    assert response.headers["content-type"] == "application/octet-stream"
    assert response.headers["x-processed-by"] == "asgi-3.0-reference"
    assert response.content == b"abcdefghijklmnopqrstuvwxyz"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_asgi_lifespan_startup_and_shutdown() -> None:
    """Validate ASGI 3.0 Lifespan protocol startup and shutdown message transitions."""
    events_to_receive: list[typing.MutableMapping[str, typing.Any]] = [
        {"type": "lifespan.startup"},
        {"type": "lifespan.shutdown"},
    ]
    sent_events: list[typing.MutableMapping[str, typing.Any]] = []

    async def mock_receive() -> typing.MutableMapping[str, typing.Any]:
        if events_to_receive:
            return events_to_receive.pop(0)
        return {"type": "dummy"}

    async def mock_send(msg: typing.MutableMapping[str, typing.Any]) -> None:
        sent_events.append(msg)

    scope: typing.MutableMapping[str, typing.Any] = {
        "type": "lifespan",
        "asgi": {"version": "3.0", "spec_version": "2.0"},
    }

    await asgi_streaming_echo_app(scope, mock_receive, mock_send)

    assert len(sent_events) == 2
    assert sent_events[0] == {"type": "lifespan.startup.complete"}
    assert sent_events[1] == {"type": "lifespan.shutdown.complete"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_wsgi_to_asgi_bridge_in_process() -> None:
    """Validate DeterministicWsgiToAsgiAdapter with httpx AsyncClient."""

    def legacy_wsgi_app(
        environ: WSGIEnvironment, start_response: StartResponse
    ) -> typing.Iterable[bytes]:
        method = environ["REQUEST_METHOD"]
        path = environ["PATH_INFO"]
        body = environ["wsgi.input"].read().decode("latin1")
        start_response("200 OK", [("Content-Type", "application/json")], None)
        return [f'{{"method": "{method}", "path": "{path}", "body": "{body}"}}'.encode("latin1")]

    asgi_adapter = DeterministicWsgiToAsgiAdapter(legacy_wsgi_app)
    transport = httpx.ASGITransport(app=asgi_adapter)

    async with httpx.AsyncClient(transport=transport, base_url="http://wsgi-on-asgi") as client:
        resp = await client.post("/legacy/item", content=b"bridged-content")

    assert resp.status_code == 200
    assert resp.headers["content-type"] == "application/json"
    data = resp.json()
    assert data["method"] == "POST"
    assert data["path"] == "/legacy/item"
    assert data["body"] == "bridged-content"
