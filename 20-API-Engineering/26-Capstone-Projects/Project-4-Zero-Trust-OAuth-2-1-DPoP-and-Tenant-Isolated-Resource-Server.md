---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9449.html"
  - "https://www.rfc-editor.org/rfc/rfc9700.html"
  - "https://www.rfc-editor.org/rfc/rfc7636.html"
  - "https://www.rfc-editor.org/rfc/rfc6749.html"
  - "https://www.rfc-editor.org/rfc/rfc7638.html"
  - "https://www.rfc-editor.org/rfc/rfc8725.html"
  - "https://www.rfc-editor.org/rfc/rfc9068.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://www.ietf.org/archive/id/draft-ietf-oauth-v2-1-17.html"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2015-9235"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-29217"
---

# Project 4: Build an OAuth 2.1 (draft-17) Authorization and Resource Server with S256 PKCE, Refresh Token Rotation (RFC 9700), DPoP Proof-of-Possession (RFC 9449), and Tenant-Scoped BOLA Guards

> [!summary] Claim
> A stolen code, refresh token, access token, or DPoP proof is useless to a thief only if five independent checks hold at once: S256 PKCE binds the code to the client instance, rotation turns refresh-token reuse into a revocation signal, DPoP binds every token and request to a private key, strict JWT validation rejects the wrong kind of token, and the tenant comes from the token and never from the request.
> This note builds all five in one 919-line in-memory lab and proves each with a test that fails when the check is removed.

