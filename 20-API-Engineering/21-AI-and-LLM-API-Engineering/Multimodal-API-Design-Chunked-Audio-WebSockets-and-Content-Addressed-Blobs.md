---
type: pattern
track: [sde, distinguished, ai-eng]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc4648.html"
  - "https://www.rfc-editor.org/rfc/rfc6455.html"
  - "https://www.rfc-editor.org/rfc/rfc6920.html"
  - "https://www.rfc-editor.org/rfc/rfc8441.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9530.html"
  - "https://www.rfc-editor.org/rfc/rfc9297.html"
  - "https://github.com/encode/starlette/tree/1.10.0"
  - "https://github.com/pydantic/pydantic/tree/v2.14.3"
  - "https://github.com/encode/uvicorn/tree/0.54.0"
  - "https://www.rfc-editor.org/rfc/rfc9220.html"
  - "https://datatracker.ietf.org/doc/draft-ietf-webtrans-http3/"
  - "https://www.iana.org/assignments/urn-namespaces/urn-namespaces.xhtml"
  - "https://api.osv.dev/v1/vulns/CVE-2023-30798"
  - "https://api.osv.dev/v1/vulns/CVE-2023-46136"
  - "https://api.osv.dev/v1/vulns/CVE-2020-35654"
  - "https://api.osv.dev/v1/vulns/CVE-2022-45198"
  - "https://nginx.org/en/docs/http/ngx_http_core_module.html#client_max_body_size"
  - "https://docs.aws.amazon.com/AmazonS3/latest/userguide/qfacts.html"
  - "https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-presigned-url.html"
  - "https://docs.aws.amazon.com/AmazonS3/latest/userguide/checking-object-integrity.html"
  - "https://developers.openai.com/api/reference/resources/realtime"
  - "https://developers.openai.com/api/docs/guides/realtime-conversations"
  - "https://pmc.ncbi.nlm.nih.gov/articles/PMC2705608/"
  - "https://api-security.owasp.org/editions/2023/en/0x11-t10"
  - "https://github.com/python-pillow/Pillow/blob/main/src/PIL/Image.py"
  - "https://github.com/python/cpython/blob/v3.14.6/Modules/hashlib.h"
  - "https://peps.python.org/pep-0623/"
  - "https://www.justice.gov/usao-wdwa/press-release/file/1188626/dl"
  - "https://docs.aws.amazon.com/AmazonS3/latest/API/API_PutObject.html"
  - "https://docs.vllm.ai/en/latest/design/prefix_caching.html"
---

# Multimodal API Engineering: Content-Addressed Media References vs Base64 JSON Bloat and Bidirectional Audio/Video Streaming

> [!summary] Claim
> Embedding binary media as Base64 strings inside JSON payloads inflates wire payloads by 33.33% and, in CPython 3.14 with `json.loads` plus `base64.b64decode`, pushes peak memory to 5.0x the raw media size (measured, body included); production multimodal architectures decouple media transport into two-phase content-addressed uploads (`urn:cas:sha256:...`) and stream real-time audio/video using raw binary frames over bidirectional WebSockets (RFC 6455) to keep conversational turn-taking latency low.

Part of [AI and LLM API Engineering](README.md) in [API Engineering](../README.md).

## TL;DR

- Transporting images, audio, and video as inline Base64 data strings inflates network payloads by 33.33% and forces JSON deserializers to allocate redundant in-memory copies across Unicode validation, string parsing, and base64 decoding passes.
- High-throughput multimodal inference APIs enforce a two-phase ingestion contract: clients negotiate pre-signed upload tickets keyed by SHA-256 digests (`POST /v1/media/tickets`), stream raw binary payloads directly to object storage, and submit lightweight content-addressed references (`urn:cas:sha256:...`) in the inference request.
- Interactive conversational voice APIs should avoid JSON-wrapped audio chunks; wrapping 20ms of 16 kHz PCM audio in a Base64 JSON frame costs 39.53% framing overhead on the wire and one string allocation, parse, and decode per frame at 50 frames per second.
- Starlette exposes RFC 6455 binary (opcode `0x2`) and text (opcode `0x1`) messages as ASGI `bytes` and `text` events; the lab's application protocol multiplexes raw audio chunks and video keyframes in binary frames behind a 1-byte track header and reserves text frames for session control and barge-in events.
- Retain inline Base64 media only for low-frequency prototyping scripts and isolated CLI utilities where the operational complexity of an object storage gateway exceeds the memory footprint of the payload.

## Mental model

```mermaid
sequenceDiagram
    autonumber
    actor Client as Multimodal Client
    participant Gateway as API Gateway
    participant CAS as Content-Addressed Store (S3/NVMe)
    participant Worker as GPU Inference Worker

    Note over Client,Worker: Phase 1: Content-Addressed Ingestion (Two-Phase Upload)
    Client->>Gateway: POST /v1/media/tickets {"content_digest": "sha-256=30e1...", "size_bytes": 1048576}
    alt Blob Already Cached (Deduplication Hit)
        Gateway-->>Client: 200 OK {"status": "ready", "uri": "urn:cas:sha256:30e1...", "deduplicated": true}
    else Blob Missing (Cache Miss)
        Gateway-->>Client: 201 Created {"status": "upload_required", "upload_url": "/v1/media/upload/tkt_123"}
        Client->>CAS: PUT /v1/media/upload/tkt_123 (Raw Binary Stream, Content-Type: image/jpeg)
        CAS-->>Client: 201 Created {"status": "stored", "uri": "urn:cas:sha256:30e1..."}
    end

    Note over Client,Worker: Phase 2: Lightweight Inference Request
    Client->>Gateway: POST /v1/chat/completions {"media_refs": ["urn:cas:sha256:30e1..."], "prompt": "Analyze"}
    Gateway->>Worker: Dispatch Task {"media_refs": ["urn:cas:sha256:30e1..."]}
    Worker->>CAS: Local Cache / S3 Fetch (SHA-256 Key)
    CAS-->>Worker: Raw Image Tensor Buffers
    Worker-->>Gateway: Inference Response Stream
    Gateway-->>Client: 200 OK {"model": "vision-v1", "response": "..."}

    Note over Client,Worker: Real-Time Bidirectional Streaming (RFC 6455 WebSockets)
    Client->>Gateway: WS Upgrade /v1/realtime (Subprotocol: realtime.v1)
    Gateway-->>Client: 101 Switching Protocols
    Client->>Gateway: Binary Frame [Track 0x01 (Audio) | 640B PCM Chunk (20ms)]
    Client->>Gateway: Binary Frame [Track 0x02 (Video) | 120KB JPEG Keyframe]
    Gateway->>Worker: Stream Audio/Video Tensors
    Worker-->>Gateway: Stream Audio PCM Frames (Track 0x01)
    Gateway-->>Client: Binary Frame [Track 0x01 | 640B Generated PCM]
    Note over Client,Gateway: User Barge-In Interruption
    Client->>Gateway: Text Frame {"type": "barge_in"}
    Gateway->>Worker: Cancel Upstream Generation Task
    Gateway-->>Client: Text Frame {"type": "response.interrupted", "samples_acknowledged": 9600}
```

The diagram illustrates two decoupled multimodal communication topologies.
In the top half, large static media assets (such as high-resolution vision images, multi-page PDFs, or audio files) are ingested through a two-phase content-addressed workflow.
The client pre-computes the SHA-256 digest and queries the gateway for an upload ticket.
If the asset is already in the caller's own index (a prior turn or upload in the same tenant scope), the gateway returns a `200 OK` cache hit without transferring the blob over the network; a dedup hit across tenants would both leak that the content exists and hand out a reference to another tenant's blob (see Security and robustness).
The example digest `30e1...` is the SHA-256 of 1,048,576 zero bytes (`30e14955ebf1352266dc2ff8067e68104607e750abb9d3b36582b8af909fcb58`, computed with `hashlib.sha256(bytes(1048576))`), so digest and size agree.
On a cache miss, the client uploads the raw binary stream directly to the object store or staging gateway, completely bypassing the JSON serialization engine of the inference API.
In the bottom half, interactive voice and video interactions bypass HTTP request-response semantics entirely in favor of a persistent full-duplex WebSocket connection.
Audio PCM chunks (20ms intervals) and video keyframes are multiplexed inside RFC 6455 binary frames using a single-byte track identifier, while JSON text frames are reserved strictly for out-of-band control signals such as session negotiation, user speech barge-in, and generation cancellation.

