"""Unit tests for Designing APIs for AI Agents (AXI Principles).

Verifies minimal default schemas, content truncation with escape hatches,
pre-computed aggregates, definitive empty states, actionable RFC 9457 error
remediation, and idempotent mutations.
"""

from __future__ import annotations

import httpx
import pytest

from api_labs.f21_ai_and_llm_api_engineering.agent_api import (
    PROBLEM_JSON,
    STANDARD_TRUNCATION_LIMIT,
    TaskRepository,
    compare_payloads,
    create_axi_app,
    create_verbose_app,
    estimate_tokens,
)


@pytest.fixture
def repo() -> TaskRepository:
    """Provides a freshly seeded task repository."""
    r = TaskRepository()
    r.seed_default()
    return r


@pytest.mark.unit
@pytest.mark.asyncio
async def test_minimal_schema_reduces_token_consumption(repo: TaskRepository) -> None:
    """Minimal default schema strips internal ORM fields, reducing token cost by >70%."""
    verbose_app = create_verbose_app(repo)
    axi_app = create_axi_app(repo)

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=verbose_app), base_url="http://test"
    ) as client:
        res_v = await client.get("/verbose/tasks")
        assert res_v.status_code == 200
        verbose_data = res_v.json()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=axi_app), base_url="http://test"
    ) as client:
        res_a = await client.get("/axi/tasks")
        assert res_a.status_code == 200
        axi_data = res_a.json()

    comparison = compare_payloads(verbose_data, axi_data)

    # Traditional REST endpoint dumps 19+ fields per item including internal execution routing
    assert len(verbose_data[0].keys()) >= 19
    assert "node_affinity" in verbose_data[0]
    assert "execution_cluster_id" in verbose_data[0]

    # AXI endpoint projects to 5 core/summary fields
    axi_item = axi_data["items"][0]
    assert set(axi_item.keys()) == {"id", "title", "state", "assignee", "checks"}

    # Verified token reduction is substantial
    assert comparison.token_reduction_pct >= 70.0
    assert comparison.verbose_estimated_tokens > comparison.axi_estimated_tokens


