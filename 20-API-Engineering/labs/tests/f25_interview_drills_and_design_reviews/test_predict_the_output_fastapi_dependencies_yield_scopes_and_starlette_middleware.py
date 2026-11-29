"""Deterministic verification suite for the 15 FastAPI and Starlette trap drills."""

from __future__ import annotations

import httpx
import pytest
from fastapi.exceptions import FastAPIError, ResponseValidationError

from api_labs.f25_interview_drills_and_design_reviews.fastapi_traps import (
    build_asymmetric_cache_app,
    build_background_task_yield_scope_app,
    build_basehttpmiddleware_contextvar_app,
    build_callable_identity_app,
    build_diamond_cache_app,
    build_naked_yield_leak_app,
    build_returned_http_exception_app,
    build_security_scopes_cache_app,
    build_status_204_body_trap_app,
    build_status_code_precedence_app,
    build_swallowed_yield_exception_app,
    build_sync_threadpool_contextvar_app,
    build_teardown_exception_wire_app,
    build_validation_error_status_app,
    build_yield_scope_lifecycle_app,
)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_01_diamond_dependency_coalescing() -> None:
    app, log = build_diamond_cache_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res = await client.get("/diamond")
        assert res.status_code == 200
        assert res.json() == {"a": "a_base_val", "b": "b_base_val"}
        assert log == ["base", "a", "b", "endpoint"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_02_asymmetric_cache_pollution() -> None:
    app, log_false_first, log_true_first = build_asymmetric_cache_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res1 = await client.get("/false-then-true")
        assert res1.status_code == 200
        assert log_false_first == ["base", "branch_a", "branch_b", "endpoint"]

        res2 = await client.get("/true-then-false")
        assert res2.status_code == 200
        assert log_true_first == ["base", "branch_a", "base", "branch_b", "endpoint"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_03_callable_identity_and_lambdas() -> None:
    app, singleton = build_callable_identity_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res_lambda = await client.get("/lambdas")
        assert res_lambda.status_code == 200
        assert res_lambda.json() == {"x": 1, "y": 2}

        res_bound = await client.get("/bound-methods")
        assert res_bound.status_code == 200
        assert res_bound.json() == {"a": 1, "b": 1}
        assert singleton.call_count == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_04_security_scopes_partitioning() -> None:
    app, call_log = build_security_scopes_cache_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res = await client.get("/scoped")
        assert res.status_code == 200
        assert res.json() == {
            "s1": {"scopes": ["read"]},
            "s2": {"scopes": ["read"]},
            "s3": {"scopes": ["write"]},
        }
        assert call_log == ["read", "write"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_05_yield_scope_lifecycle_boundaries() -> None:
    app, trace = build_yield_scope_lifecycle_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res = await client.get("/lifecycle")
        assert res.status_code == 200
        assert res.text == "lifecycle_ok"
        assert trace == [
            "func_enter",
            "req_enter",
            "endpoint_body",
            "func_exit",
            "response_send_start",
            "response_send_finish",
            "req_exit",
        ]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_06_teardown_exception_wire_state() -> None:
    app_func, app_req = build_teardown_exception_wire_app()
    t_func = httpx.ASGITransport(app=app_func)
    t_req = httpx.ASGITransport(app=app_req)

    async with httpx.AsyncClient(transport=t_func, base_url="http://test") as client:
        res_func = await client.get("/func-fail")
        assert res_func.status_code == 500
        assert res_func.text == "handled_function_exit_error"

    async with httpx.AsyncClient(transport=t_req, base_url="http://test") as client:
        with pytest.raises(RuntimeError) as exc_info:
            await client.get("/req-fail")
        assert "Caught handled exception, but response already started." in str(exc_info.value)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_07_swallowed_yield_exception_fastapi_error() -> None:
    app = build_swallowed_yield_exception_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        with pytest.raises(FastAPIError) as exc_info:
            await client.get("/swallowed")
        assert "Response not awaited" in str(exc_info.value)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_08_naked_yield_resource_leak_on_exception() -> None:
    app, trace = build_naked_yield_leak_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        with pytest.raises(RuntimeError) as exc_info:
            await client.get("/leak-test")
        assert "inner_teardown_detonation" in str(exc_info.value)
        assert trace == [
            "outer_enter",
            "guarded_enter",
            "inner_enter",
            "endpoint",
            "inner_exit_raising",
            "guarded_exit_finally",
        ]
        assert "outer_exit_naked" not in trace


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_09_background_tasks_vs_yield_scopes() -> None:
    app, trace = build_background_task_yield_scope_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res_req = await client.get("/bg-req")
        assert res_req.status_code == 200
        assert trace == [
            "session_req_open",
            "endpoint_req",
            "bg_task_run:db_connection_req",
            "session_req_closed",
        ]

        trace.clear()
        res_func = await client.get("/bg-func")
        assert res_func.status_code == 200
        assert trace == [
            "session_func_open",
            "endpoint_func",
            "session_func_closed",
            "bg_task_run:db_connection_func",
        ]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_10_basehttpmiddleware_contextvar_blackhole() -> None:
    app_base, app_pure = build_basehttpmiddleware_contextvar_app()

    t_base = httpx.ASGITransport(app=app_base)
    async with httpx.AsyncClient(transport=t_base, base_url="http://test") as client:
        res_base = await client.get("/mutate-async")
        assert res_base.status_code == 200
        assert res_base.json() == {"ctx": "mutated_by_async_endpoint"}
        assert res_base.headers.get("x-ctx-after-call-next") == "middleware_init"

    t_pure = httpx.ASGITransport(app=app_pure)
    async with httpx.AsyncClient(transport=t_pure, base_url="http://test") as client:
        res_pure = await client.get("/mutate-async")
        assert res_pure.status_code == 200
        assert res_pure.json() == {"ctx": "mutated_by_async_endpoint"}
        assert res_pure.headers.get("x-ctx-in-pure-send") == "mutated_by_async_endpoint"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_11_sync_def_threadpool_context_isolation() -> None:
    app = build_sync_threadpool_contextvar_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res = await client.get("/mutate-sync")
        assert res.status_code == 200
        assert res.json() == {"ctx_in_thread": "mutated_by_sync_endpoint"}
        assert res.headers.get("x-ctx-in-pure-send") == "pure_init"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_12_status_204_body_stripping_vs_raw_response() -> None:
    app = build_status_204_body_trap_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res_stripped = await client.delete("/items/101")
        assert res_stripped.status_code == 204
        assert res_stripped.content == b""
        assert res_stripped.headers.get("content-type") == "application/json"

        res_raw = await client.delete("/raw-items/101")
        assert res_raw.status_code == 204
        assert res_raw.content == b'{"deleted": 99}'


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_13_returned_http_exception_status_200() -> None:
    app = build_returned_http_exception_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res_auth = await client.get("/accidental-return?fail=false")
        assert res_auth.status_code == 200
        assert res_auth.json() == {"status": "authorized"}

        res_trap = await client.get("/accidental-return?fail=true")
        assert res_trap.status_code == 200
        assert res_trap.json() == {
            "status_code": 403,
            "detail": "forbidden_resource",
            "headers": None,
        }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_14_status_code_precedence() -> None:
    app = build_status_code_precedence_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res_mutated = await client.get("/mutated-response")
        assert res_mutated.status_code == 202
        assert res_mutated.json() == {"result": "mutated"}

        res_override = await client.get("/override-response")
        assert res_override.status_code == 201
        assert res_override.json() == {"result": "explicit_response"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_15_validation_error_status_codes() -> None:
    app = build_validation_error_status_app()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        res_client = await client.post("/users", json={"user_id": "not_an_int", "email": "a@b.com"})
        assert res_client.status_code == 422
        body = res_client.json()
        assert "detail" in body
        assert body["detail"][0]["loc"] == ["body", "user_id"]

        with pytest.raises(ResponseValidationError) as exc_info:
            await client.get("/bad-server-contract")
        err = exc_info.value
        assert err.errors()[0]["loc"] == ("response", "user_id")
