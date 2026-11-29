---
type: case-study
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://store.steampowered.com/news/19852"
  - "https://www.rfc-editor.org/rfc/rfc9111.txt"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc9213.txt"
  - "https://www.rfc-editor.org/rfc/rfc9211.txt"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-57752"
  - "https://api.osv.dev/v1/vulns/GHSA-g5qg-72qw-gw5v"
  - "https://developers.cloudflare.com/cache/concepts/default-cache-behavior/"
  - "https://developers.cloudflare.com/cache/concepts/cache-control/"
  - "https://developers.cloudflare.com/cache/concepts/vary/"
  - "https://developers.cloudflare.com/cache/how-to/cache-rules/settings/"
  - "https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/RequestAndResponseBehaviorCustomOrigin.html"
  - "https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/controlling-origin-requests.html"
  - "https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/controlling-the-cache-key.html"
  - "https://nginx.org/en/docs/http/ngx_http_proxy_module.html"
  - "https://raw.githubusercontent.com/nginx/nginx/release-1.28.0/src/http/ngx_http_upstream.c"
  - "https://raw.githubusercontent.com/varnishcache/varnish-cache/master/bin/varnishd/builtin.vcl"
  - "https://github.com/encode/starlette/blob/1.10.0/starlette/middleware/sessions.py"
  - "https://raw.githubusercontent.com/varnishcache/varnish-cache/varnish-8.0.0/bin/varnishd/builtin.vcl"
  - "https://repost.aws/knowledge-center/cloudfront-authorization-header"
  - "https://raw.githubusercontent.com/OWASP/API-Security/master/editions/2023/en/0xa8-security-misconfiguration.md"
  - "https://raw.githubusercontent.com/OWASP/API-Security/master/editions/2023/en/0xa1-broken-object-level-authorization.md"
---

# Case Study: Serving User A's Authenticated Profile to User B Due to Missing Vary: Authorization and Misconfigured CDN Edge Caching Rules

> [!summary] Claim
> A CDN edge leaks one user's personal data to another when any of three things is true: a rule makes the edge ignore the origin's `private` and `no-store`, a header that identifies the user reaches the origin but not the cache key, or the cookie that identifies the user is not an `Authorization` header and so gets no protection from `(RFC 9111 Section 3.5)`; `Vary: Authorization` is neither the cause nor the cure, and the fix is a layered one (origin `private, no-store`, edge bypass or credential-keyed rules, and a purge after the fix).

