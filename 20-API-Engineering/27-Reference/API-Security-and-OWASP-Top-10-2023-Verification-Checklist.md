---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9700.txt"
  - "https://www.rfc-editor.org/rfc/rfc8725.txt"
  - "https://www.rfc-editor.org/rfc/rfc9846.txt"
  - "https://www.rfc-editor.org/rfc/rfc9068.txt"
  - "https://www.rfc-editor.org/rfc/rfc7636.txt"
  - "https://www.rfc-editor.org/rfc/rfc8252.txt"
  - "https://www.rfc-editor.org/rfc/rfc8470.txt"
  - "https://www.rfc-editor.org/rfc/rfc6797.txt"
  - "https://www.rfc-editor.org/rfc/rfc6750.txt"
  - "https://www.rfc-editor.org/rfc/rfc9111.txt"
  - "https://www.rfc-editor.org/rfc/rfc9449.txt"
  - "https://www.rfc-editor.org/rfc/rfc9207.txt"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc9525.txt"
  - "https://www.ietf.org/archive/id/draft-ietf-oauth-v2-1-17.txt"
  - "https://datatracker.ietf.org/api/v1/doc/document/draft-ietf-oauth-v2-1/"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa2-broken-authentication/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa5-broken-function-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa6-unrestricted-access-to-sensitive-business-flows/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa8-security-misconfiguration/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa9-improper-inventory-management/"
  - "https://raw.githubusercontent.com/OWASP/CheatSheetSeries/master/cheatsheets/REST_Security_Cheat_Sheet.md"
  - "https://raw.githubusercontent.com/OWASP/CheatSheetSeries/master/cheatsheets/HTTP_Headers_Cheat_Sheet.md"
  - "https://hstspreload.org/"
  - "https://spec.openapis.org/oas/v3.1.1.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2015-9235"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-29217"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-33663"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-53861"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-47874"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2021-44228"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-44487"
  - "https://owasp.org/www-project-api-security/"
  - "https://github.com/emmett-framework/granian/tree/v2.8.7/src"
---

# Production API Security Review Checklist: OWASP API Top 10 (2023), OAuth 2.1 / RFC 9700, JWT RFC 8725, TLS 1.3 RFC 9846, and Header Hardening

> [!summary] Claim
> A production API security review is a table of testable controls, each tied to an OWASP API Security Top 10 (2023) risk and to the normative section that states it (RFC 9700, RFC 8725, RFC 9068, RFC 9846, RFC 6797).
> The controls whose evidence can be computed in-process are executable here, and the rest are named as evidence you must collect elsewhere, so a review ends in a pass or fail per control instead of an opinion.

Part of [Reference](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: map every OWASP API risk to controls with a spec citation (36 here, 26 with an in-process probe), run the probes in CI, and attach human evidence for the rest.
- Contract rule: the verifier owns policy, never the token or the client; the `alg` allow-list, `iss`, `aud`, `typ`, redirect URIs, PKCE, and TLS floor are all fixed server-side.
- Trap: libraries default to permissive; `jwt.decode` without `issuer=` skips the `iss` check, middleware added with `add_middleware` never sees the `500` or `413` responses, and `no-cache` is not `no-store`.
- Portability fact: the lab ran on CPython 3.14.6 only (110 passed); the other interpreters in the matrix were not run, and the OAuth 2.1 text is still an Internet-Draft (draft-17), so RFC 9700 is the normative bar (as of 2026-11).
- When not to use it: a checklist cannot prove object-level authorization (API1:2023) or business-flow abuse (API6:2023); those need domain tests, abuse-case reviews, and production telemetry.

## Mental model

```mermaid
flowchart LR
    C["Client"] -->|"1 TLS 1.3 (RFC 9846)<br/>HSTS (RFC 6797)"| E["Edge / proxy"]
    E -->|"2 sanitized headers<br/>Early-Data -> 425"| A["ASGI app"]
    A -->|"3 Bearer token<br/>alg, iss, aud, typ, exp"| V["Token verifier"]
    V -->|"4 claims"| Z["Authorization<br/>object, function, property"]
    Z -->|"5 limits, schema, allow-lists"| R["Resource and<br/>outbound calls"]
    R -->|"6 hardened headers<br/>on every status"| C
    X["Review report<br/>control -> OWASP risk"] -.->|"evidence per control"| E
    X -.-> V
    X -.-> Z
    X -.-> R
```

A request crosses six checkpoints, and each has a class of controls.
Arrow 1 is transport: a TLS 1.3 floor and HSTS on HTTPS responses only.
Arrow 2 is the intermediary: it must sanitize security-relevant headers (RFC 9700 Section 4.13) and answer replayable 0-RTT requests with `425 Too Early` (RFC 8470 Section 5.2).
Arrow 3 is where the resource server validates the token with a fixed algorithm list, exact `iss`, matching `aud`, the `at+jwt` type, and a required `exp` (RFC 9068 Section 4).
Arrows 4 and 5 are authorization and resource limits, which this note maps and links but whose evidence lives in domain tests.
Arrow 6 closes the loop: the hardening headers must appear on every response, including the ones produced by error paths outside your middleware.
The dashed edges show the report: a failing control surfaces under the OWASP risk or risks it maps to.

## How it works

### 1. The OWASP API Security Top 10 (2023) as the index

The 2023 edition lists ten risks, `API1:2023` to `API10:2023` (OWASP 2023 Top 10 page, fetched as of 2026-11).
The OWASP project site I fetched links editions 2019 and 2023 only; I did not search for a newer edition.

| Risk | Name | Controls here | Evidence class |
|---|---|---|---|
| `API1:2023` | Broken Object Level Authorization | `JWT-04`, `OAUTH-07`, `SURF-04` | domain tests; see [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]] |
| `API2:2023` | Broken Authentication | `JWT-01` to `JWT-08`, `OAUTH-01` to `OAUTH-06`, `OAUTH-08`, `OAUTH-09`, `SURF-01` | executable probes |
| `API3:2023` | Broken Object Property Level Authorization | `SURF-05` | schema tests; see [[Defeating-BOPLA-and-Mass-Assignment-API3-2023-Strict-Input-Output-Schemas]] |
| `API4:2023` | Unrestricted Resource Consumption | `SURF-03` | limits config; see [[Unrestricted-Resource-Consumption-API4-2023-Payload-Depth-and-Limit-Guards]] |
| `API5:2023` | Broken Function Level Authorization | `OAUTH-07`, `SURF-01` | route inventory audit; see [[Defeating-BFLA-API5-2023-Function-Level-Guards-and-Deny-By-Default-Routers]] |
| `API6:2023` | Unrestricted Access to Sensitive Business Flows | `SURF-06` | abuse-case review; see [[Protecting-Sensitive-Business-Flows-API6-2023-Anti-Automation-and-Bot-Defense]] |
| `API7:2023` | Server Side Request Forgery | `JWT-07`, `SURF-07` | outbound policy; see [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]] |
| `API8:2023` | Security Misconfiguration | `TLS-01` to `TLS-03`, `TLS-05`, `HDR-01` to `HDR-06` | executable probes |
| `API9:2023` | Improper Inventory Management | `SURF-02` | inventory; see [[Improper-Inventory-Management-API9-2023-and-Unsafe-Consumption-of-APIs-API10-2023]] |
| `API10:2023` | Unsafe Consumption of APIs | `TLS-04`, `SURF-08` | outbound client config |

The full threat model for all ten is [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]].
This note does not re-derive it; it fixes the review format and executes the controls that sit on the authentication, transport, and header layers.

