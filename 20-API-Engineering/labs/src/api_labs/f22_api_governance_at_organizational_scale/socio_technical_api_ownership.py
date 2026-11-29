"""Socio-technical API ownership, Conway's Law, and domain boundary patterns.

Demonstrates the architectural contrast between exposing internal database
tables or organizational microservices directly versus decoupling external
contracts through Domain-Driven Design (DDD) aggregate roots, published
languages, and Anti-Corruption Layers (ACL).
"""

from __future__ import annotations

import datetime
import uuid
from dataclasses import dataclass, field
from typing import Any

from fastapi import APIRouter, FastAPI, HTTPException, Request, Response, status
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field


# -----------------------------------------------------------------------------
# RFC 9457 Problem Details Model
# -----------------------------------------------------------------------------
class ProblemDetails(BaseModel):
    """RFC 9457 standard problem details payload."""

    model_config = ConfigDict(extra="forbid")

    type: str = "about:blank"
    title: str
    status: int
    detail: str
    instance: str | None = None
    invalid_params: list[dict[str, Any]] | None = None


# -----------------------------------------------------------------------------
# Antipattern 1: Internal Database Schema and Table-Backed Entities
# -----------------------------------------------------------------------------
@dataclass
class DatabaseUserRowV1:
    """Represents a direct row in the internal legacy SQL 'users' table."""

    id: int
    username: str
    email: str
    credential_hash: str
    is_admin: bool = False
    credit_balance_cents: int = 0
    is_deleted: bool = False
    created_at: str = field(default_factory=lambda: datetime.datetime.now(datetime.UTC).isoformat())


@dataclass
class DatabaseOrderRowV1:
    """Represents a direct row in the internal legacy SQL 'orders' table."""

    id: int
    user_id: int  # Raw foreign key
    total_amount_cents: int
    status: str  # Raw SQL enum / string: 'PENDING', 'PAID', 'SHIPPED'
    db_version: int = 1  # Optimistic concurrency column leaking from DB


class TableBackedStorage:
    """Simulates an internal relational database with mutable tables."""

    def __init__(self) -> None:
        self.users: dict[int, DatabaseUserRowV1] = {}
        self.orders: dict[int, DatabaseOrderRowV1] = {}
        self.next_user_id = 1
        self.next_order_id = 1

    def insert_user(
        self, username: str, email: str, credential_hash: str, is_admin: bool = False
    ) -> DatabaseUserRowV1:
        user = DatabaseUserRowV1(
            id=self.next_user_id,
            username=username,
            email=email,
            credential_hash=credential_hash,
            is_admin=is_admin,
        )
        self.users[user.id] = user
        self.next_user_id += 1
        return user

    def insert_order(
        self, user_id: int, total_amount_cents: int, status_code: str = "PENDING"
    ) -> DatabaseOrderRowV1:
        if user_id not in self.users or self.users[user_id].is_deleted:
            raise ValueError(f"Foreign key violation: user_id={user_id} does not exist")
        order = DatabaseOrderRowV1(
            id=self.next_order_id,
            user_id=user_id,
            total_amount_cents=total_amount_cents,
            status=status_code,
        )
        self.orders[order.id] = order
        self.next_order_id += 1
        return order


# -----------------------------------------------------------------------------
# Antipattern 1 API: Direct Table-Backed Endpoints (Entity-CRUD)
# -----------------------------------------------------------------------------
def create_table_backed_router(storage: TableBackedStorage) -> APIRouter:
    """Exposes internal database tables directly over HTTP.

    Antipattern traits:
    - Exposes auto-increment integer IDs.
    - Exposes internal DB columns (credential_hash, is_admin, db_version, is_deleted).
    - Vulnerable to Mass Assignment (BOPLA, OWASP API3:2023).
    - Requires client to know internal foreign keys.
    """
    router = APIRouter(prefix="/db")

    @router.post("/users", status_code=status.HTTP_201_CREATED)
    async def create_user(request: Request) -> dict[str, Any]:
        data = await request.json()
        # Direct mass-assignment from unvalidated payload into database model
        user = DatabaseUserRowV1(
            id=storage.next_user_id,
            username=data.get("username", ""),
            email=data.get("email", ""),
            credential_hash="hashed_secret_vault",
            is_admin=data.get("is_admin", False),  # Vulnerability: mass assignment!
            credit_balance_cents=data.get("credit_balance_cents", 0),
        )
        storage.users[user.id] = user
        storage.next_user_id += 1
        # Leaks internal database columns to client
        return {
            "id": user.id,
            "username": user.username,
            "email": user.email,
            "credential_hash": user.credential_hash,
            "is_admin": user.is_admin,
            "credit_balance_cents": user.credit_balance_cents,
            "is_deleted": user.is_deleted,
            "created_at": user.created_at,
        }

    @router.post("/orders", status_code=status.HTTP_201_CREATED)
    async def create_order(request: Request) -> dict[str, Any]:
        data = await request.json()
        user_id = data.get("user_id")
        if user_id is None:
            raise HTTPException(status_code=400, detail="Missing foreign key: user_id")
        try:
            order = storage.insert_order(
                user_id=int(user_id),
                total_amount_cents=int(data.get("total_amount_cents", 0)),
                status_code=data.get("status", "PENDING"),
            )
        except ValueError as err:
            # Leaking raw database constraint error directly to client
            raise HTTPException(status_code=500, detail=f"Database IntegrityError: {err}") from err

        return {
            "id": order.id,
            "user_id": order.user_id,
            "total_amount_cents": order.total_amount_cents,
            "status": order.status,
            "db_version": order.db_version,
        }

    return router


