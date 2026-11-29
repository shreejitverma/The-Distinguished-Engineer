"""FastAPI 0.162.0 and Starlette 1.10.0 trap drills: dependency scopes and middleware."""

from collections.abc import Iterator
from contextvars import ContextVar
from typing import Annotated, Any

from fastapi import (
    BackgroundTasks,
    Depends,
    FastAPI,
    HTTPException,
    Request,
    Response,
    Security,
)
from fastapi.responses import PlainTextResponse
from fastapi.security import SecurityScopes
from pydantic import BaseModel
from starlette.middleware.base import BaseHTTPMiddleware, RequestResponseEndpoint
from starlette.types import ASGIApp, Message, Receive, Scope, Send

# --- Drill 1: Diamond Dependency Caching ---
drill1_log: list[str] = []


def d1_base_dep() -> str:
    drill1_log.append("base")
    return "base_val"


def d1_branch_a(val: Annotated[str, Depends(d1_base_dep, use_cache=True)]) -> str:
    drill1_log.append("a")
    return f"a_{val}"


def d1_branch_b(val: Annotated[str, Depends(d1_base_dep, use_cache=True)]) -> str:
    drill1_log.append("b")
    return f"b_{val}"


def d1_diamond_endpoint(
    a: Annotated[str, Depends(d1_branch_a)],
    b: Annotated[str, Depends(d1_branch_b)],
) -> dict[str, str]:
    drill1_log.append("endpoint")
    return {"a": a, "b": b}


def build_diamond_cache_app() -> tuple[FastAPI, list[str]]:
    drill1_log.clear()
    app = FastAPI()
    app.add_api_route("/diamond", d1_diamond_endpoint, methods=["GET"])
    return app, drill1_log


# --- Drill 2: Asymmetric Cache Pollution with use_cache=False ---
drill2_log_false: list[str] = []
drill2_log_true: list[str] = []


def d2_base_dep_1() -> str:
    drill2_log_false.append("base")
    return "val1"


def d2_branch_a_false(val: Annotated[str, Depends(d2_base_dep_1, use_cache=False)]) -> str:
    drill2_log_false.append("branch_a")
    return f"a_{val}"


def d2_branch_b_true(val: Annotated[str, Depends(d2_base_dep_1, use_cache=True)]) -> str:
    drill2_log_false.append("branch_b")
    return f"b_{val}"


def d2_ep_false_first(
    a: Annotated[str, Depends(d2_branch_a_false)],
    b: Annotated[str, Depends(d2_branch_b_true)],
) -> dict[str, str]:
    drill2_log_false.append("endpoint")
    return {"a": a, "b": b}


def d2_base_dep_2() -> str:
    drill2_log_true.append("base")
    return "val2"


def d2_branch_a_true(val: Annotated[str, Depends(d2_base_dep_2, use_cache=True)]) -> str:
    drill2_log_true.append("branch_a")
    return f"a_{val}"


def d2_branch_b_false(val: Annotated[str, Depends(d2_base_dep_2, use_cache=False)]) -> str:
    drill2_log_true.append("branch_b")
    return f"b_{val}"


def d2_ep_true_first(
    a: Annotated[str, Depends(d2_branch_a_true)],
    b: Annotated[str, Depends(d2_branch_b_false)],
) -> dict[str, str]:
    drill2_log_true.append("endpoint")
    return {"a": a, "b": b}


def build_asymmetric_cache_app() -> tuple[FastAPI, list[str], list[str]]:
    drill2_log_false.clear()
    drill2_log_true.clear()
    app = FastAPI()
    app.add_api_route("/false-then-true", d2_ep_false_first, methods=["GET"])
    app.add_api_route("/true-then-false", d2_ep_true_first, methods=["GET"])
    return app, drill2_log_false, drill2_log_true


# --- Drill 3: Callable Identity & Lambda / Bound Method Caching ---
class CounterService:
    def __init__(self) -> None:
        self.call_count: int = 0

    def next_id(self) -> int:
        self.call_count += 1
        return self.call_count


drill3_singleton = CounterService()
drill3_lambda_counter: list[int] = [0]


def d3_make_counter_id() -> int:
    drill3_lambda_counter[0] += 1
    return drill3_lambda_counter[0]


