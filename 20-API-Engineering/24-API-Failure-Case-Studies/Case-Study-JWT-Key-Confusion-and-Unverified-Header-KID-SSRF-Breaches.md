---
type: case-study
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc8725.html"
  - "https://www.rfc-editor.org/rfc/rfc7515.html"
  - "https://www.rfc-editor.org/rfc/rfc7519.html"
  - "https://www.rfc-editor.org/rfc/rfc7518.html"
  - "https://www.rfc-editor.org/rfc/rfc9068.html"
  - "https://raw.githubusercontent.com/jpadilla/pyjwt/2.15.1/jwt/api_jwt.py"
  - "https://raw.githubusercontent.com/jpadilla/pyjwt/2.15.1/jwt/algorithms.py"
  - "https://raw.githubusercontent.com/lepture/joserfc/1.8.0/src/joserfc/_rfc7515/registry.py"
  - "https://raw.githubusercontent.com/lepture/joserfc/1.8.0/src/joserfc/_rfc7515/model.py"
  - "https://nvd.nist.gov/vuln/detail/CVE-2015-9235"
  - "https://nvd.nist.gov/vuln/detail/CVE-2016-5431"
  - "https://nvd.nist.gov/vuln/detail/CVE-2018-0114"
  - "https://auth0.com/blog/critical-vulnerabilities-in-json-web-token-libraries/"
  - "https://www.rfc-editor.org/rfc/rfc8417.html"
  - "https://cveawg.mitre.org/api/cve/CVE-2015-9235"
  - "https://cveawg.mitre.org/api/cve/CVE-2016-5431"
  - "https://cveawg.mitre.org/api/cve/CVE-2018-0114"
  - "https://raw.githubusercontent.com/jpadilla/pyjwt/2.15.1/jwt/api_jws.py"
  - "https://raw.githubusercontent.com/jpadilla/pyjwt/2.15.1/jwt/utils.py"
  - "https://raw.githubusercontent.com/lepture/joserfc/1.8.0/src/joserfc/_rfc7518/jws_algs.py"
  - "https://raw.githubusercontent.com/authlib/authlib/v1.9.5/authlib/jose/rfc7518/oct_key.py"
  - "https://raw.githubusercontent.com/authlib/authlib/v1.9.5/authlib/jose/rfc7515/jws.py"
  - "https://raw.githubusercontent.com/python-hyper/h11/v0.16.0/h11/_connection.py"
  - "https://raw.githubusercontent.com/pgjones/hypercorn/0.18.0/src/hypercorn/config.py"
  - "https://raw.githubusercontent.com/Kludex/uvicorn/0.54.0/uvicorn/protocols/http/h11_impl.py"
  - "https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/configuring-instance-metadata-service.html"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://raw.githubusercontent.com/emmett-framework/granian/v2.8.7/granian/http.py"
  - "https://raw.githubusercontent.com/python-hyper/h2/v4.4.1/src/h2/connection.py"
  - "https://raw.githubusercontent.com/aiortc/aioquic/1.7.2/src/aioquic/h3/connection.py"
  - "https://raw.githubusercontent.com/Kludex/uvicorn/0.54.0/uvicorn/protocols/http/httptools_impl.py"
  - "https://raw.githubusercontent.com/pgjones/hypercorn/0.18.0/src/hypercorn/protocol/h2.py"
---

# Case Study: Authentication Bypass via RS256-to-HS256 Key Confusion, alg: none, and Unvalidated jku / kid Header Exploits (RFC 8725)

> [!summary] Claim
> A JWT verifier that delegates algorithm choice or key retrieval to untrusted header parameters (`alg`, `kid`, `jku`, `typ`) allows attackers to forge administrative signatures via RS256-to-HS256 key confusion, bypass cryptographic checks via `alg: none`, read arbitrary server files via `kid` directory traversal, and trigger internal network SSRF; RFC 8725 practices (caller-specified algorithm allowlists, one algorithm per key, validated `kid` and allowlisted `jku`, explicit typing), plus the TLS rule for `jku` in RFC 7515 and address filtering that neither RFC requires, close these vectors.

