"""Designing APIs for AI Agents (AXI Principles).

Implements minimal default schemas, content truncation with escape hatches,
pre-computed aggregates, definitive empty states, actionable error recovery
(RFC 9457 with agent extensions), and idempotent mutations.
"""

from __future__ import annotations

import json
import math
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any, Final
from urllib.parse import parse_qs, urlsplit

from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

if TYPE_CHECKING:
    from starlette.requests import Request

PROBLEM_JSON: Final[str] = "application/problem+json"
STANDARD_TRUNCATION_LIMIT: Final[int] = 200

# Canonical allowed query parameters for AXI tasks listing
AXI_TASK_LIST_ALLOWED_PARAMS: Final[frozenset[str]] = frozenset({"state", "fields", "limit"})
AXI_TASK_DETAIL_ALLOWED_PARAMS: Final[frozenset[str]] = frozenset({"full", "fields"})

# Names a caller may request through ?fields= (validated, not silently dropped)
AXI_TASK_LIST_FIELDS: Final[frozenset[str]] = frozenset(
    {"id", "title", "state", "assignee", "checks"}
)
AXI_TASK_DETAIL_FIELDS: Final[frozenset[str]] = frozenset(
    {"id", "title", "state", "assignee", "body", "checks", "comments_count", "help"}
)


@dataclass(frozen=True, slots=True)
class TaskRecord:
    """Internal database record containing both core and verbose metadata."""

    id: str
    title: str
    state: str  # "open", "in_progress", "closed"
    assignee: str
    body: str
    checks_passed: int
    checks_total: int
    comments_count: int
    # Verbose/internal ORM fields commonly leaked by traditional REST APIs
    created_at: str = "2026-11-26T10:00:00Z"
    updated_at: str = "2026-11-26T10:15:00Z"
    closed_at: str | None = None
    internal_routing_key: str = "queue-worker-east-4"
    node_affinity: str = "gpu-pool-v100-32gb"
    execution_cluster_id: str = "k8s-prod-us-east-1a-0994"
    schema_version: int = 4
    retry_count: int = 0
    concurrency_lock_id: str = "lock-uuid-001122334455"
    tags: tuple[str, ...] = ("engineering", "api", "ai-gateway")
    etag: str = '"33a64df551425fcc3e3978943"'
    audit_trail: tuple[str, ...] = (
        "created:user_42",
        "assigned:worker_9",
        "state_update:in_progress",
    )


def _create_task_dict() -> dict[str, TaskRecord]:
    return {}


@dataclass(slots=True)
class TaskRepository:
    """In-memory task repository for deterministic API execution."""

    _tasks: dict[str, TaskRecord] = field(default_factory=_create_task_dict)

    def seed_default(self) -> None:
        """Seed fixture tasks for testing and benchmarks."""
        long_body = (
            "Detailed trace of autonomous agent execution loop across multi-tier orchestration. "
            "Step 1: Analyzed prompt dependencies and fetched OpenAPI v3.1 schema. "
            "Step 2: Synthesized tool invocation parameters using constrained decoding. "
            "Step 3: Dispatched sub-queries to internal vector index and aggregated citations. "
            "Step 4: Executed database schema migration and verified column nullability. "
            "Step 5: Emitted telemetry span to OpenTelemetry collector with traceparent header. "
            * 15
        )
        self._tasks = {
            "1": TaskRecord(
                id="1",
                title="Implement AXI minimal schema projection",
                state="open",
                assignee="agent-alpha",
                body=long_body,
                checks_passed=3,
                checks_total=3,
                comments_count=4,
            ),
            "2": TaskRecord(
                id="2",
                title="Add content truncation with full escape hatch",
                state="open",
                assignee="agent-beta",
                body="Short task description without truncation requirement.",
                checks_passed=2,
                checks_total=3,
                comments_count=1,
            ),
            "3": TaskRecord(
                id="3",
                title="Verify idempotent task termination",
                state="closed",
                assignee="agent-gamma",
                body="Task was closed in prior turn. Re-closing should be a safe no-op.",
                checks_passed=5,
                checks_total=5,
                comments_count=8,
                closed_at="2026-11-26T10:30:00Z",
            ),
        }

    def list_all(self, state: str | None = None) -> list[TaskRecord]:
        """List tasks with optional state filter."""
        tasks = list(self._tasks.values())
        if state is not None:
            tasks = [t for t in tasks if t.state == state]
        return tasks

    def get(self, task_id: str) -> TaskRecord | None:
        """Retrieve task by identifier."""
        return self._tasks.get(task_id)

    def close(self, task_id: str) -> tuple[TaskRecord, bool]:
        """Close task idempotently. Returns (record, was_already_closed)."""
        task = self._tasks.get(task_id)
        if task is None:
            raise KeyError(f"Task {task_id} not found")
        if task.state == "closed":
            return task, True
        updated = TaskRecord(
            id=task.id,
            title=task.title,
            state="closed",
            assignee=task.assignee,
            body=task.body,
            checks_passed=task.checks_passed,
            checks_total=task.checks_total,
            comments_count=task.comments_count,
            created_at=task.created_at,
            updated_at="2026-11-26T11:00:00Z",
            closed_at="2026-11-26T11:00:00Z",
        )
        self._tasks[task_id] = updated
        return updated, False


