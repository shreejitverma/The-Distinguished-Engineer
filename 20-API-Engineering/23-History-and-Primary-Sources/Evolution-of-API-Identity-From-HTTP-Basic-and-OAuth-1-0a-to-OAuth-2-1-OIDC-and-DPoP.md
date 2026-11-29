---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc1945.html"
  - "https://www.rfc-editor.org/rfc/rfc2069.html"
  - "https://www.rfc-editor.org/rfc/rfc2617.html"
  - "https://www.rfc-editor.org/rfc/rfc7617.html"
  - "https://www.rfc-editor.org/rfc/rfc7616.html"
  - "https://www.rfc-editor.org/rfc/rfc5849.html"
  - "https://www.rfc-editor.org/rfc/rfc6749.html"
  - "https://www.rfc-editor.org/rfc/rfc6750.html"
  - "https://www.rfc-editor.org/rfc/rfc6819.html"
  - "https://openid.net/specs/openid-connect-core-1_0.html"
  - "https://www.rfc-editor.org/rfc/rfc7517.html"
  - "https://www.rfc-editor.org/rfc/rfc7519.html"
  - "https://www.rfc-editor.org/rfc/rfc7636.html"
  - "https://www.rfc-editor.org/rfc/rfc7638.html"
  - "https://www.rfc-editor.org/rfc/rfc8252.html"
  - "https://www.rfc-editor.org/rfc/rfc8414.html"
  - "https://www.rfc-editor.org/rfc/rfc8705.html"
  - "https://www.rfc-editor.org/rfc/rfc8725.html"
  - "https://www.rfc-editor.org/rfc/rfc9068.html"
  - "https://www.rfc-editor.org/rfc/rfc9207.html"
  - "https://www.rfc-editor.org/rfc/rfc9421.html"
  - "https://www.rfc-editor.org/rfc/rfc9449.html"
  - "https://www.rfc-editor.org/rfc/rfc9700.html"
  - "https://datatracker.ietf.org/doc/draft-ietf-oauth-v2-1/"
  - "https://github.com/authlib/authlib/blob/v1.9.5/authlib/oauth2/rfc7636/challenge.py"
  - "https://github.com/jpadilla/pyjwt/blob/2.15.1/jwt/api_jwt.py"
  - "https://web.archive.org/web/2014/http://hueniverse.com/2012/07/26/oauth-2-0-and-the-road-to-hell"
  - "https://oauth.net/advisories/2009-1/"
  - "https://openid.net/specs/openid-connect-discovery-1_0.html"
  - "https://www.rfc-editor.org/rfc/rfc9530.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2023-48228"
  - "https://nvd.nist.gov/vuln/detail/CVE-2024-23647"
  - "https://www.rfc-editor.org/rfc/rfc7541.html"
  - "https://www.rfc-editor.org/rfc/rfc7239.html"
  - "https://www.rfc-editor.org/rfc/rfc7515.html"
  - "https://www.rfc-editor.org/rfc/rfc7523.html"
  - "https://www.rfc-editor.org/rfc/rfc8693.html"
  - "https://www.rfc-editor.org/rfc/rfc8707.html"
  - "https://www.rfc-editor.org/rfc/rfc9396.html"
  - "https://www.rfc-editor.org/rfc/rfc8941.html"
  - "https://www.rfc-editor.org/rfc/rfc9106.html"
  - "https://www.rfc-editor.org/rfc/rfc7914.html"
  - "https://www.rfc-editor.org/rfc/rfc3986.html"
  - "https://www.rfc-editor.org/rfc/rfc10017.html"
  - "https://www.rfc-editor.org/rfc/rfc3230.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-48228"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-23647"
---

# The Evolution of API Identity: From HTTP Basic/Digest and OAuth 1.0a Request Signing to OAuth 2.0 (RFC 6749), OIDC, RFC 9700, OAuth 2.1, and Return to Proof-of-Possession (DPoP RFC 9449 / RFC 9421)

> [!summary] Claim
> API identity moved from shared static secrets (HTTP Basic and Digest), to per-request symmetric signing (OAuth 1.0a), to transport-bound bearer tokens (OAuth 2.0) with an identity layer on top (OIDC), to a hardened profile (RFC 9700, the OAuth 2.1 draft), and back to application-layer proof-of-possession: DPoP (RFC 9449) binds a token to a client-held asymmetric key by thumbprint, and HTTP Message Signatures (RFC 9421) sign chosen message components.

