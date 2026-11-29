"""Multi-tenant breach lab: BOLA (API1:2023) chained with mass assignment (API3:2023).

One FastAPI service, built twice from the same code with different ``Hardening`` settings:

* ``Hardening.breached()`` reproduces the incident: ``GET /v1/invoices/{id}`` looks the row up by
  primary key only, ``PATCH /v1/users/me`` copies every JSON key onto the ORM row, and the tenant
  of each request is read back from that same row.
* ``Hardening.remediated()`` is the fix: a tenant-scoped query, a closed PATCH schema that
  rejects unknown fields, and a tenant bound to the credential.

Every knob is independent so a test can flip exactly one and show which attack it closes.
Authentication is deliberately trivial (a static token table); see the JWT case study for that
failure class.
Endpoints are ``async def`` and use a synchronous in-memory SQLite session: microseconds of
blocking work, acceptable in a lab and not a production pattern.
"""

from collections.abc import AsyncIterator, Iterable, Mapping, Sequence
from dataclasses import dataclass
from enum import StrEnum
from typing import Annotated, Any, Final, cast

import httpx
from fastapi import Body, Depends, FastAPI, Header, HTTPException, Request
from pydantic import BaseModel, ConfigDict
from sqlalchemy import Engine, String, create_engine, select
from sqlalchemy.orm import DeclarativeBase, Mapped, Session, mapped_column
from sqlalchemy.pool import StaticPool

ACME: Final = "t-acme"
GLOBEX: Final = "t-globex"
MALLORY: Final = "t-mallory"

# Invoice id n belongs to INVOICE_TENANTS[n - 1]: sequential ids interleave all three tenants.
INVOICE_TENANTS: Final = (
    ACME,
    GLOBEX,
    MALLORY,
    ACME,
    GLOBEX,
    ACME,
    MALLORY,
    GLOBEX,
    ACME,
    MALLORY,
    GLOBEX,
    ACME,
)

# (id, name, tenant, role)
SEED_USERS: Final = (
    (1, "alice", ACME, "admin"),
    (2, "bob", ACME, "member"),
    (3, "gina", GLOBEX, "admin"),
    (4, "mallory", MALLORY, "member"),
)


class Base(DeclarativeBase):
    pass


class User(Base):
    __tablename__ = "users"

    id: Mapped[int] = mapped_column(primary_key=True)
    tenant_id: Mapped[str] = mapped_column(String(36))
    email: Mapped[str]
    display_name: Mapped[str]
    role: Mapped[str] = mapped_column(default="member")


class Invoice(Base):
    __tablename__ = "invoices"

    id: Mapped[int] = mapped_column(primary_key=True)
    tenant_id: Mapped[str] = mapped_column(String(36))
    number: Mapped[str]
    customer_email: Mapped[str]
    amount_cents: Mapped[int]


class InvoiceGuard(StrEnum):
    """How ``GET`` and ``DELETE /v1/invoices/{id}`` decide whether the caller may touch a row."""

    NONE = "none"  # session.get(Invoice, id): primary key only (the bug)
    CHECK_AFTER_FETCH = "check_after_fetch"  # fetch, compare tenant, answer 403 on mismatch
    SCOPED_QUERY = "scoped_query"  # WHERE id = :id AND tenant_id = :tenant, mismatch is 404


class PatchMode(StrEnum):
    """How ``PATCH /v1/users/me`` turns a JSON body into column writes."""

    SETATTR_LOOP = "setattr_loop"  # for key, value in body: setattr(user, key, value)
    MIRROR_SCHEMA = "mirror_schema"  # one Pydantic model that mirrors the ORM columns
    ALLOW_LIST_IGNORE = "allow_list_ignore"  # editable fields only, extras silently dropped
    ALLOW_LIST_FORBID = "allow_list_forbid"  # editable fields only, extras answer 422


class TenantSource(StrEnum):
    """Where a request's tenant comes from."""

    USER_ROW = "user_row"  # users.tenant_id, re-read from the database on every request
    CREDENTIAL = "credential"  # the tenant frozen into the token at issuance