The OWASP pages are explicit about the shape of a review.
`API2:2023` lists "Accepts unsigned/weakly signed JWT tokens ({"alg":"none"})" and "Doesn't validate the JWT expiration date" as vulnerability conditions, and tells you to treat "Forgot password / reset password" like login.
`API8:2023` lists "Security or cache control directives are not sent to clients" and "Error messages include stack traces" as vulnerability conditions.
`API5:2023` tells you to "deny all access by default, requiring explicit grants".

### 2. The control catalog is data, and coverage is computable

Each `Control` carries `control_id`, the OWASP risks it mitigates, a one-line requirement, the source section, and the name of the probe that automates it (`api_labs/f27_reference/api_security_checklist.py`, `Control`, `CONTROLS`).
`coverage_gaps()` returns the risks no control maps to, so deleting the last `API6:2023` control makes the gap visible instead of silent.
`Finding` refuses a `control_id` that is not in the catalog, and `Report.by_risk()` groups failing controls under each risk they map to.
In this lab the catalog has 36 controls, 26 of them with a named probe (13 distinct probe names), measured by importing `CONTROLS` on CPython 3.14.6.

### 3. Access-token validation: RFC 9068 over RFC 8725

RFC 9068 Section 2.1 requires JWT access tokens to be signed, forbids `none`, and requires the `typ` header to carry `at+jwt` (the registered media type is `application/at+jwt`).
RFC 9068 Section 2.2 makes seven claims REQUIRED: `iss`, `exp`, `aud`, `sub`, `client_id`, `iat`, `jti`.
RFC 9068 Section 4 lists what a resource server MUST do:

1. Check that `typ` is `at+jwt` or `application/at+jwt` and reject anything else.
2. Require the `iss` claim to exactly match the authorization server's issuer.
3. Require `aud` to contain a resource indicator for this resource server.
4. Validate the signature using the algorithm in `alg`, reject `none`, and use the keys the authorization server published.
5. Require the current time to be before `exp`, with at most "some small leeway, usually no more than a few minutes".

Section 4 also requires decrypting an encrypted token with the keys agreed at registration, which this lab does not model.
Section 2.1 requires conforming authorization and resource servers to include `RS256` among their supported algorithms, so the lab's `ES256`-only default policy is a deployment choice, not an RFC 9068 profile.

RFC 8725 supplies the reasons and the rest of the checklist.

| RFC 8725 section | Rule | Lab control |
|---|---|---|
| Section 3.1 | Libraries MUST let the caller fix the algorithm set, and each key MUST be used with exactly one algorithm | `JWT-01` |
| Section 3.2 | Use only cryptographically current algorithms; `none` only when protected by other means | `JWT-02` |
| Section 3.8 | Validate `iss`; the keys must belong to the issuer | `JWT-03` |
| Section 3.9 | Validate `aud` when one issuer serves several relying parties | `JWT-04` |
| Section 3.10 | `kid` can inject into SQL or LDAP; `jku` and `x5u` can cause SSRF | `JWT-07`, `JWT-08` |
| Section 3.11 | Explicit typing with `typ` separates token kinds | `JWT-06` |
| Section 3.12 | Validation rules for different token kinds must be mutually exclusive | `JWT-06` |

Library behavior that the checklist depends on, each read in the pinned release:

- `jwt.decode` requires `algorithms` when `verify_signature` is true and the key is not a `PyJWK`; otherwise it raises `DecodeError` (pyjwt 2.15.1 jwt/api_jws.py, `PyJWS.decode_complete`).
- `_verify_signature` raises `InvalidAlgorithmError("The specified alg value is not allowed")` when the header `alg` is not in `algorithms` (pyjwt 2.15.1 jwt/api_jws.py, `PyJWS._verify_signature`).
- `NoneAlgorithm.verify` returns `False`, and `NoneAlgorithm.prepare_key` raises `InvalidKeyError` for any key other than `None` or `""`, so a `none` token cannot pass signature verification through PyJWT; the damage comes from applications that decode with `verify_signature` false (pyjwt 2.15.1 jwt/algorithms.py, `NoneAlgorithm`).
- `HMACAlgorithm.prepare_key` raises `InvalidKeyError` for PEM, SSH, and DER keys, which blocks the classic `RS256`-to-`HS256` confusion at the key-preparation step (pyjwt 2.15.1 jwt/algorithms.py, `HMACAlgorithm.prepare_key`).
- `_validate_iss` returns immediately when the caller passed no `issuer`, so a token from any issuer decodes (pyjwt 2.15.1 jwt/api_jwt.py, `PyJWT._validate_iss`).
- `_validate_aud` raises `InvalidAudienceError` when the token carries a non-empty `aud` and the caller passed no audience, and raises `MissingRequiredClaimError("aud")` when the caller passed one and the token has none (pyjwt 2.15.1 jwt/api_jwt.py, `PyJWT._validate_aud`).
- `exp` is validated only when present in the payload unless `options={"require": [...]}` lists it (pyjwt 2.15.1 jwt/api_jwt.py, `PyJWT._validate_claims`).
- `enforce_minimum_key_length` defaults to `False` (pyjwt 2.15.1 jwt/api_jwt.py, `_get_default_options`).

The lab verifier layers the RFC checks around those behaviors: it reads the unverified header first, rejects on `typ`, `alg`, key-location headers, and `kid` shape, looks up a key pinned to one algorithm, and only then calls `jwt.decode` with `issuer=`, `audience=`, and the full `require` list.

### 4. OAuth: RFC 9700 as the bar, OAuth 2.1 as the profile

RFC 9700 (BCP 240, January 2025) updates RFC 6749, RFC 6750, and RFC 6819.
OAuth 2.1 is `draft-ietf-oauth-v2-1-17`, dated 2026-10-31, "Active Internet-Draft", expiring 2027-05-04, and states it obsoletes RFC 6749 and RFC 6750 "if approved" (datatracker document API, as of 2026-11).
Treat it as a profile that a deployment can already meet, not as an RFC.

| Rule | RFC 9700 | OAuth 2.1 draft-17 |
|---|---|---|
| Redirect URI comparison | Exact string match, loopback port excepted (Section 2.1, Section 4.1.3) | Exact match, "complete redirect URI (including the path component)" registered (Section 2.3.1) |
| PKCE | Public clients MUST; confidential clients RECOMMENDED; AS MUST support it (Section 2.1.1) | `code_challenge_method` is REQUIRED and is "either `S256` or a value defined by a future extension" (Section 4.1.1) |
| PKCE downgrade | AS MUST reject a `code_verifier` when no `code_challenge` was in the authorization request (Section 4.8.2) | AS MUST verify `code_verifier` is present "if and only if" a `code_challenge` was, and reject the token request when there was no `code_challenge` (Section 4.1.3) |
| Implicit grant | SHOULD NOT use (Section 2.1.2) | not specified (Section 1.8) |
| Password grant | MUST NOT use (Section 2.4) | not specified (Section 1.8) |
| Bearer token in query | clients MUST NOT pass access tokens in a URI query parameter (Section 4.3.2, citing RFC 6750 Section 2.3) | clients MUST NOT send it, resource servers MUST ignore it (Section 5.1) |
| Refresh tokens, public clients | MUST be sender-constrained or rotated (Section 2.2.2, Section 4.14.2) | AS "MAY revoke the old refresh token" after rotation; notes rotation can strand a client when the response is lost (Section 4.3.3) |
| Mix-up defense | REQUIRED when a client talks to several authorization servers; use the `iss` parameter of RFC 9207 (Section 2.1) | clients that interact with two or more authorization servers MUST prevent mix-up (Section 2.3.4; defenses in Section 7.15) |