Part of [API Failure Case Studies](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: a shared cache answers from its store when the method, URI, and the request fields named by `Vary` match `(RFC 9111 Section 4, Section 4.1)`, so any identity that selects the content but is absent from that comparison makes the first user's response the answer for everyone, until the entry expires.
- Contract rule: a shared cache must not store a response with `no-store` or an unqualified `private`, and must not reuse a response to a request with `Authorization` unless the response carries `public`, `s-maxage`, or `must-revalidate` `(RFC 9111 Section 3, Section 3.5, Section 5.2.2.7)`; every CDN "ignore the origin and use this TTL" setting suspends all of that.
- Trap: the 2015 Steam Store incident was a caching rule, deployed under a DoS attack, that "incorrectly cached web traffic for authenticated users", so pages for about 34 thousand users, with billing address, purchase history, email address, and partial card and phone digits, were eligible to be shown to strangers for 90 minutes `(Valve, "Update on Christmas Issues", 2015-12-30)`.
- Portability fact: the RFC rules are version-independent `(RFC 9110 Section 6)`, but vendors differ: Cloudflare does not cache JSON by default and bypasses on `Set-Cookie`, Varnish passes any request with `Authorization` or `Cookie` in `builtin.vcl`, and nginx never looks at `Authorization`, so it stores credentialed responses not marked `private`, `no-store`, or `no-cache` unless you add `proxy_cache_bypass` and `proxy_no_cache` conditions `(as of 2026-11)`.
- When not to use the lab's "bypass credentialed requests" fix: for public data that merely arrives with a cookie (analytics cookies are the usual case), where it removes caching for every request that carries the cookie; there, strip the unrelated cookie at the edge or key on the subset that matters.

## Mental model

```mermaid
sequenceDiagram
    participant A as Alice
    participant B as Bob
    participant E as Edge cache<br/>(rule: cache everything, TTL 120 s)
    participant O as Origin API
    A->>E: GET /v1/profile<br/>Authorization: Bearer alice
    E->>O: forward (miss)
    O-->>E: 200 {"user": "alice", ...}<br/>Cache-Control: private, no-store
    Note over E: rule ignores the origin directives<br/>key = host + path + query<br/>stored for 120 s
    E-->>A: 200 alice
    B->>E: GET /v1/profile<br/>Authorization: Bearer bob
    Note over E: key matches, entry fresh,<br/>Authorization is not in the key
    E-->>B: 200 {"user": "alice", ...}<br/>Cache-Status: edge; hit
    Note over O: Bob's request never reached the origin<br/>no origin log line, no authorization check
```

Alice's request misses, reaches the origin, and the origin does everything right: it authenticates her, builds her profile, and labels the response `private, no-store`.
The edge rule then discards that label and stores the body under a key made of host, path, and query.
Bob's request produces the same key, so the edge answers from the store; the origin, which is the only component that knows who Bob is, is never asked, which is why no server-side authorization log shows the leak.
The leak lasts exactly as long as the forced TTL, and each request inside that window is one more disclosure.

## How it works

### The incident: Steam Store, 2015-12-25

Valve's follow-up statement is the primary source `(Valve, "Update on Christmas Issues", store.steampowered.com/news/19852, 2015-12-30)`.
Early on 2015-12-25 (Pacific time) the Steam Store was the target of a DoS attack, and traffic to the store "increased 2000% over the average traffic during the Steam Sale".
"caching rules managed by a Steam web caching partner were deployed" to protect the store servers.
During the second wave "a second caching configuration was deployed that incorrectly cached web traffic for authenticated users".
Responses "varied from users seeing the front page of the Store displayed in the wrong language, to seeing the account page of another user".
Between 11:50 PST and 13:20 PST (90 minutes) store page requests "for about 34k users" containing sensitive information "may have been returned and seen by other users", including billing address, the last four digits of a Steam Guard phone number, purchase history, the last two digits of a credit card number, and email address.
Valve states the cached requests did not include full card numbers, passwords, or enough data to log in as another user.
The remediation was a shutdown of the store, a review of all caching configurations, confirmation that the new configuration was deployed "to all partner servers", and confirmation that "all cached data on edge servers had been purged".
Valve does not name the caching partner, the exact rule, or the mechanism by which authenticated traffic became cacheable; everything below the statement's level of detail is a reconstruction of how such a failure arises, and the lab models those mechanisms, not Steam's private configuration.
The note therefore makes no claim about which of the root causes below Steam's rule used.

### Gate 1: what a cache may store (RFC 9111 Section 3)

A cache must not store a response unless, among other conditions, `no-store` is absent, "if the cache is shared: the `private` response directive is either not present or allows a shared cache to store a modified response", and "if the cache is shared: the `Authorization` header field is not present in the request ... or a response directive is present that explicitly allows shared caching" `(RFC 9111 Section 3)`.
`no-store` also forbids using the response to satisfy any other request, and RFC 9111 warns it "is not a reliable or sufficient mechanism for ensuring privacy" because "malicious or compromised caches might not recognize or obey this directive" `(RFC 9111 Section 5.2.2.5)`.
The unqualified `private` directive "indicates that a shared cache MUST NOT store the response", but "the qualified form of the directive is often handled by caches as if an unqualified private directive was received" `(RFC 9111 Section 5.2.2.7)`.

### Gate 2: reuse of a response to an authenticated request (Section 3.5)

"A shared cache MUST NOT use a cached response to a request with an Authorization header field ... to satisfy any subsequent request unless the response contains a Cache-Control field with a response directive that allows it to be stored by a shared cache", and the directives with that effect are `must-revalidate`, `public`, and `s-maxage` `(RFC 9111 Section 3.5)`.
`public` "permits a shared cache to reuse a response to a request containing an Authorization header field" `(RFC 9111 Section 5.2.2.9)`.
This protection is keyed to one request field.
A session cookie gets none of it: RFC 9111 states that `Set-Cookie` "does not inhibit caching; a cacheable response with a `Set-Cookie` header field can be (and often is) used to satisfy subsequent requests" `(RFC 9111 Section 7.3)`.
Starlette's `SessionMiddleware` adds `Vary: Cookie` when the session was accessed `(starlette 1.10.0 starlette/middleware/sessions.py, SessionMiddleware.__call__, send_wrapper, add_vary_header("Cookie"))`, which is the origin doing the cache's job for it.

### Gate 3: the cache key and Vary (Section 4.1)

On a lookup the cache must not use a stored response with a `Vary` field "unless all the presented request header fields nominated by that Vary field value match those fields in the original request", and "if ... a header field is absent from a request, it can only match another request if it is also absent there"; `Vary: *` "always fails to match" `(RFC 9111 Section 4.1)`.
Two facts follow that matter for this case.
First, RFC 9110 says "there is no need to send the Authorization field name in Vary because reuse of that response for a different user is prohibited by the field definition" `(RFC 9110 Section 12.5.5)`, so the missing `Vary: Authorization` in the title is not a defect by itself: it is protection that the protocol delegates to Section 3.5.
Second, that delegation holds only if the cache actually sees the `Authorization` field.
If a cache hides the header from its own key and `Vary` comparison but still forwards it to the origin, both users present "absent" and match, and even an origin that sends `Vary: Authorization` is bypassed; the lab reproduces this as `vary-authorization-blinded-by-hidden-header`.

### The five root causes, each as a switch in the lab

| Root cause | Real-world shape | Lab switch |
|---|---|---|
| The edge ignores origin cache directives and forces a TTL | Cloudflare Cache Rules, Edge TTL, "Ignore cache-control header and use this TTL", which "completely" ignores the header `(Cloudflare, Cache rules settings)` | `EdgeConfig(respect_origin=False, override_ttl=120)` |
| The `Authorization` rule is not implemented or is disabled | Cloudflare with Origin Cache Control off (an Enterprise-only option): "Presence of Authorization header. Content may be cached." `(Cloudflare, Origin Cache Control, Conditions)` | `enforce_authorization_rule=False` |
| A credential reaches the origin but not the cache key | AWS: an origin request policy specifies information to include in origin requests "but not include in the cache key" `(AWS CloudFront Developer Guide, Understand origin request policies)` | `hidden_headers=frozenset({"authorization"})` |
| The credential is a cookie, so Section 3.5 never applies | any cookie-session API behind a compliant cache with only `max-age` `(RFC 9111 Section 3.5, Section 7.3)` | `ALICE_COOKIE` rows of the matrix |
| The fix reaches the origin or edge config but not the store | Valve purged "all cached data on edge servers" before reopening | `Edge.purge_all` |

For the third row, CloudFront itself closes the `Authorization` variant by design: with no header-based caching configured it "removes the Authorization header field" from `GET` and `HEAD` requests before forwarding `(AWS CloudFront Developer Guide, Request and response behavior for custom origins)`, and AWS documents only two ways to forward it, a cache policy that puts `Authorization` in the cache key, or, "if caching is turned off", the `AllViewer` and `AllViewerExceptHostHeader` origin request policies `(AWS Knowledge Center, "Configure CloudFront to forward the Authorization header to the origin")`.
On CloudFront the forward-but-do-not-key shape therefore applies to session cookies and custom credential headers, which an origin request policy can forward without keying; the lab's `hidden_headers` switch models the general shape on `Authorization` because other edges and hand-written proxy rules have no such guard.

### Vendor defaults that decide whether you are exposed

| Component | What it does with `Authorization`, cookies, and origin directives | Source |
|---|---|---|
| Cloudflare (default) | "does not cache HTML or JSON by default"; does not cache when `Cache-Control` is `private`, `no-store`, `no-cache`, or `max-age=0`, or when `Set-Cookie` exists | Cloudflare, Default cache behavior |
| Cloudflare, Origin Cache Control on | with `Authorization`, content is cached only if `must-revalidate`, `public`, or `s-maxage` is present; Free, Pro, and Business have it on and cannot turn it off, and only Enterprise can disable it | Cloudflare, Origin Cache Control |
| Cloudflare, Edge TTL override | "Completely ignore any cache-control header on the response" | Cloudflare, Cache rules settings |
| Varnish `builtin.vcl` | `vcl_req_authorization` and `vcl_req_cookie` each `return (pass)` ("Not cacheable by default", "Risky to cache by default"); `vcl_beresp_control` calls `vcl_beresp_hitmiss` for a response whose `Surrogate-Control` matches `no-store`, or, only when `Surrogate-Control` is absent, whose `Cache-Control` matches `no-cache`, `no-store`, or `private`; so a `Surrogate-Control` header without `no-store` makes Varnish skip the `private` check | varnish-cache `varnish-8.0.0` `bin/varnishd/builtin.vcl`, `vcl_req_authorization`, `vcl_req_cookie`, `vcl_beresp_control` (identical on master as fetched 2026-11-28) |
| nginx 1.28.0 | the `ngx_http_upstream.c` source contains no reference to `Authorization`; a `Cache-Control` value containing the substring `no-cache`, `no-store`, or `private` sets `u->headers_in.no_cache = 1` unless `proxy_ignore_headers Cache-Control` is set or a non-zero `X-Accel-Expires` overrides it | nginx `release-1.28.0` `src/http/ngx_http_upstream.c`, `ngx_http_upstream_process_cache_control` |
| nginx key | default `proxy_cache_key $scheme$proxy_host$request_uri`, so no credential is in the key unless you add one | nginx `ngx_http_proxy_module` docs |
| nginx conditions | `proxy_cache_bypass` decides whether a response is taken from the cache; `proxy_no_cache` decides whether it is saved; the docs' examples use `$http_authorization` in both | nginx `ngx_http_proxy_module` docs |

Two details from the nginx source matter operationally.
The check is a substring match on the whole header value, so it also fires on an unrelated token that contains `private`, and a non-zero `X-Accel-Expires` defeats it in either header order.
If `X-Accel-Expires` arrives first, `r->cache->valid_sec` is already non-zero and the check is skipped by `goto extensions` `(nginx 1.28.0 src/http/ngx_http_upstream.c, ngx_http_upstream_process_cache_control)`; if `Cache-Control` arrives first, the later `X-Accel-Expires` sets `valid_sec` and resets `u->headers_in.no_cache = 0` `(nginx 1.28.0 src/http/ngx_http_upstream.c, ngx_http_upstream_process_accel_expires)`.
This matches the documentation, which gives the response header priority over `proxy_cache_valid` and consults `Expires` or `Cache-Control` only when the response has no `X-Accel-Expires` field `(nginx ngx_http_proxy_module docs, proxy_cache_valid)`, so an origin or an upstream layer that emits `X-Accel-Expires` makes a `private` response cacheable.
And a configuration that sets only `proxy_cache_bypass $http_authorization` serves credentialed requests from the origin but still saves the response for the next anonymous request, because saving is governed by `proxy_no_cache`.

### Targeted cache fields add a second policy plane

`CDN-Cache-Control` and similar fields let the origin give the CDN a policy different from the one it gives browsers.
A cache that supports a targeted field "MUST select the first ... field with a valid, non-empty value", and "MUST ignore the Cache-Control and Expires header fields in that response" `(RFC 9213 Section 2.2)`.
So a response carrying `Cache-Control: private, no-store` and `CDN-Cache-Control: max-age=60` is cacheable at that CDN.
RFC 9213 itself warns that multiple policies "can result in confusion about how a response will be cached in different systems, potentially resulting in unintentional reuse of responses with sensitive information" `(RFC 9213 Section 5)`.
Cloudflare applies its `Authorization` rule when `Cloudflare-Cdn-Cache-Control` is set, allowing only `s-maxage`, `must-revalidate`, or `public` and otherwise returning `BYPASS` `(Cloudflare, Origin Cache Control, note under Conditions)`.

### A second real instance: CVE-2025-57752 (Next.js)

NVD records that Next.js before 14.2.31, and from 15.0.0 before 15.4.5, had Image Optimization API routes "affected by cache key confusion": when images returned from API routes "vary based on request headers (such as Cookie or Authorization), these responses could be incorrectly cached and served to unauthorized users" `(NVD CVE-2025-57752, published 2025-08-29, weakness CWE-524)`.
The advisory is GHSA-g5qg-72qw-gw5v and the fixed releases are 14.2.31 and 15.4.5 `(OSV GHSA-g5qg-72qw-gw5v)`.
It is the same class as the Steam incident at framework level: a cache whose key omits the header that selected the content.

### Observing it: Cache-Status

`Cache-Status` is the observable record `(RFC 9211 Section 2)`.
`hit` means "the request was satisfied by the cache; that is, it was not forwarded", `fwd` carries the reason (`bypass`, `uri-miss`, `vary-miss`, and others) `(RFC 9211 Section 2.1, Section 2.2)`, and `stored` says whether the response was saved `(RFC 9211 Section 2.5)`.
A `hit` on a URL that carries a credential is the signal to alert on.
The header is also a probe for attackers, so RFC 9211 suggests sending it only to authorized clients `(RFC 9211 Section 6)`.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Steam Store leak window | 11:50 PST to 13:20 PST = 90 minutes | Valve statement, 2015-12-30 |
| Steam accounts whose page may have been shown to others | about 34 thousand | Valve statement |
| Steam traffic during the attack | "2000%" over the average during the Steam Sale | Valve statement |
| `delta-seconds` ceiling in a cache | 2147483648 (2^31) | `(RFC 9111 Section 1.2.2)` |
| Directives that unlock reuse of `Authorization` responses | 3: `public`, `s-maxage`, `must-revalidate` | `(RFC 9111 Section 3.5)` |
| Lab: origin calls for 1 request from Alice plus 49 from Bob under the forced-TTL rule | 1 | lab, `test_one_origin_call_serves_every_user_inside_the_ttl` |
| Lab: forced TTL boundary | Bob sees Alice at t+119 s, sees himself at t+120 s | lab, `test_leak_window_ends_at_the_forced_ttl` |
| Lab: leaking rows in the 10-row matrix | 5 of 10 | lab, `test_leak_matrix` |
| Lab: stored entries after a key-rule change without a purge | 2 (the poisoned one is stranded, not removed) | lab, `test_new_key_rule_strands_the_old_entry_without_a_purge` |
| Lab: tests in the module | 27 passed in 1.12 s (wall time of one run; not a benchmark) | `uv run --frozen pytest ... -q`, CPython 3.14.6, macOS 27.3 (Darwin 27.3.0) arm64, re-run 2026-11-28 |
| Leak amplification | one disclosure per request inside the TTL, so (TTL x request rate) minus 1 | arithmetic from the lab's first row |

The practical bound is the product of the forced TTL and the request rate for that key: at the lab's 120 s TTL and 50 requests the origin saw 1 call and 49 requests were disclosures.
The lab's numbers are logical counts, not performance measurements.

## Portability

| Axis | Result | Proof |
|---|---|---|
| CPython 3.14.6 (arm64 macOS) | all 27 tests pass | ran here, see Worked example |
| CPython 3.12, 3.13, 3.15, 3.15t | not run | lab verification across the matrix was paused by the user on 2026-11-11 for this draft |
| Edge semantics on HTTP/1.1, HTTP/2, HTTP/3 | identical: caching rules are defined on the version-independent message abstraction | `(RFC 9110 Section 6)`, `(RFC 9111 Section 3)` |
| ASGI servers (Uvicorn, Hypercorn, Granian) | not applicable: the lab drives the ASGI callable in process and never starts a server; the leak is in the cache, not the server | lab design |
| Cloudflare | not cached by default for JSON; leaks only after a rule makes the response eligible and then either the Edge TTL override ignores origin directives, the credential is a cookie and the origin sends a shared lifetime, or (Enterprise, Origin Cache Control off) the `Authorization` condition is skipped | Cloudflare docs, `(as of 2026-11)` |
| Varnish | passes `Authorization` and `Cookie` requests by default | `builtin.vcl` at `varnish-8.0.0`, same on master as fetched 2026-11-28 |
| nginx | caches by default key without credential; honors `private` and `no-store` only via substring match, and not at all when `X-Accel-Expires` is non-zero | nginx 1.28.0 source |
| Qualified `private="field"` | treated as unqualified by many caches | `(RFC 9111 Section 5.2.2.7)` note |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f24_api_failure_case_studies/cdn_cache_leak.py).
Test: [test](../labs/tests/f24_api_failure_case_studies/test_case_study_cdn_cache_leak_of_authenticated_pii_responses.py).

