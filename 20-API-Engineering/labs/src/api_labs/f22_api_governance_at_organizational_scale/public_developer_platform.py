"""Public developer platform engineering: sandboxes, test clocks, and contract automation.

Provides deterministic virtual test clock dependencies, sandbox data partitioning,
egress sinkholing, dynamic OpenAPI filtering, and semantic contract diffing.
"""

from __future__ import annotations

import heapq
from dataclasses import dataclass, field
from datetime import UTC, datetime
from enum import StrEnum
from typing import Annotated, Any, cast

from fastapi import Depends, FastAPI, Header, HTTPException, status
from pydantic import BaseModel, Field

# -----------------------------------------------------------------------------
# Data Models and Enumerations
# -----------------------------------------------------------------------------


class ClockStatus(StrEnum):
    """Lifecycle state of a simulated test clock."""

    READY = "ready"
    ADVANCING = "advancing"
    INTERNAL_FAILURE = "internal_failure"


class ChangeSeverity(StrEnum):
    """Classification of API contract changes."""

    NON_BREAKING = "non_breaking"
    BREAKING = "breaking"


@dataclass(slots=True)
class TestClock:
    """Virtual clock instance for deterministic temporal testing."""

    id: str
    tenant_id: str
    name: str
    frozen_time: int
    status: ClockStatus = ClockStatus.READY
    created: int = field(default_factory=lambda: int(datetime.now(UTC).timestamp()))


@dataclass(slots=True)
class ScheduledEvent:
    """An event scheduled for future execution on a virtual test clock."""

    id: str
    clock_id: str
    trigger_time: int
    event_type: str
    payload: dict[str, Any]
    executed: bool = False


@dataclass(slots=True)
class WebhookDelivery:
    """Sinkholed outbound webhook delivery in sandbox mode."""

    id: str
    tenant_id: str
    clock_id: str | None
    event_type: str
    payload: dict[str, Any]
    delivered_at: int
    is_sandboxed: bool = True


@dataclass(slots=True)
class Customer:
    """Customer entity with optional test clock binding."""

    id: str
    tenant_id: str
    email: str
    clock_id: str | None
    is_sandbox: bool


@dataclass(slots=True)
class Subscription:
    """Subscription entity scheduled against wall clock or virtual test clock."""

    id: str
    tenant_id: str
    customer_id: str
    clock_id: str | None
    current_period_end: int
    interval_seconds: int
    status: str
    is_sandbox: bool


@dataclass(slots=True)
class ContractChange:
    """A detected semantic change between two API contracts."""

    path: str
    method: str | None
    change_type: str
    severity: ChangeSeverity
    description: str


# -----------------------------------------------------------------------------
# Pydantic Schemas for HTTP API
# -----------------------------------------------------------------------------


class CreateClockRequest(BaseModel):
    """Request payload to create a new virtual test clock."""

    name: str = Field(..., min_length=1, max_length=100)
    frozen_time: int = Field(..., ge=0, description="Initial frozen Unix epoch timestamp")


class AdvanceClockRequest(BaseModel):
    """Request payload to advance a virtual test clock."""

    frozen_time: int = Field(..., ge=0, description="Target Unix epoch timestamp")


class ClockResponse(BaseModel):
    """Representation of a virtual test clock."""

    id: str
    name: str
    frozen_time: int
    status: ClockStatus
    created: int


class CreateCustomerRequest(BaseModel):
    """Request payload to create a customer."""

    email: str
    test_clock: str | None = None


class CustomerResponse(BaseModel):
    """Customer response representation."""

    id: str
    email: str
    test_clock: str | None
    is_sandbox: bool


class CreateSubscriptionRequest(BaseModel):
    """Request payload to create a recurring subscription."""

    customer_id: str
    interval_days: int = Field(default=30, ge=1)