Other RFC 9700 rules that become checklist lines:

- Sender-constrained access tokens via mutual TLS (RFC 8705) or DPoP (RFC 9449) SHOULD be used (Section 2.2.1); the DPoP server MUST run 12 listed checks including `typ` equal to `dpop+jwt`, `htm`, `htu`, and `ath` (RFC 9449 Section 4.3; see [[Sender-Constrained-Tokens-DPoP-RFC-9449-and-mTLS-Binding-RFC-8705]]).
- Access tokens SHOULD be audience-restricted and privilege-restricted (Section 2.3).
- An authorization server redirecting a request that may contain credentials MUST NOT use `307`; it SHOULD use `303` (Section 4.12).
- A reverse proxy MUST sanitize inbound headers that the application trusts, and the proxy-to-application link MUST be protected (Section 4.13); see [[Forwarded-Header-RFC-7239-and-X-Forwarded-For-Spoofing]] and [[Client-Cert-Header-and-TLS-Terminating-Proxies-RFC-9440]].
- CORS MUST NOT be supported at the authorization endpoint, though the token, metadata, `jwks_uri`, and registration endpoints MAY support it (Section 2.6).
- Authorization responses MUST NOT use `http` redirect URIs except loopback for native clients (Section 2.6).

The lab models the authorization-server side: `redirect_uri_matches` (exact, loopback-IP port exception per RFC 8252 Section 7.3), `validate_authorization_request` (`response_type=code` only, PKCE `S256` required), `AuthorizationCodeStore` (single-use, bound to client and redirect URI, verifier length 43 to 128 per RFC 7636 Section 4.1, constant-time compare, downgrade rejection), and `RefreshTokenStore` (rotation with family revocation on reuse, RFC 9700 Section 4.14.2).
Deeper treatment: [[OAuth-2-0-to-OAuth-2-1-and-RFC-9700-Security-BCP]], [[Refresh-Token-Rotation-Reuse-Detection-and-Token-Revocation-Architectures]], [[JWT-Cryptographic-Pitfalls-and-RFC-8725-Best-Current-Practices]], [[JWT-JWS-JWK-Structure-and-RFC-9068-Access-Token-Profile]], [[JWKS-Discovery-Caching-Key-Rotation-and-Thundering-Herd-Protection]].

### 5. TLS 1.3 under RFC 9846

RFC 9846 (July 2026, Standards Track) obsoletes RFC 8446, RFC 5246, RFC 5077, RFC 6961, RFC 7627, and RFC 8422, and updates RFC 5705 and RFC 6066.
Section 1.2 calls it "a minor update to TLS 1.3 that retains the same version number and is backward compatible", and lists its technical changes, among them:

- forbid reuse of `KeyShare` values between connections;
- forbid negotiating TLS 1.0 and 1.1;
- upgrade the requirement to initiate a key update before exceeding key-usage limits to MUST;
- limit the number of permitted `KeyUpdate` messages;
- add a `general_error` alert.

What a review needs from it:

- Compliance (Section 9.1): a compliant application MUST implement `TLS_AES_128_GCM_SHA256` and SHOULD implement `TLS_AES_256_GCM_SHA384` and `TLS_CHACHA20_POLY1305_SHA256`; it MUST support key exchange with `secp256r1` and SHOULD support `X25519`.
- Key usage (Section 5.5): for AES-GCM, up to 2^24.5 full-size records (about 24 million) may be encrypted under one set of keys; implementations MUST close the connection or key-update before the limit, and MUST NOT exceed it with early data.
- 0-RTT (Section 8): TLS gives no inherent replay protection for early data.
  Servers SHOULD provide at-most-once acceptance, and MUST ensure that any single server instance accepts a given 0-RTT handshake at most once, which "limits the number of replays to the number of server instances". Freshness checks use windows "on the order of ten seconds" (Section 8.3), and clients MUST send only early data they deem safe to replay.
- Service identity: certificate validation is out of scope for TLS and delegated to RFC 5280 (Section 4.5.1.3), and host-name matching is RFC 9525 Section 6, which is why `TLS-04` cites RFC 9525.

HTTP layering on top of 0-RTT is RFC 8470.
A server that cannot process a request safely MUST answer `425 Too Early` when the request carries `Early-Data: 1` (Section 5.1, Section 5.2); clients that use early data MUST retry on `425` (Section 4), a user agent SHOULD retry automatically, and the retry MUST NOT be sent in early data (Section 5.2).
An intermediary that forwards a request received before the handshake completed MUST add `Early-Data: 1`, and MUST NOT remove it.
Multiple or invalid `Early-Data` lines "MUST be treated as equivalent to a single instance with a value of 1" (Section 5.1), which is why the lab treats any `Early-Data` field line as early data regardless of its value.
Origin servers MUST either reject early data or implement the techniques of RFC 8470 when no per-resource configuration exists (Section 3).
Deep dives: [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]], [[TLS-Session-Resumption-0-RTT-Early-Data-and-425-Too-Early]].

HSTS (RFC 6797):

- The header is `Strict-Transport-Security`, `max-age` is REQUIRED, `includeSubDomains` is optional, directive names are case-insensitive, each directive may appear once, and a user agent MUST ignore a field that does not match the grammar (Section 6.1).
- `max-age=0` removes the host from the user agent's known HSTS hosts (Section 6.1.1, Section 8.1).
- An HSTS host MUST NOT send the header over non-secure transport (Section 7.2), and if a user agent receives more than one STS field over a secure transport it processes only the first (Section 8.1).
- The preload list requires `max-age` of at least 31536000 seconds plus both the `includeSubDomains` and `preload` directives on the base domain, and recommends ramping through `max-age=300`, `604800`, then `2592000` before the final value (hstspreload.org, as of 2026-11).

The lab's `audit_ssl_context` reads `SSLContext.minimum_version` and `maximum_version` for `TLS-01` and `verify_mode` plus `check_hostname` for `TLS-04`; `early_data_verdict` implements `TLS-03`; `parse_hsts` and `audit_hsts` implement `TLS-05`.

### 6. Response header hardening

The OWASP REST Security Cheat Sheet separates headers that matter for any API response from those that matter only when the response renders as HTML (cheat sheet as fetched, as of 2026-11).

| Header | Value | Applies to | Lab control |
|---|---|---|---|
| `Cache-Control` | `no-store` | every sensitive response; `no-store` forbids storing any part of the request or response (RFC 9111 Section 5.2.2.5) | `HDR-01` |
| `X-Content-Type-Options` | `nosniff` | every response, with a correct `Content-Type` | `HDR-02` |
| `Content-Security-Policy` | `frame-ancestors 'none'` on every API response; `default-src 'none'` added where a response may render as HTML | every response a browser may touch | `HDR-03` |
| `X-Frame-Options` | `DENY` | legacy compatibility, superseded by `frame-ancestors` | baseline set |
| `Referrer-Policy` | `no-referrer` | HTML-capable responses | baseline set |
| `Strict-Transport-Security` | `max-age=63072000; includeSubDomains` | HTTPS responses only | `TLS-05` |
| `Server`, `X-Powered-By` | remove or make non-informative | every response | `HDR-04` |
| `Access-Control-Allow-Origin` | an exact allow-listed origin plus `Vary: Origin`; never `*` with credentials; never `null` | CORS endpoints | `HDR-05` |

