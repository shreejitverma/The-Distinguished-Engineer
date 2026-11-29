---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/service/auth/v3/external_auth.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/service/auth/v3/attribute_context.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/http/ext_authz/v3/ext_authz.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/service/ratelimit/v3/rls.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/common/ratelimit/v3/ratelimit.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/http/ratelimit/v3/rate_limit.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route_components.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/http/ext_authz/ext_authz.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/common/ext_authz/ext_authz_grpc_impl.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/common/ext_authz/ext_authz_http_impl.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/common/ext_authz/check_request_utils.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/common/ratelimit/ratelimit_impl.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/http/ratelimit/ratelimit.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/http/ratelimit/ratelimit.h"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/http/ratelimit/ratelimit_headers.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/headers.h"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_filters/ext_authz_filter.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_filters/rate_limit_filter.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/security/ext_authz_filter.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/other_features/global_rate_limiting.rst"
  - "https://raw.githubusercontent.com/envoyproxy/ratelimit/0060f4cc34b16e5f7d7669b0885e29b293dd9d85/README.md"
  - "https://raw.githubusercontent.com/envoyproxy/ratelimit/0060f4cc34b16e5f7d7669b0885e29b293dd9d85/src/service/ratelimit.go"
  - "https://raw.githubusercontent.com/envoyproxy/ratelimit/0060f4cc34b16e5f7d7669b0885e29b293dd9d85/src/limiter/base_limiter.go"
  - "https://raw.githubusercontent.com/envoyproxy/ratelimit/0060f4cc34b16e5f7d7669b0885e29b293dd9d85/src/limiter/cache_key.go"
  - "https://raw.githubusercontent.com/envoyproxy/ratelimit/0060f4cc34b16e5f7d7669b0885e29b293dd9d85/src/redis/fixed_cache_impl.go"
  - "https://raw.githubusercontent.com/envoyproxy/ratelimit/0060f4cc34b16e5f7d7669b0885e29b293dd9d85/src/config/config_impl.go"
  - "https://raw.githubusercontent.com/envoyproxy/ratelimit/0060f4cc34b16e5f7d7669b0885e29b293dd9d85/src/utils/utilities.go"
  - "https://api.github.com/repos/envoyproxy/envoy/security-advisories"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://protobuf.dev/programming-guides/encoding/"
  - "https://api.github.com/repos/envoyproxy/envoy/releases/tags/v1.40.2"
  - "https://api.github.com/repos/envoyproxy/ratelimit/commits/0060f4cc34b16e5f7d7669b0885e29b293dd9d85"
  - "https://api.github.com/repos/envoyproxy/ratelimit/releases/latest"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/common/ext_authz/ext_authz.h"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/conn_manager_impl.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/utility.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/router/router_ratelimit.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/router/retry_state_impl.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/envoy/http/codes.h"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/core/v3/grpc_service.proto"
  - "https://raw.githubusercontent.com/envoyproxy/ratelimit/0060f4cc34b16e5f7d7669b0885e29b293dd9d85/src/settings/settings.go"
  - "https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md"
  - "https://api-security.owasp.org/editions/2023/en/0x11-t10/"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-9g5w-hqr3-w2ph"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-gq3v-vvhj-96j6"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-c23c-rp3m-vpg3"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-87ph-jqwm-pg6r"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-mvh9-767w-x47j"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-q8wp-gf7q-m8cv"
---

# Decoupled Edge Enforcement: Envoy ext_authz and RateLimit gRPC Service Protocols

> [!summary] Claim
> Envoy delegates policy to external authorization and rate-limit services while the HTTP filters control admission: authorization errors fail closed by default, rate-limit errors fail open by default, and a delivered policy denial remains distinct from a failed service call.

Part of [API Gateways Proxies and Edge Architecture](README.md) in [API Engineering](../README.md).
Envoy `v1.40.2` was published on 2026-10-27, and the reference service source is pinned to `envoyproxy/ratelimit` commit `0060f4cc34b1` from 2026-11-21 (as of 2026-11).

## TL;DR

- Mechanism: the HTTP filters can pause decoding for `envoy.service.auth.v3.Authorization/Check` or `envoy.service.ratelimit.v3.RateLimitService/ShouldRateLimit`, then resume decoding or send a local reply (`ext_authz.cc`, `Filter::onComplete` and `ratelimit.cc`, `Filter::complete`).
- Contract rule: for a delivered authorization reply, `CheckResponse.status.code == OK` or HTTP `200` allows, while a policy denial and a service error follow separate paths.
- The trap: `failure_mode_allow: true` forwards requests when authorization errors, while the `ratelimit` filter forwards requests on errors by default and waits `20 ms` unless configured otherwise.
- Portability: the Python model passed 45 tests on CPython `3.14.6` on macOS `27.3` arm64, while the production code claims are pinned to Envoy `v1.40.2`.
- When not to use it: verify signed tokens locally when their claims suffice, and use local rate limiting for per-instance budgets to avoid a remote dependency.

## Mental model

```mermaid
sequenceDiagram
    participant C as Client
    participant E as Envoy HCM<br/>filter chain
    participant R as RateLimitService<br/>(Go + Redis)
    participant A as Authorization<br/>service
    participant U as Upstream
    C->>E: request headers
    E->>R: ShouldRateLimit(domain, descriptors)
    R-->>E: decision or RPC error
    alt OVER_LIMIT and enforced
        E-->>C: 429 + x-envoy-ratelimited (defaults)
    else limiter error and fail-closed
        E-->>C: status_on_error (500 by default)
    else allowed by address limit
        E->>A: Check(CheckRequest)
        A-->>E: CheckResponse or RPC error
        alt denied
            E-->>C: 403 or custom status, body
        else error and failure_mode_allow=false
            E-->>C: custom error status or status_on_error
        else allowed
            E->>R: ShouldRateLimit(domain, principal descriptor)
            R-->>E: overall_code OK / OVER_LIMIT
            alt admitted by principal limit
                E->>U: request (with any authz mutations)
                U-->>E: response
                E-->>C: response (+ response_headers_to_add)
            else rejected by principal limit
                E-->>C: local reply
            end
        end
    end
```

Both filters participate in HTTP decoding in the HTTP Connection Manager, so they see the request after earlier filters and before the router, as described in [[Envoy-Proxy-Internals-Listeners-Filter-Chains-HCM-and-Clusters]].
The diagram shows a coarse per-address limit before authorization, then a per-principal limit after the service has attached an identity.
With the `envoy_grpc` client, the outbound call uses an Envoy cluster and inherits its health, circuit-breaking, and ejection settings (grpc_service.proto, `EnvoyGrpc`), covered in [[Envoy-Outlier-Detection-Passive-Health-Checking-and-Panic-Thresholds]].
The service returns a policy decision, and the filter applies the local enforcement policy.

## How it works

### The ext_authz service contract

The service is `envoy.service.auth.v3.Authorization` with one unary method, `Check(CheckRequest) returns (CheckResponse)` (envoy 1.40.2 api/envoy/service/auth/v3/external_auth.proto, `Authorization`).
`CheckRequest` has one field, `attributes = 1` of type `AttributeContext` (same file, `CheckRequest`).

