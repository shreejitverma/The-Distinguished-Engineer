---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc9112.txt"
  - "https://www.rfc-editor.org/rfc/rfc9113.txt"
  - "https://www.rfc-editor.org/rfc/rfc7239.txt"
  - "https://www.rfc-editor.org/rfc/rfc6585.txt"
  - "https://www.rfc-editor.org/rfc/rfc6750.txt"
  - "https://www.rfc-editor.org/rfc/rfc7519.txt"
  - "https://www.rfc-editor.org/rfc/rfc8725.txt"
  - "https://www.rfc-editor.org/rfc/rfc9068.txt"
  - "https://www.rfc-editor.org/rfc/rfc8470.txt"
  - "https://www.rfc-editor.org/rfc/rfc8705.txt"
  - "https://www.rfc-editor.org/rfc/rfc9457.txt"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_conn_man/headers.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route_components.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/http/jwt_authn/v3/config.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_filters/local_rate_limit_filter.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/conn_manager_utility.cc"
  - "https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/apis/v1/httproute_types.go"
  - "https://nginx.org/en/docs/http/ngx_http_core_module.html"
  - "https://nginx.org/en/docs/http/ngx_http_auth_request_module.html"
  - "https://nginx.org/en/docs/http/ngx_http_limit_req_module.html"
  - "https://nginx.org/en/docs/http/ngx_http_realip_module.html"
  - "https://docs.aws.amazon.com/apigateway/latest/developerguide/limits.html"
  - "https://docs.aws.amazon.com/apigateway/latest/developerguide/api-gateway-execution-service-limits-table.html"
  - "https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-quotas.html"
  - "https://docs.aws.amazon.com/apigateway/latest/developerguide/api-gateway-request-throttling.html"
  - "https://www.thoughtworks.com/radar/platforms/overambitious-api-gateways"
  - "https://martinfowler.com/articles/microservices.html"
  - "https://microservices.io/patterns/apigateway.html"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://api.github.com/advisories/GHSA-f82v-jwr5-mffw"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-29927"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-22947"
  - "https://blog.cloudflare.com/18-november-2025-outage/"
  - "https://www.rfc-editor.org/rfc/rfc3986.txt"
  - "https://www.rfc-editor.org/rfc/rfc9114.txt"
  - "https://www.rfc-editor.org/rfc/rfc7515.txt"
  - "https://www.rfc-editor.org/rfc/rfc8693.txt"
  - "https://www.rfc-editor.org/rfc/rfc9440.txt"
  - "https://www.rfc-editor.org/rfc/rfc8446.txt"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://docs.python.org/3.11/library/asyncio-task.html#asyncio.timeout"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/network/http_connection_manager/config.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_conn_man/runtime.rst"
  - "https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/v1.6.1/apis/v1/httproute_types.go"
  - "https://raw.githubusercontent.com/jpadilla/pyjwt/2.10.0/CHANGELOG.rst"
  - "https://raw.githubusercontent.com/emmett-framework/granian/v2.8.7/README.md"
  - "https://raw.githubusercontent.com/emmett-framework/granian/v2.8.7/granian/utils/proxies.py"
  - "https://docs.aws.amazon.com/apigateway/latest/developerguide/supported-gateway-response-types.html"
  - "https://docs.aws.amazon.com/apigateway/latest/developerguide/response-transfer-mode.html"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://spring.io/security/cve-2022-22947"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-xcx5-93pw-jw2w"
---

# API Gateway Responsibilities: Edge TLS, Auth Offloading, Rate Limiting, Routing, and Why Putting Business Logic in the Gateway Creates a Distributed Monolith

> [!summary] Claim
> A shared edge gateway should own transport, identity verification, routing, and resource protection, while services own decisions that depend on domain state or schemas so product changes can ship independently.

Part of [API Gateways Proxies and Edge Architecture](README.md) in [API Engineering](../README.md).

## TL;DR

- A gateway plays the origin-server role toward the client and the client role toward an HTTP upstream (RFC 9110 Section 3.7), then applies address limits, path normalization, routing, authentication, subject limits, and body caps before forwarding.
- Reserve the headers that carry verified identity, strip client-supplied copies on every route, and have each upstream authenticate the gateway.
- A schema-aware gateway can reject a valid new service payload with `422 Unprocessable Content` until the gateway changes, tying two teams to one release.
- Uvicorn and Granian wrappers can gate proxy-header trust by peer address, while Hypercorn middleware selects by hop count.
- A single service can often use its reverse proxy for TLS and limits, while client-specific composition belongs with the client team and east-west policy with the service platform.

## Mental model

```mermaid
flowchart TD
    C["Client (untrusted)"] -->|"TLS terminates at edge"| L1["1. Address rate limit<br/>before token verification"]
    L1 --> N["2. Normalize path<br/>route on what you forward"]
    N --> R["3. Route match<br/>segment-boundary prefix, version, method"]
    R --> A["4. Authenticate<br/>pinned alg, iss, aud, exp, typ"]
    A --> L2["5. Subject rate limit<br/>keyed by verified identity"]
    L2 --> B["6. Bound request body"]
    B --> H["7. Strip reserved headers<br/>inject identity and an authenticated assertion"]
    H --> U["Upstream service<br/>verifies assertion, owns object-level authz"]
    U --> D["Service-owned data and business rules"]
    L1 -.->|"429 + Retry-After"| C
    A -.->|"401 with challenge or 403"| C
    U -->|"response: strip Server and internal headers"| C
```

The gateway uses a per-address bucket before token parsing and signature verification, then applies the protected route's scope and a per-subject bucket after authentication.
A public route skips those identity-dependent stages and still applies the body cap and header policy.
Normalize before selecting a route and use the same normalized path for forwarding, with any configured prefix rewrite applied to that result.
The dashed arrows show local responses with `application/problem+json` bodies for the illustrated rejection paths.
The upstream has the data needed to check object ownership, tenant boundaries, pricing, and payload semantics.

## How it works

### What a gateway is, in protocol terms

RFC 9110 Section 3.7 defines a gateway, also called a reverse proxy, as an intermediary that acts as an origin server to the downstream client and translates and forwards requests toward upstream servers.
A gateway may use a different protocol upstream and must meet HTTP user-agent requirements on that side when it uses HTTP to interoperate with third-party servers (RFC 9110 Section 3.7).
The forwarding role determines which HTTP rules apply.

1. An intermediary must remove header and trailer fields named by `Connection`, then remove or replace `Connection` itself (RFC 9110 Section 7.6.1).
   After applying their semantics, it should also remove or replace known connection-specific fields such as `Proxy-Connection`, `Keep-Alive`, `TE`, `Transfer-Encoding`, and `Upgrade`, even if the sender omitted them from `Connection`.
2. An HTTP-to-HTTP gateway must append an appropriate `Via` entry to each request it forwards and may add one to a forwarded response (RFC 9110 Section 7.6.3).
3. An RFC 9110 forwarding proxy must preserve the target URI's path and query except where the forwarding protocol requires a change (RFC 9110 Section 7.7).
   A reverse gateway that exposes one URI space and maps it onto another owns the mapping as part of its public origin contract.

Where the gateway sits relative to its neighbors is covered elsewhere: balancing algorithms in [[Load-Balancing-Algorithms-Round-Robin-Least-Request-P2C-and-Consistent-Hashing]], L4 versus L7 in [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]], the sidecar tier in [[Service-Mesh-Architecture-Sidecar-vs-Ambient-Mesh-and-East-West-Policy]], and the Envoy listener and filter-chain machinery in [[Envoy-Proxy-Internals-Listeners-Filter-Chains-HCM-and-Clusters]].

### Edge TLS termination

Terminating TLS at the gateway changes how it handles protocol translation, forwarding metadata, early data, connection reuse, and client certificates.