class SubscriptionResponse(BaseModel):
    """Subscription response representation."""

    id: str
    customer_id: str
    test_clock: str | None
    current_period_end: int
    status: str
    is_sandbox: bool


# -----------------------------------------------------------------------------
# Platform Engine
# -----------------------------------------------------------------------------


class PlatformEngine:
    """In-memory platform engine managing sandboxes, test clocks, and webhook sinks."""

    def __init__(self) -> None:
        self.clocks: dict[str, TestClock] = {}
        self.customers: dict[str, Customer] = {}
        self.subscriptions: dict[str, Subscription] = {}
        self.scheduled_events: dict[str, list[ScheduledEvent]] = {}
        self.webhook_sink: list[WebhookDelivery] = []
        self._seq: int = 1000

    def next_id(self, prefix: str) -> str:
        """Generate a sequential deterministic identifier."""
        self._seq += 1
        return f"{prefix}_{self._seq}"

    def create_clock(self, tenant_id: str, name: str, frozen_time: int) -> TestClock:
        """Create a new virtual test clock for a tenant."""
        clock_id = self.next_id("clock")
        clock = TestClock(
            id=clock_id,
            tenant_id=tenant_id,
            name=name,
            frozen_time=frozen_time,
            status=ClockStatus.READY,
        )
        self.clocks[clock_id] = clock
        self.scheduled_events[clock_id] = []
        return clock

    def get_clock(self, clock_id: str, tenant_id: str) -> TestClock | None:
        """Retrieve a test clock scoped to a tenant."""
        clock = self.clocks.get(clock_id)
        if clock is not None and clock.tenant_id == tenant_id:
            return clock
        return None

    def schedule_event(
        self,
        clock_id: str,
        trigger_time: int,
        event_type: str,
        payload: dict[str, Any],
    ) -> ScheduledEvent:
        """Schedule a future temporal event attached to a test clock."""
        event_id = self.next_id("evt")
        event = ScheduledEvent(
            id=event_id,
            clock_id=clock_id,
            trigger_time=trigger_time,
            event_type=event_type,
            payload=payload,
        )
        self.scheduled_events.setdefault(clock_id, []).append(event)
        return event

    def advance_clock(
        self, clock_id: str, tenant_id: str, target_time: int
    ) -> tuple[TestClock, list[ScheduledEvent]]:
        """Advance simulated time monotonically and execute all due scheduled events."""
        clock = self.get_clock(clock_id, tenant_id)
        if clock is None:
            raise KeyError(f"Test clock '{clock_id}' not found")

        if clock.status == ClockStatus.ADVANCING:
            raise RuntimeError(f"Test clock '{clock_id}' is already advancing")

        if target_time <= clock.frozen_time:
            raise ValueError(
                f"Target frozen_time ({target_time}) must be strictly greater "
                f"than current frozen_time ({clock.frozen_time})"
            )

        clock.status = ClockStatus.ADVANCING
        executed_events: list[ScheduledEvent] = []

        try:
            # Min-heap of (trigger_time, index): ties run in scheduling order. Processing an
            # event may schedule new ones (the next renewal); any that are also due before
            # target_time join the heap, so one advance replays every period it spans.
            events = self.scheduled_events.setdefault(clock_id, [])
            due = [
                (e.trigger_time, i)
                for i, e in enumerate(events)
                if not e.executed and e.trigger_time <= target_time
            ]
            heapq.heapify(due)
            seen = len(events)
            while due:
                _, index = heapq.heappop(due)
                event = events[index]
                event.executed = True
                executed_events.append(event)
                clock.frozen_time = event.trigger_time
                self._process_event(clock, event)
                for new_index in range(seen, len(events)):
                    if events[new_index].trigger_time <= target_time:
                        heapq.heappush(due, (events[new_index].trigger_time, new_index))
                seen = len(events)

            clock.frozen_time = target_time
            clock.status = ClockStatus.READY
        except Exception:
            clock.status = ClockStatus.INTERNAL_FAILURE
            raise

        return clock, executed_events

    def _process_event(self, clock: TestClock, event: ScheduledEvent) -> None:
        """Process a triggered temporal event (e.g., subscription renewal and webhook)."""
        if event.event_type == "subscription.renew":
            sub_id = str(event.payload.get("subscription_id", ""))
            sub = self.subscriptions.get(sub_id)
            if sub is not None:
                # Advance the subscription by its own interval and schedule the next renewal
                sub.current_period_end += sub.interval_seconds
                self.schedule_event(
                    clock_id=clock.id,
                    trigger_time=sub.current_period_end,
                    event_type="subscription.renew",
                    payload={"subscription_id": sub.id},
                )
                # Dispatch webhook to isolated sandbox sink
                delivery = WebhookDelivery(
                    id=self.next_id("wh"),
                    tenant_id=clock.tenant_id,
                    clock_id=clock.id,
                    event_type="invoice.payment_succeeded",
                    payload={
                        "subscription_id": sub.id,
                        "customer_id": sub.customer_id,
                        "current_period_end": sub.current_period_end,
                    },
                    delivered_at=event.trigger_time,
                    is_sandboxed=True,
                )
                self.webhook_sink.append(delivery)