`AttributeContext` carries `source = 1`, `destination = 2`, `request = 4`, `context_extensions = 10`, `metadata_context = 11`, `tls_session = 12`, and `route_metadata_context = 13` (envoy 1.40.2 api/envoy/service/auth/v3/attribute_context.proto, `AttributeContext`).
The nested `AttributeContext.HttpRequest` at `request.http` has `id = 1`, `method = 2`, `headers = 3` (a map), `path = 4`, `host = 5`, `scheme = 6`, `size = 9`, `protocol = 10`, `body = 11`, `raw_body = 12`, and `header_map = 13` (attribute_context.proto, `AttributeContext.HttpRequest`).
`query` (field `7`) and `fragment` (field `8`) are compatibility fields left empty by Envoy, and the query string stays in `path` (attribute_context.proto, `HttpRequest.path`).
The check copies the current `:path` without decoding it at that step (`check_request_utils.cc`, `setHttpRequest`), after the HTTP Connection Manager's configured path processing (`conn_manager_impl.cc`, `ActiveStream::decodeHeaders`).
Align the authorization service's interpretation of paths and queries with the upstream's resource mapping, as discussed in [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]].

`CheckResponse` has `status = 1` (a `google.rpc.Status`), a `oneof http_response` of `denied_response = 2`, `ok_response = 3`, and `error_response = 5`, and `dynamic_metadata = 4` (external_auth.proto, `CheckResponse`).
The delivered message's embedded `status.code` is distinct from the RPC's `grpc-status` trailer.
`OK` in the message permits forwarding, and an explicit denial defaults to `403 Forbidden` (external_auth.proto, `CheckResponse.status` and `DeniedHttpResponse.status`).
`DeniedHttpResponse` has `status = 1`, `headers = 2`, and `body = 3`.
`OkHttpResponse` has `headers = 2`, deprecated `dynamic_metadata = 3`, `headers_to_remove = 5`, `response_headers_to_add = 6`, `query_parameters_to_set = 7`, and `query_parameters_to_remove = 8`.
When present, the deprecated field takes precedence over outer `dynamic_metadata` (`GrpcClientImpl::onSuccess`).
With a non-`OK` status, `error_response` represents an internal authorization-service error and can carry a custom reply when Envoy fails closed.

### How Envoy classifies an answer

The gRPC client turns a reply into one of three internal outcomes (envoy 1.40.2 source/extensions/filters/common/ext_authz/ext_authz_grpc_impl.cc, `GrpcClientImpl::onSuccess` and `onFailure`):

| Condition | Outcome | HTTP status source |
|-----------|---------|--------------------|
| `CheckResponse.status.code == OK` | `OK` | n/a |
| status not `OK` and `error_response` present | `Error` | `error_response.status.code` if positive, otherwise `status_on_error` |
| status not `OK` otherwise | `Denied` | `denied_response.status.code` if positive, otherwise `403` |
| the RPC itself fails (`onFailure`: deadline, unavailable, reset) | `Error` | `status_on_error` |

Envoy compares the embedded code directly, so an omitted status reads as `0` under protobuf defaults and selects the `OK` branch.
A delivered `PERMISSION_DENIED` without `error_response` is a policy denial, while a failed RPC, including a non-`OK` gRPC trailer, takes the `Error` path governed by `failure_mode_allow`.
The lab's `test_error_response_is_an_error_not_a_denial` checks that the fail-open branch applies only to the error outcome.

The HTTP client (`http_service`) maps `200` to `OK`, `5xx` to `Error`, and other final statuses to `Denied`, passing through the denial status (envoy 1.40.2 source/extensions/filters/common/ext_authz/ext_authz_http_impl.cc, `RawHttpClientImpl::toResponse`).
A `302` is a local denial reply, and `Location` is included by the HTTP client's denial-header matching rules (`ext_authz_http_impl.cc`, `ClientConfig::toClientMatchers`).
On `200` the service can name request headers to strip in the comma-separated `x-envoy-auth-headers-to-remove` field (`RawHttpClientImpl::toResponse` and `ext_authz.h`, `Headers::EnvoyAuthHeadersToRemove`, using the default prefix).
The HTTP client also reports a missing configured cluster or a reset as `Error` (`RawHttpClientImpl::check` and `onFailure`).

### What the service is allowed to change

On `OK` the filter applies mutations in a fixed order (envoy 1.40.2 source/extensions/filters/http/ext_authz/ext_authz.cc, `Filter::onComplete`, `case CheckStatus::OK`):

1. Clear the route cache if configured and the reply proposes a qualifying mutation.
2. Apply `headers_to_set` (overwrite), then `headers_to_add`, `headers_to_append`, and `headers_to_remove`.
3. Save downstream response-header mutations for `encodeHeaders`.
4. Apply query parameter changes to `:path`.

Three behaviors that surprise people:

- The `headers_to_append` loop modifies existing entries only, so legacy `append = true` leaves an absent header absent (`ext_authz_grpc_impl.cc`, `copyHeaderFieldIntoResponse` and `ext_authz.cc`, `Filter::onComplete`).
- The default removal guard ignores pseudo headers and `Host` (`external_auth.proto`, `OkHttpResponse.headers_to_remove` and `ext_authz.cc`, `Filter::onComplete`).
- The filter checks request-header count and bytes after applying header changes and after rewriting `:path`, producing a local `500` and incrementing `request_header_limits_reached` if either limit is exceeded (`headersWithinLimits` and `Filter::onComplete`).

The edge must strip client-supplied identity headers before authorization, and the decision service must explicitly set or remove the canonical identity header on successful checks.
The Python model tests identity-header ownership in `test_client_forged_context_header_survives_unless_the_service_sets_it`.

### Failure modes and the Error path

The `Error` branch increments the `error` counter, records a decision and continues in `shadow_mode`, or applies `failure_mode_allow` (`ext_authz.cc`, `Filter::onComplete`).
Fail-open increments `failure_mode_allowed` and can add `x-envoy-auth-failure-mode-allowed: true` to the request when `failure_mode_allow_header_add` is enabled (`ext_authz.h`, `EnvoyAuthFailureModeAllowed`, using the default prefix).
Fail-closed sends the service's custom reply when supplied, otherwise it uses `status_on_error`.
`status_on_error` defaults to `403 Forbidden` (`ext_authz.proto`, `ExtAuthz.status_on_error`).
Both authorization transports default to `200 ms` (`ext_authz.proto`, `ExtAuthz.services`).
`deny_at_disable` applies when a matched route reaches the filter and its runtime or metadata enablement check disables it (`Filter::decodeHeaders`).
With this guard enabled, Envoy uses `status_on_error` for the local reply, or records the decision in shadow mode.

### Request body, per-route, and the route cache

With `with_request_body`, `decodeHeaders` can return `StopIteration` to buffer data and `decodeData` dispatches the check at end of stream or once a buffer configured for partial messages fills (`ext_authz.cc`, `Filter::decodeData` and `Filter::isBufferFull`).
With partial messages disabled, exceeding the configured buffer limit can produce `413 Content Too Large` before any authorization RPC, regardless of `failure_mode_allow` (`ext_authz.proto`, `BufferSettings.max_request_bytes` and `ext_authz.cc`, `Filter::decodeHeaders`).
For buffered checks, `x-envoy-auth-partial-body` is `true` when the supplied bytes were clipped relative to the decoded buffer at dispatch and `false` otherwise (`check_request_utils.cc`, `setHttpRequest`).
Treat this flag as a statement about the buffered bytes at dispatch.
Envoy excludes the client-supplied value of that header from the check request (`check_request_utils.cc`, `setHttpRequest`).