**Protocol translation.**
A browser may speak HTTP/2 to the gateway while the services speak HTTP/1.1.
HTTP/2 forbids connection-specific fields such as `Connection`, `Proxy-Connection`, `Keep-Alive`, `Transfer-Encoding`, and `Upgrade` (RFC 9113 Section 8.2.2).
The exception is `TE: trailers` on requests.
An HTTP/1.1 request starts with `method SP request-target SP HTTP-version CRLF`, followed by field lines and a blank `CRLF` (RFC 9112 Sections 2.1, 3, and 5).
HTTP/2 carries request control data as pseudo-fields such as `:method`, `:scheme`, `:authority`, and `:path` before regular fields, compresses the field block with HPACK, and carries message content in DATA frames instead of HTTP/1.1 chunk framing (RFC 9113 Sections 4.3, 6.1, 6.2, 8.1, and 8.3.1).
An HTTP/1.1 sender must omit `Content-Length` when it sends `Transfer-Encoding`, and an intermediary that elects to forward a message containing both removes the received `Content-Length` before forwarding (RFC 9112 Sections 6.2 and 6.3).
Envoy `v1.40.2` removes `Connection` and `Upgrade` and sanitizes `TE` on non-upgrade requests in `ConnectionManagerUtility::mutateRequestHeaders`.
`sanitizeTEHeader` reduces a list with an exact `trailers` entry to that value and removes other nonempty values, while `mutateRequestHeaders` always removes `Keep-Alive`, `Proxy-Connection`, and `Transfer-Encoding` (`source/common/http/conn_manager_utility.cc`).

**Scheme and address facts are lost and must be re-stated.**
Terminating the client connection leaves the next hop with its own transport scheme and peer address.
With `use_remote_address: true`, Envoy `v1.40.2` sets `X-Forwarded-Proto` from the connection or configured PROXY protocol metadata if `xff_num_trusted_hops` is zero or the field is absent.
A nonzero hop count may preserve an existing value, and `scheme_to_set` can override it (`source/common/http/conn_manager_utility.cc`, `ConnectionManagerUtility::mutateRequestHeaders`).

**Early data (0-RTT) turns the gateway into a replay amplifier.**
A request accepted in TLS 1.3 early data can be replayed (RFC 8446 Section 8).
RFC 8470 Section 5.1 requires `Early-Data: 1` when an intermediary forwards a request from early data before completing the client handshake and requires it to preserve an existing `Early-Data` field.
The RFC treats invalid or repeated values as `1` and requires `425 Too Early` for a marked request that cannot be processed safely (RFC 8470 Sections 5.1 and 5.2).
A gateway may forward a request received in early data only if it knows the origin understands `Early-Data` and correctly generates `425` (RFC 8470 Section 6.1).
If support is uncertain, it should wait for the client handshake to complete or send `425`.
The lab applies a conservative method allow-list when `Early-Data` is present, returning `425 Too Early` for methods outside the list.
The test verifies ordinary header forwarding and upstream refusal using in-process requests without a TLS handshake.
A wire gateway must also handle conflicts between intermediary-generated metadata and client-supplied connection options.
The handshake mechanics are in [[TLS-Session-Resumption-0-RTT-Early-Data-and-425-Too-Early]].

**Connection coalescing and SNI-based dispatch.**
An HTTP/2 client may reuse a connection for another authority when the server is authoritative for it, including a certificate valid for that authority on HTTPS (RFC 9113 Section 9.1.1).
A TLS-terminating middlebox that selects the backend using SNI can misdirect coalesced requests.
The origin or its gateway can decline such a request with `421 Misdirected Request` (RFC 9113 Section 9.1.1 and RFC 9110 Sections 7.4 and 15.5.20).
RFC 9110 Section 7.4 recognizes that a mismatch between the target host and the connection can be expected on a connection from a trusted gateway.
An origin must be able to tell the gateway from everyone else.
See [[HTTP-2-Connection-Coalescing-and-421-Misdirected-Request]].

**Client certificates.**
When the gateway terminates client mTLS and opens a separate mTLS connection to the backend, the backend authenticates the gateway certificate.
Carry the original client certificate metadata separately when the application needs it.
RFC 8705 Section 6.5 permits TLS termination at an intermediary and leaves the secure transfer of client certificate metadata outside its scope.
Envoy `v1.40.2` defaults `forward_client_cert_details` to `SANITIZE`, which strips `X-Forwarded-Client-Cert`.
With `SANITIZE_SET`, it replaces the header using the current client certificate on an mTLS connection (`HttpConnectionManager.ForwardClientCertDetails`).
RFC 9440 Sections 2.2 to 2.4 define `Client-Cert` and `Client-Cert-Chain` and require the trusted terminating proxy to sanitize incoming copies, as covered in [[Client-Cert-Header-and-TLS-Terminating-Proxies-RFC-9440]].
For certificate-bound tokens, see [[Sender-Constrained-Tokens-DPoP-RFC-9449-and-mTLS-Binding-RFC-8705]].

Origin-side mTLS adds TLS handshakes and certificate operations in exchange for protecting the second hop and authenticating the gateway.

### Auth offloading: verify once, propagate a fact

The gateway verifies the credential and passes a verified fact (who, which scopes, which tenant) so that services do not each embed a verifier and a key-fetching client.
The lab illustrates a subset of the JWT access-token profile: RFC 9068 Section 2.2 also requires `client_id`, `iat`, and `jti`, and Section 4 covers checks such as negotiated encryption and rejection of `alg: none`.
A compact signed JWT has three base64url segments carrying the protected header, claims payload, and signature, separated by ASCII dots (RFC 7519 Section 3 and RFC 7515 Sections 3.1 and 5.1).
The signature covers the encoded header, a dot, and the encoded payload, so parsing `alg`, `typ`, or `kid` is only a preliminary check until signature verification succeeds.

| Check | Source | Lab behavior |
|---|---|---|
| Algorithm allow-list fixed by the verifier, never taken from the token | RFC 8725 Section 3.1 | `algorithms=["EdDSA"]` rejects `none` and `HS256` with `InvalidAlgorithmError` |
| `typ` identifies an access token as `at+jwt` or `application/at+jwt` | RFC 9068 Sections 2.1 and 4 | a JWT with `typ: JWT` fails with `TypeMismatch` |
| Local key lookup by `kid`, with a configured key set bound to the issuer | RFC 8725 Sections 3.8 and 3.10 | unknown `kid` fails with `UnknownKid` |
| `iss` must match, and keys must belong to that issuer | RFC 8725 Section 3.8, RFC 9068 Section 4 | `issuer=` always passed, `iss` required |
| `aud` must contain this resource | RFC 8725 Section 3.9, RFC 9068 Section 4 | `audience=` always passed, `aud` required |
| Current time must be before `exp`, small leeway allowed | RFC 7519 Section 4.1.4, RFC 9068 Section 4 | the verifier requires `exp` and accepts a configured leeway |

PyJWT's installed implementation is the authority for the verification behavior below.

- Signature verification requires an algorithm list for a raw key and raises `DecodeError` if the list is missing (PyJWT 2.15.1 jwt/api_jws.py, PyJWS.decode_complete).
  With a `PyJWK` and no list, the verifier derives the algorithm from the key, and an algorithm outside the effective allow-list is rejected with `InvalidAlgorithmError` before key preparation (PyJWT 2.15.1 jwt/api_jws.py, PyJWS._verify_signature).
- Omitting `issuer` skips the issuer comparison (PyJWT 2.15.1 jwt/api_jwt.py, PyJWT._validate_iss).
- With `audience=None`, a missing or falsy `aud` passes and a truthy `aud` raises `InvalidAudienceError` (PyJWT 2.15.1 jwt/api_jwt.py, PyJWT._validate_aud).
- With signature verification enabled and default claim options, time checks run only for claims present in the payload.
  Use `options={"require": [...]}` to require named claims (PyJWT 2.15.1 jwt/api_jwt.py, PyJWT._validate_claims and PyJWT._validate_required_claims).
- The expiration check rejects when `exp <= now - leeway` (PyJWT 2.15.1 jwt/api_jwt.py, PyJWT._validate_exp), consistent with RFC 7519 Section 4.1.4.
- The JWS header validator checks `kid` and `crit` when present.
  The application checks the access-token `typ` and performs its own key selection (PyJWT 2.15.1 jwt/api_jws.py, PyJWS._validate_headers).