Part of [Capstone Projects](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the authorization server issues a 60 s one-time code bound to an S256 challenge, exchanges it for a 300 s `at+jwt` access token carrying `cnf.jkt` plus a rotating refresh token, and the resource server accepts a request only with `Authorization: DPoP <token>` and a fresh `DPoP` proof signed by the key whose thumbprint is in `cnf.jkt`.
- Contract rule: every check that can fail must fail before any state changes, and a destructive reaction (revoking a grant) must happen only after the caller has proved possession (valid `code_verifier`, valid DPoP key), or the reaction itself becomes a denial-of-service lever (draft-ietf-oauth-v2-1-17 Section 7.5.3).
- Trap: a DPoP proof binds only the method and URI (RFC 9449 Section 4.2), so a replay cache keyed on `jti` with a lifetime shorter than the `iat` acceptance window, or one that is not shared between replicas, silently turns the proof back into a bearer credential.
- Portability fact: the lab ran on CPython 3.14.6 only (86 tests, in-process ASGI); the 3.12, 3.13, 3.15, and 3.15t cells are not run because lab checks were paused on 2026-11-11, and nothing here is specific to one HTTP version because DPoP is two header fields.
- When not to use it: do not write your own authorization server for production (buy or run a certified one and keep only the resource-server half), and do not use DPoP for browser clients that can use a backend-for-frontend, or for service-to-service traffic where mTLS or `private_key_jwt` is already deployed.

## Mental model

```mermaid
sequenceDiagram
    participant C as Client<br/>(holds DPoP key K)
    participant AS as Authorization server
    participant RS as Resource server
    C->>AS: GET /authorize code_challenge=S256(v), dpop_jkt=thumb(K)
    AS-->>C: 302 redirect_uri?code=...&state=...&iss=...
    C->>AS: POST /token code, code_verifier=v<br/>DPoP: proof(K, POST, /token)
    Note over AS: check S256(v), single use,<br/>proof key == dpop_jkt
    AS-->>C: access_token (cnf.jkt=thumb(K)), refresh_token RT1
    C->>RS: GET /invoices<br/>Authorization: DPoP AT<br/>DPoP: proof(K, GET, /invoices, ath=H(AT))
    Note over RS: typ, alg, aud, exp, gid active,<br/>proof checklist, thumb(K) == cnf.jkt,<br/>tenant from token
    RS-->>C: 200 only that tenant's rows
    C->>AS: POST /token refresh_token=RT1 + proof(K)
    AS-->>C: new AT, RT2 (RT1 marked used)
    C->>AS: POST /token refresh_token=RT1 again
    Note over AS: used token seen: revoke whole grant
    AS-->>C: 400 invalid_grant
    C->>RS: GET /invoices with the newest AT
    RS-->>C: 401 invalid_token (grant revoked)
```

The first arrow carries two bindings: the PKCE challenge ties the code to whoever holds the verifier, and the optional `dpop_jkt` ties it to whoever holds the DPoP key.
The token request proves both at once, and only then does the server mark the code used and mint tokens, so a thief holding the code alone gets `invalid_grant` and the legitimate exchange is unharmed.
Every resource call is two credentials, a token that names a key and a proof that the caller holds that key right now for this method, this URI, and this exact token (`ath`).
The last three arrows are the rotation contract: a refresh token is single use, so a second presentation means two parties hold it, the server cannot tell which one is the thief, and it revokes the whole grant, including the access token still in the thief's hand, at the price of making the legitimate user sign in again.

## How it works

### 1. Roles, tokens, and what the lab omits

The lab has one authorization server (AS), one resource server (RS), and one public client per flavor: `spa` is registered with `dpop_bound_access_tokens` semantics (RFC 9449 Section 5.2) and `legacy` is a public client without DPoP that relies on rotation (RFC 9700 Section 2.2.2).
The user login and consent screens are replaced by the arguments `subject` and `tenant_id` to `authorize`, which stand for "the authenticated user already consented".
Confidential clients, client authentication, `private_key_jwt`, the revocation endpoint, introspection, the discovery document, JWKS publication, PAR, and RAR are not built; they belong to [[Sender-Constrained-Tokens-DPoP-RFC-9449-and-mTLS-Binding-RFC-8705]], [[JWKS-Discovery-Caching-Key-Rotation-and-Thundering-Herd-Protection]], and [[Pushed-Authorization-Requests-PAR-RFC-9126-and-Rich-Authorization-Requests-RAR-RFC-9396]].
The draft being implemented is `draft-ietf-oauth-v2-1-17`, published 31 October 2026 with an expiry of 4 May 2027 (as fetched, as of 2026-11); it is an Internet-Draft, not an RFC, and it consolidates RFC 6749, RFC 6750, RFC 7636, RFC 8252, RFC 9700, and RFC 10017 (draft-ietf-oauth-v2-1-17 Section 10).

### 2. The authorization request and S256 PKCE

A client creates a fresh `code_verifier` of 43 to 128 characters from the unreserved set `[A-Za-z0-9-._~]`, preferably 32 random octets base64url-encoded into 43 characters (RFC 7636 Section 4.1).
It sends `code_challenge = BASE64URL-ENCODE(SHA256(ASCII(code_verifier)))` with `code_challenge_method=S256` (RFC 7636 Section 4.2).
The RFC 7636 Appendix B vector is pinned in the test: verifier `dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk` hashes to `E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM`.
RFC 7636 Section 4.3 defaults a missing `code_challenge_method` to `plain`, and Section 7.1 asks for at least 256 bits of entropy in the verifier.
Draft-17 removes `plain` entirely (draft-ietf-oauth-v2-1-17 Section 10) and makes `code_challenge_method` REQUIRED (Section 4.1.1), so the lab rejects a missing method, a `plain` method, and any challenge that is not exactly 43 base64url characters (a lab policy: the output of SHA-256 is 32 octets, which is 43 characters unpadded, so anything else can never match).

The authorization server must enforce PKCE for every flow, not only for requests that send a challenge.
RFC 9700 Section 4.8 describes the downgrade: an attacker deletes `code_challenge` from their own request, the server issues an unbound code, the attacker injects that code into the victim's session, and the victim's client then redeems it with its own `code_verifier`, which a server that "supports but does not require" PKCE ignores.
The countermeasure is that a token request carrying `code_verifier` for a code with no challenge must be rejected (RFC 9700 Section 4.8.2), and RFC 9700 notes that servers that mandate PKCE implement this implicitly.
The lab mandates PKCE, so the bad state is unrepresentable: `authorize` cannot create a code without a challenge, and `_redeem_code` always demands the verifier (draft-17 Section 4.1.3 states "present if and only if" and "MUST NOT be used otherwise").
RFC 9700 Section 2.1.1 requires PKCE for public clients, recommends it for confidential ones, and says `S256` is the only method that does not expose the verifier to an attacker who can read the authorization request.

Before any redirect the server validates the client and the redirect URI by exact string comparison (RFC 9700 Section 2.1; draft-17 Section 2.3.1 requires the complete URI including the path to be registered, with a port-only exception for loopback redirects that this lab does not implement).
A bad `client_id` or `redirect_uri` is shown to the user and never redirected, because redirecting would turn the authorization endpoint into an open redirector (RFC 6749 Section 4.1.2.1: the server "MUST NOT automatically redirect the user-agent").
Every later error (`unsupported_response_type`, `invalid_request`, `invalid_scope`) sets `redirectable=True`.
`response_type=token`, the implicit grant, is rejected with `unsupported_response_type` because draft-17 removes it (Section 10.1) and RFC 9700 Section 2.1.2 says clients SHOULD NOT use it.
The redirect carries `code`, `state`, and `iss`; the `iss` parameter is the mix-up defense RFC 9700 Section 2.1 asks clients with more than one authorization server to check.

The code is 32 random octets (`secrets.token_urlsafe(32)`, 43 characters, 256 bits), stored only as its SHA-256, valid for 60 s in the lab (RFC 6749 Section 4.1.2: it MUST expire shortly, 10 minutes maximum recommended), and carries the client, redirect URI, challenge, grant id, and optional `dpop_jkt`.

### 3. The token endpoint

`POST /token` takes `application/x-www-form-urlencoded` (RFC 6749 Section 3.2 requires `POST`, and Section 4.1.3 specifies the form encoding).
The lab parses the body itself because the rules matter: parameters sent without a value are treated as omitted, and any parameter sent more than once is an error (RFC 6749 Section 3.2: "MUST NOT be included more than once"), which `parse_qs` alone would silently turn into a list.
The body is capped at 8192 bytes (a lab policy), ASCII only.
Success responses carry `Cache-Control: no-store` and `Pragma: no-cache` (RFC 6749 Section 5.1) and `token_type` of `DPoP` when the grant is key-bound (RFC 9449 Section 5), otherwise `Bearer`.

The code redemption order is deliberate, and each line is a separate test:

```python
    def _redeem_code(
        self, body: Mapping[str, str], client: Client, proof: VerifiedProof | None
    ) -> _Grant:
        code, verifier = body.get("code"), body.get("code_verifier")
        if not code or not verifier:
            raise OAuthError("invalid_request", "code and code_verifier are required")
        record = self._codes.get(_h(code))
        if record is None or record.client_id != client.client_id:
            raise OAuthError("invalid_grant", "unknown authorization code")
        if not _VERIFIER_RE.fullmatch(verifier) or not hmac.compare_digest(
            s256_challenge(verifier), record.challenge
        ):
            raise OAuthError("invalid_grant", "PKCE verification failed")  # code stays usable
        if body.get("redirect_uri", record.redirect_uri) != record.redirect_uri:
            raise OAuthError("invalid_grant", "redirect_uri mismatch")
        if record.dpop_jkt is not None and (proof is None or proof.jkt != record.dpop_jkt):
            raise OAuthError("invalid_grant", "code is bound to a different DPoP key")
        if record.used:  # a second VALID redemption: revoke everything (draft-17 4.1.3, 7.5.3)
            self._revoke(record.grant_id)
            raise OAuthError("invalid_grant", "authorization code already used")
        if self._clock() >= record.expires_at:
            raise OAuthError("invalid_grant", "authorization code expired")
        record.used = True
        grant = self._grants[record.grant_id]
        grant.jkt = proof.jkt if proof else None
        return grant
```

The sequence is: client binding, PKCE ABNF plus S256 comparison, `redirect_uri` echo (draft-17 Section 10.2 removed it from OAuth 2.1 requests but a server must still enforce it when an OAuth 2.0 client sends it), `dpop_jkt` binding, then and only then the used-code branch.
A wrong verifier returns `invalid_grant` and leaves the code redeemable, so an attacker who has only the code cannot burn it for the legitimate client.
A second request that passes every possession check against an already-used code revokes the grant (draft-17 Section 4.1.3: the server MUST deny and SHOULD revoke all tokens issued from the code).
Draft-17 Section 7.5.3 adds the qualifier that the server SHOULD NOT revoke when the replay carries invalid parameters, because otherwise an attacker holding only the code can revoke the legitimate user's tokens by replaying it first with a junk verifier; `test_replay_with_wrong_verifier_must_not_revoke_the_legitimate_grant` pins that rule.
Expiry is checked after the used branch so that a late replay of a used code still reads as reuse.
The lab keeps code records forever; a production store expires them (the record must outlive the code by enough to recognize reuse).

### 4. Refresh-token rotation (RFC 9700 Section 4.14.2)

A public client without key binding must use sender-constrained refresh tokens or rotation (RFC 9700 Section 2.2.2; draft-17 Section 4.3.1).
Rotation: every successful refresh returns a new refresh token and marks the presented one used, keeping the record.
If a used token is presented again, one of two parties holds a copy, the server cannot tell which (RFC 9700 Section 4.14.2: "cannot determine which party submitted the invalid refresh token"), so it revokes the grant, and the legitimate client must restart authorization.
RFC 9700 Section 4.14.2 says only that the server revokes "the active refresh token"; draft-17 Section 4.3.1 extends that to "the active refresh token as well as the access authorization grant associated with it", which is what the lab does.

```python
    def _redeem_refresh(
        self, body: Mapping[str, str], client: Client, proof: VerifiedProof | None
    ) -> tuple[_Grant, frozenset[str]]:
        token = body.get("refresh_token")
        record = self._refresh.get(_h(token)) if token else None
        if record is None:
            raise OAuthError("invalid_grant", "unknown refresh token")
        grant = self._grants[record.grant_id]
        if grant.client_id != client.client_id or grant.revoked:
            raise OAuthError("invalid_grant", "refresh token not usable")
        if grant.jkt is not None and (proof is None or proof.jkt != grant.jkt):
            raise OAuthError("invalid_dpop_proof", "refresh token is bound to another key")
        if record.used:  # rotation reuse: the legitimate client or a thief, we cannot tell
            self._revoke(grant.grant_id)
            raise OAuthError("invalid_grant", "refresh token reuse detected; grant revoked")
        if self._clock() >= record.expires_at:
            raise OAuthError("invalid_grant", "refresh token expired")
        requested = frozenset(body["scope"].split()) if "scope" in body else grant.scope
        if not requested <= grant.scope:
            raise OAuthError("invalid_scope", "scope exceeds the original grant")
        record.used = True
        return grant, requested
```

The checks run from cheapest and least destructive to most destructive.
An unknown token, a token of another client, or a revoked grant returns `invalid_grant` and changes nothing.
For a DPoP-bound grant the proof's key must equal the grant key before the used-flag is even read (RFC 9449 Section 5: a refresh token issued to a public client with a valid proof MUST be bound to that key), so a thief with the token but not the key gets `invalid_dpop_proof` and cannot trigger revocation; this is the same don't-hand-the-attacker-a-DoS rule as for codes.
Only `used` plus possession reaches `_revoke`.
Scope can be narrowed at refresh and never widened (draft-17 Section 4.3.1), and the narrowed scope is what goes into the new access token (the grant keeps the maximum, so a later refresh may ask for it again).
Refresh tokens are 32 random octets stored as SHA-256 hex digests; `stored_refresh_keys()` exists so a test can assert the plaintext is absent.
The absolute lifetime is 30 days in the lab; RFC 9700 Section 4.14.2 says refresh tokens SHOULD also expire after client inactivity, which this lab does not implement (the lifetime is fixed from issuance and not extended on use).

Operational failure mode, from the draft itself: "a failure to deliver the refresh token response (e.g., due to a network error) can leave the client holding only an invalidated refresh token, forcing a new authorization flow" (draft-17 Section 4.3.3).
The draft's remedy is sender-constrained refresh tokens instead of rotation; the lab gets both, because DPoP binding blocks theft by a keyless thief and rotation catches the thief who also stole the key.
Two parallel tabs that refresh with the same token look exactly like reuse to the server; that consequence follows from the algorithm and is not measured here.
A grace window that tolerates a duplicate within a few seconds is a design option that neither RFC 9700 nor draft-17 specifies (a search of both texts for "grace" finds nothing, checked 2026-11-29), and it widens the thief's window by the same amount.
The lab implements no grace window, and this note makes no claim about any vendor's behavior.

### 5. DPoP: the proof, the binding, and the checklist

A DPoP proof is a JWT signed with a client-chosen key and carried in one `DPoP` header (RFC 9449 Section 4.1).
The JOSE header must contain `typ: dpop+jwt`, an asymmetric `alg` that is not `none`, and the public `jwk`; the payload must contain `jti`, `htm`, `htu`, `iat`, plus `ath` at a resource and `nonce` when the server supplied one (RFC 9449 Section 4.2).
A real proof minted by the lab, decoded (captured output, below):

```text
proof header {'alg': 'ES256', 'jwk': {'crv': 'P-256', 'kty': 'EC', 'x': 'Tul9zgVmLnxB9DixiIrClOng0zAAS4DHASHeBCWYtZo', 'y': 'WAAYk8u10nNkzi903A8F5LEeYn0IaP2Wwco6xXPXMBU'}, 'typ': 'dpop+jwt'}
proof claims {'jti': 'DuUsxwDtiwWKtWMpR8pCPw', 'htm': 'POST', 'htu': 'https://as.example.com/token', 'iat': 1700000000}
```

`jti` must carry at least 96 bits of randomness or be a UUIDv4 (RFC 9449 Section 4.2); the lab client uses `secrets.token_urlsafe(16)`, 128 bits.
Only the method and the URI are signed; the body and other headers are not, an intentional trade (RFC 9449 Sections 4.2 and 11.7), so TLS still has to provide request integrity.

The binding is by thumbprint.
The token endpoint verifies the proof, computes the RFC 7638 JWK thumbprint of the proof's key, and stores it on the grant; the access token then carries `"cnf": {"jkt": "<thumbprint>"}` (RFC 9449 Section 6.1), and the refresh token is bound by the grant record, an implementation detail the RFC leaves to the server (RFC 9449 Section 5).
The thumbprint hashes only the required members in lexicographic order with no whitespace (`crv`, `kty`, `x`, `y` for EC; RFC 7638 Sections 3.2 and 3.3), so optional members such as `kid` or `use` do not change it; `test_jwk_thumbprint_ignores_optional_members_and_rejects_other_key_types` proves it, and the lab accepts only EC P-256 keys with 32-octet coordinates.
The same thumbprint can be sent early as `dpop_jkt` on the authorization request to bind the code (RFC 9449 Section 10), which defeats a stolen code even if the server cannot strictly enforce single use (RFC 9449 Section 11.9).

The RFC 9449 Section 4.3 checklist, mapped to `DPoPVerifier.verify`:

```python
    def verify(
        self, proofs: list[str], *, method: str, htu: str, access_token: str | None
    ) -> VerifiedProof:
        bad = "invalid_dpop_proof"
        if len(proofs) != 1:
            raise DPoPProofError(bad, "exactly one DPoP header is required")
        proof = proofs[0]
        if len(proof) > self._policy.max_proof_length:
            raise DPoPProofError(bad, "proof too large")
        try:
            header = jwt.get_unverified_header(proof)
        except jwt.PyJWTError as exc:
            raise DPoPProofError(bad, "proof is not a well-formed JWT") from exc
        if header.get("typ") != "dpop+jwt":
            raise DPoPProofError(bad, "typ must be dpop+jwt")
        if header.get("alg") not in DPOP_ALGS:
            raise DPoPProofError(bad, "alg not acceptable")
        raw_jwk = header.get("jwk")
        if not isinstance(raw_jwk, dict):
            raise DPoPProofError(bad, "jwk header is required")
        jwk = cast("dict[str, Any]", raw_jwk)
        if PRIVATE_JWK_MEMBERS & jwk.keys():
            raise DPoPProofError(bad, "jwk must not contain private key material")
        try:
            jkt = jwk_thumbprint(jwk)
            claims = jwt.decode(
                proof,
                jwt.PyJWK.from_dict(jwk, algorithm="ES256"),
                algorithms=list(DPOP_ALGS),
                options={
                    "require": ["jti", "htm", "htu", "iat"],
                    "verify_exp": False,
                    "verify_nbf": False,
                    "verify_iat": False,
                    "verify_aud": False,
                    "verify_iss": False,
                },
            )
        except (jwt.PyJWTError, ValueError, TypeError) as exc:
            raise DPoPProofError(bad, "signature or claims invalid") from exc
        jti, htm, claimed_htu, iat = (claims[k] for k in ("jti", "htm", "htu", "iat"))
        if not (isinstance(jti, str) and isinstance(htm, str) and isinstance(claimed_htu, str)):
            raise DPoPProofError(bad, "jti, htm and htu must be strings")
        if isinstance(iat, bool) or not isinstance(iat, int | float):
            raise DPoPProofError(bad, "iat must be a number")
        if not 0 < len(jti) <= self._policy.max_jti_length:
            raise DPoPProofError(bad, "jti length out of range")
        if htm != method:
            raise DPoPProofError(bad, "htm does not match the request method")
        if normalize_htu(claimed_htu) != normalize_htu(htu):
            raise DPoPProofError(bad, "htu does not match the request target")
        if self._nonces is not None:
            nonce = claims.get("nonce")
            if not (isinstance(nonce, str) and self._nonces.is_valid(nonce)):
                raise DPoPProofError("use_dpop_nonce", "nonce required", self._nonces.issue())
        now = self._clock()
        if not now - self._policy.max_age <= iat <= now + self._policy.future_skew:
            raise DPoPProofError(bad, "iat outside the acceptance window")
        if access_token is not None and not (
            isinstance(claims.get("ath"), str)
            and hmac.compare_digest(claims["ath"], access_token_hash(access_token))
        ):
            raise DPoPProofError(bad, "ath does not match the access token")
        outcome = self._replay.check_and_add(f"{jkt}:{jti}")
        if outcome == "replay":
            raise DPoPProofError(bad, "jti already used")
        if outcome == "full":
            raise DPoPProofError("server_busy", "replay cache is full")
        return VerifiedProof(jkt=jkt, jti=jti, iat=float(iat))
```

The RFC says the checks "may be performed in any order" (Section 4.3); the lab orders them so cheap structural rejections come first and the one state-changing step, the replay insert, comes last, so an invalid proof never consumes a `jti` slot.
Concrete details that matter:

- `typ` must equal `dpop+jwt` exactly, which prevents another JWT from being replayed as a proof (RFC 9449 Section 11.5; RFC 8725 Section 3.11).
- `alg` is checked against an allow-list of one value, `ES256`, before the signature is verified, and the key object handed to PyJWT is bound to `ES256` as well, so the allow-list is enforced twice (PyJWT 2.15.1 jwt/api_jws.py, PyJWS._verify_signature, which raises when the header `alg` is not in `algorithms` and, for a `PyJWK`, when it differs from the key's own algorithm).
- A `jwk` carrying `d` (or any other private member) is rejected before use (RFC 9449 Section 4.2: it MUST NOT contain a private key).
- PyJWT's `require` option treats a claim whose value is `None` as missing (PyJWT 2.15.1 jwt/api_jwt.py, PyJWT._validate_required_claims), so `"htm": null` fails as a missing claim; the lab still type-checks `jti`, `htm`, and `htu` as strings and `iat` as a non-boolean number.
- `htm` is compared case-sensitively, so `get` does not match `GET` (the method token is case-sensitive, RFC 9110 Section 9.1; the test pins it).
- `htu` is compared after normalization: lower-case scheme and host, default port removed, query and fragment dropped, empty path mapped to `/`, percent-encoding hex digits upper-cased (the paragraph after the RFC 9449 Section 4.3 checklist says servers SHOULD apply the syntax-based and scheme-based normalization of RFC 3986 Sections 6.2.2 and 6.2.3; the lab implements a subset and keeps the path otherwise verbatim, so `/Inv` and `/inv` differ).
- The RS builds the expected `htu` from configured `public_base_url` plus the request path, never from the `Host` header or from `request.url`, because behind a TLS-terminating proxy the server sees `http://internal:8000/...` while the client signed `https://api.example.com/...`.
- A `nonce`, when the server uses them, is checked before the time window; the server answers a missing or stale nonce with `use_dpop_nonce` and a fresh `DPoP-Nonce` header (RFC 9449 Sections 8 and 9).
- The `iat` window is 60 s back and 5 s forward (lab policy; RFC 9449 Section 11.1 says to accept proofs only for a brief period "on the order of seconds or minutes" and allows near-future `iat` for clock skew).
- `ath` is the base64url SHA-256 of the ASCII access token, compared in constant time; it stops a proof captured for token A from being attached to token B (RFC 9449 Section 7).
- The replay key is `thumbprint:jti`, hashed with SHA-256 for storage, with a lifetime of `max_age + future_skew` = 65 s, which is exactly the longest time a proof can still pass the `iat` window after its first use.
  Both ends of the `iat` window are inclusive, so the entry must also survive the second it expires: `ReplayCache.check_and_add` evicts only entries whose expiry is strictly before `now`.
  The drafted lab evicted at `expiry <= now` and accepted a replay at exactly `iat + 60` for a proof first used at `iat - 5` (reproduced in review); `test_replay_cache_outlives_the_whole_iat_acceptance_window` now asserts `jti already used` at that second.
  Keying on the thumbprint means one client cannot burn another client's `jti` space; hashing bounds memory per entry regardless of `jti` length (RFC 9449 Section 11.1 recommends rejecting oversized `jti` or storing a hash; the lab does both).
  When the cache is full the verifier fails closed with `server_busy` (a `503` at the RS), because evicting a live entry would let that proof be replayed.

At the resource, the DPoP scheme is `credentials = "DPoP" 1*SP token68` (RFC 9449 Section 7.1), and `Authorization` scheme names are case-insensitive (RFC 9110 Section 11.1; `dpop` and `DPoP` both work in the test).
A DPoP resource server must reject a DPoP-bound token presented under `Bearer`, otherwise an attacker who steals a token simply drops the proof (RFC 9449 Section 7.2); the lab returns `401 invalid_token` and the test fails if the scheme alone decides.
Challenges follow RFC 9449 Section 7.1 and Section 7.2: with no credentials the response is `WWW-Authenticate: DPoP algs="ES256"` (or `Bearer, DPoP algs="ES256"` when bearer is also accepted) with no `error` parameter, matching the figures in the RFC; with a failed proof the `error` is `invalid_dpop_proof`, `use_dpop_nonce`, or `invalid_token` for a key-binding mismatch.
The token endpoint answers the same failures as `400` JSON errors (RFC 9449 Sections 5 and 8), and a nonce challenge there carries a `DPoP-Nonce` header.
A nonce issued by the AS is not valid at the RS and the reverse (RFC 9449 Section 9); the lab uses separate `NonceIssuer` secrets.
The lab nonce is 8 octets of server time plus a 16-octet truncated HMAC tag, 24 octets and 32 base64url characters (measured); the tag makes it unpredictable as RFC 9449 Section 8 requires, and because it embeds the server clock, an attacker-controlled client clock cannot extend a proof's life (RFC 9449 Section 11.1).
RFC 9449 Section 11.1 explicitly allows the client to reuse one nonce for many proofs while the server tracks `jti`, so nonce reuse in `test_resource_server_nonce_challenge_retry_and_expiry` is correct, and Section 11.2 explains the point of nonces: without them a client can pre-generate proofs with future `iat` values, so only possession of a proof, not of the key, is demonstrated.

### 6. Access-token validation (RFC 9068, RFC 8725)

The access token is a JWT with `typ: at+jwt` (RFC 9068 Section 2.1) signed with `ES256`, and the claims `iss`, `exp`, `aud`, `sub`, `client_id`, `iat`, `jti` required by RFC 9068 Section 2.2, plus the lab's private `tenant_id` and `gid` (grant id) and the public `cnf`.
One deliberate deviation from the profile: RFC 9068 Section 2.1 says conforming authorization and resource servers MUST include `RS256` among their supported algorithms, and the lab accepts only `ES256`; a production RS claiming RFC 9068 conformance must also accept `RS256` keys, each key still pinned to one algorithm.

```python
    def _validate_jwt(self, token: str, scheme: str) -> dict[str, Any]:
        def invalid(why: str) -> OAuthError:
            return self._fail(401, "invalid_token", why, scheme)

        try:
            header = jwt.get_unverified_header(token)
            if header.get("typ") not in ("at+jwt", "application/at+jwt"):  # RFC 9068 Section 4
                raise invalid("typ must be at+jwt")
            if header.get("alg") != "ES256" or header.get("kid") != self._config.kid:
                raise invalid("alg or kid not accepted")
            claims = jwt.decode(
                token,
                self._key,
                algorithms=["ES256"],
                audience=self._config.audience,
                issuer=self._config.issuer,
                options={
                    "require": ["iss", "sub", "aud", "exp", "iat", "jti", "client_id"],
                    "verify_exp": False,
                    "verify_nbf": False,
                    "verify_iat": False,
                },
            )
        except jwt.PyJWTError as exc:
            raise invalid("token rejected") from exc
        now = self._clock()
        if not isinstance(claims["exp"], int | float) or now >= claims["exp"]:
            raise invalid("token expired")
        for name in ("tenant_id", "scope", "gid", "sub"):
            if not isinstance(claims.get(name), str) or not claims[name]:
                raise invalid(f"{name} claim missing")
        return claims
```

RFC 9068 Section 4 lists what a resource server MUST do: check `typ` is `at+jwt` or `application/at+jwt`, match `iss` exactly, require `aud` to contain its own identifier, verify the signature with the AS's key and reject `alg: none`, and check `exp`.
RFC 8725 supplies the reasons: the library caller must specify the allowed algorithms and each key is used with exactly one (Section 3.1), `iss` keys must belong to the issuer (Section 3.8), `aud` must be validated when one issuer serves several audiences (Section 3.9), and explicit `typ` keeps an OpenID Connect ID token (which looks similar) from being accepted as an access token (Section 3.11 and RFC 9068 Section 5).
RFC 9068 Section 5 adds that AS must use a distinct `aud` per resource to prevent cross-JWT confusion.
The lab also pins the `kid` to the configured key; a real RS would select by `kid` from a cached JWKS (see [[JWKS-Discovery-Caching-Key-Rotation-and-Thundering-Herd-Protection]]).

One deliberate deviation: the lab turns off PyJWT's `exp`, `nbf`, and `iat` checks and applies `exp` itself against the injected clock, because PyJWT validates times against the wall clock and the tests need a deterministic fake clock.
In production keep PyJWT's own checks and take the leeway as an explicit small number (RFC 9068 Section 4 allows "usually no more than a few minutes").

Revocation is a separate, stateful check: `gid` is looked up in the AS on every request, which is the price of immediate effect.
Without it (pure statelessness) a revoked grant stays usable for up to the 300 s access-token lifetime; RFC 9449 Section 11.2 and RFC 9700 favor short lifetimes precisely for this reason.
In a real deployment the lookup is an introspection call, a replicated deny-list, or a short cache; its latency is a decision for the principal view below.

### 7. Tenant isolation and BOLA

BOLA is what happens when an endpoint takes an object ID and does not check that the caller may touch that object; OWASP rates it widespread and easy to detect, and it appears in IDs in the path, query string, headers, or body (OWASP API Security Top 10 2023, API1).
OWASP also states that comparing the session user's ID with the vulnerable ID parameter is not a sufficient fix, because the violation happens at the object level.
The lab's design makes the wrong query unwritable rather than unreviewed:

- The tenant is a signed claim (`tenant_id`) written by the AS at issuance, never read from the path, query, header, or body.
- `InvoiceStore` keys rows by `(tenant_id, invoice_id)` and exposes no method that takes only an `invoice_id`, so a handler cannot forget the scope.
- Per-tenant counters mean `inv_1` exists in every tenant, so a test that confuses tenants gets a wrong row, not a miss.
- Routes with a tenant in the path (`/tenants/{tenant_id}/invoices/{invoice_id}`) are allowed only to agree with the token; a mismatch is not an authorization error but a `404`.
- A foreign object and a nonexistent object return byte-identical `404` bodies, so the API gives no existence oracle (the test compares response bytes).
- `POST /invoices` accepts exactly the field `amount_cents`; a smuggled `tenant_id` is a `400` and nothing is written.
- Scopes (`invoices:read`, `invoices:write`) gate the function, returning `403` with `insufficient_scope` and a `scope` hint; function-level and object-level authorization are separate failure classes, and this lab implements the tenant half of the object check only.

Within one tenant, per-object authorization (owner or ACL) is the same pattern one level down and is covered with PostgreSQL row-level security in [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]] and [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]].