## How it works

### The Mathematics and Memory Cost of Base64 JSON Serialization

Base64 encoding (RFC 4648 Section 4) translates arbitrary 8-bit octets into a 64-character subset of US-ASCII (`A-Z`, `a-z`, `0-9`, `+`, `/`).
The algorithm takes groups of 24 bits (3 input octets) and partitions them into four 6-bit numbers, mapping each index to its corresponding ASCII glyph.
When the input length `n` is not divisible by 3, the final group is padded with one or two `=` characters.
The resulting wire length is determined by:

$$\text{Wire Length} = 4 \times \left\lceil \frac{n}{3} \right\rceil$$

For every 3 bytes of raw binary media, Base64 emits 4 ASCII characters, resulting in an exact theoretical wire expansion of:

$$\text{Overhead Ratio} = \frac{4 - 3}{3} = \frac{1}{3} \approx 33.333\%$$

While a 33.33% network penalty degrades bandwidth, the larger cost lands in the application process's memory.
When an ASGI application receives an HTTP `POST` request carrying an inline Base64 data string inside a JSON body, memory grows across four phases (B is the raw media size):
1. **Request Body Buffering**: The server (Uvicorn, Hypercorn, Granian) delivers the body as a sequence of ASGI `http.request` chunks; `await request.body()` appends every chunk to a list and then calls `b"".join(chunks)` `(starlette 1.10.0 starlette/requests.py, Request.body)`, so the chunk list and the joined copy (about $1.33 \times B$ each) coexist for an instant.
2. **JSON String Materialization**: `await request.json()` is `json.loads(body)` on that buffer `(starlette 1.10.0 starlette/requests.py, Request.json)`, which materializes the Base64 field as a Python `str` of about $1.33 \times B$.
Since PEP 623 removed the `wstr` field in CPython 3.12, a compact ASCII `str` costs 1 byte per character plus a 40-byte header and a NUL terminator (`sys.getsizeof("") == 41` on CPython 3.14.6).
In the measurement below, the `tracemalloc` peak during `json.loads` alone was twice the final string size (26.67 MiB for a 13.33 MiB string), so the decoder holds a transient copy while it builds the string.
3. **Base64 Decoding Buffer**: Pydantic's `Base64Bytes` decodes in an after-validator that calls `base64.b64decode(data)` `(pydantic 2.14.3 pydantic/types.py, Base64Encoder.decode)`, and the lab's `chat_completions` calls `base64.b64decode` directly; the decoder allocates a new `bytes` object of B bytes.
4. **Retention**: The parsed dictionary keeps the `str` alive next to the decoded `bytes` and the raw body until the handler returns and the references drop.

Measured on an Apple M3 Pro, macOS 27.3 (Darwin 27.3.0, arm64), CPython 3.14.6, for B = 10 MiB of `os.urandom` data wrapped as `{"media_type": "image/jpeg", "data": "<base64>"}` (body 13,981,056 bytes), with `tracemalloc` started after the body was in memory (`uv run --frozen python -I measure.py` from `labs/`, a throwaway script not kept in the lab):

```
+-----------------------------------------------------------------------------------------+
| Peak Memory for a 10 MiB Raw Binary Payload Transferred via Base64 JSON (CPython 3.14.6) |
+-----------------------------------------------------------------------------------------+
| Step                               | Measurement                | Size                  |
+------------------------------------+----------------------------+-----------------------+
| 1. Request body (resident)         | len(body)                  | 13.33 MiB (1.33x)     |
| 2. b"".join of 64 KiB chunks       | tracemalloc peak           | 13.35 MiB             |
| 3. json.loads(body)                | tracemalloc peak           | 26.67 MiB (2.67x)     |
| 4. json.loads + base64.b64decode   | tracemalloc peak           | 36.67 MiB (3.67x)     |
| 5. Live after decode (str + bytes) | tracemalloc current        | 23.33 MiB             |
+------------------------------------+----------------------------+-----------------------+
| Peak including resident body       | 13.33 + 36.67              | 50.00 MiB (5.0x)      |
+------------------------------------+----------------------------+-----------------------+
```

When 50 concurrent requests each carry a 10 MiB image, the process needs about 50 x 50 MiB = 2,500 MiB at peak instead of the 500 MiB of raw media.
Under a Linux cgroup v2 `memory.max` limit, that spike invokes the cgroup OOM killer, which ends a worker with `SIGKILL` (exit status 137 in a shell or container runtime).

### Content-Addressed Storage (CAS) and Two-Phase Ingestion

Production multimodal systems eliminate memory amplification by decoupling media storage from inference orchestration.
Rather than passing bytes through the API gateway, media is addressed immutably by its cryptographic digest.

The lab names blobs by SHA-256 with an application-private URN form:

```text
urn:cas:sha256:<64-hex-characters>
```

`cas` is not a registered URN namespace in the IANA URN Namespaces registry (checked 2026-11), so this string is a private convention, not an RFC 6920 or RFC 9530 format.
The standardized form is the RFC 6920 Named Information URI, whose digest value MUST be base64url without `=` padding (RFC 6920 Section 3); for the SHA-256 of the empty string it is:

```text
ni:///sha-256;47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU
```

RFC 9530 Section 2 carries a digest in the `Content-Digest` header as a Structured Field Dictionary whose value is a Byte Sequence in standard Base64 between colons, for example `Content-Digest: sha-256=:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=:`; the lab's `"sha-256=<hex>"` ticket field borrows the algorithm key but not that syntax.

Ingestion proceeds via a two-phase ticket pattern:

1. **Ticket Reservation (`POST /v1/media/tickets`)**:
The client hashes the local file using SHA-256 and sends the digest, content length, and MIME type in a compact JSON payload:
```json
{
  "content_digest": "sha-256=30e14955ebf1352266dc2ff8067e68104607e750abb9d3b36582b8af909fcb58",
  "size_bytes": 1048576,
  "content_type": "image/jpeg"
}
```
The gateway queries the CAS index.
If the digest exists, the gateway returns `200 OK` with `{"status": "ready", "uri": "urn:cas:sha256:...", "deduplicated": true}`.
Neither the client nor the gateway transmits the media payload, so the media bytes cost nothing on the wire.
If the digest is absent, the gateway generates an upload ticket ID and returns `201 Created` with an ephemeral upload URL or an S3/GCS pre-signed `PUT` URL.
The lab's index is global and has no tenant concept, so its `200 OK` hit hands a reference to anyone who knows the digest; production indexes must be scoped per tenant (see Security and robustness).

2. **Direct Binary Upload (`PUT /v1/media/upload/{ticket_id}`)**:
The client uploads raw binary data directly using HTTP `PUT` with `Content-Type: image/jpeg`.
A production gateway or storage proxy streams the chunks (`async for chunk in request.stream()`) into object storage while feeding each one to an incremental `hashlib.sha256().update()`; the lab buffers the whole body with `await request.body()` and hashes it once.
In the lab, a body whose length differs from the ticket is rejected with `400 Bad Request` and a same-length body whose SHA-256 differs with `422 Unprocessable Content` (RFC 9110 Section 15.5.21); nothing is written to the store in either case.