# -----------------------------------------------------------------------------
# Antipattern 2: Org-Chart / Microservice Fleet Mirrored Endpoints
# -----------------------------------------------------------------------------
class OrgChartMicroservicesFleet:
    """Simulates internal microservice silos created by separate functional teams."""

    def __init__(self) -> None:
        self.billing_invoices: dict[str, dict[str, Any]] = {}
        self.inventory_allocations: dict[str, dict[str, Any]] = {}
        self.warehouse_dispatches: dict[str, dict[str, Any]] = {}
        self.is_reorganized: bool = False

    def reorganize_teams(self) -> None:
        """Simulates an internal reorganization.

        Warehouse and Inventory teams are merged into 'SupplyChain',
        deprecating separate inventory reservation endpoints in favor
        of an integrated fulfillment contract.
        """
        self.is_reorganized = True


def create_org_chart_router(fleet: OrgChartMicroservicesFleet) -> APIRouter:
    """Exposes internal team boundaries as separate external HTTP endpoints.

    Antipattern traits:
    - Consumer must coordinate 3 distinct calls to complete a single business goal.
    - Forces consumer to understand internal team org-charts.
    - Any team reorg breaks client integrations.
    """
    router = APIRouter(prefix="/org")

    @router.post("/billing-team/invoices")
    async def create_invoice(request: Request) -> dict[str, Any]:
        data = await request.json()
        invoice_id = f"inv_{uuid.uuid4().hex[:8]}"
        fleet.billing_invoices[invoice_id] = {
            "invoice_id": invoice_id,
            "customer_id": data.get("customer_id"),
            "amount_cents": data.get("amount_cents"),
            "status": "BILLED",
        }
        return fleet.billing_invoices[invoice_id]

    @router.post("/inventory-team/reservations")
    async def reserve_inventory(request: Request) -> dict[str, Any]:
        if fleet.is_reorganized:
            # The team was dissolved in a corporate reorg!
            raise HTTPException(
                status_code=status.HTTP_410_GONE,
                detail="Team 'inventory-team' was dissolved in 2026 reorg. Endpoint eliminated.",
            )
        data = await request.json()
        res_id = f"res_{uuid.uuid4().hex[:8]}"
        fleet.inventory_allocations[res_id] = {
            "reservation_id": res_id,
            "sku": data.get("sku"),
            "qty": data.get("qty"),
            "status": "RESERVED",
        }
        return fleet.inventory_allocations[res_id]

    @router.post("/warehouse-team/dispatches")
    async def schedule_dispatch(request: Request) -> dict[str, Any]:
        if fleet.is_reorganized:
            raise HTTPException(
                status_code=status.HTTP_410_GONE,
                detail="Team 'warehouse-team' was dissolved in 2026 reorg. Endpoint eliminated.",
            )
        data = await request.json()
        disp_id = f"disp_{uuid.uuid4().hex[:8]}"
        fleet.warehouse_dispatches[disp_id] = {
            "dispatch_id": disp_id,
            "reservation_id": data.get("reservation_id"),
            "destination": data.get("destination"),
            "status": "SCHEDULED",
        }
        return fleet.warehouse_dispatches[disp_id]

    return router


# -----------------------------------------------------------------------------
# Decoupled Architecture: Domain-Driven API Boundaries (Aggregate Root + ACL)
# -----------------------------------------------------------------------------
class OrderItemDTO(BaseModel):
    """Domain representation of an order item in Published Language."""

    model_config = ConfigDict(extra="forbid")

    sku: str = Field(min_length=3, max_length=64)
    quantity: int = Field(gt=0, le=1000)
    unit_price_cents: int = Field(gt=0)


class PlaceOrderCommand(BaseModel):
    """Consumer intent to place an order, decoupled from internal storage schemas."""

    model_config = ConfigDict(extra="forbid")

    customer_reference: str = Field(min_length=3, max_length=128)
    items: list[OrderItemDTO] = Field(min_length=1)
    shipping_address: str = Field(min_length=5, max_length=256)


class OrderResourceResponse(BaseModel):
    """Public domain representation returned to clients."""

    model_config = ConfigDict(extra="forbid")

    order_id: str
    customer_reference: str
    status: str
    total_amount_cents: int
    items_count: int
    placed_at: str


