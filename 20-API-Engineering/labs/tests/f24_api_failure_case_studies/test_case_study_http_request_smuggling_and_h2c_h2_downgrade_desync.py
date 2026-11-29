"""Tests for HTTP/2 downgrade desync (H2.CL, H2.TE, injection) and h2c upgrade tunnelling."""

from __future__ import annotations

import dataclasses

import h2.events
import h2.exceptions
import pytest
from hpack import Decoder, Encoder

from api_labs.f24_api_failure_case_studies.downgrade_desync import (
    HARDENED,
    NAIVE,
    BackendConnection,
    DowngradePolicy,
    EdgeProxy,
    FieldCheck,
    Gateway,
    H2CBackend,
    H2Message,
    MalformedRequestError,
    UpgradeForwarding,
    build_h2_request,
    decode_settings_header,
    downgrade,
    h2c_client_request,
    h2c_upgrade_request,
    new_h2c_client,
    parse_h2_lenient,
    parse_h2_strict,
)

SMUGGLED = b"GET /admin HTTP/1.1\r\nHost: internal\r\n\r\n"


def _msg(**kw: object) -> H2Message:
    base = H2Message(method=b"POST", path=b"/public", authority=b"api.example")
    return dataclasses.replace(base, **kw)  # type: ignore[arg-type]


def _backend_requests(raw: bytes) -> BackendConnection:
    backend = BackendConnection()
    backend.feed(raw)
    return backend


@pytest.mark.unit
def test_frame_layout_matches_rfc9113_section_4_1() -> None:
    wire = build_h2_request(_msg(body=b"abcd"))[24 + 9 :]  # skip preface and empty SETTINGS
    length, ftype, flags, stream = int.from_bytes(wire[:3], "big"), wire[3], wire[4], wire[5:9]
    assert (ftype, flags, stream) == (0x1, 0x04, b"\x00\x00\x00\x01")  # HEADERS, END_HEADERS only
    data = wire[9 + length :]
    assert (int.from_bytes(data[:3], "big"), data[3], data[4]) == (4, 0x0, 0x01)  # DATA, END_STREAM
    assert data[9:] == b"abcd"


@pytest.mark.unit
def test_hpack_carries_crlf_that_http1_forbids() -> None:
    block = Encoder().encode([(b"x", b"a\r\nb: c"), (b"y:z", b"1")])
    assert Decoder().decode(block, raw=True) == [(b"x", b"a\r\nb: c"), (b"y:z", b"1")]


@pytest.mark.unit
def test_h2_cl_naive_downgrade_hides_a_second_request() -> None:
    message = _msg(fields=((b"content-length", b"4"),), body=b"abcd" + SMUGGLED)
    gateway = Gateway(NAIVE)
    assert gateway.handle(build_h2_request(_msg(path=b"/admin"))).status == 403  # control
    reply = gateway.handle(build_h2_request(message))
    assert reply.status == 200
    seen = gateway.backend.requests
    assert [r.target for r in seen] == [b"/public", b"/admin"]
    assert seen[0].body == b"abcd"
    assert gateway.backend.responses[0] == (200, b"ADMIN-PANEL")  # never ACL-checked


@pytest.mark.unit
def test_h2_cl_poisons_response_queue_for_next_client() -> None:
    message = _msg(fields=((b"content-length", b"4"),), body=b"abcd" + SMUGGLED)
    gateway = Gateway(NAIVE)
    attacker = gateway.handle(build_h2_request(message))
    victim = gateway.handle(build_h2_request(_msg(method=b"GET", path=b"/account")))
    assert attacker.body == b"ok:/public"
    assert victim.body == b"ADMIN-PANEL"  # victim receives the smuggled request's response
    assert gateway.backend.responses.popleft() == (200, b"ok:/account")  # now one behind


