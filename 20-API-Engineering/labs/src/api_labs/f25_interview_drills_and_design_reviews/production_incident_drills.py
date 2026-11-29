"""Production incident drill implementations in FastAPI and SQLAlchemy 2.0/2.1.

Covers 10 classic broken production endpoints and their architectural fixes:
1. Threadpool starvation and event loop blocking (sync vs async execution).
2. Shared AsyncSession concurrency collisions (InvalidRequestError).
3. ORM N+1 query cascade and MissingGreenlet in async context.
4. Connection pool leak on client disconnect / ASGI task cancellation.
5. Monotonic memory leak in bulk queries via SQLAlchemy Identity Map.
6. Broken retry loops poisoning transactions with PendingRollbackError.
7. Broken Object-Level Authorization (BOLA / IDOR, OWASP API1:2023).
8. Unbounded pagination and memory exhaustion (OWASP API4:2023).
9. Event loop starvation via blocking calls inside async StreamingResponse generators.
10. Read-modify-write lost update race conditions on financial balances.
"""

from __future__ import annotations

import asyncio
import contextlib
import threading
import time
from collections.abc import AsyncGenerator, Generator  # noqa: TC003 - FastAPI resolves at runtime
from typing import Annotated, Any

from fastapi import Depends, FastAPI, HTTPException, Query, Request, status
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, ConfigDict
from sqlalchemy import (
    ForeignKey,
    Integer,
    String,
    select,
    text,
    update,
)
from sqlalchemy.engine import CursorResult
from sqlalchemy.exc import (
    IntegrityError,
    MissingGreenlet,
    StatementError,
)
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import (
    DeclarativeBase,
    Mapped,
    mapped_column,
    relationship,
    selectinload,
)

# ---------------------------------------------------------------------------
# Database Schema Definitions
# ---------------------------------------------------------------------------


class Base(DeclarativeBase):
    """Declarative base for all drill entities."""


class Department(Base):
    """Department model with relationship to employees (Drill 3)."""

    __tablename__ = "departments"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(100), nullable=False)

    employees: Mapped[list[Employee]] = relationship(
        "Employee", back_populates="department", cascade="all, delete-orphan"
    )


class Employee(Base):
    """Employee model owned by a department (Drill 3)."""

    __tablename__ = "employees"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(100), nullable=False)
    department_id: Mapped[int] = mapped_column(ForeignKey("departments.id"), nullable=False)

    department: Mapped[Department] = relationship("Department", back_populates="employees")


class AuditLog(Base):
    """Audit log entry for large volume export (Drill 5)."""

    __tablename__ = "audit_logs"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    action: Mapped[str] = mapped_column(String(255), nullable=False)


class TenantInvoice(Base):
    """Invoice model belonging to a specific tenant (Drill 7 - BOLA)."""

    __tablename__ = "tenant_invoices"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    tenant_id: Mapped[str] = mapped_column(String(50), nullable=False, index=True)
    amount_cents: Mapped[int] = mapped_column(Integer, nullable=False)
    description: Mapped[str] = mapped_column(String(255), nullable=False)


class EventLog(Base):
    """Event log record for pagination drills (Drill 8)."""

    __tablename__ = "event_logs"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    message: Mapped[str] = mapped_column(String(255), nullable=False)


class Wallet(Base):
    """Financial balance model for race condition drills (Drill 10)."""

    __tablename__ = "wallets"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    balance: Mapped[int] = mapped_column(Integer, nullable=False, default=0)


class UniqueItem(Base):
    """Table with unique constraint for retry drills (Drill 6)."""

    __tablename__ = "unique_items"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    sku: Mapped[str] = mapped_column(String(50), unique=True, nullable=False)


# ---------------------------------------------------------------------------
# Pydantic Schemas
# ---------------------------------------------------------------------------