The edge is an ASGI middleware with the switches described above; the origin is a Starlette app whose `Cache-Control` and `Vary` are set by an `OriginPolicy`.
The configuration, including the incident-shaped `CACHE_EVERYTHING` rule:

```python
@dataclass(frozen=True, slots=True)
class EdgeConfig:
    """Edge cache rules; the defaults are an RFC 9111 compliant shared cache."""

    respect_origin: bool = True
    override_ttl: int = 0
    enforce_authorization_rule: bool = True
    hidden_headers: frozenset[str] = frozenset()
    key_headers: tuple[str, ...] = ()
    bypass_headers: frozenset[str] = frozenset()


# The incident shape: a rule deployed under attack that caches everything for 120 s.
CACHE_EVERYTHING = EdgeConfig(
    respect_origin=False, override_ttl=120, enforce_authorization_rule=False
)
```

Lookup compares the `Vary` fields against the edge's view of the request, and a hidden header is absent from that view (excerpt of `Stored.usable`):

```python
    def usable(self, now: float, view: Mapping[str, str]) -> bool:
        """Fresh, and every `Vary` field matches (RFC 9111 Section 4.1); `*` never matches."""
        if now - self.stored_at >= self.lifetime or "*" in self.vary:
            return False
        return all(view.get(n) == v for n, v in zip(self.vary, self.selecting, strict=True))
```

