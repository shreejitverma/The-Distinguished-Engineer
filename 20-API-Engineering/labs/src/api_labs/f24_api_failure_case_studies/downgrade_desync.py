"""HTTP/2-to-HTTP/1.1 downgrade desync and h2c upgrade tunnelling, as an in-process model.

Everything here runs on byte strings: no sockets, no clock.
The front end parses real HTTP/2 frames (hyperframe and hpack, or the h2 state machine),
a downgrader re-serialises the request as HTTP/1.1 under a configurable policy,
and the back end is an unmodified h11 server, so any desync is the front end's fault.
"""

from __future__ import annotations

import base64
from collections import deque
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field
from enum import Enum

import h2.config
import h2.connection
import h2.events
import h2.exceptions
import h11
from hpack import Decoder, Encoder
from hyperframe.frame import DataFrame, Frame, HeadersFrame, SettingsFrame

Header = tuple[bytes, bytes]

H2_PREFACE = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
FRAME_HEADER_LEN = 9
TOKEN_CHARS = frozenset(
    b"!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
)
CONNECTION_SPECIFIC = frozenset(
    {b"connection", b"proxy-connection", b"keep-alive", b"transfer-encoding", b"upgrade"}
)
DEMO_SETTINGS_HEADER = b"AAMAAABkAARAAAAAAAIAAAAA"


class MalformedRequestError(ValueError):
    """A front end refused to forward a request; the message names the RFC rule."""


@dataclass(frozen=True)
class H2Message:
    """A decoded HTTP/2 request: pseudo-header fields, other fields, and the DATA payload."""

    method: bytes
    path: bytes
    authority: bytes
    fields: tuple[Header, ...] = ()
    body: bytes = b""
    scheme: bytes = b"https"


def build_h2_request(
    message: H2Message, *, body_chunks: Sequence[bytes] | None = None, stream_id: int = 1
) -> bytes:
    """Serialise a client connection preface, an empty SETTINGS frame, HEADERS, and DATA.

    No outbound validation runs here, which is the point: HPACK carries any octets.
    """
    block = Encoder().encode(
        [
            (b":method", message.method),
            (b":path", message.path),
            (b":scheme", message.scheme),
            (b":authority", message.authority),
            *message.fields,
        ]
    )
    chunks = [message.body] if body_chunks is None else list(body_chunks)
    has_body = any(chunks)
    out = bytearray(H2_PREFACE)
    out += SettingsFrame(0).serialize()
    flags = ["END_HEADERS"] if has_body else ["END_HEADERS", "END_STREAM"]
    out += HeadersFrame(stream_id, data=block, flags=flags).serialize()
    nonempty = [c for c in chunks if c]
    for index, chunk in enumerate(nonempty):
        last = index == len(nonempty) - 1
        out += DataFrame(stream_id, data=chunk, flags=["END_STREAM"] if last else []).serialize()
    return bytes(out)


def parse_h2_lenient(wire: bytes) -> H2Message:
    """Decode frames the way a non-validating front end does: no field or length checks."""
    data = memoryview(wire)
    if bytes(data[: len(H2_PREFACE)]) == H2_PREFACE:
        data = data[len(H2_PREFACE) :]
    block = b""
    body = bytearray()
    pos = 0
    while pos + FRAME_HEADER_LEN <= len(data):
        frame, length = Frame.parse_frame_header(data[pos : pos + FRAME_HEADER_LEN])
        frame.parse_body(data[pos + FRAME_HEADER_LEN : pos + FRAME_HEADER_LEN + length])
        pos += FRAME_HEADER_LEN + length
        if isinstance(frame, HeadersFrame):
            block += frame.data
        elif isinstance(frame, DataFrame):
            body += frame.data
    decoded = [(bytes(n), bytes(v)) for n, v in Decoder().decode(block, raw=True)]
    pseudo = {n: v for n, v in decoded if n.startswith(b":")}
    return H2Message(
        method=pseudo.get(b":method", b""),
        path=pseudo.get(b":path", b""),
        authority=pseudo.get(b":authority", b""),
        scheme=pseudo.get(b":scheme", b"https"),
        fields=tuple((n, v) for n, v in decoded if not n.startswith(b":")),
        body=bytes(body),
    )


