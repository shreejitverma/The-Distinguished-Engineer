"""Lab tests: Multimodal API design, content addressing, and streaming."""

from __future__ import annotations

import base64
import hashlib
import os
from typing import Any

import httpx
import pytest
from starlette.testclient import TestClient

from api_labs.f21_ai_and_llm_api_engineering.multimodal_media_transfer import (
    DEFAULT_CHUNK_MS,
    TRACK_AUDIO_PCM,
    TRACK_VIDEO_JPEG,
    ContentAddressedStore,
    build_multimodal_app,
    chunk_pcm_audio,
    compute_wire_overhead,
)


@pytest.mark.unit
def test_wire_overhead_computation_proves_base64_bloat_and_cas_savings() -> None:
    # 120 KB raw binary data (e.g., JPEG thumbnail or 3.75s of 16kHz PCM audio).
    raw_blob = os.urandom(120 * 1024)
    metrics = compute_wire_overhead(raw_blob)

    # RFC 4648 Section 4: 4/3 = 1.3333... wire expansion.
    assert metrics.raw_bytes_len == 120 * 1024
    assert metrics.base64_expansion_ratio == pytest.approx(4 / 3, rel=1e-3)
    assert metrics.base64_ascii_len == 160 * 1024

    # Content-addressed URI wire payload is under 150 bytes, yielding >99.8% size reduction.
    assert metrics.json_cas_ref_wire_bytes < 150
    assert metrics.wire_size_reduction_ratio > 0.998


@pytest.mark.unit
def test_content_addressed_store_deduplicates_identical_payloads() -> None:
    store = ContentAddressedStore()
    payload = b"RIFF....WAVEfmt ....data...sample-audio-bytes"
    expected_digest = hashlib.sha256(payload).hexdigest()

    meta1 = store.put(payload, "audio/wav")
    assert meta1.digest == expected_digest
    assert meta1.size_bytes == len(payload)
    assert store.count() == 1
    assert store.deduplicated_puts == 0

    # Second put of exact same bytes should hit deduplication cache.
    meta2 = store.put(payload, "audio/wav")
    assert meta2.digest == expected_digest
    assert store.count() == 1
    assert store.deduplicated_puts == 1
    assert store.deduplicated_bytes_saved == len(payload)

    # Retrieval.
    retrieved = store.get(expected_digest)
    assert retrieved is not None
    data, meta = retrieved
    assert data == payload
    assert meta.uri == f"urn:cas:sha256:{expected_digest}"

    # Non-existent digest returns None.
    assert store.get("0" * 64) is None
    assert not store.has("0" * 64)