The admission decision (excerpt of `Edge._refusal`).
With `respect_origin=False` the first branch returns before `no-store`, `private`, or `Authorization` are even inspected, which is exactly what an "ignore the origin" rule does.

```python
    def _refusal(self, status: int, view: Mapping[str, str], directives: Directives) -> str | None:
        cfg = self.config
        if status != 200:
            return "status"
        if directives.get("vary-star"):
            return "vary-star"
        if not cfg.respect_origin:
            return None if cfg.override_ttl > 0 else "no-freshness"
        for name in ("no-store", "private", "no-cache"):
            if name in directives:
                return name
        if (
            cfg.enforce_authorization_rule
            and "authorization" in view
            and not AUTHORIZATION_OVERRIDES & directives.keys()
        ):
            return "authorization"
        return None if shared_lifetime(directives) > 0 else "no-freshness"
```

The lab simplifies one rule: it refuses to store a `no-cache` response, whereas a compliant cache may store it and must revalidate it before every reuse `(RFC 9111 Section 5.2.2.4)`.
The simplification is safe for this case study because the lab models no revalidation, so refusing is the conservative outcome; a real cache that stores and revalidates a `no-cache` response still sends the stored entry's validator to the origin, which re-runs authorization.

The request path.
`view` drops the hidden headers, and `key` and the `Vary` match use only `view`, while the original request (hidden header included) is what reaches the origin (excerpt of `Edge.__call__`):

