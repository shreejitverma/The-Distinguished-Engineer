"""Project 2: a resource-oriented library API with AIP-158 cursors, AIP-160 filters, AIP-154 ETags,
AIP-151 long-running operations, and RFC 9457 errors, on FastAPI and async SQLAlchemy.

The four mechanisms with their own notes are composed from sibling labs rather than copied:
the encrypted cursor codec (`opaque_page_token`), the filter parser and compiler
(`aip160_filter`), the `If-Match` grammar (`if_match_preconditions`), and the problem details
renderer (`problem_details`). This module adds what only a whole API has: the schema, the
repository, optimistic concurrency by the ORM version column, a durable operation queue, and
the wiring that makes every failure path answer `application/problem+json`.

This module deliberately has no `from __future__ import annotations`: FastAPI and Pydantic
resolve annotations at import time on every supported CPython.
"""

import datetime as dt
import hashlib
import logging
import re
import uuid
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from typing import Annotated, Any, Final, Literal

from fastapi import FastAPI, Header, Query, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, model_validator
from sqlalchemy import (
    DateTime,
    ForeignKey,
    Index,
    String,
    UniqueConstraint,
    and_,
    func,
    or_,
    select,
)
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncEngine, async_sessionmaker
from sqlalchemy.orm import DeclarativeBase, Mapped, contains_eager, mapped_column, relationship
from sqlalchemy.orm.exc import StaleDataError
from starlette.exceptions import HTTPException as StarletteHTTPException

from api_labs.f03_http_caching_and_conditional_requests.if_match_preconditions import (
    IfMatch,
    MalformedPreconditionError,
    Wildcard,
    parse_if_match,
)
from api_labs.f05_pagination_filtering_and_query_patterns.aip160_filter import (
    FieldSpec,
    FieldType,
    FilterError,
    canonical,
    compile_filter,
    parse_filter,
)
from api_labs.f05_pagination_filtering_and_query_patterns.opaque_page_token import (
    AeadPageTokens,
    InvalidPageToken,
    Keyring,
    PageTokenCodec,
    Position,
    QueryContext,
)
from api_labs.f06_bulk_long_running_and_error_contracts.problem_details import (
    PROBLEM_JSON,
    JSONValue,
    Problem,
    ProblemError,
    ProblemType,
    about_blank,
    json_pointer_fragment,
    render,
)

log = logging.getLogger(__name__)

DOMAIN: Final = "library.example.com"
PROBLEM_BASE: Final = f"https://{DOMAIN}/problems"
DEFAULT_PAGE_SIZE: Final = 50
MAX_PAGE_SIZE: Final = 100
EPOCH: Final = dt.datetime(1970, 1, 1)  # naive UTC, the storage convention of every column
RPC_INTERNAL: Final = 13  # google.rpc.Code.INTERNAL (googleapis google/rpc/code.proto)
EXPORT_RESPONSE_TYPE: Final = "type.googleapis.com/library.v1.ExportBooksResponse"
EXPORT_METADATA_TYPE: Final = "type.googleapis.com/library.v1.ExportBooksMetadata"
ORDER_BY: Final = {"create_time desc": True, "create_time asc": False}
_BOOK_ID: Final = re.compile(r"[a-z]([a-z0-9-]{0,61}[a-z0-9])?")
_REASON: Final = re.compile(r"[A-Z][A-Z0-9_]+[A-Z0-9]")  # AIP-193 ErrorInfo.reason

# ---------------------------------------------------------------------------------------------
# Problem types: one RFC 9457 type URI per failure a client can act on differently.
# ---------------------------------------------------------------------------------------------

PROBLEM_EXTENSIONS: Final = frozenset({"rpc_code", "reason", "domain", "metadata", "errors"})


def _problem_type(slug: str, title: str, status: int) -> ProblemType:
    return ProblemType(f"{PROBLEM_BASE}/{slug}", title, status, PROBLEM_EXTENSIONS)


INVALID_ARGUMENT: Final = _problem_type("invalid-argument", "The request is invalid.", 400)
INVALID_FILTER: Final = _problem_type("invalid-filter", "The filter is invalid.", 400)
INVALID_PAGE_TOKEN: Final = _problem_type("invalid-page-token", "The page token is invalid.", 400)
NOT_FOUND: Final = _problem_type("not-found", "The resource does not exist.", 404)
ALREADY_EXISTS: Final = _problem_type("already-exists", "The resource already exists.", 409)
ETAG_MISMATCH: Final = _problem_type("etag-mismatch", "The etag does not match.", 409)
OPERATION_IN_PROGRESS: Final = _problem_type(
    "operation-in-progress", "An operation is already running.", 409
)
PRECONDITION_FAILED: Final = _problem_type(
    "precondition-failed", "The resource changed since you read it.", 412
)
PRECONDITION_REQUIRED: Final = _problem_type(
    "precondition-required", "This request must be conditional.", 428
)