Per-route configuration can disable the check (`getPerRouteFlags`), override the service (a per-route gRPC or HTTP client), or add `context_extensions` that ride in `AttributeContext.context_extensions`.
Authorization is skipped when no route matches (`ext_authz.cc`, `Filter::getPerRouteFlags`), so account for unmatched and fallback routes when defining the admission boundary.

`clear_route_cache` exists because an `ext_authz` mutation may change which route matches.
With `clear_route_cache: true`, a proposed query mutation qualifies unconditionally, while proposed header sets, appends, and removals qualify if `clear_route_cache_headers` is empty or matches the name case-insensitively (`ext_authz.cc`, `Filter::onComplete` and `shouldClearRouteCache`).
The predicate excludes `headers_to_add` and runs before mutation validation or application.
Envoy's security guidance requires checking whether route changes after authorization would move a request across a policy boundary (`ext_authz_filter.rst`, Security Considerations).

### Request headers the service sees, and why gRPC and HTTP differ

By default, the gRPC service receives request headers subject to the reserved-header and deny-list checks, while the HTTP service receives a fixed subset plus matches from `allowed_headers` (`ext_authz.proto`, `ExtAuthz.allowed_headers` and `check_request_utils.cc`, `setHttpRequest`).
Configuring `allowed_headers` narrows the gRPC service's input as well.
Envoy's HTTP request matcher adds `authorization`, `:method`, `:path`, and `:authority`, and the HTTP client computes `content-length` from the check payload (`check_request_utils.cc`, `toRequestMatchers` and `ext_authz_http_impl.cc`, `RawHttpClientImpl::check`).
`disallowed_headers` takes precedence over `allowed_headers` in the copied header set.
The default map representation merges repeated entries with a bare comma and replaces invalid UTF-8 with `!`, while `encode_raw_headers: true` uses repeated raw entries in `header_map` without either transformation in the check builder (`setHttpRequest`).
The maintainers documented invalid protobuf from non-UTF-8 headers in CVE-2023-27488, affecting `ext_authz`, `ext_proc`, `tap`, `ratelimit`, and the gRPC access log service (GHSA-9g5w-hqr3-w2ph).

### The RateLimit service contract

The service is `envoy.service.ratelimit.v3.RateLimitService` with one unary `ShouldRateLimit(RateLimitRequest) returns (RateLimitResponse)` method (envoy 1.40.2 api/envoy/service/ratelimit/v3/rls.proto, `RateLimitService`).
`RateLimitRequest` has `domain = 1`, repeated `descriptors = 2`, and `hits_addend = 3` (`uint32`).
The ordinary decision contract evaluates all supplied descriptors and returns `OVER_LIMIT` if any descriptor exceeds its limit (`rls.proto`, `RateLimitRequest.descriptors`).
A `RateLimitDescriptor` is `entries = 1` (each `Entry` is `key = 1`, `value = 2`), an optional per-request `limit = 2` override, `hits_addend = 3` (a `UInt64Value` that overrides the request-level addend), and `is_negative_hits = 4` (envoy 1.40.2 api/envoy/extensions/common/ratelimit/v3/ratelimit.proto, `RateLimitDescriptor`).

`RateLimitResponse` is `overall_code = 1`, `statuses = 2` (one `DescriptorStatus` per input descriptor, in order), `response_headers_to_add = 3`, `request_headers_to_add = 4`, `raw_body = 5`, and `dynamic_metadata = 6`.
`Code` is `UNKNOWN = 0`, `OK = 1`, and `OVER_LIMIT = 2`.
Send an explicit `overall_code` because the Envoy client asserts that it differs from `UNKNOWN` (`ratelimit_impl.cc`, `GrpcClientImpl::onSuccess`).
A `DescriptorStatus` is `code = 1`, `current_limit = 2` (a `RateLimit` with `requests_per_unit`, `unit`, optional `unit_multiplier`, and `name`), `limit_remaining = 3`, and `duration_until_reset = 4`.
`Unit` values are `UNKNOWN = 0`, `SECOND = 1`, `MINUTE = 2`, `HOUR = 3`, `DAY = 4`, `MONTH = 5`, `YEAR = 6`, and `WEEK = 7`.
The `quota` fields (`RateLimitResponse.quota = 7`, `DescriptorStatus.quota = 5`) are marked unimplemented in this proto.
Envoy's architecture docs separately describe the quota-based extension with periodic usage reports (`global_rate_limiting.rst`).

The lab compares its encoder for a subset of `RateLimitRequest` fields byte for byte with the pinned protobuf runtime.
The protobuf payload uses base-128 varints with seven payload bits per byte, so `300` encodes as `ac 02`.
Each field's key is `(field_number << 3) | wire_type`, with wire type `2` for length-delimited values and `0` for varints (Protocol Buffers Encoding Guide, Base 128 Varints and Message Structure).
A zero `hits_addend` uses implicit presence and is omitted (Protocol Buffers Encoding Guide, Missing Elements).
The gRPC HTTP/2 record prepends a one-byte compression flag and a four-byte big-endian message length before the protobuf payload (gRPC over HTTP2, Length-Prefixed-Message).

For `domain="edge"`, one `(remote_address, 10.0.0.1)` descriptor, and `hits_addend=2`, the field lengths imply this 38-byte payload layout.
The uncompressed gRPC message prefix is therefore `00 00 00 00 26`.

| Part | Protobuf bytes | Interpretation |
|------|----------------|----------------|
| Domain | `0a 04 65 64 67 65` | Field `1`, 4-byte UTF-8 string |
| Descriptor | `12 1c` | Field `2`, 28-byte submessage follows |
| Entry | `0a 1a` | Field `1` of the descriptor, 26-byte submessage follows |
| Entry key | `0a 0e 72 65 6d 6f 74 65 5f 61 64 64 72 65 73 73` | Field `1`, 14-byte string |
| Entry value | `12 08 31 30 2e 30 2e 30 2e 31` | Field `2`, 8-byte string |
| Addend | `18 02` | Field `3`, varint `2` |

### How the HTTP rate limit filter turns an answer into a response

The filter uses embedded per-route `rate_limits` when present, then embedded filter-level limits, then route and virtual-host policy with the virtual-host inclusion rules (`ratelimit.cc`, `Filter::populateRateLimitDescriptors`).
Actions append entries to each descriptor, and a required action that cannot populate its entry suppresses that descriptor.
An empty descriptor list means the request continues without an RPC (`Filter::initiateCall`).
The `RateLimit.Action` oneof includes `source_cluster`, `destination_cluster`, `request_headers`, `query_parameters`, `remote_address`, `generic_key`, `header_value_match`, deprecated `dynamic_metadata`, `metadata`, `extension`, `masked_remote_address`, `query_parameter_value_match`, and `remote_address_match` (`route_components.proto`).
`remote_address` reads the effective downstream IP from stream info, so configure the trusted-address behavior described in [[Forwarded-Header-RFC-7239-and-X-Forwarded-For-Spoofing]] (`router_ratelimit.cc`, `RemoteAddressAction::populateDescriptor`).
`stage` defaults to `0` and selects route and virtual-host policy entries in the inclusive range `0..10`.
A chain can place different stage instances before and after authorization, while embedded `rate_limits` on the filter or per-filter route config use their own lists (`rate_limit.proto`, `RateLimit.stage`, `RateLimit.rate_limits`, and `RateLimitPerRoute.rate_limits`).