def parse_h2_strict(wire: bytes) -> H2Message:
    """Decode frames with the h2 state machine, which validates fields and content-length.

    Raises h2.exceptions.ProtocolError (or a subclass) on a malformed request.
    """
    conn = h2.connection.H2Connection(config=h2.config.H2Configuration(client_side=False))
    conn.initiate_connection()
    headers: list[Header] = []
    body = bytearray()
    for event in conn.receive_data(wire):
        if isinstance(event, h2.events.RequestReceived):
            headers = [(bytes(n), bytes(v)) for n, v in event.headers]
        elif isinstance(event, h2.events.DataReceived):
            body += event.data
    pseudo = {n: v for n, v in headers if n.startswith(b":")}
    return H2Message(
        method=pseudo[b":method"],
        path=pseudo[b":path"],
        authority=pseudo.get(b":authority", b""),
        scheme=pseudo.get(b":scheme", b"https"),
        fields=tuple((n, v) for n, v in headers if not n.startswith(b":")),
        body=bytes(body),
    )


class FieldCheck(Enum):
    """How much field syntax the downgrader verifies."""

    NONE = "none"
    CRLF_PAIR_ONLY = "crlf-pair-only"
    RFC9113 = "rfc9113"


@dataclass(frozen=True)
class DowngradePolicy:
    """Independent switches, one per RFC 9113 requirement a translating intermediary must apply."""

    field_check: FieldCheck = FieldCheck.NONE
    reject_connection_specific: bool = False
    verify_content_length: bool = False
    validate_pseudo_headers: bool = False
    rewrite_framing: bool = False
    replace_host: bool = False


NAIVE = DowngradePolicy()
HARDENED = DowngradePolicy(FieldCheck.RFC9113, True, True, True, True, True)


def _control_chars(value: bytes, *, crlf_pair_only: bool) -> bool:
    if crlf_pair_only:
        return b"\r\n" in value
    return any(c in value for c in (b"\r", b"\n", b"\x00"))


def _check_fields(message: H2Message, mode: FieldCheck) -> None:
    if mode is FieldCheck.NONE:
        return
    pair_only = mode is FieldCheck.CRLF_PAIR_ONLY
    for name, value in message.fields:
        if _control_chars(name, crlf_pair_only=pair_only) or _control_chars(
            value, crlf_pair_only=pair_only
        ):
            raise MalformedRequestError("RFC 9113 Section 8.2.1: CR, LF, or NUL in a field")
        if pair_only:
            continue
        if (
            any(c <= 0x20 or c >= 0x7F or 0x41 <= c <= 0x5A for c in name)
            or b":" in name
            or not name
        ):
            raise MalformedRequestError("RFC 9113 Section 8.2.1: illegal character in field name")
        if value[:1] in (b" ", b"\t") or value[-1:] in (b" ", b"\t"):
            raise MalformedRequestError(
                "RFC 9113 Section 8.2.1: field value starts or ends with whitespace"
            )


def _check_content_length(message: H2Message) -> None:
    seen: set[bytes] = set()
    for name, value in message.fields:
        if name == b"content-length":
            if not value.isdigit():
                raise MalformedRequestError("RFC 9113 Section 8.1.1: invalid content-length")
            seen.add(value)
    if len(seen) > 1 or (seen and int(next(iter(seen))) != len(message.body)):
        raise MalformedRequestError(
            "RFC 9113 Section 8.1.1: content-length does not equal DATA length"
        )