3. **Inference Execution (`POST /v1/chat/completions`)**:
The client submits its prompt referencing the canonical URN:
```json
{
  "model": "gpt-4o",
  "messages": [
    {
      "role": "user",
      "content": [
        {"type": "text", "text": "Extract table values."},
        {"type": "media_ref", "uri": "urn:cas:sha256:30e14955ebf1352266dc2ff8067e68104607e750abb9d3b36582b8af909fcb58"}
      ]
    }
  ]
}
```
The request body measures 228 bytes as `json.dumps` default output (215 bytes compact, 344 bytes with `indent=2`).
The inference worker fetches the blob by digest from a local NVMe cache or a co-located object store endpoint, so the media bytes never pass through the API gateway's memory.

### Bidirectional Real-Time Audio and Video Streaming (RFC 6455)

Conversational agents compete with human turn-taking, where Stivers et al. (PNAS 2009) measured a cross-linguistic modal gap between turns of 0 ms and a median of +100 ms across ten languages, so every added transport delay is audible.
Streaming audio in discrete HTTP `POST` requests is unviable due to TCP and TLS handshake overhead, HTTP header repetition, and lack of full-duplex backchannel signaling.

The standard transport for real-time multimodal interaction is RFC 6455 ("The WebSocket Protocol").
An established WebSocket connection provides framed, full-duplex communication over a single long-lived TCP socket.

```text
 0                   1                   2                   3
 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1
+-+-+-+-+-------+-+-------------+-------------------------------+
|F|R|R|R| opcode|M| Payload len |    Extended payload length    |
|I|S|S|S|  (4)  |A|     (7)     |             (16/64)           |
|N|V|V|V|       |S|             |   (if payload len==126/127)   |
| |1|2|3|       |K|             |                               |
+-+-+-+-+-------+-+-------------+ - - - - - - - - - - - - - - - +
|     Extended payload length continued, if payload len == 127  |
+ - - - - - - - - - - - - - - - +-------------------------------+
|                               |Masking-key, if MASK set to 1  |
+-------------------------------+-------------------------------+
| Masking-key (continued)       |          Payload Data         |
+-------------------------------- - - - - - - - - - - - - - - - +
:                     Payload Data continued ...                :
+ - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - +
|                     Payload Data continued ...                |
+---------------------------------------------------------------+
```

The RFC 6455 Section 5.2 opcode table defines two frame categories (detailed in Sections 5.6 and 5.5):
- **Data Frames**: Identified by opcodes `0x1` (Text frame, UTF-8 encoded) and `0x2` (Binary frame, arbitrary octets).
- **Control Frames**: Identified by opcodes `0x8` (Connection Close), `0x9` (Ping), and `0xA` (Pong).
Per Section 5.5, "All control frames MUST have a payload length of 125 bytes or less and MUST NOT be fragmented."

RFC 6455 Sections 5.1 and 5.3 require that every frame sent from client to server has the `MASK` bit set to 1 and carries a 32-bit masking key.
The server unmasks each byte $i$ of the payload using:

$$j = i \pmod 4$$

$$\text{transformed-octet}_i = \text{original-octet}_i \oplus \text{masking-key-octet}_j$$

Section 5.1 states that "A server MUST NOT mask any frames that it sends to the client."
In Starlette, `send_bytes(data)` is a one-line wrapper that sends the ASGI event `{"type": "websocket.send", "bytes": data}` `(starlette 1.10.0 starlette/websockets.py, WebSocket.send_bytes)`, and `receive_bytes()` awaits `receive()`, raises `WebSocketDisconnect` on a disconnect event, and returns `message["bytes"]` `(starlette 1.10.0 starlette/websockets.py, WebSocket.receive_bytes)`.
The ASGI server turns those events into RFC 6455 frames; with `--ws wsproto` that happens in `(uvicorn 0.54.0 uvicorn/protocols/websockets/wsproto_impl.py, WSProtocol.send)`, but Uvicorn's default `--ws auto` picks `WebSocketsSansIOProtocol` whenever the `websockets` package is importable and falls back to `wsproto` only otherwise `(uvicorn 0.54.0 uvicorn/protocols/websockets/auto.py, AutoWebSocketsProtocol)`.
Starlette's `send_json` serializes with `separators=(",", ":")` `(starlette 1.10.0 starlette/websockets.py, WebSocket.send_json)`, so its frames are 3 bytes shorter than the `json.dumps` default output used in the arithmetic below.

### Audio Chunk Framing: Raw PCM vs Base64 JSON Envelopes

Conversational voice models commonly use linear PCM audio at 16,000 Hz or 24,000 Hz with 16-bit signed integer samples in mono (the OpenAI Realtime API defaults to 16-bit 24 kHz mono PCM, as of 2026-11); the lab and the arithmetic below use 16 kHz:
- Sampling rate: 16,000 samples/sec
- Bit depth: 16 bits (2 bytes/sample)
- Bandwidth: $16,000 \times 2 = 32,000 \text{ bytes/sec}$
- Typical chunk duration: 20ms to 40ms, trading per-chunk latency against per-frame syscall and framing overhead (a design convention, not a standard).

At 20ms intervals, each audio frame contains:

$$\text{Frame Size} = 32,000 \text{ bytes/sec} \times 0.020 \text{ sec} = 640 \text{ bytes}$$

If an API wraps each 20ms chunk inside a JSON text frame (`opcode 0x1`):
```json
{"type": "audio", "data": "<base64>"}
```
The 640 raw bytes expand to 856 Base64 characters (854 data characters plus 2 padding `=` characters, because 640 = 3 x 213 + 1).
The surrounding JSON envelope `{"type": "audio", "data": "..."}` adds 29 bytes with `json.dumps` default separators.
The total text frame measures 885 bytes (measured with `len(json.dumps(...).encode())` on CPython 3.14.6).
The client-to-server WebSocket header (2 base bytes with FIN, opcode `0x1`, MASK, and payload length 126, then a 2-byte extended length and a 4-byte masking key) consumes 8 bytes.
The resulting frame requires 893 wire bytes.

$$\text{Framing Overhead} = \frac{893 - 640}{640} = 39.53\%$$

With the OpenAI Realtime client event shape `{"type": "input_audio_buffer.append", "audio": "<base64>"}` the envelope is 50 bytes (measured, default separators), so the frame is 856 + 50 + 8 = 914 wire bytes and the overhead is 42.81%.
At 50 frames per second, each side encodes or parses 3,000 JSON text frames per minute per direction.
In contrast, a binary protocol multiplexes media using raw RFC 6455 binary frames (`opcode 0x2`).
A 1-byte track header (`0x01` for audio PCM, `0x02` for video JPEG) prefixes the raw 640 bytes.
The total payload is 641 bytes.
With the 8-byte WebSocket frame header, the total wire size is 649 bytes.

$$\text{Binary Framing Overhead} = \frac{649 - 640}{640} = 1.41\%$$

Binary framing cuts protocol overhead from about 40% to 1.41% and removes the per-frame Base64 encode, JSON parse, and string allocation; TCP/IP and TLS record overhead are excluded from both figures.

### Multiplexing, Turn-Taking, and Barge-In Mechanics

A full-duplex conversational session multiplexes control and media channels over the same WebSocket:
1. **Control Channel (`opcode 0x1` Text)**: Carries session initialization (`session.update`), tools and function call definitions, transcription deltas, and turn-taking events.
2. **Media Channel (`opcode 0x2` Binary)**: Carries chunked audio frames (Track `0x01`) and periodic video keyframes (Track `0x02`).