The HTTP surface is a Starlette app: `POST /token` and the invoice routes, with protocol errors raised as `OAuthError` and rendered by one handler registered with `exception_handlers`, which Starlette installs through its `ExceptionMiddleware` (starlette 1.10.0 starlette/applications.py, Starlette.build_middleware_stack).
Request headers are read with `Headers.getlist`, which returns every instance of a repeated header (starlette 1.10.0 starlette/datastructures.py, Headers.getlist), which the duplicate `DPoP` and duplicate `Authorization` checks depend on; `Headers.get` would silently pick one.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Authorization code lifetime | 60 s lab; 10 minutes maximum recommended | lab policy; RFC 6749 Section 4.1.2 |
| Code, refresh token entropy | 32 random octets, 43 base64url characters, 256 bits | `secrets.token_urlsafe(32)`; RFC 6749 Section 10.10 requires a guessing probability of at most `2^(-128)` (SHOULD be at most `2^(-160)`) |
| `code_verifier` length | 43 to 128 characters | RFC 7636 Section 4.1 |
| S256 `code_challenge` length | exactly 43 characters | derived: 32-octet SHA-256 digest, base64url without padding |
| Access token lifetime | 300 s | lab policy; RFC 9449 Section 11.2 prefers short lifetimes without nonces |
| Refresh token lifetime | 30 days absolute, no inactivity rule | lab policy; RFC 9700 Section 4.14.2 says SHOULD expire on inactivity |
| DPoP `iat` window | 60 s back, 5 s forward | lab policy; RFC 9449 Section 11.1 says seconds to minutes |
| Replay-cache entry lifetime | 65 s (`max_age + future_skew`) | derived from the window above |
| Replay-cache capacity | 100,000 entries, then fail closed | lab policy; at 1,000 distinct proofs per second the live set is about 65,000 (derived) |
| `jti` length | at least 96 bits; lab client 128 bits; server cap 128 characters | RFC 9449 Section 4.2; lab policy |
| `DPoP` proof size | 514 bytes for ES256 with `ath` and no nonce, `htu` = `https://api.example.com/invoices` | measured, see below |
| `ath`, `jkt` length | 43 characters each | SHA-256 base64url |
| Lab nonce | 24 octets, 32 characters | measured |
| DPoP proof sign time | 0.026 ms per proof | measured: 2000 proofs, one run (reviewer rerun, 2026-11-29) |
| DPoP proof verify time (RS checklist, no network) | 0.109 ms per proof | measured: 2000 proofs, one run (reviewer rerun, 2026-11-29) |
| Token endpoint body cap, proof cap | 8192 bytes, 4096 characters | lab policy |
| Request-line length servers should accept | 8000 octets | draft-17 Section 1.7.1 |
| Tokens in structured format | routinely exceed 1 KB; RS must not impose small limits | draft-17 Section 1.7.1 |
| Test items | 86 | pytest output below |

