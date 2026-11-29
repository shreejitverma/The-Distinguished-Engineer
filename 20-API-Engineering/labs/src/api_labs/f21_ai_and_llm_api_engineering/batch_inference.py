"""High-throughput batch inference API with NDJSON parsing, partial failure, and webhooks."""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import time
import uuid
from typing import Any, Literal

from fastapi import FastAPI, HTTPException, Request, Response, status
from fastapi.responses import Response as RawResponse
from pydantic import BaseModel, ConfigDict, Field, TypeAdapter


class BatchRequestItem(BaseModel):
    """Single item in an NDJSON batch inference input file."""

    model_config = ConfigDict(extra="forbid")

    custom_id: str = Field(min_length=1, max_length=256)
    method: Literal["POST"] = "POST"
    url: str = Field(min_length=1)
    body: dict[str, Any]


class BatchResponsePayload(BaseModel):
    """Successful response payload within a batch output record."""

    status_code: int = 200
    request_id: str
    body: dict[str, Any]


class BatchErrorPayload(BaseModel):
    """Per-item failure payload within a batch output or error record."""

    code: str
    message: str


class BatchOutputItem(BaseModel):
    """Single item in an NDJSON batch output or error file."""

    id: str
    custom_id: str
    response: BatchResponsePayload | None = None
    error: BatchErrorPayload | None = None


class BatchCounts(BaseModel):
    """Aggregate request progression counters."""

    total: int = 0
    completed: int = 0
    failed: int = 0


BatchStatus = Literal[
    "validating",
    "in_progress",
    "finalizing",
    "completed",
    "failed",
    "cancelling",
    "cancelled",
    "expired",
]


class BatchRecord(BaseModel):
    """Durable state of an asynchronous batch inference job."""

    id: str
    input_file_id: str
    endpoint: str
    completion_window: str = "24h"
    status: BatchStatus = "validating"
    output_file_id: str | None = None
    error_file_id: str | None = None
    request_counts: BatchCounts = Field(default_factory=BatchCounts)
    metadata: dict[str, str] = Field(default_factory=dict)
    webhook_url: str | None = None
    created_at: int
    expires_at: int
    completed_at: int | None = None


class FileRecord(BaseModel):
    """Uploaded or generated NDJSON file metadata and byte content."""

    id: str
    purpose: str
    byte_count: int
    line_count: int
    content: bytes
    created_at: int


class CreateBatchRequest(BaseModel):
    """Request payload to initiate a batch inference job."""

    input_file_id: str
    endpoint: str = "/v1/chat/completions"
    completion_window: str = "24h"
    metadata: dict[str, str] = Field(default_factory=dict)
    webhook_url: str | None = None


def generate_webhook_signature(
    webhook_id: str,
    timestamp: int,
    payload_bytes: bytes,
    secret_key: bytes,
) -> str:
    """Compute Standard Webhooks v1 signature for payload authentication."""
    signed_content = f"{webhook_id}.{timestamp}.".encode() + payload_bytes
    digest = hmac.new(secret_key, signed_content, hashlib.sha256).digest()
    encoded = base64.b64encode(digest).decode("ascii")
    return f"v1,{encoded}"


def verify_webhook_signature(
    webhook_id: str,
    timestamp: int,
    payload_bytes: bytes,
    header_signatures: str,
    secret_key: bytes,
    now: int | None = None,
    tolerance_seconds: int = 300,
) -> bool:
    """Verify Standard Webhooks v1 signature with replay prevention."""
    current_time = int(time.time()) if now is None else now
    if abs(current_time - timestamp) > tolerance_seconds:
        return False

    expected_sig = generate_webhook_signature(
        webhook_id=webhook_id,
        timestamp=timestamp,
        payload_bytes=payload_bytes,
        secret_key=secret_key,
    )
    for candidate in header_signatures.split():
        if hmac.compare_digest(candidate, expected_sig):
            return True
    return False