def _check_pseudo(message: H2Message) -> None:
    if not message.method or any(c not in TOKEN_CHARS for c in message.method):
        raise MalformedRequestError("RFC 9113 Section 10.3: :method is not a token")
    if not message.path or any(c <= 0x20 or c == 0x7F for c in message.path):
        raise MalformedRequestError("RFC 9113 Section 10.3: :path has whitespace or control octets")
    if any(c <= 0x20 or c == 0x7F or c == 0x40 for c in message.authority):
        raise MalformedRequestError(
            "RFC 9113 Section 8.3.1: :authority has whitespace, control octets, or userinfo"
        )


def downgrade(message: H2Message, policy: DowngradePolicy = NAIVE) -> bytes:
    """Re-serialise an HTTP/2 request as HTTP/1.1 under ``policy`` (RFC 9113 Section 8, 10.3)."""
    _check_fields(message, policy.field_check)
    names = {n for n, _ in message.fields}
    if policy.reject_connection_specific:
        if names & CONNECTION_SPECIFIC:
            raise MalformedRequestError("RFC 9113 Section 8.2.2: connection-specific field")
        for name, value in message.fields:
            if name == b"te" and value.strip().lower() != b"trailers":
                raise MalformedRequestError("RFC 9113 Section 8.2.2: TE other than trailers")
    if policy.verify_content_length:
        _check_content_length(message)
    if policy.validate_pseudo_headers:
        _check_pseudo(message)

    lines = [message.method + b" " + message.path + b" HTTP/1.1", b"Host: " + message.authority]
    has_length = False
    for name, value in message.fields:
        lowered = name.lower()
        if policy.replace_host and lowered == b"host":
            continue
        if policy.rewrite_framing and lowered in (b"content-length", b"transfer-encoding"):
            continue
        has_length = has_length or lowered == b"content-length"
        lines.append(name + b": " + value)
    if policy.rewrite_framing or not has_length:
        lines.append(b"Content-Length: " + str(len(message.body)).encode("ascii"))
    return b"\r\n".join(lines) + b"\r\n\r\n" + message.body


@dataclass(frozen=True)
class SeenRequest:
    """One request as the h11 back end parsed it."""

    method: bytes
    target: bytes
    host: bytes
    body: bytes
    headers: tuple[Header, ...]


AppFn = Callable[[SeenRequest], tuple[int, bytes]]


def demo_app(request: SeenRequest) -> tuple[int, bytes]:
    """Origin application: it trusts that the gateway already enforced access control."""
    if request.target.startswith(b"/admin"):
        return 200, b"ADMIN-PANEL"
    return 200, b"ok:" + request.target


class BackendConnection:
    """A persistent HTTP/1.1 connection to an RFC-compliant origin (h11), shared by many clients."""

    def __init__(self, app: AppFn = demo_app) -> None:
        self._conn = h11.Connection(h11.SERVER)
        self._app = app
        self.requests: list[SeenRequest] = []
        self.responses: deque[tuple[int, bytes]] = deque()
        self.error: str | None = None

    @property
    def buffered(self) -> bytes:
        """Unparsed octets the origin is holding while it waits for the rest of a message."""
        return self._conn.trailing_data[0]

    def feed(self, data: bytes) -> None:
        """Deliver octets; every complete request is answered immediately, in order."""
        if self.error is not None:
            return
        self._conn.receive_data(data)
        try:
            self._drain()
        except h11.RemoteProtocolError as exc:
            self.error = str(exc)
            self.responses.append((400, b"bad request"))

    def _drain(self) -> None:
        while True:
            event = self._conn.next_event()
            if event is h11.NEED_DATA or event is h11.PAUSED:
                return
            if not isinstance(event, h11.Request):
                continue
            body = bytearray()
            while True:
                part = self._conn.next_event()
                if isinstance(part, h11.Data):
                    body += part.data
                elif isinstance(part, h11.EndOfMessage):
                    break
                else:
                    return
            host = dict(event.headers).get(b"host", b"")
            seen = SeenRequest(event.method, event.target, host, bytes(body), tuple(event.headers))
            self.requests.append(seen)
            status, payload = self._app(seen)
            self.responses.append((status, payload))
            self._conn.send(
                h11.Response(
                    status_code=status, headers=[(b"content-length", str(len(payload)).encode())]
                )
            )
            self._conn.send(h11.Data(data=payload))
            self._conn.send(h11.EndOfMessage())
            self._conn.start_next_cycle()