Envoy `v1.40.2` compares `iss` when a provider specifies `issuer` and skips audience checks if the provider supplies no `audiences` and the verification rule supplies no override (`jwt_authn/v3/config.proto`, `JwtProvider` and `ProviderWithAudiences`).
The default `clock_skew_seconds` is `60`, remote JWKS `cache_duration` is 10 minutes, and asynchronous refresh defaults to a 1 second `failed_refetch_duration`.
`forward` defaults to `false` and removes successfully verified tokens extracted from headers or query parameters, while tokens extracted from cookies are unaffected.
`forward_payload_header` sends the verified JSON payload in base64url and `claim_to_headers` copies selected claims.
Apply the header trust policy on routes that can reach the service without this filter too.
The key-distribution side is in [[JWKS-Discovery-Caching-Key-Rotation-and-Thundering-Herd-Protection]], the cryptographic traps in [[JWT-Cryptographic-Pitfalls-and-RFC-8725-Best-Current-Practices]], and the edge-versus-propagation decision in [[API-Authentication-Architecture-Edge-Verification-vs-Zero-Trust-Propagation]].

**Error semantics.**
A server generating `401 Unauthorized` must send a `WWW-Authenticate` challenge (RFC 9110 Section 15.5.2).
RFC 6750 Sections 2 and 3 distinguish missing or unsupported authentication, which should yield a challenge without an `error` parameter, from malformed requests, invalid tokens, and insufficient scope.
The recommended mappings are `400 Bad Request` with `invalid_request`, `401 Unauthorized` with `invalid_token`, and `403 Forbidden` with `insufficient_scope`, optionally naming the required `scope`.
A Bearer client must use at most one token transmission method per request.
The lab reads the `Authorization` field, treats duplicate fields as `invalid_request`, and records causes like `auth:ExpiredSignatureError` in a counter while returning the generic `invalid_token` code.
An origin that wants to hide a resource's existence may answer `404` instead of `403` (RFC 9110 Section 15.5.4), which matters for the object-level checks that cannot live in the gateway.
The authentication scheme name is case-insensitive (RFC 9110 Section 11.1), so `bearer` and `Bearer` must both work.

**Propagating the fact.**
After verification, the lab injects `x-auth-subject` and `x-auth-scopes`, adds `x-auth-tenant` when present, and drops the bearer token by default.
It forwards `x-internal-assertion: v1.<unix-seconds>.<hex HMAC-SHA256>`.
The MAC input is the UTF-8 encoding of a compact JSON array `["v1", service, subject, scopes, tenant, issued_at]`, with sorted scope strings joined by spaces and an absent tenant encoded as an empty string.
JSON preserves field boundaries and the receiver verifies the MAC against its own service name.
The default acceptance range is an assertion age of `-2 <= age <= 30` seconds.
The lab uses one HMAC key and does not bind the assertion to a request or prevent replay in that window.
`authenticate_gateway_calls` refuses requests without a valid assertion.
The lab guard returns a bare `401`, so it does not model the required HTTP challenge for a production `401` (RFC 9110 Section 15.5.2).
Use authenticated transport alongside the assertion, or forward the original token for end-to-end verification or exchange it for a narrower token per [[Service-to-Service-Identity-Client-Credentials-and-Token-Exchange-RFC-8693]].
With nginx `auth_request`, a subrequest returning `2xx` allows access, `401` or `403` denies access, and any other status is an error.
On `401`, nginx passes along the subrequest's `WWW-Authenticate` field (`ngx_http_auth_request_module`, as of 2026-11).
The Envoy equivalent, and why it exists as a separate protocol, is in [[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]].

### The header trust boundary

The upstream treats certain headers as facts: who the caller is, what address they came from, whether the connection was encrypted, whether the request already passed a check.
The service should accept derived facts from its authenticated gateway after the gateway has discarded client-supplied copies of the fields it owns.

**Reserved namespaces.**
Envoy `v1.40.2` removes configured `internal_only_headers` and specified `x-envoy-*` control fields from external requests before normal filter processing.
Some built-in fields are removed only at the edge (`RouteConfiguration.internal_only_headers` and `ConnectionManagerUtility::cleanInternalHeaders`).
The lab drops every incoming field with an `x-auth-` or `x-internal-` prefix before it injects identity, allowing a service to add a field under that prefix without expanding a per-field deny-list.
The allow-list endpoint of this idea is to forward only headers a route declares, at the cost of breaking custom client headers.

**Client address.**
RFC 7239 Section 8.1 describes `Forwarded` as mutable by every hop, including the client, so a trusted peer alone does not authenticate the portion of the chain that preceded that peer.
Trust forwarding metadata only from a configured proxy peer and walk the chain according to the insertion policy of that proxy and its trusted predecessors.

| Implementation | Rule | Source |
|---|---|---|
| Envoy `v1.40.2` | With `use_remote_address: true`, use the peer at zero trusted hops or the Nth entry from the right for N trusted hops, falling back to the peer if unavailable. With the default `false` and ordinary XFF detection, select the `(N+1)`th entry from the right and leave the chain unchanged, also falling back to the peer if the entry is unavailable. | `headers.rst` and `ConnectionManagerUtility::mutateRequestHeaders` |
| nginx realip | `set_real_ip_from` defines trusted peers, while `real_ip_header` chooses the source field (default `X-Real-IP`). For a trusted peer and `real_ip_recursive on`, nginx uses the last non-trusted address in the field. | `ngx_http_realip_module` docs (as of 2026-11) |
| Uvicorn `0.54.0` | With proxy headers enabled, a configured peer allow-list gates the lookup, with right-to-left selection and a leftmost fallback when all entries are trusted. The Config default is `127.0.0.1,::1` unless overridden by `FORWARDED_ALLOW_IPS`. | (Uvicorn 0.54.0 uvicorn/config.py, Config.__init__) and (Uvicorn 0.54.0 uvicorn/middleware/proxy_headers.py, ProxyHeadersMiddleware.__call__ and _TrustedHosts.get_trusted_client_address) |
| Hypercorn `0.18.0` | The opt-in wrapper defaults to `mode="legacy"` and `trusted_hops=1`. It selects the configured position from the right, without checking the peer. Modern mode prefers `Forwarded` and otherwise falls back to the legacy fields. | (Hypercorn 0.18.0 hypercorn/middleware/proxy_fix.py, ProxyFixMiddleware and _get_trusted_value) |
| Granian `2.8.7` | The server has no automatic forwarding-header setting. The opt-in ASGI wrapper uses a peer allow-list (default `127.0.0.1`) and scans `X-Forwarded-For` from the right, with a leftmost fallback if all entries are trusted. | Tagged README and (Granian 2.8.7 granian/utils/proxies.py, wrap_asgi_with_proxy_headers and _Forwarders.get_client_host) |

Restrict access to a Hypercorn deployment using hop-count middleware to the known proxy path, since the middleware assumes the configured chain length belongs to that topology.
Uvicorn and Granian's wrapper also support `*`, which trusts every peer and selects the leftmost forwarded entry.
The lab's `resolve_client_ip` checks the socket peer against trusted CIDRs, parses all entries as bare IP addresses, and chooses the rightmost untrusted address or the leftmost if all are trusted.
Malformed entries fall back to the peer.
For an untrusted peer the gateway regenerates `X-Forwarded-For` from the peer address.
For a trusted peer it appends the peer address to the existing chain.
Consumers still need a trust rule when reading any earlier entries.
With `use_remote_address: true` and `skip_xff_append: false`, Envoy appends the peer address to the existing chain, using its local address for a loopback peer (`ConnectionManagerUtility::appendXff`).
See [[Forwarded-Header-RFC-7239-and-X-Forwarded-For-Spoofing]] for how forwarding trust affects the limiter's address key.

**`Via` and request ids.**
The lab appends `<http_version> <gateway_name>` to request `Via` (RFC 9110 Section 7.6.3) and replaces a client request ID unless `trust_inbound_request_id` is set and the value passes validation.
Envoy `v1.40.2` replaces external request IDs by default through `preserve_external_request_id: false`.
On a forwarded response, the `Via` protocol version describes the received upstream response, which the lab cannot represent with an in-process callable (RFC 9110 Section 7.6.3).
A client-chosen correlation ID can collide with another request's trace, so generate one at the edge unless it came from a trusted hop.