# -----------------------------------------------------------------------------
# Security & Auth Context
# -----------------------------------------------------------------------------


@dataclass(slots=True)
class AuthContext:
    """Validated API token credentials and execution environment."""

    tenant_id: str
    is_sandbox: bool
    api_key: str


def parse_api_key(
    authorization: Annotated[str | None, Header(description="Bearer token or API Key")] = None,
) -> AuthContext:
    """Extract tenant and sandbox partition mode from key prefixes."""
    if not authorization:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Missing Authorization header",
            headers={"WWW-Authenticate": "Bearer"},
        )

    token = authorization.removeprefix("Bearer ").strip()
    if token.startswith("sk_test_"):
        # Format: sk_test_<tenant>_<random>
        parts = token.split("_")
        tenant = parts[2] if len(parts) >= 3 else "default"
        return AuthContext(tenant_id=tenant, is_sandbox=True, api_key=token)
    elif token.startswith("sk_live_"):
        parts = token.split("_")
        tenant = parts[2] if len(parts) >= 3 else "default"
        return AuthContext(tenant_id=tenant, is_sandbox=False, api_key=token)
    else:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid API key format. Expected 'sk_test_...' or 'sk_live_...'",
            headers={"WWW-Authenticate": "Bearer"},
        )


# -----------------------------------------------------------------------------
# OpenAPI Contract Diffing & Explorer Filtering
# -----------------------------------------------------------------------------