@dataclass(frozen=True)
class GatewayReply:
    """What one client gets back: a status, a body, and the reason the gateway chose it."""

    status: int
    body: bytes
    note: str = ""


@dataclass
class Gateway:
    """An HTTP/2 front end with a path ACL, a downgrader, and one pooled HTTP/1.1 connection."""

    policy: DowngradePolicy
    parser: Callable[[bytes], H2Message] = parse_h2_lenient
    backend: BackendConnection = field(default_factory=BackendConnection)
    blocked_prefixes: tuple[bytes, ...] = (b"/admin",)
    forwarded: list[bytes] = field(default_factory=list[bytes])

    def handle(self, wire: bytes) -> GatewayReply:
        """ACL on the HTTP/2 view, forward the HTTP/1.1 view, read exactly one response."""
        try:
            message = self.parser(wire)
        except h2.exceptions.ProtocolError as exc:
            return GatewayReply(400, b"", f"stream error PROTOCOL_ERROR: {type(exc).__name__}")
        if any(message.path.startswith(p) for p in self.blocked_prefixes):
            return GatewayReply(403, b"forbidden", "blocked by gateway ACL")
        try:
            raw = downgrade(message, self.policy)
        except MalformedRequestError as exc:
            return GatewayReply(400, b"", str(exc))
        self.forwarded.append(raw)
        self.backend.feed(raw)
        if not self.backend.responses:
            return GatewayReply(504, b"", "back end is waiting for more of the message")
        status, payload = self.backend.responses.popleft()
        return GatewayReply(status, payload)


def decode_settings_header(value: bytes) -> bytes:
    """Decode HTTP2-Settings (RFC 7540 Section 3.2.1): unpadded base64url of a SETTINGS payload."""
    return base64.urlsafe_b64decode(value + b"=" * (-len(value) % 4))


class UpgradeForwarding(Enum):
    """What an HTTP/1.1 reverse proxy does with the hop-by-hop Upgrade machinery."""

    PASS_THROUGH = 1
    STRIP = 2
    WEBSOCKET_ONLY = 3


class H2CBackend:
    """An origin that serves HTTP/1.1 and, when enabled, upgrades to cleartext HTTP/2."""

    def __init__(self, *, h2c_enabled: bool, app: AppFn = demo_app) -> None:
        self._h11 = h11.Connection(h11.SERVER)
        self._h2 = h2.connection.H2Connection(config=h2.config.H2Configuration(client_side=False))
        self._app = app
        self._h2c_enabled = h2c_enabled
        self.upgraded = False
        self.served: list[bytes] = []

    def receive(self, data: bytes) -> bytes:
        """Take octets from the proxy and return the octets to send back."""
        if self.upgraded:
            return self._receive_h2(data)
        self._h11.receive_data(data)
        event = self._h11.next_event()
        if not isinstance(event, h11.Request):
            return b""
        self._h11.next_event()
        request = event
        headers = dict(request.headers)
        settings = [v for n, v in request.headers if n == b"http2-settings"]
        wants_h2c = headers.get(b"upgrade", b"").lower() == b"h2c" and len(settings) == 1
        if self._h2c_enabled and wants_h2c:
            self.upgraded = True
            self._h2.initiate_upgrade_connection(settings_header=settings[0])
            self.served.append(request.target)
            status, payload = self._app(SeenRequest(request.method, request.target, b"", b"", ()))
            self._h2.send_headers(1, [(b":status", str(status).encode())])
            self._h2.send_data(1, payload, end_stream=True)
            switching = (
                b"HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: h2c\r\n\r\n"
            )
            return switching + self._h2.data_to_send()
        self.served.append(request.target)
        status, payload = self._app(SeenRequest(request.method, request.target, b"", b"", ()))
        return (
            f"HTTP/1.1 {status} X\r\nContent-Length: {len(payload)}\r\n\r\n".encode("ascii")
            + payload
        )

    def _receive_h2(self, data: bytes) -> bytes:
        for event in self._h2.receive_data(data):
            if isinstance(event, h2.events.RequestReceived):
                pseudo = {bytes(n): bytes(v) for n, v in event.headers}
                path = pseudo[b":path"]
                self.served.append(path)
                status, payload = self._app(SeenRequest(pseudo[b":method"], path, b"", b"", ()))
                self._h2.send_headers(event.stream_id, [(b":status", str(status).encode())])
                self._h2.send_data(event.stream_id, payload, end_stream=True)
        return self._h2.data_to_send()


