"""FastAPI 0.162.0 parameter-annotation and dependency-scope probes.

`param_table` reads the `Dependant` that `fastapi.dependencies.utils.get_dependant` compiled for a
route, so the reference table in the note is the framework's own classification, not a guess.
This module deliberately has no `from __future__ import annotations`: FastAPI evaluates string
annotations with `inspect.signature(call, eval_str=True)` and the function's `__globals__`
(`fastapi/dependencies/utils.py`, `_get_signature` and `get_typed_annotation`), so a dependency
that is a local variable of an enclosing function cannot be resolved from a string annotation
and its parameter degrades into a query parameter (see the pitfall in the note).
`build_scope_app` records the order of dependency enter, dependency exit, endpoint, and the ASGI
events sent, which is the observable contract of `scope="function"` versus `scope="request"`.
"""

from collections.abc import AsyncIterator, Callable
from dataclasses import dataclass
from typing import Annotated

from fastapi import (
    BackgroundTasks,
    Body,
    Cookie,
    Depends,
    FastAPI,
    File,
    Form,
    Header,
    HTTPException,
    Query,
    Request,
    Response,
    UploadFile,
)
from fastapi.routing import APIRoute
from pydantic import BaseModel

from api_labs.f27_reference.asgi_drivers import ASGIApp, Message, Receive, Scope, Send


@dataclass(frozen=True)
class ParamRow:
    """One compiled parameter of a route, as FastAPI classified it."""

    kind: str
    name: str
    alias: str
    marker: str
    required: bool


@dataclass(frozen=True)
class DependencyRow:
    """One direct sub-dependency of a route."""

    param: str
    call: str
    use_cache: bool
    scope: str | None


def _route(app: FastAPI, path: str) -> APIRoute:
    for route in app.routes:
        if isinstance(route, APIRoute) and route.path == path:
            return route
    raise LookupError(path)


def param_table(app: FastAPI, path: str) -> list[ParamRow]:
    """Every path, query, header, cookie, and body parameter of the route at `path`."""
    dependant = _route(app, path).dependant
    groups = (
        ("path", dependant.path_params),
        ("query", dependant.query_params),
        ("header", dependant.header_params),
        ("cookie", dependant.cookie_params),
        ("body", dependant.body_params),
    )
    return [
        ParamRow(kind, f.name, f.alias, type(f.field_info).__name__, f.field_info.is_required())
        for kind, fields in groups
        for f in fields
    ]


def dependency_table(app: FastAPI, path: str) -> list[DependencyRow]:
    """Direct sub-dependencies of the route at `path`, in signature order."""
    dependant = _route(app, path).dependant
    return [
        DependencyRow(str(d.name), getattr(d.call, "__name__", repr(d.call)), d.use_cache, d.scope)
        for d in dependant.dependencies
    ]


def injected_names(app: FastAPI, path: str) -> dict[str, str | None]:
    """Parameter names FastAPI injects by type (`Request`, `Response`, `BackgroundTasks`)."""
    d = _route(app, path).dependant
    return {
        "request": d.request_param_name,
        "response": d.response_param_name,
        "background_tasks": d.background_tasks_param_name,
    }


class Item(BaseModel):
    name: str


class Filters(BaseModel):
    limit: int = 10
    tag: list[str] = []


def _sub_dependency(x: int = 1) -> int:
    return x


def build_param_app() -> FastAPI:
    """One route exercising every annotation marker; `param_table` reads it back."""
    app = FastAPI()

    @app.post("/items/{item_id}")
    async def items(
        item_id: int,
        *,
        q: str,
        flag: bool = False,
        tags: Annotated[list[str] | None, Query()] = None,
        user_agent: Annotated[str | None, Header()] = None,
        x_trace_id: Annotated[str | None, Header(convert_underscores=False)] = None,
        sid: Annotated[str | None, Cookie()] = None,
        item: Item | None = None,
        note: Annotated[str, Body()] = "",
        sub: Annotated[int, Depends(_sub_dependency)],
        request: Request,
        response: Response,
        background: BackgroundTasks,
        filters: Annotated[Filters, Query()],
    ) -> dict[str, str]:
        return {}

    @app.post("/upload")
    async def upload(
        one: UploadFile,
        many: Annotated[list[UploadFile], File()],
        title: Annotated[str, Form()],
    ) -> dict[str, str]:
        return {}

    return app


