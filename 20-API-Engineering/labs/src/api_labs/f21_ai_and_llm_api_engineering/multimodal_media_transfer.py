"""Multimodal API media transfer: content-addressed storage vs base64 bloat."""

from __future__ import annotations

import base64
import hashlib
import json
import time
import uuid
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any, Final, Literal, cast

from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route, WebSocketRoute
from starlette.websockets import WebSocket, WebSocketDisconnect

if TYPE_CHECKING:
    from starlette.requests import Request

# Binary track identifiers for multiplexed WebSocket frames.
TRACK_AUDIO_PCM: Final[int] = 0x01
TRACK_VIDEO_JPEG: Final[int] = 0x02

# Audio configuration defaults for conversational speech.
DEFAULT_SAMPLE_RATE: Final[int] = 16000
DEFAULT_BIT_DEPTH: Final[int] = 16
DEFAULT_CHANNELS: Final[int] = 1
DEFAULT_CHUNK_MS: Final[int] = 20


@dataclass(frozen=True, slots=True)
class BlobMetadata:
    """Metadata describing a content-addressed binary media object."""

    digest: str
    size_bytes: int
    content_type: str
    created_at: float
    uri: str


@dataclass(slots=True)
class ContentAddressedStore:
    """In-memory content-addressed storage engine simulating blob storage with SHA-256 CAS."""

    _blobs: dict[str, bytes] = field(default_factory=dict[str, bytes])
    _metadata: dict[str, BlobMetadata] = field(default_factory=dict[str, BlobMetadata])
    deduplicated_puts: int = 0
    deduplicated_bytes_saved: int = 0

    def put(self, data: bytes, content_type: str) -> BlobMetadata:
        """Store binary data keyed by its SHA-256 digest, deduplicating identical blobs."""
        digest = hashlib.sha256(data).hexdigest()
        if digest in self._blobs:
            self.deduplicated_puts += 1
            self.deduplicated_bytes_saved += len(data)
            return self._metadata[digest]

        uri = f"urn:cas:sha256:{digest}"
        meta = BlobMetadata(
            digest=digest,
            size_bytes=len(data),
            content_type=content_type,
            created_at=time.time(),
            uri=uri,
        )
        self._blobs[digest] = data
        self._metadata[digest] = meta
        return meta

    def get(self, digest: str) -> tuple[bytes, BlobMetadata] | None:
        """Retrieve binary blob and metadata by digest, or None if not found."""
        clean_digest = digest.removeprefix("urn:cas:sha256:")
        if clean_digest not in self._blobs:
            return None
        return self._blobs[clean_digest], self._metadata[clean_digest]

    def has(self, digest: str) -> bool:
        """Check whether a digest exists in the store."""
        clean_digest = digest.removeprefix("urn:cas:sha256:")
        return clean_digest in self._blobs

    def count(self) -> int:
        """Return the number of unique stored blobs."""
        return len(self._blobs)


@dataclass(frozen=True, slots=True)
class UploadTicket:
    """Pre-negotiated upload reservation for client-to-store media staging."""

    ticket_id: str
    expected_digest: str
    content_type: str
    size_bytes: int
    expires_at: float
    status: Literal["pending", "completed", "expired"]


@dataclass(frozen=True, slots=True)
class WireOverheadMetrics:
    """Wire size comparison between inline Base64 JSON and content-addressed reference."""

    raw_bytes_len: int
    base64_ascii_len: int
    base64_expansion_ratio: float
    json_base64_wire_bytes: int
    json_cas_ref_wire_bytes: int
    wire_size_reduction_ratio: float