@dataclass(frozen=True, slots=True)
class PayloadComparison:
    """Token and byte consumption metrics comparing traditional REST vs AXI."""

    verbose_bytes: int
    verbose_estimated_tokens: int
    axi_bytes: int
    axi_estimated_tokens: int
    bytes_reduction_pct: float
    token_reduction_pct: float


def estimate_tokens(payload: str | bytes | dict[str, Any] | list[Any]) -> int:
    """Estimate LLM token consumption with a fixed 3.8 characters-per-token heuristic.

    This is a rule of thumb, not a tokenizer count: real BPE counts depend on the model.
    """
    if isinstance(payload, (dict, list)):
        serialized = json.dumps(payload, separators=(",", ":"))
    elif isinstance(payload, bytes):
        serialized = payload.decode("utf-8", errors="replace")
    else:
        serialized = str(payload)

    # JSON punctuation and whitespace density yields ~3.8 characters per BPE token
    return max(1, math.ceil(len(serialized) / 3.8))


def compare_payloads(
    verbose_payload: dict[str, Any] | list[Any],
    axi_payload: dict[str, Any] | list[Any],
) -> PayloadComparison:
    """Compute concrete token and byte savings between verbose and AXI payloads."""
    v_str = json.dumps(verbose_payload, separators=(",", ":"))
    a_str = json.dumps(axi_payload, separators=(",", ":"))
    v_bytes = len(v_str.encode("utf-8"))
    a_bytes = len(a_str.encode("utf-8"))
    v_tokens = estimate_tokens(v_str)
    a_tokens = estimate_tokens(a_str)

    b_pct = round(((v_bytes - a_bytes) / v_bytes) * 100.0, 2) if v_bytes else 0.0
    t_pct = round(((v_tokens - a_tokens) / v_tokens) * 100.0, 2) if v_tokens else 0.0

    return PayloadComparison(
        verbose_bytes=v_bytes,
        verbose_estimated_tokens=v_tokens,
        axi_bytes=a_bytes,
        axi_estimated_tokens=a_tokens,
        bytes_reduction_pct=b_pct,
        token_reduction_pct=t_pct,
    )


# ---------------------------------------------------------------------------
# Traditional Verbose REST API (Anti-Pattern)
# ---------------------------------------------------------------------------