def d3_lambda_endpoint(
    x: Annotated[int, Depends(lambda: d3_make_counter_id())],
    y: Annotated[int, Depends(lambda: d3_make_counter_id())],
) -> dict[str, int]:
    return {"x": x, "y": y}


def d3_bound_endpoint(
    a: Annotated[int, Depends(drill3_singleton.next_id)],
    b: Annotated[int, Depends(drill3_singleton.next_id)],
) -> dict[str, int]:
    return {"a": a, "b": b}


def build_callable_identity_app() -> tuple[FastAPI, CounterService]:
    drill3_singleton.call_count = 0
    drill3_lambda_counter[0] = 0
    app = FastAPI()
    app.add_api_route("/lambdas", d3_lambda_endpoint, methods=["GET"])
    app.add_api_route("/bound-methods", d3_bound_endpoint, methods=["GET"])
    return app, drill3_singleton


# --- Drill 4: SecurityScopes Partitioning in Dependency Cache ---
drill4_call_log: list[str] = []


def d4_security_dep(scopes: SecurityScopes) -> dict[str, Any]:
    drill4_call_log.append(",".join(sorted(scopes.scopes)))
    return {"scopes": scopes.scopes}


def d4_scoped_endpoint(
    s1: Annotated[dict[str, Any], Security(d4_security_dep, scopes=["read"])],
    s2: Annotated[dict[str, Any], Security(d4_security_dep, scopes=["read"])],
    s3: Annotated[dict[str, Any], Security(d4_security_dep, scopes=["write"])],
) -> dict[str, Any]:
    return {"s1": s1, "s2": s2, "s3": s3}


def build_security_scopes_cache_app() -> tuple[FastAPI, list[str]]:
    drill4_call_log.clear()
    app = FastAPI()
    app.add_api_route("/scoped", d4_scoped_endpoint, methods=["GET"])
    return app, drill4_call_log


# --- Drill 5: Yield Scope Lifecycle Boundary ---
drill5_trace: list[str] = []


class LoggingResponse(Response):
    def __init__(
        self,
        content: str,
        trace_log: list[str],
        status_code: int = 200,
    ) -> None:
        self.trace_log = trace_log
        super().__init__(
            content=content.encode("utf-8"),
            status_code=status_code,
            media_type="text/plain",
        )

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        self.trace_log.append("response_send_start")
        await super().__call__(scope, receive, send)
        self.trace_log.append("response_send_finish")


def d5_function_scoped_dep() -> Iterator[str]:
    drill5_trace.append("func_enter")
    yield "func_val"
    drill5_trace.append("func_exit")


def d5_request_scoped_dep() -> Iterator[str]:
    drill5_trace.append("req_enter")
    yield "req_val"
    drill5_trace.append("req_exit")


def d5_lifecycle_endpoint(
    f: Annotated[str, Depends(d5_function_scoped_dep, scope="function")],
    r: Annotated[str, Depends(d5_request_scoped_dep, scope="request")],
) -> Response:
    drill5_trace.append("endpoint_body")
    return LoggingResponse(content="lifecycle_ok", trace_log=drill5_trace)


def build_yield_scope_lifecycle_app() -> tuple[FastAPI, list[str]]:
    drill5_trace.clear()
    app = FastAPI()
    app.add_api_route("/lifecycle", d5_lifecycle_endpoint, methods=["GET"])
    return app, drill5_trace


# --- Drill 6: Teardown Exception Handlers and Wire State ---
def d6_failing_func_exit() -> Iterator[str]:
    yield "ok"
    raise RuntimeError("function_scope_exit_failure")


def d6_failing_req_exit() -> Iterator[str]:
    yield "ok"
    raise RuntimeError("request_scope_exit_failure")


def d6_func_endpoint(
    x: Annotated[str, Depends(d6_failing_func_exit, scope="function")],
) -> PlainTextResponse:
    return PlainTextResponse("func_body")


def d6_req_endpoint(
    x: Annotated[str, Depends(d6_failing_req_exit, scope="request")],
) -> PlainTextResponse:
    return PlainTextResponse("req_body")


