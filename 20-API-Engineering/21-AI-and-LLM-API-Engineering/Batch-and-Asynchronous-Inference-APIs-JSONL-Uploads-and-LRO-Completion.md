---
type: pattern
track: [sde, distinguished, ai-eng]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc7464.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://github.com/standard-webhooks/standard-webhooks/blob/main/spec/standard-webhooks.md"
  - "https://platform.openai.com/docs/api-reference/batch"
  - "https://docs.anthropic.com/en/api/message-batches"
  - "https://google.aip.dev/151"
  - "https://www.usenix.org/conference/osdi22/presentation/yu"
  - "https://doi.org/10.1145/3600006.3613165"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://github.com/encode/starlette/blob/1.10.0/starlette/responses.py"
  - "https://github.com/fastapi/fastapi/blob/0.162.0/fastapi/routing.py"
  - "https://www.rfc-editor.org/rfc/rfc8259.html"
  - "https://www.rfc-editor.org/rfc/rfc4918.html"
  - "https://github.com/ndjson/ndjson-spec"
  - "https://jsonlines.org/"
  - "https://developers.openai.com/api/docs/guides/batch"
  - "https://developers.openai.com/api/reference/resources/batches"
  - "https://developers.openai.com/api/reference/resources/files/methods/create"
  - "https://developers.openai.com/api/docs/guides/webhooks"
  - "https://platform.claude.com/docs/en/build-with-claude/batch-processing"
  - "https://platform.claude.com/docs/en/api/creating-message-batches"
  - "https://github.com/standard-webhooks/standard-webhooks/blob/4a8ee40c5bcb6157f856905cc8871040d41a78ce/spec/standard-webhooks.md"
  - "https://github.com/standard-webhooks/standard-webhooks/blob/4a8ee40c5bcb6157f856905cc8871040d41a78ce/libraries/python/standardwebhooks/webhooks.py"
  - "https://arxiv.org/abs/2309.06180"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa7-server-side-request-forgery/"
  - "https://docs.python.org/3/library/hmac.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
---

# High-Throughput Batch Inference APIs: NDJSON/JSONL Request Files, 24-Hour SLO Queueing, Partial Failure Output Files, and Webhook Notification

> [!summary] Claim
> High-throughput batch inference decouples request ingestion from GPU execution using newline-delimited JSON (`application/x-ndjson`) streams, an asynchronous Long-Running Operation (`202 Accepted`) lifecycle bounded by a 24-hour service-level objective, decoupled partial failure output files that isolate invalid line items without aborting the batch, and cryptographic HMAC-SHA256 webhook notifications conforming to the Standard Webhooks specification.