@pytest.mark.unit
@pytest.mark.asyncio
async def test_explicit_field_projection(repo: TaskRepository) -> None:
    """AXI API allows selective field projection when the agent explicitly requests it."""
    app = create_axi_app(repo)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        res = await client.get("/axi/tasks?fields=id,state")
        assert res.status_code == 200
        body = res.json()
        assert body["returned_count"] == 3
        for item in body["items"]:
            assert set(item.keys()) == {"id", "state"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_limit_is_honored_and_bad_values_fail_loud(repo: TaskRepository) -> None:
    """A declared `limit` caps items but keeps total_count; invalid values get a 422 problem."""
    app = create_axi_app(repo)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        res = await client.get("/axi/tasks?limit=1")
        assert res.status_code == 200
        body = res.json()
        assert len(body["items"]) == 1
        assert body["returned_count"] == 1
        assert body["total_count"] == 3

        for bad in ("0", "-1", "abc", ""):
            res_bad = await client.get(f"/axi/tasks?limit={bad}")
            assert res_bad.status_code == 422, bad
            assert res_bad.headers["content-type"] == PROBLEM_JSON
            problem = res_bad.json()
            assert problem["invalid_params"][0]["name"] == "limit"
            assert problem["suggested_action"]["url"] == "/axi/tasks?limit=10"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unknown_field_names_fail_loud(repo: TaskRepository) -> None:
    """?fields=bogus is a 422 listing the allowed names, never three empty objects."""
    app = create_axi_app(repo)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        res = await client.get("/axi/tasks?fields=id,bogus")
        assert res.status_code == 422
        assert res.headers["content-type"] == PROBLEM_JSON
        problem = res.json()
        assert problem["invalid_params"][0]["name"] == "fields"
        assert "bogus" in problem["detail"]
        assert "checks" in problem["invalid_params"][0]["allowed"]

        res_detail = await client.get("/axi/tasks/1?fields=nope")
        assert res_detail.status_code == 422
        assert "nope" in res_detail.json()["detail"]

        # Detail projection is implemented, not just declared
        res_ok = await client.get("/axi/tasks/1?fields=id,state")
        assert res_ok.status_code == 200
        assert set(res_ok.json().keys()) == {"id", "state"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_content_truncation_and_full_escape_hatch(repo: TaskRepository) -> None:
    """Detail view truncates large text with explicit size hints and ?full=true escape hatch."""
    app = create_axi_app(repo)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Default view: body is truncated to standard limit
        res_default = await client.get("/axi/tasks/1")
        assert res_default.status_code == 200
        data_default = res_default.json()
        body_meta = data_default["body"]

        assert body_meta["truncated"] is True
        assert body_meta["preview_chars"] == STANDARD_TRUNCATION_LIMIT
        assert body_meta["total_chars"] > 1000
        assert body_meta["text"].endswith("... (truncated)")
        assert any("?full=true" in hint for hint in data_default["help"])

        # Escape hatch view: full text is returned without truncation
        res_full = await client.get("/axi/tasks/1?full=true")
        assert res_full.status_code == 200
        data_full = res_full.json()
        body_full = data_full["body"]

        assert body_full["truncated"] is False
        assert body_full["preview_chars"] == body_full["total_chars"]
        assert not body_full["text"].endswith("... (truncated)")
        assert not any("?full=true" in hint for hint in data_full["help"])

        # Short body: not truncated even without ?full=true
        res_short = await client.get("/axi/tasks/2")
        assert res_short.status_code == 200
        assert res_short.json()["body"]["truncated"] is False


@pytest.mark.unit
@pytest.mark.asyncio
async def test_precomputed_aggregates_eliminate_followups(repo: TaskRepository) -> None:
    """List response embeds total counts and derived status summaries."""
    app = create_axi_app(repo)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        res = await client.get("/axi/tasks?state=open")
        assert res.status_code == 200
        body = res.json()

        # Aggregates indicate total scope without paginating
        assert body["total_count"] == 2
        assert body["total_unfiltered"] == 3
        assert body["returned_count"] == 2

        # Derived checks string ("3/3 passed") prevents inspecting individual check records
        assert body["items"][0]["checks"] == "3/3 passed"
        assert body["items"][1]["checks"] == "2/3 passed"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_definitive_empty_state_prevents_agent_confusion(repo: TaskRepository) -> None:
    """Empty query result provides explicit status, count, and contextual remediation."""
    axi_app = create_axi_app(repo)
    verbose_app = create_verbose_app(repo)

    # Traditional API: ambiguous bare []
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=verbose_app), base_url="http://test"
    ) as client:
        res_v = await client.get("/verbose/tasks?state=in_progress")
        assert res_v.status_code == 200
        assert res_v.json() == []

    # AXI API: definitive empty state
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=axi_app), base_url="http://test"
    ) as client:
        res_a = await client.get("/axi/tasks?state=in_progress")
        assert res_a.status_code == 200
        body = res_a.json()

        assert body["status"] == "empty"
        assert body["total_count"] == 0
        assert body["returned_count"] == 0
        assert "0 in_progress tasks found" in body["message"]
        assert len(body["help"]) > 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fail_loud_on_unrecognized_parameter_with_remediation(
    repo: TaskRepository,
) -> None:
    """Unknown query parameter triggers RFC 9457 422 response with exact correction."""
    app = create_axi_app(repo)
    verbose_app = create_verbose_app(repo)

    # Traditional API anti-pattern: silently drops ?stat=closed and returns unfiltered tasks
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=verbose_app), base_url="http://test"
    ) as client:
        res_v = await client.get("/verbose/tasks?stat=closed")
        assert res_v.status_code == 200
        assert len(res_v.json()) == 3  # All tasks returned; agent wrongly believes all are closed

    # AXI API: Fails loud with RFC 9457 Problem Details and self-correcting suggested action
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        res_a = await client.get("/axi/tasks?stat=closed")
        assert res_a.status_code == 422
        assert res_a.headers["content-type"] == PROBLEM_JSON
        problem = res_a.json()

        assert problem["type"] == "https://api.example.com/errors/unrecognized-parameter"
        assert problem["status"] == 422
        assert problem["title"] == "Unrecognized Parameter"
        assert "Unknown query parameter 'stat'" in problem["detail"]
        assert problem["invalid_params"][0]["name"] == "stat"
        assert "state" in problem["invalid_params"][0]["allowed"]

        # Actionable suggestion enables 1-turn self-correction
        assert problem["suggested_action"]["method"] == "GET"
        assert problem["suggested_action"]["url"] == "/axi/tasks?state=closed"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_idempotent_mutation_on_closed_task(repo: TaskRepository) -> None:
    """Closing an already-closed task succeeds with exit 0 / HTTP 200 and no-op indication."""
    app = create_axi_app(repo)
    verbose_app = create_verbose_app(repo)

    # Traditional API: 409 Conflict on closing already-closed task
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=verbose_app), base_url="http://test"
    ) as client:
        res_v = await client.post("/verbose/tasks/3/close")
        assert res_v.status_code == 409
        assert "already in closed state" in res_v.json()["error"]

    # AXI API: HTTP 200 OK with no_op: True
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Task 3 is already closed
        res_noop = await client.post("/axi/tasks/3/close")
        assert res_noop.status_code == 200
        body_noop = res_noop.json()
        assert body_noop["state"] == "closed"
        assert body_noop["no_op"] is True
        assert "already closed (no-op)" in body_noop["message"]

        # Task 1 is open -> closes with no_op: False
        res_close = await client.post("/axi/tasks/1/close")
        assert res_close.status_code == 200
        body_close = res_close.json()
        assert body_close["state"] == "closed"
        assert body_close["no_op"] is False
        assert "successfully closed" in body_close["message"]

        # Re-closing Task 1 now succeeds idempotently
        res_reclose = await client.post("/axi/tasks/1/close")
        assert res_reclose.status_code == 200
        assert res_reclose.json()["no_op"] is True


@pytest.mark.unit
def test_token_estimation_and_payload_comparison() -> None:
    """Token estimation correctly identifies byte and token magnitude differences."""
    small = {"id": "1", "state": "open"}
    large = {
        "id": "1",
        "state": "open",
        "long_text": "x" * 500,
        "metadata": {f"key_{i}": f"value_{i}" for i in range(20)},
    }
    comp = compare_payloads(large, small)
    assert comp.verbose_bytes > comp.axi_bytes
    assert comp.bytes_reduction_pct > 70.0
    assert comp.token_reduction_pct > 70.0
    assert estimate_tokens(small) < estimate_tokens(large)