class BatchEngine:
    """In-memory coordinator for batch files, execution, and webhooks."""

    def __init__(self, webhook_secret: bytes = b"whsec_test_secret_32_bytes_long!") -> None:
        self.files: dict[str, FileRecord] = {}
        self.batches: dict[str, BatchRecord] = {}
        self.webhook_secret = webhook_secret
        self.webhook_dispatches: list[dict[str, Any]] = []
        self._item_adapter = TypeAdapter(BatchRequestItem)
        self._output_adapter = TypeAdapter(BatchOutputItem)

    def upload_file(self, content: bytes, purpose: str = "batch") -> FileRecord:
        """Store an input file and pre-flight validate its NDJSON lines."""
        lines = [line.strip() for line in content.split(b"\n") if line.strip()]
        if not lines:
            raise ValueError("Input file is empty or contains only whitespace")

        seen_custom_ids: set[str] = set()
        for idx, line in enumerate(lines, start=1):
            try:
                data = json.loads(line)
                item = self._item_adapter.validate_python(data)
            except Exception as exc:
                raise ValueError(f"Line {idx} failed JSON/schema validation: {exc}") from exc

            if item.custom_id in seen_custom_ids:
                raise ValueError(f"Duplicate custom_id '{item.custom_id}' on line {idx}")
            seen_custom_ids.add(item.custom_id)

        file_id = f"file-{uuid.uuid4().hex[:12]}"
        record = FileRecord(
            id=file_id,
            purpose=purpose,
            byte_count=len(content),
            line_count=len(lines),
            content=content,
            created_at=int(time.time()),
        )
        self.files[file_id] = record
        return record

    def create_batch(
        self,
        input_file_id: str,
        endpoint: str = "/v1/chat/completions",
        completion_window: str = "24h",
        metadata: dict[str, str] | None = None,
        webhook_url: str | None = None,
    ) -> BatchRecord:
        """Register a new batch LRO pointing to an uploaded file."""
        if input_file_id not in self.files:
            raise KeyError(f"Input file '{input_file_id}' not found")

        file_record = self.files[input_file_id]
        if file_record.purpose != "batch":
            raise ValueError(f"File '{input_file_id}' does not have purpose='batch'")

        batch_id = f"batch_{uuid.uuid4().hex[:16]}"
        now = int(time.time())
        window_seconds = 86400 if completion_window == "24h" else 3600
        batch = BatchRecord(
            id=batch_id,
            input_file_id=input_file_id,
            endpoint=endpoint,
            completion_window=completion_window,
            status="validating",
            request_counts=BatchCounts(total=file_record.line_count),
            metadata=metadata or {},
            webhook_url=webhook_url,
            created_at=now,
            expires_at=now + window_seconds,
        )
        self.batches[batch_id] = batch
        return batch

    async def execute_batch(
        self,
        batch_id: str,
        fail_custom_ids: set[str] | None = None,
    ) -> BatchRecord:
        """Execute all items in a batch, writing output and error NDJSON streams."""
        batch = self.batches[batch_id]
        if batch.status in ("completed", "failed", "cancelled", "expired"):
            return batch

        batch.status = "in_progress"
        file_record = self.files[batch.input_file_id]
        lines = [line.strip() for line in file_record.content.split(b"\n") if line.strip()]

        output_lines: list[bytes] = []
        error_lines: list[bytes] = []
        fail_set = fail_custom_ids or set()

        for line in lines:
            current_status: BatchStatus = self.batches[batch_id].status
            if current_status == "cancelling":
                batch.status = "cancelled"
                break

            data = json.loads(line)
            item = self._item_adapter.validate_python(data)

            prompt = str(item.body.get("messages", [{}])[-1].get("content", ""))
            should_fail = (item.custom_id in fail_set) or ("TRIGGER_ERROR" in prompt)

            if should_fail:
                batch.request_counts.failed += 1
                err_record = BatchOutputItem(
                    id=f"batch_req_{item.custom_id}",
                    custom_id=item.custom_id,
                    response=BatchResponsePayload(
                        status_code=400,
                        request_id=f"req_{item.custom_id}",
                        body={
                            "error": {
                                "type": "invalid_request_error",
                                "message": "Simulated error",
                            }
                        },
                    ),
                    error=BatchErrorPayload(
                        code="invalid_request_error",
                        message="Simulated inference fault",
                    ),
                )
                error_lines.append(self._output_adapter.dump_json(err_record))
            else:
                batch.request_counts.completed += 1
                out_record = BatchOutputItem(
                    id=f"batch_req_{item.custom_id}",
                    custom_id=item.custom_id,
                    response=BatchResponsePayload(
                        status_code=200,
                        request_id=f"req_{item.custom_id}",
                        body={
                            "choices": [
                                {
                                    "message": {
                                        "role": "assistant",
                                        "content": f"Echo: {prompt}",
                                    }
                                }
                            ]
                        },
                    ),
                    error=None,
                )
                output_lines.append(self._output_adapter.dump_json(out_record))

        final_check_status: BatchStatus = self.batches[batch_id].status
        if final_check_status == "cancelled":
            return batch

        batch.status = "finalizing"

        if output_lines:
            out_content = b"\n".join(output_lines) + b"\n"
            out_file = FileRecord(
                id=f"file-out-{batch.id}",
                purpose="batch_output",
                byte_count=len(out_content),
                line_count=len(output_lines),
                content=out_content,
                created_at=int(time.time()),
            )
            self.files[out_file.id] = out_file
            batch.output_file_id = out_file.id

        if error_lines:
            err_content = b"\n".join(error_lines) + b"\n"
            err_file = FileRecord(
                id=f"file-err-{batch.id}",
                purpose="batch_error",
                byte_count=len(err_content),
                line_count=len(error_lines),
                content=err_content,
                created_at=int(time.time()),
            )
            self.files[err_file.id] = err_file
            batch.error_file_id = err_file.id

        batch.status = "completed"
        batch.completed_at = int(time.time())

        if batch.webhook_url:
            self._dispatch_webhook(batch)

        return batch

    def cancel_batch(self, batch_id: str) -> BatchRecord:
        """Request cooperative cancellation of a batch."""
        if batch_id not in self.batches:
            raise KeyError(f"Batch '{batch_id}' not found")
        batch = self.batches[batch_id]
        if batch.status in ("completed", "failed", "expired"):
            return batch
        if batch.status == "in_progress":
            batch.status = "cancelling"
        else:
            batch.status = "cancelled"
        return batch

    def _dispatch_webhook(self, batch: BatchRecord) -> None:
        """Construct signed webhook payload."""
        event_id = f"evt_{uuid.uuid4().hex[:16]}"
        now = int(time.time())
        payload = {
            "id": event_id,
            "object": "event",
            "type": f"batch.{batch.status}",
            "created_at": now,
            "data": {
                "id": batch.id,
                "status": batch.status,
                "request_counts": batch.request_counts.model_dump(),
                "output_file_id": batch.output_file_id,
                "error_file_id": batch.error_file_id,
            },
        }
        payload_bytes = json.dumps(payload, separators=(",", ":")).encode()
        signature = generate_webhook_signature(
            webhook_id=event_id,
            timestamp=now,
            payload_bytes=payload_bytes,
            secret_key=self.webhook_secret,
        )
        self.webhook_dispatches.append(
            {
                "url": batch.webhook_url,
                "headers": {
                    "webhook-id": event_id,
                    "webhook-timestamp": str(now),
                    "webhook-signature": signature,
                    "content-type": "application/json",
                },
                "body": payload_bytes,
            }
        )