Part of [API Failure Case Studies](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: A JSON Web Signature (JWS) transmits its cryptographic metadata in an unauthenticated JSON header, and naive decoders that inspect `alg`, `kid`, or `jku` prior to signature verification allow untrusted callers to switch cryptographic algorithms, supply arbitrary HMAC keys, or redirect key retrieval (`RFC 7515 Section 4.1`, `RFC 8725 Section 2.1`).
- Contract rule: Always enforce caller-defined algorithm allowlists and use each key with exactly one algorithm (`RFC 8725 Section 3.1`), refuse `none` unless the caller asked for it (`RFC 8725 Section 3.2`), validate or sanitize `kid` before any lookup and match `jku` against an allowlist with no cookies sent (`RFC 8725 Section 3.10`), fetch `jku` only over TLS (`RFC 7515 Section 4.1.2`), block non-global IP literals as extra defense in depth, and check the explicit `typ` header parameter (`RFC 8725 Section 3.11`, `RFC 9068 Section 4`).
- Trap: Relying on generic multi-algorithm decode methods (such as passing `algorithms=["RS256", "HS256"]` or trusting `jwt.get_unverified_header(token)["alg"]`) exposes asymmetric public keys to symmetric HMAC verification, where the public certificate PEM bytes are treated as the shared secret (`RFC 8725 Section 2.1`, `CVE-2015-9235`).
- Portability fact: Modern libraries vary in their baseline defenses; `PyJWT 2.15.1` explicitly detects PEM, SSH, and DER keys (and JWK-shaped JSON) inside `HMACAlgorithm.prepare_key` to reject key confusion even when misconfigured, while `joserfc 1.8.0` enforces strict key-type checking via `JWSAlgModel.check_key` (`oct` versus `RSA`), but legacy libraries remain vulnerable unless pinned to strict single-algorithm handlers.
- When not to use it: Never use dynamic header-driven JWT validation in service-to-service or zero-trust API architectures; if clients only present symmetric or asymmetric credentials, configure an explicit static verifier per endpoint, or terminate external tokens into opaque reference tokens at the API gateway before internal dispatch.

## Mental model

```mermaid
flowchart TD
    Client["Untrusted HTTP Client<br/>(Forged JWT)"] -->|"Bearer {header}.{payload}.{sig}"| Gateway["API Gateway / Resource Server"]
    Gateway --> Parse["Parse Unverified JWS Header<br/>(Base64URL Decode)"]
    
    Parse --> CheckAlg{"Verification Strategy<br/>RFC 8725 Compliant?"}
    
    CheckAlg -->|"NO: Dynamic Trust<br/>(Vulnerable)"| VulnBranch["Inspect header['alg'],<br/>header['kid'], header['jku']"]
    VulnBranch --> V1["alg == 'none'<br/>Skip Signature Check"] --> Bypass1["Auth Bypass: Forged Admin Claims"]
    VulnBranch --> V2["alg == 'HS256' with RSA Public Key<br/>Key Confusion Exploit"] --> Bypass2["Auth Bypass: HMAC Signed via Public PEM"]
    VulnBranch --> V3["kid == '../../etc/passwd'<br/>Path Traversal"] --> Bypass3["Auth Bypass: Sign with Known File Bytes"]
    VulnBranch --> V4["jku == 'http://169.254.169.254/...'<br/>Unvalidated Fetch"] --> Bypass4["SSRF: Cloud Metadata Leak / Rogue JWKS"]
    
    CheckAlg -->|"YES: Strict RFC 8725<br/>(Hardened)"| StrictBranch["Enforce Caller Allowlist & Bindings"]
    StrictBranch --> S1["Reject 'none' & Enforce Allowed Algs<br/>(RFC 8725 Sections 3.1, 3.2)"]
    StrictBranch --> S2["Enforce Key-Type Binding (oct vs RSA)<br/>(RFC 8725 Section 3.1)"]
    StrictBranch --> S3["Strict Regex & is_relative_to(base_dir)<br/>(RFC 8725 Section 3.10)"]
    StrictBranch --> S4["Validate HTTPS, Block Non-Global IPs, Check Domain<br/>(RFC 7515 Section 4.1.2, RFC 8725 Section 3.10)"]
    StrictBranch --> S5["Verify Explicit typ: at+jwt<br/>(RFC 8725 Section 3.11, RFC 9068 Section 4)"]
    
    StrictBranch --> ValidSig{"Valid Cryptographic<br/>Signature?"}
    ValidSig -->|"Yes"| Authorized["200 OK: Authorized Context"]
    ValidSig -->|"No"| Denied["401 Unauthorized: Signature Mismatch"]
```

The diagram contrasts naive dynamic header inspection with strict RFC 8725 verification.
An incoming request delivers a three-part compact serialization token whose protected header is parsed prior to cryptographic validation.
Under the vulnerable path, the server extracts `alg`, `kid`, or `jku` directly from the unverified header, allowing an attacker to bypass authentication via `alg: none`, sign tokens using the public key as an HMAC secret under RS256-to-HS256 key confusion, traverse the filesystem via unsanitized `kid` parameters, or trigger internal SSRF via untrusted `jku` endpoints.
Under the hardened RFC 8725 path, the verifier enforces caller-defined algorithm allowlists, binds the expected algorithm strictly to the cryptographic key type, sanitizes key identifiers against directory escapes, restricts JWKS URLs to trusted HTTPS domains while blocking non-global IP addresses, and checks explicit token typing (`typ`) before verifying the signature.

## How it works

### Phase 1: JWS Compact Serialization and the Header Trust Paradox

A JSON Web Token (JWT) secured with a digital signature or message authentication code is serialized according to the JSON Web Signature (JWS) Compact Serialization specification `(RFC 7515 Section 3.1)`.
The token consists of three distinct base64url-encoded segments joined by period (`.`) separators:

```text
BASE64URL(UTF8(JWS Protected Header)) || '.' || BASE64URL(JWS Payload) || '.' || BASE64URL(JWS Signature)
```

The protected header is a JSON dictionary containing parameters that dictate how the signature must be interpreted.
Key parameters defined in `RFC 7515 Section 4.1` include:
- `alg`: The cryptographic algorithm used to secure the JWS `(RFC 7515 Section 4.1.1)`.
- `jku`: A URI pointing to a JSON-encoded set of public keys (JWK Set) `(RFC 7515 Section 4.1.2)`.
- `jwk`: An embedded JSON Web Key representing the public key directly `(RFC 7515 Section 4.1.3)`.
- `kid`: A key identifier hint used to locate the appropriate key in a database or key ring `(RFC 7515 Section 4.1.4)`.
- `typ`: The type of the token, facilitating explicit domain separation `(RFC 7515 Section 4.1.9)`.

The fundamental security paradox of JOSE architecture is that the header parameters are themselves transmitted over the wire unauthenticated until the signature is successfully verified.
When an application or library parses the header to determine which algorithm or key to use, it operates on untrusted input supplied entirely by the adversary.
If the verification logic blindly uses the parsed header parameters to drive cryptographic routines, the attacker dictates the rules of verification.

### Phase 2: Vulnerability Mechanics

#### 1. The alg: none Unsecured Token Bypass

`RFC 7519 Section 6` specifies "Unsecured JWTs" for use cases "in which the JWT content is secured by a means other than a signature and/or encryption contained within the JWT (such as a signature on a data structure containing the JWT)"; the `none` algorithm itself is defined in `RFC 7518 Section 3.6`.
An unsecured JWT declares `"alg": "none"` in its header and contains an empty string as its third segment:

```text
eyJhbGciOiJub25lIiwidHlwIjoiSldUIn0.eyJzdWIiOiJhZG1pbiIsInJvbGUiOiJzdXBlcnVzZXIifQ.
```

In early implementations (documented by Tim McLean in 2015 and listed as the first attack in `RFC 8725 Section 2.1`), libraries inspected `header["alg"]` and executed a conditional switch.
When `alg == "none"`, the code returned the decoded payload immediately without evaluating any cryptographic operation.
An attacker capable of intercepting or crafting a JWT simply modified the payload (for example, setting `"sub": "admin"` or `"role": "superuser"`), set `"alg": "none"`, stripped the signature, and submitted the token to achieve full authentication bypass.
`RFC 8725 Section 3.1` states that libraries MUST enable callers to specify a supported set of algorithms and MUST NOT use any other algorithms.
`RFC 8725 Section 3.2` adds that "JWT libraries SHOULD NOT consume JWTs using "none" unless explicitly requested by the caller", and that `none` "should only be used when the JWT is cryptographically protected by other means".

#### 2. Asymmetric-to-Symmetric RS256-to-HS256 Key Confusion

In an asymmetric signing scheme such as RS256 (RSA Signature with SHA-256), the authorization server signs the token using its private key, and resource servers verify the signature using the corresponding RSA public key `(RFC 7518 Section 3.3)`.
Public keys are not secret; they are distributed via OpenID Connect discovery endpoints (such as `/.well-known/jwks.json`) or X.509 certificates.
In a symmetric scheme such as HS256 (HMAC using SHA-256), the exact same shared secret is used for both signing and verification `(RFC 7518 Section 3.2)`.

Key confusion arises when a verification server configured with an RSA public key allows dynamic algorithm selection:
1. The developer configures the verification service with the RSA public key (commonly loaded as a PEM string beginning with `-----BEGIN PUBLIC KEY-----`).
2. The attacker crafts a token containing arbitrary claims, but alters the header to declare `"alg": "HS256"`.
3. The attacker signs the token using HMAC-SHA256, supplying the server's publicly known RSA public key PEM bytes as the HMAC secret key:
   $$\text{Signature} = \text{HMAC-SHA256}(\text{RSA\_Public\_Key\_Bytes}, \text{header\_b64} \mathbin{\Vert} \text{"."} \mathbin{\Vert} \text{payload\_b64})$$
4. The vulnerable server extracts `"alg": "HS256"` from the header.
5. The server passes the configured verification key (which is the RSA public key) to the HMAC verification function.
6. The HMAC routine calculates the message authentication code using the public key bytes as the secret, compares it against the attacker-supplied signature, and finds an exact match.

Because the attacker has full access to the public key, the attacker can forge valid tokens for any user or role.
This vulnerability affected numerous production implementations, including the Node.js `jsonwebtoken` module before 4.2.2 `(CVE-2015-9235)` and the PHP JOSE Library by Gree Inc. before 2.2.1 `(CVE-2016-5431)`; `RFC 8725 Section 2.1` cites McLean and CVE-2015-9235 for this attack.

#### 3. Key Identifier (kid) Directory Traversal and Injection

`RFC 7515 Section 4.1.4` leaves the structure of the `kid` header unspecified, defining it merely as a case-sensitive string.
Many custom implementations use `kid` to locate cryptographic keys on the local filesystem or query them from a relational database:
- Naive filesystem lookup: `key_file = os.path.join(KEYS_DIR, header["kid"])`.
- Naive SQL query: `cursor.execute(f"SELECT secret FROM keys WHERE id = '{header['kid']}'")`.

An attacker can exploit the filesystem pattern via directory traversal by supplying a `kid` such as `"../../../../dev/null"` or targeting a predictable system file with static contents.
If the server reads `/dev/null`, the resulting key material is an empty byte sequence (`b""`), allowing the attacker to sign a forged HS256 token using an empty HMAC key in a hand-rolled verifier.
`PyJWT 2.15.1` refuses that key: `jwt.encode` or `jwt.decode` with `b""` under `HS256` raises `InvalidKeyError: HMAC key must not be empty.` (`PyJWT 2.15.1 jwt/algorithms.py, HMACAlgorithm.prepare_key`, executed in the lab venv), so the practical traversal target is a readable file with predictable non-empty contents, as the lab uses.
Similarly, SQL injection in `kid` allows an attacker to execute union queries (such as `' UNION SELECT 'known-secret' --`), forcing the verifier to validate the signature against a string chosen by the attacker.
`RFC 8725 Section 2.9` classifies lookups driven by token values as indirect attacks on the server, and `RFC 8725 Section 3.10` says applications "should ensure that this does not create SQL or LDAP injection vulnerabilities by validating and/or sanitizing the received value"; the RFC names injection, and path traversal is the filesystem form of the same flaw.

#### 4. Server-Side Request Forgery (SSRF) via jku and x5u

`RFC 7515 Section 4.1.2` defines `jku` as a URI that refers to a set of JSON-encoded public keys, and requires that the `GET` retrieving it "MUST use Transport Layer Security (TLS)" with the server identity validated.
When an application blindly performs an HTTP `GET` request to the URL specified in `header["jku"]`, it introduces two severe vulnerabilities:
1. Arbitrary Key Substitution: The attacker points `jku` to an attacker-controlled server (`https://attacker.com/jwks.json`), signs the token with an attacker-controlled private key, and the verifier fetches the attacker's public key to validate the forged token.
   The same trust error with the embedded `jwk` header (`RFC 7515 Section 4.1.3`) is `CVE-2018-0114`: Cisco `node-jose` before 0.11.0 trusted a public key embedded in the token header, letting an attacker re-sign tokens with their own key.
2. Server-Side Request Forgery (SSRF): The attacker points `jku` to internal infrastructure, such as cloud instance metadata services (`http://169.254.169.254/latest/meta-data/`), internal administration dashboards, or local database ports.

`RFC 8725 Section 3.10` says applications SHOULD protect against SSRF via `jku` and `x5u`, "e.g., by matching the URL to a whitelist of allowed locations and ensuring no cookies are sent in the GET request".
HTTPS comes from `RFC 7515 Section 4.1.2`; rejecting loopback, link-local, and private targets is defense in depth that neither RFC states.

#### 5. Embedded Keys (`jwk`, `x5c`) and Critical Headers (`crit`)

`RFC 7515 Section 4.1.3` defines `jwk` as "the public key that corresponds to the key used to digitally sign the JWS", carried inside the header the attacker controls, and `RFC 7515 Section 4.1.6` does the same for an `x5c` certificate chain.
A verifier that picks the verification key from the token itself trusts the signer to vouch for itself: the attacker generates a key pair, embeds the public half, and the signature verifies.
That is the `CVE-2018-0114` pattern in Cisco `node-jose`; the fix is to resolve the key only from caller configuration or an allowlisted key set, never from the token.
`PyJWT 2.15.1` contains no `jku` fetch and no `jwk` header handling (a search of `jwt/*.py` finds neither name outside the `PyJWK` class), so a caller passing its own `key` is not exposed; the lab test `test_embedded_jwk_header_is_ignored_and_unsupported_crit_is_rejected` asserts that a token signed by an attacker key with its `jwk` embedded fails `RFC8725HardenedVerifier.verify_with_pyjwt` against the trusted key with `Signature verification failed`.
`RFC 7515 Section 4.1.11` makes a `crit` list mean "extensions ... that MUST be understood and processed", and a recipient that does not understand a listed extension MUST treat the JWS as invalid.
`PyJWT 2.15.1 jwt/api_jws.py, PyJWS._validate_crit` supports only `b64` (`_supported_crit = {"b64"}`) and raises `InvalidTokenError("Unsupported critical extension: exp")` for anything else, before it checks the signature; `joserfc 1.8.0 src/joserfc/registry.py, check_crit_header` raises `UnsupportedHeaderError` for a listed header outside its registry.
The lab asserts the PyJWT behavior for a token whose `crit` names `exp`.

#### 6. Cross-JWT Confusion and Missing Explicit Typing

When an organization issues multiple types of JWTs (such as OAuth 2.0 access tokens, OpenID Connect ID tokens, and Security Event Tokens), tokens from one context can be substituted into another `(RFC 8725 Section 2.8)`.
For example, if an ID token containing `"sub": "user_123"` has the same audience or lacks audience restrictions, a malicious client could present it to an API endpoint expecting an access token.
`RFC 8725 Section 3.11` RECOMMENDS explicit typing with the `typ` header parameter for new kinds of JWT, and `RFC 8725 Section 3.12` requires mutually exclusive validation rules when one issuer issues several kinds:
- JWT access tokens MUST include the `application/at+jwt` media type in `typ`, and the value SHOULD be `"at+jwt"` with the `application/` prefix omitted (`RFC 9068 Section 2.1`).
- Security Event Tokens SHOULD use `"typ": "secevent+jwt"` (`RFC 8417 Section 2.3`, `RFC 8725 Section 3.11`).
- Resource servers MUST verify that `typ` is `"at+jwt"` or `"application/at+jwt"` and reject any other value (`RFC 9068 Section 4`).
- Media type names are case insensitive (`RFC 7515 Section 4.1.9`, citing RFC 2045), and the example in `RFC 9068 Section 3` uses `"typ":"at+JWT"`, so an exact string comparison rejects conforming tokens; the lab's `normalize_typ` lowercases the value and strips a leading `application/` before comparing, and `test_explicit_typing_is_case_insensitive_and_accepts_application_prefix` asserts that `at+JWT`, `AT+JWT`, and `application/at+jwt` pass while `JWT`, `secevent+jwt`, `at+jwt+x`, and a missing `typ` fail.

### Phase 3: Library Internals and Defensive Countermeasures

Modern cryptographic libraries implement multi-layered defenses to neutralize these attacks at the API and internal type levels.

#### PyJWT 2.15.1 Defenses

In `PyJWT 2.15.1`, `jwt.decode` requires an explicit `algorithms` parameter `(PyJWT 2.15.1 jwt/api_jwt.py, PyJWT.decode)`; simplified excerpt of the signature, with the deprecated `verify`, `detached_payload`, `audience`, `subject`, `issuer`, `leeway`, and `**kwargs` parameters elided:

```python
def decode(
    self,
    jwt: str | bytes,
    key: AllowedPublicKeys | PyJWK | str | bytes = "",
    algorithms: Sequence[str] | None = None,
    options: Options | None = None,
    ...
) -> dict[str, Any]:
```

If `algorithms` is omitted while signature verification is on, PyJWT raises `DecodeError: It is required that you pass in a value for the "algorithms" argument when calling decode().` unless the key is a `PyJWK`, whose own algorithm is then used (`PyJWT 2.15.1 jwt/api_jws.py, PyJWS.decode_complete`; message captured in the lab venv).
Furthermore, PyJWT implements cryptographic key inspection in `HMACAlgorithm.prepare_key` (`PyJWT 2.15.1 jwt/algorithms.py, HMACAlgorithm.prepare_key`); simplified excerpt, ending where the real method goes on to reject JWK-shaped JSON with `InvalidKeyError("The specified key looks like a JWK and should not be used directly as an HMAC secret. ...")`:

```python
def prepare_key(self, key: str | bytes) -> bytes:
    key_bytes = force_bytes(key)
    if len(key_bytes) == 0:
        raise InvalidKeyError("HMAC key must not be empty.")
    if (
        is_pem_format(key_bytes)
        or is_ssh_key(key_bytes)
        or self._is_der_key(key_bytes)
    ):
        raise InvalidKeyError(
            "The specified key is an asymmetric key or x509 certificate and"
            " should not be used as an HMAC secret."
        )
    return key_bytes
```

Even if a developer misconfigures PyJWT with `algorithms=["RS256", "HS256"]` and passes an RSA public key PEM, `prepare_key` raises `InvalidKeyError`, preventing RS256-to-HS256 key confusion at runtime (the lab asserts this).
`is_pem_format` (`PyJWT 2.15.1 jwt/utils.py, is_pem_format`) needs a `BEGIN` marker followed by a matching `END` marker for one of 16 labels in `_PEMS` (including `PUBLIC KEY`, `RSA PUBLIC KEY`, and `CERTIFICATE`), `is_ssh_key` matches prefixes such as `ssh-rsa` and `ecdsa-sha2-nistp256`, and `_is_der_key` tries `load_der_public_key` and `load_der_x509_certificate`.

#### joserfc 1.8.0 Defenses

In `joserfc 1.8.0`, algorithm registration and key type enforcement are decoupled into strict registry models.
The `JWSRegistry` class verifies whether an algorithm is in the caller's allowed set (`joserfc 1.8.0 src/joserfc/_rfc7515/registry.py, JWSRegistry.get_alg`); simplified excerpt, where the elided tail rejects algorithms outside `recommended` when no allowlist is given, warns on `security_warning`, and returns the algorithm:

```python
def get_alg(self, name: str) -> JWSAlgModel:
    if name not in self.algorithms:
        raise UnsupportedAlgorithmError(f"Algorithm of '{name}' is not supported")
    if self.allowed:
        if name not in self.allowed:
            raise UnsupportedAlgorithmError(f"Algorithm of '{name}' is not allowed")
    ...
```

At the key layer, `JWSAlgModel.check_key` validates that the key object matches the cryptographic algorithm type (`joserfc 1.8.0 src/joserfc/_rfc7515/model.py, JWSAlgModel.check_key`; the body below matches the source):

```python
def check_key(self, key: Any) -> None:
    key.check_use("sig")
    if key.key_type != self.key_type:
        raise InvalidKeyTypeError(f"Algorithm '{self.name}' requires '{self.key_type}' key")
    key.check_alg(self.name)
```

For `HS256`, `self.key_type` is `"oct"` (octet sequence), the class default on `JWSAlgModel` that `HMACAlgorithm` inherits (`joserfc 1.8.0 src/joserfc/_rfc7518/jws_algs.py, HMACAlgorithm`).
If a developer supplies an RSA key (`RSAKey`, whose `key_type` is `"RSA"`), `check_key` immediately raises `InvalidKeyTypeError("Algorithm 'HS256' requires 'oct' key")`, whose string form is `invalid_key_type: Algorithm 'HS256' requires 'oct' key` (asserted in the lab), preventing cross-algorithm key confusion by design.
`joserfc` has no built-in `typ` check; the lab's `verify_with_joserfc` compares `Token.header["typ"]` itself.

## Numbers and limits

The cryptographic and protocol bounds governing JWT security are standardized across RFCs and verified in empirical implementations (as of 2026-11).

| Parameter / Metric | Standard / RFC Limit | Practical Operational Bound | Security Failure Consequence | Source |
|---|---|---|---|---|
| Minimum RSA key size for `RS256` | `>= 2048` bits | `2048` or `4096` bits | `PyJWT 2.15.1` `RSAAlgorithm.check_key_length` flags keys `< 2048` bits with `InsecureKeyLengthWarning`, raising `InvalidKeyError` only when `enforce_minimum_key_length` is set; `cryptography 50.0.2` `rsa.generate_private_key` refuses `key_size < 1024` | `RFC 7518 Section 3.3`, `PyJWT 2.15.1 jwt/algorithms.py`, `cryptography 50.0.2 hazmat/primitives/asymmetric/rsa.py` |
| Minimum HMAC secret length for `HS256` | `>= 256` bits (`32` bytes) | `>= 32` cryptographically random bytes | Keys `< 256` bits violate `RFC 7518 Section 3.2`; vulnerable to offline dictionary brute force; `PyJWT 2.15.1` `HMACAlgorithm.check_key_length` warns below the digest size and rejects an empty key outright | `RFC 7518 Section 3.2`, `RFC 8725 Section 2.2` |
| Minimum HMAC secret length for `HS512` | `>= 512` bits (`64` bytes) | `>= 64` cryptographically random bytes | Secrets shorter than hash output length weaken HMAC security margins | `RFC 7518 Section 3.2` |
| Compact serialization delimiter count | Exactly `2` periods (`.`) | `3` base64url segments | PyJWT raises `DecodeError("Not enough segments")`; the lab's vulnerable verifier raises `ValueError("Malformed token")` | `RFC 7515 Section 3.1`, `PyJWT 2.15.1 jwt/api_jws.py` |
| Maximum default request head size (carries the `Authorization` header) | Unspecified by RFC | `16 * 1024` = `16384` bytes buffered before a complete request head: `h11 0.16.0` `DEFAULT_MAX_INCOMPLETE_EVENT_SIZE`, `Hypercorn 0.18.0` `Config.h11_max_incomplete_size` | Hypercorn answers `431` from h11's `error_status_hint`; Uvicorn's h11 protocol answers `400 Bad Request`; Uvicorn's httptools protocol (`httptools_impl.py`) defines no head-size limit of its own and answers any `httptools.HttpParserError` with `send_400_response`; Granian's `HTTP1Settings.max_buffer_size` defaults to `8192 + 4096 * 100` = `417792` | `h11 0.16.0 h11/_connection.py`, `hypercorn 0.18.0 hypercorn/config.py`, `uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py` and `httptools_impl.py`, `granian 2.8.7 granian/http.py`, `RFC 6585 Section 5` (`431`) |
| HTTP/2 field section limit | `SETTINGS_MAX_HEADER_LIST_SIZE` is advisory, initial value unlimited, sized over uncompressed field lines with `32` octets of overhead per field (`RFC 9113 Section 6.5.2`) | `h2 4.4.1` advertises `DEFAULT_MAX_HEADER_LIST_SIZE = 2**16` = `65536`; `Hypercorn 0.18.0` `h2_max_header_list_size = 2**16`; Granian `HTTP2Settings.max_headers_size = 16 * 1024 * 1024` | Size limits bound the request head only and say nothing about token validity, so they do not replace the verification rules above | `RFC 9113 Section 6.5.2`, `h2 4.4.1 h2/connection.py`, `hypercorn 0.18.0 hypercorn/config.py`, `granian 2.8.7 granian/http.py` |
| HTTP/3 field section limit | `SETTINGS_MAX_FIELD_SECTION_SIZE` default unlimited and advisory (`RFC 9114 Section 7.2.4.1`, `Section 4.2.2`) | `aioquic 1.7.2` defines the setting identifier (`aioquic/h3/connection.py`) and references it nowhere else in the package | No enforced default in `aioquic`; limits come from the deployment | `RFC 9114 Section 4.2.2`, `aioquic 1.7.2 aioquic/h3/connection.py` |
| Base64url encoding overhead | Ratio `4/3` (`~133.3%`) | Constant across all payloads | Unpadded Base64url eliminates `=` padding characters | `RFC 7515 Section 2` |
| `kid` parameter length bound | Unspecified by RFC (`RFC 7515 Section 4.1.4`: "case-sensitive string") | The lab's choice of `64` characters (`^[a-zA-Z0-9_\-]{1,64}$`) | Unbounded strings allow buffer exhaustion or SQL/path injection payloads | `RFC 8725 Section 3.10` (validate or sanitize), lab `safe_resolve_kid_path` (bound) |
| AWS instance metadata IPv4 target | `169.254.169.254` | Block in every egress path that follows token-supplied URLs | SSRF credential extraction from IAM metadata service | AWS EC2 User Guide, instance metadata options (as of 2026-11) |
| AWS IMDSv2 token enforcement | `X-aws-ec2-metadata-token` | Session token from a `PUT` with `X-aws-ec2-metadata-token-ttl-seconds` | Mitigates simple `GET` SSRF, but instances that still allow IMDSv1 remain hazardous | AWS EC2 User Guide, instance metadata options (as of 2026-11) |
| Constant-time comparison complexity | $O(N)$ operations | Time independent of where the first differing byte is | Non-constant comparison (`==`) leaks signature byte timing; `PyJWT 2.15.1` `HMACAlgorithm.verify` uses `hmac.compare_digest` | Python `hmac.compare_digest` docs, `PyJWT 2.15.1 jwt/algorithms.py` |

## Portability

JWT processing behaviors across Python runtime versions, JOSE cryptographic libraries, and server runtimes exhibit specific defense mechanisms and compatibility constraints.
The lab ran only on CPython `3.14.6` (uv, workspace default) on macOS 27.3 arm64 (`uname -r` = `27.3.0`) (as of 2026-11); the lab matrix was paused by the user on 2026-11-11, so the other interpreter legs and the Debian Trixie and Alpine musl legs were not run and are recorded as `Not run` rather than claimed.

| Platform / Library Component | Version / Environment | Algorithm Enforcement | Key Confusion Defense | Type (`typ`) Discrimination | Upstream Specification / Behavioral Note |
|---|---|---|---|---|---|
| CPython 3.12 | `3.12.16` | Not run | Not run | Not run | Matrix paused 2026-11-11; no claim made |
| CPython 3.13 | `3.13.18` | Not run | Not run | Not run | Matrix paused 2026-11-11; no claim made |
| CPython 3.14 | `3.14.6` | `PyJWT` and `joserfc` allowlists asserted | `InvalidKeyError` and `InvalidKeyTypeError` asserted | `normalize_typ` asserted | Default workspace interpreter; `8 passed in 1.00s` (macOS 27.3 arm64); `3.14.10` was not run |
| CPython 3.15 | `3.15.2` | Not run | Not run | Not run | Matrix paused 2026-11-11; no claim made |
| CPython free-threaded | `3.15.2t` | Not run | Not run | Not run | Matrix paused 2026-11-11; no claim made, and nothing is asserted about `cryptography` there |
| `PyJWT` | `2.15.1` | `algorithms` required when verifying, else `DecodeError` | `HMACAlgorithm.prepare_key` rejects PEM, SSH, DER, and JWK-shaped keys with `InvalidKeyError` | None built in; `options["require"]` checks payload claims only (`_validate_required_claims(payload, ...)`), so `typ` needs an application check on `get_unverified_header` | `jwt/algorithms.py`, `jwt/api_jws.py`, `jwt/api_jwt.py` |
| `joserfc` | `1.8.0` | `JWSRegistry.get_alg` against `allowed` | `JWSAlgModel.check_key` enforces `key.key_type == self.key_type` | None built in; caller compares `Token.header["typ"]` | Raises `UnsupportedAlgorithmError` and `InvalidKeyTypeError` |
| `authlib` | `1.9.5` | `JsonWebSignature(algorithms=...)`, enforced in `_prepare_algorithm_key` with `UnsupportedAlgorithmError` | `HMACAlgorithm.prepare_key` -> `OctKey.import_key`, whose `_check_key` rejects `POSSIBLE_UNSAFE_KEYS` markers such as `-----BEGIN ` and `ssh-rsa ` | `JWTAccessTokenClaims.validate` (`authlib/oauth2/rfc9068/claims.py`) raises `InvalidClaimError("typ")` when `typ.lower()` is not `at+jwt` or `application/at+jwt`, but accepts a token with no `typ` at all | `JsonWebSignature.MAX_CONTENT_LENGTH = 256000` caps compact input length |
| `cryptography` | `50.0.2` | Primitive level | Typed key objects; `rsa.generate_private_key` refuses `key_size < 1024` | N/A | Backs PyJWT, joserfc, and authlib key handling |
| `Uvicorn` (h11) | `0.54.0` | Transport agnostic | Transport agnostic | Transport agnostic | Request heads over `16384` bytes (`h11 0.16.0` default) get `400 Bad Request` via `send_400_response` |
| `Uvicorn` (httptools) | `0.54.0` with `httptools 0.9.0` | Transport agnostic | Transport agnostic | Transport agnostic | `data_received` turns `httptools.HttpParserError` into `send_400_response`; the file has no size check |
| `Hypercorn` | `0.18.0` | Transport agnostic | Transport agnostic | Transport agnostic | `h11_max_incomplete_size = 16 * 1024`; overflow answered with h11's `431` hint |
| `Granian` | `2.8.7` | Transport agnostic | Transport agnostic | Transport agnostic | `HTTP1Settings.max_buffer_size = 8192 + 4096 * 100`, option `--http1-buffer-size`; `HTTP2Settings.max_headers_size = 16 * 1024 * 1024`, option `--http2-max-headers-size` |
| HTTP/1.1 | `RFC 9110` | JWT checks run on the `Authorization` value (`Bearer`), identical on every version | Same | Same | Head size is an implementation limit; `431` is defined in `RFC 6585 Section 5` |
| HTTP/2 | `RFC 9113` | Same | Same | Same | Advisory `SETTINGS_MAX_HEADER_LIST_SIZE`, initial value unlimited (`RFC 9113 Section 6.5.2`); `h2 4.4.1` advertises `65536` |
| HTTP/3 over QUIC | `RFC 9114` | Same | Same | Same | Advisory `SETTINGS_MAX_FIELD_SECTION_SIZE`, default unlimited (`RFC 9114 Section 4.2.2`); `aioquic 1.7.2` defines the identifier only |

JWT verification sits above the transport, so none of these server or HTTP version rows changes which token is accepted; they differ only in where an oversized `Authorization` header is refused.
The `Same` cells are an architectural statement, not a measurement: no lab test sends a token over HTTP/2 or HTTP/3.

## Worked example

The executable lab implements both the vulnerable anti-patterns and the hardened RFC 8725 verifier in `[implementation](../labs/src/api_labs/f24_api_failure_case_studies/jwt_key_confusion.py)` and tests all attack vectors in `[test](../labs/tests/f24_api_failure_case_studies/test_case_study_jwt_key_confusion_and_unverified_header_kid_ssrf_breaches.py)`.

### Implementation Excerpt

```python
# [implementation](../labs/src/api_labs/f24_api_failure_case_studies/jwt_key_confusion.py)
# (simplified excerpt showing vulnerable vs RFC 8725 hardened verification)

class VulnerableJwtVerifier:
    """Demonstrates vulnerable JWT verification patterns prior to RFC 8725 compliance."""

    def __init__(
        self,
        key_store_dir: Path | None = None,
        rsa_public_pem: bytes | None = None,
    ) -> None:
        self.key_store_dir = key_store_dir
        self.rsa_public_pem = rsa_public_pem

    def verify_dynamic_algorithm(self, token: str) -> dict[str, Any]:
        """Vulnerability 1 & 2: Dynamically trusts header alg without an allowlist."""
        parts = token.split(".")
        if len(parts) != 3:
            raise ValueError("Malformed token")
        header = json.loads(b64url_decode(parts[0]))
        payload = json.loads(b64url_decode(parts[1]))
        alg = header.get("alg")

        if alg == "none":
            # Vulnerability 1: trusts alg: none without signature validation
            return payload

        if alg == "HS256":
            # Vulnerability 2: Key confusion!
            # If server is configured with an RSA public key, it uses the public key
            # PEM bytes as the HMAC shared secret.
            if self.rsa_public_pem is None:
                raise ValueError("No verification key configured")
            signing_input = f"{parts[0]}.{parts[1]}".encode("ascii")
            expected_sig = hmac.new(self.rsa_public_pem, signing_input, hashlib.sha256).digest()
            actual_sig = b64url_decode(parts[2])
            if not hmac.compare_digest(expected_sig, actual_sig):
                raise ValueError("Signature mismatch")
            return payload

        if alg == "RS256":
            if self.rsa_public_pem is None:
                raise ValueError("No RSA public key configured")
            return jwt.decode(token, key=self.rsa_public_pem, algorithms=["RS256"])

        raise ValueError(f"Unsupported algorithm: {alg}")


class RFC8725HardenedVerifier:
    """Production-grade hardened JWT verifier implementing RFC 8725 BCP mitigations."""

    def __init__(
        self,
        allowed_algorithms: list[str],
        allowed_issuers: list[str] | None = None,
        allowed_audiences: list[str] | None = None,
        expected_type: str | None = None,
        key_store_dir: Path | None = None,
        allowed_jku_domains: list[str] | None = None,
    ) -> None:
        if not allowed_algorithms or "none" in allowed_algorithms:
            raise ValueError("RFC 8725 Section 3.1: allowed_algorithms must not include 'none'")
        self.allowed_algorithms = allowed_algorithms
        self.allowed_issuers = allowed_issuers or []
        self.allowed_audiences = allowed_audiences or []
        self.expected_type = expected_type
        self.key_store_dir = key_store_dir.resolve() if key_store_dir else None
        self.allowed_jku_domains = allowed_jku_domains or []

    def safe_resolve_kid_path(self, kid: str) -> Path:
        """Enforces RFC 8725 Section 3.10 safe kid handling against path traversal."""
        if not self.key_store_dir:
            raise ValueError("Key store directory not configured")
        if not re.fullmatch(r"^[a-zA-Z0-9_\-]{1,64}$", kid):
            raise ValueError(f"RFC 8725 Section 3.10: invalid kid format: {kid}")
        resolved_path = (self.key_store_dir / kid).resolve()
        if not resolved_path.is_relative_to(self.key_store_dir):
            raise ValueError(f"RFC 8725 Section 3.10: kid path traversal detected: {kid}")
        if not resolved_path.is_file():
            raise FileNotFoundError(f"Key file not found: {kid}")
        return resolved_path

    def safe_validate_jku(self, jku_url: str) -> str:
        """Enforces RFC 8725 Section 3.10 safe jku handling against SSRF."""
        parsed = urlparse(jku_url)
        if parsed.scheme != "https":
            raise ValueError("RFC 8725 Section 3.10: jku must use https scheme")
        if not parsed.hostname:
            raise ValueError("RFC 8725 Section 3.10: jku missing hostname")

        literal: ipaddress.IPv4Address | ipaddress.IPv6Address | None
        try:
            literal = ipaddress.ip_address(parsed.hostname)
        except ValueError:
            literal = None
        if parsed.hostname == "localhost" or (literal is not None and not literal.is_global):
            raise ValueError(f"RFC 8725 Section 3.10: jku SSRF target blocked: {parsed.hostname}")

        if parsed.hostname not in self.allowed_jku_domains:
            raise ValueError(
                f"RFC 8725 Section 3.10: jku domain {parsed.hostname} not in allowlist"
            )
        return jku_url

    def verify_with_pyjwt(self, token: str, verification_key: Any) -> dict[str, Any]:
        """Verify token using PyJWT 2.15.1 under RFC 8725 constraints."""
        header = jwt.get_unverified_header(token)
        alg = header.get("alg")
        if alg not in self.allowed_algorithms:
            raise ValueError(f"RFC 8725 Section 3.1: algorithm '{alg}' not in allowlist")

        if self.expected_type is not None:
            typ = header.get("typ")
            if normalize_typ(typ) != normalize_typ(self.expected_type):
                raise ValueError(
                    f"RFC 8725 Section 3.11: token type '{typ}' does not match "
                    f"expected '{self.expected_type}'"
                )

        return jwt.decode(
            token,
            key=verification_key,
            algorithms=self.allowed_algorithms,
            options={"verify_signature": True, "require": ["exp"]},
        )
```

### Captured Test Execution Output

The verifier's run after the lab edits, from `labs/` on macOS 27.3 arm64 (`uname -r` = `27.3.0`) under CPython `3.14.6` from uv and `pytest 9.2.0`, captured this output:

```text
$ uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_jwt_key_confusion_and_unverified_header_kid_ssrf_breaches.py -v
collecting ... collected 8 items

PASSED [ 12%]  test_vulnerable_alg_none_allows_admin_bypass_and_strict_verifier_rejects
PASSED [ 25%]  test_vulnerable_rs256_to_hs256_key_confusion_allows_signature_forgery_and_strict_blocks
PASSED [ 37%]  test_vulnerable_kid_path_traversal_reads_known_file_and_strict_sanitizes
PASSED [ 50%]  test_vulnerable_jku_ssrf_and_strict_domain_ip_allowlist
PASSED [ 62%]  test_cross_jwt_confusion_prevented_by_explicit_typing_rfc8725_rfc9068
PASSED [ 75%]  test_unverified_payload_tampering_caught_by_signature_validation
PASSED [ 87%]  test_explicit_typing_is_case_insensitive_and_accepts_application_prefix
PASSED [100%]  test_embedded_jwk_header_is_ignored_and_unsupported_crit_is_rejected

============================== 8 passed in 1.00s ===============================
```

The block abbreviates the real `-v` output: the header lines and the `file::` prefix on each test line were removed, and nothing else changed.
Following the 2026-11-11 pause no mutation tests were run, so the claim that each test can fail is argued from its assertions, not demonstrated.

## Pitfalls

> [!warning] Dynamic `alg` Header Trust (CVE-2015-9235, CVE-2016-5431)
> Trigger: The server parses the unverified token header and passes `header["alg"]` directly into the decoding engine without matching it against a strict whitelist.
> Symptom: Attackers submit tokens with `"alg": "none"` or switch from `"RS256"` to `"HS256"`, completely bypassing signature verification or forging valid signatures using the public key PEM material.
> Fix: Pass a static, caller-controlled list of allowed algorithms (e.g. `algorithms=["RS256"]`) to the decoder, and reject `"none"` unless the caller explicitly opted in (`RFC 8725 Section 3.1`, `RFC 8725 Section 3.2`).

> [!warning] Key Material Type Confusion via Multi-Algorithm Allowlist
> Trigger: Developers attempt to support multiple token types on a single endpoint by specifying `algorithms=["RS256", "HS256"]` while supplying an RSA public key to `jwt.decode`.
> Symptom: An attacker signs a token using HMAC-SHA256 with the RSA public key string, and the server validates it as a legitimate symmetric token.
> Fix: Separate endpoints or keys by algorithm; never pass a single key variable that could be interpreted as both an asymmetric public key and a symmetric HMAC secret, and rely on libraries like `PyJWT` or `joserfc` that enforce strict key-type checking `(RFC 8725 Section 3.1)`.

> [!warning] Filesystem Directory Traversal via Unsanitized `kid`
> Trigger: The verification service reads key material from disk using a path concatenated from the unverified header: `Path(KEY_DIR) / header["kid"]`.
> Symptom: Attackers inject relative paths (e.g. `kid: "../../../../dev/null"` or known static files), forcing the server to verify against an empty or static secret that the attacker can mirror; `PyJWT 2.15.1` rejects the empty key from `/dev/null` with `InvalidKeyError`, but a readable file with known contents still works.
> Fix: Validate `kid` against a strict alphanumeric whitelist regex (`^[a-zA-Z0-9_\-]{1,64}$`), call `Path.resolve()`, and verify containment via `resolved_path.is_relative_to(KEY_DIR)` before accessing files `(RFC 8725 Section 3.10)`.

> [!warning] SSRF and Rogue Key Injection via `jku` and `x5u` Headers
> Trigger: The resource server fetches JSON Web Key Sets dynamically by performing an HTTP `GET` to the URL provided in the `jku` header.
> Symptom: Attackers provide URLs pointing to attacker-controlled domains (injecting malicious public keys) or internal IP addresses (extracting cloud metadata or hitting internal RPCs).
> Fix: Enforce a strict domain allowlist for `jku`, mandate HTTPS, resolve hostnames to ensure they do not map to private, link-local, or loopback IP ranges, and send no cookies on the outbound request (allowlist and cookies: `RFC 8725 Section 3.10`; TLS: `RFC 7515 Section 4.1.2`; address filtering: defense in depth beyond both RFCs).
> The lab's `safe_validate_jku` only rejects IP literals and `localhost`; a hostname that resolves to a private address is stopped only by the allowlist, so a production fetcher must also check the resolved address at connect time.

> [!warning] Trusting a Key Embedded in the Header (`jwk`, `x5c`; CVE-2018-0114)
> Trigger: The verifier takes the key from the token's own `jwk` or `x5c` header, or from a `jku` the token names, instead of from configuration.
> Symptom: An attacker signs with a fresh key pair, embeds the public key, and the token verifies; Cisco `node-jose` before 0.11.0 behaved this way (`CVE-2018-0114`).
> Fix: Resolve keys only from caller-owned configuration or an allowlisted JWKS keyed by a validated `kid` (`RFC 8725 Section 3.10`), and reject tokens with unsupported `crit` entries (`RFC 7515 Section 4.1.11`).

> [!warning] Cross-JWT Domain Confusion from Missing `typ` Validation
> Trigger: An API accepts any validly signed JWT without checking the token's explicit type header or audience.
> Symptom: An attacker presents an OpenID Connect ID token or a token issued for a different microservice tenant to an administrative resource server, gaining unauthorized access.
> Fix: Use explicit typing (`RFC 8725 Section 3.11`, `RFC 9068 Section 2.1`) and enforce it at the resource server, which MUST accept only `at+jwt` or `application/at+jwt` (`RFC 9068 Section 4`, compared case-insensitively), and validate `iss` and `aud` claims strictly (`RFC 8725 Section 3.8`, `RFC 8725 Section 3.9`).

> [!warning] Pre-Validation Claim Inspection (Confused Deputy)
> Trigger: Application code inspects claims (such as `tenant_id` or `user_id`) using `jwt.decode(token, options={"verify_signature": False})` to determine routing or database selection prior to signature validation.
> Symptom: Attackers tamper with the unverified payload in transit, routing requests to foreign tenant databases or altering business logic before verification fails.
> Fix: Never inspect or act upon JWT claims before the cryptographic signature has been fully verified against the intended key; `RFC 7515 Section 5.2` makes the JWS invalid when validation fails, and `RFC 8725 Section 3.10` is titled "Do Not Trust Received Claims".

## Security and robustness

### Threat Models and OWASP API Security Mapping

Vulnerabilities arising from unverified JWT headers map directly to the OWASP API Security Top 10 (2023 edition):
- API2:2023 Broken Authentication: Dynamic algorithm switching (`alg: none` and RS256-to-HS256) permits total authentication bypass, enabling attackers to impersonate arbitrary users or elevate privileges to superuser without credentials.
- API7:2023 Server-Side Request Forgery (SSRF): Unchecked `jku` and `x5u` URLs permit adversaries to coerce the authorization server or resource server into issuing outbound requests to internal endpoints, including the AWS EC2 instance metadata service at `169.254.169.254` or internal container networks.
- API1:2023 Broken Object Level Authorization (BOLA): Pre-validation claim inspection allows attackers to switch tenant identifiers in unverified payloads, causing authorization filters to query foreign tenants before cryptographic aborts occur.

### Boundary Enforcement and Cryptographic Defense in Depth

Hardening JWT processing requires establishing strict verification boundaries before any token data enters application logic:

The order of checks is: structural check, header allowlist and `typ`, key resolution (sanitized `kid`, allowlisted `jku`), constant-time signature check, then claims validation (`exp`, `nbf`, `iss`, `aud`), and only then the application handler:

1. Structural Validation: The token must be split on period delimiters and validated to contain exactly three segments.
Any malformed structure must be rejected prior to base64 decoding.
2. Header Allowlist Gate: The algorithm declared in the header must match the expected algorithm configured for that endpoint.
If an endpoint expects `RS256`, any token declaring `HS256`, `none`, or `ES256` must be rejected immediately.
3. Cryptographic Key-Type Binding: Verification keys must be typed.
An asymmetric public key must never be passed to a symmetric verification routine.
Libraries must assert that an `oct` key is used for HMAC and an `RSA` or `EC` key is used for asymmetric validation.
4. Sanitized Key Resolution: `kid` headers must match strict alphanumeric patterns and must not resolve outside designated key storage boundaries.
JWKS fetching must restrict connections to allowlisted HTTPS domains and verify that target IP addresses are global unicast.
5. Constant-Time Signature Comparison: Signature verification must utilize constant-time comparison routines (`hmac.compare_digest` in Python) to prevent timing side-channel attacks on MAC bytes.
6. Temporal and Claims Verification: Following signature validation, claims must be evaluated for expiration (`exp`), not-before (`nbf`), issuer (`iss`), and audience (`aud`), with a small clock-skew leeway (`RFC 7519 Section 4.1.4` and `Section 4.1.5`: "usually no more than a few minutes"; 60 seconds is a common operational choice, not a standard).

## The principal's view

At the Staff and Principal engineering level, JWT vulnerabilities are rarely isolated code defects; they are architectural design flaws rooted in the misplaced delegation of trust and protocol complexity.

### The Myth of Cryptographic Agility at the Edge

Cryptographic agility-the ability of a protocol to switch algorithms dynamically-was designed into JOSE `(RFC 7515)` to facilitate future transitions from deprecated ciphers.
However, in production API architectures, runtime cryptographic agility at the client-server boundary is an anti-pattern.
Clients should never dictate the cryptographic cipher or key used by the resource server.
A distinguished architecture enforces static, declarative algorithm contracts:
- Public API edge gateways must enforce a single, fixed signing algorithm (e.g. `RS256` or `EdDSA`) per authorization provider.
- Any token specifying a mismatched algorithm must be dropped at the transport boundary before cryptographic engines are invoked.

### Symmetric vs Asymmetric Architectural Trade-offs

Choosing between symmetric (HS256) and asymmetric (RS256/ES256/EdDSA) tokens involves significant architectural trade-offs:
- Symmetric (HS256): Highly performant (minimal CPU overhead compared to RSA), but every resource server that verifies the token must possess the shared secret.
If a single microservice is compromised, the attacker gains the secret and can forge tokens for the entire ecosystem.
- Asymmetric (RS256/ES256): Computationally heavier, but resource servers only require the public key.
The private key remains isolated within a dedicated Identity Provider (IdP) or Hardware Security Module (HSM).
This guarantees that a compromised resource server cannot forge credentials for other services.

### The Phantom Token Pattern

To completely isolate internal microservices from JWT parsing complexities and token-bloat vulnerabilities, distinguished architectures implement the Phantom Token Pattern:
1. External clients receive an opaque, cryptographically random bearer token (a reference token) with no internal structure.
2. The API Gateway receives the opaque token, validates it against a distributed cache or token introspection endpoint `(RFC 7662)`, and exchanges it for a short-lived, cryptographically signed internal JWT.
3. The internal JWT is signed using asymmetric keys and explicitly typed (`typ: at+jwt`).
4. Internal downstream microservices verify the internal JWT against a locally cached, static JWKS public key set.

This pattern prevents external clients from tampering with headers, probing algorithm confusion vectors, or exploiting parser variations across internal microservices.

## Interview questions

> [!question] L5: What is the root cause of the RS256-to-HS256 key confusion attack in JWT implementations?
>
> > [!success]- Answer
> > The root cause is a verifier dynamically trusting the `alg` header parameter while using the same key variable for verification without enforcing cryptographic key-type binding.
> > When an attacker changes `alg` from `RS256` to `HS256`, a vulnerable verifier treats the configured RSA public key (a public PEM string) as the HMAC shared secret.
> > Because the RSA public key is publicly accessible, the attacker calculates `HMAC-SHA256` over the header and payload using the public key bytes and generates a valid signature.
> > The attack is prevented by strictly enforcing caller-specified algorithm allowlists and rejecting symmetric algorithms when asymmetric keys are configured.
> >
> > Follow-up: Why does `PyJWT 2.15.1` raise an `InvalidKeyError` even if the developer passes `algorithms=["RS256", "HS256"]`?

> [!question] L5: Why does RFC 7519 define the `alg: none` algorithm, and how do modern libraries prevent it from bypassing authentication?
>
> > [!success]- Answer
> > `RFC 7519 Section 6` defines Unsecured JWTs (`alg: none`, from `RFC 7518 Section 3.6`) for content "secured by a means other than a signature and/or encryption contained within the JWT", such as a signature on an enclosing data structure; `RFC 8725 Section 3.2` adds end-to-end TLS as an example of such other means.
> > Early libraries parsed `alg: none` and returned the payload immediately without evaluating any cryptographic signature.
> > Modern libraries prevent this by requiring explicit algorithm allowlists and treating `none` as disabled by default.
> > Under `RFC 8725 Section 3.2`, libraries SHOULD NOT consume JWTs using `none` unless explicitly requested by the caller, and `RFC 8725 Section 3.1` says libraries MUST NOT use algorithms outside the caller's set.
> >
> > Follow-up: How does a compact serialized JWT represent an unsecured token on the wire?

> [!question] L6: Predict the output and explain the security implications of executing this code:
> ```python
> import jwt
> key = "-----BEGIN PUBLIC KEY-----\nMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA...\n-----END PUBLIC KEY-----"
> token = jwt.encode({"sub": "admin"}, key=key, algorithm="HS256")
> ```
>
> > [!success]- Answer
> > Under `PyJWT 2.15.1`, the call to `jwt.encode` raises `jwt.exceptions.InvalidKeyError: The specified key is an asymmetric key or x509 certificate and should not be used as an HMAC secret.`
> > PyJWT intercepts the PEM prefix in `HMACAlgorithm.prepare_key` to actively prevent developers from introducing key confusion vulnerabilities.
> > If a naive library permitted this, the public key PEM bytes would become an HMAC secret, allowing anyone with the public key to forge signatures.
> > This defensive check demonstrates defense-in-depth by enforcing key formatting invariants directly inside the cryptographic adapter.
> >
> > Follow-up: What check does `joserfc` perform to achieve the equivalent architectural guarantee?

> [!question] L6: How can an attacker exploit a JWT verifier using the `kid` header, and what specific validation steps neutralize the vector?
>
> > [!success]- Answer
> > An attacker can supply directory traversal sequences (such as `../../../../dev/null`) or SQL injection payloads in the `kid` header if the server uses `kid` directly in filesystem paths or database queries.
> > If the path resolves to `/dev/null`, the HMAC secret becomes an empty byte sequence, allowing forged tokens signed with an empty secret to pass verification.
> > `RFC 8725 Section 3.10` asks applications to validate and/or sanitize `kid` (it names SQL and LDAP injection); a strict allowlist regex such as `^[a-zA-Z0-9_\-]{1,64}$` does that, and `PyJWT 2.15.1` independently refuses the empty `/dev/null` key.
> > For filesystem lookups, the path must be resolved and checked with `path.resolve().is_relative_to(base_dir)`, and database lookups must use parameterized SQL queries.
> >
> > Follow-up: Why is regex validation alone insufficient if symbolic links exist within the key store directory?

> [!question] L6: Debug this API verification endpoint and identify all vulnerabilities present:
> ```python
> @app.post("/verify")
> async def verify_token(token: str):
>     header = jwt.get_unverified_header(token)
>     if "jku" in header:
>         jwks = httpx.get(header["jku"]).json()
>         key = jwks["keys"][0]
>     else:
>         key = STATIC_PUBLIC_KEY
>     return jwt.decode(token, key=key, algorithms=[header["alg"]])
> ```
>
> > [!success]- Answer
> > The endpoint contains three catastrophic vulnerabilities: dynamic algorithm trust, arbitrary key injection via unvalidated `jku`, and SSRF.
> > First, passing `algorithms=[header["alg"]]` allows the client to dictate the verification algorithm, enabling `alg: none` and RS256-to-HS256 key confusion.
> > Second, blindly fetching `header["jku"]` allows an attacker to point the server to a rogue JWKS endpoint hosting an attacker's public key.
> > Third, fetching `header["jku"]` without scheme, hostname, or IP checks allows SSRF attacks against internal infrastructure and cloud metadata endpoints (`169.254.169.254`).
> >
> > Follow-up: How would you refactor this function to be fully RFC 8725 compliant?

> [!question] L7: How does explicit JWT typing (`typ`) mitigate cross-JWT confusion attacks in multi-service distributed architectures?
>
> > [!success]- Answer
> > Cross-JWT confusion occurs when a token issued for one domain (e.g. an OpenID Connect ID token or a SET token) is presented to an API expecting an access token with matching claims.
> > `RFC 8725 Section 3.11` recommends explicit typing using the `typ` header parameter, and `RFC 9068 Section 2.1` registers `application/at+jwt` (written `at+jwt`) for OAuth 2.0 access tokens.
> > Because `RFC 9068 Section 4` requires the resource server to accept only `at+jwt` or `application/at+jwt` (case-insensitive media type), tokens generated for other purposes are rejected even if they are signed by the same IdP private key; this only separates kinds whose issuers set `typ`, which `RFC 8725 Section 3.11` notes existing kinds often do not.
> > This enforces domain separation cryptographically at the envelope level without requiring complex claim-inspection heuristics.
> >
> > Follow-up: Why does RFC 8725 recommend omitting the `application/` prefix from the `typ` header value?

> [!question] L7: Why is inspecting claims prior to signature verification (e.g. to determine multi-tenant routing) considered a severe anti-pattern, and how should multi-tenant key resolution be structured?
>
> > [!success]- Answer
> > Inspecting claims prior to signature verification contradicts `RFC 8725 Section 3.10` ("Do Not Trust Received Claims") and `RFC 7515 Section 5.2`, because unverified payload bytes can be modified in transit by an adversary.
> > An attacker can tamper with `tenant_id` to route requests to a victim's database or trigger high-privilege processing before cryptographic validation fails.
> > Multi-tenant key resolution must rely exclusively on cryptographically safe header parameters such as a sanitized `kid` or a pre-registered issuer `iss` mapped to a static database.
> > If tenant routing requires payload claims, the gateway must perform full signature verification against a trusted root key or IdP discovery document before inspecting the payload.
> >
> > Follow-up: What caching strategies should be employed for tenant JWKS endpoints to prevent denial-of-service through cache-busting `kid` values?

> [!question] L7: Design a resilient, high-throughput JWT validation architecture for an API gateway processing 500,000 requests per second across 200 microservices.
>
> > [!success]- Answer
> > The architecture uses the Phantom Token Pattern combined with local JWKS caching, asymmetric ECDSA (ES256) or Ed25519 signatures, and zero network calls on the request hot path.
> > The edge gateway terminates external opaque tokens and issues an internal JWT explicitly typed as `at+jwt` with a 5-minute lifespan.
> > Each microservice maintains an in-memory background worker that refreshes public keys from the IdP JWKS endpoint every 15 minutes, storing keys in a lock-free cache.
> > Token validation executes entirely in-memory using an immutable `JWSRegistry` restricted strictly to `ES256`, verifying signatures in constant time.
> > If a token presents an unknown `kid`, key fetching is rate-limited and queued through a singleflight coalescer to prevent cache stampedes and metadata exhaustion.
> >
> > Follow-up: How do you handle emergency key revocation within this architecture given the 5-minute token lifespan?

## Related

Prerequisites: [[Case-Study-Connection-Pool-Exhaustion-from-Holding-DB-Sessions-Across-Slow-Outbound-HTTP-Calls]]

Next: [[Case-Study-Multi-Tenant-BOLA-and-Mass-Assignment-Privilege-Escalation]]

See also: [[API-Authentication-and-Authorization]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/07-Auth-and-Security]]