While the rate-limit RPC is pending, `decodeHeaders` returns `StopIteration` and `decodeData` returns `StopIterationAndWatermark` so the stream applies backpressure when its buffer crosses the watermark.
`Filter::complete` then does this (ratelimit.cc):

- `OK`: count `ok`, continue (after copying `request_headers_to_add` into the request).
- `OverLimit`: count `over_limit` and, if `enforced()`, send a local reply with `rate_limited_status`, flag `RateLimited`, and detail `request_rate_limited`.
  In monitoring mode the request continues.
- `Error`: count `error` for a failed RPC, including a deadline, and continue with `failure_mode_allowed` when `failureModeAllow()` is true.
  Otherwise send `status_on_error` (default `500`), flag `RateLimitServiceError`, and detail `rate_limiter_error`.

The filter defaults to a `20 ms` RPC timeout, with `0` disabling the deadline, and `failure_mode_deny` defaults to `false` (`rate_limit.proto`).
`FilterConfig::toErrorCode` maps values below `400` to `429`.
`FilterConfig::toRatelimitServerErrorCode` accepts the numeric range `100..511` and otherwise uses `500`, subject to the configured `HttpStatus` enum (`ratelimit.h` and `envoy/http/codes.h`).
Filter-configured `response_headers_to_add` allows up to `10` entries.
The fallback runtime keys `ratelimit.http_filter_enabled` and `ratelimit.http_filter_enforcing` each default to `100%` (`ratelimit.cc`, `FilterConfig::enabled` and `enforced`).
`failure_mode_deny_percent` supplies a runtime fraction for staging fail-closed enforcement, and deployments can use separate filter instances or chains for routes that need different failure modes (`rate_limit.proto`, `RateLimit` and `RateLimitPerRoute`).

On an `OVER_LIMIT` result, Envoy adds `x-envoy-ratelimited: true` unless disabled, including when the result is monitored without enforcement (`ratelimit.cc`, `Filter::complete`).
Removing the marker can change Envoy retry decisions under the router's retry policy (`retry_state_impl.cc`).
With `enable_retry_after_header`, an enforced `429` gets `Retry-After` when at least one descriptor status is `OVER_LIMIT`.
Envoy takes the largest whole-seconds component of `duration_until_reset`, clamps it to at least `1` second, and preserves a value supplied by the service (`ratelimit.h`, `FilterConfig` and `ratelimit_headers.cc`, `populateRetryAfterHeader`).
`enable_x_ratelimit_headers: DRAFT_VERSION_03` enables `X-RateLimit-Limit`, `X-RateLimit-Remaining`, and `X-RateLimit-Reset`, subject to the selected descriptor's setting.
The descriptor with the smallest remaining allowance and a current limit supplies the leading values, and enabled descriptors contribute policy entries such as `10;w=1;name="per-ip"` (`ratelimit_headers.cc`, `XRateLimitHeaderUtils::populateHeaders`).
The advertised window in seconds uses `30` days for `MONTH` and `365` days for `YEAR`, multiplied by a supplied unit multiplier clamped to at least `1`.
RFC 6585 Section 4 defines `429 Too Many Requests` and permits `Retry-After`, whose HTTP-date and delay-seconds forms are defined in RFC 9110 Section 10.2.3.
See [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]] for the client contract.

A rule with `apply_on_stream_done` can send an accounting RPC from `Filter::onDestroy`, whether or not a request-phase call ran.
Embedded rate-limit rules can use a `%RESP()%` formatter for `hits_addend` to charge a cost known at response time (`route_components.proto`, `RateLimit.HitsAddend` and `ratelimit.cc`, `Filter::encodeHeaders` and `onDestroy`).
CVE-2026-26330 affected `1.36.0` through `1.36.4` and `1.37.0`, with fixes in `1.36.5` and `1.37.1` (GHSA-c23c-rp3m-vpg3).

### The reference RateLimit service: descriptors, windows, and Redis

The reference implementation is a Go gRPC service (`envoyproxy/ratelimit`) that reads YAML config, builds a cache key, and calls Redis (README.md, "Overview").
GitHub's latest published release for the service is `v1.4.0` (2020-03-16, as of 2026-11), while the code described here is pinned to the commit above.

Configuration is a tree per `domain`: each node has a `key`, an optional `value`, an optional `rate_limit` block (`unit`, `requests_per_unit`, optional `name` and `replaces`), `shadow_mode`, and nested `descriptors` (README.md, "The configuration format").
`GetLimit` matches entries in order, checking an exact key and value, then wildcard entries, then the bare key as a default (`src/config/config_impl.go`).
The limit is taken from the final matched node, so an unknown domain, unmatched descriptor, or grouping-only endpoint has no configured limit.
A node with neither `rate_limit` nor children is effectively an allowlist entry, and `unlimited: true` is an explicit form handled in `constructLimitsToCheck`.
`replaces` suppresses a named limit when both limits match descriptors in the same request (`constructLimitsToCheck`).

The reference service uses fixed windows in Redis (`src/limiter/cache_key.go`, `GenerateCacheKey` and `src/redis/fixed_cache_impl.go`, `DoLimit`).

- The Redis key comprises the configured prefix, the domain, the ordered key/value pairs separated by underscores, and the window's start timestamp.
  `share_threshold` can substitute a wildcard pattern for a concrete value.
  For fixed units the bucket starts at `(now / divider) * divider` with integer division, while calendar modes use UTC boundaries and the default weekly start is Thursday (`GenerateCacheKey` and `WeekStartUnix`).
- The Redis pipeline uses `INCRBY` with the effective addend, including zero, followed by `EXPIRE`.
  The TTL is ordinarily one unit, with calendar-month and calendar-year options using time until the window ends and optional jitter below the configured maximum (`pipelineAppend` and `ExpirationSeconds`).
- A counter strictly above `requests_per_unit` produces `OVER_LIMIT` with zero remaining, while a counter at or below the limit produces `OK` with `limit_remaining = requests_per_unit - after`.
  For epoch-aligned windows, `duration_until_reset = divider - now % divider`, while week and calendar modes calculate time until their own next boundary (`GetResponseDescriptorStatus` and `CalculateReset`).
- A present descriptor-level `hits_addend` overrides the request's addend, with zero checking the counter without incrementing.
  Otherwise the service uses `max(1, request.hits_addend)` (`utils.GetHitsAddends`).
- Any over-limit ordinary descriptor can produce an overall `OVER_LIMIT`.
  For quota-mode descriptors, the reference service groups statuses by enforcement scope, treats any over-limit descriptor as exhausting its group, and exhausts quota overall only when every quota group is exhausted.
  Service-wide `SHADOW_MODE` forces the final code to `OK` and records the would-be enforcement (`shouldRateLimitWorker`).
