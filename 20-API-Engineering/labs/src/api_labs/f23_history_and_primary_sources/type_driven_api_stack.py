"""Type-driven API stack: PEP 484, Pydantic v2, Starlette, and FastAPI architecture."""

from __future__ import annotations

import contextlib
import threading
from typing import TYPE_CHECKING, Annotated, Any

from fastapi import Depends, FastAPI, HTTPException, Path, Query, status
from pydantic import BaseModel, ConfigDict, Field, TypeAdapter
from starlette.routing import compile_path

if TYPE_CHECKING:
    import collections.abc

    from starlette.types import Receive, Scope, Send


# --- 1. Pydantic v2 Core Schema & Direct Byte Validation ---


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


def validate_strict_vs_lax(value: Any, *, strict: bool) -> int:
    """Demonstrate Pydantic v2 strict mode vs lax mode validation."""
    adapter = TypeAdapter(int)
    return adapter.validate_python(value, strict=strict)


# --- 2. Raw ASGI 3.0 Protocol Engine ---


async def raw_asgi_app(scope: Scope, receive: Receive, send: Send) -> None:
    """Minimal ASGI 3.0 application demonstrating the (scope, receive, send) contract."""
    if scope["type"] != "http":
        msg = f"Unsupported scope type: {scope['type']}"
        raise ValueError(msg)

    # Receive request body chunks
    body = bytearray()
    more_body = True
    while more_body:
        message = await receive()
        if message["type"] != "http.request":
            continue
        body.extend(message.get("body", b""))
        more_body = message.get("more_body", False)

    # Dispatch based on method and path
    method = scope.get("method", "GET")
    path = scope.get("path", "/")

    if method == "GET" and path == "/asgi-ping":
        response_body = b'{"protocol": "asgi", "version": "3.0"}'
        await send(
            {
                "type": "http.response.start",
                "status": 200,
                "headers": [
                    (b"content-type", b"application/json"),
                    (b"content-length", str(len(response_body)).encode("ascii")),
                ],
            }
        )
        await send(
            {
                "type": "http.response.body",
                "body": bytes(response_body),
                "more_body": False,
            }
        )
    else:
        err_body = b'{"detail": "Not Found"}'
        await send(
            {
                "type": "http.response.start",
                "status": 404,
                "headers": [
                    (b"content-type", b"application/json"),
                    (b"content-length", str(len(err_body)).encode("ascii")),
                ],
            }
        )
        await send(
            {
                "type": "http.response.body",
                "body": bytes(err_body),
                "more_body": False,
            }
        )


def inspect_starlette_route(path_template: str) -> tuple[str, list[str]]:
    """Compile Starlette route path template into regex pattern and param names."""
    regex, _format_str, convertors = compile_path(path_template)
    return regex.pattern, sorted(convertors.keys())


# --- 3. FastAPI Type-Driven Application & Lifecycle ---


class RequestLifecycleTracker:
    """Tracks dependency resolution and cleanup events across a request."""

    def __init__(self) -> None:
        self.events: list[str] = []
        self.session_id: int = 0
        self.tenant_calls: int = 0


# In-memory storage and lifecycle state
lifecycle_tracker = RequestLifecycleTracker()
order_db: dict[int, dict[str, Any]] = {}


@contextlib.asynccontextmanager
async def lifespan(app: FastAPI) -> collections.abc.AsyncGenerator[None, None]:
    """ASGI Lifespan state machine managing application startup and shutdown."""
    lifecycle_tracker.events.append("lifespan.startup")
    yield
    lifecycle_tracker.events.append("lifespan.shutdown")


# Top-level dependencies for reliable reflection and namespace resolution
async def get_db_session() -> collections.abc.AsyncGenerator[dict[str, Any], None]:
    """Dependency with generator lifecycle (yield)."""
    lifecycle_tracker.session_id += 1
    session_id = lifecycle_tracker.session_id
    lifecycle_tracker.events.append(f"session_open_{session_id}")
    try:
        yield {"session_id": session_id}
    finally:
        lifecycle_tracker.events.append(f"session_close_{session_id}")


def get_tenant_id(
    tenant: Annotated[str, Query(min_length=2)] = "default",
) -> str:
    """Shared sub-dependency to test dependency caching."""
    lifecycle_tracker.tenant_calls += 1
    return tenant


def get_auth_context(
    tenant: Annotated[str, Depends(get_tenant_id)],
) -> dict[str, str]:
    """Dependency depending on get_tenant_id."""
    return {"tenant": tenant, "role": "admin"}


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

    @app.get("/orders/{order_id}", response_model=OrderResponse)
    async def get_order_endpoint(
        order_id: Annotated[int, Path(ge=1, le=999999)],
    ) -> dict[str, Any]:
        if order_id not in order_db:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Order not found")
        return order_db[order_id]

    @app.get("/concurrency/async-check")
    async def async_concurrency_check() -> dict[str, Any]:
        """Runs directly on the asyncio event loop thread."""
        return {
            "thread_name": threading.current_thread().name,
            "is_main_thread": threading.current_thread() is threading.main_thread(),
        }

    @app.get("/concurrency/sync-check")
    def sync_concurrency_check() -> dict[str, Any]:
        """Synchronous endpoint offloaded to AnyIO threadpool."""
        return {
            "thread_name": threading.current_thread().name,
            "is_main_thread": threading.current_thread() is threading.main_thread(),
        }

    return app