The OWASP HTTP Security Response Headers Cheat Sheet warns that `no-store` "does not control every storage mechanism" because the browser Cache API ignores HTTP caching headers, and that "`no-cache` does not prevent caching"; the REST cheat sheet makes the same Cache API point.
Details and CORS exploits: [[Security-Headers-for-HTTP-APIs-HSTS-Nosniff-Cache-Control-and-Security-Txt]], [[CORS-Protocol-Internals-Preflight-Caching-and-Origin-Reflection-Exploits]].

Where to attach the headers matters, and the Starlette source shows why:

- `Starlette.build_middleware_stack` builds `[ServerErrorMiddleware]`, then `RequestBodyLimitMiddleware` when `max_body_size` is set, then `user_middleware`, then `ExceptionMiddleware`, and wraps the router in that order (starlette 1.10.0 starlette/applications.py, `Starlette.build_middleware_stack`).
- `add_middleware` inserts at index 0 of `user_middleware`, so the last middleware you add is the outermost user middleware, but still inside the two framework layers above it (starlette 1.10.0 starlette/applications.py, `Starlette.add_middleware`).
- `RequestBodyLimitMiddleware` answers an oversized body itself with `PlainTextResponse("Content Too Large", status_code=413)`, and its default is no limit (starlette 1.10.0 starlette/middleware/body_limit.py, `RequestBodyLimitResponder.__call__`; starlette/applications.py, `Starlette.__init__`).
- Uvicorn builds `encoded_headers` with `server: uvicorn` prepended unless the configured `headers` list (`--header`) already names `server` or `server_header` is false, and `server_header` defaults to true (uvicorn 0.54.0 uvicorn/config.py, `Config.load`); the protocol writes those defaults before the application's own headers (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, `RequestResponseCycle.send`: `headers = self.default_headers + list(message.get("headers", []))`).
  An ASGI middleware therefore cannot remove Uvicorn's `server` line, and an application that sets `server` itself gets a second `Server` line; run Uvicorn with `server_header=False` (`--no-server-header`) to satisfy `HDR-04`.
- Granian differs: its Rust response adapter inserts `server: granian` only if the application's headers have no `server` key, so ASGI middleware can overwrite the value but cannot delete the header, and Granian exposes no switch to disable it (granian 2.8.7 `src/asgi/io.rs`, `adapt_headers`; `src/conversion.rs`, `headers_from_py`; `src/http.rs`, `HV_SERVER`).
  A strict `HDR-04` on Granian therefore needs a reverse proxy or gateway that strips or replaces `Server`.

So the lab wraps the whole ASGI application: `SecurityHeadersMiddleware(app)` stamps `http.response.start` messages and sees the `500` and `413` paths that `add_middleware` cannot, while the server-level `Server` header stays a Uvicorn configuration item.

### 7. Deny-by-default and inventory audits

`audit_openapi_security` walks an OpenAPI document and flags every operation that does not require a security scheme and is not on an explicit public allow-list.
The OpenAPI 3.1.1 text for the Operation Object `security` field says an empty requirement object `{}` makes security optional, and an operation-level `security` overrides the top-level one (spec.openapis.org, OpenAPI 3.1.1).
The audit therefore treats `security: []`, `security: [{}]`, and `[{"bearer": []}, {}]` as unprotected, which is the failure mode `API5:2023` and `API2:2023` describe.
`audit_docs_exposure` reads FastAPI's `docs_url`, `redoc_url`, and `openapi_url` attributes (fastapi 0.162.0 fastapi/applications.py, `FastAPI.__init__`), because interactive docs on a production host are an inventory and information-disclosure finding (`API9:2023`).

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Required claims in a JWT access token | 7: `iss`, `exp`, `aud`, `sub`, `client_id`, `iat`, `jti` | RFC 9068 Section 2.2 |
| JWT clock-skew leeway | "usually no more than a few minutes"; lab cap 300 s is a policy choice, not a spec value | RFC 9068 Section 4; `MAX_LEEWAY_SECONDS` |
| PKCE `code_verifier` length | 43 to 128 characters; 43 characters from 32 random octets gives 256 bits | RFC 7636 Section 4.1, Section 7.1 |
| DPoP proof checks | 12 listed checks | RFC 9449 Section 4.3 |
| AES-GCM records per key set | up to 2^24.5 (about 24 million) full-size records | RFC 9846 Section 5.5 |
| 0-RTT freshness window | "on the order of ten seconds" for Internet clients | RFC 9846 Section 8.3 |
| 0-RTT replay bound | at most once per server instance | RFC 9846 Section 8 |
| HSTS preload minimum | `max-age` >= 31536000 s (1 year) plus `includeSubDomains` and `preload` | hstspreload.org (as of 2026-11) |
| OWASP HSTS recommendation | `max-age=63072000` (2 years) | OWASP HTTP Headers Cheat Sheet |
| `Early-Data` valid value | exactly `1` | RFC 8470 Section 5.1 |
| Starlette body limit default | `None` (no limit); over-limit status `413` | starlette 1.10.0 `Starlette.__init__`, `RequestBodyLimitResponder` |
| Retry-after-0-RTT status | `425 Too Early`, not cacheable by default | RFC 8470 Section 5.2 |
| OWASP API4 cost example | SMS at US$0.05 per call; a file growing past a 15 GB cache limit took a bill from about US$13 to US$8k | OWASP API4:2023 scenarios #1 and #3 |
| Lab catalog size | 36 controls, 26 with a probe, 13 distinct probe names | measured: `len(CONTROLS)` on CPython 3.14.6 |
| Lab test count | 110 tests collected and passed, 108 `unit` and 2 `socket` | measured, command below |
| Lab run time | 0.73 s for the 110 tests (one run, wall time reported by pytest) | measured with the pytest command below: macOS 27.3 arm64 (`uname -r` 27.3.0), CPython 3.14.6, OpenSSL 3.5.7 |
| `ssl` default floor | `minimum_version` is `TLSv1_2` and `maximum_version` is `MAXIMUM_SUPPORTED` for both `SSLContext(PROTOCOL_TLS_SERVER)` and `create_default_context()` | measured on CPython 3.14.6 / OpenSSL 3.5.7 |

## Portability