**Response side.**
The lab strips hop-by-hop response fields, fields named by the upstream's `Connection`, both reserved namespaces, `Server`, and `X-Powered-By`.
It recalculates `Content-Length` from the buffered bytes and adds `Via` and `x-request-id`.
A production HTTP adapter must apply method- and status-specific body and `Content-Length` rules, including `HEAD`, `204`, and `304` (RFC 9110 Sections 8.6 and 9.3.2 and RFC 9112 Section 6.3).
RFC 7239 Section 8.2 recommends keeping `Forwarded` out of responses because it can expose the proxy chain.
The lab strips `Forwarded` on requests and does not explicitly scrub it on responses.

### Routing

Define the request attributes and precedence the router uses, and make the authorization policy follow the final route.

**Segment-boundary prefixes.**
`/v1/orders` must match `/v1/orders` and `/v1/orders/9` but not `/v1/ordersx`.
In Kubernetes Gateway API `v1.6.1`, `PathPrefix` is case-sensitive and compares complete path elements (`apis/v1/httproute_types.go`, `PathMatchPathPrefix`).
String-prefix matching can apply a broader route's policy to a distinct sibling path.

**Precedence.**
Gateway API `v1.6.1` ranks exact paths first, then longest path prefixes, method matches, most matching header conditions, and most matching query conditions.
Regex path precedence is implementation-specific.
Ties across routes go to the oldest creation timestamp and then lexicographic `{namespace}/{name}`, with ties within a route resolved by rule list order (`HTTPRouteRule.Matches`).
In nginx, an exact `location` ends the search.
Otherwise nginx remembers the longest prefix, searches regex locations in configuration order, and uses the first matching regex or falls back to the prefix.
The `^~` modifier on the longest prefix suppresses the regex search (`ngx_http_core_module`, as of 2026-11).
Regex-over-prefix precedence is the classic way a later-added regular expression silently steals traffic from a longer prefix.
The lab picks the longest prefix and rejects duplicate prefixes at construction.

**Route on what you forward.**
Match and authorize against the same path representation that will be forwarded, apart from reviewed route rewrites.
In Envoy `v1.40.2`, `normalize_path` runs before filters and route matching and updates upstream `:path`.
With the legacy validator, the unset default depends on the `ENVOY_NORMALIZE_PATH_BY_DEFAULT` build define and the `http_connection_manager.normalize_path` runtime key.
`merge_slashes` defaults to `false`, and the legacy escaped-slash action defaults through runtime to `KEEP_UNCHANGED`, with `REJECT_REQUEST` available.
A configured typed header validator can take over these responsibilities (`http_connection_manager.proto` and `source/extensions/filters/network/http_connection_manager/config.cc`).
The lab rejects escaped slashes and backslashes and literal or escaped NUL, decodes percent-encoded dots, resolves dot segments, and merges repeated slashes.
RFC 3986 Sections 5.2.4 and 6.2.2 distinguish dot-segment removal from percent-encoding normalization, and slash merging here is a separate lab policy.
ASGI HTTP exposes a decoded `scope["path"]` and optionally exposes the original path bytes as `scope["raw_path"]`, excluding the query (ASGI HTTP and WebSocket spec, HTTP Connection Scope).
Uvicorn prepends `root_path` to both fields (Uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.handle_events) (Uvicorn 0.54.0 uvicorn/protocols/http/httptools_impl.py, HttpToolsProtocol.on_headers_complete).
The in-process HTTPX transport gets `path` from the parsed URL and removes the query from `request.url.raw_path` (HTTPX 0.28.1 httpx/_transports/asgi.py, ASGITransport.handle_async_request).
A decoded path cannot distinguish an escaped slash from a literal slash.
A production gateway that must reject escaped separators needs raw path bytes or equivalent validation before decoding, while the lab falls back to the decoded path when raw bytes are absent.
Include the request authority in route selection for a multi-host edge, and give unmatched authorities an explicit rejection policy (RFC 9110 Sections 7.2 and 7.4).

**Versions, methods, rewrites.**
Prefix routing can send `/v1/orders` and `/v2/orders` to different upstreams using request metadata.
See [[API-Versioning-Strategies-URI-Header-Media-Type-and-Channel-AIP-185]] for the public versioning policy.
The lab returns `405 Method Not Allowed` with `Allow` for a matched path with an unsupported method, and `404 Not Found` for an unmatched path (RFC 9110 Sections 15.5.5 and 15.5.6).
`rewrite_prefix` replaces just the leading prefix matched by the selected route, leaving the suffix and query intact.

### Rate limiting at the edge

Two limiters, in this order:

1. By client address before routing and token verification, limiting verifier work that unauthenticated traffic can trigger.
2. By verified subject after authentication, so a credentialed client keeps the same quota when its network address changes.
   Use an issuer-qualified subject if the verifier accepts multiple issuers (RFC 7519 Section 4.1.2).

In the recorded test run, a burst of 3 across 10 malformed bearer requests produced three `401` responses, seven `429` responses, and three calls to `JwtVerifier.verify` (`test_address_limit_rejects_garbage_tokens_before_any_signature_check`).
The counter measures verifier entry, and in this case malformed tokens fail before signature verification.
The algorithm is a token bucket (`TokenBucket.take(now, cost)` refills `elapsed * rate` capped at `burst`, returns `0.0` on success and otherwise the seconds until `cost` tokens exist), kept per key in a `KeyedLimiter` backed by an `OrderedDict` with LRU eviction.
LRU eviction bounds memory but resets a key's burst when it returns, weakening enforcement under high key churn.
The lab returns `429 Too Many Requests` with `Retry-After` rounded up to a positive number of seconds.
RFC 6585 Section 4 makes `Retry-After` optional, forbids caching a `429`, and leaves the key and counting algorithm to the server.
RFC 9110 Section 10.2.3 allows either a non-negative integer in seconds or an HTTP date.
nginx `limit_req` uses a leaky bucket with `burst` defaulting to zero, and `nodelay` or `delay=` controls delay within the allowed burst.
It defaults to `503 Service Unavailable` on rejection and can configure `429` with `limit_req_status` (`ngx_http_limit_req_module`, as of 2026-11).
Envoy `v1.40.2` uses a token bucket per process by default or per downstream connection if configured and defaults to `429` when enforced (`local_rate_limit_filter.rst`).
AWS API Gateway uses a token bucket across APIs in an account and Region, with the Region-dependent defaults in the table below (as of 2026-11).
Independent per-instance buckets multiply the available allowance as replicas are added.
A coordinated limiter buys a shared budget at the cost of state coordination and, if checked remotely on each request, another round trip ([[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]], [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]], and [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]]).

### The rest of the edge job

Size and time bounds belong here too, because they protect the gateway first.
The lab returns `413 Content Too Large` for a declared `Content-Length` over the cap before reading the body, and counts ASGI body bytes as they arrive, allowing a body exactly at the limit (RFC 9110 Section 15.5.14).
The server owns wire framing and removes any chunk framing before ASGI delivery (RFC 9112 Section 7.1 and ASGI HTTP and WebSocket spec, Request).
The lab wraps the upstream callable with `asyncio.timeout(route.timeout_s)`.
It maps `TimeoutError` to `504 Gateway Timeout`, other exceptions to a generic `502 Bad Gateway`, and a final status outside `200..599` to `502` (RFC 9110 Sections 15.1, 15.2, 15.6.3, and 15.6.5).
The timeout starts after the gateway reads and buffers the body, so a production edge also needs a receive deadline and a budget for buffered bytes across concurrent requests.
For retries, cap attempts within the end-to-end deadline and require idempotent semantics or deduplication when the upstream may already have applied the request (RFC 9110 Section 9.2.2).
How these timeouts compose with retries in other tiers is [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]].
Related edge controls include [[Edge-Caching-and-CDN-Shielding-for-Dynamic-and-Public-APIs]], [[Shadow-Traffic-Dark-Launches-and-Request-Mirroring-at-the-Gateway]], and [[Envoy-Outlier-Detection-Passive-Health-Checking-and-Panic-Thresholds]].
For parser agreement across tiers, see [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]].

### What does not belong, and the mechanism of the distributed monolith