- Lab: `labs/tests/f24_api_failure_case_studies/test_case_study_jwt_key_confusion_and_unverified_header_kid_ssrf_breaches.py`

## Further reading

- RFC 8725: JSON Web Token Best Current Practice (BCP 225)
  The definitive IETF specification cataloging JWT security threats (Sections 2.1-2.9) and mandatory defensive practices (Sections 3.1-3.12).
- RFC 7515: JSON Web Signature (JWS)
  Foundational specification defining compact serialization, protected header parameters (`alg`, `kid`, `jku`, `typ`), and cryptographic validation steps.
- RFC 7518: JSON Web Algorithms (JWA)
  Specifies cryptographic algorithms for JWS, including key size requirements for HMAC (Section 3.2) and RSA (Section 3.3).
- RFC 7519: JSON Web Token (JWT)
  Core JWT standard defining claim semantics, representation formats, and the specification of Unsecured JWTs (`alg: none`) in Section 6.
- RFC 9068: JSON Web Token (JWT) Profile for OAuth 2.0 Access Tokens
  Standardizes explicit token typing (`typ: at+jwt`), claim structures, and validation rules for access tokens in OAuth 2.0 architectures.
- Tim McLean: Critical vulnerabilities in JSON Web Token libraries (2015)
  The original vulnerability disclosure documenting `alg: none` and RS256-to-HS256 key confusion attacks across major JOSE implementations.
- PyJWT Source Repository (`jwt/algorithms.py`, `jwt/api_jwt.py`)
  Primary implementation illustrating defense-in-depth mechanisms against asymmetric PEM keys passed into HMAC signing routines.
- joserfc Source Repository (`joserfc/_rfc7515/registry.py`, `joserfc/_rfc7515/model.py`)
  Modern JOSE library reference demonstrating strict cryptographic registry models and explicit key-type validation.