def compute_wire_overhead(raw_data: bytes) -> WireOverheadMetrics:
    """Compute exact wire byte overhead of Base64 encoding vs content-addressed URI."""
    raw_len = len(raw_data)
    # RFC 4648 Section 4: 4 * ceil(n / 3)
    b64_str = base64.b64encode(raw_data).decode("ascii")
    b64_len = len(b64_str)
    expansion_ratio = b64_len / raw_len if raw_len > 0 else 1.0

    digest = hashlib.sha256(raw_data).hexdigest()
    cas_uri = f"urn:cas:sha256:{digest}"

    json_b64 = json.dumps({"media_type": "image/jpeg", "data": b64_str}).encode("utf-8")
    json_cas = json.dumps({"media_type": "image/jpeg", "media_ref": cas_uri}).encode("utf-8")

    json_b64_len = len(json_b64)
    json_cas_len = len(json_cas)
    reduction_ratio = (json_b64_len - json_cas_len) / json_b64_len if json_b64_len > 0 else 0.0

    return WireOverheadMetrics(
        raw_bytes_len=raw_len,
        base64_ascii_len=b64_len,
        base64_expansion_ratio=expansion_ratio,
        json_base64_wire_bytes=json_b64_len,
        json_cas_ref_wire_bytes=json_cas_len,
        wire_size_reduction_ratio=reduction_ratio,
    )


def chunk_pcm_audio(
    pcm_data: bytes,
    sample_rate: int = DEFAULT_SAMPLE_RATE,
    bit_depth: int = DEFAULT_BIT_DEPTH,
    channels: int = DEFAULT_CHANNELS,
    chunk_ms: int = DEFAULT_CHUNK_MS,
) -> list[bytes]:
    """Slice raw PCM audio into fixed-duration frames (RFC 6455 streaming)."""
    bytes_per_sample = bit_depth // 8
    bytes_per_second = sample_rate * channels * bytes_per_sample
    chunk_size = (bytes_per_second * chunk_ms) // 1000
    if chunk_size <= 0:
        raise ValueError("Calculated chunk size must be positive")

    chunks: list[bytes] = []
    offset = 0
    total_len = len(pcm_data)
    while offset < total_len:
        end = min(offset + chunk_size, total_len)
        chunks.append(pcm_data[offset:end])
        offset = end
    return chunks