def create_verbose_app(repo: TaskRepository) -> Starlette:
    """Builds traditional REST app that leaks schema, drops params, and returns opaque errors."""

    async def list_tasks(request: Request) -> Response:
        # Anti-pattern 1: Silently ignores unknown query parameters
        state = request.query_params.get("state")
        tasks = repo.list_all(state)
        # Anti-pattern 2: Ambiguous empty state (bare [] with no metadata)
        # Anti-pattern 3: Leaks 20+ internal ORM fields per item
        raw_items: list[dict[str, Any]] = []
        for t in tasks:
            raw_items.append(
                {
                    "id": t.id,
                    "title": t.title,
                    "state": t.state,
                    "assignee": t.assignee,
                    "body": t.body,
                    "checks_passed": t.checks_passed,
                    "checks_total": t.checks_total,
                    "comments_count": t.comments_count,
                    "created_at": t.created_at,
                    "updated_at": t.updated_at,
                    "closed_at": t.closed_at,
                    "internal_routing_key": t.internal_routing_key,
                    "node_affinity": t.node_affinity,
                    "execution_cluster_id": t.execution_cluster_id,
                    "schema_version": t.schema_version,
                    "retry_count": t.retry_count,
                    "concurrency_lock_id": t.concurrency_lock_id,
                    "tags": list(t.tags),
                    "etag": t.etag,
                    "audit_trail": list(t.audit_trail),
                }
            )
        return JSONResponse(raw_items)

    async def get_task(request: Request) -> Response:
        task_id = request.path_params["task_id"]
        task = repo.get(task_id)
        if task is None:
            return JSONResponse({"error": "Resource not found"}, status_code=404)
        # Anti-pattern: Always dumps massive body in full, no truncation preview
        return JSONResponse(
            {
                "id": task.id,
                "title": task.title,
                "state": task.state,
                "assignee": task.assignee,
                "body": task.body,
                "created_at": task.created_at,
                "updated_at": task.updated_at,
                "closed_at": task.closed_at,
                "node_affinity": task.node_affinity,
                "audit_trail": list(task.audit_trail),
            }
        )

    async def close_task(request: Request) -> Response:
        task_id = request.path_params["task_id"]
        task = repo.get(task_id)
        if task is None:
            return JSONResponse({"error": "Resource not found"}, status_code=404)
        # Anti-pattern: Throws 409 Conflict if already closed instead of idempotent no-op
        if task.state == "closed":
            return JSONResponse(
                {"error": f"Conflict: task {task_id} is already in closed state"},
                status_code=409,
            )
        updated, _ = repo.close(task_id)
        return JSONResponse({"id": updated.id, "state": updated.state, "closed": True})

    routes = [
        Route("/verbose/tasks", list_tasks, methods=["GET"]),
        Route("/verbose/tasks/{task_id}", get_task, methods=["GET"]),
        Route("/verbose/tasks/{task_id}/close", close_task, methods=["POST"]),
    ]
    return Starlette(routes=routes)


# ---------------------------------------------------------------------------
# AXI Agent-Friendly API
# ---------------------------------------------------------------------------


def _invalid_value_problem(
    request: Request,
    name: str,
    reason: str,
    allowed: list[str],
    retry_url: str,
) -> Response:
    """RFC 9457 422 body for a declared parameter whose value is not acceptable."""
    raw_query = urlsplit(str(request.url)).query
    return JSONResponse(
        {
            "type": "https://api.example.com/errors/invalid-parameter-value",
            "status": 422,
            "title": "Invalid Parameter Value",
            "detail": f"Parameter '{name}' is invalid: {reason}.",
            "instance": request.url.path + (f"?{raw_query}" if raw_query else ""),
            "invalid_params": [{"name": name, "reason": reason, "allowed": allowed}],
            "suggested_action": {
                "method": "GET",
                "url": retry_url,
                "description": f"Retry with a valid '{name}' or without it",
            },
            "help": [f"Run GET {retry_url} to execute valid request"],
        },
        status_code=422,
        media_type=PROBLEM_JSON,
    )


def _parse_fields(raw: str | None, allowed: frozenset[str]) -> tuple[set[str] | None, list[str]]:
    """Split ?fields= into a selection and the sorted list of names that are not allowed."""
    if not raw:
        return None, []
    selected = {f.strip() for f in raw.split(",") if f.strip()}
    return selected, sorted(selected - allowed)