@dataclass(frozen=True, slots=True)
class Hardening:
    invoice_guard: InvoiceGuard
    patch_mode: PatchMode
    tenant_source: TenantSource

    @classmethod
    def breached(cls) -> "Hardening":
        return cls(InvoiceGuard.NONE, PatchMode.SETATTR_LOOP, TenantSource.USER_ROW)

    @classmethod
    def remediated(cls) -> "Hardening":
        return cls(InvoiceGuard.SCOPED_QUERY, PatchMode.ALLOW_LIST_FORBID, TenantSource.CREDENTIAL)


@dataclass(frozen=True, slots=True)
class Credential:
    user_id: int
    tenant_id: str


TOKENS: Final = {
    "tok-alice": Credential(1, ACME),
    "tok-bob": Credential(2, ACME),
    "tok-gina": Credential(3, GLOBEX),
    "tok-mallory": Credential(4, MALLORY),
}


@dataclass(frozen=True, slots=True)
class AccessEvent:
    """One by-id invoice access as the server saw it: who, which id, and the status returned."""

    user_id: int
    invoice_id: int
    status: int


@dataclass(frozen=True, slots=True)
class Caller:
    user: User
    tenant_id: str


class InvoiceOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    number: str
    customer_email: str
    amount_cents: int


class UserOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    tenant_id: str
    email: str
    display_name: str
    role: str


class AdminUserOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    email: str
    display_name: str
    role: str


class UserWrite(BaseModel):
    """The trap: a write schema that mirrors the ORM columns, sensitive ones included."""

    display_name: str | None = None
    email: str | None = None
    tenant_id: str | None = None
    role: str | None = None


class ProfilePatch(BaseModel):
    """Editable fields only. Pydantic's default ``extra='ignore'`` drops anything else."""

    display_name: str | None = None


class StrictProfilePatch(ProfilePatch):
    model_config = ConfigDict(extra="forbid")


@dataclass(slots=True)
class Service:
    app: FastAPI
    engine: Engine
    hardening: Hardening
    access_log: list[AccessEvent]


def _changes(body: BaseModel) -> dict[str, Any]:
    """Fields the client sent; JSON ``null`` is dropped (the columns are NOT NULL)."""
    return body.model_dump(exclude_unset=True, exclude_none=True)


def _apply(user: User, changes: Mapping[str, Any]) -> None:
    """The vulnerable sink: any key that names an attribute of the ORM class is written."""
    for key, value in changes.items():
        if hasattr(User, key):
            setattr(user, key, value)


async def session_dep(request: Request) -> AsyncIterator[Session]:
    engine: Engine = request.app.state.engine
    with Session(engine, expire_on_commit=False) as session:
        yield session


SessionDep = Annotated[Session, Depends(session_dep)]


async def caller_dep(
    request: Request, session: SessionDep, authorization: Annotated[str | None, Header()] = None
) -> Caller:
    hardening: Hardening = request.app.state.hardening
    scheme, _, token = (authorization or "").partition(" ")
    credential = TOKENS.get(token) if scheme.lower() == "bearer" else None
    user = session.get(User, credential.user_id) if credential else None
    if credential is None or user is None:
        raise HTTPException(401, "Not authenticated", headers={"WWW-Authenticate": "Bearer"})
    tenant = (
        user.tenant_id if hardening.tenant_source is TenantSource.USER_ROW else credential.tenant_id
    )
    return Caller(user, tenant)


CallerDep = Annotated[Caller, Depends(caller_dep)]