```python
        cfg = self.config
        raw = combined_headers(scope["headers"])
        if scope["method"] != "GET" or cfg.bypass_headers & raw.keys():
            await self._forward_uncached(scope, receive, send, "bypass")
            return
        view = {n: v for n, v in raw.items() if n not in cfg.hidden_headers}
        key = (
            view.get("host", ""),
            scope["path"],
            scope["query_string"],
            tuple(view.get(n) for n in cfg.key_headers),
        )
        now = self.clock()
        candidates = self.entries.get(key, [])
        for entry in reversed(candidates):
            if entry.usable(now, view):
                headers = [*entry.headers, (b"cache-status", b"edge; hit")]
                await send(
                    {"type": "http.response.start", "status": entry.status, "headers": headers}
                )
                await send({"type": "http.response.body", "body": entry.body})
                return
```

The test rig and the cross-user probe (excerpt):

```python
def rig(policy: OriginPolicy, config: EdgeConfig | None = None) -> Rig:
    clock = Clock()
    origin = Origin(policy)
    edge = Edge(origin.app(), clock, config or EdgeConfig())
    return Rig(origin, edge, clock)


async def leaks_alice_to_bob(r: Rig, first: dict[str, str], second: dict[str, str]) -> bool:
    """Alice asks first, then Bob; True if Bob's response body is Alice's profile."""
    await r.get("/v1/profile", first)
    reply = await r.get("/v1/profile", second)
    return bool(reply.json().get("user") == "alice")
```

The first rows of the leak matrix (excerpt; the full list has ten rows):

```python
MATRIX: list[tuple[str, OriginPolicy, EdgeConfig, dict[str, str], dict[str, str], bool]] = [
    ("compliant-private-no-store", PRIVATE_NO_STORE, EdgeConfig(), ALICE, BOB, False),
    ("cache-everything-ignores-origin", PRIVATE_NO_STORE, CACHE_EVERYTHING, ALICE, BOB, True),
    (
        "authorization-rule-skipped",
        OriginPolicy("max-age=60"),
        EdgeConfig(enforce_authorization_rule=False),
        ALICE,
        BOB,
        True,
    ),
```

The incident tests: one origin call serves every user inside the TTL, the window ends at the TTL, and an origin fix alone does not evict the poisoned entry (excerpt):

```python
@pytest.mark.unit
@pytest.mark.asyncio
async def test_one_origin_call_serves_every_user_inside_the_ttl() -> None:
    r = rig(PRIVATE_NO_STORE, CACHE_EVERYTHING)
    await r.get("/v1/profile", ALICE)
    served = [(await r.get("/v1/profile", BOB)).json()["user"] for _ in range(49)]
    assert served == ["alice"] * 49
    assert len(r.origin.calls) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_leak_window_ends_at_the_forced_ttl() -> None:
    r = rig(PRIVATE_NO_STORE, CACHE_EVERYTHING)
    await r.get("/v1/profile", ALICE)
    r.clock.advance(119)
    assert (await r.get("/v1/profile", BOB)).json()["user"] == "alice"
    r.clock.advance(1)
    assert (await r.get("/v1/profile", BOB)).json()["user"] == "bob"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_origin_fix_alone_does_not_evict_the_poisoned_entry() -> None:
    r = rig(PRIVATE_NO_STORE, CACHE_EVERYTHING)
    await r.get("/v1/profile", ALICE)
    r.edge.config = EdgeConfig()  # edge now honors the origin
    assert (await r.get("/v1/profile", BOB)).json()["user"] == "alice"
    assert r.edge.purge_all() == 1
    assert (await r.get("/v1/profile", BOB)).json()["user"] == "bob"
```