@dataclass
class EdgeProxy:
    """An HTTP/1.1 reverse proxy with a path ACL that tunnels after a 101, like nginx or HAProxy."""

    backend: H2CBackend
    forwarding: UpgradeForwarding
    blocked_prefixes: tuple[bytes, ...] = (b"/admin",)
    inspected_paths: list[bytes] = field(default_factory=list[bytes])
    forwarded: list[bytes] = field(default_factory=list[bytes])
    tunnel: bool = False

    def handle(self, data: bytes) -> bytes:
        """Inspect HTTP/1.1 requests; after a 101, relay octets without looking at them."""
        if self.tunnel:
            return self.backend.receive(data)
        conn = h11.Connection(h11.SERVER)
        conn.receive_data(data)
        try:
            event = conn.next_event()
        except h11.RemoteProtocolError:
            return b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n"
        if not isinstance(event, h11.Request) or event.http_version != b"1.1":
            return b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n"
        self.inspected_paths.append(event.target)
        if any(event.target.startswith(p) for p in self.blocked_prefixes):
            return b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n"
        upstream = self._forward(event)
        self.forwarded.append(upstream)
        out = self.backend.receive(upstream)
        if out.startswith(b"HTTP/1.1 101"):
            self.tunnel = True
        return out

    def _forward(self, request: h11.Request) -> bytes:
        lines = [request.method + b" " + request.target + b" HTTP/1.1"]
        for name, value in request.headers:
            if name in (b"upgrade", b"connection", b"http2-settings"):
                if self.forwarding is UpgradeForwarding.STRIP:
                    continue
                if self.forwarding is UpgradeForwarding.WEBSOCKET_ONLY and not (
                    name == b"upgrade" and value.lower() == b"websocket"
                ):
                    continue
            lines.append(name + b": " + value)
        return b"\r\n".join(lines) + b"\r\n\r\n"


def h2c_upgrade_request(path: bytes = b"/", *, settings: bytes = DEMO_SETTINGS_HEADER) -> bytes:
    """The HTTP/1.1 request that asks for an h2c upgrade (RFC 7540 Section 3.2)."""
    return (
        b"GET " + path + b" HTTP/1.1\r\nHost: edge.example\r\n"
        b"Connection: Upgrade, HTTP2-Settings\r\nUpgrade: h2c\r\n"
        b"HTTP2-Settings: " + settings + b"\r\n\r\n"
    )


def new_h2c_client() -> h2.connection.H2Connection:
    """A client connection that has sent an h2c upgrade request (stream 1 is half-closed)."""
    client = h2.connection.H2Connection(config=h2.config.H2Configuration(client_side=True))
    client.initiate_upgrade_connection()
    return client


def h2c_client_request(client: h2.connection.H2Connection, path: bytes) -> bytes:
    """Octets sent after the 101: the connection preface and a request on stream 3."""
    out = client.data_to_send()
    client.send_headers(
        3,
        [
            (b":method", b"GET"),
            (b":path", path),
            (b":scheme", b"http"),
            (b":authority", b"internal"),
        ],
        end_stream=True,
    )
    return out + client.data_to_send()