During interactive speech, the server synthesizes model audio and streams PCM chunks back to the client.
If the human speaker begins talking while the model is responding, client-side Voice Activity Detection (VAD) triggers an immediate interruption.
The turn-taking protocol must execute three synchronized actions:
1. **Barge-In Signal**: The client immediately sends a text frame on the same connection: `{"type": "barge_in"}` or `{"type": "response.cancel"}` (`response.cancel` is also the OpenAI Realtime client event name, as of 2026-11).
2. **Buffer Flush**: The API gateway drains and clears its downstream audio transmit queue, dropping all unsent PCM frames; audio already handed to TCP or to the client's playback buffer still has to be stopped client-side.
3. **Upstream Cancellation**: The gateway propagates an abort signal to the GPU worker, halting autoregressive token generation and neural text-to-speech rendering ([[Propagating-Client-Disconnects-to-Cancel-Upstream-GPU-Inference]]).
In this note's protocol the server acknowledges with a `response.interrupted` event; that name is the lab's own, not an OpenAI event.
The OpenAI Realtime API instead has the client send `conversation.item.truncate` with `audio_end_ms`, the playback position it actually reached, so the server removes the unplayed portion of the assistant turn from the conversation (as of 2026-11).
The lab is a simplified single-task model: its `barge_in` handler clears the buffered inbound PCM chunks and reports `dropped_frames` and `samples_acknowledged` as counts of received client audio, not a transmit queue or a playback offset.

## Numbers and limits

The following metrics contrast wire size, memory amplification, and framing overhead between inline Base64 media, Content-Addressed Storage references, and bidirectional binary streaming.
Every measured row was re-run by the verifier on an Apple M3 Pro, macOS 27.3 (Darwin 27.3.0, arm64), CPython 3.14.6 from uv, with `uv run --frozen python -I measure.py` from `labs/` calling the lab's `compute_wire_overhead` and the standard library (2026-11-26).

| Metric / Parameter | Value | Unit | Specification / Verification Source |
|:---|:---|:---|:---|
| Base64 Theoretical Wire Expansion | 1.3333... (+33.33%) | Ratio | RFC 4648 Section 4 |
| Base64 Padding Character | `=` | Glyph | RFC 4648 Section 4 |
| Lab Measured Wire Expansion (120 KiB payload) | 1.3333 | Ratio | Measured via `compute_wire_overhead` in lab |
| Lab Measured Base64 ASCII String Length | 163,840 | Bytes | 120 KiB (122,880 B) raw expands to 160 KiB ASCII |
| Inline Base64 JSON Payload Size | 163,880 | Bytes | `json.dumps({"media_type": ..., "data": ...})` measured in lab |
| Content-Addressed Reference JSON Size | 124 | Bytes | `json.dumps({"media_type": ..., "media_ref": "urn:cas:..."})` measured in lab |
| Wire Payload Reduction with CAS Reference | 99.92% | Percentage | Measured in lab (`(163880 - 124) / 163880`) |
| Parser Peak Memory, `json.loads` (10 MiB raw) | 2.67x | Multiplier of raw size | `tracemalloc` peak above the resident body |
| Parser Peak Memory, `json.loads` + `b64decode` | 3.67x (5.0x with body) | Multiplier of raw size | `tracemalloc` peak; body adds 1.33x |
| Compact ASCII `str` Header | 40 + 1 NUL | Bytes | `sys.getsizeof("") == 41`, CPython 3.14.6 |
| Standard Voice Audio Sampling Rate | 16,000 | Hz | 16-bit linear PCM mono standard |
| Raw Audio Bitrate (16kHz, 16-bit, Mono) | 32,000 | Bytes/sec | $16,000 \times 2 \text{ bytes}$ |
| 20ms Audio Frame Raw Payload | 640 | Bytes | $32,000 \times 0.020$ |
| 40ms Audio Frame Raw Payload | 1,280 | Bytes | $32,000 \times 0.040$ |
| 20ms Audio Frame in Base64 JSON Wire Size | 893 to 914 | Bytes | 856 B Base64 + 29 to 50 B JSON envelope + 8 B WS header, measured |
| 20ms Audio Base64 JSON Framing Overhead | 39.53% to 42.81% | Percentage | $(893 - 640) / 640$ and $(914 - 640) / 640$ |
| 20ms Audio Multiplexed Binary Frame Wire Size | 649 | Bytes | 1B Track + 640B PCM + 8B WS Header |
| 20ms Audio Binary Framing Overhead | 1.41% | Percentage | $(649 - 640) / 640 = 1.40625\%$ |
| Audio Packet Frequency (20ms frames) | 50 | Packets/sec | Continuous streaming rate |
| RFC 6455 Control Frame Payload Limit | 125 | Octets | RFC 6455 Section 5.5 |
| RFC 6455 Client Masking Key Length | 4 | Octets | RFC 6455 Section 5.3 |
| AWS S3 Minimum Multipart Part Size | 5 MiB (5,242,880), last part exempt; max 10,000 parts | Bytes | AWS S3 quick facts `(as of 2026-11)` |
| Nginx `client_max_body_size` Default | 1 | Megabyte | nginx `ngx_http_core_module` docs; exceeding it returns `413` `(as of 2026-11)` |
| Pillow `Image.MAX_IMAGE_PIXELS` Default | 89,478,485 | Pixels | `int(1024 * 1024 * 1024 // 4 // 3)`; `DecompressionBombError` above 2x (Pillow `src/PIL/Image.py`, main, as of 2026-11) |
| S3 Pre-Signed URL Maximum Expiry (SigV4) | 7 | Days | AWS S3 user guide, using presigned URLs `(as of 2026-11)` |

## Portability

The table below catalogs compatibility, performance characteristics, and implementation support across CPython versions, ASGI servers, and transport protocols.
Only the CPython 3.14.6 row was executed by the verifier (lab checks paused, 2026-11-11); the lab drives the app in-process through `httpx.ASGITransport` and Starlette's `TestClient`, so no row below exercised a real ASGI server or network transport.
Rows marked "Not re-run" carry the drafter's report or a source-code fact, not a verified test result.

| Runtime / Component | Version / Target | CAS Ticket Ingestion | RFC 6455 Binary WS | Multi-Frame Audio Pacing | Portability & Conformance Notes |
|:---|:---|:---|:---|:---|:---|
| CPython | `3.12.16` | Not run | Not run | Not run | Not executed for the `3.12.16` pin (lab matrix paused 2026-11-11); the drafter's own run was on `3.12.13`, a different patch release, and is not claimed here. |
| CPython | `3.13.18` | Not run | Not run | Not run | Not executed (lab matrix paused 2026-11-11); the drafter reported 7 passed, which this note does not rely on. |
| CPython | `3.14.6` | Pass | Pass (in-process `TestClient`) | Pass | Workspace default interpreter; 7 passed in 0.21s (verifier run, Darwin 27.3.0 arm64). |
| CPython | `3.15.2` | Not run | Not run | Not run | Not executed (lab matrix paused 2026-11-11); the drafter saw a `3.15.0b3` pre-release collection failure in the `hypothesis._native` extension, which says nothing about `3.15.2`. |
| CPython Free-Threaded | `3.15.2t` | Not run | Not run | Not run | Not executed (lab matrix paused 2026-11-11); `hashlib` already releases the GIL for inputs of 2048 bytes or more on default builds (`HASHLIB_GIL_MINSIZE 2048`, CPython v3.14.6 `Modules/hashlib.h`). |
| Starlette | `1.10.0` | Pass | Pass | Pass | Read in `starlette/websockets.py`: `receive_bytes()`, `send_bytes()`, compact `send_json()`. |
| Pydantic | `2.14.3` | N/A | N/A | N/A | Read in `pydantic/types.py`: `Base64Bytes` decodes eagerly via `base64.b64decode` in an after-validator; the lab does not use Pydantic. |
| Uvicorn | `0.54.0` | Not run | Not run | Not run | HTTP/1.1 only; `--ws auto` prefers `websockets` (sans-I/O) over `wsproto` (`uvicorn/protocols/websockets/auto.py`). |
| Hypercorn | `0.18.0` | Not run | Not run | Not run | Advertises `ENABLE_CONNECT_PROTOCOL = 1` in HTTP/2 SETTINGS for RFC 8441 (`hypercorn/protocol/h2.py`); HTTP/3 needs the `aioquic` extra. |
| Granian | `2.8.7` | Not run | Not run | Not run | Rust-based ASGI/RSGI server with WebSocket support; not exercised by this lab. |
| Transport Protocol | HTTP/1.1 | Pass (in-process) | Pass (RFC 6455 Upgrade) | Limited | One TCP connection per WebSocket; TCP head-of-line blocking applies. |
| Transport Protocol | HTTP/2 | Spec | Spec (RFC 8441) | Limited | RFC 8441 Extended `CONNECT` runs a WebSocket on one HTTP/2 stream; still TCP head-of-line blocking. |
| Transport Protocol | HTTP/3 over QUIC | Spec | Spec (RFC 9220) | Better | RFC 9220 runs WebSockets over HTTP/3; WebTransport over HTTP/3 (independent streams plus RFC 9297 HTTP Datagrams) is still an Internet-Draft, `draft-ietf-webtrans-http3-17` (as of 2026-11). |