def aip_problem(
    problem_type: ProblemType,
    *,
    rpc_code: str,
    reason: str,
    detail: str,
    metadata: dict[str, JSONValue] | None = None,
    errors: list[JSONValue] | None = None,
) -> Problem:
    """A problem that also carries the AIP-193 `ErrorInfo` triple as extension members."""
    if len(reason) > 63 or _REASON.fullmatch(reason) is None:
        raise ValueError(f"AIP-193 reason must match [A-Z][A-Z0-9_]+[A-Z0-9], got {reason!r}")
    extensions: dict[str, JSONValue] = {
        "rpc_code": rpc_code,
        "reason": reason,
        "domain": DOMAIN,
        "metadata": metadata or {},
    }
    if errors is not None:
        extensions["errors"] = errors
    return Problem(problem_type, detail=detail, extensions=extensions)


class ProblemOut(BaseModel):
    """OpenAPI schema of every error response body."""

    type: str
    title: str
    status: int
    detail: str | None = None
    instance: str | None = None
    rpc_code: str | None = None
    reason: str | None = None
    domain: str | None = None
    metadata: dict[str, str] | None = None
    errors: list[dict[str, str]] | None = None


def _problem_responses(*statuses: int) -> dict[int | str, dict[str, Any]]:
    return {
        status: {"model": ProblemOut, "content": {PROBLEM_JSON: {}}, "description": "Problem"}
        for status in statuses
    }


# ---------------------------------------------------------------------------------------------
# Schema: the version column is the optimistic lock; `uid` makes an etag unique over time.
# ---------------------------------------------------------------------------------------------


class Base(DeclarativeBase):
    pass


class Author(Base):
    __tablename__ = "authors"

    id: Mapped[int] = mapped_column(primary_key=True)
    display_name: Mapped[str] = mapped_column(String(100), unique=True)


class Book(Base):
    __tablename__ = "books"
    __table_args__ = (
        UniqueConstraint("publisher", "book_id", name="uq_books_publisher_book_id"),
        Index("ix_books_publisher_create_time_id", "publisher", "create_time", "id"),
    )

    id: Mapped[int] = mapped_column(primary_key=True)  # internal; the keyset tie-breaker
    publisher: Mapped[str] = mapped_column(String(63))
    book_id: Mapped[str] = mapped_column(String(63))
    uid: Mapped[str] = mapped_column(String(32))  # new on every create, so a re-create re-tags
    title: Mapped[str] = mapped_column(String(200))
    page_count: Mapped[int]
    status: Mapped[str] = mapped_column(String(10))
    create_time: Mapped[dt.datetime] = mapped_column(DateTime)
    update_time: Mapped[dt.datetime] = mapped_column(DateTime)
    author_id: Mapped[int] = mapped_column(ForeignKey("authors.id"))
    version: Mapped[int] = mapped_column()
    # lazy="raise": reading an unloaded `author` is an error, never a hidden query (N+1 guard).
    author: Mapped[Author] = relationship(lazy="raise")
    __mapper_args__ = {"version_id_col": version}  # noqa: RUF012 - SQLAlchemy declarative idiom


class OperationRow(Base):
    """A durable AIP-151 operation: a worker in any process can resume it from `last_id`."""

    __tablename__ = "operations"

    id: Mapped[int] = mapped_column(primary_key=True)
    op_id: Mapped[str] = mapped_column(String(32), unique=True)
    parent: Mapped[str] = mapped_column(String(80))
    filter_text: Mapped[str] = mapped_column(String(1100))
    create_time: Mapped[dt.datetime] = mapped_column(DateTime)
    total: Mapped[int]
    processed: Mapped[int] = mapped_column(default=0)
    page_sum: Mapped[int] = mapped_column(default=0)
    last_id: Mapped[int] = mapped_column(default=0)
    done: Mapped[bool] = mapped_column(default=False)
    error_code: Mapped[int | None]
    error_message: Mapped[str | None] = mapped_column(String(200))


