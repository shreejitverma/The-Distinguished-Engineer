"""Unit tests for the origin and architecture of Pydantic, Starlette, and FastAPI."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

import httpx
import pydantic_core
import pytest
from pydantic import ValidationError

if TYPE_CHECKING:
    from starlette.types import Message

from api_labs.f23_history_and_primary_sources.type_driven_api_stack import (
    OrderCreate,
    create_app,
    inspect_starlette_route,
    lifecycle_tracker,
    parse_order_direct_json,
    raw_asgi_app,
    validate_strict_vs_lax,
)


@pytest.mark.unit
def test_pydantic_v2_core_schema_and_json_validation() -> None:
    """Verify Pydantic v2 SchemaValidator, direct byte parsing, and strict vs lax modes."""
    # 1. Assert __pydantic_validator__ is a Rust SchemaValidator instance
    validator = OrderCreate.__pydantic_validator__
    assert isinstance(validator, pydantic_core.SchemaValidator)

    # 2. Parse raw JSON bytes directly via validate_json (zero intermediate Python dict)
    raw_bytes = (
        b'{"customer_id": "cust-99", '
        b'"items": [{"sku": "SKU-001", "quantity": 5, "unit_price": 12.50}]}'
    )
    order = parse_order_direct_json(raw_bytes)
    assert order.customer_id == "cust-99"
    assert len(order.items) == 1
    assert order.items[0].sku == "SKU-001"
    assert order.items[0].quantity == 5
    assert order.items[0].unit_price == 12.50
    assert order.priority is False

    # 3. Lax mode coerces string "123" to integer 123
    val_lax = validate_strict_vs_lax("123", strict=False)
    assert val_lax == 123

    # 4. Strict mode rejects coercion from string
    with pytest.raises(ValidationError) as exc_info:
        validate_strict_vs_lax("123", strict=True)
    errors = exc_info.value.errors()
    assert errors[0]["type"] == "int_type"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_raw_asgi_protocol_lifecycle() -> None:
    """Verify raw ASGI 3.0 (scope, receive, send) contract without higher-level frameworks."""
    # Test 200 OK path
    scope: dict[str, Any] = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": "GET",
        "path": "/asgi-ping",
        "headers": [],
    }

    async def receive() -> dict[str, Any]:
        return {"type": "http.request", "body": b"", "more_body": False}

    messages: list[Message] = []

    async def send(message: Message) -> None:
        messages.append(message)

    await raw_asgi_app(scope, receive, send)

    assert len(messages) == 2
    assert messages[0]["type"] == "http.response.start"
    assert messages[0]["status"] == 200
    assert messages[1]["type"] == "http.response.body"
    assert messages[1]["body"] == b'{"protocol": "asgi", "version": "3.0"}'

    # Test 404 path
    scope["path"] = "/nonexistent"
    messages.clear()
    await raw_asgi_app(scope, receive, send)
    assert messages[0]["status"] == 404


@pytest.mark.unit
def test_starlette_path_regex_compilation() -> None:
    """Verify Starlette compile_path converts URL templates into regexes and converters."""
    pattern, params = inspect_starlette_route("/orders/{order_id:int}/items/{item_sku:str}")
    assert params == ["item_sku", "order_id"]
    assert "(?P<order_id>[0-9]+)" in pattern
    assert "(?P<item_sku>[^/]+)" in pattern


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fastapi_request_validation_and_coercion() -> None:
    """Verify FastAPI request handling, Pydantic coercion, and response filtering."""
    app = create_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        # Valid order creation
        valid_payload = {
            "customer_id": "cust-alpha",
            "items": [
                {"sku": "WIDGET-01", "quantity": 2, "unit_price": 25.00},
                {"sku": "GADGET-02", "quantity": 1, "unit_price": 49.99},
            ],
            "priority": True,
        }
        res = await client.post("/orders/101?tenant=acme-corp", json=valid_payload)
        assert res.status_code == 201
        data = res.json()
        assert data["order_id"] == 101
        assert data["customer_id"] == "cust-alpha"
        assert data["items_count"] == 2
        assert data["total_amount"] == 99.99
        assert data["status"] == "pending"
        # Confirm response_model filtered out unexported internal fields
        assert "internal_secret" not in data
        assert "tenant" not in data

        # Invalid path parameter (ge=1 violation)
        res_bad_path = await client.post("/orders/0?tenant=acme-corp", json=valid_payload)
        assert res_bad_path.status_code == 422
        path_err = res_bad_path.json()["detail"][0]
        assert path_err["loc"] == ["path", "order_id"]
        assert "greater than or equal to 1" in path_err["msg"]

        # Invalid body item (quantity=0 violation)
        bad_body = {
            "customer_id": "cust-alpha",
            "items": [{"sku": "BAD-SKU", "quantity": 0, "unit_price": 10.00}],
        }
        res_bad_body = await client.post("/orders/102?tenant=acme-corp", json=bad_body)
        assert res_bad_body.status_code == 422
        body_err = res_bad_body.json()["detail"][0]
        assert body_err["loc"] == ["body", "items", 0, "quantity"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fastapi_dependency_injection_lifecycle_and_caching() -> None:
    """Verify FastAPI Depends() generator exit-stack cleanup and dependency caching."""
    app = create_app()
    lifecycle_tracker.events.clear()
    lifecycle_tracker.tenant_calls = 0
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        payload = {
            "customer_id": "cust-beta",
            "items": [{"sku": "TEST-SKU", "quantity": 1, "unit_price": 10.00}],
        }
        res = await client.post("/orders/201?tenant=corp-beta", json=payload)
        assert res.status_code == 201

        # Check generator lifecycle: session opened and closed within the request
        assert any(e.startswith("session_open_") for e in lifecycle_tracker.events)
        assert any(e.startswith("session_close_") for e in lifecycle_tracker.events)

        open_idx = next(
            i for i, e in enumerate(lifecycle_tracker.events) if e.startswith("session_open_")
        )
        close_idx = next(
            i for i, e in enumerate(lifecycle_tracker.events) if e.startswith("session_close_")
        )
        assert open_idx < close_idx

        # get_tenant_id is reached through get_auth_context and directly, but runs once
        assert lifecycle_tracker.tenant_calls == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fastapi_sync_vs_async_thread_dispatch() -> None:
    """Verify async def handlers run on the event loop while sync def runs in threadpool."""
    app = create_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        async_res = await client.get("/concurrency/async-check")
        assert async_res.status_code == 200
        async_data = async_res.json()
        # Async endpoint executed directly on the main event loop thread
        assert async_data["is_main_thread"] is True

        sync_res = await client.get("/concurrency/sync-check")
        assert sync_res.status_code == 200
        sync_data = sync_res.json()
        # Sync endpoint offloaded to worker threadpool via AnyIO
        assert sync_data["is_main_thread"] is False


@pytest.mark.unit
def test_fastapi_openapi_3_1_generation() -> None:
    """Verify OpenAPI 3.1.0 schema generated from Pydantic models and type hints."""
    app = create_app()
    schema = app.openapi()

    assert schema["openapi"] == "3.1.0"
    assert schema["info"]["title"] == "Type-Driven API Engine"

    # Verify /orders/{order_id} path schema
    orders_path = schema["paths"]["/orders/{order_id}"]
    post_op = orders_path["post"]

    # Verify path and query parameters
    params = post_op["parameters"]
    param_names = [p["name"] for p in params]
    assert "order_id" in param_names
    assert "tenant" in param_names

    # Verify Pydantic components schemas
    components = schema["components"]["schemas"]
    assert "OrderCreate" in components
    assert "OrderItem" in components
    assert "OrderResponse" in components

    order_create_props = components["OrderCreate"]["properties"]
    assert "customer_id" in order_create_props
    assert "items" in order_create_props
    assert "priority" in order_create_props