## Worked example

The implementation links below demonstrate an ASGI Starlette service providing two-phase content-addressed media ingestion, wire bloat metrics calculation, audio chunk slicing, and full-duplex WebSocket streaming with barge-in support:

- Implementation: [multimodal_media_transfer.py](../labs/src/api_labs/f21_ai_and_llm_api_engineering/multimodal_media_transfer.py)
- Verification test: [test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py](../labs/tests/f21_ai_and_llm_api_engineering/test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py)

```python
# Simplified excerpt from labs/src/api_labs/f21_ai_and_llm_api_engineering/multimodal_media_transfer.py

TRACK_AUDIO_PCM: Final[int] = 0x01
TRACK_VIDEO_JPEG: Final[int] = 0x02


def compute_wire_overhead(raw_data: bytes) -> WireOverheadMetrics:
    """Compute exact wire byte overhead of Base64 encoding vs content-addressed URI."""
    raw_len = len(raw_data)
    b64_str = base64.b64encode(raw_data).decode("ascii")
    b64_len = len(b64_str)
    expansion_ratio = b64_len / raw_len if raw_len > 0 else 1.0

    digest = hashlib.sha256(raw_data).hexdigest()
    cas_uri = f"urn:cas:sha256:{digest}"

    json_b64 = json.dumps({"media_type": "image/jpeg", "data": b64_str}).encode("utf-8")
    json_cas = json.dumps({"media_type": "image/jpeg", "media_ref": cas_uri}).encode("utf-8")

    return WireOverheadMetrics(
        raw_bytes_len=raw_len,
        base64_ascii_len=b64_len,
        base64_expansion_ratio=expansion_ratio,
        json_base64_wire_bytes=len(json_b64),
        json_cas_ref_wire_bytes=len(json_cas),
        wire_size_reduction_ratio=(len(json_b64) - len(json_cas)) / len(json_b64),
    )


async def realtime_stream(websocket: WebSocket) -> None:
    """WebSocket /v1/realtime: Full-duplex streaming with binary frames and barge-in."""
    await websocket.accept(subprotocol="realtime.v1")
    buffered_pcm_chunks: list[bytes] = []
    total_samples_processed = 0

    try:
        while True:
            message = await websocket.receive()
            if message["type"] == "websocket.disconnect":
                break

            if "text" in message and message["text"] is not None:
                control = json.loads(message["text"])
                msg_type = control.get("type")

                if msg_type in {"barge_in", "response.cancel"}:
                    dropped_frames = len(buffered_pcm_chunks)
                    buffered_pcm_chunks.clear()
                    await websocket.send_json(
                        {
                            "type": "response.interrupted",
                            "dropped_frames": dropped_frames,
                            "samples_acknowledged": total_samples_processed,
                        }
                    )
            elif "bytes" in message and message["bytes"] is not None:
                raw_bytes = message["bytes"]
                track_id, payload = raw_bytes[0], raw_bytes[1:]

                if track_id == TRACK_AUDIO_PCM:
                    buffered_pcm_chunks.append(payload)
                    total_samples_processed += len(payload) // 2
                    await websocket.send_json(
                        {"type": "audio.received", "chunk_bytes": len(payload)}
                    )
    except WebSocketDisconnect:
        pass
```

The lab suite validates ticket generation, payload integrity verification, deduplication caching, audio slicing, and WebSocket barge-in handling.
The excerpt omits the lab's malformed-control-frame handling, the `session.update` and `input_audio_buffer.commit` branches, and the video and unknown-track branches.
The handler is one receive loop with no concurrent sender task, so it models the framing and the control protocol, not true full-duplex playback.
The output below was captured by the verifier on an Apple M3 Pro, Darwin 27.3.0 arm64, under CPython 3.14.6 (2026-11-26):

```text
$ cd labs && uv run --frozen pytest tests/f21_ai_and_llm_api_engineering/test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py -v -p no:cacheprovider
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Multimodal-API-Design-Chunked-Audio-WebSockets-and-Content-Addressed-Blobs/verify/labs/.venv/bin/python
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Multimodal-API-Design-Chunked-Audio-WebSockets-and-Content-Addressed-Blobs/verify/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 7 items

tests/f21_ai_and_llm_api_engineering/test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py::test_wire_overhead_computation_proves_base64_bloat_and_cas_savings PASSED [ 14%]
tests/f21_ai_and_llm_api_engineering/test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py::test_content_addressed_store_deduplicates_identical_payloads PASSED [ 28%]
tests/f21_ai_and_llm_api_engineering/test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py::test_chunk_pcm_audio_slices_exact_frame_boundaries PASSED [ 42%]
tests/f21_ai_and_llm_api_engineering/test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py::test_two_phase_upload_ticket_and_cas_ingestion PASSED [ 57%]
tests/f21_ai_and_llm_api_engineering/test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py::test_upload_ticket_rejects_corrupted_payload_digest_or_size PASSED [ 71%]
tests/f21_ai_and_llm_api_engineering/test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py::test_chat_completions_resolves_cas_references_and_reports_missing PASSED [ 85%]
tests/f21_ai_and_llm_api_engineering/test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py::test_websocket_realtime_bidirectional_audio_streaming_and_barge_in PASSED [100%]

============================== 7 passed in 0.21s ===============================
```

## Pitfalls

> [!warning] Base64 JSON Gateway OOM Crash Under Concurrency
> - **Trigger**: Allowing clients to embed high-resolution images (>10 MB) or scanned PDF documents as inline Base64 data strings in `/v1/chat/completions` JSON requests without body size gating; Starlette's `Request.body()` has no size cap of its own, and the same unbounded-buffering class appears in CVE-2023-30798 (Starlette before 0.25.0: unlimited multipart fields or files cause excessive memory usage) and CVE-2023-46136 (Werkzeug before 2.3.8 and 3.0.1: a multipart part starting with CR or LF grows an internal buffer chunk by chunk).
> - **Symptom**: During traffic spikes, worker processes are killed by the kernel or cgroup OOM killer (`SIGKILL`, exit status 137 in a container runtime).
> Upstream load balancers return `502 Bad Gateway` and `504 Gateway Timeout` errors as workers crash and restart.
> - **Fix**: Enforce a strict size limit (e.g. 256 KB) on JSON request bodies at the edge proxy (nginx `client_max_body_size`, default `1m`, answers `413 Content Too Large`; Envoy has an equivalent buffer limit).
> Require all media exceeding 256 KB to ingest via the two-phase content-addressed upload ticket endpoint (`POST /v1/media/tickets`).

