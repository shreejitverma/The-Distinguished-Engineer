"""Verify stateless MCP calls and the earlier Streamable HTTP session lifecycle."""

from collections.abc import AsyncIterator
from typing import Any

import httpx
import pytest
import pytest_asyncio
from asgi_lifespan import LifespanManager

from api_labs.f21_ai_and_llm_api_engineering.mcp_server import create_mcp_app

MODERN_VERSION = "2026-07-28"
HANDSHAKE_VERSION = "2025-11-25"


@pytest_asyncio.fixture
async def client() -> AsyncIterator[httpx.AsyncClient]:
    app = create_mcp_app()
    async with LifespanManager(app) as manager:
        transport = httpx.ASGITransport(app=manager.app)
        async with httpx.AsyncClient(
            transport=transport,
            base_url="http://testserver",
            headers={"Accept": "application/json, text/event-stream"},
        ) as http_client:
            yield http_client


async def modern_call(
    client: httpx.AsyncClient,
    method: str,
    params: dict[str, Any] | None = None,
    *,
    name: str | None = None,
) -> dict[str, Any]:
    headers = {"MCP-Protocol-Version": MODERN_VERSION, "Mcp-Method": method}
    if name is not None:
        headers["Mcp-Name"] = name
    response = await client.post(
        "/mcp",
        headers=headers,
        json={
            "jsonrpc": "2.0",
            "id": 1,
            "method": method,
            "params": {
                **(params or {}),
                "_meta": {
                    "io.modelcontextprotocol/protocolVersion": MODERN_VERSION,
                    "io.modelcontextprotocol/clientCapabilities": {},
                },
            },
        },
    )

    assert response.status_code == 200, response.text
    assert response.headers["Content-Type"] == "application/json"
    assert "Mcp-Session-Id" not in response.headers
    data = response.json()
    assert data["jsonrpc"] == "2.0"
    assert data["id"] == 1
    assert "error" not in data
    result: dict[str, Any] = data["result"]
    assert result["resultType"] == "complete"
    return result


async def initialize(
    client: httpx.AsyncClient, headers: dict[str, str] | None = None
) -> httpx.Response:
    return await client.post(
        "/mcp",
        headers=headers,
        json={
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": {
                "protocolVersion": HANDSHAKE_VERSION,
                "capabilities": {},
                "clientInfo": {"name": "test-agent", "version": "1.0.0"},
            },
        },
    )


def legacy_headers(initialized: httpx.Response) -> dict[str, str]:
    assert initialized.status_code == 200, initialized.text
    return {
        "Mcp-Session-Id": initialized.headers["Mcp-Session-Id"],
        "MCP-Protocol-Version": HANDSHAKE_VERSION,
    }


async def acknowledge_initialization(client: httpx.AsyncClient, headers: dict[str, str]) -> None:
    notification = await client.post(
        "/mcp",
        json={"jsonrpc": "2.0", "method": "notifications/initialized"},
        headers=headers,
    )
    assert notification.status_code == 202
    assert notification.content == b""


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mcp_initialize_negotiates_protocol_and_capabilities(
    client: httpx.AsyncClient,
) -> None:
    response = await initialize(client)
    assert legacy_headers(response)["Mcp-Session-Id"]
    data = response.json()
    assert data["jsonrpc"] == "2.0"
    assert data["id"] == 1
    result = data["result"]
    assert result["protocolVersion"] == HANDSHAKE_VERSION
    assert {"tools", "resources", "prompts"} <= result["capabilities"].keys()
    assert result["serverInfo"]["name"] == "distinguished-mcp-server"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mcp_initialized_notification_ack(client: httpx.AsyncClient) -> None:
    await acknowledge_initialization(client, legacy_headers(await initialize(client)))


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mcp_discovery_advertises_versions_without_a_session(
    client: httpx.AsyncClient,
) -> None:
    result = await modern_call(client, "server/discover")
    assert MODERN_VERSION in result["supportedVersions"]
    assert {"tools", "resources", "prompts"} <= result["capabilities"].keys()
    assert (
        result["_meta"]["io.modelcontextprotocol/serverInfo"]["name"] == "distinguished-mcp-server"
    )


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mcp_tools_list_schema_and_types(client: httpx.AsyncClient) -> None:
    result = await modern_call(client, "tools/list")
    tools = {tool["name"]: tool for tool in result["tools"]}
    assert {"execute_query", "compute_ratio"} <= tools.keys()
    schema = tools["execute_query"]["inputSchema"]
    assert schema["type"] == "object"
    assert "query" in schema["required"]
    assert schema["properties"]["query"]["type"] == "string"
    limit = schema["properties"]["limit"]
    assert (limit["type"], limit["default"], limit["minimum"], limit["maximum"]) == (
        "integer",
        5,
        1,
        100,
    )


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mcp_tools_call_success_structured_content(client: httpx.AsyncClient) -> None:
    result = await modern_call(
        client,
        "tools/call",
        {"name": "execute_query", "arguments": {"query": "inventory", "limit": 2}},
        name="execute_query",
    )
    assert result.get("isError", False) is False
    structured = result["structuredContent"]
    assert structured["count"] == 2
    assert len(structured["records"]) == 2
    assert result["content"][0]["type"] == "text"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mcp_tools_call_error_recovery_hint_not_rpc_error(client: httpx.AsyncClient) -> None:
    result = await modern_call(
        client,
        "tools/call",
        {"name": "compute_ratio", "arguments": {"numerator": 50.0, "denominator": 0.0}},
        name="compute_ratio",
    )
    assert result["isError"] is True
    assert "ZeroDivisionError" in result["content"][0]["text"]
    assert result["structuredContent"]["error_code"] == "DIVISION_BY_ZERO"
    assert result["structuredContent"]["retryable"] is True
    assert result["structuredContent"]["suggested_fix"] == "Provide non-zero denominator parameter."


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mcp_resources_list_and_read(client: httpx.AsyncClient) -> None:
    uri = "system://specs/protocol"
    listing = await modern_call(client, "resources/list")
    assert any(resource["uri"] == uri for resource in listing["resources"])
    read = await modern_call(client, "resources/read", {"uri": uri}, name=uri)
    assert len(read["contents"]) == 1
    assert MODERN_VERSION in read["contents"][0]["text"]
    assert read["contents"][0]["mimeType"] == "application/json"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mcp_prompts_list_and_get(client: httpx.AsyncClient) -> None:
    listing = await modern_call(client, "prompts/list")
    assert any(prompt["name"] == "incident_triage" for prompt in listing["prompts"])
    result = await modern_call(
        client,
        "prompts/get",
        {
            "name": "incident_triage",
            "arguments": {"alert_name": "high_p99_latency", "severity": "P0"},
        },
        name="incident_triage",
    )
    assert len(result["messages"]) == 1
    message = result["messages"][0]
    assert message["role"] == "user"
    assert "high_p99_latency" in message["content"]["text"]
    assert "severity 'P0'" in message["content"]["text"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mcp_streamable_http_security_dns_rebinding_rejection(
    client: httpx.AsyncClient,
) -> None:
    response = await initialize(client, {"Host": "unlisted.example"})
    assert response.status_code == 421
    assert response.text == "Invalid Host header"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mcp_streamable_http_session_delete_lifecycle(client: httpx.AsyncClient) -> None:
    headers = legacy_headers(await initialize(client))
    await acknowledge_initialization(client, headers)
    deleted = await client.delete("/mcp", headers=headers)
    assert deleted.status_code == 200

    after_delete = await client.post(
        "/mcp",
        json={"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
        headers=headers,
    )
    assert after_delete.status_code == 404