class EmployeeSchema(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    name: str


class DepartmentSchema(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    name: str
    employees: list[EmployeeSchema]


class InvoiceResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    tenant_id: str
    amount_cents: int
    description: str


class CurrentUser(BaseModel):
    user_id: str
    tenant_id: str


# ---------------------------------------------------------------------------
# Database Harness Setup Helper
# ---------------------------------------------------------------------------


async def init_drill_db(database_url: str = "sqlite+aiosqlite:///:memory:") -> AsyncEngine:
    """Create in-memory SQLite async engine with all tables initialized."""
    engine = create_async_engine(database_url, echo=False)
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    return engine


# ---------------------------------------------------------------------------
# Drill 1: Threadpool Starvation and Event Loop Blocking
# ---------------------------------------------------------------------------


def simulate_cpu_or_blocking_io(duration_seconds: float = 0.05) -> str:
    """Simulate a synchronous library or blocking syscall."""
    time.sleep(duration_seconds)
    return "done"


async def broken_sync_in_async_endpoint() -> dict[str, str]:
    """Anti-pattern: calling blocking sync code inside async def freezes event loop."""
    simulate_cpu_or_blocking_io(0.05)
    return {"status": "ok"}


async def fixed_async_offload_endpoint() -> dict[str, str]:
    """Correct: non-blocking sleep or running sync work in separate thread."""
    await asyncio.sleep(0.001)
    return {"status": "ok"}


# ---------------------------------------------------------------------------
# Drill 2: Concurrent Operations on a Single AsyncSession
# ---------------------------------------------------------------------------


async def broken_concurrent_session_usage(session: AsyncSession) -> None:
    """Anti-pattern: sharing single AsyncSession across concurrent flush operations."""

    async def _task(idx: int) -> None:
        session.add(AuditLog(action=f"task_{idx}"))
        await session.flush()

    # Raises InvalidRequestError: Session is already flushing
    await asyncio.gather(_task(1), _task(2))


async def fixed_concurrent_session_usage(
    session_factory: async_sessionmaker[AsyncSession],
) -> tuple[int, int]:
    """Correct: each concurrent task obtains its own isolated AsyncSession."""

    async def _query_task() -> int:
        async with session_factory() as s:
            result = await s.execute(text("SELECT 1"))
            return int(result.scalar_one())

    r1, r2 = await asyncio.gather(_query_task(), _query_task())
    return (r1, r2)


# ---------------------------------------------------------------------------
# Drill 3: ORM N+1 Query Cascade & MissingGreenlet in Async Context
# ---------------------------------------------------------------------------


async def broken_access_lazy_relationship(session: AsyncSession, dept_id: int) -> None:
    """Anti-pattern: accessing un-loaded relationship without eager load in async."""
    stmt = select(Department).where(Department.id == dept_id)
    dept = (await session.execute(stmt)).scalar_one()
    # In async mode, accessing un-awaited lazy collection raises MissingGreenlet
    _ = dept.employees


async def fixed_eager_load_relationship(
    session: AsyncSession, dept_id: int
) -> list[EmployeeSchema]:
    """Correct: explicit eager loading with selectinload avoids MissingGreenlet and N+1."""
    stmt = (
        select(Department)
        .where(Department.id == dept_id)
        .options(selectinload(Department.employees))
    )
    dept = (await session.execute(stmt)).scalar_one()
    return [EmployeeSchema.model_validate(emp) for emp in dept.employees]


# ---------------------------------------------------------------------------
# Drill 4: Connection Pool Exhaustion on Client Disconnect
# ---------------------------------------------------------------------------


class SessionLeakTracker:
    """Diagnostic tracker for opened vs closed sessions."""

    def __init__(self) -> None:
        self.opened = 0
        self.closed = 0

    @property
    def leaked(self) -> int:
        return self.opened - self.closed


async def broken_dependency_with_leak(
    session_factory: async_sessionmaker[AsyncSession], tracker: SessionLeakTracker
) -> AsyncGenerator[AsyncSession, None]:
    """Anti-pattern: session cleanup not in finally block; disconnect cancels task."""
    session = session_factory()
    tracker.opened += 1
    yield session
    # If client disconnects while endpoint awaits, task is cancelled here:
    await session.commit()
    await session.close()
    tracker.closed += 1


async def fixed_dependency_guaranteed_cleanup(
    session_factory: async_sessionmaker[AsyncSession], tracker: SessionLeakTracker
) -> AsyncGenerator[AsyncSession, None]:
    """Correct: session lifecycle bound in async context manager / try-finally."""
    session = session_factory()
    tracker.opened += 1
    try:
        yield session
        await session.commit()
    except Exception:
        await session.rollback()
        raise
    finally:
        await session.close()
        tracker.closed += 1


# ---------------------------------------------------------------------------
# Drill 5: Monotonic Memory Leak in Bulk Queries via Identity Map
# ---------------------------------------------------------------------------


async def broken_bulk_query_identity_map_leak(session: AsyncSession) -> int:
    """Anti-pattern: materializing every entity keeps all of them alive at once."""
    stmt = select(AuditLog)
    result = await session.execute(stmt)
    records = result.scalars().all()
    # The identity map is weak-referencing; the `records` list is what keeps every
    # instance (and its InstanceState) alive while this count is taken.
    count = len(session.identity_map)
    del records
    return count


async def fixed_bulk_query_core_or_expunge(session: AsyncSession) -> int:
    """Correct: a Core column projection returns Row tuples, not ORM instances."""
    stmt = select(AuditLog.id, AuditLog.action)
    result = await session.execute(stmt)
    _ = result.all()
    # No ORM instances were created, so nothing was registered in the identity map
    return len(session.identity_map)


# ---------------------------------------------------------------------------
# Drill 6: Broken Retries and PendingRollbackError
# ---------------------------------------------------------------------------


async def broken_retry_loop_without_rollback(session: AsyncSession, sku: str) -> None:
    """Anti-pattern: retrying flush after exception without rollback poisons session."""
    # Attempt 1: duplicate SKU
    session.add(UniqueItem(sku=sku))
    # Blindly swallowing the error without session.rollback()
    with contextlib.suppress(IntegrityError):
        await session.flush()

    # Attempt 2: retry with valid query on poisoned session
    # Raises sqlalchemy.exc.PendingRollbackError
    await session.execute(text("SELECT 1"))


async def fixed_retry_loop_with_rollback(
    session: AsyncSession, sku: str, fallback_sku: str
) -> bool:
    """Correct: issuing session.rollback() restores session to valid transaction state."""
    session.add(UniqueItem(sku=sku))
    try:
        await session.flush()
        await session.commit()
        return True
    except IntegrityError:
        await session.rollback()  # Crucial: clears broken transaction state

    # Retry on clean transaction
    session.add(UniqueItem(sku=fallback_sku))
    await session.flush()
    await session.commit()
    return True


# ---------------------------------------------------------------------------
# Drill 7: Broken Object-Level Authorization (BOLA / IDOR, OWASP API1:2023)
# ---------------------------------------------------------------------------


async def broken_get_invoice(session: AsyncSession, invoice_id: int) -> TenantInvoice:
    """Anti-pattern: queries invoice by primary key without scoping to caller's tenant."""
    stmt = select(TenantInvoice).where(TenantInvoice.id == invoice_id)
    result = await session.execute(stmt)
    invoice = result.scalar_one_or_none()
    if invoice is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    return invoice


async def fixed_get_invoice(
    session: AsyncSession, invoice_id: int, caller_tenant_id: str
) -> TenantInvoice:
    """Correct: query strictly scoped to caller's tenant; returns 404 on mismatch."""
    stmt = select(TenantInvoice).where(
        TenantInvoice.id == invoice_id,
        TenantInvoice.tenant_id == caller_tenant_id,
    )
    result = await session.execute(stmt)
    invoice = result.scalar_one_or_none()
    if invoice is None:
        # Return 404 rather than 403 to prevent resource existence enumeration
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invoice not found")
    return invoice


# ---------------------------------------------------------------------------
# Drill 8: Unbounded Pagination and Memory Exhaustion (OWASP API4:2023)
# ---------------------------------------------------------------------------


async def broken_unbounded_pagination(session: AsyncSession, limit: int = 100) -> list[EventLog]:
    """Anti-pattern: caller can pass limit=1000000 and exhaust server memory."""
    stmt = select(EventLog).limit(limit)
    result = await session.execute(stmt)
    return list(result.scalars().all())


async def fixed_bounded_pagination(
    session: AsyncSession,
    limit: Annotated[int, Query(ge=1, le=100)] = 50,
    offset: Annotated[int, Query(ge=0)] = 0,
) -> list[EventLog]:
    """Correct: strict upper bound on limit enforced by validation layer."""
    stmt = select(EventLog).offset(offset).limit(limit)
    result = await session.execute(stmt)
    return list(result.scalars().all())


# ---------------------------------------------------------------------------
# Drill 9: Synchronous Streaming Generator Blocking Event Loop
# ---------------------------------------------------------------------------


async def broken_blocking_async_streaming_generator() -> AsyncGenerator[bytes, None]:
    """Anti-pattern: blocking call inside an async generator freezes the event loop."""
    for i in range(3):
        time.sleep(0.01)  # noqa: ASYNC251 - the deliberate bug: blocks the event loop thread
        yield f"data: chunk {i}\n\n".encode()


def offloaded_sync_streaming_generator(
    thread_ids: list[int] | None = None,
) -> Generator[bytes, None, None]:
    """Sync generator: StreamingResponse runs each next() in the AnyIO threadpool."""
    for i in range(3):
        if thread_ids is not None:
            thread_ids.append(threading.get_ident())
        time.sleep(0.01)  # Blocks a worker thread (one limiter token), not the loop
        yield f"data: chunk {i}\n\n".encode()


async def fixed_async_streaming_generator() -> AsyncGenerator[bytes, None]:
    """Correct: async generator yields control back to event loop on every step."""
    for i in range(3):
        await asyncio.sleep(0.001)  # Non-blocking cooperative yield
        yield f"data: chunk {i}\n\n".encode()


# ---------------------------------------------------------------------------
# Drill 10: Race Condition / Lost Updates on Financial Balances
# ---------------------------------------------------------------------------


async def broken_debit_balance(session: AsyncSession, wallet_id: int, amount: int) -> bool:
    """Anti-pattern: read-modify-write in Python memory causes lost updates."""
    stmt = select(Wallet).where(Wallet.id == wallet_id)
    wallet = (await session.execute(stmt)).scalar_one()

    # Vulnerability: concurrent requests both read balance >= amount
    if wallet.balance >= amount:
        # Simulate slight delay / context switch between read and write
        await asyncio.sleep(0.005)
        wallet.balance -= amount
        await session.commit()
        return True
    return False


async def fixed_atomic_debit_balance(session: AsyncSession, wallet_id: int, amount: int) -> bool:
    """Correct: atomic single-statement SQL update with conditional predicate."""
    stmt = (
        update(Wallet)
        .where(Wallet.id == wallet_id, Wallet.balance >= amount)
        .values(balance=Wallet.balance - amount)
    )
    result = await session.execute(stmt)
    await session.commit()
    # A DML statement returns a CursorResult; rowcount 1 means the debit succeeded
    if not isinstance(result, CursorResult):
        raise TypeError(f"expected CursorResult from UPDATE, got {type(result).__name__}")
    return result.rowcount > 0


# ---------------------------------------------------------------------------
# Composed FastAPI Application Harness for Integration Drills
# ---------------------------------------------------------------------------


async def get_db(request: Request) -> AsyncGenerator[AsyncSession, None]:
    """Request-scoped session; `async with` closes it even when the endpoint raises."""
    session_maker: async_sessionmaker[AsyncSession] = request.app.state.session_maker
    async with session_maker() as session:
        yield session


DbSession = Annotated[AsyncSession, Depends(get_db)]


def create_incident_drills_app(
    engine: AsyncEngine,
) -> FastAPI:
    """Build a FastAPI test application hosting endpoints for all 10 drills."""
    app = FastAPI(title="Production Incident Drills API")
    app.state.session_maker = async_sessionmaker(engine, expire_on_commit=False)

    # Drill 1
    @app.get("/drill1/broken")
    async def d1_broken() -> dict[str, str]:
        return await broken_sync_in_async_endpoint()

    @app.get("/drill1/fixed")
    async def d1_fixed() -> dict[str, str]:
        return await fixed_async_offload_endpoint()

    # Drill 3
    @app.get("/drill3/broken/{dept_id}")
    async def d3_broken(dept_id: int, db: DbSession) -> dict[str, Any]:
        try:
            await broken_access_lazy_relationship(db, dept_id)
            return {"status": "ok"}
        except (MissingGreenlet, StatementError) as exc:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail=f"MissingGreenlet: {exc}",
            ) from exc

    @app.get("/drill3/fixed/{dept_id}", response_model=list[EmployeeSchema])
    async def d3_fixed(dept_id: int, db: DbSession) -> list[EmployeeSchema]:
        return await fixed_eager_load_relationship(db, dept_id)

    # Drill 7 (BOLA)
    @app.get("/drill7/broken/{invoice_id}", response_model=InvoiceResponse)
    async def d7_broken(invoice_id: int, db: DbSession) -> TenantInvoice:
        return await broken_get_invoice(db, invoice_id)

    @app.get("/drill7/fixed/{invoice_id}", response_model=InvoiceResponse)
    async def d7_fixed(
        invoice_id: int,
        caller_tenant: Annotated[str, Query()],
        db: DbSession,
    ) -> TenantInvoice:
        return await fixed_get_invoice(db, invoice_id, caller_tenant)

    # Drill 8 (Unbounded Pagination)
    @app.get("/drill8/broken")
    async def d8_broken(db: DbSession, limit: int = 100) -> list[dict[str, Any]]:
        records = await broken_unbounded_pagination(db, limit)
        return [{"id": r.id, "message": r.message} for r in records]

    @app.get("/drill8/fixed")
    async def d8_fixed(
        db: DbSession,
        limit: Annotated[int, Query(ge=1, le=100)] = 50,
        offset: Annotated[int, Query(ge=0)] = 0,
    ) -> list[dict[str, Any]]:
        records = await fixed_bounded_pagination(db, limit, offset)
        return [{"id": r.id, "message": r.message} for r in records]

    # Drill 9 (Streaming)
    @app.get("/drill9/broken")
    async def d9_broken() -> StreamingResponse:
        return StreamingResponse(
            broken_blocking_async_streaming_generator(), media_type="text/event-stream"
        )

    @app.get("/drill9/offloaded")
    async def d9_offloaded() -> StreamingResponse:
        return StreamingResponse(
            offloaded_sync_streaming_generator(), media_type="text/event-stream"
        )

    @app.get("/drill9/fixed")
    async def d9_fixed() -> StreamingResponse:
        return StreamingResponse(fixed_async_streaming_generator(), media_type="text/event-stream")

    return app