A service is independently deployable when changing it does not require changing anything else in lockstep.
Whatever the gateway learns about a service's contract makes the gateway part of that contract.
The lab demonstrates this with `orders_v1_hook`, a gateway-resident validator and rewriter that knows the orders request shape.
The old client body `{"sku": "A", "qty": 2, "shipping_zip": "10001"}` reaches the upstream as `{"sku": "A", "quantity": 2, "ship_to": {"zip": "10001"}}`.
The new client body `{"sku": "A", "qty": 2, "ship_to": {"postcode": "10001"}, "gift_note": "hi"}` receives `422 Unprocessable Content` at the hook-bearing gateway.
The hook-free route forwards the original bytes and the test upstream returns `201 Created` (RFC 9110 Sections 15.3.2 and 15.5.21).
`hooked_upstreams(routes)` inventories services with gateway body hooks, making this form of coupling visible in configuration review.
The schema hook demonstrates release coupling and also illustrates its operational costs.

- **Release coupling.** A service contract change that conflicts with the hook needs a coordinated gateway rollout, so the slower release process bounds delivery.
- **Shared blast radius.** Gateway configuration and generated inputs can affect every workload that uses the shared edge.
  On 2025-11-18 at 11:20 UTC, Cloudflare began seeing failures after a database permissions change doubled the size of a generated Bot Management feature file.
  The FL2 proxy panicked and returned `5xx` when the file exceeded a preallocated limit of 200 features, compared with roughly 60 in normal use.
  Core traffic was largely normal by 14:30 UTC and all systems by 17:06 UTC (Cloudflare postmortem).
  Validate generated input against the consumer's limits and stage rollout so failure can be contained to a canary cell.
- **Expertise and testability.** The Thoughtworks Technology Radar lists Overambitious API Gateways as Hold in every edition shown on its entry, from Nov 2015 through May 2018 (as of 2026-11).
  It highlights the specialist tooling and shared points of scaling and control introduced by domain logic and orchestration in middleware.
- **Lineage.** Fowler and Lewis describe how elaborate service-bus logic can centralize message transformation and business rules, and recommend giving services ownership of those rules.
  RFC 9110 Section 7.7 separately warns about semantic transformations of critical or integrity-protected content.

Admit shared edge policy when its mechanism is reusable, its configuration is declarative, and it can operate on request metadata and explicitly owned platform state.
Individual routes can select different audiences, scopes, limits, and destinations without embedding service code.
Body limits may inspect bytes and rate limiting needs counters, so neither statelessness nor identical settings across services is a requirement.

| Concern | At the gateway? | Why |
|---|---|---|
| TLS termination, certificate rotation | Yes | Shared mechanism with certificate policy per hostname |
| Token signature, `iss`, `aud`, `exp`, `typ` | Yes | Public keys and expected claims can be provisioned as policy |
| Coarse scope per route (`orders:read`) | Yes | A static route attribute |
| Per-address and per-subject rate limits | Yes | Protects the tier itself |
| Path normalization, version routing | Yes | Routing is its job |
| Object ownership ("is order `o2` Alice's?") | No | Needs the service's data. See [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]] |
| Which fields a request may set | No | Needs the service's schema. See [[Defeating-BOPLA-and-Mass-Assignment-API3-2023-Strict-Input-Output-Schemas]] |
| Pricing, eligibility, workflow rules | No | Domain logic with its own release cadence |
| Fan-out and response composition per client | Not in the shared gateway | A BFF owned by the client team: [[Backend-for-Frontend-BFF-Aggregation-Fan-Out-and-Partial-Degradation]] |
| Service-to-service policy | Not at the edge | The mesh tier |

Object-level authorization still belongs at the service even after the gateway grants the route's `orders:read` scope (OWASP API1:2023).
The lab contains separate upstream handlers to illustrate the ownership check, and the comparison case was outside the captured run.
See [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]].

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| API Gateway (AWS) account throttle, default | 10,000 requests per second with bucket capacity of 5,000 requests, or 2,500 and 1,250 respectively in the 13 Regions listed on the Developer Guide quotas page | AWS API Gateway quotas page (as of 2026-11) |
| API Gateway REST API integration timeout | 50 ms to 29 s for the listed standard quotas. Regional and private REST APIs may raise the upper limit with a possible reduction in the account's Region-level throttle quota. | AWS REST API quotas table (as of 2026-11) |
| API Gateway HTTP API integration timeout | 30 s maximum, not increasable | AWS HTTP API quotas (as of 2026-11) |
| API Gateway payload size | 10 MB (REST and HTTP APIs) | AWS quotas pages (as of 2026-11) |
| API Gateway header size | REST 20,480 bytes combined including names, values, whitespace, and line terminators. Private REST 8,000 bytes combined per its separate row. HTTP API 10,240 bytes for the request line and header values. | AWS quotas pages (as of 2026-11) |
| Envoy `max_request_headers_kb` | 60 KiB by default with a runtime override, valid range `1..8192`, and excess yields `431 Request Header Fields Too Large`. Codecs may also apply per-field limits. | HCM proto, Envoy `v1.40.2` and RFC 6585 Section 5 |
| Envoy `stream_idle_timeout` | default 5 minutes | HCM proto, Envoy `v1.40.2` |
| Envoy `request_timeout`, `request_headers_timeout` | disabled when unset or 0 | HCM proto, Envoy `v1.40.2` |
| Envoy route `timeout` | 15 s by default, from completion of the downstream request until completion of the upstream response, including retries | `route_components.proto`, `RouteAction.timeout`, Envoy `v1.40.2` |
| Envoy `jwt_authn` clock skew, remote JWKS cache, asynchronous refetch after failure | 60 s, 10 min, 1 s | `jwt_authn/v3/config.proto`, Envoy `v1.40.2` |
| nginx `limit_req` burst | default 0 | `ngx_http_limit_req_module` docs (as of 2026-11) |
| PyJWT `leeway` | default 0 seconds | (PyJWT 2.15.1 jwt/api_jwt.py, PyJWT.decode) |
| Lab assertion age range | Maximum age 30 s, with up to 2 s future clock skew | `edge_gateway.py`, `authenticate_gateway_calls(ttl_s=30)` and `verify_assertion(skew_s=2)` |
| Lab verification run | 48 passed, 2 deselected in 0.33 s | Exact command and machine in Worked example (as of 2026-11) |

The Envoy values apply to the cited release and the AWS values refer to service quotas documented as of 2026-11.
The test duration is elapsed pytest time for an in-process harness with an injectable clock.

## Portability

| Dimension | Result | Proof |
|---|---|---|
| CPython 3.14.6 (macOS arm64) | 48 passed, 2 deselected | single run recorded in Worked example |
| CPython 3.12.16, 3.13.18, 3.15.2, 3.15.2t and Debian Trixie and Alpine | not run | matrix and container checks paused by the 2026-11-11 instruction |
| `asyncio.timeout` for upstream deadlines | Python added it in 3.11 and the workspace floor is 3.12 | Python 3.11 `asyncio` reference and `labs/pyproject.toml` `requires-python = ">=3.12,<3.16"` |
| PyJWT `2.15.1` verification rules | installed implementation checked as described above | the selected tests exercise the lab's verifier configuration on 3.14.6 |
| PyJWT `2.10.0` | release added validation for `sub` and `jti` when present | PyJWT `2.10.0` changelog |
| Uvicorn `0.54.0` vs Hypercorn `0.18.0` proxy trust | peer-address allow-list versus configured hop count | installed sources cited above |
| Granian `2.8.7` proxy-header handling | peer-address allow-list in the opt-in ASGI wrapper | tagged README and installed `granian/utils/proxies.py` |
| HTTP/1.1 to HTTP/2 translation | remove connection-specific fields and allow only `TE: trailers` in a request | RFC 9113 Section 8.2.2 |
| HTTP/3 over QUIC | remove connection-specific fields when translating from HTTP/1.x, with only `TE: trailers` permitted on requests | RFC 9114 Sections 3 and 4.2 and [[HTTP-3-Framing-and-QPACK-Header-Compression-RFC-9114]] |
| Envoy `v1.40.2` | pin the documented fields and check build, runtime, and validator configuration for effective path policy | tagged proto and implementation cited above |
| nginx and AWS behavior | as documented on the cited pages | docs only, no live instance run |

## Worked example

Read the [implementation](../labs/src/api_labs/f17_api_gateways_proxies_and_edge_architecture/edge_gateway.py) and its [pytest module](../labs/tests/f17_api_gateways_proxies_and_edge_architecture/test_api_gateway_architecture_responsibilities_and_anti_patterns.py).
`EdgeGateway` is a pure ASGI app with in-process async upstreams and injectable clocks for the limiters and assertions.
PyJWT uses wall-clock time for expiration checks, and the tests mint tokens relative to wall-clock time while controlling the limiter and assertion clocks separately.