- A positive `LOCAL_CACHE_SIZE_IN_BYTES` enables an in-process cache of over-limit keys.
  Later charges for a cached key skip its Redis update, and the next window uses a new key even if the old cache entry has yet to expire.
  Per-rule shadow mode can still report `OK` for a cached over-limit key (`IsOverLimitWithLocalCache` and `GetResponseDescriptorStatus`).
- `nearLimitThreshold` is the floor of the limit times the configured ratio, computed with a `float32` product.
  The ratio defaults to `0.8` and the threshold contributes to the `near_limit` statistic (`GetResponseDescriptorStatus` and `settings.go`).
- The negative-hits Lua operation floors the counter at zero, and the matching descriptor returns `OK` with remaining capacity and records `total_negative_hits` (`fixed_cache_impl.go`, `DoLimit` and `base_limiter.go`, `GetResponseDescriptorStatusForNegativeHits`).
- An empty domain, an empty descriptor list, or missing configuration raises a `serviceError`.
  Redis failures and service errors are recovered and returned as RPC errors (`ratelimit.go`, `ShouldRateLimit`).

With `STOP_CACHE_KEY_INCREMENT_WHEN_OVERLIMIT=true`, a cached over-limit key suppresses other positive increments, and otherwise a Redis pre-read can suppress charges for descriptors that would stay within their limits when another would exceed its limit (`DoLimit` and `getHitsAddendValue`).
The pre-read and update are separate operations.
With the option off, a rejected request can still charge its other matched descriptors.
Other RLS implementations can preserve the same decision protocol with different counter storage and admission algorithms.

## Numbers and limits

| Quantity | Value | Source or measurement |
|----------|-------|-----------------------|
| `ext_authz` default timeout (gRPC and HTTP) | `200 ms` | ext_authz.proto, `ExtAuthz.services`, Envoy `v1.40.2` |
| `ext_authz` `status_on_error` default | `403` | ext_authz.proto, envoy 1.40.2 |
| `ext_authz` `failure_mode_allow` default | `false` | ext_authz.proto, envoy 1.40.2 |
| `ext_authz` headers selected by the default HTTP matcher | `authorization`, `:method`, `:path`, `:authority`, subject to `disallowed_headers`, plus computed `content-length` of `0` for an empty check body | `toRequestMatchers` and `RawHttpClientImpl::check`, Envoy `v1.40.2` |
| `ratelimit` filter default timeout | `20 ms` (`0` disables the deadline) | rate_limit.proto, Envoy `v1.40.2` |
| `ratelimit` `failure_mode_deny` default | `false` (fail open) | rate_limit.proto, envoy 1.40.2 |
| `ratelimit` `status_on_error` / `rate_limited_status` | `500` / `429` (below `400` coerced to `429`) | rate_limit.proto, ratelimit.h, envoy 1.40.2 |
| `ratelimit` `stage` range and configured response-header cap | `0..10` inclusive and `10` items | rate_limit.proto, Envoy `v1.40.2` |
| Reference service `NEAR_LIMIT_RATIO` | `0.8` | README.md, ratelimit `0060f4cc34b1` |
| Reference service `REDIS_TIMEOUT`, `REDIS_POOL_SIZE` | `10s`, `10` | README.md, ratelimit `0060f4cc34b1` |
| Fixed-window dividers in seconds | `1`, `60`, `3600`, `86400`, `604800`, `2592000`, `31536000` for second through year, with week before month | utilities.go, `UnitToDivider`, reference commit `0060f4cc34b1` |
| Two adjacent fixed windows, each with limit `N` | Up to `2N` admitted across their shared boundary | Reference `GenerateCacheKey` and `GetResponseDescriptorStatus`, plus the model test at `N = 3` |
| Sample `RateLimitRequest` payload size | 38 bytes for the illustrated descriptor and addend | Sum of the field lengths in the protobuf layout above |
| Lab suite | 45 passed in `0.88 s` | Captured command, OS, architecture, and runtime in Worked example |

Fixed windows can admit two windows' worth of work across a boundary, so consider a short-unit rule or a smoother limiter when the upstream has a small burst budget.
See [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]] and [[GCRA-Generic-Cell-Rate-Algorithm-and-Atomic-Redis-Valkey-Lua-Limiters]].
The filter's `20 ms` deadline and the reference service's `10 s` default Redis connection and I/O timeout govern different layers.
With the reference service's default I/O timeout enabled, a Redis operation already handed off can complete and charge usage after Envoy has used its error path (reference README, Request Deadlines).

## Portability

| Axis | Cell | Evidence |
|------|------|----------|
| CPython `3.14.6` | 45 passed | Workspace environment on macOS `27.3` arm64, command below |
| CPython `3.12.16`, `3.13.18`, `3.14.10`, `3.15.2`, and `3.15.2t` | Matrix paused by verification brief | This note reports only the workspace run |
| Pinned Python packages | `protobuf==7.36.2`, `httpx==0.28.1`, `pytest-asyncio==1.4.1.post1` | `labs/uv.lock` and the installed distribution metadata |
| Uvicorn, Hypercorn, Granian | In-process ASGI model | Tests use `httpx.ASGITransport`, with no server transport in the model |
| Envoy authorization fields `error_response`, `shadow_mode`, and `clear_route_cache_headers` | Present in `v1.40.2` | `external_auth.proto` and `ext_authz.proto` |
| Envoy rate-limit field `enable_retry_after_header` | Present in `v1.40.2` | `rate_limit.proto` |
| Envoy downstream HTTP/1.x, HTTP/2, and HTTP/3 over QUIC | A gRPC authorization check can carry `HTTP/1.0`, `HTTP/1.1`, `HTTP/2`, or `HTTP/3` in `HttpRequest.protocol` | `check_request_utils.cc`, `setHttpRequest`, and `utility.cc`, `Utility::getProtocolString` at `v1.40.2` |
| Debian Trixie and Alpine musl containers | Execution paused by verification brief | The captured run was on macOS |

## Worked example

The [lab implementation](../labs/src/api_labs/f17_api_gateways_proxies_and_edge_architecture/decoupled_edge_enforcement.py) and [pytest module](../labs/tests/f17_api_gateways_proxies_and_edge_architecture/test_external_authorization_ext_authz_and_global_rate_limit_filters.py) model the filter decisions and a fixed-window counter in-process.
The model covers authorization outcomes, basic header mutation and validation, shadow decisions, the rate-limit HTTP mapping, descriptor matching, fixed windows, and a pure ASGI chain.
Production-only details described above include body buffering, query mutation, per-route service overrides, wildcard matching, quota groups, Redis, and refunds.

The lab's `run_ext_authz` function maps a decision-service response or a transport failure to a filter outcome.