@pytest.mark.unit
def test_h2_cl_partial_prefix_hijacks_the_next_request() -> None:
    prefix = b"GET /admin HTTP/1.1\r\nX-Pad: "
    message = _msg(fields=((b"content-length", b"4"),), body=b"abcd" + prefix)
    gateway = Gateway(NAIVE)
    assert gateway.handle(build_h2_request(message)).status == 200
    assert gateway.backend.buffered == prefix  # origin waits for the end of a request nobody sent
    victim = gateway.handle(build_h2_request(_msg(method=b"GET", path=b"/account")))
    assert victim.body == b"ADMIN-PANEL"
    assert gateway.backend.requests[-1].target == b"/admin"


@pytest.mark.unit
def test_h2_cl_longer_than_body_stalls_origin_which_is_the_timing_probe() -> None:
    message = _msg(fields=((b"content-length", b"50"),), body=b"abcd")
    reply = Gateway(NAIVE).handle(build_h2_request(message))
    assert reply.status == 504
    assert "waiting" in reply.note


@pytest.mark.unit
def test_h2_cl_blocked_by_verify_content_length_alone() -> None:
    message = _msg(fields=((b"content-length", b"4"),), body=b"abcd" + SMUGGLED)
    only = DowngradePolicy(verify_content_length=True)
    reply = Gateway(only).handle(build_h2_request(message))
    assert reply.status == 400
    assert "Section 8.1.1" in reply.note


@pytest.mark.unit
def test_h2_cl_blocked_by_real_h2_library_with_invalid_body_length() -> None:
    message = _msg(fields=((b"content-length", b"4"),), body=b"abcd" + SMUGGLED)
    with pytest.raises(h2.exceptions.InvalidBodyLengthError):
        parse_h2_strict(build_h2_request(message))
    reply = Gateway(NAIVE, parser=parse_h2_strict).handle(build_h2_request(message))
    assert reply.status == 400
    assert reply.note.endswith("InvalidBodyLengthError")


@pytest.mark.unit
def test_h2_te_forwarded_chunked_overrides_synthesised_content_length() -> None:
    body = b"0\r\n\r\n" + SMUGGLED
    message = _msg(fields=((b"transfer-encoding", b"chunked"),), body=body)
    raw = downgrade(message, NAIVE)
    assert b"Content-Length: " + str(len(body)).encode() in raw  # the front end's own framing
    backend = _backend_requests(raw)
    assert [r.target for r in backend.requests] == [b"/public", b"/admin"]
    assert backend.requests[0].body == b""


@pytest.mark.unit
def test_h2_te_blocked_by_rejecting_connection_specific_fields_alone() -> None:
    message = _msg(fields=((b"transfer-encoding", b"chunked"),), body=b"0\r\n\r\n" + SMUGGLED)
    only = DowngradePolicy(reject_connection_specific=True)
    with pytest.raises(MalformedRequestError, match=r"Section 8\.2\.2"):
        downgrade(message, only)
    with pytest.raises(h2.exceptions.ProtocolError, match="Connection-specific"):
        parse_h2_strict(build_h2_request(message))


@pytest.mark.unit
def test_h2_te_neutralised_by_rewriting_framing_even_without_rejection() -> None:
    message = _msg(fields=((b"transfer-encoding", b"chunked"),), body=b"0\r\n\r\n" + SMUGGLED)
    backend = _backend_requests(downgrade(message, DowngradePolicy(rewrite_framing=True)))
    assert [r.target for r in backend.requests] == [b"/public"]
    assert len(backend.requests[0].body) == len(message.body)


@pytest.mark.unit
def test_te_other_than_trailers_is_malformed_but_trailers_is_allowed() -> None:
    ok = _msg(method=b"GET", fields=((b"te", b"trailers"),))
    assert downgrade(ok, HARDENED).startswith(b"GET /public HTTP/1.1")
    bad = _msg(method=b"GET", fields=((b"te", b"chunked"),))
    with pytest.raises(MalformedRequestError, match="TE other than trailers"):
        downgrade(bad, HARDENED)