def create_app(engine: BatchEngine | None = None) -> FastAPI:
    """Build and configure the FastAPI batch inference application."""
    app = FastAPI(title="High-Throughput Batch Inference API")
    state_engine = engine if engine is not None else BatchEngine()
    app.state.engine = state_engine

    @app.post("/v1/files", status_code=status.HTTP_201_CREATED, response_model=FileRecord)
    async def upload_file(request: Request) -> FileRecord:
        content = await request.body()
        try:
            return state_engine.upload_file(content=content, purpose="batch")
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                detail=str(exc),
            ) from exc

    @app.post("/v1/batches", status_code=status.HTTP_202_ACCEPTED, response_model=BatchRecord)
    async def create_batch(req: CreateBatchRequest, response: Response) -> BatchRecord:
        try:
            batch = state_engine.create_batch(
                input_file_id=req.input_file_id,
                endpoint=req.endpoint,
                completion_window=req.completion_window,
                metadata=req.metadata,
                webhook_url=req.webhook_url,
            )
        except KeyError as exc:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from exc
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                detail=str(exc),
            ) from exc

        response.headers["Location"] = f"/v1/batches/{batch.id}"
        response.headers["Retry-After"] = "30"
        return batch

    @app.get("/v1/batches/{batch_id}", response_model=BatchRecord)
    async def get_batch(batch_id: str, response: Response) -> BatchRecord:
        if batch_id not in state_engine.batches:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Batch '{batch_id}' not found",
            )
        batch = state_engine.batches[batch_id]
        if batch.status in ("validating", "in_progress", "finalizing"):
            response.headers["Retry-After"] = "30"
        return batch

    @app.post("/v1/batches/{batch_id}/cancel", response_model=BatchRecord)
    async def cancel_batch(batch_id: str) -> BatchRecord:
        try:
            return state_engine.cancel_batch(batch_id)
        except KeyError as exc:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=str(exc),
            ) from exc

    @app.get("/v1/files/{file_id}/content")
    async def get_file_content(file_id: str) -> RawResponse:
        if file_id not in state_engine.files:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"File '{file_id}' not found",
            )
        record = state_engine.files[file_id]
        return RawResponse(
            content=record.content,
            media_type="application/x-ndjson",
            headers={"Content-Disposition": f'attachment; filename="{file_id}.jsonl"'},
        )

    return app
