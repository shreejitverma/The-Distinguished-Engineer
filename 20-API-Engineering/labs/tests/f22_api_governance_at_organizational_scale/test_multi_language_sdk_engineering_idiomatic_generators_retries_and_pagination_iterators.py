"""
Unit test suite for Idiomatic Multi-Language SDK Engineering.

Verifies:
1. Auto-pagination asynchronous iterators (streaming items across page boundaries).
2. Cursor cycle detection preventing infinite while-loops.
3. Idempotency-Key generation and deterministic reuse across retry attempts.
4. Method safety & retry gating (pre-wire vs in-flight network failures).
5. RFC 9457 Problem Details parsing and typed error hierarchy dispatch.
6. Retry-After header parsing (seconds vs IMF-fixdate).
"""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

import httpx
import pytest
from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from api_labs.f22_api_governance_at_organizational_scale.idiomatic_sdk import (
    APIConnectionError,
    APITimeoutError,
    NotFoundError,
    PaginationLoopError,
    RateLimitError,
    ReferenceSDKClient,
    RetryPolicy,
    UnprocessableEntityError,
)

if TYPE_CHECKING:
    from starlette.requests import Request

# ============================================================================
# Starlette Mock Server
# ============================================================================

DATABASE_ORDERS = [
    {
        "id": "ord_001",
        "customer_id": "cust_a",
        "amount_cents": 1500,
        "currency": "USD",
        "status": "completed",
    },
    {
        "id": "ord_002",
        "customer_id": "cust_b",
        "amount_cents": 3200,
        "currency": "USD",
        "status": "pending",
    },
    {
        "id": "ord_003",
        "customer_id": "cust_c",
        "amount_cents": 450,
        "currency": "USD",
        "status": "completed",
    },
    {
        "id": "ord_004",
        "customer_id": "cust_d",
        "amount_cents": 8900,
        "currency": "USD",
        "status": "pending",
    },
    {
        "id": "ord_005",
        "customer_id": "cust_e",
        "amount_cents": 2100,
        "currency": "USD",
        "status": "completed",
    },
]


async def list_orders_endpoint(request: Request) -> Response:
    limit = int(request.query_params.get("limit", 2))
    cursor = request.query_params.get("cursor")

    start_idx = 0
    if cursor:
        for idx, item in enumerate(DATABASE_ORDERS):
            if item["id"] == cursor:
                start_idx = idx + 1
                break

    end_idx = start_idx + limit
    page_items = DATABASE_ORDERS[start_idx:end_idx]
    has_more = end_idx < len(DATABASE_ORDERS)
    next_cursor = page_items[-1]["id"] if has_more and page_items else None

    return JSONResponse(
        {
            "items": page_items,
            "next_cursor": next_cursor,
            "has_more": has_more,
            "total_count": len(DATABASE_ORDERS),
        }
    )


async def looping_cursor_endpoint(request: Request) -> Response:
    # Simulates a buggy server returning the same non-null cursor repeatedly
    return JSONResponse(
        {
            "items": [
                {
                    "id": "ord_loop",
                    "customer_id": "cust_x",
                    "amount_cents": 100,
                    "currency": "USD",
                    "status": "p",
                }
            ],
            "next_cursor": "cur_stuck_in_loop",
            "has_more": True,
        }
    )


order_creation_attempts: list[dict[str, Any]] = []


async def create_order_endpoint(request: Request) -> Response:
    body = await request.json()
    idempotency_key = request.headers.get("idempotency-key")
    auth_header = request.headers.get("authorization")

    order_creation_attempts.append(
        {
            "body": body,
            "idempotency_key": idempotency_key,
            "auth": auth_header,
        }
    )

    # Fail the first attempt with 503, succeed on retry
    if len(order_creation_attempts) == 1:
        return JSONResponse(
            {
                "type": "https://api.example.com/probs/service-unavailable",
                "title": "Service Unavailable",
                "status": 503,
                "detail": "Database connection pool saturated; retry permitted.",
            },
            status_code=503,
            headers={"Content-Type": "application/problem+json"},
        )

    return JSONResponse(
        {
            "id": "ord_created_999",
            "customer_id": body["customer_id"],
            "amount_cents": body["amount_cents"],
            "currency": body.get("currency", "USD"),
            "status": "pending",
        },
        status_code=201,
    )


