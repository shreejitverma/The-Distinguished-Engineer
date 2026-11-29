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