Measurement conditions (reviewer rerun, 2026-11-29): Apple M3 Pro, macOS 27.3 (`Darwin 27.3.0 arm64`), CPython 3.14.6 from uv, PyJWT 2.15.1, cryptography 50.0.2, run once from `labs/` with `uv run --frozen python` on a throwaway script timed with `time.perf_counter`, 2000 `GET` proofs with `ath` signed and then 2000 verified through `DPoPVerifier.verify` (so each verify includes JWT parsing, `PyJWK` construction, ECDSA verification, thumbprinting, and a cache insert).
These are single-run indicative numbers, not a benchmark; the verifier cost per request is small next to a network round trip, and the real cost is the replay store, not the ECDSA verify.

## Portability

| Cell | Result | Evidence |
|---|---|---|
| CPython 3.14.6 on macOS arm64 | 86 passed, `ruff`, `mypy` strict, `pyright` strict clean | ran here, 2026-11-29 |
| CPython 3.12.16, 3.13.18, 3.15.2, 3.15.2t | not run | lab checks were paused by the user on 2026-11-11; not recorded as passing |
| PyJWT 2.15.1, cryptography 50.0.2, starlette 1.10.0, httpx 0.28.1 | the pinned versions the tests ran against | `uv.lock` |
| PyJWT explicit `algorithms=` list | required by the workaround and the 2.4.0 fix for CVE-2022-29217; the lab passes one fixed algorithm | NVD record CVE-2022-29217 |
| Uvicorn, Hypercorn, Granian | not run; tests use `httpx.ASGITransport`, no sockets, so no server's parsing is exercised; the lab relies only on the ASGI contract that `headers` keeps duplicate fields in received order and that `:authority` is mapped to `host` (and the lab never reads `host`: `htu` is `public_base_url` plus the path) | ASGI HTTP connection scope specification, `headers`; `DPoPVerifier.verify` call in the lab, `zero_trust_oauth.py` |
| HTTP/1.1, HTTP/2, HTTP/3 | not run over a socket; the design needs only the `DPoP` and `Authorization` fields, which HTTP/2 and HTTP/3 carry as ordinary lower-case field names (so the lab's case-insensitive lookup is unaffected) and whose multiple field lines keep their order | RFC 9110 Section 5.3 (field order), RFC 9113 Section 8.2 (names MUST be lower-case), RFC 9114 Section 4.2 (same rule; upper-case is malformed); RFC 9449 Section 4.3 (not more than one `DPoP` field) |
| Repeated header fields | `Headers.getlist` lower-cases the lookup key and returns all values | starlette 1.10.0 starlette/datastructures.py, Headers.getlist |
| Behind a TLS-terminating proxy | `htu` comes from configuration, so a proxy changing scheme or host does not break it; a proxy that rewrites the path does | design, tested by signing `https://api.example.com` against an `http://test` transport |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f26_capstone_projects/zero_trust_oauth.py).
Test: [test](../labs/tests/f26_capstone_projects/test_project_4_zero_trust_oauth_2_1_dpop_and_tenant_isolated_resource_server.py).
The module is 919 lines; the blocks in this note are verbatim excerpts of contiguous line ranges of that file (lines 238-306, 518-543, 545-566, 690-721 above, and 723-764 below), and `build_world` wires one AS, one RS, one store, and a Starlette app around an injected clock.