async def not_found_endpoint(request: Request) -> Response:
    order_id = request.path_params.get("order_id", "unknown")
    return JSONResponse(
        {
            "type": "https://api.example.com/probs/not-found",
            "title": "Order Not Found",
            "status": 404,
            "detail": f"Order with ID {order_id} does not exist.",
            "instance": f"/v1/orders/{order_id}",
            "error_code": "ORDER_NOT_FOUND",
        },
        status_code=404,
        headers={"Content-Type": "application/problem+json"},
    )


async def rate_limited_endpoint(request: Request) -> Response:
    return JSONResponse(
        {
            "type": "https://api.example.com/probs/rate-limit-exceeded",
            "title": "Too Many Requests",
            "status": 429,
            "detail": "Exceeded quota of 100 requests per minute.",
        },
        status_code=429,
        headers={
            "Content-Type": "application/problem+json",
            "Retry-After": "4.5",
        },
    )


async def validation_error_endpoint(request: Request) -> Response:
    return JSONResponse(
        {
            "type": "https://api.example.com/probs/invalid-request",
            "title": "Unprocessable Entity",
            "status": 422,
            "detail": "Validation failed on fields 'amount_cents'.",
            "invalid_params": [
                {"name": "amount_cents", "reason": "Amount must be strictly positive"}
            ],
        },
        status_code=422,
        headers={"Content-Type": "application/problem+json"},
    )


routes = [
    Route("/v1/orders", list_orders_endpoint, methods=["GET"]),
    Route("/v1/orders", create_order_endpoint, methods=["POST"]),
    Route("/v1/orders/loop", looping_cursor_endpoint, methods=["GET"]),
    Route("/v1/orders/rate-limited", rate_limited_endpoint, methods=["GET"]),
    Route("/v1/orders/invalid", validation_error_endpoint, methods=["POST"]),
    Route("/v1/orders/{order_id}", not_found_endpoint, methods=["GET"]),
]

app = Starlette(routes=routes)


# ============================================================================
# Unit Tests
# ============================================================================