def build_teardown_exception_wire_app() -> tuple[FastAPI, FastAPI]:
    app_func = FastAPI()
    app_req = FastAPI()

    @app_func.exception_handler(RuntimeError)
    async def func_err_handler(request: Request, exc: RuntimeError) -> Response:
        return PlainTextResponse("handled_function_exit_error", status_code=500)

    @app_req.exception_handler(RuntimeError)
    async def req_err_handler(request: Request, exc: RuntimeError) -> Response:
        return PlainTextResponse("handled_request_exit_error", status_code=500)

    app_func.add_api_route("/func-fail", d6_func_endpoint, methods=["GET"])
    app_req.add_api_route("/req-fail", d6_req_endpoint, methods=["GET"])
    return app_func, app_req


# --- Drill 7: Swallowed Yield Exception Trap ---
def d7_swallowing_dep() -> Iterator[str]:
    try:
        yield "swallowed"
    except Exception as exc:
        _ = exc


def d7_endpoint_raising(
    val: Annotated[str, Depends(d7_swallowing_dep)],
) -> dict[str, str]:
    raise ValueError("simulated_endpoint_crash")


def build_swallowed_yield_exception_app() -> FastAPI:
    app = FastAPI()
    app.add_api_route("/swallowed", d7_endpoint_raising, methods=["GET"])
    return app


# --- Drill 8: Naked Yield Resource Leak under Teardown Exception ---
drill8_trace: list[str] = []


def d8_outer_naked_dep() -> Iterator[str]:
    drill8_trace.append("outer_enter")
    yield "outer"
    drill8_trace.append("outer_exit_naked")


def d8_outer_guarded_dep() -> Iterator[str]:
    drill8_trace.append("guarded_enter")
    try:
        yield "guarded"
    finally:
        drill8_trace.append("guarded_exit_finally")


def d8_inner_failing_dep() -> Iterator[str]:
    drill8_trace.append("inner_enter")
    yield "inner"
    drill8_trace.append("inner_exit_raising")
    raise RuntimeError("inner_teardown_detonation")


def d8_leak_endpoint(
    o: Annotated[str, Depends(d8_outer_naked_dep)],
    g: Annotated[str, Depends(d8_outer_guarded_dep)],
    i: Annotated[str, Depends(d8_inner_failing_dep)],
) -> dict[str, str]:
    drill8_trace.append("endpoint")
    return {"status": "ok"}


def build_naked_yield_leak_app() -> tuple[FastAPI, list[str]]:
    drill8_trace.clear()
    app = FastAPI()
    app.add_api_route("/leak-test", d8_leak_endpoint, methods=["GET"])
    return app, drill8_trace


# --- Drill 9: BackgroundTasks vs Yield Scope Lifecycle ---
drill9_trace: list[str] = []


def d9_db_session_req() -> Iterator[str]:
    drill9_trace.append("session_req_open")
    yield "db_connection_req"
    drill9_trace.append("session_req_closed")


def d9_db_session_func() -> Iterator[str]:
    drill9_trace.append("session_func_open")
    yield "db_connection_func"
    drill9_trace.append("session_func_closed")


def d9_bg_worker(token: str) -> None:
    drill9_trace.append(f"bg_task_run:{token}")


def d9_ep_req(
    bg: BackgroundTasks,
    s: Annotated[str, Depends(d9_db_session_req, scope="request")],
) -> PlainTextResponse:
    drill9_trace.append("endpoint_req")
    bg.add_task(d9_bg_worker, s)
    return PlainTextResponse("ok")


def d9_ep_func(
    bg: BackgroundTasks,
    s: Annotated[str, Depends(d9_db_session_func, scope="function")],
) -> PlainTextResponse:
    drill9_trace.append("endpoint_func")
    bg.add_task(d9_bg_worker, s)
    return PlainTextResponse("ok")


def build_background_task_yield_scope_app() -> tuple[FastAPI, list[str]]:
    drill9_trace.clear()
    app = FastAPI()
    app.add_api_route("/bg-req", d9_ep_req, methods=["GET"])
    app.add_api_route("/bg-func", d9_ep_func, methods=["GET"])
    return app, drill9_trace


# --- Drill 10: BaseHTTPMiddleware ContextVars Black Hole ---
global_trace_ctx: ContextVar[str] = ContextVar("global_trace_ctx", default="unset")


class BaseHTTPTraceMiddleware(BaseHTTPMiddleware):
    async def dispatch(self, request: Request, call_next: RequestResponseEndpoint) -> Response:
        global_trace_ctx.set("middleware_init")
        response = await call_next(request)
        val_after = global_trace_ctx.get()
        response.headers["x-ctx-after-call-next"] = val_after
        return response