Captured run (the single verification run, 2026-11-28):

```text
$ cd 20-API-Engineering/labs   # here: build/api_notes/jobs/<job>/verify/labs
$ uv run --frozen python --version
Python 3.14.6
$ uname -srm
Darwin 27.3.0 arm64
$ uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_cdn_cache_leak_of_authenticated_pii_responses.py -q
...........................                                              [100%]
27 passed in 1.12s
```

During drafting, `ruff format --check`, `ruff check`, `mypy`, and `pyright` were each run once on the two lab files and their package `__init__.py` files and reported clean (`4 files already formatted`, `All checks passed!`, `Success: no issues found in 4 source files`, `0 errors, 0 warnings`); the fact-check did not re-run them, because lab checks were paused by the user on 2026-11-11.
Mutation testing was not run in drafting or in the fact-check (paused by the user on 2026-11-11), so the claim that each test fails when its mechanism is removed rests on the tests' construction, not on a recorded mutation.

## Pitfalls

> [!warning] A "cache everything" rule written during an incident
> Trigger: an emergency rule to absorb a DoS that matches the whole host and overrides the origin TTL.
> Symptom: authenticated pages served to other users, as Steam users saw on 2015-12-25 `(Valve, 2015-12-30)`, each one a cache hit (`Cache-Status: ... hit` where the edge emits it) with no origin log line.
> Fix: scope emergency rules to paths and methods that are public, make the rule bypass any request carrying `Authorization` or a session cookie, and require a second reviewer for any rule that sets an `Edge TTL` override; the lab's `cache-everything-bypasses-credentialed` row shows the bypass holds even when the origin's `private, no-store` is ignored.

> [!warning] Fixing the header but not the store
> Trigger: the origin is changed to `private, no-store` or the edge rule is removed while poisoned entries remain.
> Symptom: Bob still receives Alice's body until the TTL elapses; the lab's `test_origin_fix_alone_does_not_evict_the_poisoned_entry` serves Alice's profile after the edge returned to `respect_origin=True`.
> Fix: purge after the configuration is confirmed on every node, as Valve did ("all cached data on edge servers had been purged"); a key change strands old entries but does not remove them (`test_new_key_rule_strands_the_old_entry_without_a_purge`).

> [!warning] Hiding the credential from the key but forwarding it
> Trigger: a CDN setting that forwards `Authorization` or `Cookie` to the origin without including it in the cache key.
> Symptom: the origin personalizes, the edge reuses, and `Vary: Authorization` does not help because the edge's own view of the header is empty (`vary-authorization-blinded-by-hidden-header`).
> Fix: forward only what you key on, or bypass requests that carry the credential; treat any "forward but do not key" setting as a data-exposure decision.

> [!warning] Cookie sessions have no `Authorization` protection
> Trigger: an API authenticated by cookie with `Cache-Control: max-age=60`.
> Symptom: a compliant edge stores it, because Section 3.5 names only `Authorization` (`cookie-auth-max-age-only`).
> Fix: `private` on per-user responses, or `Vary: Cookie` as `SessionMiddleware` does, at the price of one entry per session.

> [!warning] nginx `proxy_cache_bypass` without `proxy_no_cache`
> Trigger: `proxy_cache_bypass $http_authorization;` alone.
> Symptom: credentialed requests go to the origin, but nginx still saves the response, and the next anonymous request for that key receives it (`proxy_no_cache` governs saving per the nginx documentation).
> Fix: set both directives with the same condition, and add the credential or tenant to `proxy_cache_key` as defense in depth.

> [!warning] An upstream `X-Accel-Expires`
> Trigger: an application or an upstream proxy adds `X-Accel-Expires` to a response that also says `private`.
> Symptom: in nginx 1.28.0 a non-zero `X-Accel-Expires` makes the response cacheable whatever `Cache-Control` says: when it precedes `Cache-Control`, the condition `r->cache->valid_sec != 0 && u->headers_in.x_accel_expires != NULL` jumps past the `private` and `no-store` test in `ngx_http_upstream_process_cache_control`, and when it follows, `ngx_http_upstream_process_accel_expires` resets `u->headers_in.no_cache = 0`.
> Fix: strip `X-Accel-Expires` at the origin boundary for personalized routes or add `proxy_ignore_headers X-Accel-Expires`.

> [!warning] Framework-level caches
> Trigger: an image or data optimizer that fetches an internal route with the user's `Cookie` or `Authorization` and caches by URL.
> Symptom: CVE-2025-57752 in Next.js before 14.2.31 and from 15.0.0 before 15.4.5.
> Fix: upgrade, and do not serve per-user content through a URL-keyed optimizer.

## Security and robustness

- Threat model: no attacker is required for the accident (Steam), but the same condition is exploitable.
  An attacker who can make a victim request an authenticated URL and then fetches the same key harvests the stored body; that is web cache deception, covered in [[Web-Cache-Poisoning-and-Cache-Deception-Attacks]].