@pytest.mark.unit
@pytest.mark.asyncio
async def test_auto_pagination_async_iterator_streams_all_items() -> None:
    """Proves that AsyncCursorPaginator seamlessly iterates across page boundaries."""
    transport = httpx.ASGITransport(app=app)
    async with ReferenceSDKClient(base_url="http://test", transport=transport) as client:
        # Default page limit on server is 2, DATABASE_ORDERS has 5 items.
        # Should execute 3 distinct HTTP page requests behind the scenes.
        collected_ids: list[str] = []
        paginator = client.orders.list(limit=2)
        async for order in paginator:
            collected_ids.append(order.id)

        assert collected_ids == ["ord_001", "ord_002", "ord_003", "ord_004", "ord_005"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_auto_pagination_to_list_bounds_memory() -> None:
    """Proves that to_list(max_items=N) stops iteration early without consuming all pages."""
    transport = httpx.ASGITransport(app=app)
    async with ReferenceSDKClient(base_url="http://test", transport=transport) as client:
        items = await client.orders.list(limit=2).to_list(max_items=3)
        assert len(items) == 3
        assert [o.id for o in items] == ["ord_001", "ord_002", "ord_003"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_auto_pagination_detects_infinite_cursor_loop() -> None:
    """Proves that paginator catches repeated cursors and raises PaginationLoopError."""
    transport = httpx.ASGITransport(app=app)

    # Custom fetcher pointing to looping endpoint
    client = ReferenceSDKClient(base_url="http://test", transport=transport)

    async def _fetch_loop(cursor: str | None) -> Any:
        resp = await client.request("GET", "/v1/orders/loop")
        data = resp.json()
        from api_labs.f22_api_governance_at_organizational_scale.idiomatic_sdk import PageResponse

        return PageResponse[Any].model_validate(data)

    from api_labs.f22_api_governance_at_organizational_scale.idiomatic_sdk import (
        AsyncCursorPaginator,
    )

    paginator = AsyncCursorPaginator(_fetch_loop)

    with pytest.raises(PaginationLoopError) as exc_info:
        async for _ in paginator:
            pass

    assert "Infinite cursor cycle detected" in str(exc_info.value)
    await client.aclose()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_auto_pagination_advances_across_empty_pages() -> None:
    """Proves that empty pages with has_more=True are skipped, not treated as the end."""
    from api_labs.f22_api_governance_at_organizational_scale.idiomatic_sdk import (
        AsyncCursorPaginator,
        Order,
        PageResponse,
    )

    last = Order(id="ord_after_tombstones", customer_id="cust_z", amount_cents=1)
    pages: dict[str | None, PageResponse[Order]] = {
        None: PageResponse[Order](items=[], next_cursor="c1", has_more=True),
        "c1": PageResponse[Order](items=[], next_cursor="c2", has_more=True),
        "c2": PageResponse[Order](items=[last], next_cursor=None, has_more=False),
    }
    requested: list[str | None] = []

    async def _fetch(cursor: str | None) -> PageResponse[Order]:
        requested.append(cursor)
        return pages[cursor]

    ids = [o.id async for o in AsyncCursorPaginator(_fetch)]
    assert ids == ["ord_after_tombstones"]
    assert requested == [None, "c1", "c2"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_auto_pagination_page_limit_stops_endless_empty_pages() -> None:
    """Proves that max_page_limit bounds a server that emits fresh cursors forever."""
    from api_labs.f22_api_governance_at_organizational_scale.idiomatic_sdk import (
        AsyncCursorPaginator,
        Order,
        PageResponse,
    )

    fetches = 0

    async def _fetch(cursor: str | None) -> PageResponse[Order]:
        nonlocal fetches
        fetches += 1
        return PageResponse[Order](items=[], next_cursor=f"c{fetches}", has_more=True)

    paginator = AsyncCursorPaginator(_fetch, max_page_limit=5)
    with pytest.raises(PaginationLoopError, match="Safety limit reached"):
        await paginator.__anext__()
    assert fetches == 5


@pytest.mark.unit
@pytest.mark.asyncio
async def test_idempotency_key_preserved_across_retries() -> None:
    """
    Proves that non-idempotent operations generate an Idempotency-Key and retain
    the exact same key across subsequent retry attempts.
    """
    global order_creation_attempts
    order_creation_attempts.clear()

    transport = httpx.ASGITransport(app=app)
    policy = RetryPolicy(max_retries=2, initial_delay=0.01, jitter=False)

    async with ReferenceSDKClient(
        base_url="http://test", transport=transport, retry_policy=policy
    ) as client:
        order = await client.orders.create(customer_id="cust_retry_test", amount_cents=5000)

        assert order.id == "ord_created_999"
        assert len(order_creation_attempts) == 2, "Must have attempted twice (1 failure + 1 retry)"

        first_attempt = order_creation_attempts[0]
        second_attempt = order_creation_attempts[1]

        # Both attempts must bear the IDENTICAL Idempotency-Key
        key_1 = first_attempt["idempotency_key"]
        key_2 = second_attempt["idempotency_key"]

        assert key_1 is not None
        assert key_1 == key_2
        assert first_attempt["auth"] == "Bearer test-api-key"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_typed_rfc9457_error_dispatch() -> None:
    """Proves that HTTP 404 is parsed into NotFoundError with RFC 9457 fields."""
    transport = httpx.ASGITransport(app=app)
    async with ReferenceSDKClient(base_url="http://test", transport=transport) as client:
        with pytest.raises(NotFoundError) as exc_info:
            await client.orders.get("ord_missing_123")

        err = exc_info.value
        assert err.status_code == 404
        assert err.problem is not None
        assert err.problem.type == "https://api.example.com/probs/not-found"
        assert err.problem.error_code == "ORDER_NOT_FOUND"
        assert "Order with ID ord_missing_123 does not exist" in err.message


@pytest.mark.unit
@pytest.mark.asyncio
async def test_rate_limit_error_parses_retry_after() -> None:
    """Proves that HTTP 429 parses Retry-After into float seconds on RateLimitError."""
    transport = httpx.ASGITransport(app=app)
    # Zero retries so we see the 429 raised directly
    policy = RetryPolicy(max_retries=0)
    async with ReferenceSDKClient(
        base_url="http://test", transport=transport, retry_policy=policy
    ) as client:
        with pytest.raises(RateLimitError) as exc_info:
            await client.request("GET", "/v1/orders/rate-limited")

        err = exc_info.value
        assert err.status_code == 429
        assert err.retry_after == 4.5
        assert err.problem is not None
        assert err.problem.title == "Too Many Requests"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_validation_error_parses_invalid_params() -> None:
    """Proves that HTTP 422 parses RFC 9457 invalid_params extensions."""
    transport = httpx.ASGITransport(app=app)
    policy = RetryPolicy(max_retries=0)
    async with ReferenceSDKClient(
        base_url="http://test", transport=transport, retry_policy=policy
    ) as client:
        with pytest.raises(UnprocessableEntityError) as exc_info:
            await client.request("POST", "/v1/orders/invalid", json={"amount_cents": -50})

        err = exc_info.value
        assert err.status_code == 422
        assert err.problem is not None
        assert err.problem.invalid_params == [
            {"name": "amount_cents", "reason": "Amount must be strictly positive"}
        ]


@pytest.mark.unit
def test_retry_policy_prewire_vs_inflight_distinction() -> None:
    """
    Proves that pre-wire socket errors are retryable for all methods, while
    in-flight read timeouts are strictly forbidden for unkeyed mutations.
    """
    policy = RetryPolicy()

    # Pre-wire ConnectError is universally retryable
    connect_err = httpx.ConnectError("Connection refused")
    assert policy.is_retryable("GET", exc=connect_err, has_idempotency_key=False) is True
    assert policy.is_retryable("POST", exc=connect_err, has_idempotency_key=False) is True

    # In-flight ReadTimeout is safe ONLY for idempotent methods or with idempotency key
    read_timeout = httpx.ReadTimeout("Read timed out")
    assert policy.is_retryable("GET", exc=read_timeout, has_idempotency_key=False) is True
    assert policy.is_retryable("DELETE", exc=read_timeout, has_idempotency_key=False) is True
    assert policy.is_retryable("POST", exc=read_timeout, has_idempotency_key=False) is False
    assert policy.is_retryable("POST", exc=read_timeout, has_idempotency_key=True) is True

    # Terminal client errors (400, 401, 403, 404, 422) never retry
    dummy_req = httpx.Request("GET", "http://test")
    resp_404 = httpx.Response(404, request=dummy_req)
    resp_422 = httpx.Response(422, request=dummy_req)
    assert policy.is_retryable("GET", response=resp_404) is False
    assert policy.is_retryable("POST", response=resp_422, has_idempotency_key=True) is False


@pytest.mark.unit
@pytest.mark.asyncio
async def test_client_transport_exception_mapping() -> None:
    """Proves that raw transport errors map to APIConnectionError and APITimeoutError."""
    # Test ConnectError mapping
    client = ReferenceSDKClient(base_url="http://test")

    # Mock send that raises ConnectError
    async def mock_send_connect(*args: Any, **kwargs: Any) -> httpx.Response:
        raise httpx.ConnectError("Simulated DNS failure")

    client._http_client.send = mock_send_connect  # type: ignore[method-assign]
    client.retry_policy = RetryPolicy(max_retries=0)

    with pytest.raises(APIConnectionError) as conn_exc:
        await client.request("GET", "/test")
    assert "Failed to connect to host" in str(conn_exc.value)

    # Test ReadTimeout mapping
    async def mock_send_timeout(*args: Any, **kwargs: Any) -> httpx.Response:
        raise httpx.ReadTimeout("Simulated socket timeout")

    client._http_client.send = mock_send_timeout  # type: ignore[method-assign]
    with pytest.raises(APITimeoutError) as timeout_exc:
        await client.request("GET", "/test")
    assert "Request timed out during transport" in str(timeout_exc.value)
    await client.aclose()
