"""Starlette 1.10.0 apps whose events the lab records."""

import contextlib
from collections.abc import AsyncGenerator, AsyncIterator
from pathlib import Path

from starlette.applications import Starlette
from starlette.exceptions import HTTPException
from starlette.requests import Request
from starlette.responses import FileResponse, JSONResponse, PlainTextResponse, StreamingResponse
from starlette.routing import Route, WebSocketRoute
from starlette.websockets import WebSocket


async def hello(request: Request) -> PlainTextResponse:
    return PlainTextResponse("hi")


async def stream(request: Request) -> StreamingResponse:
    async def chunks() -> AsyncIterator[bytes | str]:
        yield b"a"
        yield "b"

    return StreamingResponse(chunks())


async def endless(request: Request) -> StreamingResponse:
    async def chunks() -> AsyncIterator[bytes]:
        for _ in range(5):
            yield b"x"

    return StreamingResponse(chunks())


async def midstream_error(request: Request) -> StreamingResponse:
    async def chunks() -> AsyncIterator[bytes]:
        yield b"a"
        raise HTTPException(status_code=418, detail="raised after the response started")

    return StreamingResponse(chunks())


async def body_bytes(request: Request) -> JSONResponse:
    body = await request.body()
    return JSONResponse({"length": len(body), "body": body.decode("ascii")})


async def this_file(request: Request) -> FileResponse:
    return FileResponse(Path(__file__))


async def with_hints(request: Request) -> PlainTextResponse:
    await request.send_early_hints("</a.css>; rel=preload")
    return PlainTextResponse("x")


async def read_state(request: Request) -> JSONResponse:
    return JSONResponse({"db": request.state.db})


async def ws_echo(websocket: WebSocket) -> None:
    await websocket.accept(subprotocol="v1")
    text = await websocket.receive_text()
    await websocket.send_text(text.upper())
    await websocket.close(code=1001, reason="bye")


async def ws_send_before_accept(websocket: WebSocket) -> None:
    await websocket.send_text("too early")


async def ws_deny(websocket: WebSocket) -> None:
    await websocket.send_denial_response(PlainTextResponse("no", status_code=403))


def build_app(*, max_body_size: int | None = None) -> Starlette:
    """The routes the event-capture tests drive."""
    return Starlette(
        routes=[
            Route("/", hello),
            Route("/stream", stream),
            Route("/endless", endless),
            Route("/midstream", midstream_error),
            Route("/body", body_bytes, methods=["POST"]),
            Route("/file", this_file),
            Route("/hints", with_hints),
            Route("/state", read_state),
            WebSocketRoute("/ws", ws_echo),
            WebSocketRoute("/ws-early", ws_send_before_accept),
            WebSocketRoute("/ws-deny", ws_deny),
        ],
        max_body_size=max_body_size,
    )


def build_lifespan_app(log: list[str], *, fail_at: str | None = None) -> Starlette:
    """A lifespan that logs startup and shutdown and yields `{"db": ...}` as request state."""

    @contextlib.asynccontextmanager
    async def lifespan(app: Starlette) -> AsyncGenerator[dict[str, str]]:
        log.append("startup")
        if fail_at == "startup":
            raise ValueError("startup exploded")
        yield {"db": "pool-1"}
        log.append("shutdown")
        if fail_at == "shutdown":
            raise ValueError("shutdown exploded")

    return Starlette(routes=[Route("/state", read_state)], lifespan=lifespan)