| Dimension | Result | Proof |
|---|---|---|
| CPython 3.14.6 (the workspace interpreter), macOS 27.3 arm64 | 110 passed | ran: `uv run --frozen pytest tests/f27_reference/test_api_security_and_owasp_top_10_2023_verification_checklist.py -q` |
| CPython 3.12, 3.13, 3.15, 3.15 free-threaded | not run | the brief paused matrix runs; `uv python list` shows 3.12.13, 3.13.18, 3.14.10, 3.15.2, and a 3.15.0b3 free-threaded build installed locally, not the exact patch levels of the STYLE matrix |
| `TLSVersion.TLSv1_1` assignment | emits `DeprecationWarning` on 3.14.6 | observed in the first test run, then silenced in the test with `warnings.catch_warnings` |
| PyJWT 2.15.1 | all JWT behaviors above | source read, and exercised by the JWT tests in the lab |
| PyJWT 2.10.0 | `iss` compared with substring semantics when `issuer` is a `str`; fixed in 2.10.1 | NVD CVE-2024-53861; not re-run |
| PyJWT before 2.4.0 | algorithm confusion when `get_default_algorithms()` is passed | NVD CVE-2022-29217; not re-run |
| Starlette 1.10.0 | `max_body_size`, the `413` and `500` bypass of user middleware | source read, plus a test that asserts the bypass |
| Starlette before 0.40.0 | multipart parts without `filename` buffered with no size limit | NVD CVE-2024-47874; not re-run |
| Uvicorn 0.54.0 | `Server: uvicorn` unless `server_header` is false or a configured `--header` names `server`; an app-set `server` is sent in addition, not instead | source read (uvicorn/config.py, uvicorn/protocols/http/h11_impl.py), not run against a live server |
| Hypercorn 0.18.0 | appends `server: hypercorn-h11` (or `-h2`, `-h3`) after the application's headers unless `include_server_header` is false (default true) | source read: hypercorn/config.py, `Config.response_headers`; hypercorn/protocol/h11.py, `H11Protocol.stream_send`; not run against a live server |
| Granian 2.8.7 | adds `server: granian` only when the application's response headers contain no `server`; no option removes it, and its own `404`, `500`, and WebSocket-rejection responses always carry it | source read at tag v2.8.7: `src/http.rs` (`HV_SERVER`), `src/asgi/io.rs` (`adapt_headers`: `ret.entry(HK_SERVER).or_insert(HV_SERVER)`), `src/conversion.rs` (`headers_from_py`, the WSGI and RSGI path); `grep` for `server_header` and `include_server` over `src` and `granian` finds nothing; not run against a live server |
| HTTP/1.1, HTTP/2, HTTP/3 | `Early-Data` and `425` model multiplexed requests partly in early data | RFC 8470 Section 2 names HTTP/2 and HTTP/QUIC; the lab ran no HTTP/2 or HTTP/3 traffic |
| TLS 1.3 handshake on loopback | negotiated `TLSv1.3` with a `TLS_` suite; a client capped at TLS 1.2 is refused | ran: 2 `socket` tests on 3.14.6 |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f27_reference/api_security_checklist.py).
Test: [test](../labs/tests/f27_reference/test_api_security_and_owasp_top_10_2023_verification_checklist.py).

The core is a verifier that treats the token header as untrusted input and the policy as server-owned.
Simplified excerpt (verbatim lines of `verify_access_token`, docstring kept):

```python
def verify_access_token(
    token: str, keys: Mapping[str, VerificationKey], policy: AccessTokenPolicy
) -> dict[str, Any]:
    """Validate a JWT access token the way a resource server must (RFC 9068 Section 4)."""
    try:
        header = jwt.get_unverified_header(token)
    except jwt.PyJWTError as exc:
        raise TokenRejected("malformed") from exc
    if header.get("typ") not in ACCESS_TOKEN_TYP_VALUES:
        raise TokenRejected("typ")
    alg = header.get("alg")
    if alg not in policy.algorithms:
        raise TokenRejected("alg")
    for name in FORBIDDEN_KEY_HEADERS:
        if name in header:
            raise TokenRejected(f"header:{name}")
    kid = header.get("kid")
    if not isinstance(kid, str) or _KID_RE.fullmatch(kid) is None:
        raise TokenRejected("kid")
    entry = keys.get(kid)
    if entry is None or entry.algorithm != alg:
        raise TokenRejected("kid")
    try:
        claims: dict[str, Any] = jwt.decode(
            token,
            entry.key,
            algorithms=[entry.algorithm],
            audience=policy.audience,
            issuer=policy.issuer,
            leeway=policy.leeway_seconds,
            options={"require": list(REQUIRED_ACCESS_TOKEN_CLAIMS)},
        )
    except jwt.PyJWTError as exc:
        raise TokenRejected(type(exc).__name__) from exc
    return claims
```

Refresh-token rotation with reuse detection is eleven lines.
Simplified excerpt (the `rotate` method of `RefreshTokenStore`):

```python
    def rotate(self, token: str, client_id: str) -> str:
        record = self._tokens.get(token)
        if record is None or record.client_id != client_id:
            raise OAuthError("invalid_grant", "unknown refresh token")
        if record.family in self._revoked_families:
            raise OAuthError("invalid_grant", "refresh token family revoked")
        if record.used:
            self._revoked_families.add(record.family)
            raise OAuthError("invalid_grant", "refresh token reuse detected; family revoked")
        record.used = True
        return self._mint(record.family, client_id)
```

The header middleware is pure ASGI so it can wrap the outermost application object.
Simplified excerpt (the `__call__` of `SecurityHeadersMiddleware`):

```python
    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        https = scope.get("scheme") == "https"

        async def send_hardened(message: Message) -> None:
            if message["type"] == "http.response.start":
                headers = MutableHeaders(raw=message.setdefault("headers", []))
                for name in DISCLOSURE_HEADERS:
                    if name in headers:
                        del headers[name]
                for name, value in (*BASELINE_API_HEADERS, *self.extra):
                    headers.setdefault(name, value)
                if https and self.hsts is not None:
                    headers.setdefault("strict-transport-security", self.hsts)
            await send(message)

        await self.app(scope, receive, send_hardened)
```

`setdefault` keeps an endpoint's own `Cache-Control` (the test `test_middleware_strips_disclosure_headers_and_keeps_an_endpoint_cache_override` asserts `max-age=60` survives), at the cost that a mistaken endpoint override is not corrected; the audit then reports it.

What the tests prove, grouped:

- Catalog: ten ids in order, no coverage gap, a gap appears when `API6:2023` controls are removed, every named probe exists in the module.
- JWT: `alg: none` and an `HS256` token keyed with the public PEM are rejected with reason `alg`; PyJWT itself raises `InvalidKeyError` for a PEM HMAC secret even when `HS256` is allowed; a key bound to another algorithm, wrong or missing `iss`, `aud`, `exp`, each of `sub`, `client_id`, `iat`, `jti`, wrong `typ`, the four key-location headers, suspicious `kid` values, a foreign signature, and a tampered payload are all rejected; `iss` containing the expected value as a substring is rejected; PyJWT skipping `iss` without `issuer=` is asserted as a library fact.
- OAuth: nine near-miss redirect URIs rejected, loopback port variation accepted for IP literals only, implicit and `plain` PKCE refused, the RFC 7636 Appendix B vector reproduced, a wrong verifier burns the code, the downgrade case rejected, rotation reuse revokes the newest token too.
- TLS: default contexts pass, a TLS 1.1 floor and a TLS 1.2 ceiling fail, a client with `CERT_NONE` fails `TLS-04`, early data gets `425` unless the route opts in for a safe method, HSTS grammar cases, and a real loopback TLS 1.3 handshake.
- Headers: each removed header fails exactly its control, `private, No-Store` passes while `no-cache` fails, wildcard CORS with credentials fails, HSTS appears only on `https` scope, `500` and `413` bypass `add_middleware` but not the outer wrapper.
- Surface: an unsecured `DELETE /orders/{order_id}` is the only failing operation of a FastAPI app, `security: [{}]` is flagged, docs exposure is detected.

Captured run, from the `labs/` workspace directory, CPython 3.14.6 (`Python 3.14.6 (main, Jun 23 2026, 15:46:31) [Clang 22.1.3 ]`), macOS 27.3 arm64, OpenSSL 3.5.7:

```text
$ uv run --frozen pytest tests/f27_reference/test_api_security_and_owasp_top_10_2023_verification_checklist.py -q
........................................................................ [ 65%]
......................................                                   [100%]
110 passed in 0.73s
```

A scratch probe against the same Starlette app (`max_body_size=10`, `add_middleware(SecurityHeadersMiddleware)` for "inner", `SecurityHeadersMiddleware(app)` for "outer", HTTPS base URL) printed this, which the test `test_user_middleware_misses_500_and_413_but_an_outer_wrapper_covers_them` asserts:

```text
inner GET /ok 200 nosniff max-age=63072000; includeSubDomains
inner GET /nope 404 nosniff max-age=63072000; includeSubDomains
inner GET /boom 500 NO-HEADERS None
inner POST /echo 413 NO-HEADERS None
outer GET /ok 200 nosniff max-age=63072000; includeSubDomains
outer GET /nope 404 nosniff max-age=63072000; includeSubDomains
outer GET /boom 500 nosniff max-age=63072000; includeSubDomains
outer POST /echo 413 nosniff max-age=63072000; includeSubDomains
```

## Pitfalls

> [!warning] `jwt.decode` without `issuer=` accepts any issuer
> Trigger: `jwt.decode(token, key, algorithms=["ES256"], audience="api")` with no `issuer`.
> Symptom: a validly signed token from another tenant's issuer with the same key material, or any token your key set accepts, passes with `iss` untouched; the lab test `test_pyjwt_decode_skips_the_issuer_check_when_issuer_is_not_passed` decodes `iss` of `https://evil.test`.
> Fix: always pass `issuer=` and list `iss` in `options={"require": [...]}`.
> History: PyJWT 2.10.0 introduced an `iss` comparison bug where a `str` issuer was matched with `in`, so, in NVD's own example, `"acb"` was accepted for `"_abc_"`; patched in 2.10.1 (NVD CVE-2024-53861).

> [!warning] Algorithm confusion through a permissive `algorithms` list
> Trigger: the verifier passes every algorithm the library supports, or reads `alg` from the token to choose the verification method.
> Symptom: an attacker signs an `HS256` token using the RSA or EC public key as the HMAC secret.
> Documented cases: `jsonwebtoken` before 4.2.2 (NVD CVE-2015-9235), PyJWT when `get_default_algorithms()` is passed, fixed in 2.4.0 (NVD CVE-2022-29217), and `python-jose` through 3.3.0 with OpenSSH ECDSA keys and other key formats (NVD CVE-2024-33663).
> Fix: a one-element allow-list per key, a key object bound to its algorithm, and a library that rejects PEM as an HMAC secret; the lab proves both the allow-list rejection and the PyJWT key-preparation guard.

> [!warning] Hardening middleware that never sees the error paths
> Trigger: `app.add_middleware(SecurityHeadersMiddleware)` on Starlette or FastAPI.
> Symptom: `200` and `404` carry `X-Content-Type-Options` and HSTS, but an unhandled-exception `500` and an over-limit `413` do not (measured above), so scanners and browsers see unhardened error pages.
> Fix: wrap the ASGI application object itself, or set the headers at the edge proxy for every status; `HDR-06` is the control that asks for this.

> [!warning] Partial matching of redirect URIs
> Trigger: an authorization server allowing registered prefixes, patterns, or sub-paths.
> Symptom: the code or token is delivered to an attacker-controlled path on a registered host; RFC 9700 Section 4.1.3 advises "simplifying the required logic" by exact matching because pattern matching "causes security issues".
> Fix: exact string comparison; the only exception is the port of an `http` loopback IP literal (RFC 8252 Section 7.3), and the lab rejects `localhost` by name, trailing slashes, case changes, and fragments.

> [!warning] PKCE that is optional per request
> Trigger: the authorization server enforces PKCE only when `code_challenge` is present.
> Symptom: an attacker strips the parameter on their own device, obtains a code not bound to any challenge, and plants it in the victim's session; the client then sends its own `code_verifier` and receives the attacker's tokens (RFC 9700 Section 4.8.1).
> Fix: mandate PKCE, and reject a token request that carries `code_verifier` when the stored code has no challenge (RFC 9700 Section 4.8.2); the test `test_a_code_issued_without_a_challenge_rejects_any_verifier_downgrade` covers it.

> [!warning] Treating `no-cache` or `private` as "do not store"
> Trigger: `Cache-Control: no-cache` on authenticated responses.
> Symptom: `no-cache` allows storage and only forces revalidation, so private conversations can land in a browser cache; OWASP `API8:2023` scenario #2 describes a direct-message API that omitted `Cache-Control`.
> Fix: `no-store` (RFC 9111 Section 5.2.2.5), and keep sensitive responses out of the browser Cache API, which ignores HTTP caching headers.

> [!warning] 0-RTT on non-idempotent endpoints
> Trigger: a TLS terminator enables early data and forwards `POST /payments` as is.
> Symptom: a network attacker replays the early-data flight and the request runs twice; TLS cannot prevent the second class of attack, where a client retries a rejected 0-RTT request, so applications must handle duplicates (RFC 9846 Section 8).
> Fix: disable 0-RTT or make the origin answer `425` for any request marked `Early-Data: 1` unless the route is explicitly replay-safe (RFC 8470 Section 3, Section 5.2).

> [!warning] Optional authentication encoded as `security: [{}]`
> Trigger: an OpenAPI operation lists an empty requirement object next to a real one.
> Symptom: tooling that only checks "does the operation have a `security` key" reports it as protected, while the spec says an empty object makes security optional (OpenAPI 3.1.1).
> Fix: audit that every alternative names at least one scheme; the lab flags `[{}]`, `[]`, and mixed lists.

> [!warning] Unbounded request bodies and logging that interprets input
> Trigger: no body limit on form parsing, or a logger that expands placeholders from headers.
> Symptom: Starlette before 0.40.0 buffered multipart parts without a `filename` with no size limit (NVD CVE-2024-47874); Log4j2 2.0-beta9 through 2.15.0 (excluding 2.12.2, 2.12.3, and 2.3.1) performed JNDI lookups on attacker-controlled log messages (NVD CVE-2021-44228), the pattern of the first scenario in OWASP `API8:2023`, which describes a logging utility with "placeholder expansion and JNDI" without naming Log4j; the HTTP/2 protocol let request cancellation reset many streams quickly, exploited in the wild from August to October 2023 (NVD CVE-2023-44487).
> Fix: set `max_body_size` on the application, patch libraries and servers on a schedule, and run `API4:2023` limits at the edge as well.

## Security and robustness

Threat model: the attacker controls every byte of the request, including the token header, the `redirect_uri`, `Early-Data` if an intermediary is lax, and any `Origin`; they may sit on the network path before TLS completes; and they can read your OpenAPI document if you expose it.

- Fix policy on the server.
  Every validator in the lab takes a policy object and ignores the attacker's choice of algorithm, `typ`, or `kid` unless it lies inside that policy.
- Fail closed and fail early.
  The verifier rejects on header shape before any key operation, so `jku`, `x5u`, `jwk`, and `x5c` never trigger a fetch or a trust decision (`API7:2023`, `API2:2023`).
- Constant-time comparison for secrets. `AuthorizationCodeStore.redeem` compares the `S256` challenge with `hmac.compare_digest`; a mismatch burns the code, so an attacker cannot use the store as a verifier oracle.
- Single use with family revocation.
  Reuse of a rotated refresh token revokes the whole family, so the stolen token and the live one both die, at the cost of forcing the legitimate user back through authorization (RFC 9700 Section 4.14.2).
- Defense in depth for headers.
  Apply them at the application wrapper and at the proxy, because each misses cases the other covers; the proxy cannot know your `Cache-Control` intent, and the app cannot see a connection the proxy terminated.
- Review the checklist as code.
  A failing control prints its id, and `Report.exit_code()` is 1 when any finding fails, which fits a CI gate.
- Robustness of the lab itself.
  All keys are generated per run, no test touches the network, the two TLS tests bind `127.0.0.1:0` and use 5 second socket timeouts, and the server thread is joined with a timeout.

What the checklist cannot show:

- `API1:2023`: OWASP notes that comparing the session user id to the id parameter "isn't a sufficient solution"; the check is per-object in every code path, and the control here is a pointer, not a probe.
- `API6:2023`: the risk "doesn't necessarily come from implementation bugs", so the review is a product and abuse-case review.
- Correct crypto inside libraries: RFC 8725 Section 3.4 requires validating inputs such as ECDH-ES points inside the JOSE library, which this verifier cannot see; pin and patch the library.
- Revocation: a stateless JWT stays valid until `exp`; the OWASP REST cheat sheet suggests a `jti` denylist after logout, which this note does not implement.

## The principal's view

The decision is where the review lives.
A one-time spreadsheet audit decays within a quarter; a catalog of controls with machine-checkable probes in CI keeps the claim "we meet RFC 9700 and RFC 8725" true after the next dependency bump.
The cost is maintaining the catalog when specifications move: RFC 9846 replaced RFC 8446 in July 2026, and OAuth 2.1 is still a draft, so each control stores its source and a review date.

Trade-offs a staff-plus engineer should state:

- JWT access tokens against opaque tokens with introspection.
  JWTs give offline verification and lower latency, but force you to carry the full RFC 8725 and RFC 9068 checklist and cannot be revoked before `exp`; introspection (RFC 7662, referenced by OAuth 2.1 draft-17 Section 5.2) centralizes revocation at the cost of a network hop per validation.
- Verify at the edge only, or in every service.
  Edge-only verification is cheaper but turns any internal foothold into a bypass (`API2:2023` mentions microservices reachable without authentication); verifying again in each service costs latency and key distribution (see [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]] and [[API-Authentication-Architecture-Edge-Verification-vs-Zero-Trust-Propagation]]).
- Bearer tokens against sender-constrained tokens.
  DPoP or mutual TLS removes the replay value of a leaked token (RFC 9700 Section 2.2.1) but adds client key management and a 12-step proof check per request.
- Headers in application code against the gateway.
  The gateway gives one policy for all services; the application wrapper survives a gateway bypass and is testable in unit tests.
- Adopt OAuth 2.1 now or wait.
  Meet the 2.1 draft where it is stricter, notably PKCE for every client and no tokens in query strings, and cite RFC 9700 as the normative reference until the draft is published.

Choose something other than this checklist when the dominant risk is authorization logic: use model-based authorization tests, policy engines, and abuse-case reviews, and use the checklist only as the floor.
Choose a managed identity provider and a managed gateway when your team cannot staff the maintenance of a JOSE and OAuth implementation; the lab authorization-server classes are teaching models, not production servers.

## Interview questions

> [!question] L5: Why must the verifier, not the token, choose the JWT algorithm?
>
> > [!success]- Answer
> > The `alg` header is attacker-controlled input, so honoring it lets an attacker pick `none` or switch an `RS256` or `ES256` token to `HS256` keyed with the published public key.
> > RFC 8725 Section 3.1 requires libraries to let the caller specify the supported algorithm set and requires each key to be used with exactly one algorithm.
> > In PyJWT, `algorithms=` is mandatory when verifying and a header `alg` outside it raises `InvalidAlgorithmError`.
> >
> > Follow-up: What extra guard does PyJWT 2.15.1 add if you allow `HS256` and pass a PEM public key anyway?

> [!question] L5: What is the difference between `Cache-Control: no-cache` and `no-store` for an authenticated API response?
>
> > [!success]- Answer
> > `no-cache` lets a cache store the response but requires revalidation before reuse.
> > `no-store` forbids a cache from storing any part of the request or response and from using it for another request (RFC 9111 Section 5.2.2.5).
> > Neither controls the browser Cache API, which ignores HTTP caching headers.
> >
> > Follow-up: Why does RFC 9111 still say `no-store` is not a reliable privacy mechanism?

> [!question] L5: What should a resource server following OAuth 2.1 draft-17 do when a client sends `access_token` as a query parameter?
>
> > [!success]- Answer
> > It must ignore the query parameter and authenticate only via the `Authorization: Bearer` header (or the narrow form-body method).
> > Draft-17 Section 5.1 says clients MUST NOT send the token in a URI query parameter and resource servers MUST ignore it.
> > OWASP `API2:2023` lists tokens in the URL as a vulnerability condition, and RFC 9700 Section 4.3.2 gives browser history as the leak path.
> > RFC 9700 Section 4.3.2 already carries the client-side MUST NOT, so a published RFC backs the rule.
> >
> > Follow-up: Which published RFC already says clients MUST NOT do this, so you do not have to cite a draft?

> [!question] L6: Predict the output of these three calls.
>
> ```python
> parse_hsts("max-age=63072000;includeSubDomains;max-age=0")
> parse_hsts('MAX-AGE="31536000"; preload')
> early_data_verdict("GET", [("early-data", "0")])
> ```
>
> > [!success]- Answer
> > The first returns `None` because a repeated directive makes the whole field invalid and a user agent MUST ignore it (RFC 6797 Section 6.1).
> > The second returns `HstsPolicy(max_age=31536000, include_subdomains=False, preload=True)` because names are case-insensitive, the quoted value is unescaped, and `preload` is skipped by RFC 6797 but recorded by the lab.
> > The third returns `425`, because any `Early-Data` field line counts as early data whatever its value and the route has not opted in (RFC 8470 Section 5.1).
> >
> > Follow-up: Which of these outputs changes if the route sets `route_allows_early_data=True` and the method is `POST`?

> [!question] L6: Debug this API. Why is it exploitable, and what do you change?
>
> ```python
> @app.get("/orders")
> async def orders(token: str = Query(...)):
>     claims = jwt.decode(
>         token,
>         PUBLIC_KEY_PEM,
>         algorithms=list(jwt.algorithms.get_default_algorithms()),
>         audience="orders",
>     )
>     return load_orders(claims["sub"])
> ```
>
> > [!success]- Answer
> > The token travels in the query string, which OAuth 2.1 draft-17 forbids and OWASP `API2:2023` flags.
> > The algorithm list is every supported algorithm, the pattern behind NVD CVE-2022-29217, so use one algorithm bound to the key.
> > There is no `issuer=`, so PyJWT skips the `iss` check; there is no `require` list, so a token without `exp` never expires; and there is no `typ` check, so an ID token can be replayed as an access token.
> > The fix is the lab's `verify_access_token`: header bearer only, one allow-listed algorithm per `kid`, `issuer=`, `audience=`, `require` of the seven RFC 9068 claims, and `typ` equal to `at+jwt`.
> >
> > Follow-up: After the fix, which OWASP risk still requires a separate test on `load_orders(claims["sub"])`?

> [!question] L6: Your security-headers middleware is registered with `app.add_middleware` and a scanner reports missing headers on some responses, so which responses and why?
>
> > [!success]- Answer
> > Responses from an unhandled exception (`500`) and from the body-limit layer (`413`) lack them.
> > In Starlette 1.10.0 `ServerErrorMiddleware` is the outermost layer and `RequestBodyLimitMiddleware` sits outside `user_middleware`, and both write responses without passing through it.
> > Wrap the whole ASGI application object or add the headers at the proxy.
> >
> > Follow-up: How would you prove in CI that the fix covers every status your app can emit?

> [!question] L6: Why does RFC 9700 require rotation or sender-constraining for public-client refresh tokens, and what does the server do on reuse?
>
> > [!success]- Answer
> > A public client cannot authenticate, so a stolen refresh token replays as the client.
> > Rotation issues a new refresh token each time and invalidates the old one while remembering the relationship; reuse of an invalidated token means two parties hold it, and the server cannot tell which, so it revokes the active token (RFC 9700 Section 4.14.2).
> > The legitimate client must obtain a fresh authorization grant, which is the cost.
> >
> > Follow-up: What failure mode does OAuth 2.1 draft-17 Section 4.3.3 warn about with rotation, and what is the alternative?