Part of [AI and LLM API Engineering](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: Clients upload NDJSON files of `custom_id`-correlated requests via `POST /v1/files`, create a batch job via `POST /v1/batches` (this lab answers `202 Accepted` with `Location` and `Retry-After`; OpenAI documents neither header), a deferrable scheduler fills spare GPU capacity, and separate output and error NDJSON files are published before a Standard Webhooks notification is sent.
- Contract rule: Individual prompt validation failures, model context overflows, or content policy violations never abort the batch job; they emit per-item failure envelopes into `error_file_id`, and `batch.status` reaches `completed` unless the input itself or the platform fails.
- The trap: Parsing input files as standard JSON arrays (`[` ... `]`) loads the entire batch into process memory (643.8 MB peak traced for a 202 MB file in the measurement below) and invalidates all 50,000 items if a single line has a trailing comma or invalid syntax.
- Portability fact: RFC 7464 defines JSON text sequences with ASCII Record Separator (`0x1E`) and Line Feed (`0x0A`), while OpenAI batch input files use LF-delimited JSON Lines (NDJSON media type `application/x-ndjson`), which the standard library `json` module parses line by line without a framing library.
- When not to use it: If clients need interactive response times, use synchronous streaming over SSE (OpenAI and Anthropic only promise batch results within 24 hours); if requests have strict serial dependencies where step N requires output from step N-1, use an orchestrator workflow instead of an embarrassingly parallel batch queue.

## Mental model

```mermaid
sequenceDiagram
    participant C as Client
    participant G as API Gateway (FastAPI)
    participant S as Object Store (S3/GCS)
    participant Q as Batch Queue / DB
    participant W as GPU Worker (Continuous Batching)
    participant H as Webhook Receiver

    C->>G: POST /v1/files (multipart or stream, application/x-ndjson)
    G->>G: Pre-flight stream validate: syntax, schema, unique custom_id
    G->>S: Store input file (file-001)
    G-->>C: 201 Created (id: file-001, byte_count, line_count)

    C->>G: POST /v1/batches (input_file_id: file-001, endpoint, completion_window: 24h)
    G->>Q: Insert BatchRecord (status: validating -> in_progress)
    G-->>C: 202 Accepted<br/>Location: /v1/batches/batch-abc<br/>Retry-After: 30

    Note over Q,W: Valley-filling off-peak scheduler (EDF / 24h SLO)
    W->>S: Stream lines from file-001
    W->>W: Run continuous iteration batching (vLLM / PagedAttention)
    W->>S: Stream successes to file-out-abc (output_file_id)
    W->>S: Stream faults to file-err-abc (error_file_id)
    W->>Q: Update BatchRecord (status: completed, counts: {total, completed, failed})

    opt Asynchronous Webhook Notification
        W->>H: POST webhook_url (batch.completed)<br/>webhook-id, webhook-timestamp, webhook-signature (v1,HMAC)
        H-->>W: 200 OK
    end

    opt Periodic Client Polling
        C->>G: GET /v1/batches/batch-abc
        G->>Q: Read BatchRecord
        G-->>C: 200 OK (status: completed, output_file_id, error_file_id)
    end

    C->>G: GET /v1/files/file-out-abc/content
    G->>S: Read stream
    G-->>C: 200 OK (application/x-ndjson)
```

The batch lifecycle decouples file ingestion from execution so client HTTP connections are never kept open during compute.
The client begins by uploading an NDJSON file where each line is an independent request identified by a `custom_id`.
The gateway performs pre-flight validation of JSON syntax, request schemas, and `custom_id` uniqueness before saving the blob to object storage; a production gateway does this line by line without holding the whole payload in RAM, while this lab buffers the body with `await request.body()`.
The client then invokes `POST /v1/batches`, which registers the job in the database and immediately responds with `202 Accepted` `(RFC 9110 Section 15.3.3)`, a `Location` header pointing to the job monitor `(RFC 9110 Section 10.2.2)`, and a `Retry-After` hint `(RFC 9110 Section 10.2.3)`.
A scheduler picks up pending batches against the 24-hour completion window, using spare GPU capacity and continuous iteration-level batching; providers do not publish their schedulers, so the scheduling described below is a design, not a documented provider internal.
As worker nodes process items, per-item outputs and partial failures are segregated into separate output and error NDJSON streams stored in object storage.
Once all lines are processed, the job status transitions to `completed`, and if configured, the worker signs and dispatches an HTTP POST event to the client webhook URL with replay-resistant HMAC headers.
The client can either await the webhook or poll the `Location` URI with bounded backoff, subsequently downloading the final results from `/v1/files/{file_id}/content`.

## How it works

### Wire byte layout: NDJSON vs RFC 7464 JSON text sequences

A JSON text is exactly one serialized value `(RFC 8259 Section 2)`, so a collection of records in one JSON document must be wrapped in a single array `[` ... `]`.
For a batch of 50,000 requests over 200 MB, a non-incremental parser such as `json.loads` needs the whole byte sequence in memory and then builds every Python object before returning.
A single syntax error on byte 150,000,000 invalidates the entire array, and the file cannot be split across workers without first parsing it to find record boundaries.

OpenAI batch input files use Newline-Delimited JSON instead (NDJSON, also called JSON Lines; NDJSON's media type is `application/x-ndjson` (NDJSON spec Section 3.3), while JSON Lines says `application/jsonl` "is not yet standardized" (as of 2026-11)).
In NDJSON, every record is a standalone JSON text that "MUST NOT contain newlines or carriage returns" and is followed by a newline (`\n`, ASCII `0x0A`); parsers "MUST accept" `\r\n` (`0x0D 0x0A`) as well (NDJSON spec Sections 3.1 and 3.2):

```text
+--------------------------------------------------------------------------+
| {"custom_id":"req-01","method":"POST","url":"/v1/...","body":{...}}\n   | Record 1
+--------------------------------------------------------------------------+
| {"custom_id":"req-02","method":"POST","url":"/v1/...","body":{...}}\n   | Record 2
+--------------------------------------------------------------------------+
| {"custom_id":"req-03","method":"POST","url":"/v1/...","body":{...}}\n   | Record 3
+--------------------------------------------------------------------------+
```

An alternative standardization is RFC 7464 (JavaScript Object Notation Text Sequences, media type `application/json-seq`), which precedes each record with an ASCII Record Separator (`RS`, `0x1E`) and follows it with an ASCII Line Feed (`LF`, `0x0A`) `(RFC 7464 Sections 2 and 2.2)`; the media type is `application/json-seq` `(RFC 7464 Section 4)`.
RFC 7464 was explicitly designed so that parsers can recover from truncated or malformed texts without aborting subsequent ones `(RFC 7464 Section 2.3, "Incomplete/Invalid JSON Texts Need Not Be Fatal")`.
Neither OpenAI nor Anthropic documents why it chose LF framing over `RS` framing; the practical advantage is that `grep`, `wc -l`, `split -l`, and `jq` already work on newline boundaries.
The providers differ on where NDJSON appears `(as of 2026-11)`: OpenAI takes a `.jsonl` input file uploaded through the Files API, while Anthropic Message Batches take a JSON `requests` array in the `POST` body and return results as `.jsonl` from `results_url`.

Every OpenAI-style input line carries this envelope:
1. `custom_id` (`string`): A client-supplied string; OpenAI requires "a unique `custom_id` value" per request and documents no length limit, Anthropic requires `^[a-zA-Z0-9_-]{1,64}$`, and this lab enforces 1 to 256 characters (`Field(min_length=1, max_length=256)`).
It correlates each asynchronous result or failure back to the client data model, and it is the only join key: OpenAI warns that "the output line order may not match the input line order".
2. `method` (`string`): The HTTP method of the inner API call; this lab accepts only `POST` (`Literal["POST"]`).
3. `url` (`string`): The relative target endpoint path, such as `/v1/chat/completions`.
4. `body` (`object`): The JSON payload that would otherwise be sent to the synchronous endpoint.

`TypeAdapter.validate_json` accepts `str | bytes | bytearray` and delegates to the `pydantic-core` validator's `validate_json`, which parses and validates in one pass without first building an intermediate Python `dict` `(pydantic 2.14.3 pydantic/type_adapter.py, TypeAdapter.validate_json)`.
It still allocates the validated model, so it lowers per-line allocation rather than making it zero-copy.
This lab takes the two-step route instead (`json.loads(line)` then `TypeAdapter.validate_python`), which builds the `dict` first.

### Two-stage ingestion and RFC 9110 asynchronous semantics

Batch inference requires a two-stage lifecycle: File Upload followed by Batch Creation.
Attempting to accept 200 MB files directly in a `POST /v1/batches` body creates connection fragility, mixes transport concerns with job orchestration, and prevents reusing input files across speculative evaluation runs.

Stage 1 uploads the raw NDJSON file via `POST /v1/files` with form parameter `purpose="batch"`.
A production server streams the request body to disk or object storage, maintaining a rolling line count, byte count, and an exact hash set of observed `custom_id` strings; a Bloom filter alone would reject valid files on false positives.
In this lab, if any line contains invalid JSON syntax or a duplicate `custom_id`, the server rejects the upload with `422 Unprocessable Content` and reports the offending line number.
RFC 9110 defines `422` for a request whose content type the server understands and whose syntax is correct but whose "contained instructions" it cannot process `(RFC 9110 Section 15.5.21)`; strictly, a line that is not valid JSON is a syntax failure, so `400 Bad Request` is also defensible, and a duplicate `custom_id` is the clearer `422` case.
OpenAI instead validates during the batch `validating` state, and a batch whose "input file has failed the validation process" ends `failed` (OpenAI Batch guide, as of 2026-11).
Upon success, the lab answers `201 Created` with its `FileRecord` model, whose fields are `id`, `purpose`, `byte_count`, `line_count`, `content`, and `created_at`.
The lab echoes `content` (the whole uploaded file) in that response, which a production endpoint must exclude; OpenAI's File object returns `id`, `object`, `bytes`, `created_at`, `filename`, `purpose`, `status`, and `expires_at`, with no line count.

Stage 2 initiates the batch via `POST /v1/batches` with payload:
`{"input_file_id": "file-xyz123", "endpoint": "/v1/chat/completions", "completion_window": "24h", "metadata": {"customer": "acme"}}`.
The API validates that `input_file_id` exists and carries `purpose="batch"`.
It creates a `BatchRecord` with status `validating` and answers HTTP `202 Accepted` `(RFC 9110 Section 15.3.3)`.
OpenAI documents the returned Batch object but no status code, `Location`, or `Retry-After` for this call (as of 2026-11), so the headers below are the RFC 9110 pattern this lab implements, not a provider contract.

RFC 9110 states that `202 Accepted` means "the request has been accepted for processing, but the processing has not been completed", that "There is no facility in HTTP for re-sending a status code from an asynchronous operation", and that the representation "ought to describe the request's current status and point to (or embed) a status monitor" `(RFC 9110 Section 15.3.3)`.
The server includes a `Location` header pointing to the job status monitor URI `(RFC 9110 Section 10.2.2)` and a `Retry-After` header indicating how long to wait before the first poll `(RFC 9110 Section 10.2.3)`.
The illustrative response below is OpenAI-shaped; the lab's `BatchRecord` has no `object` field and adds `metadata`, `webhook_url`, and `completed_at`:
```http
HTTP/1.1 202 Accepted
Location: /v1/batches/batch_67890
Retry-After: 30
Content-Type: application/json

{
  "id": "batch_67890",
  "object": "batch",
  "endpoint": "/v1/chat/completions",
  "input_file_id": "file-xyz123",
  "completion_window": "24h",
  "status": "validating",
  "output_file_id": null,
  "error_file_id": null,
  "created_at": 1700000005,
  "expires_at": 1700086405,
  "request_counts": {
    "total": 500,
    "completed": 0,
    "failed": 0
  }
}
```

OpenAI's batch lifecycle has eight states (OpenAI Batch guide, as of 2026-11), which this lab's `BatchStatus` literal reproduces:
1. `validating`: The input file is being validated before the batch can begin.
2. `failed`: The input file failed validation (the lab never sets this state; it rejects bad files at upload instead).
3. `in_progress`: The job is being processed.
4. `finalizing`: Inference has completed and results are being prepared.
5. `completed`: Output and error files are available for download.
6. `cancelling`: The client invoked `POST /v1/batches/{id}/cancel`; OpenAI says this "may take up to 10 minutes".
7. `cancelled`: OpenAI keeps "partial results (if any) available in the output file"; this lab's `execute_batch` returns on cancellation without writing an output file, so it does not preserve partial results.
8. `expired`: The batch did not finish within the 24-hour window; OpenAI cancels unfinished requests, makes "any responses to completed requests" available in the output file, and charges for them (the lab never sets this state).
Anthropic uses a smaller lifecycle, `in_progress` -> `canceling` -> `ended`, and reports per-request outcomes as `succeeded`, `errored`, `canceled`, or `expired` (Anthropic batch processing guide, as of 2026-11).

### Continuous batching, GPU capacity arbitrage, and 24-hour SLO scheduling

The primary commercial motivation for batch inference APIs is economic: OpenAI advertises a "50% cost discount compared to synchronous APIs" and Anthropic charges batch usage "at 50 percent of the standard API prices" `(as of 2026-11)`.
Neither provider publishes the cost model behind the discount; the explanation below is the standard utilization argument, not a provider statement.

In synchronous inference serving, servers must hold Time-to-First-Token (TTFT) and Inter-Token Latency (ITL) targets under spiky interactive traffic, so real-time clusters keep headroom that sits idle during diurnal troughs unless it is backfilled.
None of the sources cited here publishes cluster Model FLOPs Utilization (MFU) figures for interactive versus batch serving, so this note gives no MFU numbers.
Batch inference supplies deferrable work that can fill that headroom, because the client has agreed to wait up to 24 hours.

Furthermore, batch inference removes the latency constraint that caps batch size in real-time serving.
With request-level static batching, a finished short sequence cannot leave and a new request cannot join until the longest sequence in the batch finishes.
Orca introduced iteration-level scheduling, which schedules at the granularity of one model iteration, together with selective batching `(Yu et al., "Orca: A Distributed Serving System for Transformer-Based Generative Models", OSDI 2022)`, and vLLM added PagedAttention for KV cache memory `(Kwon et al., SOSP 2023)`.
Instead of waiting for an entire batch of sequences to complete generation, iteration-level scheduling admits new requests and retires finished sequences after every decoding iteration.
Because batch clients do not observe per-token latency, a batch scheduler can run larger concurrent batches than an interactive one, trading per-request latency for throughput; the right batch size depends on model, hardware, and KV cache size, so this note quotes none.

To manage deadlines across many customer batches, a scheduler can use Earliest Deadline First (EDF) or Least Slack Time (LST) ordering; providers do not document which policy they use.
The slack time $S_i(t)$ of batch $i$ at time $t$ is calculated as:
$$S_i(t) = (T_{\text{created}} + 86400) - t - \frac{N_{\text{remaining}} \times \bar{\tau}_{\text{token}}}{\mu_{\text{throughput}}}$$
Where $\bar{\tau}_{\text{token}}$ is the average tokens per request and $\mu_{\text{throughput}}$ is the current allocated token generation rate.
In this design, batches with large positive slack wait in low-priority queues that can run on preemptible capacity.
If preemptible nodes are reclaimed, workers commit processed items to intermediate storage chunks so completed work is not lost.
As slack approaches zero, the scheduler moves the batch onto non-preemptible capacity; the guarantee is only as good as the throughput estimate $\mu_{\text{throughput}}$, and a batch that still misses the window ends `expired`.

### Partial failure containment and dual output file contracts

In a bulk API submitting 50,000 independent inference requests, some items will inevitably fail.
Prompts may trigger safety moderation guardrails, exceed maximum context length limits, supply invalid JSON schemas for structured outputs, or hit upstream model rate limits.

Treating partial failures with atomic all-or-nothing rollback (such as rolling back a database transaction) is the wrong contract for batch inference: discarding 49,999 valid completions because request 37 exceeded context length throws away GPU work the customer would have paid for.
Returning an HTTP `207 Multi-Status` response `(RFC 4918 Section 11.1)` in the body of a synchronous request does not fit either, because it would hold the connection open for hours and buffer 50,000 response envelopes in one payload.

Instead, OpenAI uses a dual-file partial failure contract (OpenAI Batch guide, as of 2026-11), which this lab reproduces:
1. `output_file_id`: An NDJSON file with "one response line for every successful request line in the input file".
2. `error_file_id`: An NDJSON file to which "Any failed requests in the batch will have their error information written".
Anthropic instead returns one `.jsonl` results file in which each line's `result.type` is `succeeded`, `errored`, `canceled`, or `expired`.

Each line in `output_file_id` wraps the synchronous response body (an illustrative OpenAI-shaped line):
```json
{
  "id": "batch_req_001",
  "custom_id": "customer-item-991",
  "response": {
    "status_code": 200,
    "request_id": "req_abc123",
    "body": {
      "id": "chatcmpl-xyz",
      "object": "chat.completion",
      "choices": [{
        "index": 0,
        "message": {"role": "assistant", "content": "Analysis complete."},
        "finish_reason": "stop"
      }],
      "usage": {"prompt_tokens": 42, "completion_tokens": 12, "total_tokens": 54}
    }
  },
  "error": null
}
```

Each line in this lab's `error_file_id` carries both the failed inner `response` and a top-level `error` object (the message strings below are illustrative; the lab writes `"Simulated error"` and `"Simulated inference fault"`).
OpenAI's documented error-file lines instead carry `"response": null` and an `error` with `code` and `message`.
Neither shape is RFC 9457 Problem Details, which defines the members `type`, `status`, `title`, `detail`, and `instance` under the `application/problem+json` media type `(RFC 9457 Sections 3 and 3.1)`; a per-item error could embed one, but no provider does:
```json
{
  "id": "batch_req_002",
  "custom_id": "customer-item-992",
  "response": {
    "status_code": 400,
    "request_id": "req_def456",
    "body": {
      "error": {
        "message": "Maximum context length is 128000 tokens, but input contained 142000 tokens.",
        "type": "invalid_request_error",
        "param": "messages",
        "code": "context_length_exceeded"
      }
    }
  },
  "error": {
    "code": "invalid_request_error",
    "message": "Maximum context length is 128000 tokens, but input contained 142000 tokens."
  }
}
```

The contract invariant this lab enforces is:
A batch job status reaches `completed` even if 100% of individual lines failed inference.
OpenAI documents `failed` only for an input file that fails validation; the lab's design reserves job-level failure for faults that prevent the batch from executing, such as:
- The input file is unreadable, corrupted, or deleted from object storage.
- The specified endpoint or model does not exist or was deprecated.
- The tenant account was suspended for non-payment prior to batch execution.
- Infrastructure storage failures prevented writing the output NDJSON files.

Individual item outcomes are reported in the aggregate counters:
`"request_counts": {"total": 1000, "completed": 995, "failed": 5}`.
In the lab, if no items failed, `error_file_id` remains `null` (`execute_batch` writes a file only when it has lines for it).
If all items failed inference, `output_file_id` remains `null`, `error_file_id` is populated, and `status` is `completed`.

### Webhook notifications and Standard Webhooks HMAC-SHA256 security

Because batch jobs execute over minutes to hours, polling `GET /v1/batches/{id}` imposes wasteful round trips and creates thundering-herd spikes on API gateways.
Webhooks invert the communication topology: when a batch reaches a terminal state, the batch system sends an HTTP `POST` event to the client's endpoint.
OpenAI sends `batch.completed`, `batch.failed`, `batch.cancelled`, and `batch.expired` events to endpoints configured per project in the dashboard, not per batch request (OpenAI webhooks guide, as of 2026-11); this lab instead takes a per-batch `webhook_url` and records the signed request in `BatchEngine.webhook_dispatches` rather than sending it.

OpenAI says its webhooks follow the Standard Webhooks specification, which this lab implements for symmetric signatures (Standard Webhooks spec, "Webhook headers" and "Signature scheme", as of 2026-11).
Every webhook request carries three headers:
1. `webhook-id`: The unique message identifier; it "remains the same no matter how many times a webhook that has failed is retried", so it is the receiver's idempotency key.
2. `webhook-timestamp`: An "integer unix timestamp (seconds since epoch)" of the delivery attempt, updated on every retry.
3. `webhook-signature`: A "space delimited list of signatures", each prefixed by a version identifier: `v1,` plus base64 for symmetric HMAC-SHA256 and `v2a,` for asymmetric ed25519; the list supports zero-downtime secret rotation.

The symmetric signature binds the ID, timestamp, and raw body bytes, delimited by full stops (`msg_id.timestamp.payload`):
$$\text{signed\_content} = \text{webhook-id} \mathbin{\Vert} \text{"."} \mathbin{\Vert} \text{webhook-timestamp} \mathbin{\Vert} \text{"."} \mathbin{\Vert} \text{raw\_body\_bytes}$$
$$\text{signature} = \text{"v1,"} \mathbin{\Vert} \text{Base64}(\text{HMAC-SHA256}(\text{secret\_key}, \text{signed\_content}))$$

The specification keys the HMAC with "the base64 decoded part after `whsec_`" of the signing secret.
This lab keys it with the raw secret bytes (for example `b"whsec_test_secret_32_bytes_long!"`, prefix included), so its signatures do not interoperate with a Standard Webhooks library given the same string.

The receiver must enforce three verification rules:
1. Replay attack mitigation: The spec requires the timestamp to be "within some allowable tolerance" without fixing a number; the reference Python library uses `timedelta(minutes=5)` and rejects timestamps more than 5 minutes old or in the future `(standard-webhooks 4a8ee40 libraries/python/standardwebhooks/webhooks.py, _verify_timestamp)`.
The lab applies the same bound as $|t_{\text{current}} - t_{\text{webhook}}| \le 300$ seconds (`tolerance_seconds=300`) and checks it before computing the HMAC, as the reference library's `Webhook.verify` does.
2. Canonical byte verification: The HMAC must be calculated over the exact raw body bytes received, because re-serializing parsed JSON "can cause for failed verification due to minor changes in serialization" (Standard Webhooks spec, "Signature scheme").
3. Constant-time comparison: The spec says to "use a constant time comparison function"; the lab and the reference library use `hmac.compare_digest` against each space-separated candidate.

The spec recommends retrying "following a retry schedule spanning multiple days, with an exponential backoff" plus random jitter, and its example schedule ends 75 hours 35 minutes after the first attempt; OpenAI retries "for up to 72 hours with exponential backoff" (as of 2026-11).
Delivery is therefore at least once, and receivers must deduplicate on `webhook-id`.
The spec's example of keeping IDs "in redis for 5 minutes" only covers replays inside the timestamp tolerance; a legitimate retry days later carries a fresh timestamp and the same ID, so the dedupe store must outlive the producer's whole retry span.

## Numbers and limits

The operational boundaries, wire limits, and throughput characteristics of production batch inference APIs are summarized below.

| Parameter / Boundary | Value / Limit | Specification / Real Source | Architectural Consequence |
|---|---|---|---|
| Maximum batch input size | 200 MB input file (OpenAI); 256 MB per batch creation request (Anthropic, JSON body, not a file) | OpenAI Batch guide; Anthropic batch processing guide `(as of 2026-11)` | Bounds staging size; the uploader must split larger jobs across batches. |
| Maximum requests per batch | 50,000 (OpenAI); 100,000 (Anthropic, "whichever is reached first" with the 256 MB limit) | OpenAI Batch guide; Anthropic batch processing guide `(as of 2026-11)` | Limits the blast radius of one batch and the size of one job's bookkeeping. |
| Completion window | `24h` only (OpenAI: "Currently only `24h` is supported"); Anthropic batches expire after 24 hours and "most" finish within 1 hour | OpenAI Batches reference; Anthropic batch processing guide `(as of 2026-11)` | Gives the scheduler a deadline to plan against rather than a latency target. |
| Pricing discount vs synchronous | 50% (OpenAI and Anthropic) | OpenAI Batch guide; Anthropic batch processing guide `(as of 2026-11)` | The economic reason clients accept a 24-hour window. |
| `custom_id` constraint | OpenAI: unique per batch, no documented length; Anthropic: `^[a-zA-Z0-9_-]{1,64}$`, unique per batch; lab: 1 to 256 characters | OpenAI Batch guide; Anthropic batch processing guide `(as of 2026-11)`; `batch_inference.py` `BatchRequestItem` | A portable client keeps IDs within the Anthropic pattern. |
| Result retention | OpenAI: batch output and error files expire 30 days after creation by default, `output_expires_after` 3600 to 2592000 seconds; Anthropic: results available for 29 days | OpenAI Batch guide and Batches reference; Anthropic batch processing guide `(as of 2026-11)` | Clients must download results inside the window or lose them. |
| Webhook timestamp tolerance | Spec: "some allowable tolerance"; reference Python library: 5 minutes either side; lab: 300 seconds | Standard Webhooks spec "Verifying signatures"; `standard-webhooks 4a8ee40 libraries/python/standardwebhooks/webhooks.py, _verify_timestamp` | Bounds the replay window and the clock skew a receiver tolerates. |
| Webhook HMAC secret size | 24 bytes (192 bits) to 64 bytes (512 bits), base64 encoded with a `whsec_` prefix | Standard Webhooks spec "Signature scheme" table | Prefix enables secret scanning; the HMAC key is the decoded bytes. |
| Webhook retry span | Spec example schedule ends at 75:35:05; OpenAI retries up to 72 hours | Standard Webhooks spec "Deliverability and reliability"; OpenAI webhooks guide `(as of 2026-11)` | Sizes the receiver's `webhook-id` dedupe retention. |
| Webhook request timeout | "somewhere between 15 and 30s" recommended | Standard Webhooks spec "Request timeouts" | Too short fails slow but healthy receivers; too long lets slow endpoints tie up senders. |
| Lab polling `Retry-After` | 30 seconds | Lab choice in `create_app`; RFC 9110 Section 10.2.3 defines the header but no value, and neither AIP-151 nor OpenAI specifies one | Keeps polling load at one request per 30 seconds per active batch. |
| Peak traced memory, NDJSON per line | 145.5 KB for 50,000 records (202 MB file) | Measured: `tracemalloc` around `for line in f: json.loads(line)`, CPython 3.14.6, macOS 27.3 arm64, 2026-11-26 | Memory is bounded by the longest line, not the file size. |
| Peak traced memory, JSON array | 643.8 MB for the same 202 MB of records | Measured: `tracemalloc` around `f.read()`, building the bracketed array bytes, and one `json.loads`, same machine and run | Raw bytes, the joined copy, and all parsed objects coexist, about 3.2x the file size. |
| Lab test run time | 0.49 seconds (12 passed) | Measured: `uv run --frozen pytest ... -v`, CPython 3.14.6, macOS 27.3 arm64, 2026-11-26 | In-process ASGI tests with no network. |

## Portability

The portability profile across CPython runtime releases, ASGI servers, and transport protocols is documented below.
Only the CPython 3.14.6 leg was executed for this note; the other legs were not run because the lab matrix was paused on 2026-11-11, and each such cell says so.

| Runtime / Component | Version | Verification status | Operational notes and invariants |
|---|---|---|---|
| CPython 3.12 | `3.12.16` | Not run (matrix paused 2026-11-11) | The lab uses only `hmac`, `hashlib`, `base64`, `json`, `uuid`, and `time` from the standard library plus pinned FastAPI 0.162.0 and pydantic 2.14.3. |
| CPython 3.13 | `3.13.18` | Not run (matrix paused 2026-11-11) | No version-specific code path in the lab. |
| CPython 3.14 | `3.14.6` (workspace default from uv) | Run: 12 passed in 0.49 s on macOS 27.3 arm64 | Pinned matrix target `3.14.10` not run. |
| CPython 3.15 | `3.15.2` | Not run (matrix paused 2026-11-11) | No version-specific code path in the lab. |
| CPython 3.15 free-threaded | `3.15.2t` | Not run (matrix paused 2026-11-11) | The lab is single-threaded and `asyncio`-based, so it does not exercise free-threaded parallelism. |
| Uvicorn | `0.54.0` (pinned) | Not run; the lab uses in-process `httpx.ASGITransport` | HTTP/1.1 protocol choices are `auto`, `h11`, `httptools`, and `zttp` `(uvicorn 0.54.0 uvicorn/config.py, HTTPProtocolType)`; the request body reaches the app through ASGI `receive()` events, which the lab's `await request.body()` concatenates in memory. |
| Hypercorn | `0.18.0` (pinned) | Not run | Serves HTTP/1.1, HTTP/2, and, with the `h3` extra (`aioquic>=0.9.0`), HTTP/3 (hypercorn 0.18.0 package metadata). |
| Granian | `2.8.7` (pinned) | Not run | Rust HTTP server with an ASGI interface; no lab measurement of its upload cost. |
| HTTP/1.1 | RFC 9112 | Not exercised; `httpx.ASGITransport` calls the ASGI app directly with no HTTP framing | A streamed upload can use either `Content-Length` or `Transfer-Encoding: chunked` `(RFC 9112 Section 6)`; chunked is needed only when the length is unknown up front. |
| HTTP/2 | RFC 9113 | Not exercised | Upload bytes travel in `DATA` frames subject to flow control `(RFC 9113 Sections 5.2 and 6.1)`. |
| HTTP/3 | RFC 9114 | Not exercised | QUIC removes cross-stream head-of-line blocking; a single upload stream is still delivered in order, so a lossy link still stalls it. |

## Worked example

The complete batch inference implementation is located at [implementation](../labs/src/api_labs/f21_ai_and_llm_api_engineering/batch_inference.py), and its unit test suite is located at [test](../labs/tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py).

Below is a simplified excerpt from `labs/src/api_labs/f21_ai_and_llm_api_engineering/batch_inference.py`: lines 112 to 190 verbatim, with the imports and Pydantic models omitted, showing pre-flight NDJSON validation and Standard Webhooks signing.
Note that `upload_file` splits an in-memory `bytes` object rather than streaming, and that its line numbers count non-blank lines only, so a file with blank lines reports a lower number than an editor shows.

```python
# [implementation](../labs/src/api_labs/f21_ai_and_llm_api_engineering/batch_inference.py)
# Simplified excerpt illustrating NDJSON validation and webhook signing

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
```

The test run output below was captured on 2026-11-26 on macOS 27.3 arm64 (`uname -r` = `27.3.0`) with CPython 3.14.6 from uv, run from `labs/`:

```text
$ uv run --frozen pytest tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py -v -p no:cacheprovider
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Batch-and-Asynchronous-Inference-APIs-JSONL-Uploads-and-LRO-Completion/verify/labs/.venv/bin/python
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Batch-and-Asynchronous-Inference-APIs-JSONL-Uploads-and-LRO-Completion/verify/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 12 items

tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_file_upload_and_ndjson_preflight_validation PASSED [  8%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_file_upload_rejects_duplicate_custom_id PASSED [ 16%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_file_upload_rejects_malformed_ndjson_line PASSED [ 25%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_batch_creation_returns_202_with_location_and_retry_after PASSED [ 33%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_batch_creation_rejects_nonexistent_file PASSED [ 41%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_batch_execution_partial_failure_output_files PASSED [ 50%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_batch_cancellation_cooperative PASSED [ 58%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_webhook_signature_generation_and_verification PASSED [ 66%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_webhook_replay_prevention_tolerance_window PASSED [ 75%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_webhook_dispatched_on_batch_completion PASSED [ 83%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_file_content_download_ndjson PASSED [ 91%]
tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py::test_polling_retry_after_header_behavior PASSED [100%]

============================== 12 passed in 0.49s ==============================
```

`test_batch_cancellation_cooperative` cancels a batch while it is still `validating`, which `cancel_batch` moves straight to `cancelled`; the mid-execution `cancelling` path in `execute_batch` has no test, and because that loop contains no `await`, no other coroutine can call `cancel_batch` while it runs, so a real worker must yield (or check a shared store) between items for cooperative cancellation to work.

## Pitfalls

> [!warning] Loading 200 MB NDJSON files into memory via `json.loads` or `file.read().splitlines()`
> - Trigger: A developer reads the uploaded batch file using `lines = file.read().splitlines()` and parses all lines into a Python list of dicts.
> - Symptom: Peak memory is a multiple of the file size (643.8 MB traced for a 202 MB file parsed as one array in the measurement above), so concurrent uploads trigger the Linux Out-Of-Memory (OOM) killer (`SIGKILL`, which a shell reports as exit status 137), terminating workers and dropping active connections.
> - Fix: Enforce a maximum upload size, as OWASP API4:2023 lists "Maximum upload file size" among the limits to set, then read the body in bounded chunks, split on `\n`, cap the line length, and validate each line (for example with `TypeAdapter.validate_json`) without retaining earlier lines; this lab's `upload_file` does not do this, because it receives the whole body from `await request.body()`.

> [!warning] Aborting entire batch jobs when individual inference requests fail
> - Trigger: Wrapping the worker execution loop in an outer `try/except` block that marks the entire `BatchRecord.status = "failed"` if any single request encounters an error (such as a context limit or moderation filter).
> - Symptom: A single malformed prompt on line 49,999 destroys 49,998 successful completions, wasting hours of GPU execution and triggering customer escalation.
> - Fix: Isolate errors strictly to the per-item envelope, append failed items to `error_file_id`, increment `request_counts.failed`, and allow `BatchRecord.status` to reach `completed`.

> [!warning] Omitting timestamp tolerance checks during webhook HMAC verification
> - Trigger: The webhook receiver verifies the HMAC-SHA256 signature using `hmac.compare_digest` but neglects to check the `webhook-timestamp` header against the system clock.
> - Symptom: An attacker sniffing traffic intercepts a valid signed webhook and replays it days later, triggering duplicate order processing, double financial reconciliations, or downstream data corruption.
> - Fix: Reject deliveries whose `webhook-timestamp` is outside the tolerance (5 minutes either side in the Standard Webhooks reference library, `tolerance_seconds=300` in this lab), and deduplicate on `webhook-id` for the producer's full retry span.

> [!warning] Skipping pre-flight `custom_id` uniqueness validation at file upload time
> - Trigger: Accepting batch files without verifying whether `custom_id` values are unique across all lines within the file.
> - Symptom: Downstream client data pipelines crash with primary key collisions when joining `output_file_id` results back to internal relational databases, or silently overwrite duplicate records.
> - Fix: Validate `custom_id` uniqueness during the initial `POST /v1/files` pass, failing the upload with `422 Unprocessable Content` if collisions exist (this lab's behavior); OpenAI and Anthropic both require unique IDs per batch, and since OpenAI output order "may not match the input line order", `custom_id` is the only reliable join key.

> [!warning] Letting a customer-supplied `webhook_url` reach internal addresses
> - Trigger: The batch creation call accepts a `webhook_url` and the delivery worker POSTs to it from inside the provider network, as the lab's per-batch `webhook_url` design would once it dispatched for real.
> - Symptom: A tenant registers `http://169.254.169.254/latest/meta-data/` or an internal admin URL, and the worker's response status or latency becomes a probe of the internal network; OWASP API7:2023 lists webhooks as a canonical SSRF entry point and walks through a GraphQL mutation that registers one (OWASP API Security Top 10 2023, API7).
> - Fix: Route deliveries through an egress proxy or an isolated subnet, resolve and check the address once, refuse redirects, and require HTTPS, as in the Security section below; this lab only records the signed request, so it has no outbound surface to harden.
> - Evidence limit: no primary postmortem for a batch-API webhook SSRF was fetched for this note, so the pitfall cites the OWASP scenario and the Standard Webhooks SSRF section, not an incident.

> [!warning] Raising `TypeError` from a webhook signature check on a non-ASCII header
> - Trigger: The receiver calls `hmac.compare_digest(candidate, expected)` with `str` arguments and an attacker sends a `webhook-signature` containing a non-ASCII character.
> - Symptom: `TypeError: comparing strings with non-ASCII characters is not supported` escapes the verifier (measured on CPython 3.15.2, macOS 27.3 arm64), which most frameworks turn into a `500`, and an unauthenticated caller can produce error-rate noise and log spam at will.
> - Fix: Encode both signatures to `bytes` before comparing, or treat any `TypeError` as a failed verification; the lab's `verify_webhook_signature` does neither (a documented gap, not changed here).

## Security and robustness

### Threat modeling and boundary enforcement

Batch inference APIs present unique attack vectors distinct from real-time endpoints due to asynchronous execution and large file ingest.
The threat model encompasses three primary boundaries:
1. Malicious input file expansion and parser resource exhaustion (OWASP API4:2023 Unrestricted Resource Consumption).
2. Server-Side Request Forgery (SSRF) and credential leakage via user-controlled `webhook_url` destinations (OWASP API7:2023 Server-Side Request Forgery).
3. Cross-tenant data leakage through unvalidated object storage keys or predictable identifier enumeration (OWASP API1:2023 Broken Object Level Authorization).

To prevent resource exhaustion attacks:
- Enforce a hard ceiling on individual line length (e.g. 1 MB maximum per NDJSON line).
An attacker could otherwise upload a single 200 MB line without newlines, defeating streaming line splitters and exhausting server memory.
This lab enforces no line, file, or request-count limit.
- Enforce total file size and request count limits (OpenAI's are 200 MB and 50,000 requests) during `POST /v1/files`, rejecting on `Content-Length` before reading when it is present and counting bytes as they arrive when it is not.
Reject nested archive encodings (such as GZIP compression bombs) at the reverse proxy layer before payloads reach Python application workers.

### Mitigating Server-Side Request Forgery (SSRF) in webhooks

When a batch job finishes, the worker dispatches an HTTP request to `webhook_url`.
If the API client specifies an internal IP (e.g. `http://169.254.169.254/latest/meta-data/` or `http://10.0.0.1:8080/admin`), the batch worker could be coerced into attacking internal control planes or leaking cloud instance credentials.

The Standard Webhooks spec names the two main defenses: proxy all webhook requests through an egress proxy that filters internal addresses (it cites Stripe's `smokescreen`), and run the webhook workers or proxy in their own subnet that cannot reach internal services (Standard Webhooks spec, "Server side request forgery (SSRF)").
Within that boundary:
- Resolve the hostname once, check every resolved address, and connect to the checked address, so a DNS rebinding answer between check and connect cannot redirect the request.
- Disallow unspecified, private, shared, loopback, link-local, and multicast ranges, including `0.0.0.0/8`, `10.0.0.0/8`, `100.64.0.0/10`, `127.0.0.0/8`, `169.254.0.0/16`, `172.16.0.0/12`, `192.168.0.0/16`, `224.0.0.0/4`, `::1`, `fc00::/7`, `fe80::/10`, `ff00::/8`, and IPv4-mapped IPv6 (`::ffff:0:0/96`) forms of the IPv4 ranges.
- Do not follow redirects; the spec treats `3xx` as a failed delivery and recommends updating the URL instead.
- Require HTTPS in production; the spec notes the signature authenticates but does not encrypt the payload.
- Enforce a total request timeout on the dispatcher; the spec recommends "somewhere between 15 and 30s", and the dispatcher's concurrency limit, not a shorter timeout, is what stops slow endpoints from tying up the worker pool.

### Cryptographic integrity and constant-time verification

Webhook authentication relies on symmetric HMAC-SHA256 signing.
When verifying signatures, plain equality (`if candidate == expected:`) can return as soon as it finds a difference, so its running time can leak how many leading characters of a forged signature are correct; the spec warns this can "turn them into signing oracles".
The receiver should use `hmac.compare_digest(candidate, expected)`, which the Python documentation describes as using "an approach designed to prevent timing analysis by avoiding content-based short circuiting behaviour"; it states that for inputs of different lengths "a timing attack could theoretically reveal information about the types and lengths of a and b - but not their values", and lengths are public for a fixed-length base64 HMAC (Python `hmac` documentation, `compare_digest`, as of 2026-11).
The same documentation requires both arguments to be the same type, and a `str` argument to be ASCII only; running `hmac.compare_digest('v1,abc', 'v1,\u00e9bc')` on CPython 3.15.2 (macOS 27.3 arm64, 2026-11-26) raised `TypeError: comparing strings with non-ASCII characters is not supported`.
The lab's `verify_webhook_signature` passes each header candidate straight into `compare_digest`, so a header carrying a non-ASCII character raises instead of returning `False`; a production receiver should encode both sides to bytes (or catch `TypeError`) and answer `400` or `401`, never a `500`.

The spec requires symmetric secrets of "Between 24 bytes (192 bits) and 64 bytes (512 bits)", base64 encoded and "prefixed with `whsec_` for easy identification", unique per endpoint ("Reusing keys across customers can lead to security issues!"), and it prefers asymmetric `v2a` signatures where performance allows (Standard Webhooks spec, "Signature scheme").

## The principal's view

From the perspective of a Staff-Plus or Distinguished Engineer, batch inference is an architectural exercise in economic arbitrage and failure isolation.

Real-time synchronous inference is fundamentally bound by Little's Law ($L = \lambda W$): to handle concurrent customer requests with low latency, an organization must provision and pay for peak GPU capacity.
Because GPU capacity cannot be added within the seconds a traffic spike lasts (a new node must be provisioned and load the model weights before serving; none of the cited sources gives a cold-start time, so this note quotes none), synchronous APIs carry headroom.
Batch inference APIs turn that headroom into revenue: by trading latency for cost, providers can fill idle capacity and smooth load across the 24-hour cycle.

When architecting high-throughput batch systems at scale, four trade-offs dominate:

1. Asynchronous push (Webhooks) vs Polling:
Polling `GET /v1/batches/{id}` degrades at scale.
If 100,000 active batches are polled every 30 seconds, the API gateway must absorb 100,000 / 30 = 3,333 queries per second purely returning "in progress" statuses.
A webhook replaces the D / 30 polls of a batch lasting D seconds with one delivery plus its retries; for a one-hour batch that is 120 polls replaced by one request, a 99.2% reduction.
However, webhooks require building and operating an outbound delivery pipeline with retry queues, dead-letter storage, and SSRF firewalls.
The principal design rule is: Provide webhooks as the primary notification mechanism, but maintain the `GET` endpoint as an idempotent status monitor for reconciliation and fallback.

2. Two-stage file ingest vs inline payload dispatch:
Embedding batch items directly into a single HTTP request appears simpler for API consumers, but it couples connection lifetime to disk buffering and prevents content re-use.
Separating files into an independent resource (`POST /v1/files`) establishes an immutable artifact with a stable ID in object storage (random IDs in OpenAI and this lab, not content hashes).
The batch engine can then shard, distribute, and checkpoint the input file across hundreds of distributed GPU nodes without re-uploading data.

3. Failure containment vs transactionality:
Engineers accustomed to relational databases instinctively seek atomic rollback.
In LLM inference, where every completed request has already consumed paid GPU time, partial failure containment is mandatory.
The contract must cleanly separate infrastructural failure (which marks the batch `failed`) from inference error (which populates `error_file_id` and marks the batch `completed`).

4. When to choose alternative paradigms:
If requests require chained multi-turn tool calling where each turn depends on model feedback, batch inference is the wrong abstraction; use an asynchronous task orchestrator (such as Temporal or Celery) orchestrating synchronous endpoints.
If the client application requires interactive streaming responses, use SSE streaming with client disconnect cancellation.
Batch inference is strictly optimized for embarrassingly parallel, throughput-dominated, non-interactive workloads: bulk synthetic data generation, periodic offline evaluation, document embeddings, and batch summarization.

## Interview questions

> [!question] L5: Why do high-throughput batch inference APIs utilize Newline-Delimited JSON (NDJSON/JSONL) instead of a standard JSON array (`[...]`)?
>
> > [!success]- Answer
> > A standard JSON array requires buffering the entire file into memory to parse the root array token, which causes worker Out-Of-Memory crashes on multi-hundred-megabyte files.
> > Furthermore, a single syntax error anywhere in a monolithic JSON array invalidates the entire file, whereas NDJSON isolates each line as an independent record.
> > NDJSON enables line-by-line validation whose memory is bounded by the longest line (145.5 KB peak traced versus 643.8 MB for the same 202 MB parsed as one array, in this note's measurement), allows splitting a file across workers at newline boundaries, and works with standard Unix utilities like `split` and `jq`.
> >
> > Follow-up: How do you handle an input line that contains a newline character inside a JSON string value?

> [!question] L5: Predict the output: What does the API return when an uploaded NDJSON file has duplicate `custom_id` keys on lines 12 and 42?
>
> > [!success]- Answer
> > In this lab the upload endpoint returns HTTP `422 Unprocessable Content` with body `{"detail": "Duplicate custom_id '<id>' on line 42"}`; the message names only the second occurrence, not line 12.
> > "Line 42" counts non-blank lines, so if blank lines precede it the number is lower than the editor line number.
> > The server rejects the entire file upload pre-flight, no `FileRecord` is stored, and no batch job can be created from it; OpenAI would instead accept the file and fail the batch in `validating`.
> >
> > Follow-up: Why must `custom_id` uniqueness be enforced at upload time rather than during worker batch execution?

> [!question] L6: Debug this API: Why is marking the entire batch `failed` upon an individual item inference error a severe architectural defect?
>
> > [!success]- Answer
> > Marking the entire batch job `failed` due to an individual request failure violates partial failure containment.
> > If a single item in a 50,000-request batch exceeds context length or triggers a content moderation guardrail, all 49,999 valid completions are discarded.
> > The fix is to record individual request errors in an `error_file_id` NDJSON stream, increment `request_counts.failed`, and allow `batch.status` to reach `completed`.
> > `batch.status` must only transition to `failed` when an unrecoverable system-level infrastructure fault prevents the batch from executing.
> >
> > Follow-up: What HTTP status code should the polling endpoint return when a batch completes with 100% failed items?

> [!question] L6: Explain how the 24-hour completion window allows cloud AI providers to offer a 50% discount on batch inference tokens.
>
> > [!success]- Answer
> > Providers do not publish the cost model; OpenAI and Anthropic only state the 50% price (as of 2026-11), so the answer is the standard utilization argument.
> > Real-time synchronous inference keeps GPU headroom to absorb traffic spikes while meeting tail latency targets, and that headroom is idle during off-peak troughs.
> > The 24-hour completion window lets a provider schedule batch work into that idle capacity, including preemptible capacity, as long as it finishes by the deadline.
> > Batch work also has no per-token latency bound, so the scheduler can run larger concurrent batches with iteration-level scheduling, raising throughput per GPU.
> >
> > Follow-up: How does continuous iteration-level scheduling differ from static request-level batching?

> [!question] L6: How does the Standard Webhooks specification protect against replay attacks, and does the order of the timestamp and HMAC checks matter?
>
> > [!success]- Answer
> > The sender computes an HMAC-SHA256 signature over `msg_id.timestamp.payload`, so the `webhook-id` and `webhook-timestamp` are bound to the raw body bytes and cannot be changed without invalidating the signature.
> > The receiver rejects any request whose timestamp is outside a tolerance; the spec leaves the number open and the reference Python library uses 5 minutes either side.
> > An intercepted delivery therefore cannot be replayed after the tolerance expires, and a replay inside it is caught by deduplicating on `webhook-id`.
> > The order does not affect security, because both checks must pass; checking the timestamp first, as the lab and the reference library do, is a cheap early reject, though HMAC-SHA256 over a small body is itself cheap, so it is not a meaningful CPU-exhaustion defense.
> >
> > Follow-up: Why must the raw request body bytes be used directly for signature verification rather than re-serializing the parsed JSON object?

> [!question] L7+: Design the distributed storage and checkpointing architecture for a batch inference worker running on spot GPU instances that can be preempted with a 30-second warning.
>
> > [!success]- Answer
> > The architecture uses a distributed task queue (such as Kafka or partitioned Redis) where the input NDJSON file is indexed by byte offsets into discrete chunks (e.g. 1,000 lines per task).
> > Workers stream lines from object storage, execute continuous batch inference, and write output items directly to an append-only local buffer.
> > Every N seconds or upon chunk completion, the worker flushes the buffer as a part-file to object storage (using S3 Multipart Upload or staging blobs) and commits the chunk offset to the coordinator.
> > When a spot preemption signal (`SIGTERM` or cloud metadata notification) arrives, the worker halts new prompt ingest, drains active generation steps within the 30-second window, flushes buffered results to storage, and releases uncompleted chunks back to the queue.
> > A replacement worker picks up the uncommitted chunk offsets, avoiding redundant recomputation of completed items.
> >
> > Follow-up: How do you assemble thousands of partial chunk part-files into the final `output_file_id` without downloading all files to a single coordinator node?

> [!question] L7+: Contrast the Long-Running Operation (LRO) polling contract (`GET /v1/batches/{id}` with `Retry-After`) against Webhook push delivery at an enterprise scale of 1,000,000 concurrent active batches.
>
> > [!success]- Answer
> > Polling at scale creates catastrophic load: 1,000,000 batches polled every 30 seconds generates over 33,000 requests per second against the API gateway and metadata datastore.
> > Most of these polls return redundant "in progress" statuses, exhausting gateway connection pools and database read IOPS.
> > Webhooks invert this by replacing polling with one outbound notification per terminal batch event, plus retries when delivery fails (OpenAI retries for up to 72 hours).
> > However, webhooks introduce delivery failure modes: subscriber endpoints may be down, slow, or misconfigured, requiring an outbound retry engine with exponential backoff, jitter, and dead-letter queues.
> > The enterprise architecture uses webhooks as the primary push notification while enforcing rate-limited, cached `GET` polling with mandatory `Retry-After` headers as a fallback mechanism.
> >
> > Follow-up: How do you prevent outbound webhook dispatchers from being exploited as an internal DDoS or SSRF vector against corporate intranets?

> [!question] L7+: In continuous batching systems, how does memory fragmentation from variable prompt and generation lengths affect batch scheduling, and how does PagedAttention resolve it?
>
> > [!success]- Answer
> > In traditional serving, memory for a request Key-Value (KV) cache must be pre-allocated contiguously based on the maximum possible sequence length.
> > Because actual sequence lengths vary widely, the vLLM paper's profiling found that "only 20.4% - 38.2% of the KV cache memory is used to store the actual token states in the existing systems", which limits the concurrent batch size `(Kwon et al., SOSP 2023, Section 1 and Figure 2)`.
> > PagedAttention resolves this by partitioning each sequence's KV cache into fixed-size blocks that need not be contiguous, analogous to pages in operating system virtual memory.
> > Blocks are allocated on demand as tokens are generated, so waste is bounded by the unfilled part of each sequence's last block, and blocks can be shared across sequences.
> > The paper reports that vLLM "improves the throughput of popular LLMs by 2-4x with the same level of latency" compared with FasterTransformer and Orca, which is throughput a 24-hour batch job can use directly.
> >
> > Follow-up: How does PagedAttention enable copy-on-write branching for parallel sampling across identical prompts in a batch file?

## Related

Prerequisites: [[Streaming-Partial-JSON-Validation-in-Pydantic-v2-Experimental-Allow-Partial]]

Next: [[Multimodal-API-Design-Chunked-Audio-WebSockets-and-Content-Addressed-Blobs]]

See also: [[jq-Streaming-Large-Inputs]], [[Long-Running-Operations-202-Accepted-and-Operation-Resources-AIP-151]], [[Atomic-vs-Partial-Batch-Execution-and-207-Multi-Status]], [[Streaming-LLM-Token-APIs-SSE-Framing-Heartbeats-and-Mid-Stream-Errors]], [[Propagating-Client-Disconnects-to-Cancel-Upstream-GPU-Inference]], [[Token-Aware-Rate-Limiting-Pre-Flight-Reservation-and-Post-Stream-Reconciliation]]

- Lab: `labs/tests/f21_ai_and_llm_api_engineering/test_batch_and_asynchronous_inference_apis_jsonl_uploads_and_lro_completion.py`

## Further reading

- RFC 7464 (JavaScript Object Notation (JSON) Text Sequences): IETF specification defining `application/json-seq`, with `RS` (`0x1E`) before and `LF` (`0x0A`) after each text, and recovery from invalid texts (Section 2.3).
- NDJSON specification (github.com/ndjson/ndjson-spec) and JSON Lines (jsonlines.org): The two community definitions of LF-delimited JSON and their media types.
- RFC 9110 (HTTP Semantics, Sections 10.2.2, 10.2.3, 15.3.3, 15.5.21): Definitions of `Location`, `Retry-After`, `202 Accepted`, and `422 Unprocessable Content`.
- RFC 9457 (Problem Details for HTTP APIs): The standard error format that provider batch error lines do not use, for comparison with their ad hoc `error` objects.
- Standard Webhooks specification (github.com/standard-webhooks/standard-webhooks, spec/standard-webhooks.md): Defines `webhook-id`, `webhook-timestamp`, `webhook-signature`, the `v1` HMAC-SHA256 and `v2a` ed25519 schemes, retry, timeout, and SSRF guidance.
- Orca (Yu et al., OSDI 2022): Introduces iteration-level scheduling and selective batching for Transformer generative model serving.
- Efficient Memory Management for Large Language Model Serving with PagedAttention (Kwon et al., SOSP 2023, doi:10.1145/3600006.3613165): Introduces PagedAttention and vLLM, with the KV cache utilization measurements quoted above.
- OpenAI Batch guide and Batches API reference (developers.openai.com): The JSONL input format, eight-state lifecycle, 50,000-request and 200 MB limits, output and error files, and 30-day output expiry.
- Anthropic Message Batches guide (platform.claude.com): A contrasting design with a JSON `requests` array, 100,000-request and 256 MB limits, a single `.jsonl` results file, and 29-day retention.
- Google AIP-151 (Long-Running Operations): Google's design standard for operation resources and progress metadata; it specifies no `Retry-After` or polling interval.