> [!warning] Audio Bufferbloat from Multiplexing Video Over TCP WebSockets
> - **Trigger**: Multiplexing 150 KB JPEG video frames and 640-byte audio PCM frames over a single TCP WebSocket stream without application-level pacing or bounded queues; a 150 KB frame occupies a 1 Mbit/s uplink for about 1.2 seconds, and every audio frame queued behind it waits that long.
> - **Symptom**: Audio playback latency jumps by the serialization time of each video frame (seconds on a slow uplink) whenever a video frame is transmitted.
> The client-side jitter buffer starves, causing severe acoustic stuttering and degraded conversational interactivity.
> - **Fix**: Decouple audio and video framing into separate prioritized queues.
> Implement a drop-oldest policy on video frames so that stale camera frames are discarded if the socket is congested; `asyncio.Queue(maxsize=1)` alone does not do this (`put` waits and `put_nowait` raises `QueueFull`), so the producer must `get_nowait()` the stale frame before `put_nowait()` the new one.
> Audio frames still share one TCP byte stream, so an application queue bounds but cannot remove the delay of a video frame already written to the socket; split large frames or move video to its own connection.

> [!warning] Acoustic Ghosting and Desynchronization on Client Barge-In
> - **Trigger**: User starts speaking while the model is playing audio, but the server does not immediately clear its internal transmit buffers upon receiving the barge-in signal (the OpenAI Realtime API addresses the transcript side with `response.cancel` and `conversation.item.truncate` carrying `audio_end_ms`, as of 2026-11).
> - **Symptom**: The client speaker continues playing audio for 1 to 2 seconds after the user begins speaking.
> The conversational model transcribes the user's new utterance alongside its own trailing synthesized speech, hallucinating conversational loops.
> - **Fix**: Treat the `barge_in` control frame as a synchronous barrier.
> The gateway must flush its downstream output queue in the same step that marks the response cancelled, issue a cancellation token to the GPU TTS worker, and record the playback position the client reports (in this note's protocol, a `response.interrupted` frame).

> [!warning] Insecure Direct CAS Object Reference and Cache Poisoning
> - **Trigger**: Accepting client-asserted SHA-256 digests in ticket requests without verifying the computed hash of the actual uploaded binary stream, or answering a dedup hit for any caller who knows a digest (OWASP API1:2023 Broken Object Level Authorization).
> RFC 9530 does not require verification ("A recipient MAY ignore any or all digests", Section 2), so the obligation is the application's.
> - **Symptom**: A malicious client reserves a ticket for a known document's SHA-256 digest but uploads corrupted or poisoned bytes.
> Subsequent inference requests referencing that digest load the poisoned blob from the shared CAS cache; separately, a global dedup index lets a caller who guesses or learns a digest reference another tenant's document.
> - **Fix**: Compute the SHA-256 digest over the raw uploaded byte stream in flight, as the lab's `upload_media_blob` does before `cas_store.put` (the lab test `test_upload_ticket_rejects_corrupted_payload_digest_or_size` proves the `422`).
> Validate that the calculated digest strictly matches the ticket reservation before committing the blob, and scope the index per tenant so a dedup hit only resolves blobs the caller already owns.

## Security and robustness

### Input Validation and Media Decompression Bombs

Multimodal APIs are vulnerable to resource exhaustion through image and archive decompression bombs (for example CVE-2022-45198: Pillow before 9.2.0 mishandled highly compressed GIF data, a data-amplification bug); image decoders are also a memory-safety surface (CVE-2020-35654: a heap-based buffer overflow in Pillow's TIFF decoder before 8.1.0).
An attacker uploads a highly compressed image of a few kilobytes whose header declares an uncompressed raster of $50,000 \times 50,000$ pixels.
When the downstream inference worker invokes PIL or OpenCV to convert the image into a PyTorch tensor, memory allocation explodes:

$$\text{Decompressed Size} = 50,000 \times 50,000 \times 3 \text{ bytes (RGB)} = 7.5 \text{ Gigabytes}$$

To mitigate decompression attacks:
- Reject images whose header dimensions exceed pre-configured limits (e.g., maximum width <= 4,096 and maximum height <= 4,096) before decoding; `Image.open` reads only the header, and Pillow's `_decompression_bomb_check` warns above `Image.MAX_IMAGE_PIXELS` (default 89,478,485 pixels) and raises `DecompressionBombError` above twice that, so lower `MAX_IMAGE_PIXELS` to your own limit (16,777,216 for 4,096 x 4,096) rather than relying on the default.
- Enforce strict memory limits inside containerized image pre-processing sidecars using Linux cgroup limits (`memory.max`).
- Validate image magic bytes at the gateway; do not rely on client-supplied `Content-Type` headers.

### Server-Side Request Forgery (SSRF) Defense

Many naive multimodal implementations allow clients to provide external image URLs:
```json
{"type": "image_url", "url": "http://169.254.169.254/latest/meta-data/"}
```
If the backend server fetches this URL directly, attackers can exfiltrate cloud instance metadata, IAM tokens, or internal cluster secrets (OWASP API7:2023 Server Side Request Forgery).
A related primary source is the DOJ criminal complaint for the 2019 Capital One intrusion (*United States v. Thompson*, W.D. Wash. No. MJ19-344, filed 2019-07-29, paragraphs 10 and 11).
It says "a firewall misconfiguration permitted commands to reach and be executed by that server", and that the first command obtained security credentials for a role that granted access to the storage buckets.
The complaint does not use the term SSRF or name the metadata endpoint, so this note cites it for the credential-theft mechanism only.

Production defenses require:
1. **Mandatory Ticket Ingestion**: Disallow arbitrary public URLs inside core inference payloads.
Force external assets to ingest through a dedicated egress gateway.
2. **Private IP Blocklisting and DNS Rebinding Protection**: The egress gateway must resolve DNS hostnames and explicitly block private IP ranges (RFC 1918 `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), loopback (`127.0.0.0/8`), link-local (`169.254.0.0/16`), and shared address space (`100.64.0.0/10`, RFC 6598), plus the IPv6 equivalents (`::1`, `fc00::/7`, `fe80::/10`) and IPv4-mapped IPv6 addresses (`::ffff:0:0/96`).
3. **Pinning Resolved IP Addresses**: The HTTP client must connect to the validated IP address (sending the original `Host` header and TLS SNI) rather than re-resolving the hostname, closing DNS rebinding race windows, and must re-validate every redirect target.

### Object Store Authorization and Pre-Signed URL Scope

When delegating media uploads directly to S3 or GCS, pre-signed URLs must be restricted:
- **Time-Bounded Expiry**: Set pre-signed URL lifetimes short, for example 900 seconds (15 minutes) to 3600 seconds (1 hour); S3 accepts up to 7 days for SigV4 URLs signed with IAM user credentials, so the short window is a policy choice (as of 2026-11).
- **Size and Checksum Locking**: S3 `PutObject` accepts an `x-amz-checksum-sha256` request header carrying the Base64-encoded (not hex) 256-bit SHA-256 digest of the object, and fails the request with `BadDigest` when a supplied checksum value does not match the algorithm named in `x-amz-sdk-checksum-algorithm` (AWS S3 API reference, PutObject, as of 2026-11).
  Convert the ticket's hex digest to Base64 before signing it, and have the ticket service sign `Content-Length` and the checksum header so the client cannot upload different bytes under the same URL; this note did not read the AWS rules for which headers a pre-signed URL can bind, so verify that against the SigV4 documentation before relying on it.
  For browser form uploads, S3 and GCS both offer a signed POST policy; this note did not confirm the size-limit condition syntax against a primary page, so it is not specified here.
- **Tenant Key Namespace Isolation**: Store blobs under partitioned prefix namespaces (`/tenants/{tenant_id}/cas/{sha256}`) or enforce cryptographic multi-tenant object isolation in metadata indices to prevent cross-tenant enumeration.

## The principal's view

A Distinguished Engineer views media handling not as a serialization format debate, but as an architectural boundary separating the API control plane from the storage data plane.

Embedding Base64 media inside JSON API payloads is an anti-pattern born of convenience in early prototyping libraries.
It conflates control plane orchestration (prompt templates, token sampling parameters, tool execution contracts) with bulk data plane transfer.
Routing multi-megabyte binary payloads through JSON API gateways forces stateless web services to absorb heavy memory allocations and CPU-intensive serialization cycles, driving up compute costs and degrading cluster elasticity.

The architectural decision framework:
1. **Batch and Turn-Based Vision/Audio**: Mandate a strict two-phase content-addressed storage architecture.
The API gateway negotiates metadata tickets and returns pre-signed object store URLs.
The data plane moves directly between client and S3/GCS or an NVMe-backed edge caching proxy.
The inference gateway processes only lightweight cryptographic references (`urn:cas:sha256:...`).
This architecture delivers deduplication within a tenant scope, enables multi-turn prompt caching keyed by digest across that tenant's sessions, and removes media bytes from gateway memory.
2. **Interactive Conversational Streaming**: Abandon HTTP request-response semantics entirely.
Deploy dedicated WebSocket gateways terminating RFC 6455 connections.
Multiplex raw binary PCM audio frames and video frames using 1-byte track headers, preserving JSON text framing solely for control and barge-in events.
3. **The Protocol Horizon (WebTransport over HTTP/3)**: For next-generation low-latency multimodal interfaces, plan a path from WebSockets (RFC 6455) to WebTransport over HTTP/3 (`draft-ietf-webtrans-http3`, still an Internet-Draft at revision 17 as of 2026-11, using RFC 9297 HTTP Datagrams for its unreliable path).
WebSockets run over a single TCP stream, making them inherently vulnerable to head-of-line blocking when a lost TCP segment halts audio playback while video packets queue behind it; RFC 9220 WebSockets over HTTP/3 removes cross-request blocking but keeps one ordered stream per WebSocket.
WebTransport provides independent streams: audio can run on its own reliable stream, video keyframes on separate streams, and loss-tolerant telemetry over unreliable datagrams, so a lost video packet does not stall audio; the trade-off is a draft protocol, UDP blocking on some networks, and a WebSocket fallback you must keep.

## Interview questions

> [!question] L5: Why does Base64 encoding expand binary data by exactly 33.33%, and why is its memory footprint in JSON parsers significantly worse?
>
> > [!success]- Answer
> > Base64 encoding translates 24 bits (3 octets) of binary data into four 6-bit characters from an ASCII subset.
> > The output wire length is $4 \times \lceil n / 3 \rceil$, which expands the raw payload size by $(4 - 3) / 3 = 33.333\%$.
> > Inside JSON parsers, memory amplification is much worse because the incoming HTTP body must first be buffered as raw bytes in memory.
> > Next, the parser allocates a Python `str` (or internal AST node) to validate and represent the Base64 ASCII string.
> > Finally, the base64 decoding function allocates a new byte array to store the decoded binary result; measured on CPython 3.14.6 for 10 MiB of raw data, the `tracemalloc` peak of `json.loads` plus `base64.b64decode` was 3.67x the raw size, or 5.0x counting the resident request body.
> >
> > Follow-up: How does Python 3.12+'s compact string representation affect the memory allocated for the Base64 string compared to older CPython versions?

> [!question] L6: Walk through the two-phase content-addressed media ingestion pattern and explain how it achieves deduplication.
>
> > [!success]- Answer
> > In phase one, the client hashes the media file locally using SHA-256 and calls `POST /v1/media/tickets` with the digest, content length, and MIME type.
> > The gateway checks its content-addressed index for the hash; if the blob is already present, it returns `200 OK` with the canonical URN, completely skipping the upload.
> > If the blob is absent, the gateway returns `201 Created` with a pre-signed S3/GCS URL or an ephemeral upload URL.
> > In phase two, the client streams raw binary bytes directly to the storage target, and the server (not the client) recomputes the digest and rejects a mismatch before committing the blob.
> > Subsequent inference calls pass only the lightweight `urn:cas:sha256:...` reference, allowing the GPU worker to load the blob from co-located cache while bypassing gateway serialization.
> >
> > Follow-up: What prevents a malicious tenant from claiming a ticket for a hash they do not possess to inspect someone else's document?

> [!question] L6: Predict the output and calculate memory differences in this Base64 vs Binary streaming snippet.
>
> ```python
> raw_audio = bytes(640)  # 20ms of 16kHz 16-bit mono PCM
> b64_text = base64.b64encode(raw_audio).decode("ascii")
> json_frame = json.dumps({"type": "audio", "data": b64_text}).encode("utf-8")
> binary_frame = bytes([0x01]) + raw_audio
> print(len(json_frame), len(binary_frame))
> ```
>
> > [!success]- Answer
> > The print statement outputs `885 641`.
> > Raw audio is 640 bytes, which produces $4 \times \lceil 640 / 3 \rceil = 4 \times 214 = 856$ Base64 characters (854 data characters plus 2 padding `=` signs).
> > The JSON envelope `{"type": "audio", "data": "..."}` adds 29 bytes with `json.dumps` default separators, producing an 885-byte JSON frame (verified by running the snippet on CPython 3.14.6).
> > The binary frame prepends a 1-byte track identifier `0x01` directly to the raw 640 bytes, producing exactly 641 bytes.
> > The JSON payload is 38.07% larger than the binary payload (885 / 641) and requires a Base64 encode, a JSON parse, and a decode on every frame.
> >
> > Follow-up: At 50 packets per second, how many redundant allocations does the JSON approach generate over a 10-minute conversational session?

> [!question] L6: Debug this API failure: A conversational voice endpoint exhibits high audio jitter and 1,200ms latency spikes whenever video streaming is enabled.
>
> ```python
> async def handle_client(websocket: WebSocket):
>     await websocket.accept()
>     async for message in websocket.iter_bytes():
>         track_id, payload = message[0], message[1:]
>         if track_id == 0x01:  # Audio PCM (640 bytes)
>             await audio_queue.put(payload)
>         elif track_id == 0x02:  # Video JPEG (150 KB)
>             await video_queue.put(payload)
> ```
>
> > [!success]- Answer
> > The root cause is TCP head-of-line blocking and lack of application-level queue prioritization across multiplexed streams.
> > Because both audio and video are transmitted over a single TCP WebSocket connection, a 150 KB video frame occupies many consecutive TCP segments, and RFC 6455 delivers a message's frames in order, so audio sent after it waits for the whole frame.
> > If any TCP segment carrying a video segment is dropped, TCP halts in-order delivery of all subsequent bytes, including 640-byte audio chunks, until the retransmission arrives.
> > In the snippet, `iter_bytes()` also raises `KeyError` on the first text frame, because `receive_bytes()` returns `message["bytes"]` and text messages carry only `"text"`, and `await video_queue.put(payload)` blocks the receive loop whenever a bounded video queue is full, stalling audio intake too.
> > To fix this, video frames must be paced at a lower framerate (e.g., 1-2 FPS), resized to lower resolution, and video queues must use a drop-oldest policy (`maxsize=1`).
> > For complete decoupling, audio and video should be isolated across separate WebSocket connections or migrated to WebTransport over HTTP/3 streams.
> >
> > Follow-up: Why does WebTransport eliminate head-of-line blocking between audio and video frames where WebSockets over TCP cannot?

> [!question] L6: What is the client-to-server masking requirement in RFC 6455 Section 5.3, and why was it introduced?
>
> > [!success]- Answer
> > RFC 6455 Section 5.3 mandates that every frame sent from a client to a server must be masked with an unpredictable 32-bit key.
> > The client generates a random 4-byte masking key for each frame and XORs each payload byte against the key modulo 4.
> > This requirement was introduced to prevent cache poisoning attacks on intermediary transparent HTTP proxies (RFC 6455 Section 10.3, "Attacks On Infrastructure (Masking)").
> > Without masking, a malicious script running in a web browser could send predictable HTTP-like byte patterns inside a WebSocket payload that fooled broken proxy caches into interpreting the payload as an authentic HTTP response.
> >
> > Follow-up: Does masking provide encryption or confidentiality against network eavesdroppers?

> [!question] L7: Design a production-grade barge-in interruption protocol for a full-duplex conversational LLM streaming voice service.
>
> > [!success]- Answer
> > The architecture coordinates three components: client-side VAD, gateway queue drainage, and GPU inference cancellation.
> > When the client's local Voice Activity Detector senses user speech energy exceeding a threshold for a short debounce window (a tuning choice, for example tens of milliseconds), the client immediately mutes speaker playback and transmits a high-priority text control frame: `{"type": "barge_in"}`.
> > Upon receiving this frame, the WebSocket gateway atomically purges its downstream transmit FIFO buffer, discarding all pending audio synthesis chunks.
> > Concurrently, the gateway triggers an `asyncio.Event` cancellation signal linked to the upstream GPU inference task, aborting the autoregressive token loop and TTS generation pipeline.
> > Finally, the client reports the playback position it actually reached (OpenAI Realtime uses `conversation.item.truncate` with `audio_end_ms`), and the server confirms with a `{"type": "response.interrupted", ...}` frame in this note's protocol, allowing the conversational orchestrator to truncate the assistant's turn in the session transcript; only the client knows the played offset, because the server cannot see its playback buffer.
> >
> > Follow-up: How do you handle network race conditions where server audio packets were already in flight over TCP when the client initiated barge-in?

> [!question] L7: How does a Content-Addressed Storage architecture enable cross-tenant prompt caching and prefix KV cache sharing in large vision-language models?
>
> > [!success]- Answer
> > In vision-language models, the visual encoder converts image pixels into dozens or hundreds of image patch embedding tokens.
> > When multiple users query the same image (e.g., a viral chart or a corporate template), inline Base64 requires re-uploading and re-encoding the image into tokens on every request.
> > By referencing media via a deterministic SHA-256 digest (`urn:cas:sha256:...`), the gateway gives the inference engine a stable identity for the image that does not depend on re-reading its bytes.
> > vLLM's automatic prefix caching builds each KV block's hash from the parent block hash, the block's tokens, and "extra hashes", which its design document lists as including LoRA IDs, multi-modality input hashes, and cache salts "to isolate caches in multi-tenant environments" (vLLM design docs, Automatic Prefix Caching, as of 2026-11).
> > So two requests that reference the same image after the same token prefix can share the cached KV blocks, and the prefill for those blocks is skipped.
> > The size of the time-to-first-token saving depends on the model, image token count, and hardware; this note did not measure it and states no figure.
> > Sharing across tenants is a choice, not a default to adopt: use a per-tenant cache salt so a timing difference cannot reveal that another tenant sent the same image.
> >
> > Follow-up: How do you ensure cache isolation so that Tenant B cannot deduce that Tenant A previously uploaded the identical confidential document?

> [!question] L7: Contrast WebSockets (RFC 6455), WebSockets over HTTP/2 (RFC 8441), and WebTransport over HTTP/3 (`draft-ietf-webtrans-http3`) for multimodal streaming APIs.
>
> > [!success]- Answer
> > RFC 6455 defines standalone WebSockets over a dedicated TCP connection, which is universally supported but suffers from TCP head-of-line blocking and requires a separate TCP/TLS handshake per session.
> > RFC 8441 extends HTTP/2 with an Extended `CONNECT` request carrying a `:protocol` pseudo-header of `websocket`, enabled by the `SETTINGS_ENABLE_CONNECT_PROTOCOL` setting, so WebSocket streams share an existing HTTP/2 connection with normal REST calls, though still bound to TCP head-of-line blocking; RFC 9220 applies the same mechanism to HTTP/3.
> > WebTransport over HTTP/3 (an Internet-Draft, revision 17 as of 2026-11) runs over QUIC and provides independent bidirectional and unidirectional streams, plus unreliable datagrams built on RFC 9297 HTTP Datagrams, over a single encrypted connection.
> > In WebTransport, an audio stream runs over an independent reliable stream, video runs over a separate stream, and packet loss on a video frame does not delay the delivery of subsequent audio packets; the costs are draft status, uneven server support, and UDP blocking that forces a WebSocket fallback.
> >
> > Follow-up: What fallback strategy should a web client employ if UDP traffic for WebTransport over HTTP/3 is blocked by corporate firewalls?

## Related

Prerequisites: [[Batch-and-Asynchronous-Inference-APIs-JSONL-Uploads-and-LRO-Completion]]

Next: [[Model-Context-Protocol-MCP-Architecture-JSON-RPC-Transports-and-Tool-Contracts]]

See also:
- [[Streaming-LLM-Token-APIs-SSE-Framing-Heartbeats-and-Mid-Stream-Errors]]
- [[Propagating-Client-Disconnects-to-Cancel-Upstream-GPU-Inference]]
- [[Token-Aware-Rate-Limiting-Pre-Flight-Reservation-and-Post-Stream-Reconciliation]]
- [[Structured-Output-Contracts-JSON-Schema-Subsets-for-Constrained-Decoding]]

- Lab: `labs/tests/f21_ai_and_llm_api_engineering/test_multimodal_api_design_chunked_audio_websockets_and_content_addressed_blobs.py`

## Further reading

- [RFC 4648: The Base16, Base32, and Base64 Data Encodings](https://www.rfc-editor.org/rfc/rfc4648.html) - Defines the canonical Base64 alphabet, padding requirements, and exact encoding formulas.
- [RFC 6455: The WebSocket Protocol](https://www.rfc-editor.org/rfc/rfc6455.html) - The foundational specification for full-duplex framing, opcodes, client masking, and connection lifecycle.
- [RFC 6920: Naming Things with Hashes](https://www.rfc-editor.org/rfc/rfc6920.html) - The standard specification for `ni` and `nih` URI schemes for content-addressed information identifiers.
- [RFC 8441: Bootstrapping WebSockets with HTTP/2](https://www.rfc-editor.org/rfc/rfc8441.html) - Defines the Extended CONNECT method for running WebSockets over HTTP/2 streams.
- [RFC 9110: HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html) - Covers HTTP entity tags, content negotiations, range requests, and representation metadata.
- [RFC 9530: Digest Fields](https://www.rfc-editor.org/rfc/rfc9530.html) - Defines `Content-Digest` and `Repr-Digest` HTTP header fields using structured field values for message integrity.
- [RFC 9297: HTTP Datagrams and the Capsule Protocol](https://www.rfc-editor.org/rfc/rfc9297.html) - Defines HTTP Datagrams and capsules, the unreliable-delivery layer WebTransport over HTTP/3 builds on.
- [RFC 9220: Bootstrapping WebSockets with HTTP/3](https://www.rfc-editor.org/rfc/rfc9220.html) - Adapts the RFC 8441 Extended CONNECT mechanism to HTTP/3.
- [draft-ietf-webtrans-http3: WebTransport over HTTP/3](https://datatracker.ietf.org/doc/draft-ietf-webtrans-http3/) - The WebTransport protocol itself, still an Internet-Draft (revision 17 as of 2026-11).
- [Starlette WebSocket Implementation](https://github.com/encode/starlette/tree/1.10.0) - Upstream source code for ASGI WebSocket protocol handling, state machines, and frame iterators.
- [Pydantic EncodedBytes Implementation](https://github.com/pydantic/pydantic/tree/v2.14.3) - Upstream source for Base64 validation, schema generation, and decoding routines.
- [Uvicorn WebSocket Protocol Implementation](https://github.com/encode/uvicorn/tree/0.54.0) - Upstream source code for ASGI WebSocket protocol handling across `wsproto` and `websockets`.