Part of [History and Primary Sources](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: HTTP Basic sends the static credential on every request (RFC 7617), Digest hashes it against a server nonce (RFC 7616), OAuth 1.0a signs a canonical request string with HMAC-SHA1 (RFC 5849), OAuth 2.0 delegates message protection to TLS and uses bearer tokens (RFC 6749 / RFC 6750), OIDC adds an audience-bound signed ID Token (OIDC Core 1.0), RFC 9700 and the OAuth 2.1 draft close the grant-level holes, and DPoP re-adds sender constraint by binding the token to a key thumbprint (`cnf.jkt`) proved with a per-request signed JWT (RFC 9449).
- Contract rule: RFC 9700 says authorization servers MUST compare redirect URIs by exact string (Section 2.1), public clients MUST use PKCE (Section 2.1.1), the password grant MUST NOT be used (Section 2.4), and the implicit grant SHOULD NOT be used (Section 2.1.2); the OAuth 2.1 draft omits both grants and forbids PKCE `plain`; a DPoP resource server MUST run the RFC 9449 Section 4.3 checks, MUST confirm the proof key matches the token binding (Section 7.1), and MUST reject a DPoP-bound token presented as a Bearer token (Section 7.2).
- Trap: assuming TLS alone makes bearer tokens safe; once an edge proxy terminates TLS the token crosses internal hops where logs, traces, SSRF and compromised sidecars can capture it, and anyone holding it can replay it until it expires (RFC 6750 Section 1.2, RFC 9700 Section 4.9).
- Portability: as of 2026-11 the OAuth 2.1 text is still an Internet-Draft (`draft-ietf-oauth-v2-1-17`, 2026-10-31), RFC 9700 is BCP 240, and DPoP is RFC 9449; the lab ran on CPython 3.14.6 only, and the other interpreters, Linux containers, and ASGI servers were not run (matrix paused 2026-11-11), as the Portability table states cell by cell.
- When not to use it: do not add DPoP where mutual TLS (RFC 8705) is already terminated at the workload and the client is a service you operate, because the certificate binding gives the same sender constraint without a per-request signed JWT to build, parse, and replay-check.

## Mental model

```mermaid
flowchart TD
    subgraph S1["Stage 1: Shared static secrets (1996-2015 specs)"]
        B["HTTP Basic (RFC 7617)<br/>base64(user:pass) every request<br/>Replayable everywhere"] --> D["HTTP Digest (RFC 7616)<br/>Nonce + hash challenge-response<br/>Server stores H(A1), password-equivalent"]
    end
    subgraph S2["Stage 2: Delegated signing (2007-2010)"]
        D --> O1["OAuth 1.0a (RFC 5849)<br/>HMAC-SHA1 over a canonical base string<br/>Fragile canonicalization"]
    end
    subgraph S3["Stage 3: Transport pragmatism (2012-2014)"]
        O1 --> O2["OAuth 2.0 (RFC 6749 / 6750)<br/>TLS protects messages; bearer tokens<br/>Hammer resignation"]
        O2 --> OIDC["OpenID Connect 1.0 (2014)<br/>ID Token (JWT) with aud binding<br/>Detects token substitution"]
    end
    subgraph S4["Stage 4: Hardening and the PoP return (2022-2026)"]
        OIDC --> BCP["RFC 9700 / OAuth 2.1 draft<br/>PKCE, exact redirects<br/>Implicit and password grants dropped"]
        BCP --> DPOP["DPoP (RFC 9449) and RFC 9421<br/>Asymmetric proof-of-possession<br/>Sender-constrained cnf.jkt binding"]
    end
```

The arrows follow a pendulum between cryptography in the application layer and simplicity at the transport layer.
Stage 1 starts with Basic putting the static credential on every request, then Digest hashes it against a nonce but forces the server to keep a password-equivalent (`H(A1)`), which rules out modern salted password hashing.
Stage 2 solves credential delegation for third-party applications with OAuth 1.0a, whose signature over a canonical base string breaks whenever an intermediary changes the host, path, or parameters it covers.
Stage 3 trades the signature away: OAuth 2.0 relies on TLS and bearer tokens, and OpenID Connect adds a signed, audience-bound ID Token so a client can tell which token was issued for it.
Stage 4 follows the attack catalogs in RFC 6819 (2013) and RFC 9700 (2025): the grant flows are hardened, and DPoP and RFC 9421 bring back proof-of-possession without the OAuth 1.0a base string, because DPoP signs only the method and URI and RFC 9421 lets the sender choose the covered components.

## How it works

### Stage 1: Static secrets (HTTP Basic RFC 7617, Digest RFC 7616)

In the early web of RFC 1945 (HTTP/1.0) and RFC 2617 (HTTP Authentication), identity meant presenting the user's own credentials to the origin server.
HTTP Basic, restated in RFC 7617, sends them in the `Authorization` request header using the `Basic` scheme:

```http
GET /api/v1/accounts HTTP/1.1
Host: api.bank.example
Authorization: Basic YWxhZGRpbjpvcGVuX3Nlc2FtZQ==
```

The wire layout is the case-insensitive token `Basic`, one space, and the base64 encoding of `user-id ":" password` (RFC 7617 Section 2).
HTTPX builds it by joining the credential bytes with `b":"` and base64-encoding the result into `f"Basic {token}"` (`httpx 0.28.1 httpx/_auth.py, BasicAuth._build_auth_header`).
A server that wants credentials replies `401 Unauthorized` with a challenge:

```http
HTTP/1.1 401 Unauthorized
WWW-Authenticate: Basic realm="Restricted API", charset="UTF-8"
```

The flaws are structural:
1. Base64 is an encoding, not encryption; the credential is cleartext unless TLS wraps it (RFC 7617 Section 4).
2. The client must keep the real password in recoverable form to attach it to every request.
3. There is no delegation: a client that can call the API holds the full account credential, with no scoping, per-consumer limits, or selective revocation.
4. Revoking one compromised client means changing the root password, which breaks every other client.

RFC 2069 and then RFC 2617 added HTTP Digest Access Authentication, and RFC 7616 revised it.
Digest replaces the cleartext password with a challenge-response over a hash (MD5 historically, SHA-256 and SHA-512-256 in RFC 7616).
When a client asks for a protected resource without credentials, the server answers with a nonce (RFC 7616 Section 3.9.1):

```http
HTTP/1.1 401 Unauthorized
WWW-Authenticate: Digest realm="http-auth@example.org",
                         qop="auth, auth-int",
                         algorithm=SHA-256,
                         nonce="7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v",
                         opaque="FQhe/qaU925kfnzjCev0ciny7QMkPqMAFRtzCUYo5tdS"
```

The client computes a 64-hex-character SHA-256 `response` (here for user `Mufasa` and password `Circle of Life`) and repeats the request (RFC 7616 Section 3.9.1):

```http
GET /dir/index.html HTTP/1.1
Host: www.example.org
Authorization: Digest username="Mufasa",
                      realm="http-auth@example.org",
                      uri="/dir/index.html",
                      algorithm=SHA-256,
                      nonce="7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v",
                      nc=00000001,
                      cnonce="f2/wE4q74E6zIJEtWaHKaf5wv/H5QzzpXusqGemxURZJ",
                      qop=auth,
                      response="753927fa0e85d155564e2e272a28d1802ca10daf4496794697cf8db5856cb6c1",
                      opaque="FQhe/qaU925kfnzjCev0ciny7QMkPqMAFRtzCUYo5tdS"
```

RFC 7616 Section 3.4.1 defines `response`, Section 3.4.2 defines `A1`, and Section 3.4.3 defines `A2`.
For `algorithm=SHA-256` the lab and HTTPX compute (`httpx 0.28.1 httpx/_auth.py, DigestAuth._build_auth_header`):
`HA1 = SHA-256(username ":" realm ":" password)`
`HA2 = SHA-256(method ":" digest-uri-value)` for `qop=auth` or no `qop`
`HA2 = SHA-256(method ":" digest-uri-value ":" SHA-256(entity-body))` for `qop=auth-int`
`response = SHA-256(HA1 ":" nonce ":" nc ":" cnonce ":" qop ":" HA2)`
Here `nc` is the hexadecimal request count for this nonce, formatted `%08x` by HTTPX, and `cnonce` is a client-chosen string that stops the server from steering the hash input.
The lab reproduces the RFC value byte for byte in `test_rfc_known_answer_vectors`.

Digest removed the cleartext password from the wire, and it still did not become the default for APIs:
1. Server-side storage: the server must keep either the password or the precomputed `H(A1)`, and the RFC says a stolen password file gives an attacker immediate access to documents in that realm without decrypting anything (RFC 7616 Section 5.2).
That makes Digest incompatible with per-user salted, memory-hard password hashes such as Argon2id (RFC 9106), scrypt (RFC 7914), or bcrypt.
2. Weak passwords: RFC 7616 Section 5.1 says Digest with human-memorable passwords is vulnerable to dictionary attacks and that algorithm agility does not fix that.
3. Integrity: under `qop=auth` the digest covers the method and URI, not the body, so an intermediary can alter the body without invalidating it.
`qop=auth-int` covers the body but needs the whole entity body hashed before sending, and HTTPX raises `NotImplementedError("Digest auth-int support is not yet implemented")` when the server offers only `auth-int` (`httpx 0.28.1 httpx/_auth.py, DigestAuth._resolve_qop`).
4. Replay and state: a server that makes each nonce single-use must record which nonces it issued and which were returned, which costs state and breaks pipelined requests (RFC 7616 Section 5.4; replay attacks are discussed in Section 5.5).
5. Delegation: Digest authenticates a user to a server; it does not let a third-party application act for the user, so the password anti-pattern remains.

### Stage 2: The social API boom and OAuth 1.0a (RFC 5849)

By the mid 2000s public web APIs asked third-party applications to collect the user's username and password directly, which is the "password anti-pattern" that OAuth set out to remove.
RFC 5849 records that OAuth 1.0 was published in October 2007 by an informal community and revised in June 2009 as Revision A; the revision followed OAuth Security Advisory 2009.1 (23 April 2009), a session fixation attack against the request-token approval flow (OAuth Core 1.0 Section 6), and added the `oauth_verifier` parameter that the user-facing approval step returns to the client.
The IETF published the protocol as RFC 5849 (Informational) in April 2010, and RFC 6749 later states that it "replaces and obsoletes" it.

OAuth 1.0a defined three-legged delegation (RFC 5849 Section 2):
1. The client obtains temporary credentials (a request token and secret) from the server (Section 2.1).
2. The resource owner authorizes the temporary credentials at the server, and the client receives an `oauth_verifier` (Section 2.2).
3. The client exchanges the authorized temporary credentials and the verifier for token credentials (an access token and a token secret) (Section 2.3).

Unlike a bearer token, every authenticated request is signed with `HMAC-SHA1` or `RSA-SHA1` (RFC 5849 Section 3.4).
A third method, `PLAINTEXT`, signs nothing and MUST be used over TLS or an equivalent secure channel (RFC 5849 Section 3.4.4).
The signature covers a canonical "Signature Base String" (RFC 5849 Section 3.4.1.1; `authlib 1.9.5 authlib/oauth1/rfc5849/signature.py, construct_base_string`):

```text
Signature_Base_String = HTTP-Method "&" Base_String_URI "&" Normalized_Request_Parameters
```

Each of the three parts is percent-encoded again before concatenation (RFC 5849 Section 3.4.1.1 and Section 3.6).
1. `HTTP-Method`: the request method in uppercase.
2. `Base_String_URI`: scheme and host in lowercase, the port omitted when it is the default for the scheme and included otherwise, with the host and port required to match the request `Host` header, and without query or fragment (RFC 5849 Section 3.4.1.2; `authlib 1.9.5 authlib/oauth1/rfc5849/signature.py, normalize_base_string_uri`).
3. `Normalized_Request_Parameters`: every query parameter, every `application/x-www-form-urlencoded` body parameter, and every `oauth_*` protocol parameter except `oauth_signature` (and `realm`, which is not a protocol parameter), each name and value percent-encoded, sorted by encoded name and then by value in ascending byte order, joined as `name=value` with `&` (RFC 5849 Section 3.4.1.3.2; `authlib 1.9.5 authlib/oauth1/rfc5849/signature.py, normalize_parameters`).

The `HMAC-SHA1` key joins the percent-encoded client secret and token secret with `&` (RFC 5849 Section 3.4.2; `authlib 1.9.5 authlib/oauth1/rfc5849/signature.py, hmac_sha1_signature`):
`Key = rfc3986_quote(client_secret) "&" rfc3986_quote(token_secret)`
The base64 digest travels in the `Authorization` header; this is the protected-resource request from RFC 5849 Section 1.2, whose signature the lab reproduces exactly:

```http
GET /photos?file=vacation.jpg&size=original HTTP/1.1
Host: photos.example.net
Authorization: OAuth realm="Photos",
                     oauth_consumer_key="dpf43f3p2l4k3l03",
                     oauth_token="nnch734d00sl2jdk",
                     oauth_signature_method="HMAC-SHA1",
                     oauth_timestamp="137131202",
                     oauth_nonce="chapoH",
                     oauth_signature="MdpQcU8iPSUjWoN%2FUDMsK2sui9I%3D"
```

Every request carries `oauth_timestamp` and `oauth_nonce`; the nonce MUST be unique across requests with the same timestamp, client credentials, and token, and a server MAY reject requests whose timestamp is older than a window of its choosing, which implies loose clock synchronization (RFC 5849 Section 3.3).
The RFC fixes no window length; any figure such as 300 seconds is a deployment choice.

OAuth 1.0a stayed secure on paper and lost to its operational cost:
1. Canonicalization fragility: the server rebuilds the base string from what it receives, so any intermediary that changes the host, port, path, or parameters it covers makes a correct client fail with an opaque `401 Unauthorized`.
RFC 5849 Section 3.4.1.2 requires the host and port in the base string to match the `Host` header, so a proxy that rewrites `Host` to an internal name breaks verification by construction.
2. Shared secrets in clients: the `HMAC-SHA1` key includes the `client_secret` and `token_secret`, which a browser JavaScript application or an installed native application cannot hold confidentially.
3. Server state: enforcing nonce uniqueness within the timestamp window needs shared state across every node that verifies requests (RFC 5849 Section 3.3).
4. Signing was optional ceremony for developers: every client library had to implement the encoding and sorting rules exactly, and RFC 5849 Section 3.4.1.3 spends several pages on parameter sources alone.

### Stage 3: The pragmatic schism, OAuth 2.0 (RFC 6749) and bearer tokens (RFC 6750)

The OAuth Working Group set out in 2010 to rework the protocol.
OAuth 2.0 removed protocol-level signatures, left message confidentiality and integrity to TLS (RFC 5246 / RFC 8446), and replaced signed requests with bearer tokens.

That choice split the working group.
Eran Hammer, lead author of OAuth 1.0 and editor of the OAuth 2.0 drafts, left; his essay "OAuth 2.0 and the Road to Hell", dated 2012-07-26 in its URL, says he resigned as lead author and editor, withdrew his name from the specification, and left the working group.
The essay opens "They say the road to hell is paved with good intentions. Well, that's OAuth 2.0." and concludes:
> "When compared with OAuth 1.0, the 2.0 specification is more complex, less interoperable, less useful, more incomplete, and most importantly, less secure."

On bearer tokens specifically, the essay says "2.0 got rid of all signatures and cryptography at the protocol level. Instead it relies solely on TLS. This means that 2.0 tokens are inherently less secure as specified."
The essay attributes the outcome to a conflict between web and enterprise participants, and calls the result a "designed-by-committee patchwork of compromises that serves mostly the enterprise" (as of 2026-11 the original `hueniverse.com` URL served a parked page, so the quotations were checked against the Internet Archive copy listed in Further reading).
Not everyone agreed: comments under the essay argue that bearer tokens drop timestamps and nonces that only add failure modes, and compare them to OAuth 1.0 `PLAINTEXT` over TLS.

The IETF published RFC 6749 (The OAuth 2.0 Authorization Framework) and RFC 6750 (Bearer Token Usage) in October 2012, and RFC 6819 (OAuth 2.0 Threat Model and Security Considerations) in January 2013.
RFC 6749 names four roles:
1. Resource owner: the entity that can grant access to a protected resource.
2. Resource server: hosts the protected resources and accepts access tokens.
3. Client: an application making protected resource requests on behalf of the resource owner and with its authorization.
4. Authorization server: issues access tokens after authenticating the resource owner and obtaining authorization.

RFC 6749 defines four grant types:
- Authorization code (Section 4.1): for clients that can use a back channel to the token endpoint.
- Implicit (Section 4.2): returns the access token directly in the redirect fragment for browser clients, with no client authentication.
- Resource owner password credentials (Section 4.3): the client collects the user's username and password.
- Client credentials (Section 4.4): machine-to-machine access where the client acts on its own behalf.

RFC 6749 does not say how the authorization server authenticates the resource owner: "The way in which the authorization server authenticates the resource owner (e.g., username and password login, session cookies) is beyond the scope of this specification" (RFC 6749 Section 3.1).
It also leaves the interaction between authorization server and resource server out of scope (RFC 6749 Section 1.1).
Those gaps are why the later profiles exist.

A request carries the token in the `Authorization` header (RFC 6750 Section 2.1):

```http
GET /api/v1/resource HTTP/1.1
Host: api.example.com
Authorization: Bearer mF_9.B5f-4.1JqM
```

RFC 6750 Section 1.2 defines the property that matters:
> "A security token with the property that any party in possession of the token (a 'bearer') can use the token in any way that any other party in possession of it can. Using a bearer token does not require a bearer to prove possession of cryptographic key material (proof-of-possession)."

Authlib's validator shows the consequence: it checks only that the token exists, is not expired (`token.is_expired()`), is not revoked (`token.is_revoked()`), and has the scope, never who is presenting it (`authlib 1.9.5 authlib/oauth2/rfc6750/validator.py, BearerTokenValidator.validate_token`).
RFC 6750 Section 1 says TLS is mandatory to implement and use with the specification, and that is the entire transport defense.
Adoption exploded because any HTTP client that can set a header can call the API, and the costs showed up later:
1. URL leakage: RFC 6750 Section 2.3 allowed `?access_token=...` with a SHOULD NOT, because URLs land in server logs, proxy logs, browser history, and `Referer` headers; RFC 9700 Section 4.3.2 later says clients MUST NOT pass access tokens in a URI query parameter that way.
2. Storage leakage: a browser application that keeps the token in script-readable storage such as `localStorage` loses it to any cross-site scripting bug.
3. Intermediary exposure: when TLS ends at an ingress or load balancer, the token is cleartext on every internal hop that follows, where any component that can read traffic or logs can capture and replay it.

### Stage 3 (continued): Untangling identity from authorization, OpenID Connect

OAuth 2.0 is an authorization framework, not an authentication protocol.
Developers still wanted "log in with" a provider, so many clients took an access token, called a proprietary profile endpoint, and treated a successful answer as proof that the user was present.
RFC 6819 Section 4.4.2.6 describes why that is unsafe ("Threat: Token Substitution (OAuth Login)"):
- A client uses the provider's identity API as a login oracle and treats a returned identifier as authentication.
- The attacker tricks the victim into signing in to a malicious app that uses the same provider, so the provider issues the victim an access token and the malicious app passes it on to the attacker.
- The attacker then starts a login at the target client and substitutes the victim's access token for their own.
- The identity API accepts the token because its audience, with respect to the resource server, is correct, and the target client logs the attacker in as the victim.
The failure is that the client cannot tell which client a token was issued to, because an access token is opaque to the client and carries no statement about its audience.

OpenID Connect Core 1.0 (final in February 2014, incorporating errata set 2 as of December 2023) layers an identity primitive on top of OAuth 2.0.
OIDC Core Section 16.11 ("Token Substitution") says the signed ID Token lets a client detect the attack, with `at_hash` and `c_hash` protecting access token and code substitution.

1. The ID Token is a signed JWT (RFC 7519) whose required claims are `iss`, `sub`, `aud`, `exp`, and `iat` (OIDC Core Section 2; `authlib 1.9.5 authlib/oidc/core/claims.py, IDToken.ESSENTIAL_CLAIMS`):
   - `iss`: the issuer identifier (`PyJWT 2.15.1 jwt/api_jwt.py, PyJWT._validate_iss`).
   - `sub`: a locally unique, never reassigned identifier for the user within the issuer.
   - `aud`: the audience, which MUST contain the `client_id` of the relying party (`PyJWT 2.15.1 jwt/api_jwt.py, PyJWT._validate_aud`).
   - `exp`: expiry (`PyJWT 2.15.1 jwt/api_jwt.py, PyJWT._validate_exp`).
   - `iat`: issue time.
   - `auth_time`: when the user authenticated, when requested (`authlib 1.9.5 authlib/oidc/core/claims.py, IDToken.validate_auth_time`).
   - `nonce`: binds the token to the client session and mitigates replay (`authlib 1.9.5 authlib/oidc/core/claims.py, IDToken.validate_nonce`).
2. Audience validation: in OIDC Core Section 3.1.3.7 step 3 the client MUST validate that `aud` contains its own `client_id`, and MUST reject the token if `aud` lists additional audiences it does not trust.
Step 4 says that when an `azp` claim is present the client SHOULD verify that its `client_id` is the claim value (Authlib checks this in `authlib 1.9.5 authlib/oidc/core/claims.py, IDToken.validate_azp`).
In the substitution attack above, a token issued for the malicious app carries that app's `client_id` in `aud`, so the target client rejects it.
3. Discovery: OpenID Connect Discovery 1.0 Section 4 requires the document at the issuer with `/.well-known/openid-configuration` appended (`authlib 1.9.5 authlib/oidc/discovery/well_known.py, get_well_known_url`), while RFC 8414 Section 3.1 generalizes OAuth server metadata with the path-inserted `/.well-known/oauth-authorization-server` (`authlib 1.9.5 authlib/oauth2/rfc8414/well_known.py, get_well_known_url`).
4. Key discovery: the provider publishes its public keys as a JWK Set (RFC 7517) at `jwks_uri`, so clients and resource servers verify signatures and follow key rotation without manual configuration.

### Stage 3 (continued): JWT access tokens (RFC 9068) and explicit typing

OIDC fixed identity, and access tokens stayed opaque to clients, which led many authorization servers to issue JWT access tokens in incompatible shapes.
RFC 9068 (October 2021) profiles them:
- A JWT access token MUST be signed, MUST NOT use `alg` of `none`, and carries the JOSE `typ` header `at+jwt` (RFC 9068 Section 2.1).
- The resource server MUST verify `typ`, check that `iss` matches the authorization server, validate that `aud` contains an identifier for itself, verify the signature, and check `exp` (RFC 9068 Section 4).
- That `typ` check is explicit typing (RFC 8725 Section 3.11): it stops an ID Token, which has no `at+jwt` type, from being accepted as an access token at an API.
RFC 9449 Section 4.2 applies the same idea to DPoP proofs, whose `typ` is `dpop+jwt`.
The lab's `OIDCValidator` shows the `aud` and `iss` checks with PyJWT (`jwt.decode(..., audience=client_id, issuer=issuer)`) and an explicit allow-list of algorithms; RFC 8725 Section 3.1 is the rule behind the allow-list.

### Stage 4: The security reckoning, RFC 9700 (BCP 240) and the OAuth 2.1 draft

RFC 6819 (2013) catalogued the OAuth 2.0 threat model, and a decade of deployments produced more attacks, which RFC 9700 (January 2025, BCP 240, by T. Lodderstedt, J. Bradley, A. Labunets, and D. Fett) collects as current best practice.
RFC 9700 updates RFC 6749, RFC 6750, and RFC 6819.
The OAuth 2.1 draft (`draft-ietf-oauth-v2-1-17`, dated 2026-10-31, an active Internet-Draft with a working group milestone to submit it to the IESG in December 2026, as of 2026-11) folds the practice into one specification.
Its Section 10 says it consolidates RFC 6749, RFC 8252 (native apps), RFC 7636 (PKCE), RFC 10017 (browser-based applications), RFC 9700, and RFC 6750, and that it would obsolete RFC 6749 and RFC 6750 if approved.
It references RFC 9207 normatively for the issuer check but does not list it among the consolidated documents.
Section numbers of an Internet-Draft move between revisions, so the draft is cited here by revision and section only where the revision states a rule.

#### 1. PKCE for the authorization code grant

PKCE (RFC 7636) was written for native apps, and RFC 9700 Section 2.1.1 applies it to every kind of client:
- Public clients MUST use PKCE; for confidential clients PKCE is RECOMMENDED.
- Authorization servers MUST support PKCE, and MUST enforce `code_verifier` at the token endpoint when the authorization request carried a valid `code_challenge`.
- Clients SHOULD use a challenge method that does not expose the verifier in the authorization request, and "Currently, S256 is the only such method".
So under RFC 9700, `plain` is discouraged, not forbidden; the OAuth 2.1 draft forbids it outright (`draft-ietf-oauth-v2-1-17` Section 7.5.2), and its Section 10 lists "The PKCE plain method is removed".

The mechanism (RFC 7636 Section 4):
- The client creates a high-entropy `code_verifier` of 43 to 128 characters from the unreserved set, which Authlib enforces with `^[a-zA-Z0-9\-._~]{43,128}$` (`authlib 1.9.5 authlib/oauth2/rfc7636/challenge.py, CODE_VERIFIER_PATTERN`).
- It sends `code_challenge = BASE64URL(SHA256(ASCII(code_verifier)))` with `code_challenge_method=S256` in the authorization request (`authlib 1.9.5 authlib/oauth2/rfc7636/challenge.py, create_s256_code_challenge`); RFC 7636 Appendix B gives the sample verifier `dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk` and challenge `E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM`, which the lab reproduces.
- The server binds the challenge to the issued code and, at the token endpoint, hashes the presented `code_verifier` and compares.
- An app that intercepts the code, for example through a hijacked custom URL scheme, cannot redeem it without the verifier.

Authlib shows the default-policy trap: its `CodeChallenge` class defaults to `DEFAULT_CODE_CHALLENGE_METHOD = "plain"` and accepts `SUPPORTED_CODE_CHALLENGE_METHOD = ["plain", "S256"]` (`authlib 1.9.5 authlib/oauth2/rfc7636/challenge.py, CodeChallenge`), so a deployment that wants the OAuth 2.1 behavior must configure it explicitly.

#### 2. Implicit grant dropped

RFC 6749 Section 4.2 returns the access token in the URI fragment of the redirect.
It was designed when browsers could not make cross-origin requests (CORS), and the tokens it exposes in URLs can leak through history, logs, and `Referer`.
RFC 9700 Section 2.1.2 says: "clients SHOULD NOT use the implicit grant (response type `token`) or other response types issuing access tokens in the authorization response, unless access token injection in the authorization response is prevented and the aforementioned token leakage vectors are mitigated."
The OAuth 2.1 draft omits the grant (`draft-ietf-oauth-v2-1-17` Section 10).

#### 3. Resource owner password credentials grant dropped

RFC 6749 Section 4.3 lets a client prompt for the user's password.
RFC 9700 Section 2.4 says: "The resource owner password credentials grant MUST NOT be used."
Its reasons are credential exposure to the client, more places for credentials to leak, training users to type passwords outside the authorization server, and incompatibility with multi-factor and WebAuthn flows.
The OAuth 2.1 draft omits it too.

#### 4. Exact redirect URI matching

RFC 9700 Section 2.1 says authorization servers MUST compare redirect URIs by exact string matching, except for port numbers in localhost redirect URIs of native apps, and Section 4.1.3 repeats the rule with the reference to simple string comparison (RFC 3986 Section 6.2.1) and to RFC 8252 Section 7.3 for the variable-port exception.
Section 4.1 documents the attacks that pattern matching enables, including code and token exfiltration through an open redirector on a registered domain.
Clients and servers MUST NOT expose open redirectors (RFC 9700 Section 2.1 and Section 4.11).

#### 5. Mix-up defense (RFC 9207)

A client that talks to more than one authorization server needs a defense against mix-up (RFC 9700 Section 2.1 calls it REQUIRED, and Section 4.4 describes the attack): an attacker-run server can steer the client into sending a code issued by an honest server to the attacker's token endpoint.
RFC 9700 Section 2.1 says clients SHOULD use the `iss` response parameter from RFC 9207 or an equivalent `iss` value, and Section 4.4.2.1 says the client MUST compare the received issuer identifier to the stored one and abort on mismatch.
RFC 9207 Section 2 says an authorization server supporting that specification MUST include `iss` in authorization responses, including error responses (`authlib 1.9.5 authlib/oauth2/rfc9207/parameter.py, IssuerParameter.add_issuer_parameter`):

```http
HTTP/1.1 303 See Other
Location: https://client.example/callback?code=SplxlOBeZQQYbYS6WxSbIA&state=xyz&iss=https%3A%2F%2Fauth.honest-bank.example
```

The client then compares the value, with simple string comparison, to the issuer it sent the user to (RFC 9207 Section 2.4).

#### 6. PKCE downgrade defense

RFC 9700 Section 4.8 describes a downgrade attack against a server that supports PKCE but enforces it only when `code_challenge` is present in the authorization request.
It is a variant of cross-site request forgery that injects the attacker's code into the victim's session (RFC 9700 Section 4.8.1):
- The victim's client starts a flow with `code_challenge=hash(abc)`.
- The attacker starts their own flow with the same client on their own device, removes the `code_challenge` parameter from that request, and receives a code that is not bound to any PKCE challenge.
- The attacker sends the victim's browser to the authorization response URL carrying that code.
- The victim's client redeems the code with `code_verifier=abc`, and a vulnerable server, seeing no stored challenge, ignores the verifier and issues the attacker's access token to the victim's client.
The fix (RFC 9700 Section 4.8.2 and Section 2.1.1): the server MUST reject a token request that contains a `code_verifier` when the authorization request had no `code_challenge`; a server that mandates PKCE for a client gets this implicitly.
Authlib implements the rule and raises `InvalidRequestError` in that case (`authlib 1.9.5 authlib/oauth2/rfc7636/challenge.py, CodeChallenge.validate_code_verifier`).

#### 7. Token replay prevention

RFC 9700 Section 2.2.1 says authorization servers and resource servers SHOULD sender-constrain access tokens, with mutual TLS (RFC 8705) or DPoP (RFC 9449).
Section 2.2.2 says refresh tokens for public clients MUST be sender-constrained or use refresh token rotation.
RFC 9700 Section 4.3.2 says clients MUST NOT pass access tokens in a URI query parameter.
The last of these removes the RFC 6750 Section 2.3 method from the OAuth 2.1 draft (`draft-ietf-oauth-v2-1-17` Section 10).

### Stage 4 (continued): The return to proof-of-possession (DPoP RFC 9449, RFC 9421)

RFC 9700 hardens the grant flows and still leaves the access token a bearer token, so a token stolen from a proxy log, a memory dump, or an SSRF response replays from anywhere until it expires.
Mutual TLS (RFC 8705) binds the token to a client certificate (`cnf` member `x5t#S256`) and works where the client can present a certificate to the server that validates the token.
RFC 9449 Section 1 states the gap it fills: TLS client authentication has a poor user experience in user agents and there is no support for HTTP token binding, so neither can be used by a single-page application, and applications installed on a user's device are well placed to benefit because they often have protected storage for keys.
RFC 9449 was published in September 2023.
Its properties:
1. The client holds an asymmetric key pair (RFC 9449 uses `ES256` in its examples), and the private key never leaves the client.
2. Proofs are standard JWS (RFC 7515) objects with a JWK (RFC 7517) in the header, so there is no custom base string to canonicalize.
3. The token is bound to the SHA-256 JWK thumbprint (RFC 7638) of the client's public key in the token's `cnf.jkt`.
4. Each HTTP request needs a unique DPoP proof that signs the method, the target URI, and, for resource access, a hash of the access token (RFC 9449 Section 4).
5. A DPoP proof "by itself, is not an authentication or access control mechanism" and is not sufficient alone for access decisions (RFC 9449 Section 4).

#### The DPoP wire protocol

##### Step 1: DPoP proof construction (RFC 9449 Section 4.1 and Section 4.2)

The proof travels in the `DPoP` request header, whose value is the compact JWT.
The JOSE header carries the public key.
This is the decoded proof from RFC 9449 Section 7.1 (Figure 14), which the lab thumbprint and `ath` tests reproduce:

```json
{
  "typ": "dpop+jwt",
  "alg": "ES256",
  "jwk": {
    "kty": "EC",
    "x": "l8tFrhx-34tV3hRICRDY9zCkDlpBhF42UQUfWVAWBFs",
    "y": "9VE4jf_Ok_o64zbTTlcuNJajHmt6v9TDVrU0CdvGRDA",
    "crv": "P-256"
  }
}
```

RFC 9449 Section 4.2 requires in the header:
- `typ`: the value `dpop+jwt`.
- `alg`: an asymmetric JWS algorithm from the IANA registry; it MUST NOT be `none` or a MAC algorithm.
- `jwk`: the public key; it MUST NOT contain a private key.

The payload for that resource request is:

```json
{
  "jti": "e1j3V_bKic8-LAEB",
  "htm": "GET",
  "htu": "https://resource.example.org/protectedresource",
  "iat": 1562262618,
  "ath": "fUHyO2r2Z3DZ53EsNrWBb0xWXoaNy59IiKCAqksmQEo"
}
```

RFC 9449 Section 4.2 requires in the payload:
- `jti`: a unique identifier with negligible collision probability, which the RFC says can be at least 96 bits of pseudorandom data or a version 4 UUID; the server can use it for replay detection.
- `htm`: the HTTP method of the request.
- `htu`: the HTTP target URI of the request without query and fragment.
- `iat`: creation time.
- `ath`: required when the proof accompanies an access token at a resource server; the base64url encoding of the SHA-256 hash of the ASCII access token, here for the token `Kz~8mXK1EalYznwH-LC-1fBAo.4Ljp~zsPE_NeO.gxU`.
- `nonce`: required when the server has provided a `DPoP-Nonce` (RFC 9449 Section 8 and Section 9).

##### Step 2: Access token binding (RFC 9449 Section 5 and Section 6.1)

At the token endpoint the client sends the proof with its authorization grant (a code or a refresh token).
The authorization server validates the proof and binds the access token to the key; if it issues a refresh token to a public client, that token is bound to the same key (RFC 9449 Section 3).
The binding is the RFC 7638 thumbprint of the JWK, which sorts the required members of the key (`crv`, `kty`, `x`, `y` for EC) and hashes their compact JSON (`joserfc 1.8.0 joserfc/_rfc7517/models.py, BaseKey.thumbprint`; `joserfc 1.8.0 joserfc/_rfc7638/__init__.py, calculate_thumbprint`).
For the key above the thumbprint is `0ZcOCORZNYy-DWpqq30jZyJGHTN0d2HglBV3uiguA4I`, and a JWT access token carries it in the confirmation claim (RFC 9449 Section 6.1, Figure 9):

```json
{
  "sub": "someone@example.com",
  "iss": "https://server.example.com",
  "nbf": 1562262611,
  "exp": 1562266216,
  "cnf": {
    "jkt": "0ZcOCORZNYy-DWpqq30jZyJGHTN0d2HglBV3uiguA4I"
  }
}
```

An opaque token is bound the same way through token introspection (RFC 9449 Section 6.2).
The server tells the client the token type is `DPoP`:

```http
HTTP/1.1 200 OK
Content-Type: application/json
Cache-Control: no-store

{
  "access_token": "Kz~8mXK1EalYznwH-LC-1fBAo.4Ljp~zsPE_NeO.gxU",
  "token_type": "DPoP",
  "expires_in": 3600
}
```

The authorization request can also carry `dpop_jkt`, the thumbprint of the key the client will use, so the authorization code is bound to the key and the server MUST reject a token request whose proof key differs (RFC 9449 Section 10).

##### Step 3: Protected resource access (RFC 9449 Section 7)

The client sends the token under the `DPoP` authentication scheme (`credentials = "DPoP" 1*SP token68`, RFC 9449 Section 7.1) and the proof in the `DPoP` header:

```http
GET /protectedresource HTTP/1.1
Host: resource.example.org
Authorization: DPoP Kz~8mXK1EalYznwH-LC-1fBAo.4Ljp~zsPE_NeO.gxU
DPoP: eyJ0eXAiOiJkcG9wK2p3dCIsImFsZyI6IkVTMjU2IiwiandrIjp7Imt0eSI6Ik...
```

##### Step 4: Verification at the resource server (RFC 9449 Section 4.3, Section 7.1, Section 7.2, Section 11.1)

RFC 9449 Section 4.3 lists these checks, which "may be performed in any order":
1. At most one `DPoP` header field.
2. The value is a single, well-formed JWT.
3. All required claims from Section 4.2 are present.
4. `typ` is `dpop+jwt`.
5. `alg` is a registered asymmetric signature algorithm, is not `none`, is supported by the application, and is acceptable by local policy.
6. The signature verifies with the public key in the `jwk` header.
7. `jwk` contains no private key.
8. `htm` matches the HTTP method of the current request.
9. `htu` matches the HTTP URI of the request, ignoring query and fragment; servers SHOULD apply syntax-based and scheme-based normalization (RFC 3986 Section 6.2.2 and Section 6.2.3) before comparing.
10. If the server provided a nonce, the `nonce` claim matches it.
11. The creation time (`iat`, or a server-managed timestamp through the nonce) is within an acceptable window.
12. If presented with an access token, `ath` equals the hash of that token, and the public key to which the token is bound matches the key from the proof.

Around that list, three further rules apply:
- The resource server MUST NOT grant access unless every check succeeds, and a DPoP-bound access token received under the `Bearer` scheme MUST be rejected (RFC 9449 Section 7.1 and Section 7.2).
- Servers MUST accept proofs only for a limited time after creation, and MAY store each `jti` for the acceptance window to reject reuse; this strict single-use check "may not always be feasible in practice, e.g., when multiple servers behind a single endpoint have no shared state" (RFC 9449 Section 11.1).
- A server that issued a nonce MUST NOT accept proofs without it (RFC 9449 Section 11.3).

Failure signaling uses the `WWW-Authenticate` header with the `DPoP` scheme (RFC 9449 Section 7.1).
An unauthenticated request gets `WWW-Authenticate: DPoP algs="ES256 PS256"`, a request whose token binding fails gets `error="invalid_token"`, a proof that fails the Section 4.3 criteria gets `error="invalid_dpop_proof"`, and a missing or stale nonce gets `error="use_dpop_nonce"` with a fresh `DPoP-Nonce` header, as `401` at a resource server (RFC 9449 Section 9) and as `400` at an authorization server (RFC 9449 Section 8).

A thief who captures the token and proof headers still cannot make new requests: a captured proof is bound to one method and URI, tied to one token by `ath`, and rejected as a replay when `jti` tracking is on, and a new proof needs the private key.
The guarantee has limits stated in the RFC:
- Code that runs in the client's context, such as an XSS payload, can ask a non-exportable key to sign new proofs while the client is online, and can pre-compute proofs with future `iat` values (RFC 9449 Section 11.4).
- Anyone controlling the client, including its legitimate user, can pre-generate proofs for future use unless the server issues unpredictable nonces, and without nonces the protocol proves possession of a proof, not of the key (RFC 9449 Section 11.2).
- DPoP signs the method and URI only, not the body or other headers (RFC 9449 Section 4.2 and Section 11.7).

#### HTTP Message Signatures (RFC 9421)

RFC 9421 (February 2024) is a general mechanism for signing selected components of any HTTP message, and DPoP is a narrow OAuth-specific proof.
- `Signature-Input` lists the covered components (such as `@method`, `@target-uri`, `@authority`, `content-digest`, `content-type`) and signature parameters: `created`, `expires`, `nonce`, `alg`, `keyid`, and `tag` (RFC 9421 Section 2.3).
- `Signature` carries the signature bytes as a Structured Field byte sequence (RFC 9421 references RFC 8941).
- The registered algorithms include `rsa-pss-sha512`, `rsa-v1_5-sha256`, `hmac-sha256`, `ecdsa-p256-sha256`, `ecdsa-p384-sha384`, and `ed25519` (RFC 9421 Section 3.3.1 to Section 3.3.6), so unlike DPoP it can use a shared secret.
- `Content-Digest` (RFC 9530, February 2024, which obsoletes RFC 3230 `Digest`) carries a hash of the message content; RFC 9530 Appendix D gives `Content-Digest: sha-256=:X48E9qOokqqrvdts8nOJRJN3OWDUoyWxBf7kbu9DBPE=:` for the input `{"hello": "world"}`, and the same text followed by a line feed hashes to `RK/0qy18MlBSVnWgjwz6lZEWjP/lF5HF9bvEF8FabDg=` (RFC 9530 Appendix B.1, recomputed here).

DPoP and RFC 9421 differ in what they leave out.
RFC 9449 Section 4.2 chose to sign only the method and URI to avoid "the substantial difficulties inherent in attempting to normalize HTTP messages", which is the OAuth 1.0a failure mode, and RFC 9421 gives the sender the choice of covered components, so a verifier needs to know which ones the sender used.
A deployment that needs body integrity on top of a sender-constrained token covers the body with RFC 9421 and `Content-Digest`, or adds DPoP proof extensions as RFC 9449 Section 11.7 allows.

## Numbers and limits

| Scheme | Specification (date) | Primitive | Per-request cost, lab (ms) | Wire size, bytes | Replay defense | Delegated scope | Stolen-credential outcome |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HTTP Basic | RFC 7617 (Sept 2015) | base64 only | 0.0007 (encode + verify) | 34 (`Authorization` value for `aladdin:open_sesame`) | none | no | credential replays on every request |
| HTTP Digest | RFC 7616 (Sept 2015) | MD5 or SHA-256 challenge-response | 0.0010 (verify) | 361 (RFC 7616 Section 3.9.1 SHA-256 header value on one line) | server nonce, `nc` count | no | server's `H(A1)` is password-equivalent (RFC 7616 Section 5.2) |
| OAuth 1.0a | RFC 5849 (April 2010) | HMAC-SHA1 or RSA-SHA1 | 0.0134 (base string + HMAC verify) | 230 (RFC 5849 Section 1.2 header value) | `oauth_nonce` + `oauth_timestamp` (Section 3.3) | token credentials | token secret never sent; signature covers one request |
| OAuth 2.0 Bearer | RFC 6749 / RFC 6750 (Oct 2012) | none at app layer, TLS | not applicable (token lookup) | 22 (RFC 6750 Section 2.1 example value) | none | `scope` | token replays from anywhere until expiry |
| OpenID Connect ID Token | OIDC Core 1.0 (Feb 2014) | JWS (HS256 in lab) | not timed | 209 (minimal six-claim HS256 token; real tokens are larger) | `nonce` claim | `openid`, `profile`, `email` | `aud` check defeats substitution; access token still bearer |
| PKCE S256 | RFC 7636 / RFC 9700 | SHA-256 | 0.0005 (verify) | 43 (`code_verifier`) and 43 (`code_challenge`) | single-use code, verifier bound to code | not applicable | intercepted code unusable without verifier |
| DPoP | RFC 9449 (Sept 2023) | ES256 JWS, RFC 7638 thumbprint | 0.0962 (verify with `ath`), 0.0264 (create) | 520 (proof JWT with `ath`; plus `DPoP: ` field name) | `jti` cache, `iat` window, `DPoP-Nonce` | inherited from OAuth | stolen token needs a proof; XSS in the client can still obtain proofs (RFC 9449 Section 11.4) |
| HTTP Message Signatures | RFC 9421 (Feb 2024) | Ed25519, ECDSA, RSA-PSS, HMAC | not measured | not measured | `created`, `expires`, `nonce` | independent of OAuth | covers only the components the signer listed |

Specification dates are from each document's header, and the OAuth 2.1 status is `draft-ietf-oauth-v2-1-17` dated 2026-10-31 (as of 2026-11).
Timings and sizes were measured with the lab functions on an Apple M3 Pro machine, macOS 27.3 arm64 (`Darwin 27.3.0`), CPython 3.14.6, `cryptography 50.0.2`, using this harness (a minimum of five `timeit` repeats, 20000 calls per repeat, 2000 for the DPoP rows; the harness was a temporary file and is not kept):

```python
# Measurement harness (simplified excerpt; run as: cd labs && uv run --frozen python -I harness.py)
import timeit
from api_labs.f23_history_and_primary_sources.evolution_of_api_identity import DPoPManager

def per_call_ms(fn, number: int) -> float:
    return min(timeit.repeat(fn, number=number, repeat=5)) / number * 1000

key, jwk = DPoPManager.generate_key_pair()
token = "Kz~8mXK1EalYznwH-LC-1fBAo.4Ljp~zsPE_NeO.gxU"
uri = "https://api.bank.example/v1/payments"
proof = DPoPManager.create_proof(key, jwk, "POST", uri, access_token=token, iat=1_732_620_000)
print(per_call_ms(lambda: DPoPManager.verify_proof(
    proof, "POST", uri, expected_access_token=token, now=1_732_620_000), 2000), len(proof))
```

The wire sizes of Digest, OAuth 1.0a, and Bearer are the lengths of the RFC example header values, so they show the shape of each scheme and not a typical production size.
The OAuth 1.0a timing is for the lab's dictionary-based signer on the RFC example, and a production verifier that handles repeated parameter names costs more.
The ordering of the timings (DPoP verification costs roughly two orders of magnitude more than Digest or PKCE, because it includes an ECDSA signature check) is the useful result, not the third digit.

## Portability

Every cell names its evidence: a run in this job (macOS arm64, CPython 3.14.6), the installed library source, or a cited specification.
A cell that says "not run" was not tested; the cross-interpreter, container, and server matrix was paused by the user on 2026-11-11.

| Axis | Version or feature | Result | Evidence |
| --- | --- | --- | --- |
| CPython | 3.14.6 (workspace pin) on macOS 27.3 arm64 | 11 lab tests passed; `ruff format --check`, `ruff check`, `mypy 2.4.1`, and `pyright 1.1.414` clean on the two lab files | run in this job (2026-11-26) |
| CPython | 3.12.16, 3.13.18, 3.15.2, 3.15.2t (free-threaded) | not run | matrix paused 2026-11-11 |
| Operating system | Debian Trixie (glibc), Alpine (musl) containers | not run | containers paused 2026-11-11 |
| Libraries | `authlib 1.9.5`, `PyJWT 2.15.1`, `joserfc 1.8.0`, `httpx 0.28.1` | symbols and quoted behavior read in `labs/.venv/lib/python3.14/site-packages/`; the lab itself uses `PyJWT` and `cryptography 50.0.2` (`OpenSSL 3.5.7`) | source read in this job |
| Interoperability | RFC 5849, RFC 7616, RFC 7636, RFC 9449 sample values | lab reproduces the Digest response, OAuth 1.0a signature, PKCE challenge, DPoP thumbprint, and `ath` | `test_rfc_known_answer_vectors`, this job |
| ASGI servers | `uvicorn 0.54.0`, `hypercorn 0.18.0`, `granian 2.8.7` are installed in the lab environment | not run behind any of them; DPoP `htu` checking depends on rebuilding the public URL, which is the application's job whichever server runs it | RFC 9449 Section 4.3 step 9, RFC 7239 `Forwarded`; no server run |
| HTTP/1.1 | `DPoP` and `Authorization` are ordinary header fields | version-independent by design; not exercised over the wire | RFC 9449 Section 4.1 |
| HTTP/2 | HPACK static table | `authorization` is static entry 23 and `dpop` has no static entry; the per-request `iat` and `jti` make the `dpop` value unique, so an indexed copy of the value is never reused | RFC 7541 Appendix A, `hpack 4.2.0` `HeaderTable.STATIC_TABLE` read in this job |
| HTTP/3 | QPACK | not checked | not run |

## Worked example

The lab implements each stage from the note: HTTP Basic (RFC 7617), HTTP Digest with SHA-256 (RFC 7616), OAuth 1.0a HMAC-SHA1 signing (RFC 5849), bearer-token validation (RFC 6750), OIDC ID Token audience and nonce validation (OIDC Core 1.0), PKCE S256 verification with the downgrade defense (RFC 7636, RFC 9700), and DPoP proof creation and verification with thumbprint binding (RFC 9449, RFC 7638).
The implementation is [implementation](../labs/src/api_labs/f23_history_and_primary_sources/evolution_of_api_identity.py) and the tests are [test](../labs/tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py).

The tests carry two kinds of assertion.
`test_rfc_known_answer_vectors` pins the lab to the published RFC values: the RFC 7617 Basic header, the RFC 7616 Section 3.9.1 SHA-256 `response`, the RFC 5849 Section 1.2 signature `MdpQcU8iPSUjWoN/UDMsK2sui9I=`, the RFC 7636 Appendix B challenge, and the RFC 9449 thumbprint and `ath`.
`test_dpop_rejects_malformed_stale_and_unbound_proofs` asserts the rejections: a lower-case `htm`, a proof older than the window, a stale `DPoP-Nonce`, a missing `ath`, a wrong `typ`, a private member in `jwk`, `alg` of `none`, and `HS256`.
`test_dpop_proof_generation_and_verification` covers replay by `jti`, `htu` and `ath` mismatch, and the attacker key whose thumbprint differs from the legitimate `jkt`.

This is an excerpt of the verification checks from `DPoPManager.verify_proof` in `evolution_of_api_identity.py`, from the method comparison to the `jkt` result, copied from the file (the header, `typ`, `alg`, `jwk`, and signature steps before it are elided):

```python
        # 5. Method verification (RFC 9449 Section 4.3 step 8; HTTP methods are case-sensitive)
        if claims["htm"] != method:
            raise ValueError(f"DPoP 'htm' mismatch: expected {method}, got {claims['htm']}")

        # 6. URI verification (without query and fragment)
        parsed = urlparse(uri)
        expected_htu = f"{parsed.scheme}://{parsed.netloc}{parsed.path}"
        if claims["htu"] != expected_htu:
            raise ValueError(f"DPoP 'htu' mismatch: expected {expected_htu}, got {claims['htu']}")

        # 7. Timestamp / freshness verification
        iat = claims["iat"]
        if abs(current_time - iat) > max_age_seconds:
            raise ValueError(f"DPoP proof expired or clock skew exceeded: iat={iat}")

        # 8. Replay cache check
        jti = claims["jti"]
        if replay_cache is not None:
            if jti in replay_cache:
                raise ValueError(f"DPoP replay detected: jti {jti} already used")
            replay_cache.add(jti)

        # 9. Server nonce verification
        if expected_nonce is not None:
            presented_nonce = claims.get("nonce")
            if not presented_nonce or not secrets.compare_digest(presented_nonce, expected_nonce):
                raise ValueError("DPoP nonce mismatch")

        # 10. Access token hash (ath) verification
        if expected_access_token is not None:
            ath = claims.get("ath")
            if not ath:
                raise ValueError("Missing 'ath' claim in resource access DPoP proof")
            expected_ath = cls.compute_ath(expected_access_token)
            if not secrets.compare_digest(ath, expected_ath):
                raise ValueError("DPoP 'ath' does not match presented access token")
        # Compute and return JWK thumbprint
        jkt = cls.compute_jwk_thumbprint(jwk)
        return {"jkt": jkt, "claims": claims}
```

The lab verifier differs from RFC 9449 Section 4.3 in four ways that a production verifier would not copy: it accepts only `ES256` and `P-256`, it compares `htu` as an exact string without the RFC 3986 normalization the RFC recommends, it keeps the replay cache as a caller-supplied `set` with no expiry or per-endpoint scoping, and it returns `jkt` and leaves the comparison with the token's `cnf.jkt` to the caller.

The lab test run on macOS 27.3 arm64 (`Darwin 27.3.0`) with CPython 3.14.6:

```text
$ cd labs && uv run --frozen pytest tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Evolution-of-API-Identity-From-HTTP-Basic-and-OAuth-1-0a-to-OAuth-2-1-OIDC-and-DPoP/verify/labs/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Evolution-of-API-Identity-From-HTTP-Basic-and-OAuth-1-0a-to-OAuth-2-1-OIDC-and-DPoP/verify/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 11 items

tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_base64url_roundtrip PASSED [  9%]
tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_basic_auth_encode_decode_and_verify PASSED [ 18%]
tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_basic_auth_malformed_inputs PASSED [ 27%]
tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_digest_auth_sha256_calculation_and_verify PASSED [ 36%]
tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_oauth1_signature_base_string_and_signing PASSED [ 45%]
tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_oauth2_bearer_token_mechanics_and_bearer_property PASSED [ 54%]
tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_oidc_id_token_audience_and_nonce_validation PASSED [ 63%]
tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_pkce_generation_and_rfc9700_verification PASSED [ 72%]
tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_dpop_proof_generation_and_verification PASSED [ 81%]
tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_rfc_known_answer_vectors PASSED [ 90%]
tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py::test_dpop_rejects_malformed_stale_and_unbound_proofs PASSED [100%]

============================== 11 passed in 0.10s ==============================
```

## Pitfalls

> [!warning] PKCE downgrade by omitting `code_challenge`
> Trigger: the authorization server enforces PKCE only when `code_challenge` is present, and the client relies on PKCE instead of `state` for CSRF protection (RFC 9700 Section 4.8).
> Symptom: an attacker removes `code_challenge` from their own authorization request, gets an unbound code, and injects it into the victim's session; the client redeems it with its verifier, the server ignores the verifier, and the victim's client is logged into the attacker's account (RFC 9700 Section 4.8.1).
> Fix: reject any token request that carries a `code_verifier` when the authorization request had no `code_challenge`, or mandate PKCE for the client (RFC 9700 Section 4.8.2); also validate `state`.
> Real incident: Authentik before 2023.8.7 and 2023.10.7 skipped the PKCE check when `code_challenge` was removed (CVE-2024-23647), and before 2023.8.5 and 2023.10.4 accepted a token request that left out `code_verifier` although a challenge was registered (CVE-2023-48228); both were published to the NVD.

> [!warning] Accepting a token that was not issued for this client
> Trigger: a client or API treats a successful profile call or any valid JWT as proof of who is calling, without checking `aud` and `iss` (OIDC Core Section 3.1.3.7 steps 2 and 3, RFC 9068 Section 4).
> Symptom: a token that a malicious app obtained from a victim is replayed at a different relying party, which logs the attacker in as the victim (RFC 6819 Section 4.4.2.6).
> Fix: validate `iss` and `aud` on every ID Token, require `typ` of `at+jwt` and an `aud` naming the resource server for JWT access tokens, and use `at_hash` and `c_hash` when tokens arrive through the front channel (OIDC Core Section 16.11).
> Primary analyses: RFC 6819 Section 4.4.2.6 and OIDC Core Section 16.11 describe the attack.

> [!warning] OAuth 1.0a signature base string mismatch
> Trigger: a proxy or gateway rewrites `Host`, the port, the path, or the parameters before the verifier rebuilds the base string, or a client percent-encodes differently from the server (RFC 5849 Section 3.4.1.2, Section 3.4.1.3.2, and Section 3.6).
> Symptom: correct clients get `401 Unauthorized` with no hint about which part of the base string differed.
> Fix: have the verifier log the exact base string it built when a signature fails, keep `Host` and the path unmodified between the client and the verifier, or move to DPoP or RFC 9421, which cover fewer or explicitly listed components.

> [!warning] DPoP replay when `jti` is not tracked
> Trigger: the resource server checks signature, `htm`, `htu`, and `ath` but keeps no record of seen `jti` values and issues no `DPoP-Nonce` (RFC 9449 Section 11.1).
> Symptom: an attacker who captures one request's `Authorization` and `DPoP` headers can send the same request again throughout the acceptance window.
> Fix: store each `jti` (or a hash of it, to bound memory) for the acceptance window in a cache shared by every node behind the endpoint, reject duplicates, and add server-provided nonces (RFC 9449 Section 11.1, Section 8, and Section 9).

> [!warning] `htu` mismatch behind a TLS-terminating proxy
> Trigger: the resource server builds the request URI from the internal connection, such as `http://payment-service.internal:8080/v1/payments`, while the client signed `https://api.bank.example/v1/payments` (RFC 9449 Section 4.3 step 9).
> Symptom: every proof is rejected with `invalid_dpop_proof`, and the failure appears only in the deployed topology.
> Fix: have the edge proxy pass the external scheme, host, and port through `Forwarded` (RFC 7239) or the equivalent configured headers that only the proxy can set, rebuild the public URI from them, and apply the RFC 3986 normalization before comparing.

> [!warning] DPoP-bound token accepted as a bearer token
> Trigger: a resource server that supports both `Bearer` and `DPoP` evaluates a presented token as a plain bearer token without checking whether it is key-bound (RFC 9449 Section 7.2).
> Symptom: a stolen DPoP-bound token works when the attacker presents it under `Authorization: Bearer`, which removes the sender constraint.
> Fix: when the token carries `cnf.jkt` (or introspection reports a binding), reject it under any scheme except `DPoP` (RFC 9449 Section 7.2).

> [!warning] Access token in a URL
> Trigger: a client or API accepts `?access_token=` (RFC 6750 Section 2.3).
> Symptom: tokens appear in access logs, browser history, and `Referer` headers, and can be replayed from any of them.
> Fix: accept the token only in the `Authorization` header or a POST body; RFC 9700 Section 4.3.2 says clients MUST NOT pass access tokens in a URI query parameter, and the OAuth 2.1 draft omits the method.

## Security and robustness

### Threat models across the eras

Each era's specification assumes a different attacker:
1. RFC 2617 / HTTP Basic: assumes a network the attacker cannot read, because the credential is cleartext (RFC 7617 Section 4).
Digest (RFC 7616) assumes untrusted networks and a trusted server database; an attacker who reads the `H(A1)` file can impersonate users in that realm (RFC 7616 Section 5.2), and the RFC itself notes man-in-the-middle exposure in Section 5.8.
2. RFC 5849 / OAuth 1.0a: assumes untrusted networks and third-party clients; the user's password never reaches the client, but the shared `client_secret` and `token_secret` must live in both client and server.
3. RFC 6749 / RFC 6819 / OAuth 2.0: assumes TLS stops eavesdropping, and RFC 6819 catalogues what remains (leaky redirect URIs, token substitution, code interception, open redirectors).
4. RFC 9700 / RFC 9449: RFC 9700 Section 3 names attackers (A1) web attackers and (A2) network attackers, plus (A3) attackers who can read, but not modify, the authorization response, (A4) attackers who can read, but not modify, the authorization request, and (A5) attackers who can acquire an access token issued by an authorization server.
Against that model:
- Codes and redirect URIs in the front channel are treated as observable (A3, A4), which motivates PKCE and exact redirect matching.
- Access tokens SHOULD be sender-constrained by mutual TLS or DPoP (RFC 9700 Section 2.2.1), because A5 can obtain a bearer token and replay it.
- Clients that deal with more than one authorization server need a mix-up defense, usually the RFC 9207 `iss` parameter (RFC 9700 Section 2.1 and Section 4.4.2).

### Input validation edge cases

- Basic: the user-id cannot contain a colon, so split at the first colon only, as the lab does (RFC 7617 Section 2); compare credentials in constant time (`secrets.compare_digest`).
- OAuth 1.0a: percent-encode with the RFC 3986 unreserved set only (the lab uses `quote(value, safe="~-._")`), and sort after encoding (RFC 5849 Section 3.4.1.3.2); a dictionary cannot represent repeated parameter names, so the lab signer is a teaching model and not a production verifier.
- JWT handling: pass an explicit algorithm allow-list to the decoder and never take `alg` from the token header for key selection (RFC 8725 Section 3.1); check `iss`, `aud`, and `exp`, and `typ` for typed tokens (RFC 8725 Section 3.11).
- PKCE: enforce the 43 to 128 character unreserved-set rule on `code_verifier` (RFC 7636 Section 4.1) and compare the hash in constant time.
- DPoP: bound the size of `jti` before storing it (RFC 9449 Section 11.1), accept `iat` slightly in the future for clock skew only within a stated bound, and reject a `jwk` that has private members.

### OWASP API Security Top 10 (2023) mapping

| OWASP API Security risk | Legacy identity failure | What the modern layer does and does not do |
| --- | --- | --- |
| API1:2023 Broken Object Level Authorization | not an identity-transport problem | no token mechanism fixes it; every object access still needs an ownership check after authentication, and DPoP only limits who can present a stolen token |
| API2:2023 Broken Authentication | cleartext Basic, Digest `H(A1)` theft, implicit-grant token leakage, PKCE downgrade | removal of implicit and password grants, PKCE with downgrade rejection, `aud` and `iss` validation, sender-constrained tokens (RFC 9700) |
| API3:2023 Broken Object Property Level Authorization | broad bearer scopes | narrower tokens with Rich Authorization Requests (RFC 9396) help, but property filtering stays in the API |
| API5:2023 Broken Function Level Authorization | one token valid for every function | per-function scope checks at the resource server; token exchange (RFC 8693) can narrow a token for a downstream call |
| API7:2023 Server Side Request Forgery | SSRF reads internal metadata or logs that contain bearer tokens | a DPoP-bound token captured this way is not usable without a proof from the client's key, within the limits of RFC 9449 Section 11 |

## The principal's view

A staff-plus engineer judges these schemes by where each credential can be copied, and by who has to operate the key material.

### 1. Where bearer ends and proof-of-possession begins

A bearer token is an operational optimization, not a security architecture.
Inside a single-tenant cluster where mTLS is enforced between workloads, passing an opaque token or a short-lived internal JWT is a defensible trade, because the transport is authenticated end to end.
At any boundary where a request crosses public networks, browsers, third-party clients, or a multi-tenant gateway, the token is a copyable secret, and the choice is between sender constraint and a very short lifetime.
- Edge (client to gateway): authorization code with PKCE S256, exact redirect URIs, and `iss` on responses, then DPoP-bound access tokens for resource access.
In a browser, generating a non-exportable key with WebCrypto stops key exfiltration, and RFC 9449 Section 11.4 says a script running in the page can still ask that key to sign new proofs, so it does not remove the need to prevent XSS.
- Internal propagation (gateway to services): the gateway verifies the proof once, then either forwards a short-lived internal token obtained through token exchange (RFC 8693) over mTLS, or forwards the token and proof for verification at the service that needs end-to-end assurance.
The cost of the second option is every service holding replay state for `jti`.

### 2. Choosing between DPoP, mTLS, and HTTP Message Signatures

- DPoP (RFC 9449): choose for single-page applications, mobile apps, and partner clients where TLS client certificates are impractical, since it works at the application layer through CDNs and TLS-terminating proxies.
Its downside is per-request JWT construction and replay state at the server, and its guarantee ends where untrusted code runs in the client (RFC 9449 Section 11.4).
- Mutual TLS (RFC 8705): choose for service-to-service and B2B integrations where you control certificate issuance and the TLS terminator can pass the client certificate to the validator.
The downside is certificate lifecycle and the difficulty of using it from browsers (RFC 9449 Section 1).
- HTTP Message Signatures (RFC 9421): choose when integrity of specific components, such as the body through `Content-Digest`, must be verifiable by a party other than the TLS peer, for example webhooks.
Its downside is that both sides must agree on the covered components, which is the canonicalization problem in a smaller form.

### 3. Migration from OAuth 2.0 bearer tokens to OAuth 2.1 practice with DPoP

A big-bang cutover fails, so run it in phases:
- Phase 1, authorization server hardening: exact redirect URI matching, PKCE for every public client, no new implicit or password grant clients, `iss` on authorization responses (RFC 9700 and RFC 9207).
- Phase 2, DPoP dual stack: enable DPoP at the authorization server and gateway, accept `Bearer` and `DPoP`, and measure the fraction of DPoP traffic.
The gateway MUST reject a DPoP-bound token presented as `Bearer` (RFC 9449 Section 7.2), and for public clients should issue sender-constrained refresh tokens (RFC 9700 Section 2.2.2).
- Phase 3, enforcement for high-value endpoints: reject plain bearer tokens with `401` and a `WWW-Authenticate: DPoP` challenge, for example `DPoP error="invalid_token", error_description="Invalid DPoP key binding", algs="ES256"` (RFC 9449 Section 7.1, Figure 16).

## Interview questions

> [!question] L5: Why is HTTP Basic authentication dangerous for a public API even inside TLS?
>
> > [!success]- Answer
> > Basic sends the user's own password, base64-encoded, on every request (RFC 7617 Section 2), and base64 is not encryption, so TLS is the only protection (RFC 7617 Section 4).
> > Every client must store the password in recoverable form, so a leaked client or log leaks the account credential.
> > There is no scoping: a client that can read a profile can do everything the user can, and revoking one client means changing the user's password for all clients.
> > When TLS terminates at an edge proxy, the credential is also present in cleartext on internal hops and in anything that logs headers.
> >
> > Follow-up: Why did Digest authentication not solve this for modern architectures?

> [!question] L6: Walk through the PKCE downgrade attack and the RFC 9700 Section 4.8.2 fix.
>
> > [!success]- Answer
> > The prerequisites are a server that applies PKCE only when `code_challenge` is present in the authorization request, and a client that does not check `state` properly (RFC 9700 Section 4.8).
> > The attacker starts their own flow with the target client, removes `code_challenge` from that request, and receives an authorization code that the server did not bind to any challenge.
> > The attacker then sends the victim's browser to the authorization response URL that carries this code, and the victim's client redeems it with the verifier from the victim's own flow.
> > A vulnerable server sees no stored challenge, skips the verifier check, and issues the attacker's access token to the victim's client, so the victim now acts inside the attacker's account (RFC 9700 Section 4.8.1).
> > RFC 9700 Section 4.8.2 says the server MUST reject a token request that includes a `code_verifier` when the authorization request had no `code_challenge`, and a server that mandates PKCE for the client does so implicitly.
> >
> > Follow-up: RFC 9700 only says clients SHOULD use S256, so why does the OAuth 2.1 draft forbid `plain` outright?

> [!question] L6 (Predict the output): Does the following code succeed or raise, and why?
> ```python
> private_key, jwk = DPoPManager.generate_key_pair()
> token = "Kz~8mXK1EalYznwH-LC-1fBAo.4Ljp~zsPE_NeO.gxU"
> proof = DPoPManager.create_proof(
>     private_key,
>     jwk,
>     method="post",
>     uri="https://api.bank.com/v1/transfer?account=123#confirm",
>     access_token=token,
> )
> DPoPManager.verify_proof(
>     proof,
>     method="POST",
>     uri="https://api.bank.com/v1/transfer",
>     expected_access_token=token,
> )
> ```
>
> > [!success]- Answer
> > It succeeds and returns the `jkt` of `jwk`.
> > `create_proof` upper-cases the method to `POST` and strips the query and fragment from the URI, so the signed `htm` and `htu` are `POST` and `https://api.bank.com/v1/transfer`, matching what RFC 9449 Section 4.2 requires of the claims.
> > The verifier then compares `htm` with the request method exactly, because HTTP methods are case-sensitive and RFC 9449 Section 4.3 step 8 says the claim must match the method, so the same proof checked against `method="post"` raises `DPoP 'htm' mismatch` (asserted in the lab test).
> > `ath` matches because the same token is presented, and the first use of a fresh `jti` passes the freshness and replay checks.
> >
> > Follow-up: What happens if the client leaves the query string in `htu`?

> [!question] L6: How does OpenID Connect stop the token substitution attack against naive OAuth 2.0 login?
>
> > [!success]- Answer
> > In the naive pattern a client takes an access token, calls an identity API, and treats a returned identifier as authentication (RFC 6819 Section 4.4.2.6).
> > The attacker lures the victim into a malicious app that uses the same provider, so the malicious app receives an access token for the victim, and the attacker presents that token at the target client.
> > The identity API accepts it because the token's audience at the resource server is right, and the target client logs the attacker in as the victim.
> > OpenID Connect adds a signed ID Token whose `aud` must contain the relying party's own `client_id` (OIDC Core Section 3.1.3.7 step 3), and whose `at_hash` and `c_hash` bind it to the access token and code (OIDC Core Section 16.11), so a token issued to the malicious app fails the audience check.
> >
> > Follow-up: Why must the client also validate `nonce`, and when is it optional?

> [!question] L7: Why did OAuth 1.0a lose to bearer tokens, and what does DPoP change?
>
> > [!success]- Answer
> > OAuth 1.0a required the verifier to rebuild the signature base string exactly: a sorted, double-encoded union of query, form body, and `oauth_*` parameters with a normalized URI whose host and port match the `Host` header (RFC 5849 Section 3.4.1), so a proxy that changed any covered element caused failures that were hard to diagnose.
> > It also depended on a shared `client_secret` and `token_secret`, which a browser or installed application cannot keep confidential, and it needed nonce state at the server (RFC 5849 Section 3.3).
> > DPoP signs only the method and URI in a standard JWS (RFC 9449 Section 4.2), uses an asymmetric key so the server holds no secret, and binds tokens by thumbprint, so there is no base string to canonicalize.
> > The price is that it does not cover the body or other headers (RFC 9449 Section 11.7), and the server still needs replay state.
> >
> > Follow-up: If DPoP does not sign the body, how can an API get body integrity beyond what TLS provides?

> [!question] L7 (Debug this API): After a DPoP migration, a payments API returns intermittent `401` with `error="invalid_dpop_proof"` during parallel retries at checkout, so what is the root cause and fix?
>
> > [!success]- Answer
> > Each HTTP request needs its own proof (RFC 9449 Section 4), and a client that reuses one proof across retries sends the same `jti` again, so the second and later requests are rejected as replays by a server that tracks `jti` (RFC 9449 Section 11.1).
> > The error code is the clue: a missing or stale nonce is signaled as `use_dpop_nonce` with a `DPoP-Nonce` header (RFC 9449 Section 9), not as `invalid_dpop_proof`, so a nonce race alone would not produce the reported error.
> > The other candidates for `invalid_dpop_proof` are a wrong `htu` (the proxy topology pitfall) and a clock window that is too tight.
> > The fix is to build a fresh proof, with a new `jti` and `iat`, for every request attempt, and to retry once with the new nonce when the server answers `use_dpop_nonce`.
> > Reusing one nonce across requests is acceptable as long as `jti` duplicates are rejected for the nonce's lifetime (RFC 9449 Section 11.1).
> >
> > Follow-up: How should the `jti` cache be structured across regions so that the check does not add cross-region latency to every request?

> [!question] L7: What did Eran Hammer's 2012 critique say, and which parts did later specifications address?
>
> > [!success]- Answer
> > Hammer's essay says he resigned as lead author and editor and withdrew his name, attributes the outcome to a conflict between web and enterprise participants, and singles out bearer tokens, which "got rid of all signatures and cryptography at the protocol level" and rely solely on TLS, making 2.0 tokens "inherently less secure as specified".
> > Later work partly agrees and partly goes another way: RFC 6819 and RFC 9700 document attacks on the unprofiled framework, RFC 9700 and the OAuth 2.1 draft remove or restrict optional behavior to make deployments converge, and DPoP and mutual TLS add the sender constraint that bearer tokens lack.
> > None of them restores OAuth 1.0a request signing: DPoP signs far less of the request than OAuth 1.0a did, by design (RFC 9449 Section 4.2).
> > Whether this vindicates the critique is a judgment, and the defensible statement is that the missing sender constraint was a real weakness that later specifications addressed.
> >
> > Follow-up: What does DPoP give up compared with the OAuth 1.0a signature?

> [!question] L7+: Design identity for an open banking platform with third-party web apps, mobile clients, and B2B partner servers.
>
> > [!success]- Answer
> > The design separates authorization, edge verification, and internal propagation:
> > 1. Authorization: OAuth 2.1-style authorization code with PKCE S256, exact redirect URIs, `iss` in authorization responses (RFC 9207), and sender-constrained refresh tokens for public clients (RFC 9700).
> > 2. Token issuance: partner servers authenticate with private key JWT (RFC 7523) over mutual TLS (RFC 8705) and get certificate-bound tokens; browser and mobile clients present a DPoP proof at the token endpoint and receive tokens bound to `cnf.jkt`, ideally with `dpop_jkt` binding the code (RFC 9449 Section 10).
> > 3. Edge: the gateway terminates TLS, runs the RFC 9449 Section 4.3 checks, keeps a shared `jti` cache, issues `DPoP-Nonce` for high-value routes, and rejects DPoP-bound tokens presented as `Bearer`.
> > 4. Internal: the gateway exchanges the external token for a short-lived internal token (RFC 8693) carried over mutual TLS between workloads, with per-service `aud` (RFC 9068, RFC 8707).
> > 5. High-value actions: payment submissions add an RFC 9421 signature over method, target URI, and a `Content-Digest` of the body (RFC 9530), so the bank has a verifiable record of what was requested beyond the TLS session.
> >
> > Follow-up: How do you rotate the authorization server's JWKS without verification failures for in-flight requests?

## Related

Prerequisites: [[History-of-JSON-JSON-Schema-and-the-OpenAPI-Specification-Swagger-to-3-2]]

Next: [[History-of-Python-Web-Interfaces-CGI-Mod-Python-WSGI-PEP-333-3333-and-ASGI]]

See also: [[API-Authentication-and-Authorization]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/07-Auth-and-Security]], [[Sender-Constrained-Tokens-DPoP-RFC-9449-and-mTLS-Binding-RFC-8705]], [[OAuth-2-0-to-OAuth-2-1-and-RFC-9700-Security-BCP]], [[HTTP-Message-Signatures-RFC-9421-and-Content-Digests-RFC-9530]], [[OpenID-Connect-OIDC-ID-Tokens-vs-Access-Tokens-and-Metadata-Discovery]]