@pytest.mark.unit
def test_header_value_crlf_injects_transfer_encoding_into_the_downgraded_request() -> None:
    body = b"0\r\n\r\n" + SMUGGLED
    message = _msg(fields=((b"foo", b"bar\r\ntransfer-encoding: chunked"),), body=body)
    backend = _backend_requests(downgrade(message, NAIVE))
    assert [r.target for r in backend.requests] == [b"/public", b"/admin"]
    with pytest.raises(MalformedRequestError, match="CR, LF, or NUL"):
        downgrade(message, DowngradePolicy(field_check=FieldCheck.RFC9113))
    with pytest.raises(h2.exceptions.ProtocolError, match="Illegal character"):
        parse_h2_strict(build_h2_request(message))


@pytest.mark.unit
def test_bare_lf_defeats_a_crlf_pair_only_filter() -> None:
    body = b"0\r\n\r\n" + SMUGGLED
    message = _msg(fields=((b"foo", b"bar\ntransfer-encoding: chunked"),), body=body)
    weak = DowngradePolicy(field_check=FieldCheck.CRLF_PAIR_ONLY)
    backend = _backend_requests(downgrade(message, weak))
    assert [r.target for r in backend.requests] == [b"/public", b"/admin"]
    with pytest.raises(MalformedRequestError):
        downgrade(message, DowngradePolicy(field_check=FieldCheck.RFC9113))


@pytest.mark.unit
def test_header_name_with_colon_and_crlf_injects_a_field() -> None:
    body = b"0\r\n\r\n" + SMUGGLED
    message = _msg(fields=((b"foo: bar\r\ntransfer-encoding: chunked\r\nx", b"y"),), body=body)
    raw = downgrade(message, NAIVE)
    assert b"\r\ntransfer-encoding: chunked\r\n" in raw
    assert [r.target for r in _backend_requests(raw).requests] == [b"/public", b"/admin"]
    with pytest.raises(MalformedRequestError, match="CR, LF, or NUL"):
        downgrade(message, DowngradePolicy(field_check=FieldCheck.RFC9113))


@pytest.mark.unit
def test_colon_in_field_name_alone_is_rejected_by_rfc9113_check() -> None:
    message = _msg(fields=((b"foo:bar", b"y"),))
    with pytest.raises(MalformedRequestError, match="field name"):
        downgrade(message, DowngradePolicy(field_check=FieldCheck.RFC9113))


@pytest.mark.unit
def test_method_injection_splits_the_request_line() -> None:
    message = H2Message(
        method=b"GET /admin HTTP/1.1\r\nHost: internal\r\n\r\nGET",
        path=b"/public",
        authority=b"api.example",
    )
    backend = _backend_requests(downgrade(message, NAIVE))
    assert [r.target for r in backend.requests] == [b"/admin", b"/public"]
    with pytest.raises(MalformedRequestError, match=r"Section 10\.3"):
        downgrade(message, DowngradePolicy(validate_pseudo_headers=True))


@pytest.mark.unit
def test_path_with_space_is_rejected_when_pseudo_headers_are_validated() -> None:
    message = _msg(method=b"GET", path=b"/public HTTP/1.1\r\nX: y")
    with pytest.raises(MalformedRequestError, match=":path"):
        downgrade(message, DowngradePolicy(validate_pseudo_headers=True))


@pytest.mark.unit
def test_client_host_field_is_replaced_by_authority_when_hardened() -> None:
    message = _msg(method=b"GET", fields=((b"host", b"evil.example"),))
    assert downgrade(message, NAIVE).lower().count(b"host:") == 1 + 1  # authority plus client field
    backend = _backend_requests(downgrade(message, NAIVE))
    assert backend.error is not None
    assert "multiple Host" in backend.error
    hardened = downgrade(message, HARDENED)
    assert hardened.lower().count(b"host:") == 1
    assert b"evil.example" not in hardened


@pytest.mark.unit
def test_hardened_gateway_forwards_one_request_and_one_response_per_stream() -> None:
    message = _msg(fields=((b"content-length", b"4"),), body=b"abcd")
    gateway = Gateway(HARDENED)
    reply = gateway.handle(build_h2_request(message))
    assert (reply.status, reply.body) == (200, b"ok:/public")
    assert len(gateway.backend.requests) == 1
    assert not gateway.backend.responses
    assert b"Content-Length: 4" in gateway.forwarded[0]