class Trace:
    """An ordered log shared by dependencies, the endpoint, and the ASGI send wrapper."""

    def __init__(self) -> None:
        self.events: list[str] = []

    def add(self, event: str) -> None:
        self.events.append(event)

    def wrap(self, app: ASGIApp) -> ASGIApp:
        """Return `app` with every sent event name appended to the trace as `send:<name>`."""

        async def traced(scope: Scope, receive: Receive, send: Send) -> None:
            async def send_traced(message: Message) -> None:
                self.add("send:" + str(message["type"]).removeprefix("http.response."))
                await send(message)

            await app(scope, receive, send_traced)

        return traced


def build_scope_app(trace: Trace) -> FastAPI:
    """Routes whose dependencies log enter and exit around the endpoint and the response."""
    app = FastAPI()

    async def function_scoped() -> AsyncIterator[str]:
        trace.add("function:enter")
        try:
            yield "F"
        finally:
            trace.add("function:exit")

    async def request_scoped() -> AsyncIterator[str]:
        trace.add("request:enter")
        try:
            yield "R"
        finally:
            trace.add("request:exit")

    @app.get("/ok")
    async def ok(
        f: Annotated[str, Depends(function_scoped, scope="function")],
        r: Annotated[str, Depends(request_scoped)],
    ) -> dict[str, str]:
        trace.add("endpoint")
        return {"f": f, "r": r}

    @app.get("/boom")
    async def boom(r: Annotated[str, Depends(request_scoped)]) -> dict[str, str]:
        trace.add("endpoint")
        raise HTTPException(status_code=404, detail="gone")

    return app


class CallCounter:
    """Counts dependency calls so cache behavior is observable."""

    def __init__(self) -> None:
        self.calls = 0

    def __call__(self) -> int:
        self.calls += 1
        return self.calls


def build_cache_app(counter: Callable[[], int]) -> FastAPI:
    """`counter` is used twice per route with different `use_cache` settings."""
    app = FastAPI()

    @app.get("/cached")
    async def cached(
        a: Annotated[int, Depends(counter)],
        b: Annotated[int, Depends(counter)],
    ) -> dict[str, int]:
        return {"a": a, "b": b}

    @app.get("/uncached")
    async def uncached(
        a: Annotated[int, Depends(counter, use_cache=False)],
        b: Annotated[int, Depends(counter, use_cache=False)],
    ) -> dict[str, int]:
        return {"a": a, "b": b}

    return app


def build_echo_app() -> FastAPI:
    """Echo every bound parameter so a request shows which source each value came from."""
    app = FastAPI()

    @app.get("/echo/{item_id}")
    async def echo(
        item_id: int,
        q: str,
        tags: Annotated[list[str] | None, Query()] = None,
        user_agent: Annotated[str | None, Header()] = None,
        x_trace_id: Annotated[str | None, Header(convert_underscores=False)] = None,
        sid: Annotated[str | None, Cookie()] = None,
    ) -> dict[str, object]:
        return {
            "item_id": item_id,
            "q": q,
            "tags": tags,
            "user_agent": user_agent,
            "x_trace_id": x_trace_id,
            "sid": sid,
        }

    return app


def build_scope_cache_app(counter: Callable[[], AsyncIterator[int]]) -> FastAPI:
    """One generator dependency used once per scope; the cache key includes the scope."""
    app = FastAPI()

    @app.get("/mixed")
    async def mixed(
        a: Annotated[int, Depends(counter)],
        b: Annotated[int, Depends(counter, scope="function")],
        c: Annotated[int, Depends(counter)],
    ) -> dict[str, int]:
        return {"a": a, "b": b, "c": c}

    return app