def build_multimodal_app(store: ContentAddressedStore | None = None) -> Starlette:
    """Build ASGI Starlette application implementing CAS uploads and bidirectional streaming."""
    cas_store = store if store is not None else ContentAddressedStore()
    active_tickets: dict[str, UploadTicket] = {}

    async def create_upload_ticket(request: Request) -> Response:
        """POST /v1/media/tickets: Request pre-upload CAS ticket or return existing URI."""
        try:
            body: object = await request.json()
        except ValueError:
            return JSONResponse({"error": "Malformed JSON request body"}, status_code=400)

        if not isinstance(body, dict):
            return JSONResponse({"error": "Request body must be a JSON object"}, status_code=422)

        raw_dict = cast("dict[str, Any]", body)
        raw_digest = raw_dict.get("content_digest")
        digest = str(raw_digest or "").strip().lower()
        if digest.startswith("sha-256="):
            digest = digest.removeprefix("sha-256=")
        if digest.startswith("urn:cas:sha256:"):
            digest = digest.removeprefix("urn:cas:sha256:")

        if len(digest) != 64 or not all(c in "0123456789abcdef" for c in digest):
            return JSONResponse(
                {
                    "error": (
                        "Invalid SHA-256 hex digest format (must be 64 lowercase hex characters)"
                    )
                },
                status_code=422,
            )

        content_type = str(raw_dict.get("content_type") or "application/octet-stream")
        size_raw = raw_dict.get("size_bytes")
        size_bytes = int(cast("int | str", size_raw or 0))
        if size_bytes <= 0:
            return JSONResponse({"error": "size_bytes must be positive"}, status_code=422)

        # Check if already present in content-addressed store (deduplication hit).
        if cas_store.has(digest):
            existing = cas_store.get(digest)
            if existing is None:
                return JSONResponse({"error": "Failed to retrieve cached blob"}, status_code=500)
            _, meta = existing
            return JSONResponse(
                {
                    "status": "ready",
                    "uri": meta.uri,
                    "deduplicated": True,
                    "size_bytes": meta.size_bytes,
                },
                status_code=200,
            )

        ticket_id = uuid.uuid4().hex
        ticket = UploadTicket(
            ticket_id=ticket_id,
            expected_digest=digest,
            content_type=content_type,
            size_bytes=size_bytes,
            expires_at=time.time() + 3600.0,
            status="pending",
        )
        active_tickets[ticket_id] = ticket

        return JSONResponse(
            {
                "status": "upload_required",
                "ticket_id": ticket_id,
                "upload_url": f"/v1/media/upload/{ticket_id}",
                "deduplicated": False,
                "uri": f"urn:cas:sha256:{digest}",
            },
            status_code=201,
        )

    async def upload_media_blob(request: Request) -> Response:
        """PUT /v1/media/upload/{ticket_id}: Stream raw binary payload into CAS."""
        ticket_id = request.path_params.get("ticket_id", "")
        ticket = active_tickets.get(ticket_id)
        if ticket is None:
            return JSONResponse({"error": "Upload ticket not found or expired"}, status_code=404)

        if ticket.status == "completed":
            return JSONResponse({"error": "Upload ticket already used"}, status_code=409)

        blob_data = await request.body()
        if len(blob_data) != ticket.size_bytes:
            return JSONResponse(
                {
                    "error": (
                        f"Payload size {len(blob_data)} does not match ticket size"
                        f" {ticket.size_bytes}"
                    )
                },
                status_code=400,
            )

        actual_digest = hashlib.sha256(blob_data).hexdigest()
        if actual_digest != ticket.expected_digest:
            return JSONResponse(
                {
                    "error": (
                        f"Payload SHA-256 {actual_digest} does not match expected"
                        f" {ticket.expected_digest}"
                    )
                },
                status_code=422,
            )

        meta = cas_store.put(blob_data, ticket.content_type)
        active_tickets[ticket_id] = UploadTicket(
            ticket_id=ticket.ticket_id,
            expected_digest=ticket.expected_digest,
            content_type=ticket.content_type,
            size_bytes=ticket.size_bytes,
            expires_at=ticket.expires_at,
            status="completed",
        )

        return JSONResponse(
            {
                "status": "stored",
                "uri": meta.uri,
                "digest": meta.digest,
                "size_bytes": meta.size_bytes,
            },
            status_code=201,
        )

    async def chat_completions(request: Request) -> Response:
        """POST /v1/chat/completions: Infer with resolved CAS references or inline base64."""
        try:
            body: object = await request.json()
        except ValueError:
            return JSONResponse({"error": "Malformed JSON request body"}, status_code=400)

        if not isinstance(body, dict):
            return JSONResponse({"error": "Request body must be a JSON object"}, status_code=422)

        body_dict = cast("dict[str, object]", body)
        raw_media_refs = body_dict.get("media_refs")
        if not isinstance(raw_media_refs, list):
            return JSONResponse({"error": "media_refs must be a list"}, status_code=422)

        resolved_blobs: list[BlobMetadata] = []
        for ref in cast("list[object]", raw_media_refs):
            ref_str = str(ref)
            lookup = cas_store.get(ref_str)
            if lookup is None:
                return JSONResponse(
                    {"error": f"Referenced media blob not found: {ref_str}"},
                    status_code=404,
                )
            _, meta = lookup
            resolved_blobs.append(meta)

        raw_inline_media = body_dict.get("inline_media")
        inline_bytes_total = 0
        if isinstance(raw_inline_media, list):
            for item in cast("list[object]", raw_inline_media):
                if isinstance(item, dict):
                    item_dict = cast("dict[str, object]", item)
                    raw_data = item_dict.get("data")
                    if raw_data is not None:
                        try:
                            decoded = base64.b64decode(str(raw_data))
                            inline_bytes_total += len(decoded)
                        except Exception:
                            return JSONResponse(
                                {"error": "Invalid base64 payload"}, status_code=422
                            )

        model_name = str(body_dict.get("model") or "mock-multimodal-v1")
        return JSONResponse(
            {
                "model": model_name,
                "resolved_media_count": len(resolved_blobs),
                "resolved_bytes_total": sum(m.size_bytes for m in resolved_blobs),
                "inline_bytes_total": inline_bytes_total,
                "status": "completed",
            },
            status_code=200,
        )

    async def realtime_stream(websocket: WebSocket) -> None:
        """WebSocket /v1/realtime: Bidirectional streaming with binary frames and barge-in."""
        await websocket.accept(subprotocol="realtime.v1")

        buffered_pcm_chunks: list[bytes] = []
        total_samples_processed = 0

        try:
            while True:
                message = await websocket.receive()
                if message["type"] == "websocket.disconnect":
                    break

                # Handle text frames (JSON control messages: session setup, barge-in, cancel).
                if "text" in message and message["text"] is not None:
                    try:
                        control_obj: object = json.loads(message["text"])
                    except Exception:
                        await websocket.send_json({"error": "Malformed control JSON"})
                        continue

                    if not isinstance(control_obj, dict):
                        await websocket.send_json({"error": "Control frame must be an object"})
                        continue

                    control = cast("dict[str, Any]", control_obj)
                    msg_type = control.get("type")
                    if msg_type == "session.update":
                        modalities_val = control.get("modalities") or ["audio", "text"]
                        await websocket.send_json(
                            {
                                "type": "session.updated",
                                "session_id": "sess_test_123",
                                "modalities": modalities_val,
                            }
                        )
                    elif msg_type in {"barge_in", "response.cancel"}:
                        # Client voice activity detection detected user speech: barge-in.
                        dropped_frames = len(buffered_pcm_chunks)
                        buffered_pcm_chunks.clear()
                        await websocket.send_json(
                            {
                                "type": "response.interrupted",
                                "dropped_frames": dropped_frames,
                                "samples_acknowledged": total_samples_processed,
                            }
                        )
                    elif msg_type == "input_audio_buffer.commit":
                        # Client completed audio turn, triggers model inference response.
                        await websocket.send_json(
                            {
                                "type": "response.created",
                                "total_frames": len(buffered_pcm_chunks),
                            }
                        )
                        # Echo back 1 frame of synthetic PCM response (marked with track header).
                        synthetic_response = bytes([TRACK_AUDIO_PCM]) + bytes(640)
                        await websocket.send_bytes(synthetic_response)
                        await websocket.send_json(
                            {
                                "type": "response.done",
                                "status": "completed",
                            }
                        )

                # Handle binary frames (Multiplexed chunked audio or video frames).
                elif "bytes" in message and message["bytes"] is not None:
                    raw_bytes = cast("bytes", message["bytes"])
                    if len(raw_bytes) == 0:
                        continue

                    track_id = raw_bytes[0]
                    payload = raw_bytes[1:]

                    if track_id == TRACK_AUDIO_PCM:
                        buffered_pcm_chunks.append(payload)
                        # 16-bit mono = 2 bytes per sample.
                        total_samples_processed += len(payload) // 2
                        await websocket.send_json(
                            {
                                "type": "audio.received",
                                "chunk_bytes": len(payload),
                                "total_samples": total_samples_processed,
                            }
                        )
                    elif track_id == TRACK_VIDEO_JPEG:
                        await websocket.send_json(
                            {
                                "type": "video.received",
                                "frame_bytes": len(payload),
                            }
                        )
                    else:
                        await websocket.send_json(
                            {
                                "type": "error",
                                "message": f"Unknown track ID {track_id}",
                            }
                        )

        except WebSocketDisconnect:
            pass

    return Starlette(
        routes=[
            Route("/v1/media/tickets", create_upload_ticket, methods=["POST"]),
            Route("/v1/media/upload/{ticket_id}", upload_media_blob, methods=["PUT"]),
            Route("/v1/chat/completions", chat_completions, methods=["POST"]),
            WebSocketRoute("/v1/realtime", realtime_stream),
        ]
    )
