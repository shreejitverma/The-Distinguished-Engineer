"""Control-plane API: endpoint registration with SSRF vetting, and a bounded replay API."""

from __future__ import annotations

from typing import Annotated

from fastapi import FastAPI, Header, Response
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field

from api_labs.f25_interview_drills_and_design_reviews.webhook_delivery_platform import (
    Dispatcher,
    EgressBlockedError,
    EndpointDisabledError,
    UnknownEndpointError,
)

PROBLEM = "application/problem+json"
MAX_REPLAY_LIMIT = 1000


class EndpointIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    endpoint_id: str = Field(pattern=r"^ep_[a-z0-9]{1,32}$")
    url: str = Field(max_length=2048)


class ReplayIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    since: float
    until: float
    limit: int = Field(default=100, ge=1, le=MAX_REPLAY_LIMIT)


def _problem(status: int, title: str, detail: str) -> JSONResponse:
    body = {"type": "about:blank", "title": title, "status": status, "detail": detail}
    return JSONResponse(body, status_code=status, media_type=PROBLEM)


def create_app(platform: Dispatcher) -> FastAPI:
    """`X-Tenant` stands in for the tenant claim of an authenticated credential."""
    app = FastAPI()

    @app.post("/v1/endpoints", status_code=201, response_model=None)
    def create_endpoint(body: EndpointIn, x_tenant: Annotated[str, Header()]) -> Response:
        try:
            address = platform.register_endpoint(
                x_tenant, body.endpoint_id, body.url, (body.endpoint_id.encode(),)
            )
        except EgressBlockedError as exc:
            return _problem(422, "Destination not allowed", exc.reason)
        return JSONResponse({"endpoint_id": body.endpoint_id, "resolved": address}, status_code=201)

    @app.post("/v1/endpoints/{endpoint_id}/replay", status_code=202, response_model=None)
    def replay(endpoint_id: str, body: ReplayIn, x_tenant: Annotated[str, Header()]) -> Response:
        try:
            owner = platform.tenant_of(endpoint_id)
        except UnknownEndpointError:
            owner = None
        if owner != x_tenant:
            return _problem(404, "Not found", "no such endpoint")
        try:
            result = platform.replay(endpoint_id, body.since, body.until, body.limit)
        except EndpointDisabledError:
            return _problem(409, "Endpoint disabled", "re-enable the endpoint before replay")
        return JSONResponse(
            {
                "enqueued": result.enqueued,
                "skipped": result.skipped,
                "truncated": result.truncated,
            },
            status_code=202,
        )

    return app