class PureASGITraceMiddleware:
    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        global_trace_ctx.set("pure_init")

        async def send_wrapper(message: Message) -> None:
            if message["type"] == "http.response.start":
                val = global_trace_ctx.get()
                headers = list(message.get("headers", []))
                headers.append((b"x-ctx-in-pure-send", val.encode("latin-1")))
                message["headers"] = headers
            await send(message)

        await self.app(scope, receive, send_wrapper)


async def d10_ep_base_async() -> dict[str, str]:
    global_trace_ctx.set("mutated_by_async_endpoint")
    return {"ctx": global_trace_ctx.get()}


async def d10_ep_pure_async() -> dict[str, str]:
    global_trace_ctx.set("mutated_by_async_endpoint")
    return {"ctx": global_trace_ctx.get()}


def build_basehttpmiddleware_contextvar_app() -> tuple[FastAPI, FastAPI]:
    app_base = FastAPI()
    app_base.add_middleware(BaseHTTPTraceMiddleware)
    app_base.add_api_route("/mutate-async", d10_ep_base_async, methods=["GET"])

    app_pure = FastAPI()
    app_pure.add_middleware(PureASGITraceMiddleware)
    app_pure.add_api_route("/mutate-async", d10_ep_pure_async, methods=["GET"])

    return app_base, app_pure


# --- Drill 11: Sync def Threadpool Context Isolation ---
def d11_ep_sync() -> dict[str, str]:
    global_trace_ctx.set("mutated_by_sync_endpoint")
    return {"ctx_in_thread": global_trace_ctx.get()}


def build_sync_threadpool_contextvar_app() -> FastAPI:
    app = FastAPI()
    app.add_middleware(PureASGITraceMiddleware)
    app.add_api_route("/mutate-sync", d11_ep_sync, methods=["GET"])
    return app


# --- Drill 12: 204 No Content Body Stripping vs Raw Response Trap ---
def d12_delete_item(item_id: int) -> None:
    # Deliberately returning a dict at runtime to trigger FastAPI body stripping
    return {"deleted": item_id}  # type: ignore[return-value]


def d12_delete_raw_item(item_id: int) -> Response:
    return Response(
        content=b'{"deleted": 99}',
        status_code=204,
        media_type="application/json",
    )


def build_status_204_body_trap_app() -> FastAPI:
    app = FastAPI()
    app.add_api_route("/items/{item_id}", d12_delete_item, methods=["DELETE"], status_code=204)
    app.add_api_route(
        "/raw-items/{item_id}", d12_delete_raw_item, methods=["DELETE"], status_code=204
    )
    return app


# --- Drill 13: Returned HTTPException Status Code Trap ---
def d13_accidental_return(fail: bool = False) -> Any:
    if fail:
        return HTTPException(status_code=403, detail="forbidden_resource")
    return {"status": "authorized"}


def build_returned_http_exception_app() -> FastAPI:
    app = FastAPI()
    app.add_api_route(
        "/accidental-return",
        d13_accidental_return,
        methods=["GET"],
        status_code=200,
        response_model=None,
    )
    return app


# --- Drill 14: Status Code Precedence ---
def d14_mutate_status(response: Response) -> dict[str, str]:
    response.status_code = 202
    return {"result": "mutated"}


def d14_override_status() -> Response:
    return Response(
        content=b'{"result": "explicit_response"}',
        status_code=201,
        media_type="application/json",
    )


def build_status_code_precedence_app() -> FastAPI:
    app = FastAPI()
    app.add_api_route("/mutated-response", d14_mutate_status, methods=["GET"], status_code=200)
    app.add_api_route("/override-response", d14_override_status, methods=["GET"], status_code=200)
    return app


# --- Drill 15: Validation Error Status Codes ---
class StrictUserModel(BaseModel):
    user_id: int
    email: str


def d15_create_user(user: StrictUserModel) -> StrictUserModel:
    return user


def d15_bad_server_contract() -> dict[str, Any]:
    return {"user_id": "not-an-integer", "email": "valid@example.com"}


def build_validation_error_status_app() -> FastAPI:
    app = FastAPI()
    app.add_api_route("/users", d15_create_user, methods=["POST"], status_code=201)
    app.add_api_route(
        "/bad-server-contract",
        d15_bad_server_contract,
        methods=["GET"],
        response_model=StrictUserModel,
    )
    return app