- OWASP API Security 2023 classification: the primary fit is API8 Security Misconfiguration (a cache rule is configuration), with API1 Broken Object Level Authorization as the visible symptom, because authorization held at the origin is bypassed by a layer that never asks the origin.
  API8:2023 lists "Security or cache control directives are not sent to clients" among its vulnerable conditions `(OWASP API Security Top 10 2023, API8:2023 Security Misconfiguration)`; the API1 pairing is this note's reading, since OWASP does not discuss edge caches under API1.
- Defense in depth, as ordered layers:
  1. Origin: `Cache-Control: private, no-store` on every response that depends on a credential, and `Vary: Cookie` when a session is accessed.
  2. Edge rule scope: no host-wide TTL override; credentialed requests bypass (`Authorization`, session cookie names).
  3. Edge key: if credentialed requests must be cached (tenant-wide data), put the tenant, derived from a verified credential before the cache, into the key and `Vary` (see [[Caching-Authenticated-and-Multi-Tenant-API-Responses]]).
  4. Detection: alert on `Cache-Status` `hit` for requests with credentials, and on a response whose subject identifier differs from the request's verified subject.
  5. Response: a runbook step to purge after any configuration fix, and a kill switch for edge rules.
- The check on the client side or in a backend-for-frontend is cheap: compare the `user` field in the body to the token's subject and fail closed on mismatch.
  This catches leaks from any layer, including ones you did not configure.
- `no-store` is a request to cooperating caches, not an access control `(RFC 9111 Section 5.2.2.5)`.

## The principal's view

The decision is who owns edge cache rules and how they ship.
A CDN rule is code with a blast radius equal to your whole user base, and emergency rules are written at the moment of lowest scrutiny; Valve's own conclusion was to "improve the process used to set caching rules going forward".
The organizational trade-off is speed of mitigation against review: keep a small set of pre-approved, path-scoped emergency rules (static assets, public catalog) that on-call may deploy without review, and require review for anything that matches authenticated paths.
Choose the architecture so a mistake is bounded: serve personalized data from a distinct hostname or path prefix that the CDN is configured, at the account level, to bypass, so no host-wide rule can reach it.
For tenant-wide data, cache at the edge only with a credential-derived key; for per-user data, cache in the client (`private`) or in the origin tier behind authorization, where a miss still runs the check.
When the CDN cannot express credential-keyed caching, choose not to cache dynamic authenticated APIs at the edge at all, and use the CDN for TLS termination, DDoS absorption, and static assets.
The downside of this posture is hit ratio and origin load, which is what Steam was trying to protect on 2015-12-25; the answer to that is capacity and public-path caching, not authenticated-path caching.

## Interview questions

> [!question] L5: Why did Alice's `private, no-store` response end up in Bob's reply, when the origin set the right header?
>
> > [!success]- Answer
> > The edge rule overrode the origin's cache directives and set a TTL, so the edge stored the response anyway.
> > The key was host, path, and query, and `Authorization` is not part of it, so Bob's request matched.
> > The origin never saw Bob's request, so no authorization check ran.
> >
> > Follow-up: What does RFC 9111 Section 5.2.2.5 say about how much `no-store` protects you?

> [!question] L5: Does adding `Vary: Authorization` fix this?
>
> > [!success]- Answer
> > Only if the cache sees the `Authorization` field in its own comparison.
> > RFC 9110 Section 12.5.5 says the header is unnecessary because Section 3.5 already forbids reuse.
> > If the edge hides the header from its key but forwards it to the origin, both requests present it as absent and match, and the leak remains.
> >
> > Follow-up: What would you change in the CDN configuration instead?

> [!question] L5: What are the three directives that let a shared cache reuse a response to an `Authorization` request?
>
> > [!success]- Answer
> > `public`, `s-maxage`, and `must-revalidate` `(RFC 9111 Section 3.5)`.
> > `public` carries no freshness or revalidation duty, so it is the riskiest one.
> >
> > Follow-up: Why does a cookie-authenticated API get no such protection?

> [!question] L6: Predict the output: with `EdgeConfig(hidden_headers=frozenset({"authorization"}))` and an origin sending `Cache-Control: max-age=60`, what does Bob receive and how many origin calls occur after Alice and then Bob request `/v1/profile` with their own tokens?
>
> > [!success]- Answer
> > Bob receives Alice's profile, and there is exactly one origin call.
> > The edge's view of Alice's request has no `Authorization`, so the Section 3.5 gate does not trigger and `max-age=60` makes the response storable.
> > Bob's view also has none, the key matches, and the entry is fresh.
> > This is the `authorization-hidden-from-gate` row of the lab matrix.
> >
> > Follow-up: What changes if the origin adds `Vary: Authorization`?

> [!question] L6: Debug this API: after an emergency CDN rule, users see other people's account pages for about 90 minutes while application logs show nothing unusual, so where do you look and in what order?
>
> > [!success]- Answer
> > First check `Cache-Status` or the CDN's equivalent log field for `hit` on authenticated URLs; the origin log is empty because the origin was not asked.
> > Then diff the edge rule set deployed in the window against the previous one, looking for TTL overrides, a missing credential in the key, and forwarded-but-unkeyed headers.
> > Contain by removing the rule and purging the cache on every node, then confirm purge completion, as Valve did.
> > Scope the exposure by joining edge logs for `hit` responses on authenticated paths to the accounts whose responses were cached.
> >
> > Follow-up: Why is rolling back the rule alone insufficient?