def create_axi_app(repo: TaskRepository) -> Starlette:
    """Builds AXI-compliant API with minimal schemas, truncation, aggregates, and remediation."""

    async def list_tasks(request: Request) -> Response:
        raw_query = urlsplit(str(request.url)).query
        parsed_params = parse_qs(raw_query, keep_blank_values=True)

        # Principle 6: Fail loud on unrecognized input with actionable remediation
        unknown_params = sorted(set(parsed_params.keys()) - AXI_TASK_LIST_ALLOWED_PARAMS)
        if unknown_params:
            first_unknown = unknown_params[0]
            # Detect common typos for targeted self-correction
            suggested_replacement = "state" if first_unknown in {"stat", "status"} else None
            allowed_list = ", ".join(sorted(AXI_TASK_LIST_ALLOWED_PARAMS))
            detail_msg = (
                f"Unknown query parameter '{first_unknown}'. "
                f"Valid parameters for GET /axi/tasks are: {allowed_list}."
            )
            suggested_action: dict[str, str] = {
                "method": "GET",
                "url": (
                    f"/axi/tasks?state={parsed_params[first_unknown][0]}"
                    if suggested_replacement
                    else "/axi/tasks"
                ),
                "description": (
                    f"Retry query using '{suggested_replacement}' instead of '{first_unknown}'"
                    if suggested_replacement
                    else "Retry query using only declared parameters"
                ),
            }

            problem_body = {
                "type": "https://api.example.com/errors/unrecognized-parameter",
                "status": 422,
                "title": "Unrecognized Parameter",
                "detail": detail_msg,
                "instance": request.url.path + (f"?{raw_query}" if raw_query else ""),
                "invalid_params": [
                    {
                        "name": first_unknown,
                        "reason": "unrecognized",
                        "allowed": sorted(AXI_TASK_LIST_ALLOWED_PARAMS),
                    }
                ],
                "suggested_action": suggested_action,
                "help": [f"Run GET {suggested_action['url']} to execute valid request"],
            }
            return JSONResponse(
                problem_body,
                status_code=422,
                media_type=PROBLEM_JSON,
            )

        state = request.query_params.get("state")
        selected_fields, bad_fields = _parse_fields(
            request.query_params.get("fields"), AXI_TASK_LIST_FIELDS
        )
        if bad_fields:
            return _invalid_value_problem(
                request,
                "fields",
                f"unknown field '{bad_fields[0]}'",
                sorted(AXI_TASK_LIST_FIELDS),
                "/axi/tasks",
            )
        limit: int | None = None
        raw_limit = request.query_params.get("limit")
        if raw_limit is not None:
            if not raw_limit.isascii() or not raw_limit.isdigit() or int(raw_limit) < 1:
                return _invalid_value_problem(
                    request,
                    "limit",
                    "must be a positive integer",
                    [],
                    "/axi/tasks?limit=10",
                )
            limit = int(raw_limit)

        all_tasks = repo.list_all(None)
        filtered_tasks = repo.list_all(state)
        total_matching = len(filtered_tasks)

        # Principle 5: Definitive empty states (explicit 0 count + contextual explanation)
        if total_matching == 0:
            filter_desc = f"{state} " if state else ""
            return JSONResponse(
                {
                    "items": [],
                    "total_count": 0,
                    "returned_count": 0,
                    "status": "empty",
                    "message": f"0 {filter_desc}tasks found matching query",
                    "help": [
                        "Run GET /axi/tasks to list all tasks regardless of state",
                        "Run POST /axi/tasks to create a new task",
                    ],
                }
            )

        # Principle 2 & 4: Minimal default schema (3-4 fields) + Pre-computed aggregates
        projected_items: list[dict[str, Any]] = []
        for t in filtered_tasks[:limit]:
            # Default schema: id, title, state, assignee
            item: dict[str, Any] = {
                "id": t.id,
                "title": t.title,
                "state": t.state,
                "assignee": t.assignee,
            }
            # Pre-computed aggregate: summary string avoids round-trip check
            item["checks"] = f"{t.checks_passed}/{t.checks_total} passed"

            if selected_fields:
                item = {k: v for k, v in item.items() if k in selected_fields}
            projected_items.append(item)

        response_body = {
            "total_count": total_matching,
            "total_unfiltered": len(all_tasks),
            "returned_count": len(projected_items),
            "items": projected_items,
            "help": [
                "Run GET /axi/tasks/{id} to view task details with body preview",
                "Run POST /axi/tasks/{id}/close to idempotently close a task",
            ],
        }
        return JSONResponse(response_body)

    async def get_task(request: Request) -> Response:
        task_id = request.path_params["task_id"]
        raw_query = urlsplit(str(request.url)).query
        parsed_params = parse_qs(raw_query, keep_blank_values=True)

        unknown_params = sorted(set(parsed_params.keys()) - AXI_TASK_DETAIL_ALLOWED_PARAMS)
        if unknown_params:
            first_unknown = unknown_params[0]
            allowed_detail_list = ", ".join(sorted(AXI_TASK_DETAIL_ALLOWED_PARAMS))
            problem_body = {
                "type": "https://api.example.com/errors/unrecognized-parameter",
                "status": 422,
                "title": "Unrecognized Parameter",
                "detail": (
                    f"Unknown query parameter '{first_unknown}'. "
                    f"Valid parameters for GET /axi/tasks/{task_id} are: {allowed_detail_list}."
                ),
                "instance": request.url.path + (f"?{raw_query}" if raw_query else ""),
                "invalid_params": [
                    {
                        "name": first_unknown,
                        "reason": "unrecognized",
                        "allowed": sorted(AXI_TASK_DETAIL_ALLOWED_PARAMS),
                    }
                ],
                "suggested_action": {
                    "method": "GET",
                    "url": f"/axi/tasks/{task_id}",
                    "description": "Retry request without unknown parameters",
                },
            }
            return JSONResponse(problem_body, status_code=422, media_type=PROBLEM_JSON)

        task = repo.get(task_id)
        if task is None:
            problem_body = {
                "type": "https://api.example.com/errors/not-found",
                "status": 404,
                "title": "Task Not Found",
                "detail": f"Task '{task_id}' does not exist in workspace repository.",
                "instance": request.url.path,
                "suggested_action": {
                    "method": "GET",
                    "url": "/axi/tasks",
                    "description": "Query task list to identify active identifiers",
                },
            }
            return JSONResponse(problem_body, status_code=404, media_type=PROBLEM_JSON)

        full_requested = request.query_params.get("full", "false").lower() in {"true", "1"}

        # Principle 3: Content truncation with explicit size hints & escape hatch
        body_len = len(task.body)
        help_hints: list[str] = []

        if full_requested or body_len <= STANDARD_TRUNCATION_LIMIT:
            body_payload: dict[str, Any] = {
                "text": task.body,
                "truncated": False,
                "total_chars": body_len,
                "preview_chars": body_len,
            }
        else:
            preview_text = task.body[:STANDARD_TRUNCATION_LIMIT] + "... (truncated)"
            body_payload = {
                "text": preview_text,
                "truncated": True,
                "total_chars": body_len,
                "preview_chars": STANDARD_TRUNCATION_LIMIT,
            }
            help_hints.append(f"Pass ?full=true to retrieve complete body ({body_len} chars total)")

        if task.state != "closed":
            help_hints.append(f"Run POST /axi/tasks/{task.id}/close to close this task")

        selected_fields, bad_fields = _parse_fields(
            request.query_params.get("fields"), AXI_TASK_DETAIL_FIELDS
        )
        if bad_fields:
            return _invalid_value_problem(
                request,
                "fields",
                f"unknown field '{bad_fields[0]}'",
                sorted(AXI_TASK_DETAIL_FIELDS),
                f"/axi/tasks/{task_id}",
            )

        item = {
            "id": task.id,
            "title": task.title,
            "state": task.state,
            "assignee": task.assignee,
            "body": body_payload,
            "checks": f"{task.checks_passed}/{task.checks_total} passed",
            "comments_count": task.comments_count,
            "help": help_hints,
        }
        if selected_fields:
            item = {k: v for k, v in item.items() if k in selected_fields}
        return JSONResponse(item)

    async def close_task(request: Request) -> Response:
        task_id = request.path_params["task_id"]
        task = repo.get(task_id)
        if task is None:
            problem_body = {
                "type": "https://api.example.com/errors/not-found",
                "status": 404,
                "title": "Task Not Found",
                "detail": f"Cannot close task '{task_id}': resource does not exist.",
                "instance": request.url.path,
                "suggested_action": {
                    "method": "GET",
                    "url": "/axi/tasks",
                    "description": "List existing tasks",
                },
            }
            return JSONResponse(problem_body, status_code=404, media_type=PROBLEM_JSON)

        # Principle 6: Idempotent mutations (exit 0 / HTTP 200 on existing desired state)
        closed_task, was_already_closed = repo.close(task_id)
        if was_already_closed:
            return JSONResponse(
                {
                    "id": closed_task.id,
                    "state": closed_task.state,
                    "no_op": True,
                    "message": f"Task #{task_id} already closed (no-op)",
                    "help": ["Task is already terminated; no further action required"],
                },
                status_code=200,
            )

        return JSONResponse(
            {
                "id": closed_task.id,
                "state": closed_task.state,
                "no_op": False,
                "message": f"Task #{task_id} successfully closed",
                "help": [f"Run GET /axi/tasks/{task_id} to verify final record"],
            },
            status_code=200,
        )

    routes = [
        Route("/axi/tasks", list_tasks, methods=["GET"]),
        Route("/axi/tasks/{task_id}", get_task, methods=["GET"]),
        Route("/axi/tasks/{task_id}/close", close_task, methods=["POST"]),
    ]
    return Starlette(routes=routes)