The resource server's `authenticate` is the single place where scheme, token, grant state, binding, and proof meet:

```python
    def authenticate(
        self, *, authorization: list[str], dpop: list[str], method: str, path: str
    ) -> Principal:
        """Resolve the caller from `Authorization` plus `DPoP`; raise `OAuthError` otherwise."""
        scheme_hint = "Bearer" if self._config.accept_bearer else "DPoP"
        if not authorization:
            raise self._fail(401, None, "authentication required", scheme_hint)
        if len(authorization) > 1:
            raise self._fail(400, "invalid_request", "multiple Authorization headers", scheme_hint)
        name, _, token = authorization[0].partition(" ")
        scheme = {"bearer": "Bearer", "dpop": "DPoP"}.get(name.lower())  # RFC 9110 Section 11.1
        if scheme is None:
            raise self._fail(401, None, "unsupported scheme", scheme_hint)
        if not _TOKEN68_RE.fullmatch(token):
            raise self._fail(400, "invalid_request", "malformed credentials", scheme)
        claims = self._validate_jwt(token, scheme)
        if not self._grant_active(claims["gid"]):
            raise self._fail(401, "invalid_token", "grant revoked", scheme)
        cnf = claims.get("cnf")
        bound = cast("dict[str, Any]", cnf).get("jkt") if isinstance(cnf, dict) else None
        if scheme == "Bearer":
            if bound is not None or not self._config.accept_bearer:  # RFC 9449 Section 7.2
                raise self._fail(401, "invalid_token", "DPoP-bound token sent as Bearer", scheme)
        else:
            if bound is None:
                raise self._fail(401, "invalid_token", "token is not DPoP-bound", scheme)
            try:
                proof = self._verifier.verify(
                    dpop,
                    method=method,
                    htu=self._config.public_base_url + path,
                    access_token=token,
                )
            except DPoPProofError as exc:
                extra = {"DPoP-Nonce": exc.nonce} if exc.nonce else {}
                status = 503 if exc.error == "server_busy" else 401
                raise self._fail(status, exc.error, exc.description, scheme, extra) from exc
            if proof.jkt != bound:
                raise self._fail(401, "invalid_token", "Invalid DPoP key binding", scheme)
        return Principal(
            claims["sub"], claims["tenant_id"], frozenset(claims["scope"].split()), claims["gid"]
        )
```

The tenant-isolation test compares the cross-tenant response with the missing-object response byte for byte (excerpt of the test file, lines 1034-1047):

```python
@pytest.mark.asyncio
async def test_cross_tenant_read_is_a_404_identical_to_a_missing_object() -> None:
    env = make_env()
    ka, kb = DPoPKey(), DPoPKey()
    acme, globex = await login(env, ka, tenant="acme"), await login(env, kb, tenant="globex")
    await call(env, globex, kb, "/invoices", method="POST", json_body={"amount_cents": 999})
    own = await call(env, globex, kb, "/tenants/globex/invoices/inv_1")
    assert own.status_code == 200
    cross = await call(env, acme, ka, "/tenants/globex/invoices/inv_1")
    missing = await call(env, acme, ka, "/tenants/acme/invoices/inv_1")
    unscoped_cross = await call(env, acme, ka, "/invoices/inv_1")
    assert cross.status_code == missing.status_code == unscoped_cross.status_code == 404
    assert cross.content == missing.content == unscoped_cross.content
    assert b"999" not in cross.content
```

