"""Unit tests for high-throughput batch inference API and webhook notifications."""

from __future__ import annotations

import json
import time
from typing import TYPE_CHECKING

import httpx
import pytest

from api_labs.f21_ai_and_llm_api_engineering.batch_inference import (
    BatchEngine,
    create_app,
    generate_webhook_signature,
    verify_webhook_signature,
)

if TYPE_CHECKING:
    from fastapi import FastAPI


@pytest.fixture
def engine() -> BatchEngine:
    return BatchEngine(webhook_secret=b"whsec_super_secret_signing_key_32b")


@pytest.fixture
def app(engine: BatchEngine) -> FastAPI:
    return create_app(engine=engine)


@pytest.fixture
def sample_ndjson() -> bytes:
    lines = [
        json.dumps(
            {
                "custom_id": "req-1",
                "method": "POST",
                "url": "/v1/chat/completions",
                "body": {"messages": [{"role": "user", "content": "Hello world"}]},
            }
        ),
        json.dumps(
            {
                "custom_id": "req-2",
                "method": "POST",
                "url": "/v1/chat/completions",
                "body": {"messages": [{"role": "user", "content": "What is 2+2?"}]},
            }
        ),
        json.dumps(
            {
                "custom_id": "req-3",
                "method": "POST",
                "url": "/v1/chat/completions",
                "body": {"messages": [{"role": "user", "content": "TRIGGER_ERROR"}]},
            }
        ),
    ]
    return "\n".join(lines).encode() + b"\n"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_file_upload_and_ndjson_preflight_validation(
    app: FastAPI,
    sample_ndjson: bytes,
) -> None:
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        resp = await client.post(
            "/v1/files",
            content=sample_ndjson,
            headers={"Content-Type": "application/x-ndjson"},
        )
        assert resp.status_code == 201
        data = resp.json()
        assert data["id"].startswith("file-")
        assert data["purpose"] == "batch"
        assert data["line_count"] == 3
        assert data["byte_count"] == len(sample_ndjson)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_file_upload_rejects_duplicate_custom_id(app: FastAPI) -> None:
    lines = [
        json.dumps({"custom_id": "req-dup", "url": "/v1/chat/completions", "body": {}}),
        json.dumps({"custom_id": "req-dup", "url": "/v1/chat/completions", "body": {}}),
    ]
    dup_bytes = "\n".join(lines).encode()
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        resp = await client.post("/v1/files", content=dup_bytes)
        assert resp.status_code == 422
        assert "Duplicate custom_id 'req-dup' on line 2" in resp.json()["detail"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_file_upload_rejects_malformed_ndjson_line(app: FastAPI) -> None:
    bad_ndjson = b'{"custom_id": "req-1", "url": "/v1", "body": {}}\n{broken json line\n'
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        resp = await client.post("/v1/files", content=bad_ndjson)
        assert resp.status_code == 422
        assert "Line 2 failed JSON/schema validation" in resp.json()["detail"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_batch_creation_returns_202_with_location_and_retry_after(
    app: FastAPI,
    sample_ndjson: bytes,
) -> None:
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        upload_resp = await client.post("/v1/files", content=sample_ndjson)
        file_id = upload_resp.json()["id"]

        batch_resp = await client.post(
            "/v1/batches",
            json={
                "input_file_id": file_id,
                "endpoint": "/v1/chat/completions",
                "completion_window": "24h",
                "metadata": {"project": "alpha"},
                "webhook_url": "https://example.com/webhooks/batch",
            },
        )
        assert batch_resp.status_code == 202
        batch = batch_resp.json()
        assert batch_resp.headers["Location"] == f"/v1/batches/{batch['id']}"
        assert batch_resp.headers["Retry-After"] == "30"
        assert batch["status"] == "validating"
        assert batch["request_counts"]["total"] == 3


@pytest.mark.unit
@pytest.mark.asyncio
async def test_batch_creation_rejects_nonexistent_file(app: FastAPI) -> None:
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        resp = await client.post(
            "/v1/batches",
            json={"input_file_id": "file-nonexistent-123"},
        )
        assert resp.status_code == 404
        assert "not found" in resp.json()["detail"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_batch_execution_partial_failure_output_files(
    engine: BatchEngine,
    sample_ndjson: bytes,
) -> None:
    file_record = engine.upload_file(sample_ndjson)
    batch = engine.create_batch(
        input_file_id=file_record.id,
        webhook_url="https://consumer.example.org/hook",
    )

    # Execute batch with simulated failure on item 3
    updated_batch = await engine.execute_batch(batch.id)

    # Crucial property: batch completes even with partial failure
    assert updated_batch.status == "completed"
    assert updated_batch.request_counts.total == 3
    assert updated_batch.request_counts.completed == 2
    assert updated_batch.request_counts.failed == 1
    assert updated_batch.output_file_id is not None
    assert updated_batch.error_file_id is not None

    # Inspect successful output file
    out_file = engine.files[updated_batch.output_file_id]
    out_lines = [json.loads(line) for line in out_file.content.strip().split(b"\n")]
    assert len(out_lines) == 2
    assert out_lines[0]["custom_id"] == "req-1"
    assert out_lines[0]["response"]["status_code"] == 200
    assert (
        out_lines[0]["response"]["body"]["choices"][0]["message"]["content"] == "Echo: Hello world"
    )
    assert out_lines[1]["custom_id"] == "req-2"
    assert out_lines[1]["response"]["status_code"] == 200

    # Inspect partial failure error file
    err_file = engine.files[updated_batch.error_file_id]
    err_lines = [json.loads(line) for line in err_file.content.strip().split(b"\n")]
    assert len(err_lines) == 1
    assert err_lines[0]["custom_id"] == "req-3"
    assert err_lines[0]["response"]["status_code"] == 400
    assert err_lines[0]["error"]["code"] == "invalid_request_error"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_batch_cancellation_cooperative(
    engine: BatchEngine,
    sample_ndjson: bytes,
) -> None:
    file_rec = engine.upload_file(sample_ndjson)
    batch = engine.create_batch(file_rec.id)
    cancelled_batch = engine.cancel_batch(batch.id)
    assert cancelled_batch.status == "cancelled"

    # Execution does nothing on cancelled batch
    post_exec = await engine.execute_batch(batch.id)
    assert post_exec.status == "cancelled"
    assert post_exec.request_counts.completed == 0


@pytest.mark.unit
def test_webhook_signature_generation_and_verification() -> None:
    secret = b"whsec_top_secret_key"
    payload = b'{"event": "batch.completed", "batch_id": "batch_123"}'
    now = int(time.time())
    event_id = "evt_001"

    sig_header = generate_webhook_signature(event_id, now, payload, secret)
    assert sig_header.startswith("v1,")

    # Positive verification
    valid = verify_webhook_signature(
        webhook_id=event_id,
        timestamp=now,
        payload_bytes=payload,
        header_signatures=sig_header,
        secret_key=secret,
        now=now,
    )
    assert valid is True

    # Tampered payload fails
    tampered_valid = verify_webhook_signature(
        webhook_id=event_id,
        timestamp=now,
        payload_bytes=payload + b"tampered",
        header_signatures=sig_header,
        secret_key=secret,
        now=now,
    )
    assert tampered_valid is False

    # Tampered signature fails
    bad_sig_valid = verify_webhook_signature(
        webhook_id=event_id,
        timestamp=now,
        payload_bytes=payload,
        header_signatures="v1,aW52YWxpZHNpZw==",
        secret_key=secret,
        now=now,
    )
    assert bad_sig_valid is False


@pytest.mark.unit
def test_webhook_replay_prevention_tolerance_window() -> None:
    secret = b"whsec_test_secret"
    payload = b'{"msg": "data"}'
    event_id = "evt_002"
    now = 1700000000
    expired_timestamp = now - 301  # Older than 300s tolerance

    sig_header = generate_webhook_signature(event_id, expired_timestamp, payload, secret)
    rejected = verify_webhook_signature(
        webhook_id=event_id,
        timestamp=expired_timestamp,
        payload_bytes=payload,
        header_signatures=sig_header,
        secret_key=secret,
        now=now,
        tolerance_seconds=300,
    )
    assert rejected is False


@pytest.mark.unit
@pytest.mark.asyncio
async def test_webhook_dispatched_on_batch_completion(
    engine: BatchEngine,
    sample_ndjson: bytes,
) -> None:
    file_record = engine.upload_file(sample_ndjson)
    batch = engine.create_batch(
        input_file_id=file_record.id,
        webhook_url="https://api.subscriber.io/webhooks",
    )
    await engine.execute_batch(batch.id)

    assert len(engine.webhook_dispatches) == 1
    dispatch = engine.webhook_dispatches[0]
    assert dispatch["url"] == "https://api.subscriber.io/webhooks"
    headers = dispatch["headers"]
    assert "webhook-id" in headers
    assert "webhook-timestamp" in headers
    assert "webhook-signature" in headers
    assert headers["webhook-signature"].startswith("v1,")

    # Verify signature from headers
    is_valid = verify_webhook_signature(
        webhook_id=headers["webhook-id"],
        timestamp=int(headers["webhook-timestamp"]),
        payload_bytes=dispatch["body"],
        header_signatures=headers["webhook-signature"],
        secret_key=engine.webhook_secret,
        now=int(headers["webhook-timestamp"]),
    )
    assert is_valid is True


@pytest.mark.unit
@pytest.mark.asyncio
async def test_file_content_download_ndjson(app: FastAPI, sample_ndjson: bytes) -> None:
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        upload_resp = await client.post("/v1/files", content=sample_ndjson)
        file_id = upload_resp.json()["id"]

        get_resp = await client.get(f"/v1/files/{file_id}/content")
        assert get_resp.status_code == 200
        assert "application/x-ndjson" in get_resp.headers["Content-Type"]
        assert get_resp.content == sample_ndjson


@pytest.mark.unit
@pytest.mark.asyncio
async def test_polling_retry_after_header_behavior(app: FastAPI, sample_ndjson: bytes) -> None:
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        upload_resp = await client.post("/v1/files", content=sample_ndjson)
        file_id = upload_resp.json()["id"]

        batch_resp = await client.post(
            "/v1/batches",
            json={"input_file_id": file_id},
        )
        batch_id = batch_resp.json()["id"]

        # Poll while in progress / validating
        poll1 = await client.get(f"/v1/batches/{batch_id}")
        assert poll1.status_code == 200
        assert poll1.headers["Retry-After"] == "30"

        # Complete batch
        engine: BatchEngine = app.state.engine
        await engine.execute_batch(batch_id)

        # Poll completed batch: Retry-After is absent
        poll2 = await client.get(f"/v1/batches/{batch_id}")
        assert poll2.status_code == 200
        assert "Retry-After" not in poll2.headers
        assert poll2.json()["status"] == "completed"