Simplified excerpt of `JwtVerifier.verify`, showing the application-level `typ` check, configured key selection, and the four claims required by the lab.

```python
def verify(self, token: str) -> Claims:
    self.verifications += 1
    try:
        header = jwt.get_unverified_header(token)
        typ = header.get("typ")
        if not isinstance(typ, str) or typ.lower() not in {"at+jwt", "application/at+jwt"}:
            raise AuthError(401, "invalid_token", "TypeMismatch")
        kid = header.get("kid")
        key = self._keys.get(kid) if isinstance(kid, str) else None
        if key is None:
            raise AuthError(401, "invalid_token", "UnknownKid")
        payload = jwt.decode(
            token,
            key,
            algorithms=self._algorithms,
            audience=self._audience,
            issuer=self._issuer,
            leeway=self._leeway_s,
            options={"require": ["exp", "iss", "aud", "sub"]},
        )
    except jwt.PyJWTError as exc:
        raise AuthError(401, "invalid_token", type(exc).__name__) from exc
    ...  # scope and tenant claim types, header-safe characters, then return Claims
```

Simplified excerpt of the pipeline order in `EdgeGateway._handle`.

```python
wait = self._ip_limiter.check(client_ip)             # 1. cheap, pre-auth
if wait > 0:
    return self._limited("ip", wait)
path = normalize_path(raw_path)                       # 2. route on what you forward
route = match_route(self._routes, path)               # 404 on miss, 405 on disallowed method
if not route.public:
    claims = self._authenticate(headers, route)       # 4. 400 / 401 / 403 here
    wait = self._subject_limiter.check(claims.subject)  # 5. post-auth, per identity
    if wait > 0:
        return self._limited("subject", wait)
# 6. size cap, body hook (the anti-pattern), then forward with sanitized headers
```

Simplified excerpt of `resolve_client_ip`, showing how it derives an address from a trusted proxy chain.

```python
if not any(peer_ip in net for net in trusted):
    return str(peer_ip)                 # untrusted peer: ignore the header entirely
hops = [hop.strip() for value in xff_values for hop in value.split(",") if hop.strip()]
try:
    addresses = [ipaddress.ip_address(hop) for hop in hops]
except ValueError:
    return str(peer_ip)
for address in reversed(addresses):
    if not any(address in net for net in trusted):
        return str(address)             # first untrusted entry from the right
return str(addresses[0]) if addresses else str(peer_ip)
```

Captured output from `labs/` on macOS 27.3 arm64 (Darwin 27.3.0, build 26C5047e), with CPython 3.14.6.
The one recorded run selected defensive cases and deselected the two contrast cases that exercise deliberately unprotected paths.

The following command is a simplified excerpt of the capture script with the same pytest arguments.

```zsh
PYTHONDONTWRITEBYTECODE=1 UV_CACHE_DIR=../.verify-tmp/uv uv run --frozen --no-sync pytest -p no:cacheprovider \
    tests/f17_api_gateways_proxies_and_edge_architecture/test_api_gateway_architecture_responsibilities_and_anti_patterns.py -q \
    -k 'not test_dot_segments_cannot_smuggle_a_request_past_the_route_that_authorized_it and not test_a_valid_token_and_scope_do_not_imply_access_to_the_object'
```

```text
................................................                         [100%]
48 passed, 2 deselected in 0.33s
```

The module defines 44 test functions, including one parametrized with seven claim cases.
Selected assertions and the controls they cover are listed below.

| Test | What the assertions check |
|---|---|
| `test_dot_segments_cannot_smuggle_a_request_past_the_route_that_authorized_it` | Source inspection confirms that the normalized path selects neither the original route nor an upstream. This contrast test was deselected. |
| `test_address_limit_rejects_garbage_tokens_before_any_signature_check` | Checks statuses `[401] * 3 + [429] * 7`, `verifications == 3`, and `Retry-After: 1` with the fake clock. |
| `test_untrusted_peer_rotating_forwarded_for_cannot_evade_the_address_limit` | Checks that address-based refusal continues when an untrusted peer varies the forwarding header. |
| `test_client_supplied_identity_headers_are_replaced_by_verified_ones` | the service sees exactly one `x-auth-subject: alice` and a valid assertion, never `admin` |
| `test_forged_algorithms_are_rejected_before_any_key_is_used` | `HS256` and `none` tokens fail with reason `InvalidAlgorithmError` |
| `test_assertion_is_bound_to_identity_service_key_and_time` | Checks rejection of altered identity, a different service or key, a duplicate field, an expired assertion, and an assertion beyond the future skew allowance. |
| `test_a_valid_token_and_scope_do_not_imply_access_to_the_object` | Source inspection confirms the test contrasts an ownership-checking service with a deliberately unprotected service. This contrast test was deselected. |
| `test_a_schema_aware_gateway_blocks_a_valid_new_service_contract_until_redeployed` | The hook-bearing route returns `422` for the new payload without forwarding it. The hook-free route forwards its bytes and receives `201`. |

Mutation tests, the interpreter matrix, and container checks were paused by the 2026-11-11 instruction.

## Pitfalls

> [!warning] Trusting an internal header that a client can also send
> Trigger: the application treats a header as proof of an earlier internal step and the edge does not remove it from external requests.
> Symptom: authorization performed in middleware is skipped.
> Incident: CVE-2025-29927 (GHSA-f82v-jwr5-mffw) was a critical Next.js middleware authorization bypass, fixed in `15.2.3`, `14.2.25`, `13.5.9`, and `12.3.5`.
> The vendor advisory documents blocking external requests carrying `x-middleware-subrequest` as a workaround.
> Fix: strip a whole reserved namespace at the edge, and prefer a signed assertion over a bare header (the lab's `x-internal-assertion`).

> [!warning] An exposed management plane on the gateway itself
> Trigger: the gateway's admin or actuator endpoint is reachable and unauthenticated.
> Symptom: an attacker rewrites routes or executes code in the process that sees all traffic.
> Incident: CVE-2022-22947 allowed code injection when Spring Cloud Gateway Actuator was enabled, exposed, and unsecured.
> Spring fixed the maintained branches in `3.1.1` and `3.0.7`, and NVD records a CVSS v3.1 base score of 10.0.
> Fix: bind the admin interface to a separate listener or interface, authenticate it, and treat it as part of the threat model.

> [!warning] Global gateway input as a fleet-wide failure
> Trigger: a config or data file consumed by every gateway instance is generated by a system that can change shape.
> Symptom: all instances fail the same way at once.
> Incident: The Cloudflare postmortem documents how an oversized Bot Management feature file caused FL2 proxy panics on 2025-11-18.
> Recovery included restoring a known-good file and restarting the core proxy.
> Fix: validate generated inputs against the consumer's limits before publishing, roll them out in stages, keep a last-known-good copy, and decide per input whether failure means fail-open or fail-closed.

> [!warning] Silent claim checks that are optional by default
> Trigger: a missing expected issuer, an acceptance policy that allows audience-less tokens, or an Envoy `jwt_authn` rule with no configured audience check.
> Symptom: the accepted token set can include tokens without a resource audience or tokens meant for another API, depending on the verifier.
> Evidence: PyJWT skips issuer comparison without `issuer` and accepts an absent or falsy `aud` without `audience` (PyJWT 2.15.1 jwt/api_jwt.py, PyJWT._validate_iss and PyJWT._validate_aud).
> Envoy `v1.40.2` skips audience checks when the selected verification rule sets no expected audiences.
> Fix: pass `issuer` and `audience` unconditionally and put `iss`, `aud`, `exp`, and `sub` in `options={"require": [...]}`.
> In Envoy, set the expected issuer and audiences for the selected provider or rule.

> [!warning] Matching routes on a different string than you forward
> Trigger: string-prefix matching, no path normalization, or normalizing for matching but forwarding the raw path.
> Symptom: a sibling path can inherit the wrong route policy, or two tiers can resolve the same request target to different resources.
> Evidence: Gateway API `PathPrefix` compares complete path elements, and Envoy's path-normalization advisory GHSA-xcx5-93pw-jw2w documents the risk of differing normalized views.
> Fix: match on whole segments, normalize before matching, forward the normalized path, and reject escaped slashes unless you can prove every tier decodes them identically.

> [!warning] Rate-limiting by a spoofable key, or by an unbounded table
> Trigger: a limiter trusts a caller-controlled key or keeps a bucket for every key indefinitely.
> Symptom: enforcement weakens when input keys change, or memory grows with the number of distinct keys.
> Fix: derive the address from the TCP peer, trust the header only from known proxies, bound the table, and accept that eviction forgives (the lab pins both behaviors).

> [!warning] Moving a service's logic into the gateway
> Trigger: a "temporary" transform, validation, or orchestration route.
> Symptom: the edge rejects a valid new client payload until the platform team ships a coordinated release.
> Fix: keep the gateway declarative and domain-agnostic, reject plugin sprawl, and give each client team a BFF.

> [!warning] Gateway timeout shorter than the work, or unrelated to the client's
> Trigger: a long operation outlives the gateway deadline, such as the standard 29 s upper bound for a buffered AWS REST API integration (as of 2026-11).
> Symptom: AWS API Gateway may return `504 Gateway Timeout` while the upstream completes the work, and a retry can repeat its effect.
> Fix: accept long-running work with `202 Accepted` and a status resource, and make duplicate submissions safe (RFC 9110 Sections 9.2.2 and 15.3.3 and [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]]).