@pytest.mark.unit
def test_lenient_and_strict_parsers_agree_on_a_valid_request() -> None:
    wire = build_h2_request(_msg(fields=((b"content-length", b"4"),), body=b"abcd"))
    assert parse_h2_lenient(wire) == parse_h2_strict(wire)


@pytest.mark.unit
def test_h2c_pass_through_proxy_tunnels_past_its_own_acl() -> None:
    backend = H2CBackend(h2c_enabled=True)
    proxy = EdgeProxy(backend, UpgradeForwarding.PASS_THROUGH)
    assert proxy.handle(b"GET /admin HTTP/1.1\r\nHost: edge.example\r\n\r\n").startswith(
        b"HTTP/1.1 403"
    )
    reply = proxy.handle(h2c_upgrade_request())
    assert reply.startswith(b"HTTP/1.1 101")
    assert proxy.tunnel
    client = new_h2c_client()
    out = proxy.handle(h2c_client_request(client, b"/admin"))
    events = client.receive_data(reply.split(b"\r\n\r\n", 1)[1] + out)
    bodies = {e.stream_id: e.data for e in events if isinstance(e, h2.events.DataReceived)}
    assert bodies[3] == b"ADMIN-PANEL"
    assert proxy.inspected_paths == [b"/admin", b"/"]  # /admin over the tunnel was never inspected
    assert backend.served == [b"/", b"/admin"]


@pytest.mark.unit
def test_h2c_strip_policy_prevents_the_upgrade() -> None:
    backend = H2CBackend(h2c_enabled=True)
    proxy = EdgeProxy(backend, UpgradeForwarding.STRIP)
    reply = proxy.handle(h2c_upgrade_request())
    assert reply.startswith(b"HTTP/1.1 200")
    assert not proxy.tunnel
    assert not backend.upgraded
    client = new_h2c_client()
    assert proxy.handle(h2c_client_request(client, b"/admin")).startswith(b"HTTP/1.1 400")
    assert backend.served == [b"/"]


@pytest.mark.unit
def test_h2c_websocket_only_policy_drops_h2c_but_keeps_websocket() -> None:
    backend = H2CBackend(h2c_enabled=True)
    proxy = EdgeProxy(backend, UpgradeForwarding.WEBSOCKET_ONLY)
    assert proxy.handle(h2c_upgrade_request()).startswith(b"HTTP/1.1 200")
    assert not backend.upgraded
    assert b"h2c" not in proxy.forwarded[0].lower()
    websocket = (
        b"GET /chat HTTP/1.1\r\nHost: e\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n"
    )
    proxy.handle(websocket)
    assert b"upgrade: websocket" in proxy.forwarded[1].lower()


@pytest.mark.unit
def test_h2c_needs_a_backend_that_enables_it() -> None:
    backend = H2CBackend(h2c_enabled=False)
    proxy = EdgeProxy(backend, UpgradeForwarding.PASS_THROUGH)
    assert proxy.handle(h2c_upgrade_request()).startswith(b"HTTP/1.1 200")
    assert not proxy.tunnel


@pytest.mark.unit
def test_h2c_requires_exactly_one_http2_settings_field() -> None:
    backend = H2CBackend(h2c_enabled=True)
    no_settings = b"GET / HTTP/1.1\r\nHost: e\r\nConnection: Upgrade\r\nUpgrade: h2c\r\n\r\n"
    assert backend.receive(no_settings).startswith(b"HTTP/1.1 200")
    assert not backend.upgraded


@pytest.mark.unit
def test_http2_settings_value_is_unpadded_base64url_of_a_settings_payload() -> None:
    payload = decode_settings_header(b"AAMAAABkAARAAAAAAAIAAAAA")
    assert len(payload) % 6 == 0  # each SETTINGS entry is 2 + 4 octets (RFC 9113 Section 6.5.1)
    assert payload[:6] == b"\x00\x03\x00\x00\x00\x64"  # SETTINGS_MAX_CONCURRENT_STREAMS = 100