The reuse-detection test is a single sequence (lines 478-492):

```python
@pytest.mark.asyncio
async def test_refresh_rotates_and_reuse_revokes_the_whole_family() -> None:
    env = make_env()
    key = DPoPKey()
    first = await login(env, key)
    second = (await refresh(env, first["refresh_token"], key)).json()
    assert second["refresh_token"] != first["refresh_token"]
    assert (await call(env, second, key, "/invoices")).status_code == 200
    replay = await refresh(env, first["refresh_token"], key)
    assert replay.json()["error_description"].startswith("refresh token reuse detected")
    newest = await refresh(env, second["refresh_token"], key)
    assert newest.json()["error"] == "invalid_grant"
    dead = await call(env, second, key, "/invoices")
    assert dead.status_code == 401
    assert "grant revoked" in www(dead)
```

Test command and result, captured: from `labs/`, `uv run --frozen pytest tests/f26_capstone_projects/test_project_4_zero_trust_oauth_2_1_dpop_and_tenant_isolated_resource_server.py -q`, CPython 3.14.6, macOS (`Darwin 27.3.0`, arm64):

```text
........................................................................ [ 83%]
..............                                                           [100%]
86 passed in 0.47s
```

An end-to-end transcript through the real ASGI app, captured by the reviewer on 2026-11-29 from two throwaway scripts (clock frozen at 1700000000; `gid` and `jti` elided): the first nine lines from a world with resource-server nonces enabled (the downgrade line from a second world built with `accept_bearer=True`), and the last four from a world without nonces:

```text
redirect keys: ['code', 'iss', 'state'] iss= https://as.example.com code_len= 43
token status 200 {'cache-control': 'no-store', 'pragma': 'no-cache', 'content-type': 'application/json'}
token body keys ['access_token', 'expires_in', 'refresh_token', 'scope', 'token_type'] token_type DPoP expires_in 300 scope invoices:read invoices:write
at header {'alg': 'ES256', 'kid': 'as-key-1', 'typ': 'at+jwt'}
at claims {'iss': 'https://as.example.com', 'sub': 'alice', 'aud': 'https://api.example.com', 'exp': 1700000300, 'iat': 1700000000, 'jti': '<jti>', 'client_id': 'spa', 'scope': 'invoices:read invoices:write', 'tenant_id': 'acme', 'gid': '<gid>', 'cnf': {'jkt': 'IYg1cxYlidPvTvM-C4klYeAmBwmcgl7oMjFS6LIj0SQ'}}
RS no nonce: 401 DPoP error="use_dpop_nonce", error_description="nonce required", algs="ES256" DPoP-Nonce AAAAAGVT... 32 {'error': 'use_dpop_nonce', 'error_description': 'nonce required'}
RS with nonce: 200 {'items': []}
RS replay same proof: 401 DPoP error="invalid_dpop_proof", error_description="jti already used", algs="ES256" {'error': 'invalid_dpop_proof', 'error_description': 'jti already used'}
RS bearer downgrade: 401 Bearer error="invalid_token", error_description="DPoP-bound token sent as Bearer", DPoP algs="ES256"
cross-tenant: 404 b'{"error":"not_found"}'
refresh 1: 200
refresh reuse: 400 {'error': 'invalid_grant', 'error_description': 'refresh token reuse detected; grant revoked'}
newest AT after revoke: 401 DPoP error="invalid_token", error_description="grant revoked", algs="ES256"
```

Read the transcript as the mental-model diagram executed: the nonce round trip costs one extra request, the replayed proof is refused, the downgrade to `Bearer` is refused with both challenges offered, the foreign tenant sees an empty `404`, and the second use of the first refresh token destroys the newer access token.
Mutation testing (removing each check and confirming the matching test fails) was not run by the drafter or the reviewer, because the user paused lab checks on 2026-11-11; the tests are written so that each named behavior has an assertion that depends on it, but that is a design claim, not a measured one.
The review did find, by reading, that the replay-window test stepped over the one boundary second where a replay was accepted; the code and the test were fixed (see the replay-cache bullet in How it works).

## Pitfalls

> [!warning] Algorithm confusion in a JWT library
> Trigger: verification code lets the token's own `alg` header pick the algorithm, or accepts a symmetric algorithm for a key that is public.
> Symptom: an attacker signs a token with `HS256` using the server's public key as the HMAC secret, or sends `alg: none`, and the server accepts it.
> Real record: CVE-2015-9235 in the `jsonwebtoken` Node module before 4.2.2 let an attacker bypass verification by sending an `HS*` token for an `RS`/`ES` key (NVD); CVE-2022-29217 records that in PyJWT an attacker who submits the token can choose the signing algorithm when the application passes `jwt.algorithms.get_default_algorithms()`, fixed in 2.4.0, with the workaround being to always list the accepted algorithms explicitly (NVD).
> Fix: pass one fixed algorithm, as `ResourceServer._validate_jwt` and `DPoPVerifier.verify` do, and test `none` and `HS256` with the public key as secret (`test_alg_none_and_hs256_public_key_confusion_are_rejected`).

> [!warning] Revoking on any replayed code
> Trigger: the token endpoint revokes tokens whenever a used code is presented again, before checking `code_verifier` or the DPoP key.
> Symptom: an attacker who obtains only the code (from a log or a referrer) submits it first with a junk verifier and thereby revokes the real user's tokens.
> Source: draft-ietf-oauth-v2-1-17 Section 7.5.3 says the server SHOULD NOT revoke on a replay with invalid parameters for exactly this reason.
> Fix: run the possession checks first, as `_redeem_code` does, and test both orders.

> [!warning] Replay cache shorter than the acceptance window, or not shared
> Trigger: `jti` lifetime shorter than `max_age + future_skew`, a per-process dict behind several replicas, or a cache that evicts live entries when full.
> Symptom: a captured proof works again after the entry expires, on another replica, or under load.
> Source: RFC 9449 Section 11.1 says a single-use check "may not always be feasible in practice, e.g., when multiple servers behind a single endpoint have no shared state", and then calls server-provided nonces "an effective means for further reducing the chances for successful DPoP proof replay".
> Fix: derive the entry lifetime from the window, share the store (or accept replay inside the nonce lifetime on purpose and document it), and fail closed when full (`test_replay_cache_fails_closed_when_full_and_recovers_after_ttl`).

> [!warning] `htu` taken from the incoming request behind a proxy
> Trigger: the resource server compares `htu` with the URL it reconstructs from `Host` and the connection scheme.
> Symptom: every request returns `invalid_dpop_proof` after the first TLS-terminating load balancer is added, and the "fix" is to loosen the comparison, which weakens the binding to the request target.
> Design pitfall derived from RFC 9449 Section 4.3, not from a cited incident.
> Fix: configure the public base URL, as `RSConfig.public_base_url` does.

> [!warning] Accepting a bound token as a bearer token
> Trigger: a server that supports both schemes decides by the `Authorization` scheme word alone.
> Symptom: DPoP binding is bypassed by dropping the proof and sending `Authorization: Bearer <token>`.
> Source: RFC 9449 Section 7.2 requires a resource server that supports both schemes to reject a DPoP-bound token received as a bearer token.
> Fix: read `cnf.jkt` and refuse (`test_bound_token_sent_as_bearer_is_a_downgrade_and_is_refused`).

> [!warning] Rotation without a delivery story
> Trigger: rotation enabled for a mobile or flaky-network client with no sender constraint and no grace policy.
> Symptom: a lost refresh response leaves the client with an already-used token, the next refresh looks like reuse, and the user is signed out.
> Source: draft-ietf-oauth-v2-1-17 Section 4.3.3 describes this failure and recommends sender-constrained refresh tokens as the alternative.
> Fix: bind refresh tokens to a DPoP key where possible, make reuse revocation observable in logs and metrics, and decide a grace window deliberately.

> [!warning] Tokens in the query string
> Trigger: a client or middleware sends `?access_token=...`.
> Symptom: tokens land in access logs, referrers, and browser history.
> Source: draft-ietf-oauth-v2-1-17 Section 5.1 says clients MUST NOT send the token in a URI query parameter and resource servers MUST ignore it.
> Fix: read the token from `Authorization` only; the lab's test sends the token in the query and gets a `401` with no `error` attribute, because the request carried no recognized credentials.