## Security and robustness

The client controls request data, some private workloads may be compromised, and the gateway sees credentials and sets identity for upstream services.
Limit the gateway's credentials and signing authority to the routes and services it serves.

| Risk (OWASP API Security 2023) | Gateway control | What it cannot do |
|---|---|---|
| API1 Broken Object Level Authorization | pass verified identity | The service needs object and tenant data to make the decision |
| API2 Broken Authentication | pinned algorithm, `iss`, `aud`, `exp`, `typ`, key by `kid`, generic `invalid_token` | A valid stolen token may be usable until expiry. Sender constraints reduce that risk. |
| API4 Unrestricted Resource Consumption | address and subject limits, body cap, header cap, timeouts | Independent per-instance limits multiply with replicas |
| API5 Broken Function Level Authorization | per-route method list and required scope, default deny for unknown routes | Fine-grained function rules per tenant |
| API8 Security Misconfiguration | startup validation of the routing table, no management plane exposure, response header scrubbing | Misconfiguration in services it cannot see |
| API9 Improper Inventory Management | the route table is an inventory of what is exposed | Only as accurate as the process that updates it |

The risk names follow the OWASP API Security Top 10, 2023 edition.

1. **Fail closed on identity.**
   Reject a request when it cannot be verified with a still-trusted key, while applying a bounded refresh or last-known-good policy for transient JWKS failures.
   Define rate-limit-store failure behavior per route because fail-open increases upstream load and fail-closed denies healthy traffic.
2. **Do not follow token-supplied URLs.**
   Fetch keys only from configured issuers or JWKS endpoints.
   RFC 8725 Section 3.10 warns that fetching token-supplied `jku` or `x5u` can cause server-side request forgery.
3. **Header-safe identity.**
   The lab's subject, individual scope entries, and nonempty tenant use `[\x21-\x7e]{1,128}`.
   The lab splits the `scope` string on whitespace before validating entries and uses canonical sorted scope text for the header and MAC.
4. **Upstreams authenticate the gateway.**
   The assertion binds identity, service, and time, while service-side mesh mTLS can authenticate the gateway peer ([[Mutual-TLS-mTLS-Handshake-and-SPIFFE-Identity]]).
   Scope signing keys to their consumers and keep authorization in the service to limit the effect of key exposure.
5. **Bound everything the client can make large.**
   Envoy `v1.40.2` leaves the absolute request-header and request-receive deadlines disabled unless configured, while the stream idle timeout still applies.
   Set the receive deadlines and `max_request_headers_kb` explicitly for an internet-facing listener.
   See [[Unrestricted-Resource-Consumption-API4-2023-Payload-Depth-and-Limit-Guards]].
6. **Never leak internals.**
   The lab returns a generic body on upstream exceptions and strips `Server` and `X-Powered-By`.
   Configure log redaction for `Authorization` before deploying a gateway ([[Structured-Log-Redaction-and-Preventing-PII-and-Token-Leaks]]).
7. **Gateway errors are machine readable.**
   RFC 9457 Section 3 defines `application/problem+json` and five standard members, including optional `instance`.
   The lab writes `type`, `title`, `status`, and `detail`, explicitly choosing `about:blank`, which is also the default when `type` is omitted (RFC 9457 Sections 3.1.1 and 3.1.5).

## The principal's view

Staff-plus engineers set the boundary by deciding which policy contracts the platform team can own and which changes must remain independently deployable.
Use shared edge mechanisms for each route's declarative policy and keep domain rules with the service.
A client-owned BFF can compose client-specific responses, a mesh can enforce east-west identity, and a CDN can handle reusable caching.

A thin gateway leaves product teams responsible for validating their inputs and checking which objects users can access.
Shared libraries and service-level contract tests can reduce duplicated work without tying platform releases to product releases.
Review and canary policy changes, since a common configuration can affect many services.
Keep routes, scopes, and limits declarative and validate them in CI.
The lab constructor rejects duplicate prefixes and unknown upstreams, while organizational controls for executable extensions also need an owner and an expiry.

Choose the deployment shape for the traffic and ownership model.

- A single service and client can often use a reverse proxy for TLS and limits, avoiding an additional service to operate.
- Many public services can share the edge and give each client class a BFF when its composition needs differ.
  Richardson's API Gateway pattern identifies the extra hop and separately operated component as costs.
- Put service-to-service authentication and retry policies near east-west traffic, with deadlines and idempotency rules set by the services.
- Shard the gateway into cells when smaller failure domains justify extra capacity and deployment coordination ([[Zero-Downtime-Blue-Green-Canary-and-Cell-Based-API-Deployments]]).

If per-customer business rules dominate the request path, give that logic its own service, API, team, and release process.

## Interview questions

> [!question] L5: Given that a gateway verifies a JWT and sets `X-User-Id` for the service, what must it do to inbound requests first, and why?
>
> > [!success]- Answer
> > It must delete every client-supplied header in the namespace the service trusts, then write its own.
> > A route with optional authentication must still strip the reserved fields before forwarding to an upstream that trusts them.
> > Prefer a reserved prefix (everything starting `x-auth-` or `x-internal-`) over a deny-list of names, because a deny-list fails the day a new trusted header is introduced.
> > RFC 7239 Section 8.1 describes the same trust problem for the standardized `Forwarded` field, which a client or intermediary can modify.
> >
> > Follow-up: If the service is reachable directly from another pod, what stops that pod from sending the header itself?

> [!question] L5: Which status and headers does a gateway return for a missing token, an expired token, and a valid token without the required scope?
>
> > [!success]- Answer
> > For missing credentials, return `401` with a `WWW-Authenticate` challenge such as `Bearer realm="edge"` and omit `error` (RFC 9110 Section 15.5.2 and RFC 6750 Section 3.1).
> > For an expired or invalid token, use `401` and the Bearer challenge with `error="invalid_token"`.
> > For insufficient scope, use `403` with `error="insufficient_scope"` and optionally include the required `scope`.
> > Repeated token transmission methods are a malformed request, for which RFC 6750 recommends `400` with `error="invalid_request"`.
> > The lab counts the specific failure internally and returns the error class to the client.
> >
> > Follow-up: When would you return `404` instead of `403`?

> [!question] L5: Where should the per-address rate limiter sit relative to JWT verification, and what does a lab number tell you?
>
> > [!success]- Answer
> > Apply the address limit first to cap how many requests reach token parsing and signature verification.
> > In the recorded lab case, 10 malformed tokens and a burst of 3 produce three `401` responses and seven `429` responses.
> > The counter reports three verifier calls, all failing during token parsing.
> > A per-subject limiter after authentication applies one quota across changes to the client's network address.
> >
> > Follow-up: What breaks if the address key is the leftmost `X-Forwarded-For` value?