> [!question] L7+: How would you design the CI gate for this checklist across 200 services, covering what is enforced automatically, what needs evidence, and who owns exceptions?
>
> > [!success]- Answer
> > Automate the controls with deterministic probes: header audits against a running staging instance, TLS floor checks, OpenAPI deny-by-default audits, and token-validator conformance tests that mint bad tokens.
> > Require attached evidence for controls with no probe, such as `API1:2023` object-level tests and `API6:2023` abuse-case reviews.
> > Store each control's source and review date so a spec change (RFC 9846 replacing RFC 8446, OAuth 2.1 becoming an RFC) opens a ticket instead of rotting silently.
> > Exceptions expire, name an owner, and appear in the same report as passes.
> >
> > Follow-up: How do you stop teams from satisfying the probe while violating the intent, for example by allow-listing every route as public?

> [!question] L7+: A partner demands 0-RTT for latency on `POST /orders`, so what do you tell them?
>
> > [!success]- Answer
> > TLS 1.3 gives no replay protection for 0-RTT data, and a per-instance at-most-once guarantee still allows one replay per server instance (RFC 9846 Section 8).
> > Retries after a `425` add a second path to duplicates that TLS cannot prevent.
> > Offer 0-RTT for opted-in safe `GET` routes only, return `425` for everything else when `Early-Data: 1` is present (RFC 8470), and require an idempotency key on `POST /orders` regardless of transport.
> >
> > Follow-up: In a multi-zone deployment, how do you make one zone authoritative for a ticket, and what residual replay count do you accept otherwise?

> [!question] L7+: Should the organization adopt sender-constrained tokens (DPoP or mTLS) or keep bearer JWTs with short lifetimes?
>
> > [!success]- Answer
> > RFC 9700 Section 2.2.1 says authorization and resource servers SHOULD sender-constrain access tokens, because a leaked bearer token is usable by anyone.
> > Short lifetimes bound the window but not the replay; DPoP adds a per-request proof check with 12 steps, and mTLS binds to a certificate but is awkward through TLS-terminating proxies (RFC 9700 Section 4.13).
> > Start with DPoP for browser and mobile public clients and mTLS for service-to-service traffic where you control the proxy chain, and keep bearer tokens only for low-value scopes with strict audience restriction.
> >
> > Follow-up: What new operational failure modes do you accept with DPoP nonces and key loss?

## Related

Prerequisites: [[SQLAlchemy-2-x-Async-Query-Loading-Locking-and-Pool-Reference]]

Next: [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]]

See also: [[API-Authentication-and-Authorization]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/07-Auth-and-Security]]

Authentication and tokens: [[OAuth-2-0-to-OAuth-2-1-and-RFC-9700-Security-BCP]], [[JWT-Cryptographic-Pitfalls-and-RFC-8725-Best-Current-Practices]], [[JWT-JWS-JWK-Structure-and-RFC-9068-Access-Token-Profile]], [[Refresh-Token-Rotation-Reuse-Detection-and-Token-Revocation-Architectures]], [[Sender-Constrained-Tokens-DPoP-RFC-9449-and-mTLS-Binding-RFC-8705]], [[Credential-Stuffing-Brute-Force-Defense-and-Account-Lockout-Traps]]

Transport and headers: [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]], [[TLS-Session-Resumption-0-RTT-Early-Data-and-425-Too-Early]], [[Security-Headers-for-HTTP-APIs-HSTS-Nosniff-Cache-Control-and-Security-Txt]], [[CORS-Protocol-Internals-Preflight-Caching-and-Origin-Reflection-Exploits]]

OWASP risks: [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]], [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]], [[Defeating-BOPLA-and-Mass-Assignment-API3-2023-Strict-Input-Output-Schemas]], [[Unrestricted-Resource-Consumption-API4-2023-Payload-Depth-and-Limit-Guards]], [[Defeating-BFLA-API5-2023-Function-Level-Guards-and-Deny-By-Default-Routers]], [[Protecting-Sensitive-Business-Flows-API6-2023-Anti-Automation-and-Bot-Defense]], [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]], [[Improper-Inventory-Management-API9-2023-and-Unsafe-Consumption-of-APIs-API10-2023]]

Siblings in this folder: [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]], [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]], [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]], [[API-Engineering-Glossary]], [[API-Engineering-Study-Plans-and-Reading-Paths-by-Role-and-Level]]

- Lab: `labs/tests/f27_reference/test_api_security_and_owasp_top_10_2023_verification_checklist.py`

## Further reading

- [RFC 9700 - Best Current Practice for OAuth 2.0 Security](https://www.rfc-editor.org/rfc/rfc9700.html): the normative OAuth security bar; Sections 2, 4.1.3, 4.8, 4.12, 4.13, and 4.14 drive the checklist.
- [draft-ietf-oauth-v2-1-17 - The OAuth 2.1 Authorization Framework](https://www.ietf.org/archive/id/draft-ietf-oauth-v2-1-17.txt): the consolidated profile, still a draft; Sections 1.8, 2.3.1, 4.1.1, and 5.1 are the differences from 2.0.
- [RFC 8725 - JSON Web Token Best Current Practices](https://www.rfc-editor.org/rfc/rfc8725.html): the twelve best practices in Section 3 behind the JWT controls.
- [RFC 9068 - JSON Web Token Profile for OAuth 2.0 Access Tokens](https://www.rfc-editor.org/rfc/rfc9068.html): required claims, `at+jwt`, and the resource-server validation list.
- [RFC 9846 - The Transport Layer Security (TLS) Protocol Version 1.3](https://www.rfc-editor.org/rfc/rfc9846.html): obsoletes RFC 8446; Sections 1.2, 5.5, 8, and 9 matter to reviewers.
- [RFC 8470 - Using Early Data in HTTP](https://www.rfc-editor.org/rfc/rfc8470.html): the `Early-Data` header and `425 Too Early`.
- [RFC 6797 - HTTP Strict Transport Security](https://www.rfc-editor.org/rfc/rfc6797.html): header grammar and the MUST NOT over plain HTTP.
- [RFC 7636 - Proof Key for Code Exchange](https://www.rfc-editor.org/rfc/rfc7636.html): verifier length, `S256`, and the Appendix B test vector.
- [RFC 9449 - OAuth 2.0 Demonstrating Proof of Possession (DPoP)](https://www.rfc-editor.org/rfc/rfc9449.html): the 12 proof checks in Section 4.3.
- [RFC 9111 - HTTP Caching](https://www.rfc-editor.org/rfc/rfc9111.html): Section 5.2.2.5 defines `no-store`.
- [RFC 9525 - Service Identity in TLS](https://www.rfc-editor.org/rfc/rfc9525.html): the host-name verification rules for clients.
- [OWASP API Security Top 10 - 2023](https://owasp.org/API-Security/editions/2023/en/0x11-t10/): the ten risks and their prevention lists.
- [OWASP REST Security Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/REST_Security_Cheat_Sheet.html): the API-specific header table and JWT validation advice.
- [OWASP HTTP Security Response Headers Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/HTTP_Headers_Cheat_Sheet.html): per-header recommendations and deprecated headers.
- [HSTS Preload List submission requirements](https://hstspreload.org/): the minimum `max-age` and the staged ramp-up.
- [OpenAPI Specification 3.1.1](https://spec.openapis.org/oas/v3.1.1.html): the `security` field semantics, including the empty requirement object.