class OpenApiContractService:
    """Utilities for OpenAPI explorer generation and semantic contract diffing."""

    @staticmethod
    def filter_public_schema(openapi_doc: dict[str, Any]) -> dict[str, Any]:
        """Strip internal routes, operations, and schemas tagged with x-internal."""
        filtered_doc: dict[str, Any] = {
            k: v for k, v in openapi_doc.items() if k not in ("paths", "components")
        }
        filtered_paths: dict[str, Any] = {}

        raw_paths = openapi_doc.get("paths")
        if isinstance(raw_paths, dict):
            paths = cast("dict[str, Any]", raw_paths)
            for path_pattern, path_item in paths.items():
                if not isinstance(path_item, dict):
                    continue
                path_dict = cast("dict[str, Any]", path_item)
                if path_dict.get("x-internal") is True:
                    continue

                filtered_operations: dict[str, Any] = {}
                for method, operation in path_dict.items():
                    if isinstance(operation, dict):
                        op_dict = cast("dict[str, Any]", operation)
                        if (
                            op_dict.get("x-internal") is True
                            or op_dict.get("x-visibility") == "private"
                        ):
                            continue
                        filtered_operations[str(method)] = op_dict
                    else:
                        filtered_operations[str(method)] = operation

                if filtered_operations:
                    filtered_paths[str(path_pattern)] = filtered_operations

        filtered_doc["paths"] = filtered_paths

        # Filter internal components
        raw_components = openapi_doc.get("components")
        if isinstance(raw_components, dict):
            components = cast("dict[str, Any]", raw_components)
            filtered_components: dict[str, Any] = {}
            for comp_type, comp_dict in components.items():
                if isinstance(comp_dict, dict):
                    comp_map = cast("dict[str, Any]", comp_dict)
                    filtered_sub: dict[str, Any] = {}
                    for k, v in comp_map.items():
                        if isinstance(v, dict) and not bool(
                            cast("dict[str, Any]", v).get("x-internal", False)
                        ):
                            filtered_sub[str(k)] = v
                    filtered_components[str(comp_type)] = filtered_sub
                else:
                    filtered_components[str(comp_type)] = comp_dict
            filtered_doc["components"] = filtered_components

        return filtered_doc

    @staticmethod
    def diff_contracts(
        old_spec: dict[str, Any],
        new_spec: dict[str, Any],
    ) -> list[ContractChange]:
        """Perform semantic diff between two OpenAPI contracts to detect breaking changes."""
        changes: list[ContractChange] = []
        raw_old_paths = old_spec.get("paths")
        raw_new_paths = new_spec.get("paths")
        old_paths: dict[str, Any] = (
            cast("dict[str, Any]", raw_old_paths) if isinstance(raw_old_paths, dict) else {}
        )
        new_paths: dict[str, Any] = (
            cast("dict[str, Any]", raw_new_paths) if isinstance(raw_new_paths, dict) else {}
        )

        # Check for removed paths
        for path in old_paths:
            path_str = str(path)
            if path_str not in new_paths:
                changes.append(
                    ContractChange(
                        path=path_str,
                        method=None,
                        change_type="path_removed",
                        severity=ChangeSeverity.BREAKING,
                        description=f"Endpoint '{path_str}' was removed from the API contract.",
                    )
                )
            else:
                old_ops_raw = old_paths[path_str]
                new_ops_raw = new_paths[path_str]
                old_ops: dict[str, Any] = (
                    cast("dict[str, Any]", old_ops_raw) if isinstance(old_ops_raw, dict) else {}
                )
                new_ops: dict[str, Any] = (
                    cast("dict[str, Any]", new_ops_raw) if isinstance(new_ops_raw, dict) else {}
                )

                for method in old_ops:
                    method_str = str(method)
                    if method_str.startswith("x-"):
                        continue
                    if method_str not in new_ops:
                        changes.append(
                            ContractChange(
                                path=path_str,
                                method=method_str.upper(),
                                change_type="operation_removed",
                                severity=ChangeSeverity.BREAKING,
                                description=(
                                    f"Operation '{method_str.upper()} {path_str}' was removed."
                                ),
                            )
                        )
                    else:
                        old_op_data = old_ops[method_str]
                        new_op_data = new_ops[method_str]
                        if isinstance(old_op_data, dict) and isinstance(new_op_data, dict):
                            old_op_map = cast("dict[str, Any]", old_op_data)
                            new_op_map = cast("dict[str, Any]", new_op_data)
                            if not old_op_map.get("deprecated") and new_op_map.get("deprecated"):
                                changes.append(
                                    ContractChange(
                                        path=path_str,
                                        method=method_str.upper(),
                                        change_type="operation_deprecated",
                                        severity=ChangeSeverity.NON_BREAKING,
                                        description=(
                                            f"Operation '{method_str.upper()}' on "
                                            f"'{path_str}' was deprecated."
                                        ),
                                    )
                                )

        # Check for newly added paths (non-breaking)
        for path in new_paths:
            path_str = str(path)
            if path_str not in old_paths:
                changes.append(
                    ContractChange(
                        path=path_str,
                        method=None,
                        change_type="path_added",
                        severity=ChangeSeverity.NON_BREAKING,
                        description=f"New endpoint '{path_str}' added to API contract.",
                    )
                )

        return changes