FILTER_SCHEMA: Final = {
    "title": FieldSpec(Book.title.expression, FieldType.STRING),
    "status": FieldSpec(Book.status.expression, FieldType.ENUM, frozenset({"draft", "published"})),
    "page_count": FieldSpec(Book.page_count.expression, FieldType.INT),
    "create_time": FieldSpec(Book.create_time.expression, FieldType.TIMESTAMP),
    "author.display_name": FieldSpec(Author.display_name.expression, FieldType.STRING),
}


# ---------------------------------------------------------------------------------------------
# Entity tags: "strong" because any change to the stored representation bumps the version.
# ---------------------------------------------------------------------------------------------


def etag_of(uid: str, version: int) -> str:
    """Quoted strong etag (RFC 9110 Section 8.8.3); a hash, so the version is not guessable."""
    digest = hashlib.sha256(f"{uid}:{version}".encode("ascii")).hexdigest()[:32]
    return f'"{digest}"'


def strong_match(condition: IfMatch, current: str) -> bool:
    """`If-Match` uses the strong comparison function (RFC 9110 Sections 13.1.1 and 8.8.3.2)."""
    if condition is Wildcard.ANY:
        return True
    return any(not tag.weak and f'"{tag.opaque}"' == current for tag in condition)


def weak_match(condition: IfMatch, current: str) -> bool:
    """`If-None-Match` evaluation with the weak comparison function (RFC 9110 Section 13.1.2)."""
    if condition is Wildcard.ANY:
        return True
    return any(f'"{tag.opaque}"' == current for tag in condition)


def to_micros(moment: dt.datetime) -> int:
    return (moment - EPOCH) // dt.timedelta(microseconds=1)


def from_micros(micros: int) -> dt.datetime:
    return EPOCH + dt.timedelta(microseconds=micros)


def rfc3339(moment: dt.datetime) -> str:
    return moment.isoformat(timespec="microseconds") + "Z"


# ---------------------------------------------------------------------------------------------
# Repository: every method owns one transaction and returns plain snapshots, never ORM rows.
# ---------------------------------------------------------------------------------------------


class NotFoundError(Exception):
    pass


class AlreadyExistsError(Exception):
    pass


class PreconditionFailedError(Exception):
    pass


class EtagAbortedError(Exception):
    pass


class OperationInProgressError(Exception):
    def __init__(self, op_id: str) -> None:
        super().__init__(op_id)
        self.op_id = op_id


@dataclass(frozen=True, slots=True)
class BookView:
    row_id: int
    publisher: str
    book_id: str
    title: str
    author: str
    page_count: int
    status: str
    create_time: dt.datetime
    update_time: dt.datetime
    etag: str

    @property
    def name(self) -> str:
        return f"publishers/{self.publisher}/books/{self.book_id}"


def _view(book: Book) -> BookView:
    return BookView(
        row_id=book.id,
        publisher=book.publisher,
        book_id=book.book_id,
        title=book.title,
        author=book.author.display_name,
        page_count=book.page_count,
        status=book.status,
        create_time=book.create_time,
        update_time=book.update_time,
        etag=etag_of(book.uid, book.version),
    )


@dataclass(frozen=True, slots=True)
class OperationView:
    op_id: str
    parent: str
    filter_text: str
    create_time: dt.datetime
    total: int
    processed: int
    page_sum: int
    done: bool
    error_code: int | None
    error_message: str | None

    def to_json(self) -> dict[str, Any]:
        body: dict[str, Any] = {
            "name": f"operations/{self.op_id}",
            "metadata": {
                "@type": EXPORT_METADATA_TYPE,
                "createTime": rfc3339(self.create_time),
                "processedCount": self.processed,
                "totalCount": self.total,
            },
            "done": self.done,
        }
        if self.done and self.error_code is not None:
            body["error"] = {"code": self.error_code, "message": self.error_message}
        elif self.done:
            body["response"] = {
                "@type": EXPORT_RESPONSE_TYPE,
                "exportedCount": self.processed,
                "pageCountSum": self.page_sum,
            }
        return body


def _op_view(row: OperationRow) -> OperationView:
    return OperationView(
        row.op_id,
        row.parent,
        row.filter_text,
        row.create_time,
        row.total,
        row.processed,
        row.page_sum,
        row.done,
        row.error_code,
        row.error_message,
    )


async def _no_pause() -> None:
    return None


@dataclass(frozen=True, slots=True)
class Hooks:
    """Test seams: `after_read` runs between reading a row and writing it."""

    after_read: Callable[[], Awaitable[None]] = _no_pause


def _utc_now() -> dt.datetime:
    return dt.datetime.now(dt.UTC).replace(tzinfo=None)


def _new_uid() -> str:
    return uuid.uuid4().hex