```python
async def run_ext_authz(
    config: ExtAuthzConfig,
    check: CheckFn,
    method: str,
    path: str,
    host: str,
    raw_headers: Sequence[tuple[str, str]],
) -> FilterOutcome:
    """Apply one ``Check`` answer the way the ext_authz HTTP filter does."""
    request_headers = merge_headers(raw_headers)
    request = build_check_request(config, method, path, host, raw_headers)
    try:
        response = await asyncio.wait_for(check(request), timeout=config.timeout_s)
    except Exception:  # any transport failure or timeout is the Error status
        return _on_error(config, request_headers, None)
    if response.grpc_code == GRPC_OK:
        return _on_ok(config, request_headers, response)
    if response.is_error_response:
        return _on_error(config, request_headers, response)
    status = response.denied_status or 403
    if config.shadow_mode:
        return FilterOutcome("continue", request_headers=request_headers, shadow_decision="denied")
    return FilterOutcome(
        "local_reply",
        status=status,
        reply_headers={"content-type": "application/problem+json"} if response.denied_body else {},
        body=response.denied_body,
        request_headers=request_headers,
    )
```

The model runs an address limit, authorization, then a principal limit keyed on `x-auth-context` before dispatching upstream.
In `test_address_limit_protects_the_authz_service_before_it_is_called`, four requests produce exactly two authorization calls with an address limit of two.

Captured from `labs/` on macOS `27.3` arm64 (Darwin `27.3.0`, build `26C5047e`) with CPython `3.14.6`.

Run `env PYTHONDONTWRITEBYTECODE=1 PYTEST_ADDOPTS='-p no:cacheprovider' uv run --frozen --offline pytest tests/f17_api_gateways_proxies_and_edge_architecture/test_external_authorization_ext_authz_and_global_rate_limit_filters.py -q`.

```text
.............................................                            [100%]
45 passed in 0.88s
```

Tests that carry the claims above: `test_error_fails_closed_by_default_with_status_on_error`, `test_failure_mode_allow_fails_open_and_can_tag_the_request`, `test_error_response_is_an_error_not_a_denial`, `test_append_to_an_absent_header_is_a_noop_and_sets_run_before_appends`, `test_clear_route_cache_headers_restricts_which_mutations_clear_the_cache`, `test_validate_mutations_rejects_crlf_injection_with_500`, `test_fixed_window_admits_a_double_burst_across_the_boundary`, `test_rejected_request_still_increments_its_other_descriptors`, `test_local_cache_stops_counter_updates_once_a_key_is_over_the_limit`, `test_rate_limit_errors_fail_open_by_default_and_closed_when_configured`, and `test_rate_limit_request_bytes_match_the_protobuf_runtime`.
The verification brief paused mutation checks.

## Pitfalls

> [!warning] Authorization-service errors can become allows
> Trigger: `failure_mode_allow: true` on the `ext_authz` filter.
> Impact: CVE-2023-27488 and CVE-2024-23324 caused authorization RPC failures that could allow unauthenticated requests under fail-open policy.
> GHSA-9g5w-hqr3-w2ph lists fixes in `1.22.9`, `1.23.6`, `1.24.4`, and `1.25.3`.
> GHSA-gq3v-vvhj-96j6 lists fixes in `1.26.7`, `1.27.3`, `1.28.1`, and `1.29.1`.
> Fix: use a patched release and keep `failure_mode_allow: false` for protected traffic.
> If traffic requires different failure policies, select a separate filter instance or chain, and strip incoming identity headers before authorization.

> [!warning] Forged identity headers survive an allow
> Trigger: the upstream trusts `x-auth-context` (or any header the authorization service sets), the service sets it only on some paths, and the client can send it.
> Symptom: the upstream can mistake a client-supplied identity header for the result of a successful check, as the in-process outage test demonstrates.
> Fix: strip reserved identity headers in a filter before authorization and have the service consistently set the canonical identity on allowed requests.

> [!warning] Rate limiting fails open while the limiter is slow
> Trigger: the filter's default `20 ms` deadline expires during a Redis slowdown while `failure_mode_deny` is `false`.
> Symptom: the upstream receives traffic admitted on limiter error while Redis operations already handed off can continue charging usage.
> Fix: alert on `error`, `failure_mode_allowed`, and the service's `redis_error`.
> Budget the deadline for the full RPC and cap outstanding Redis work with `REDIS_MAX_INFLIGHT` when needed.
> Set the filter instance's failure policy to match the traffic it protects and use the reference README's Redis failover guidance for I/O and Linux TCP timeouts.

> [!warning] The window boundary lets a client send double the limit
> Trigger: a fixed-window limit of `N` per minute.
> Symptom: each adjacent window has its own allowance, so requests close to their shared boundary can consume both allowances.
> The model test admits six requests split between consecutive clock ticks under a three-per-minute policy.
> Fix: use a shorter rule on a distinct descriptor key, or use a smoother algorithm when one rolling burst bound matters.
> Distinct keys keep the counters separate when the windows share a start timestamp (`GenerateCacheKey`).

> [!warning] Clearing the route cache after authorization
> Trigger: route-affecting state changes after the authorization decision, and the cached route is cleared.
> Symptom: the selected route can require a different authorization decision from the one already made (ext_authz_filter.rst, Security Considerations).
> Fix: complete route-affecting transformations before authorization, and restrict the mutations the decision service may return with `decoder_header_mutation_rules`.
> Where rerouting is required, enforce equivalent authorization on every possible destination.
> `clear_route_cache_headers` controls invalidation by this filter and leaves other filters' invalidation behavior independent.

> [!warning] A rejected request still burns quota on its other descriptors
> Trigger: a request carries several descriptors and one is over its limit.
> Symptom: a rejected request can still charge its other matched descriptors.
> The model test checks that the second descriptor records three charges when two of the three requests exceed the first limit.
> Fix: budget for this accounting or evaluate `STOP_CACHE_KEY_INCREMENT_WHEN_OVERLIMIT`, which adds a Redis pre-read when the local cache has no over-limit match.

> [!warning] Authorization-filter crashes can take down the data plane
> Trigger: a deployment runs affected Envoy code for external-authorization path handling, per-route client teardown, or HTTP client callbacks.
> Symptom: maintainers reported crashes in CVE-2026-73547 (GHSA-87ph-jqwm-pg6r), CVE-2026-47205 (GHSA-mvh9-767w-x47j), and CVE-2026-50572 (GHSA-q8wp-gf7q-m8cv).
> Fix: use a patched release for the installed branch.
> The first and third advisories list `1.36.10`, `1.37.6`, `1.38.4`, and `1.39.1`, and the second lists `1.36.9`, `1.37.5`, and `1.38.3` (as of 2026-11).

## Security and robustness

Threat model: the authorization and rate limit services sit on the critical path of every request, so an attacker's goals are (1) make the decision service return something permissive or error, (2) make it slow so the failure mode decides, (3) make it a bottleneck that denies service to everyone, and (4) forge the inputs or outputs of the decision.

- OWASP API2:2023 (broken authentication) and API5:2023 (broken function level authorization): the failure mode, header trust, and path normalization issues above are examples of these risks at the edge.
  See [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]] and [[Defeating-BFLA-API5-2023-Function-Level-Guards-and-Deny-By-Default-Routers]].
- OWASP API4:2023 (unrestricted resource consumption): bound the cardinality of descriptor values and derive client identity through a trusted-address configuration.
  See [[Unrestricted-Resource-Consumption-API4-2023-Payload-Depth-and-Limit-Guards]] and [[Multi-Tier-Rate-Limiting-Quotas-Concurrency-Limits-and-Cost-Budgets]].