> [!question] L6: Predict the output of this simplified excerpt from the client address test.
> ```python
> import ipaddress
> from api_labs.f17_api_gateways_proxies_and_edge_architecture.edge_gateway import resolve_client_ip
> trusted = [ipaddress.ip_network("10.0.0.0/8")]
> print(resolve_client_ip("10.0.0.5", ["6.6.6.6, 198.51.100.7, 10.0.0.9"], trusted))
> print(resolve_client_ip("203.0.113.9", ["198.51.100.7"], trusted))
> print(resolve_client_ip("10.0.0.5", ["not-an-ip, 10.0.0.9"], trusted))
> ```
>
> > [!success]- Answer
> > It prints `198.51.100.7`, then `203.0.113.9`, then `10.0.0.5`.
> > The first peer is trusted, so the code skips the trusted rightmost entry and returns the first untrusted entry from that side.
> > The second peer is untrusted, so the header is ignored and the peer is the client.
> > The parser cannot validate every address in the third list, so it uses the peer.
> > The recorded run includes these assertions in `test_resolve_client_ip_walks_from_the_right_and_trusts_only_trusted_peers`.
> >
> > Follow-up: How does Hypercorn `ProxyFixMiddleware` with `trusted_hops=1` differ for the first input?

> [!question] L6: Debug this API: users read other tenants' invoices even though the gateway verifies every JWT and injects `X-Tenant-Id`, so what do you check?
>
> > [!success]- Answer
> > Check whether the service scopes its queries by tenant and verifies the subject's access to each invoice (OWASP API1:2023).
> > Verify that every route strips caller-supplied identity fields, including public and optional-auth routes.
> > Check that route matching uses segment boundaries and the forwarded path is normalized before policy selection.
> > Check that the service authenticates the gateway and enforces its identity policy on all inbound paths.
> > The lab illustrates the concerns through object ownership, public-route header scrubbing, path matching, and assertion verification.
> >
> > Follow-up: Which of the four can the gateway team fix alone?

> [!question] L6: Why is `jwt.decode(token, key, algorithms=["RS256"])` still unsafe at an edge gateway?
>
> > [!success]- Answer
> > The call pins the algorithm (RFC 8725 Section 3.1) but leaves issuer comparison disabled and accepts an absent or falsy audience (PyJWT 2.15.1 jwt/api_jwt.py, PyJWT._validate_iss and PyJWT._validate_aud).
> > Expiration is checked only when present by default, and the library leaves access-token typing to the caller.
> > A signed JWT without `aud` or an access-token `typ` can therefore be accepted if it satisfies the enabled checks.
> > Pass the expected `issuer` and `audience`, require `exp`, `iss`, `aud`, and `sub`, and check `typ` from `get_unverified_header` in addition to verifying the signature.
> > Enforce the remaining RFC 9068 requirements when accepting tokens under that profile.
> >
> > Follow-up: What is the Envoy `jwt_authn` equivalent of the missing `audience`?

> [!question] L7+: How would you migrate a gateway that forty teams extend with Lua and WASM plugins and that releases only every two weeks?
>
> > [!success]- Answer
> > Inventory plugins and identify the behavior each one owns, the data it needs, and which team can change it.
> > Keep TLS, token verification, coarse scope, limits, routing, and header hygiene as gateway policy expressed as data.
> > Move domain schema checks and payload rewrites into the owning services, client composition into BFFs, and east-west policy into the mesh.
> > Sequence by risk: first plugins that read request bodies or call databases, because they couple release cadence and add latency and failure modes.
> > Inventory executable hooks in CI, using `hooked_upstreams` as an example of detection and adding separate ownership and expiry checks.
> > Roll out via safe shadow evaluation and canaries ([[Shadow-Traffic-Dark-Launches-and-Request-Mirroring-at-the-Gateway]], [[Zero-Downtime-Blue-Green-Canary-and-Cell-Based-API-Deployments]]), then measure how often product changes still require an edge release.
> >
> > Follow-up: What do you offer a team whose plugin is needed for a regulatory field check?

> [!question] L7+: Design the gateway's failure behavior so that a bad configuration push cannot take down every region.
>
> > [!success]- Answer
> > Validate candidate configuration against the consumer's limits, apply it to a canary cell, and keep the previous valid version available for rollback.
> > Reject unreadable candidate route tables while continuing to serve with validated configuration.
> > Reject authentication when no valid key is available and use a per-feature fallback for supplemental data such as a bot-score file.
> > Cloudflare's 2025-11-18 postmortem shows how one generated fleet-wide input exceeded a proxy limit and caused panics.
> > Shard into cells so a bad push affects a fraction of traffic, and rehearse the revert.
> >
> > Follow-up: What is the cost of last-known-good when the new config contains a security fix?

> [!question] L7+: Should the gateway re-encrypt to services, forward the original token, or inject identity headers with a signed assertion?
>
> > [!success]- Answer
> > Use service-side mTLS for peer authentication and a separate end-user credential or assertion for caller identity.
> > Forwarding the token lets the service verify it and expands the number of processes handling that credential.
> > Token exchange can request an audience and scope tailored to the next hop (RFC 8693 Section 2.1.1).
> > An authenticated, service-bound assertion reduces the number of processes that see the original token.
> > With an HMAC, every holder of the verification key can also mint assertions, so key isolation matters.
> > Segment responsibility across mTLS for peer identity, an assertion or exchanged token for caller identity, and service-owned object authorization.
> > Limit an assertion to its audience and a short lifetime, and account for replay within that lifetime when choosing whether to bind it to a specific request.
> >
> > Follow-up: How do you rotate the assertion key with no downtime?

## Related

Prerequisites: [[Load-Balancing-Algorithms-Round-Robin-Least-Request-P2C-and-Consistent-Hashing]]

Next: [[Envoy-Proxy-Internals-Listeners-Filter-Chains-HCM-and-Clusters]]

See also: [[04-System-Design/04-APIs-and-Protocols/README]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/08-Microservices-and-Messaging]], [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]], [[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]], [[Backend-for-Frontend-BFF-Aggregation-Fan-Out-and-Partial-Degradation]], [[Service-Mesh-Architecture-Sidecar-vs-Ambient-Mesh-and-East-West-Policy]], [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]], [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]], [[Forwarded-Header-RFC-7239-and-X-Forwarded-For-Spoofing]], [[API-Authentication-Architecture-Edge-Verification-vs-Zero-Trust-Propagation]], [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]], [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]]

- Lab: `labs/tests/f17_api_gateways_proxies_and_edge_architecture/test_api_gateway_architecture_responsibilities_and_anti_patterns.py`

## Further reading

- RFC 9110 Sections 3.7, 7.4, 7.6, 7.7, 15.5, and 15.6 cover forwarding roles, connection-specific fields, transformations, and status codes.
- RFC 9112 Sections 2.1, 6.3, and 7.1 describe HTTP/1.1 message framing and transfer coding.
- RFC 9113 Sections 8.2.2 and 9.1.1 and RFC 9114 Section 4.2 cover forbidden fields, protocol translation, and HTTP/2 connection reuse.
- RFC 8446 Section 8 describes TLS early-data replay risks.
- RFC 8470 Sections 5 and 6 cover `Early-Data`, `425 Too Early`, and safe forwarding.
- RFC 8705 Section 6.5 addresses TLS termination and RFC 9440 specifies a standard client certificate propagation field.
- RFC 7239 Section 8 explains the trust and privacy limits of forwarding metadata.
- RFC 6750 Section 3.1 and RFC 6585 Section 4 define Bearer errors and `429 Too Many Requests`.
- RFC 7515 Sections 3.1 and 5.1 describe the signed representation, and RFC 7519 Section 4.1.4 defines expiration.
- RFC 8725 Section 3 and RFC 9068 Sections 2 and 4 cover JWT verification and access-token profile requirements.
- RFC 9457 Section 3 defines the problem details document and its standard fields.
- Envoy `v1.40.2` HCM and JWT filter protos, `conn_manager_utility.cc`, and HCM `config.cc` describe defaults and header handling.
- Kubernetes Gateway API `v1.6.1` `httproute_types.go` defines path matching and precedence.
- Thoughtworks Technology Radar and Fowler and Lewis's Microservices article document the shared middleware anti-pattern.
- The Next.js and Spring advisories explain the affected boundaries and fixes, while the Cloudflare postmortem documents the fleet-wide failure and recovery.