def _book_query(publisher: str) -> Any:
    """Join the author in the same statement, so `author` is loaded and never lazy-loaded."""
    return (
        select(Book)
        .join(Book.author)
        .options(contains_eager(Book.author))
        .where(Book.publisher == publisher)
    )


@dataclass(slots=True)
class Repository:
    engine: AsyncEngine
    clock: Callable[[], dt.datetime] = _utc_now
    new_uid: Callable[[], str] = _new_uid
    hooks: Hooks = field(default_factory=Hooks)
    factory: async_sessionmaker[Any] = field(init=False)

    def __post_init__(self) -> None:
        self.factory = async_sessionmaker(self.engine, expire_on_commit=False)

    async def create_schema(self) -> None:
        async with self.engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)

    async def create(
        self, publisher: str, book_id: str, title: str, author: str, page_count: int
    ) -> BookView:
        async with self.factory() as session, session.begin():
            row = await session.scalar(select(Author).where(Author.display_name == author))
            if row is None:
                row = Author(display_name=author)
                session.add(row)
            now = self.clock()
            book = Book(
                publisher=publisher,
                book_id=book_id,
                uid=self.new_uid(),
                title=title,
                page_count=page_count,
                status="draft",
                create_time=now,
                update_time=now,
                author=row,
            )
            session.add(book)
            try:
                await session.flush()
            except IntegrityError as exc:
                if "books.book_id" in str(exc.orig) or "uq_books_publisher_book_id" in str(
                    exc.orig
                ):
                    raise AlreadyExistsError from exc
                raise
            return _view(book)

    async def get(self, publisher: str, book_id: str) -> BookView:
        async with self.factory() as session:
            stmt = _book_query(publisher).where(Book.book_id == book_id)
            book = (await session.execute(stmt)).scalar_one_or_none()
            if book is None:
                raise NotFoundError
            return _view(book)

    async def update(
        self,
        publisher: str,
        book_id: str,
        changes: dict[str, Any],
        *,
        if_match: IfMatch | None,
        body_etag: str | None,
    ) -> BookView:
        """Compare the tag, then write with `WHERE version = :seen`: the UPDATE is the lock."""
        async with self.factory() as session, session.begin():
            stmt = _book_query(publisher).where(Book.book_id == book_id)
            book = (await session.execute(stmt)).scalar_one_or_none()
            if book is None:
                raise NotFoundError
            current = etag_of(book.uid, book.version)
            if if_match is not None and not strong_match(if_match, current):
                raise PreconditionFailedError
            if body_etag is not None and body_etag != current:
                raise EtagAbortedError
            await self.hooks.after_read()
            for attribute, value in changes.items():
                setattr(book, attribute, value)
            book.update_time = self.clock()
            try:
                await session.flush()
            except StaleDataError:
                # Someone committed between our read and our UPDATE. For a conditional write
                # that is exactly a failed precondition; for an unconditional one, a conflict.
                raise (
                    PreconditionFailedError if if_match is not None else EtagAbortedError
                ) from None
            return _view(book)

    async def delete(self, publisher: str, book_id: str, *, if_match: IfMatch | None) -> None:
        async with self.factory() as session, session.begin():
            stmt = _book_query(publisher).where(Book.book_id == book_id)
            book = (await session.execute(stmt)).scalar_one_or_none()
            if book is None:
                raise NotFoundError
            if if_match is not None and not strong_match(if_match, etag_of(book.uid, book.version)):
                raise PreconditionFailedError
            await self.hooks.after_read()
            await session.delete(book)
            try:
                await session.flush()
            except StaleDataError:
                raise PreconditionFailedError from None

    async def list_page(
        self,
        publisher: str,
        predicate: Any,
        *,
        descending: bool,
        after: Position | None,
        limit: int,
    ) -> tuple[list[BookView], bool]:
        """Keyset page over `(create_time, id)`; fetches `limit + 1` rows instead of counting."""
        stmt = _book_query(publisher)
        if predicate is not None:
            stmt = stmt.where(predicate)
        if after is not None:
            seen = from_micros(after.create_time)
            if descending:
                seek = or_(
                    Book.create_time < seen,
                    and_(Book.create_time == seen, Book.id < after.row_id),
                )
            else:
                seek = or_(
                    Book.create_time > seen,
                    and_(Book.create_time == seen, Book.id > after.row_id),
                )
            stmt = stmt.where(seek)
        order = (
            (Book.create_time.desc(), Book.id.desc())
            if descending
            else (Book.create_time.asc(), Book.id.asc())
        )
        async with self.factory() as session:
            rows = (await session.execute(stmt.order_by(*order).limit(limit + 1))).scalars().all()
            views = [_view(row) for row in rows]
        return views[:limit], len(views) > limit

    async def start_export(self, parent: str, filter_text: str, predicate: Any) -> OperationView:
        """Insert the operation row; refuse a second concurrent export for the same parent."""
        publisher = parent.removeprefix("publishers/")
        async with self.factory() as session, session.begin():
            running = await session.scalar(
                select(OperationRow.op_id).where(
                    OperationRow.parent == parent, OperationRow.done.is_(False)
                )
            )
            if running is not None:
                raise OperationInProgressError(running)
            count_stmt = select(func.count()).select_from(Book).join(Book.author)
            count_stmt = count_stmt.where(Book.publisher == publisher)
            if predicate is not None:
                count_stmt = count_stmt.where(predicate)
            total = int(await session.scalar(count_stmt) or 0)
            row = OperationRow(
                op_id=self.new_uid(),
                parent=parent,
                filter_text=filter_text,
                create_time=self.clock(),
                total=total,
            )
            session.add(row)
            await session.flush()
            return _op_view(row)

    async def get_operation(self, op_id: str) -> OperationView:
        async with self.factory() as session:
            row = await session.scalar(select(OperationRow).where(OperationRow.op_id == op_id))
            if row is None:
                raise NotFoundError
            return _op_view(row)