> [!warning] Object ID trusted from the URL or body
> Trigger: a handler uses the `tenant_id` or object ID from the request to select rows.
> Symptom: changing an ID in the path or body reads or writes another tenant's data; OWASP calls this BOLA, API1:2023, and notes it is widespread.
> Fix: derive the tenant from the verified token, make the store unable to query without it, and return identical `404` bodies for foreign and missing objects.

## Security and robustness

Threat model, attacker capability to control to the test that fails without it:

| Attacker holds | Defense | Test |
|---|---|---|
| Authorization code only | S256 PKCE verifier, `dpop_jkt`, single use | `test_wrong_verifier_fails_without_burning_the_code`, `test_dpop_jkt_binds_the_code_to_one_key` |
| Code and verifier (injection) | second valid redemption revokes the grant | `test_second_valid_redemption_revokes_every_token_from_the_code` |
| Refresh token only | key binding returns `invalid_dpop_proof` without revoking | `test_refresh_token_is_bound_to_the_key_and_a_foreign_key_does_not_revoke` |
| Refresh token and key | rotation reuse detection | `test_refresh_rotates_and_reuse_revokes_the_whole_family` |
| Access token only | `cnf.jkt` needs a proof from the bound key | `test_token_bound_to_one_key_rejects_a_valid_proof_from_another_key` |
| Access token and one captured proof | `jti` single use, 60 s window, `htm`, `htu`, `ath` | `test_same_proof_twice_is_a_replay`, `test_proof_bound_to_another_method_or_target_is_rejected` |
| Ability to forge a token | fixed `ES256`, `typ`, `aud`, `iss`, `kid`, `exp` | `test_access_token_validation_rejects_each_defect` |
| A valid token for tenant A | tenant from the token, scoped store, uniform `404` | `test_cross_tenant_read_is_a_404_identical_to_a_missing_object` |
| Code running in the client (XSS) | not defended | RFC 9449 Section 11.4: with untrusted code in the client context DPoP "is no longer guaranteed"; a non-exportable key stops exfiltration, not use |

Input validation edge cases covered: repeated form parameters, a non-form content type, over-long verifiers and proofs, a verifier outside the ABNF whose hash matches the stored challenge (the ABNF check must reject it independently, `test_token_rejects_verifier_outside_rfc_7636_abnf_even_if_its_hash_matches`), a request with two `Authorization` headers (`400`), unknown schemes (`401` with no error information), a numeric-string `exp`, an empty `tenant_id`, a `jwk` with private members, and a `nonce` that is garbage rather than expired.

Information disclosure: error descriptions are fixed strings and never echo attacker input, because `WWW-Authenticate` auth-param values are restricted to a narrow character set (draft-ietf-oauth-v2-1-17 Section 5.3.1), and echoing a header value would be a header-injection vector.
Token-bearing responses carry `Cache-Control: no-store` and `Pragma: no-cache` (RFC 6749 Section 5.1), and RFC 9449 Section 8.2 asks that responses carrying `DPoP-Nonce` be uncacheable.
RFC 9449 Sections 7.1 and 8 note that browser clients can read `WWW-Authenticate` and `DPoP-Nonce` respectively cross-origin only if the server lists them in `Access-Control-Expose-Headers`; the lab does not set CORS and RFC 9700 Section 2.6 says CORS MUST NOT be supported at the authorization endpoint.

Defense in depth: PKCE protects the code leg, DPoP the token legs, short lifetimes and `gid` revocation bound the damage window, strict JWT validation protects against forged tokens, and the scoped store bounds a logic bug.
Remaining gaps, stated plainly: no client authentication, no inactivity expiry, an in-memory single-process store (no atomic compare-and-set across processes, which a real store needs for the code and refresh `used` flags), no RFC 9207 `iss` check on the client side, and no PAR.

OWASP API Security 2023 mapping: API1 is the tenant guard; broken authentication is the PKCE, DPoP, and JWT validation stack; function-level authorization is the scope gate (see [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]]).

## The principal's view

The decision is not "implement OAuth 2.1" but where to spend custom code.
Authorization-server logic (code and refresh state machines, key rotation, consent, client registry) is large, security-critical, and available from certified products, so a staff engineer buys or runs one and keeps the thin, high-leverage half in house: resource-server validation, the DPoP verifier, and the tenant guard, which are small, depend on your data model, and are exactly what this lab builds.
A custom AS is justified only when a compliance or multi-tenant issuance rule cannot be expressed in a product.

DPoP versus the alternatives is an organizational trade-off, not a purity contest:

- DPoP gives sender-constraint to public clients that cannot do mTLS (browsers, mobile) at the cost of a replay store, an optional nonce round trip (RFC 9449 Section 8.2 says each new nonce costs a round trip), and client key management; it does not stop XSS (Section 11.4).
- mTLS binding (RFC 8705) ties the token to the TLS connection, and TLS-based mechanisms give message integrity and replay protection that DPoP deliberately does not (RFC 9449 Section 11 introduction), so it fits traffic where you control TLS termination, such as service-to-service calls; RFC 9700 Section 2.5 RECOMMENDS asymmetric client authentication (mTLS or `private_key_jwt`) over shared secrets.
- For browser applications the draft itself lists a backend-for-frontend, a token-mediating backend, and a browser-resident OAuth client "in decreasing order of security" (draft-17 Section 9, describing Sections 9.1 to 9.3); if you can keep tokens out of JavaScript entirely, do that and skip DPoP there (see [[OAuth-2-0-for-Browser-Based-Applications-BFF-and-Cookies-RFC-10017]]).
- Short-lived bearer tokens plus rotation and a deny-list is a lower-cost option that satisfies the RFC 9700 refresh-token rule for a first-party mobile app; choosing DPoP instead when tokens cross organizational boundaries or the data is regulated is this note's judgment, not a requirement of the RFCs.

Statefulness is the lever.
Every feature that makes a stolen credential less useful (single-use codes, rotation, `jti` replay, `gid` revocation, nonces) adds state on a hot path, so the architecture question is which store holds it, what its consistency guarantee is (compare-and-set, not read-then-write), and what happens when it is down (the lab fails closed on the replay cache).
Multi-tenancy adds a second axis: put the tenant guard in the type of the data-access layer, back it with database row-level security, and treat gateway-only checks as a convenience.

Choose a different design when: the API is single-tenant (drop the tenant claim, keep the rest), the caller is a server (use client credentials with mTLS), or a gateway already terminates identity and the backend trusts a signed internal header (accept that DPoP then terminates at the gateway and that the internal hop needs its own protection, see [[API-Authentication-Architecture-Edge-Verification-vs-Zero-Trust-Propagation]]).
Keep an eye on the standard itself: the OAuth 2.1 document is still draft-17 and expires 4 May 2027 as fetched (as of 2026-11), so pin the behaviors you rely on to RFC 9700 and RFC 9449, which are published.

## Interview questions

> [!question] L5: Why does the authorization server require S256 and reject `plain`?
>
> > [!success]- Answer
> > With `plain` the `code_verifier` equals the `code_challenge`, so anyone who can read the authorization request learns the verifier and can redeem a stolen code.
> > `S256` sends only a SHA-256 hash, which reveals nothing about a 256-bit verifier (RFC 9700 Section 2.1.1: S256 is the only method that does not expose the verifier).
> > RFC 7636 Section 7.2 also forbids a client from falling back to `plain` after `S256` fails, and draft-17 removes `plain`.
> >
> > Follow-up: What is a PKCE downgrade attack, and which server behavior makes it impossible here?

> [!question] L5: What does `cnf.jkt` contain and why is `ath` also needed?
>
> > [!success]- Answer
> > `cnf.jkt` is the base64url SHA-256 JWK thumbprint of the client's public key, computed over `crv`, `kty`, `x`, `y` in order (RFC 7638 Section 3.2, RFC 9449 Section 6.1).
> > It binds the token to a key: the resource server checks the key in the proof against it.
> > `ath` is the hash of the access token inside the signed proof, so a proof captured for one token cannot be attached to another token that the same key also holds (RFC 9449 Section 7).
> >
> > Follow-up: Does `ath` stop replay of a captured proof with the same token?