def create_app(engine: Engine, hardening: Hardening, access_log: list[AccessEvent]) -> FastAPI:
    app = FastAPI(title="multi-tenant-breach-lab")
    app.state.engine = engine
    app.state.hardening = hardening

    def load_invoice(session: Session, caller: Caller, invoice_id: int) -> Invoice:
        guard = hardening.invoice_guard
        if guard is InvoiceGuard.SCOPED_QUERY:
            invoice = session.scalars(
                select(Invoice).where(
                    Invoice.id == invoice_id, Invoice.tenant_id == caller.tenant_id
                )
            ).one_or_none()
        else:
            invoice = session.get(Invoice, invoice_id)  # the BOLA line: no tenant in the lookup
        if invoice is None:
            access_log.append(AccessEvent(caller.user.id, invoice_id, 404))
            raise HTTPException(404, "Not Found")
        if guard is InvoiceGuard.CHECK_AFTER_FETCH and invoice.tenant_id != caller.tenant_id:
            access_log.append(AccessEvent(caller.user.id, invoice_id, 403))
            raise HTTPException(403, "Forbidden")
        access_log.append(AccessEvent(caller.user.id, invoice_id, 200))
        return invoice

    @app.get("/v1/invoices/{invoice_id}")
    async def get_invoice(invoice_id: int, caller: CallerDep, session: SessionDep) -> InvoiceOut:
        return InvoiceOut.model_validate(load_invoice(session, caller, invoice_id))

    @app.delete("/v1/invoices/{invoice_id}", status_code=204)
    async def delete_invoice(invoice_id: int, caller: CallerDep, session: SessionDep) -> None:
        session.delete(load_invoice(session, caller, invoice_id))
        session.commit()

    @app.get("/v1/invoices")
    async def list_invoices(caller: CallerDep, session: SessionDep) -> list[InvoiceOut]:
        rows = session.scalars(
            select(Invoice).where(Invoice.tenant_id == caller.tenant_id).order_by(Invoice.id)
        )
        return [InvoiceOut.model_validate(row) for row in rows]

    @app.get("/v1/users/me")
    async def get_me(caller: CallerDep) -> UserOut:
        return UserOut.model_validate(caller.user)

    def save(session: Session, user: User, changes: Mapping[str, Any]) -> UserOut:
        _apply(user, changes)
        session.commit()
        return UserOut.model_validate(user)

    if hardening.patch_mode is PatchMode.SETATTR_LOOP:

        @app.patch("/v1/users/me")
        async def patch_me_dict(
            body: Annotated[dict[str, Any], Body()], caller: CallerDep, session: SessionDep
        ) -> UserOut:
            return save(session, caller.user, body)

    elif hardening.patch_mode is PatchMode.MIRROR_SCHEMA:

        @app.patch("/v1/users/me")
        async def patch_me_mirror(
            body: UserWrite, caller: CallerDep, session: SessionDep
        ) -> UserOut:
            return save(session, caller.user, _changes(body))

    elif hardening.patch_mode is PatchMode.ALLOW_LIST_IGNORE:

        @app.patch("/v1/users/me")
        async def patch_me_ignore(
            body: ProfilePatch, caller: CallerDep, session: SessionDep
        ) -> UserOut:
            return save(session, caller.user, _changes(body))

    else:

        @app.patch("/v1/users/me")
        async def patch_me_forbid(
            body: StrictProfilePatch, caller: CallerDep, session: SessionDep
        ) -> UserOut:
            return save(session, caller.user, _changes(body))

    @app.get("/v1/admin/users")
    async def admin_users(caller: CallerDep, session: SessionDep) -> list[AdminUserOut]:
        if caller.user.role != "admin":
            raise HTTPException(403, "Forbidden")
        rows = session.scalars(
            select(User).where(User.tenant_id == caller.tenant_id).order_by(User.id)
        )
        return [AdminUserOut.model_validate(row) for row in rows]

    return app


def build_service(hardening: Hardening) -> Service:
    """A fresh in-memory database, seeded identically, behind a fresh app."""
    engine = create_engine("sqlite://", poolclass=StaticPool)
    Base.metadata.create_all(engine)
    with Session(engine) as session:
        session.add_all(
            User(
                id=uid,
                tenant_id=tenant,
                email=f"{name}@{tenant.removeprefix('t-')}.example",
                display_name=name.title(),
                role=role,
            )
            for uid, name, tenant, role in SEED_USERS
        )
        session.add_all(
            Invoice(
                id=n,
                tenant_id=tenant,
                number=f"INV-{n:04d}",
                customer_email=f"billing-{n}@{tenant.removeprefix('t-')}.example",
                amount_cents=10_000 * n,
            )
            for n, tenant in enumerate(INVOICE_TENANTS, start=1)
        )
        session.commit()
    log: list[AccessEvent] = []
    return Service(create_app(engine, hardening, log), engine, hardening, log)