@pytest.mark.unit
def test_chunk_pcm_audio_slices_exact_frame_boundaries() -> None:
    # 16kHz 16-bit mono: 32,000 bytes per second.
    # 20ms chunk = 0.02 * 32,000 = 640 bytes.
    sample_rate = 16000
    bit_depth = 16
    channels = 1
    chunk_ms = DEFAULT_CHUNK_MS

    one_second_pcm = bytes(32000)
    chunks = chunk_pcm_audio(
        one_second_pcm,
        sample_rate=sample_rate,
        bit_depth=bit_depth,
        channels=channels,
        chunk_ms=chunk_ms,
    )

    # 1 second = 50 chunks of 20ms each.
    assert len(chunks) == 50
    assert all(len(c) == 640 for c in chunks)

    # Invalid chunk duration raises ValueError.
    with pytest.raises(ValueError, match="positive"):
        chunk_pcm_audio(one_second_pcm, chunk_ms=0)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_two_phase_upload_ticket_and_cas_ingestion() -> None:
    store = ContentAddressedStore()
    app = build_multimodal_app(store)

    payload = (
        b"GIF89a\x01\x00\x01\x00\x80\x00\x00\xff\xff\xff\x00\x00\x00!\xf9\x04"
        b"\x01\x00\x00\x00\x00,\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02D\x01\x00;"
    )
    digest = hashlib.sha256(payload).hexdigest()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Phase 1: Request upload ticket.
        ticket_req = {
            "content_digest": f"sha-256={digest}",
            "size_bytes": len(payload),
            "content_type": "image/gif",
        }
        res1 = await client.post("/v1/media/tickets", json=ticket_req)
        assert res1.status_code == 201
        ticket_data = res1.json()
        assert ticket_data["status"] == "upload_required"
        assert not ticket_data["deduplicated"]
        upload_url = ticket_data["upload_url"]

        # Phase 2: Direct binary PUT to upload URL.
        res2 = await client.put(upload_url, content=payload, headers={"content-type": "image/gif"})
        assert res2.status_code == 201
        upload_result = res2.json()
        assert upload_result["status"] == "stored"
        assert upload_result["digest"] == digest
        assert upload_result["uri"] == f"urn:cas:sha256:{digest}"
        assert store.has(digest)

        # Re-requesting ticket for same digest yields immediate 200 deduplication response.
        res3 = await client.post("/v1/media/tickets", json=ticket_req)
        assert res3.status_code == 200
        cached_data = res3.json()
        assert cached_data["status"] == "ready"
        assert cached_data["deduplicated"] is True
        assert cached_data["uri"] == f"urn:cas:sha256:{digest}"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_upload_ticket_rejects_corrupted_payload_digest_or_size() -> None:
    store = ContentAddressedStore()
    app = build_multimodal_app(store)
    payload = b"clean-test-data"
    digest = hashlib.sha256(payload).hexdigest()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Request ticket.
        ticket_res = await client.post(
            "/v1/media/tickets",
            json={
                "content_digest": digest,
                "size_bytes": len(payload),
                "content_type": "application/octet-stream",
            },
        )
        assert ticket_res.status_code == 201
        upload_url = ticket_res.json()["upload_url"]

        # Send payload with wrong size -> 400 Bad Request.
        bad_size_res = await client.put(upload_url, content=b"short")
        assert bad_size_res.status_code == 400
        assert "size" in bad_size_res.json()["error"]

        # Send payload with wrong bytes (digest mismatch) -> 422 Unprocessable Entity.
        corrupted_payload = b"dirty-test-data"  # same length, different bytes
        bad_digest_res = await client.put(upload_url, content=corrupted_payload)
        assert bad_digest_res.status_code == 422
        assert "SHA-256" in bad_digest_res.json()["error"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_chat_completions_resolves_cas_references_and_reports_missing() -> None:
    store = ContentAddressedStore()
    app = build_multimodal_app(store)

    image_bytes = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR..."
    meta = store.put(image_bytes, "image/png")

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Query with valid CAS reference.
        res1 = await client.post(
            "/v1/chat/completions",
            json={
                "model": "gpt-4o",
                "media_refs": [meta.uri],
            },
        )
        assert res1.status_code == 200
        data1 = res1.json()
        assert data1["resolved_media_count"] == 1
        assert data1["resolved_bytes_total"] == len(image_bytes)

        # Query with non-existent CAS reference -> 404 Not Found.
        res2 = await client.post(
            "/v1/chat/completions",
            json={
                "model": "gpt-4o",
                "media_refs": ["urn:cas:sha256:" + "f" * 64],
            },
        )
        assert res2.status_code == 404
        assert "not found" in res2.json()["error"]

        # Inline base64 fallback.
        b64_data = base64.b64encode(b"inline-image").decode("ascii")
        res3 = await client.post(
            "/v1/chat/completions",
            json={
                "model": "gpt-4o",
                "media_refs": [],
                "inline_media": [{"type": "image", "data": b64_data}],
            },
        )
        assert res3.status_code == 200
        assert res3.json()["inline_bytes_total"] == len(b"inline-image")


@pytest.mark.unit
def test_websocket_realtime_bidirectional_audio_streaming_and_barge_in() -> None:
    store = ContentAddressedStore()
    app = build_multimodal_app(store)
    client = TestClient(app)

    with client.websocket_connect("/v1/realtime", subprotocols=["realtime.v1"]) as ws:
        # 1. Negotiate session configuration via JSON text frame.
        ws.send_json({"type": "session.update", "modalities": ["audio", "text"]})
        session_event = ws.receive_json()
        assert session_event["type"] == "session.updated"

        # 2. Stream 3 binary audio PCM chunks (640 bytes each, prefixed with track 0x01).
        chunk_pcm = bytes(640)
        binary_frame = bytes([TRACK_AUDIO_PCM]) + chunk_pcm

        last_ack: dict[str, Any] = {}
        for _ in range(3):
            ws.send_bytes(binary_frame)
            last_ack = ws.receive_json()
            assert last_ack["type"] == "audio.received"
            assert last_ack["chunk_bytes"] == 640

        assert last_ack["total_samples"] == 3 * 320  # 640 bytes / 2 bytes_per_sample = 320 samples

        # 3. Simulate barge-in interruption from client voice activity detection.
        ws.send_json({"type": "barge_in"})
        interrupted_event = ws.receive_json()
        assert interrupted_event["type"] == "response.interrupted"
        assert interrupted_event["dropped_frames"] == 3
        assert interrupted_event["samples_acknowledged"] == 3 * 320

        # 4. Stream 1 video JPEG binary frame (prefixed with track 0x02).
        video_jpeg = bytes([TRACK_VIDEO_JPEG]) + bytes(1024)
        ws.send_bytes(video_jpeg)
        video_ack = ws.receive_json()
        assert video_ack["type"] == "video.received"
        assert video_ack["frame_bytes"] == 1024

        # 5. Commit audio buffer and receive synthetic model audio response.
        ws.send_bytes(binary_frame)
        _ = ws.receive_json()  # audio.received

        ws.send_json({"type": "input_audio_buffer.commit"})
        resp_created = ws.receive_json()
        assert resp_created["type"] == "response.created"

        # Model streams synthetic binary audio frame.
        model_audio = ws.receive_bytes()
        assert model_audio[0] == TRACK_AUDIO_PCM
        assert len(model_audio) == 1 + 640

        resp_done = ws.receive_json()
        assert resp_done["type"] == "response.done"
        assert resp_done["status"] == "completed"