- Untrusted service output: enable `validate_mutations` to reject malformed mutations on the allow path with `500` and the `invalid` counter, and use `decoder_header_mutation_rules` to constrain which request headers the service can change.
  Invalid custom error response attributes fall back to the generic error handling, and invalid header-removal names are ignored (`ext_authz.cc`, `Filter::onComplete` and `validateAndClearInvalidErrorResponseAttributes`).
  Use `enforce_response_header_limits` and `max_denied_response_body_bytes` to bound service-generated response data.
- Use a local rate limit to absorb bursts and a coarse global limit to protect `ext_authz` across replicas, as described in the global rate-limiting architecture overview.
  Keep resource-level authorization where the upstream can evaluate ownership, as discussed in [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]].
- Placement: the Envoy architecture guide recommends authorization early in the chain.
  Ahead of it, limit work to controls that can safely process an unauthenticated request, such as trusted-address derivation and a cheap local limiter.
- Configure `max_request_bytes` according to what the decision service needs because buffering consumes memory before authorization.
  A buffer-limit `413` precedes the authorization error policy.
- Observability: `UnauthorizedExternalService` covers authorization denials and other local authz failures, so use response-code details and the `denied`, `error`, and `invalid` counters to distinguish them.
  Separate `RateLimited` from `RateLimitServiceError`, and track `failure_mode_allowed` for requests forwarded on error.
- Client error contract: give `403` and `429` a machine-readable body if clients depend on it, using `application/problem+json` and the members described in RFC 9457 Section 3.
  `about:blank` uses the HTTP status as the problem type, and the recommended `title` is the status phrase (RFC 9457 Section 4.2.1).
  The emitted `status` must agree with the actual response (RFC 9457 Section 3.1.2).
  Intermediaries can cause a mismatch, and occurrence details should avoid leaking internals (RFC 9457 Section 5).
  The lab's authorization denials demonstrate the problem body shape.
  A production `401` must include a `WWW-Authenticate` challenge (RFC 9110 Sections 11.6.1 and 15.5.2), while the lab models the status and body.
  See [[Problem-Details-for-HTTP-APIs-RFC-9457]].

## The principal's view

The decision a staff-plus engineer makes is where each decision is computed and what the system does when the computer of the decision is unreachable.
External enforcement can unify policy and audit across languages, while adding request-path dependencies and failure-mode decisions for `429` and `403` responses.
See [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]] and [[Service-Mesh-Architecture-Sidecar-vs-Ambient-Mesh-and-East-West-Policy]].

Recommendations, each with its downside:

- Verify signed tokens locally when signed claims suffice and call a policy service for decisions that need current revocation, entitlement, or tenant state.
  Local verification relies on token lifetime and key refresh to bound stale decisions.
  See [[JWKS-Discovery-Caching-Key-Rotation-and-Thundering-Herd-Protection]] and [[API-Authentication-Architecture-Edge-Verification-vs-Zero-Trust-Propagation]].
- Fail closed on authorization errors for protected traffic.
  Choose the limiter's error policy by weighing the upstream capacity it protects against the availability cost of rejecting requests during a limiter outage.
  A local limiter can bound load during a fail-open event, and redundant limiter replicas reduce the availability cost of fail-closed.
- Treat the `200 ms` authorization and `20 ms` rate-limit defaults as timeout bounds and allocate separate budgets against the endpoint SLO.
  Retries can amplify load and may duplicate accounting when the original call committed before timing out.
  See [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]] and [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]].
- Give shared policy services an SLO and assign ownership of descriptor namespaces.
  Review domain and descriptor changes for counter collisions and unbounded cardinality.
- Choose a different mechanism when per-instance limits suffice (local rate limit), when the policy is static and expressible as route matching or RBAC in the proxy, or when the decision must be made after the application knows the user and the resource, which is the application's job (see [[Authorization-Models-Scopes-RBAC-ABAC-and-Zanzibar-ReBAC]]).
- Roll new policy out in shadow using `ext_authz.shadow_mode`, the limiter's per-rule `shadow_mode`, or service-wide `SHADOW_MODE`.
  In authorization shadow mode, `OK` mutations still apply and validation can still reject malformed responses (`ext_authz.proto` and `Filter::onComplete`).
  See [[Shadow-Traffic-Dark-Launches-and-Request-Mirroring-at-the-Gateway]] for request mirroring.

## Interview questions

> [!question] L5: What happens to a request when the `ext_authz` service is down and `failure_mode_allow` is not set?
>
> > [!success]- Answer
> > The RPC fails, so the filter's `Error` path runs.
> > `failure_mode_allow` defaults to `false`, so Envoy sends a local reply with `status_on_error`, which defaults to `403`.
> > The `ext_authz.error` stat increments, and the request never reaches the upstream.
> >
> > Follow-up: how would you tell an outage from a flood of real denials on a dashboard?

> [!question] L5: Why does a `RateLimitRequest` have a list of descriptors, and when is the response `OVER_LIMIT`?
>
> > [!success]- Answer
> > A request can match several independent limits at once (for example per client address and per account), each as one descriptor.
> > The service evaluates all of them and returns one `DescriptorStatus` per descriptor, in order.
> > Under ordinary descriptor enforcement, `overall_code` is `OVER_LIMIT` if at least one descriptor is over its limit.
> >
> > Follow-up: if one descriptor rejects the request, are the counters of the other descriptors still incremented?

> [!question] L5: Why does a `429` response from Envoy carry no `Retry-After`, and how do you add it?
>
> > [!success]- Answer
> > Automatic generation is off by default, while the service can supply `Retry-After` itself.
> > Enable `enable_retry_after_header` to have the filter generate one on an enforced `429` with an over-limit descriptor status.
> > The generated value is the largest whole-seconds reset among the over-limit statuses with a floor of one second, and Envoy preserves the service's value if present.
> > It is defined by RFC 9110 Section 10.2.3, and `429` by RFC 6585 Section 4.
> >
> > Follow-up: why clamp to one second instead of sending `0`?

> [!question] L6: Predict the output of the two configurations below when the authorization service times out.
>
> The model's authorization service exceeds the configured `10 ms` timeout in both cases.
> What do the two calls return?
>
> Simplified excerpt from the lab's timeout tests.
>
> ```python
> cfg_closed = ExtAuthzConfig(timeout_s=0.01, failure_mode_allow=False)
> cfg_open = ExtAuthzConfig(timeout_s=0.01, failure_mode_allow=True)
> ```
>
> > [!success]- Answer
> > The first returns a local `403`, and the second continues with the incoming request headers.
> > The fail-open branch has no policy response to update the request headers, so strip reserved identity headers before the check.
> > `test_chain_authz_outage_fails_closed_or_open_per_config` exercises both outcomes in the model.
> >
> > Follow-up: which controls keep a fail-open request from being mistaken for an authenticated one?