# -----------------------------------------------------------------------------
# FastAPI Factory
# -----------------------------------------------------------------------------


def create_app(engine: PlatformEngine | None = None) -> FastAPI:
    """Create a configured FastAPI developer platform application."""
    app_engine = engine or PlatformEngine()
    app = FastAPI(
        title="Public Developer Platform API",
        version="2026-11-01",
        description="Isolated sandboxes, deterministic test clocks, and contract automation.",
    )

    # ------------------ Test Clock Endpoints ------------------

    @app.post(
        "/v1/test_helpers/test_clocks",
        response_model=ClockResponse,
        status_code=status.HTTP_201_CREATED,
        tags=["Test Helpers"],
    )
    async def create_test_clock(
        payload: CreateClockRequest,
        auth: Annotated[AuthContext, Depends(parse_api_key)],
    ) -> ClockResponse:
        """Create a virtual test clock (sandbox credentials required)."""
        if not auth.is_sandbox:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Test clocks are strictly confined to sandbox environments",
            )

        clock = app_engine.create_clock(
            tenant_id=auth.tenant_id,
            name=payload.name,
            frozen_time=payload.frozen_time,
        )
        return ClockResponse(
            id=clock.id,
            name=clock.name,
            frozen_time=clock.frozen_time,
            status=clock.status,
            created=clock.created,
        )

    @app.get(
        "/v1/test_helpers/test_clocks/{clock_id}",
        response_model=ClockResponse,
        tags=["Test Helpers"],
    )
    async def get_test_clock(
        clock_id: str,
        auth: Annotated[AuthContext, Depends(parse_api_key)],
    ) -> ClockResponse:
        """Retrieve the state of a virtual test clock."""
        if not auth.is_sandbox:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Test clocks are strictly confined to sandbox environments",
            )

        clock = app_engine.get_clock(clock_id, auth.tenant_id)
        if clock is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Test clock '{clock_id}' not found",
            )
        return ClockResponse(
            id=clock.id,
            name=clock.name,
            frozen_time=clock.frozen_time,
            status=clock.status,
            created=clock.created,
        )

    @app.post(
        "/v1/test_helpers/test_clocks/{clock_id}/advance",
        response_model=ClockResponse,
        tags=["Test Helpers"],
    )
    async def advance_test_clock(
        clock_id: str,
        payload: AdvanceClockRequest,
        auth: Annotated[AuthContext, Depends(parse_api_key)],
    ) -> ClockResponse:
        """Advance simulated virtual time and trigger chronological workflow schedules."""
        if not auth.is_sandbox:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Test clocks are strictly confined to sandbox environments",
            )

        try:
            clock, _ = app_engine.advance_clock(
                clock_id=clock_id,
                tenant_id=auth.tenant_id,
                target_time=payload.frozen_time,
            )
        except KeyError:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Test clock '{clock_id}' not found",
            ) from None
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=str(exc),
            ) from exc
        except RuntimeError as exc:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=str(exc),
            ) from exc

        return ClockResponse(
            id=clock.id,
            name=clock.name,
            frozen_time=clock.frozen_time,
            status=clock.status,
            created=clock.created,
        )

    # ------------------ Sandboxed Resources ------------------

    @app.post(
        "/v1/customers",
        response_model=CustomerResponse,
        status_code=status.HTTP_201_CREATED,
        tags=["Customers"],
    )
    async def create_customer(
        payload: CreateCustomerRequest,
        auth: Annotated[AuthContext, Depends(parse_api_key)],
        x_test_clock: Annotated[str | None, Header(alias="X-Test-Clock")] = None,
    ) -> CustomerResponse:
        """Create a customer bound to live or sandbox partition."""
        clock_id = payload.test_clock or x_test_clock

        # Live environment cannot attach test clocks
        if not auth.is_sandbox and clock_id is not None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Cannot attach a test clock to a live environment customer",
            )

        if clock_id is not None:
            clock = app_engine.get_clock(clock_id, auth.tenant_id)
            if clock is None:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=f"Test clock '{clock_id}' does not exist",
                )

        cust_id = app_engine.next_id("cus")
        customer = Customer(
            id=cust_id,
            tenant_id=auth.tenant_id,
            email=payload.email,
            clock_id=clock_id,
            is_sandbox=auth.is_sandbox,
        )
        app_engine.customers[cust_id] = customer

        return CustomerResponse(
            id=customer.id,
            email=customer.email,
            test_clock=customer.clock_id,
            is_sandbox=customer.is_sandbox,
        )

    @app.post(
        "/v1/subscriptions",
        response_model=SubscriptionResponse,
        status_code=status.HTTP_201_CREATED,
        tags=["Subscriptions"],
    )
    async def create_subscription(
        payload: CreateSubscriptionRequest,
        auth: Annotated[AuthContext, Depends(parse_api_key)],
    ) -> SubscriptionResponse:
        """Create recurring subscription inheriting customer test clock and scheduling renewals."""
        cust = app_engine.customers.get(payload.customer_id)
        if cust is None or cust.tenant_id != auth.tenant_id:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Customer '{payload.customer_id}' not found",
            )

        # Enforce sandbox boundary: sandbox customer requires sandbox auth
        if cust.is_sandbox != auth.is_sandbox:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Cross-partition access violation: customer environment mismatch",
            )

        sub_id = app_engine.next_id("sub")
        # Current time reference
        if cust.clock_id:
            clock = app_engine.clocks[cust.clock_id]
            base_time = clock.frozen_time
        else:
            base_time = int(datetime.now(UTC).timestamp())

        interval_seconds = payload.interval_days * 86400
        period_end = base_time + interval_seconds
        subscription = Subscription(
            id=sub_id,
            tenant_id=auth.tenant_id,
            customer_id=cust.id,
            clock_id=cust.clock_id,
            current_period_end=period_end,
            interval_seconds=interval_seconds,
            status="active",
            is_sandbox=auth.is_sandbox,
        )
        app_engine.subscriptions[sub_id] = subscription

        # If attached to a test clock, schedule renewal
        if cust.clock_id:
            app_engine.schedule_event(
                clock_id=cust.clock_id,
                trigger_time=period_end,
                event_type="subscription.renew",
                payload={"subscription_id": sub_id},
            )

        return SubscriptionResponse(
            id=subscription.id,
            customer_id=subscription.customer_id,
            test_clock=subscription.clock_id,
            current_period_end=subscription.current_period_end,
            status=subscription.status,
            is_sandbox=subscription.is_sandbox,
        )

    @app.get(
        "/v1/sandbox/webhooks/sink",
        tags=["Sandbox Debugging"],
        openapi_extra={"x-internal": True},
    )
    async def list_sinkholed_webhooks(
        auth: Annotated[AuthContext, Depends(parse_api_key)],
    ) -> list[dict[str, Any]]:
        """Retrieve delivered sandboxed webhooks from the egress sinkhole."""
        if not auth.is_sandbox:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Sinkhole inspection is only available for sandbox tenants",
            )
        return [
            {
                "id": wh.id,
                "event_type": wh.event_type,
                "clock_id": wh.clock_id,
                "delivered_at": wh.delivered_at,
                "payload": wh.payload,
            }
            for wh in app_engine.webhook_sink
            if wh.tenant_id == auth.tenant_id
        ]

    @app.get(
        "/v1/internal/health",
        tags=["System Internal"],
        openapi_extra={"x-internal": True},
    )
    async def internal_health() -> dict[str, str]:
        """Internal diagnostic health check route."""
        return {"status": "healthy"}

    return app