> [!question] L6: Predict the output: the client logs in and gets `RT1`, refreshes with `RT1` and gets `RT2` and `AT2`, then sends `RT1` again, then `RT2`, then calls the API with `AT2`; what are the three results?
>
> > [!success]- Answer
> > The replay of `RT1` returns `400` with `error` of `invalid_grant` and the description `refresh token reuse detected; grant revoked`.
> > The use of `RT2` then returns `400` `invalid_grant` too, because the whole grant was revoked, not just `RT1`.
> > The call with `AT2` returns `401` with `WWW-Authenticate: DPoP error="invalid_token", error_description="grant revoked", algs="ES256"`, even though `AT2` has not expired, because the resource server checks the grant id (`test_refresh_rotates_and_reuse_revokes_the_whole_family` and the captured transcript).
> >
> > Follow-up: What changes if the second `RT1` request is sent with a different DPoP key?

> [!question] L6: Debug this API: an attacker who stole only an authorization code keeps getting legitimate users logged out, and the token endpoint revokes the grant whenever it sees a code a second time; what is wrong and how do you fix it?
>
> > [!success]- Answer
> > The endpoint reacts destructively before verifying possession, so a replay with a junk `code_verifier` is enough to trigger revocation.
> > Draft-17 Section 7.5.3 says to revoke only when the replayed request is otherwise valid, including the verifier and client authentication.
> > Move the PKCE and DPoP-key checks ahead of the used-code branch and keep a wrong verifier from consuming the code, which is the order of `_redeem_code` and the reason for `test_replay_with_wrong_verifier_must_not_revoke_the_legitimate_grant`.
> >
> > Follow-up: Why is the same ordering needed on the refresh path?

> [!question] L6: Debug this API: after deploying the resource server on three replicas, a captured DPoP proof can be replayed successfully every few attempts; why?
>
> > [!success]- Answer
> > Each replica has its own in-memory `jti` cache, so a proof seen by replica A is fresh to replica B and C.
> > RFC 9449 Section 11.1 names exactly this case ("multiple servers behind a single endpoint have no shared state") as the reason single-use enforcement may be infeasible.
> > Fix it with a shared store with atomic set-if-absent and a TTL equal to the `iat` window, or route by key, or require server-provided nonces so the replay window is bounded by the nonce lifetime and document the residual risk.
> >
> > Follow-up: What should the server do when that shared store is unavailable?

> [!question] L6: A token's `aud` is correct and its signature verifies, but your resource server returns `401`. List the other checks that can fail.
>
> > [!success]- Answer
> > `typ` must be `at+jwt` (or `application/at+jwt`), so an ID token with the same issuer fails (RFC 9068 Section 4; RFC 8725 Section 3.11).
> > `alg` must be the single allowed algorithm and `kid` the configured key, `iss` must match exactly, and `exp` must be in the future.
> > The required claims `sub`, `client_id`, `jti`, `iat` and the lab's `tenant_id`, `scope`, `gid` must be present and non-empty, and the grant must still be active.
> > For a bound token the scheme must be `DPoP` with a valid proof whose key thumbprint equals `cnf.jkt`.
> >
> > Follow-up: Why does the lab disable PyJWT's own `exp` check?

> [!question] L7+: How do you make BOLA structurally hard in a multi-tenant API, and why is comparing the token's user ID with the path ID not enough?
>
> > [!success]- Answer
> > Take the tenant only from a signed claim, key the data-access layer by tenant so an unscoped query cannot be written, and back it with row-level security in the database.
> > Return identical `404` responses for foreign and missing objects so the API is not an existence oracle.
> > OWASP says comparing the session user with the ID parameter solves only a small subset of cases, because the violation is at the object level, and it also happens with IDs in query strings, headers, and bodies.
> > The lab's store has no method that accepts an object ID without a tenant, and its test asserts byte-identical foreign and missing responses.
> >
> > Follow-up: Where does intra-tenant ownership checking belong, and what do you do about list endpoints?

> [!question] L7+: You must choose between DPoP, mTLS binding, and short-lived bearer tokens with rotation for a new public API used by mobile apps and partner servers; what do you decide and what does each cost?
>
> > [!success]- Answer
> > Partner servers: mTLS (RFC 8705) or `private_key_jwt` client authentication, which RFC 9700 Section 2.5 recommends, and which avoids a proof replay store when you control TLS termination.
> > Mobile apps: DPoP with refresh tokens bound to the key, because they cannot do client certificates easily and RFC 9700 Section 2.2.2 requires binding or rotation for public-client refresh tokens.
> > The cost of DPoP is a replay store, an extra round trip if you use nonces, and client key storage; the cost of bearer plus rotation is a larger theft window and the delivery-failure logouts described in draft-17 Section 4.3.3.
> > Decide per client class and keep the resource server able to accept more than one scheme, with the RFC 9449 Section 7.2 downgrade rule.
> >
> > Follow-up: What metrics tell you the chosen scheme is working or failing in production?

> [!question] L7+: What can DPoP not protect against, and how do you contain that residual risk?
>
> > [!success]- Answer
> > It does not protect the request body or other headers, since only `htm` and `htu` are signed (RFC 9449 Section 11.7), and it does not help if an attacker runs code in the client, who can use the key through the API or pre-compute proofs (Section 11.4).
> > Containment: strict CSP and XSS defense, non-exportable keys, server-provided nonces to stop pre-generated proofs (Section 11.2), short access-token lifetimes, and a backend-for-frontend for the highest-risk browser clients.
> > Without nonces, RFC 9449 Section 11.2 says deployments SHOULD NOT issue long-lived DPoP-constrained access tokens.
> >
> > Follow-up: How would you add request integrity on top of DPoP, and what does it cost?

## Related

Prerequisites: [[Project-3-Stripe-Grade-Versioned-API-and-Multi-Phase-Idempotency-Engine]]

Next: [[Project-5-Transactional-Outbox-and-Signed-Webhook-Delivery-Engine-with-OpenTelemetry]]

See also: [[API-Authentication-and-Authorization]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/07-Auth-and-Security]], [[Sender-Constrained-Tokens-DPoP-RFC-9449-and-mTLS-Binding-RFC-8705]], [[Refresh-Token-Rotation-Reuse-Detection-and-Token-Revocation-Architectures]], [[OAuth-2-0-to-OAuth-2-1-and-RFC-9700-Security-BCP]], [[JWT-Cryptographic-Pitfalls-and-RFC-8725-Best-Current-Practices]], [[JWT-JWS-JWK-Structure-and-RFC-9068-Access-Token-Profile]], [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]], [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]], [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]], [[Project-1-Minimal-ASGI-3-0-Server-and-Router-from-Asyncio-Sockets-and-H11]], [[Project-2-Google-AIP-Compliant-Resource-API-with-Cursors-Filtering-ETags-and-RFC-9457]]

- Lab: `labs/tests/f26_capstone_projects/test_project_4_zero_trust_oauth_2_1_dpop_and_tenant_isolated_resource_server.py`

## Further reading

- RFC 9449 (OAuth 2.0 Demonstrating Proof of Possession): the whole protocol, and Section 11 for every attack the lab tests.
- RFC 9700 (OAuth 2.0 Security Best Current Practice): Sections 2.1.1, 2.2, 4.8, and 4.14.2 are the PKCE, sender-constraint, downgrade, and rotation rules.
- draft-ietf-oauth-v2-1-17: Sections 4.1.3, 4.3, 5.1, 7.5.3, and 10 for the consolidated requirements and the code-reuse and rotation details.
- RFC 7636 (PKCE): the verifier ABNF, the S256 transform, and the Appendix B test vector.
- RFC 7638 (JWK Thumbprint): why only required members are hashed and in what order.
- RFC 8725 (JWT Best Current Practices) and RFC 9068 (JWT Profile for Access Tokens): the algorithm, `typ`, `aud`, and `iss` rules the resource server enforces.
- RFC 6749 Sections 3.2, 4.1.2.1, and 5.1: parameter handling, error redirection rules, and token response caching headers.
- RFC 9110 Section 11: authentication framework, `WWW-Authenticate`, and `Authorization` syntax.
- RFC 9110 Section 5.3, RFC 9113 Section 8.2, and RFC 9114 Section 4.2: field order and lower-case field names, which is all the DPoP transport needs from HTTP/2 and HTTP/3.
- ASGI HTTP connection scope specification: the `headers` contract (duplicates preserved, pseudo-headers removed, `:authority` mapped to `host`) that every ASGI server must honor.
- OWASP API Security Top 10 2023, API1: the definition and examples of broken object level authorization.
- NVD records CVE-2015-9235 and CVE-2022-29217: primary records of JWT algorithm-confusion bugs.