> [!question] L6: Debug this API: after a Redis failover the `429` responses drop to zero and the upstream database is overloaded.
>
> The rate limit service logs show Redis timeouts, and the Envoy filter config sets `domain: edge` and a service endpoint while leaving timeout and error behavior at their defaults.
> What happened, and what do you change?
>
> > [!success]- Answer
> > Calls exceeded the filter's default `20 ms` deadline or returned an RPC error.
> > With `failure_mode_deny: false`, Envoy admits those requests and increments `cluster.<route target cluster>.ratelimit.failure_mode_allowed` when no optional stat prefix is configured.
> > The reference service's default Redis connection and I/O timeout is `10 s`, so outstanding operations can outlive the Envoy deadline.
> > Configure the filter instance with `failure_mode_deny: true` for traffic that requires limiter enforcement, or stage the change with `failure_mode_deny_percent`.
> > Use a local limit for a backstop and use the reference service's I/O timeout, in-flight cap, and Linux TCP timeout controls to bound failover impact.
> >
> > Follow-up: what does failing closed do to a healthy fleet when only one limiter replica is slow?

> [!question] L6: Why is a non-`OK` gRPC `status` inside a delivered `CheckResponse` different from a gRPC error from the call itself?
>
> > [!success]- Answer
> > `GrpcClientImpl::onSuccess` treats a delivered non-`OK` message as `Denied` unless it carries `error_response`, which selects `Error`.
> > `onFailure` maps a failed RPC to `Error`.
> > `failure_mode_allow` applies only to the `Error` outcome, while `shadow_mode` can record a policy denial and continue.
> > A service should therefore reply with a `CheckResponse` for every policy decision and reserve RPC errors for real faults.
> >
> > Follow-up: what does `error_response` add for a service that hit an internal error?

> [!question] L6: Is the limiter broken if a client sees 190 successes in 70 seconds against a policy of 100 requests per minute per API key?
>
> > [!success]- Answer
> > No: it is a fixed window.
> > A minute-aligned Redis bucket uses `(now / 60) * 60` with integer division, so two adjacent windows allow up to 200 successes under the stated assumptions.
> > In the model, the boundary test admits six requests under a three-per-minute rule.
> > A separate per-second descriptor or a smoother admission algorithm bounds short bursts.
> >
> > Follow-up: how does `duration_until_reset` behave for a client right after the boundary?

> [!question] L7+: Design the edge enforcement for a multi-tenant API: where do the address limit, authentication, the per-tenant limit, and the failure modes go, and how do you roll it out safely?
>
> > [!success]- Answer
> > Chain: trusted-address normalization, a cheap `remote_address` limit with a local limiter in front, then authentication (local JWT verification where the decision is stateless, `ext_authz` where it needs state), then a per-tenant limit keyed on a header the authenticator sets and the client cannot.
> > Failure modes: use fail-closed authorization, use a local backstop if the address limiter fails open, and select tenant-limiter filter instances according to the failure policy of the traffic they protect.
> > Shadow policy decisions during rollout, account for successful authorization mutations, and alert on both decision-service errors and rejections.
> > With external authorization this chain can make three request-path calls, and both limit checks may share the same service.
> >
> > Follow-up: what breaks if the per-tenant limit runs before authentication?

> [!question] L7+: How do you preserve authorization when a later Lua filter invalidates the route cache?
>
> > [!success]- Answer
> > Authorization is evaluated against the route visible when the filter runs, so moving a request to a different policy boundary can leave the final route without its required decision (ext_authz_filter.rst, Security Considerations).
> > Move route-affecting mutations before the check, constrain what the authorization service can mutate, and apply equivalent authorization to every route reachable by a necessary rematch.
> > Configure fallback routing deliberately because `getPerRouteFlags` skips the check when no route matches.
> >
> > Follow-up: what is the equivalent hazard when the authorization service sets a routing header?

> [!question] L7+: Why is `hits_addend` per descriptor useful, and what does a zero value mean to the reference service?
>
> > [!success]- Answer
> > Charging by cost lets the request-level `hits_addend` represent bytes, tokens, or query weight.
> > A present per-descriptor addend takes precedence for that descriptor.
> > In the reference service an unset request addend counts as `1`, while a per-descriptor value of `0` means "check without incrementing", and `is_negative_hits` refunds a counter floored at `0`.
> > The Envoy filter can also set the request-level addend from the filter state key `envoy.ratelimit.hits_addend`, and `apply_on_stream_done` charges after the response.
> >
> > Follow-up: how do you avoid double charging if the response-phase call fails?

## Related

Prerequisites: [[Envoy-Outlier-Detection-Passive-Health-Checking-and-Panic-Thresholds]]

Next: [[Backend-for-Frontend-BFF-Aggregation-Fan-Out-and-Partial-Degradation]]

See also: [[API-Authentication-and-Authorization]], [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]], [[Envoy-Proxy-Internals-Listeners-Filter-Chains-HCM-and-Clusters]], [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]], [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]], [[Multi-Tier-Rate-Limiting-Quotas-Concurrency-Limits-and-Cost-Budgets]], [[Problem-Details-for-HTTP-APIs-RFC-9457]], [[Protobuf-Wire-Format-TLV-Tags-Varints-and-ZigZag-Encoding]], [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]], [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]], [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]]

- Lab: `labs/tests/f17_api_gateways_proxies_and_edge_architecture/test_external_authorization_ext_authz_and_global_rate_limit_filters.py`

## Further reading

- [Envoy `external_auth.proto` (v1.40.2)](https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/service/auth/v3/external_auth.proto): the `Check` contract and its status fields.
- [Envoy `ext_authz.proto` filter config (v1.40.2)](https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/http/ext_authz/v3/ext_authz.proto): every knob, with the failure-mode and security notes.
- [Envoy `ext_authz.cc` (v1.40.2)](https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/http/ext_authz/ext_authz.cc): `onComplete` is the ground truth for what each outcome does.
- [Envoy `rls.proto` (v1.40.2)](https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/service/ratelimit/v3/rls.proto): the `ShouldRateLimit` request and response messages.
- [Envoy `rate_limit.proto` filter config (v1.40.2)](https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/http/ratelimit/v3/rate_limit.proto): timeout, failure mode, status, and header options.
- [`envoyproxy/ratelimit` README](https://raw.githubusercontent.com/envoyproxy/ratelimit/0060f4cc34b16e5f7d7669b0885e29b293dd9d85/README.md): configuration format, Redis settings, and the failover guidance.
- [`envoyproxy/ratelimit` `base_limiter.go`](https://raw.githubusercontent.com/envoyproxy/ratelimit/0060f4cc34b16e5f7d7669b0885e29b293dd9d85/src/limiter/base_limiter.go): the fixed-window decision, near-limit, and local cache.
- [Envoy security advisories](https://api.github.com/repos/envoyproxy/envoy/security-advisories): the primary record for CVE-2023-27488, CVE-2024-23324, CVE-2026-26330, and the `ext_authz` crash advisories.
- [RFC 6585](https://www.rfc-editor.org/rfc/rfc6585.html): Section 4 defines `429 Too Many Requests`.
- [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html) defines `Retry-After` in Section 10.2.3, the challenge in Section 11.6.1, and `401` and `403` in Sections 15.5.2 and 15.5.4.
- [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457.html) defines the problem details object used for denial bodies.
- [Protocol Buffers encoding guide](https://protobuf.dev/programming-guides/encoding/) covers varints, length-delimited records, and omitted default values.
- [gRPC over HTTP/2](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md) specifies message framing and RPC status trailers.