def invoice_tenants(engine: Engine) -> dict[int, str]:
    """Ground truth for tests: invoice id -> owning tenant, straight from the table."""
    with Session(engine) as session:
        return {row.id: row.tenant_id for row in session.scalars(select(Invoice))}


def user_row(engine: Engine, user_id: int) -> tuple[str, str, str]:
    """Ground truth for tests: (tenant_id, display_name, role) of one user row."""
    with Session(engine) as session:
        user = session.get_one(User, user_id)
        return user.tenant_id, user.display_name, user.role


def client_for(service: Service) -> httpx.AsyncClient:
    return httpx.AsyncClient(transport=httpx.ASGITransport(app=service.app), base_url="http://test")


def bearer(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


@dataclass(frozen=True, slots=True)
class ScanResult:
    statuses: Mapping[int, int]
    bodies: Mapping[int, dict[str, Any]]

    @property
    def requests(self) -> int:
        return len(self.statuses)


async def scan_invoice_ids(client: httpx.AsyncClient, token: str, ids: Iterable[int]) -> ScanResult:
    """The BOLA exploit: request each id in turn and keep whatever comes back as ``200``."""
    statuses: dict[int, int] = {}
    bodies: dict[int, dict[str, Any]] = {}
    for invoice_id in ids:
        response = await client.get(f"/v1/invoices/{invoice_id}", headers=bearer(token))
        statuses[invoice_id] = response.status_code
        if response.status_code == 200:
            bodies[invoice_id] = response.json()
    return ScanResult(statuses, bodies)


@dataclass(frozen=True, slots=True)
class ChainReport:
    patch_status: int
    admin_status: int
    admin_user_count: int
    listed_invoice_ids: tuple[int, ...]


async def escalate_and_list(
    client: httpx.AsyncClient, token: str, target_tenant: str
) -> ChainReport:
    """The mass-assignment exploit: PATCH yourself into a tenant as admin, then use the API."""
    headers = bearer(token)
    patch = await client.patch(
        "/v1/users/me", headers=headers, json={"tenant_id": target_tenant, "role": "admin"}
    )
    admin = await client.get("/v1/admin/users", headers=headers)
    listing = await client.get("/v1/invoices", headers=headers)
    admin_rows = cast("list[dict[str, Any]]", admin.json()) if admin.status_code == 200 else []
    listed = cast("list[dict[str, Any]]", listing.json()) if listing.status_code == 200 else []
    return ChainReport(
        patch.status_code,
        admin.status_code,
        len(admin_rows),
        tuple(int(row["id"]) for row in listed),
    )


def scanner_user_ids(events: Sequence[AccessEvent], *, min_distinct_ids: int) -> set[int]:
    """Users who requested at least ``min_distinct_ids`` different invoice ids."""
    seen: dict[int, set[int]] = {}
    for event in events:
        seen.setdefault(event.user_id, set()).add(event.invoice_id)
    return {uid for uid, ids in seen.items() if len(ids) >= min_distinct_ids}


def denied_share(events: Sequence[AccessEvent], user_id: int) -> float:
    """Fraction of one user's by-id requests answered ``403`` or ``404``."""
    mine = [event for event in events if event.user_id == user_id]
    return sum(event.status in (403, 404) for event in mine) / len(mine) if mine else 0.0


def merge_patch(target: Any, patch: Any) -> Any:
    """RFC 7396 Section 2 ``MergePatch``: every name in the patch is written to the target."""
    if not isinstance(patch, dict):
        return patch
    result: dict[str, Any] = (
        dict(cast("dict[str, Any]", target)) if isinstance(target, dict) else {}
    )
    for name, value in cast("dict[str, Any]", patch).items():
        if value is None:
            result.pop(name, None)
        else:
            result[name] = merge_patch(result.get(name), value)
    return result