@dataclass(slots=True)
class ExportWorker:
    """Advances operations one chunk per `step`; run it in a separate process in production.

    State lives in the `operations` row (`last_id`, `processed`), so a crashed worker resumes
    where the last committed chunk ended. `fault` is a test seam that raises inside a chunk.
    """

    repo: Repository
    chunk_size: int = 2
    fault: Callable[[int], None] | None = None

    async def step(self, op_id: str) -> bool:
        try:
            return await self._step(op_id)
        except Exception:
            log.exception("export %s failed", op_id)
            await self._fail(op_id)
            return True

    async def _step(self, op_id: str) -> bool:
        async with self.repo.factory() as session, session.begin():
            op = await session.scalar(select(OperationRow).where(OperationRow.op_id == op_id))
            if op is None:
                raise NotFoundError
            if op.done:
                return True
            node = parse_filter(op.filter_text)
            predicate = compile_filter(node, FILTER_SCHEMA)
            stmt = (
                select(Book.id, Book.page_count)
                .join(Book.author)
                .where(
                    Book.publisher == op.parent.removeprefix("publishers/"),
                    Book.id > op.last_id,
                )
            )
            if predicate is not None:
                stmt = stmt.where(predicate)
            chunk = (await session.execute(stmt.order_by(Book.id).limit(self.chunk_size))).all()
            if self.fault is not None:
                self.fault(op.processed)
            if chunk:
                op.last_id = chunk[-1].id
                op.processed += len(chunk)
                op.page_sum += sum(row.page_count for row in chunk)
            finished = len(chunk) < self.chunk_size
            op.done = finished
            return finished

    async def _fail(self, op_id: str) -> None:
        async with self.repo.factory() as session, session.begin():
            op = await session.scalar(select(OperationRow).where(OperationRow.op_id == op_id))
            if op is not None:
                op.done = True
                op.error_code = RPC_INTERNAL
                # Never copy the exception text: it can carry SQL, paths, or credentials.
                op.error_message = "export failed; retry the request"

    async def drain(self) -> None:
        """Run every unfinished operation to completion, a chunk at a time."""
        async with self.repo.factory() as session:
            pending = (
                await session.scalars(
                    select(OperationRow.op_id).where(OperationRow.done.is_(False))
                )
            ).all()
        for op_id in pending:
            while not await self.step(op_id):
                pass


# ---------------------------------------------------------------------------------------------
# Wire models and the application.
# ---------------------------------------------------------------------------------------------


class BookCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    title: str = Field(min_length=1, max_length=200)
    author: str = Field(min_length=1, max_length=100)
    page_count: int = Field(ge=1, le=100_000)


class BookPatch(BaseModel):
    model_config = ConfigDict(extra="forbid")

    title: str | None = Field(default=None, min_length=1, max_length=200)
    page_count: int | None = Field(default=None, ge=1, le=100_000)
    status: Literal["draft", "published"] | None = None
    etag: str | None = Field(default=None, max_length=80)  # AIP-154: the etag field on the body

    @model_validator(mode="after")
    def _has_a_change(self) -> "BookPatch":
        if self.title is None and self.page_count is None and self.status is None:
            raise ValueError("at least one of title, page_count, or status is required")
        return self

    def changes(self) -> dict[str, Any]:
        return self.model_dump(exclude={"etag"}, exclude_none=True)