> [!question] L6: Why does a configuration fix not end the incident by itself?
>
> > [!success]- Answer
> > Stored entries stay fresh until their TTL and are still matched by the old key.
> > The lab shows Alice's profile still served after the edge returns to honoring the origin (`test_origin_fix_alone_does_not_evict_the_poisoned_entry`).
> > You must purge, and verify that the purge reached every edge node.
> >
> > Follow-up: What does a key change do to the old entries?

> [!question] L7+: Design an edge policy for an API with a mix of public catalog data, per-user profile data, and tenant-wide reports.
>
> > [!success]- Answer
> > Public catalog: `public, max-age` with no credential in the request path, cached everywhere.
> > Per-user profile: `private, no-store`, and a bypass rule at the edge for any request with `Authorization` or the session cookie, so a mistaken override cannot reach it.
> > Tenant-wide reports: the edge verifies the credential, derives a tenant identifier, strips any client-sent copy, and caches with the tenant in the key and in `Vary`.
> > Add detection for `hit` on credentialed requests and a purge runbook.
> >
> > Follow-up: What does this cost in origin load, and how do you absorb a DoS without caching personalized data?

> [!question] L7+: A CDN offers "forward `Authorization` to origin" and "include `Authorization` in cache key" as independent toggles, so how do you decide and what do you test?
>
> > [!success]- Answer
> > Forwarding without keying is safe only for responses that do not depend on the credential, which is rare for an authenticated API.
> > If the response depends on the credential, either key on it (one entry per token, near-zero hit ratio) or do not cache.
> > Test with two principals: request as A, request as B, and assert B's body is B's and the origin received two calls.
> > Run the test against the live CDN configuration in a staging zone, because the toggle semantics are vendor specific.
> >
> > Follow-up: Why is a per-token key usually pointless for the hit ratio?

> [!question] L7+: What do you object to in a colleague's proposal to send `Vary: Cookie, Authorization` on every response and keep the edge's cache everything rule?
>
> > [!success]- Answer
> > It turns a leak into a per-credential cache with a very low hit ratio and keeps personal data in edge storage, which a `no-store` response was meant to prevent.
> > It also depends on the edge actually applying `Vary` to those fields, which the hidden-header case shows is not guaranteed.
> > Prefer bypass for credentialed requests and `private, no-store` at the origin, and reserve `Vary`-based caching for data whose shared reuse you have decided is acceptable.
> >
> > Follow-up: Which RFC 9111 section says an absent field matches only another absent field?

## Related

Prerequisites: [[Case-Study-HTTP-Request-Smuggling-and-H2C-H2-Downgrade-Desync]]

Next: [[Case-Study-Database-Migration-ACCESS-EXCLUSIVE-Lock-Convoy-Taking-Down-an-API]]

See also: [[REST-APIs]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/07-Auth-and-Security]], [[Caching-Authenticated-and-Multi-Tenant-API-Responses]], [[Vary-Header-Mechanics-and-Cache-Hit-Collapse]], [[Web-Cache-Poisoning-and-Cache-Deception-Attacks]], [[Cache-Status-Header-for-Observability-RFC-9211]], [[Cache-Control-Directives-and-Freshness-Lifetime-Calculation]], [[Cache-Invalidation-Upon-Unsafe-Methods-and-Purge-Patterns]], [[Edge-Caching-and-CDN-Shielding-for-Dynamic-and-Public-APIs]], [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]], [[Security-Headers-for-HTTP-APIs-HSTS-Nosniff-Cache-Control-and-Security-Txt]]

- Lab: `labs/tests/f24_api_failure_case_studies/test_case_study_cdn_cache_leak_of_authenticated_pii_responses.py`

## Further reading

- [Valve, "Update on Christmas Issues" (2015-12-30)](https://store.steampowered.com/news/19852): the primary postmortem of the 2015 Steam Store cache leak, with the 34 thousand accounts, the 90 minute window, and the purge.
- [RFC 9111 Sections 3, 3.5, 4.1, 5.2.2.5, 5.2.2.7, 7.3](https://www.rfc-editor.org/rfc/rfc9111.html): the storage gates, the `Authorization` rule, `Vary` matching, and the sensitive-information warning.
- [RFC 9110 Section 12.5.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-12.5.5): why `Vary: Authorization` is unnecessary and why that only holds if the cache sees the field.
- [RFC 9213](https://www.rfc-editor.org/rfc/rfc9213.html): targeted cache control fields and the warning about multiple policy planes.
- [RFC 9211](https://www.rfc-editor.org/rfc/rfc9211.html): `Cache-Status`, the signal that makes this leak observable.
- [NVD CVE-2025-57752](https://nvd.nist.gov/vuln/detail/CVE-2025-57752): the Next.js Image Optimization cache key confusion.
- [Cloudflare Cache rules settings](https://developers.cloudflare.com/cache/how-to/cache-rules/settings/): the Edge TTL override that ignores origin directives.
- [AWS CloudFront origin request policies](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/controlling-origin-requests.html): forwarding without keying.
- [nginx `ngx_http_proxy_module`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html): `proxy_cache_key`, `proxy_cache_bypass`, and `proxy_no_cache`.
- [Varnish `builtin.vcl` at `varnish-8.0.0`](https://github.com/varnishcache/varnish-cache/blob/varnish-8.0.0/bin/varnishd/builtin.vcl): the conservative defaults for `Authorization` and `Cookie`.