class OrderAntiCorruptionLayer:
    """Anti-Corruption Layer (ACL).

    Isolates external consumers from internal database schema migrations,
    relational table restructuring, and microservice fleet reorganizations.
    Translates stable Domain Commands/Events into internal execution.
    """

    def __init__(
        self,
        storage: TableBackedStorage,
        fleet: OrgChartMicroservicesFleet,
    ) -> None:
        self.storage = storage
        self.fleet = fleet
        # Mapping of public order IDs to internal relational IDs
        self.public_order_map: dict[str, dict[str, Any]] = {}
        # Mapping of public customer references to internal surrogate user keys
        self.customer_key_map: dict[str, int] = {}

    def _resolve_internal_user_id(self, customer_reference: str) -> int:
        """Translates a public customer reference into an internal surrogate key."""
        internal_user_id = self.customer_key_map.get(customer_reference)
        if internal_user_id is None:
            user = self.storage.insert_user(
                username=customer_reference,
                email=f"{customer_reference}@example.com",
                credential_hash="internal_vault_ref",
            )
            internal_user_id = user.id
            self.customer_key_map[customer_reference] = internal_user_id
        return internal_user_id

    def place_order(self, command: PlaceOrderCommand) -> OrderResourceResponse:
        """Executes order placement across internal systems behind domain boundary."""
        total_cents = sum(item.quantity * item.unit_price_cents for item in command.items)
        public_order_id = f"ord_{uuid.uuid4().hex[:12]}"

        # Step 1: Map the public customer reference to an internal key (never exposed)
        internal_user_id = self._resolve_internal_user_id(command.customer_reference)

        # Step 2: Internal relational storage write (internal schema remains hidden)
        internal_order = self.storage.insert_order(
            user_id=internal_user_id,
            total_amount_cents=total_cents,
            status_code="CONFIRMED",
        )

        # Step 3: Coordinate downstream systems (billing & supply chain) internally
        invoice_id = f"inv_{uuid.uuid4().hex[:8]}"
        self.fleet.billing_invoices[invoice_id] = {
            "invoice_id": invoice_id,
            "customer_id": command.customer_reference,
            "amount_cents": total_cents,
            "status": "BILLED",
        }

        # Step 4: Construct stable public domain response (Published Language)
        placed_at = datetime.datetime.now(datetime.UTC).isoformat()
        response = OrderResourceResponse(
            order_id=public_order_id,
            customer_reference=command.customer_reference,
            status="CONFIRMED",
            total_amount_cents=total_cents,
            items_count=len(command.items),
            placed_at=placed_at,
        )

        self.public_order_map[public_order_id] = {
            "response": response,
            "internal_order_id": internal_order.id,
            "invoice_id": invoice_id,
        }
        return response

    def get_order(self, public_order_id: str) -> OrderResourceResponse | None:
        record = self.public_order_map.get(public_order_id)
        if record is None:
            return None
        return record["response"]  # type: ignore[no-any-return]


def create_domain_driven_router(acl: OrderAntiCorruptionLayer) -> APIRouter:
    """Exposes clean, customer-aligned Domain Aggregate endpoints.

    Architectural traits:
    - Pure Domain-Driven Design (DDD) Aggregate Root (/v1/orders).
    - Uses Published Language (OpenAPI schema).
    - Prevents mass assignment via strict schema validation.
    - RFC 9457 compliant problem details for errors.
    - Completely shields client from database restructuring and team reorgs.
    """
    router = APIRouter(prefix="/v1")

    @router.post(
        "/orders",
        response_model=OrderResourceResponse,
        status_code=status.HTTP_201_CREATED,
        responses={
            400: {"model": ProblemDetails},
            422: {"model": ProblemDetails},
        },
    )
    async def create_domain_order(command: PlaceOrderCommand) -> OrderResourceResponse:
        return acl.place_order(command)

    @router.get(
        "/orders/{order_id}",
        response_model=OrderResourceResponse,
        responses={
            404: {"model": ProblemDetails},
        },
    )
    async def get_domain_order(order_id: str) -> Response:
        order = acl.get_order(order_id)
        if order is None:
            problem = ProblemDetails(
                type="https://api.example.com/problems/not-found",
                title="Order Not Found",
                status=status.HTTP_404_NOT_FOUND,
                detail=f"Order with ID '{order_id}' was not found in this domain context.",
                instance=f"/v1/orders/{order_id}",
            )
            return JSONResponse(
                status_code=status.HTTP_404_NOT_FOUND,
                content=problem.model_dump(),
                media_type="application/problem+json",
            )
        return JSONResponse(status_code=status.HTTP_200_OK, content=order.model_dump())

    return router


# -----------------------------------------------------------------------------
# Combined Test Application Builder
# -----------------------------------------------------------------------------
def build_application() -> tuple[
    FastAPI, TableBackedStorage, OrgChartMicroservicesFleet, OrderAntiCorruptionLayer
]:
    """Builds a unified ASGI application hosting both antipatterns and the domain solution."""
    storage = TableBackedStorage()
    fleet = OrgChartMicroservicesFleet()
    acl = OrderAntiCorruptionLayer(storage=storage, fleet=fleet)

    app = FastAPI(title="Socio-Technical API Ownership Gateway", version="1.0.0")

    app.include_router(create_table_backed_router(storage))
    app.include_router(create_org_chart_router(fleet))
    app.include_router(create_domain_driven_router(acl))

    return app, storage, fleet, acl