class BookOut(BaseModel):
    name: str
    title: str
    author: str
    page_count: int
    status: str
    create_time: str
    update_time: str
    etag: str


class BookListOut(BaseModel):
    books: list[BookOut]
    next_page_token: str


class ExportRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    filter: str = Field(default="", max_length=1024)


def book_out(view: BookView) -> BookOut:
    return BookOut(
        name=view.name,
        title=view.title,
        author=view.author,
        page_count=view.page_count,
        status=view.status,
        create_time=rfc3339(view.create_time),
        update_time=rfc3339(view.update_time),
        etag=view.etag,
    )


@dataclass(slots=True)
class LibraryApi:
    app: FastAPI
    repo: Repository
    worker: ExportWorker


def build_app(
    engine: AsyncEngine,
    keyring: Keyring,
    *,
    require_if_match: bool = True,
    clock: Callable[[], dt.datetime] = _utc_now,
    new_uid: Callable[[], str] = _new_uid,
    hooks: Hooks | None = None,
    export_chunk_size: int = 2,
) -> LibraryApi:
    repo = Repository(engine, clock, new_uid, hooks or Hooks())
    worker = ExportWorker(repo, export_chunk_size)
    codec: PageTokenCodec = AeadPageTokens(keyring, purpose="library.v1.ListBooks")
    app = FastAPI(title="Library", version="1.0.0")

    def occurrence() -> str:
        return f"urn:uuid:{uuid.uuid4()}"

    def fail(problem: Problem, headers: dict[str, str] | None = None) -> ProblemError:
        return ProblemError(
            Problem(problem.type, problem.detail, occurrence(), problem.extensions), headers
        )

    @app.exception_handler(ProblemError)
    async def on_problem(request: Request, exc: ProblemError) -> Response:
        return render(exc.problem, exc.headers)

    @app.exception_handler(RequestValidationError)
    async def on_validation(request: Request, exc: RequestValidationError) -> Response:
        errors: list[JSONValue] = []
        for issue in exc.errors():
            where, *path = issue["loc"]
            if where == "body" and path:
                errors.append({"detail": issue["msg"], "pointer": json_pointer_fragment(path)})
            else:
                errors.append({"detail": issue["msg"], "parameter": ".".join(map(str, path))})
        problem = aip_problem(
            INVALID_ARGUMENT,
            rpc_code="INVALID_ARGUMENT",
            reason="REQUEST_VALIDATION_FAILED",
            detail="The request has invalid fields; see errors.",
            errors=errors,
        )
        return render(Problem(problem.type, problem.detail, occurrence(), problem.extensions))

    @app.exception_handler(StarletteHTTPException)
    async def on_http_exception(request: Request, exc: StarletteHTTPException) -> Response:
        return render(Problem(about_blank(exc.status_code), instance=occurrence()), exc.headers)

    @app.exception_handler(Exception)
    async def on_unhandled(request: Request, exc: Exception) -> Response:
        log.error("unhandled %s on %s", type(exc).__name__, request.url.path)
        return render(Problem(about_blank(500), instance=occurrence()))

    def not_found(name: str) -> ProblemError:
        return fail(
            aip_problem(
                NOT_FOUND,
                rpc_code="NOT_FOUND",
                reason="RESOURCE_NOT_FOUND",
                detail=f"{name} does not exist.",
                metadata={"resource_name": name},
            )
        )

    def parse_conditional(request: Request, header: str) -> IfMatch | None:
        lines = request.headers.getlist(header)
        if not lines:
            return None
        try:
            return parse_if_match(lines)  # `If-None-Match` shares the `"*" / #entity-tag` grammar
        except MalformedPreconditionError as exc:
            raise fail(
                aip_problem(
                    INVALID_ARGUMENT,
                    rpc_code="INVALID_ARGUMENT",
                    reason="MALFORMED_PRECONDITION",
                    detail=f"The {header} header is malformed.",
                    metadata={"header": header},
                )
            ) from exc

    def check_book_id(publisher: str, book_id: str) -> None:
        if _BOOK_ID.fullmatch(book_id) is None or _BOOK_ID.fullmatch(publisher) is None:
            raise fail(
                aip_problem(
                    INVALID_ARGUMENT,
                    rpc_code="INVALID_ARGUMENT",
                    reason="INVALID_RESOURCE_ID",
                    detail="Resource ids are 1-63 characters of [a-z0-9-], starting with a letter.",
                )
            )

    def require_condition(request: Request) -> IfMatch | None:
        condition = parse_conditional(request, "if-match")
        if condition is None and require_if_match:
            raise fail(
                aip_problem(
                    PRECONDITION_REQUIRED,
                    rpc_code="FAILED_PRECONDITION",
                    reason="IF_MATCH_REQUIRED",
                    detail="GET the resource, then resend with If-Match set to its ETag.",
                )
            )
        return condition

    def precondition_failed() -> ProblemError:
        return fail(
            aip_problem(
                PRECONDITION_FAILED,
                rpc_code="FAILED_PRECONDITION",
                reason="ETAG_MISMATCH",
                detail="The resource changed since you read it; GET it again and retry.",
            )
        )

    def aborted_etag() -> ProblemError:
        return fail(
            aip_problem(
                ETAG_MISMATCH,
                rpc_code="ABORTED",
                reason="ETAG_MISMATCH",
                detail="The etag does not match the current resource; GET it again and retry.",
            )
        )

    def validator_headers(view: BookView) -> dict[str, str]:
        return {"ETag": view.etag, "Cache-Control": "private, no-cache"}

    def set_etag(response: Response, view: BookView) -> None:
        response.headers.update(validator_headers(view))

    @app.post(
        "/v1/publishers/{publisher}/books",
        status_code=201,
        responses=_problem_responses(400, 409),
    )
    async def create_book(
        publisher: str,
        body: BookCreate,
        response: Response,
        book_id: Annotated[str, Query()],
    ) -> BookOut:
        check_book_id(publisher, book_id)
        try:
            view = await repo.create(publisher, book_id, body.title, body.author, body.page_count)
        except AlreadyExistsError:
            raise fail(
                aip_problem(
                    ALREADY_EXISTS,
                    rpc_code="ALREADY_EXISTS",
                    reason="RESOURCE_ALREADY_EXISTS",
                    detail=f"{publisher}/{book_id} already exists.",
                    metadata={"resource_name": f"publishers/{publisher}/books/{book_id}"},
                )
            ) from None
        set_etag(response, view)
        response.headers["Location"] = f"/v1/{view.name}"
        return book_out(view)

    @app.get(
        "/v1/publishers/{publisher}/books/{book_id}",
        response_model=BookOut,
        responses=_problem_responses(400, 404),
    )
    async def get_book(
        publisher: str, book_id: str, request: Request, response: Response
    ) -> BookOut | Response:
        try:
            view = await repo.get(publisher, book_id)
        except NotFoundError:
            raise not_found(f"publishers/{publisher}/books/{book_id}") from None
        none_match = parse_conditional(request, "if-none-match")
        if none_match is not None and weak_match(none_match, view.etag):
            # RFC 9110 Section 15.4.5: a 304 repeats the ETag and Cache-Control a 200 would carry.
            return Response(status_code=304, headers=validator_headers(view))
        set_etag(response, view)
        return book_out(view)

    @app.patch(
        "/v1/publishers/{publisher}/books/{book_id}",
        responses=_problem_responses(400, 404, 409, 412, 428),
    )
    async def patch_book(
        publisher: str, book_id: str, body: BookPatch, request: Request, response: Response
    ) -> BookOut:
        try:
            current = await repo.get(publisher, book_id)  # 404 outranks every precondition
        except NotFoundError:
            raise not_found(f"publishers/{publisher}/books/{book_id}") from None
        del current
        condition = require_condition(request)
        try:
            view = await repo.update(
                publisher, book_id, body.changes(), if_match=condition, body_etag=body.etag
            )
        except NotFoundError:
            raise not_found(f"publishers/{publisher}/books/{book_id}") from None
        except PreconditionFailedError:
            raise precondition_failed() from None
        except EtagAbortedError:
            raise aborted_etag() from None
        set_etag(response, view)
        return book_out(view)

    @app.delete(
        "/v1/publishers/{publisher}/books/{book_id}",
        status_code=204,
        responses=_problem_responses(404, 412, 428),
    )
    async def delete_book(publisher: str, book_id: str, request: Request) -> Response:
        try:
            await repo.get(publisher, book_id)
        except NotFoundError:
            raise not_found(f"publishers/{publisher}/books/{book_id}") from None
        condition = require_condition(request)
        try:
            await repo.delete(publisher, book_id, if_match=condition)
        except NotFoundError:
            raise not_found(f"publishers/{publisher}/books/{book_id}") from None
        except PreconditionFailedError:
            raise precondition_failed() from None
        return Response(status_code=204)

    @app.get(
        "/v1/publishers/{publisher}/books",
        responses=_problem_responses(400),
    )
    async def list_books(
        publisher: str,
        page_size: int = 0,
        page_token: str = "",
        order_by: str = "create_time desc",
        filter_: Annotated[str, Query(alias="filter")] = "",
        x_principal: Annotated[str, Header()] = "anonymous",
    ) -> BookListOut:
        if page_size < 0:
            raise fail(
                aip_problem(
                    INVALID_ARGUMENT,
                    rpc_code="INVALID_ARGUMENT",
                    reason="NEGATIVE_PAGE_SIZE",
                    detail="page_size must not be negative.",
                )
            )
        limit = DEFAULT_PAGE_SIZE if page_size == 0 else min(page_size, MAX_PAGE_SIZE)
        if order_by not in ORDER_BY:
            raise fail(
                aip_problem(
                    INVALID_ARGUMENT,
                    rpc_code="INVALID_ARGUMENT",
                    reason="UNSUPPORTED_ORDER_BY",
                    detail="order_by must be 'create_time desc' or 'create_time asc'.",
                    metadata={"allowed": "create_time desc,create_time asc"},
                )
            )
        try:
            node = parse_filter(filter_)
            predicate = compile_filter(node, FILTER_SCHEMA)
        except FilterError as exc:
            raise fail(
                aip_problem(
                    INVALID_FILTER,
                    rpc_code="INVALID_ARGUMENT",
                    reason="INVALID_FILTER",
                    detail=str(exc),
                    metadata={"offset": str(exc.position)},
                )
            ) from None
        context = QueryContext(
            x_principal,
            f"publishers/{publisher}",
            "" if node is None else canonical(node),
            order_by,
        )
        after: Position | None = None
        if page_token:
            try:
                after = codec.open(page_token, context)
            except InvalidPageToken:
                # One answer for forged, expired, malformed, and wrong-query tokens: no oracle.
                raise fail(
                    aip_problem(
                        INVALID_PAGE_TOKEN,
                        rpc_code="INVALID_ARGUMENT",
                        reason="INVALID_PAGE_TOKEN",
                        detail="The page_token is invalid, expired, or from a different query.",
                    )
                ) from None
        views, has_more = await repo.list_page(
            publisher, predicate, descending=ORDER_BY[order_by], after=after, limit=limit
        )
        next_token = ""
        if has_more:
            last = views[-1]
            next_token = codec.mint(Position(to_micros(last.create_time), last.row_id), context)
        return BookListOut(books=[book_out(v) for v in views], next_page_token=next_token)

    def operation_response(view: OperationView, status: int) -> JSONResponse:
        headers = {"Cache-Control": "no-store"}
        if not view.done:
            headers["Retry-After"] = "1"
        return JSONResponse(view.to_json(), status, headers)

    @app.post(
        "/v1/publishers/{publisher}/books:export",
        status_code=202,
        responses=_problem_responses(400, 409),
    )
    async def export_books(publisher: str, body: ExportRequest) -> JSONResponse:
        try:
            node = parse_filter(body.filter)
            predicate = compile_filter(node, FILTER_SCHEMA)
        except FilterError as exc:
            raise fail(
                aip_problem(
                    INVALID_FILTER,
                    rpc_code="INVALID_ARGUMENT",
                    reason="INVALID_FILTER",
                    detail=str(exc),
                    metadata={"offset": str(exc.position)},
                )
            ) from None
        canonical_text = "" if node is None else canonical(node)
        try:
            view = await repo.start_export(f"publishers/{publisher}", canonical_text, predicate)
        except OperationInProgressError as exc:
            raise fail(
                aip_problem(
                    OPERATION_IN_PROGRESS,
                    rpc_code="ABORTED",
                    reason="OPERATION_IN_PROGRESS",
                    detail=f"operations/{exc.op_id} is still exporting this publisher.",
                    metadata={"operation": f"operations/{exc.op_id}"},
                ),
                {"Location": f"/v1/operations/{exc.op_id}"},
            ) from None
        response = operation_response(view, 202)
        response.headers["Location"] = f"/v1/operations/{view.op_id}"
        return response

    @app.get("/v1/operations/{operation_id}", responses=_problem_responses(404))
    async def get_operation(operation_id: str) -> JSONResponse:
        try:
            view = await repo.get_operation(operation_id)
        except NotFoundError:
            raise not_found(f"operations/{operation_id}") from None
        return operation_response(view, 200)

    return LibraryApi(app, repo, worker)