- Lab: `labs/tests/f23_history_and_primary_sources/test_evolution_of_api_identity_from_http_basic_and_oauth_1_0a_to_oauth_2_1_oidc_and_dpop.py`

## Further reading

- [RFC 7617: The 'Basic' HTTP Authentication Scheme](https://www.rfc-editor.org/rfc/rfc7617.html)
  Defines the Basic scheme syntax and its security considerations, obsoleting the Basic part of RFC 2617.
- [RFC 7616: HTTP Digest Access Authentication](https://www.rfc-editor.org/rfc/rfc7616.html)
  Specifies SHA-256 Digest, the `H(A1)` password-file consequence in Section 5.2, and the SHA-256 example the lab reproduces.
- [RFC 5849: The OAuth 1.0 Protocol](https://www.rfc-editor.org/rfc/rfc5849.html)
  Defines the three-legged flow and the signature base string, with the signed example the lab reproduces.
- [OAuth Security Advisory 2009.1](https://oauth.net/advisories/2009-1/)
  The April 2009 session fixation advisory that led to OAuth 1.0a.
- [Eran Hammer: OAuth 2.0 and the Road to Hell (Internet Archive copy)](https://web.archive.org/web/2014/http://hueniverse.com/2012/07/26/oauth-2-0-and-the-road-to-hell)
  The 2012 resignation essay on dropping signatures for bearer tokens; the original URL no longer serves the essay.
- [RFC 6749: The OAuth 2.0 Authorization Framework](https://www.rfc-editor.org/rfc/rfc6749.html)
  The roles, four grant types, and the statement that it obsoletes RFC 5849.
- [RFC 6750: Bearer Token Usage](https://www.rfc-editor.org/rfc/rfc6750.html)
  Defines the bearer property in Section 1.2 and the query-parameter method that RFC 9700 now forbids.
- [RFC 6819: OAuth 2.0 Threat Model and Security Considerations](https://www.rfc-editor.org/rfc/rfc6819.html)
  The 2013 threat catalog, including the token substitution threat in Section 4.4.2.6.
- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html)
  The ID Token, the validation steps in Section 3.1.3.7, and the token substitution discussion in Section 16.11.
- [RFC 9068: JWT Profile for OAuth 2.0 Access Tokens](https://www.rfc-editor.org/rfc/rfc9068.html)
  The `at+jwt` type and the resource server validation rules.
- [RFC 8725: JSON Web Token Best Current Practices](https://www.rfc-editor.org/rfc/rfc8725.html)
  Algorithm verification and explicit typing, which DPoP and JWT access tokens depend on.
- [RFC 7636: Proof Key for Code Exchange](https://www.rfc-editor.org/rfc/rfc7636.html)
  The verifier and challenge mechanism, with the test vector the lab uses.
- [RFC 7638: JSON Web Key (JWK) Thumbprint](https://www.rfc-editor.org/rfc/rfc7638.html)
  The canonical hash behind DPoP's `cnf.jkt` binding.
- [RFC 9207: OAuth 2.0 Authorization Server Issuer Identification](https://www.rfc-editor.org/rfc/rfc9207.html)
  The `iss` response parameter that defends against mix-up.
- [RFC 9449: OAuth 2.0 Demonstrating Proof of Possession (DPoP)](https://www.rfc-editor.org/rfc/rfc9449.html)
  Proof format, the Section 4.3 checks, nonces, and the Section 11 security considerations.
- [RFC 9421: HTTP Message Signatures](https://www.rfc-editor.org/rfc/rfc9421.html)
  Component-level signing for any HTTP message.
- [RFC 9530: Digest Fields](https://www.rfc-editor.org/rfc/rfc9530.html)
  Defines `Content-Digest` and the sample digest values used with RFC 9421.
- [RFC 9700: Best Current Practice for OAuth 2.0 Security (BCP 240)](https://www.rfc-editor.org/rfc/rfc9700.html)
  The 2025 best practice on PKCE, redirect matching, mix-up, downgrade, and sender-constrained tokens.
- [draft-ietf-oauth-v2-1: The OAuth 2.1 Authorization Framework](https://datatracker.ietf.org/doc/draft-ietf-oauth-v2-1/)
  The consolidated draft, revision 17 as of 2026-11, with its list of differences from OAuth 2.0 in Section 10.
- [RFC 7541: HPACK](https://www.rfc-editor.org/rfc/rfc7541.html)
  The HTTP/2 header compression static table used in the Portability row.
