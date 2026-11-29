"""Lab for External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters."""

from __future__ import annotations

import asyncio
import json
from typing import TYPE_CHECKING, Any

import httpx
import pytest
from google.protobuf import (  # type: ignore[import-untyped]
    descriptor_pb2,
    descriptor_pool,
    message_factory,
)

from api_labs.f17_api_gateways_proxies_and_edge_architecture.decoupled_edge_enforcement import (
    GRPC_OK,
    GRPC_PERMISSION_DENIED,
    CheckRequest,
    CheckResponse,
    DescriptorRule,
    ExtAuthzConfig,
    HeaderMutation,
    Principal,
    RateLimitFilterConfig,
    RateLimitResponse,
    RateLimitService,
    TokenAuthorizer,
    build_check_request,
    classify_http_authz_status,
    encode_rate_limit_request,
    find_limit,
    make_edge_app,
    merge_headers,
    run_ext_authz,
    run_rate_limit,
    varint,
)

if TYPE_CHECKING:
    from collections.abc import MutableMapping, Sequence

HOST = "api.example.test"
TOKENS = {
    "tok-alice": Principal("alice", frozenset({"read"})),
    "tok-root": Principal("root", frozenset({"read", "admin"})),
}


class Clock:
    def __init__(self, start: int = 1_000_000_000) -> None:
        self.t = start

    def __call__(self) -> int:
        return self.t


def rules(unit: Any = "minute", limit: int = 3, **kw: Any) -> dict[str, list[DescriptorRule]]:
    return {"edge": [DescriptorRule("remote_address", unit=unit, requests_per_unit=limit, **kw)]}


def ip(addr: str = "10.0.0.1") -> list[tuple[str, str]]:
    return [("remote_address", addr)]


# ---------------------------------------------------------------- wire layout


@pytest.mark.unit
def test_varint_uses_seven_bit_groups_little_endian() -> None:
    assert varint(1) == b"\x01"
    assert varint(300) == b"\xac\x02"


def _rls_classes() -> tuple[Any, Any]:
    fdp = descriptor_pb2.FileDescriptorProto(name="rls_lab.proto", package="lab", syntax="proto3")
    entry = fdp.message_type.add(name="Entry")
    entry.field.add(name="key", number=1, type=9, label=1)
    entry.field.add(name="value", number=2, type=9, label=1)
    desc = fdp.message_type.add(name="Descriptor")
    desc.field.add(name="entries", number=1, type=11, label=3, type_name=".lab.Entry")
    req = fdp.message_type.add(name="Request")
    req.field.add(name="domain", number=1, type=9, label=1)
    req.field.add(name="descriptors", number=2, type=11, label=3, type_name=".lab.Descriptor")
    req.field.add(name="hits_addend", number=3, type=13, label=1)
    pool = descriptor_pool.DescriptorPool()
    pool.Add(fdp)
    return (
        message_factory.GetMessageClass(pool.FindMessageTypeByName("lab.Request")),
        message_factory.GetMessageClass(pool.FindMessageTypeByName("lab.Descriptor")),
    )


@pytest.mark.unit
def test_rate_limit_request_bytes_match_the_protobuf_runtime() -> None:
    request_cls, _ = _rls_classes()
    msg = request_cls(domain="edge", hits_addend=2)
    for entries in ([("remote_address", "10.0.0.1")], [("a", "b"), ("c", "d")]):
        d = msg.descriptors.add()
        for k, v in entries:
            e = d.entries.add()
            e.key, e.value = k, v
    mine = encode_rate_limit_request(
        "edge", [[("remote_address", "10.0.0.1")], [("a", "b"), ("c", "d")]], 2
    )
    assert mine == msg.SerializeToString()
    assert mine[:2] == b"\x0a\x04"  # field 1, wire type 2, length 4


@pytest.mark.unit
def test_proto3_default_values_are_not_encoded() -> None:
    assert encode_rate_limit_request("", [], 0) == b""
    assert encode_rate_limit_request("edge", [], 0) == b"\x0a\x04edge"
    assert encode_rate_limit_request("edge", [], 1).endswith(b"\x18\x01")


# ---------------------------------------------------------------- decision service


def _req(path: str, **headers: str) -> CheckRequest:
    return CheckRequest("GET", path, HOST, headers)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_authorizer_401_without_credentials_and_403_without_scope() -> None:
    svc = TokenAuthorizer(TOKENS)
    none = await svc.check(_req("/v1/items"))
    assert (none.grpc_code, none.denied_status) == (GRPC_PERMISSION_DENIED, 401)
    bad = await svc.check(_req("/v1/items", authorization="Bearer nope"))
    assert bad.denied_status == 401
    low = await svc.check(_req("/admin/x", authorization="Bearer tok-alice"))
    assert low.denied_status == 403
    assert json.loads(low.denied_body) == {
        "type": "about:blank",
        "title": "Forbidden",
        "status": 403,
        "detail": "scope admin required",
        "instance": "/admin/x",
    }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_authorizer_allow_injects_context_and_consumes_the_credential() -> None:
    ok = await TokenAuthorizer(TOKENS).check(_req("/admin/x", authorization="Bearer tok-root"))
    assert ok.grpc_code == GRPC_OK
    assert ok.headers == (HeaderMutation("x-auth-context", "sub=root;scopes=admin,read"),)
    assert ok.headers_to_remove == ("authorization",)


# ---------------------------------------------------------------- ext_authz filter


def fixed(response: CheckResponse) -> Any:
    async def check(_: CheckRequest) -> CheckResponse:
        return response

    return check


DENY = CheckResponse(GRPC_PERMISSION_DENIED)
OK = CheckResponse(GRPC_OK)


async def _run(config: ExtAuthzConfig, check: Any, headers: Sequence[tuple[str, str]] = ()) -> Any:
    return await run_ext_authz(config, check, "GET", "/v1/x", HOST, headers)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_denied_without_status_defaults_to_403_and_custom_status_wins() -> None:
    out = await _run(ExtAuthzConfig(), fixed(DENY))
    assert (out.action, out.status) == ("local_reply", 403)
    out = await _run(ExtAuthzConfig(), fixed(CheckResponse(7, denied_status=401, denied_body="{}")))
    assert out.status == 401
    assert out.reply_headers == {"content-type": "application/problem+json"}


async def _slow(_: CheckRequest) -> CheckResponse:
    await asyncio.sleep(0.5)
    return OK


async def _boom(_: CheckRequest) -> CheckResponse:
    raise ConnectionError("authz down")


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize("check", [_slow, _boom])
async def test_error_fails_closed_by_default_with_status_on_error(check: Any) -> None:
    out = await _run(ExtAuthzConfig(timeout_s=0.01, status_on_error=503), check)
    assert (out.action, out.status) == ("local_reply", 503)
    out = await _run(ExtAuthzConfig(timeout_s=0.01), check)
    assert out.status == 403


@pytest.mark.unit
@pytest.mark.asyncio
async def test_failure_mode_allow_fails_open_and_can_tag_the_request() -> None:
    cfg = ExtAuthzConfig(timeout_s=0.01, failure_mode_allow=True)
    out = await _run(cfg, _slow)
    assert out.action == "continue"
    assert "x-envoy-auth-failure-mode-allowed" not in out.request_headers
    cfg = ExtAuthzConfig(
        timeout_s=0.01, failure_mode_allow=True, failure_mode_allow_header_add=True
    )
    out = await _run(cfg, _slow)
    assert out.request_headers["x-envoy-auth-failure-mode-allowed"] == "true"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_error_response_is_an_error_not_a_denial() -> None:
    resp = CheckResponse(13, denied_status=502, denied_body="oops", is_error_response=True)
    out = await _run(ExtAuthzConfig(), fixed(resp))
    assert (out.status, out.body) == (502, "oops")
    out = await _run(ExtAuthzConfig(failure_mode_allow=True), fixed(resp))
    assert out.action == "continue"
    out = await _run(ExtAuthzConfig(failure_mode_allow=True), fixed(DENY))
    assert out.action == "local_reply"  # a real denial is never failure-mode-allowed


@pytest.mark.unit
def test_repeated_request_headers_are_merged_not_last_wins() -> None:
    raw = [("X-Role", "user"), ("x-role", "admin"), ("Host", HOST)]
    assert merge_headers(raw) == {"x-role": "user,admin", "host": HOST}
    req = build_check_request(ExtAuthzConfig(), "GET", "/", HOST, raw)
    assert req.headers["x-role"] == "user,admin"


@pytest.mark.unit
def test_http_transport_sends_only_allowed_headers_grpc_sends_all() -> None:
    raw = [("cookie", "s=1"), ("authorization", "Bearer t"), ("x-trace", "1"), ("host", HOST)]
    grpc = build_check_request(ExtAuthzConfig(), "GET", "/p", HOST, raw)
    assert set(grpc.headers) == {
        "cookie", "authorization", "x-trace", "host", ":method", ":path", ":authority"
    }  # fmt: skip
    cfg = ExtAuthzConfig(transport="http", allowed_headers=frozenset({"x-trace"}))
    http = build_check_request(cfg, "GET", "/p", HOST, raw)
    assert set(http.headers) == {
        "authorization", "x-trace", ":method", ":path", ":authority", "content-length"
    }  # fmt: skip
    assert http.headers["content-length"] == "0"
    assert "host" not in http.headers  # the legacy Host header is not in the fixed set


@pytest.mark.unit
def test_http_service_status_classification() -> None:
    assert classify_http_authz_status(200) == "ok"
    assert classify_http_authz_status(204) == "denied"
    assert classify_http_authz_status(401) == "denied"
    assert classify_http_authz_status(500) == "error"
    assert classify_http_authz_status(503) == "error"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_ok_mutations_overwrite_append_and_remove() -> None:
    resp = CheckResponse(
        GRPC_OK,
        (HeaderMutation("x-a", "new"), HeaderMutation("x-b", "more", append=True)),
        headers_to_remove=("authorization", "host", ":path"),
    )
    raw = [("x-a", "old"), ("x-b", "base"), ("authorization", "t"), ("host", HOST)]
    out = await _run(ExtAuthzConfig(), fixed(resp), raw)
    assert out.request_headers == {"x-a": "new", "x-b": "base,more", "host": HOST}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_append_to_an_absent_header_is_a_noop_and_sets_run_before_appends() -> None:
    absent = CheckResponse(GRPC_OK, (HeaderMutation("x-new", "v", append=True),))
    out = await _run(ExtAuthzConfig(), fixed(absent))
    assert "x-new" not in out.request_headers  # envoy 1.40.2 ext_authz.cc headers_to_append loop
    both = CheckResponse(
        GRPC_OK, (HeaderMutation("x-c", "two", append=True), HeaderMutation("x-c", "one"))
    )
    out = await _run(ExtAuthzConfig(), fixed(both))
    assert out.request_headers["x-c"] == "one,two"  # the set ran first although listed second


@pytest.mark.unit
@pytest.mark.asyncio
async def test_client_forged_context_header_survives_unless_the_service_sets_it() -> None:
    forged = [("x-auth-context", "sub=root;scopes=admin")]
    out = await _run(ExtAuthzConfig(), fixed(OK), forged)
    assert out.request_headers["x-auth-context"] == "sub=root;scopes=admin"
    sets = CheckResponse(GRPC_OK, (HeaderMutation("x-auth-context", "anonymous"),))
    out = await _run(ExtAuthzConfig(), fixed(sets), forged)
    assert out.request_headers["x-auth-context"] == "anonymous"
    strips = CheckResponse(GRPC_OK, headers_to_remove=("x-auth-context",))
    out = await _run(ExtAuthzConfig(), fixed(strips), forged)
    assert "x-auth-context" not in out.request_headers


@pytest.mark.unit
@pytest.mark.asyncio
async def test_route_cache_cleared_only_when_enabled_and_headers_changed() -> None:
    mutating = CheckResponse(GRPC_OK, (HeaderMutation("x-tenant", "t1"),))
    assert (await _run(ExtAuthzConfig(clear_route_cache=True), fixed(mutating))).route_cache_cleared
    assert not (await _run(ExtAuthzConfig(), fixed(mutating))).route_cache_cleared
    assert not (await _run(ExtAuthzConfig(clear_route_cache=True), fixed(OK))).route_cache_cleared
    removal = CheckResponse(GRPC_OK, headers_to_remove=("x-absent",))
    out = await _run(ExtAuthzConfig(clear_route_cache=True), fixed(removal))
    assert out.route_cache_cleared  # decided from the response, even if the header was absent


@pytest.mark.unit
@pytest.mark.asyncio
async def test_clear_route_cache_headers_restricts_which_mutations_clear_the_cache() -> None:
    cfg = ExtAuthzConfig(clear_route_cache=True, clear_route_cache_headers=frozenset({"X-Tenant"}))
    other = CheckResponse(GRPC_OK, (HeaderMutation("x-trace", "1"),))
    assert not (await _run(cfg, fixed(other))).route_cache_cleared
    routed = CheckResponse(GRPC_OK, (HeaderMutation("x-tenant", "t1"),))
    assert (await _run(cfg, fixed(routed))).route_cache_cleared


@pytest.mark.unit
@pytest.mark.asyncio
async def test_validate_mutations_rejects_crlf_injection_with_500() -> None:
    evil = CheckResponse(GRPC_OK, (HeaderMutation("x-a", "v\r\nx-admin: 1"),))
    out = await _run(ExtAuthzConfig(validate_mutations=True), fixed(evil))
    assert (out.action, out.status) == ("local_reply", 500)
    out = await _run(ExtAuthzConfig(), fixed(evil))
    assert out.action == "continue"
    bad_name = CheckResponse(GRPC_OK, (HeaderMutation("bad name", "v"),))
    assert (await _run(ExtAuthzConfig(validate_mutations=True), fixed(bad_name))).status == 500


@pytest.mark.unit
@pytest.mark.asyncio
async def test_shadow_mode_records_the_decision_but_never_terminates() -> None:
    cfg = ExtAuthzConfig(shadow_mode=True, timeout_s=0.01)
    assert (await _run(cfg, fixed(DENY))).shadow_decision == "denied"
    assert (await _run(cfg, fixed(DENY))).action == "continue"
    assert (await _run(cfg, _slow)).shadow_decision == "error"
    assert (await _run(cfg, fixed(OK))).shadow_decision == "ok"


# ---------------------------------------------------------------- rate limit service


@pytest.mark.unit
def test_fixed_window_boundary_request_at_the_limit_is_ok_next_is_over() -> None:
    svc = RateLimitService(rules(limit=3), Clock())
    codes = [svc.should_rate_limit("edge", [ip()]).statuses[0] for _ in range(4)]
    assert [s.code for s in codes] == ["OK", "OK", "OK", "OVER_LIMIT"]
    assert [s.limit_remaining for s in codes] == [2, 1, 0, 0]


@pytest.mark.unit
def test_window_rollover_resets_the_count_and_reset_is_time_to_boundary() -> None:
    clock = Clock(1_000_000_020)  # 1_000_000_020 % 60 == 0
    svc = RateLimitService(rules(limit=1), clock)
    first = svc.should_rate_limit("edge", [ip()]).statuses[0]
    assert first.duration_until_reset_s == 60
    clock.t += 45
    assert svc.should_rate_limit("edge", [ip()]).overall_code == "OVER_LIMIT"
    over = svc.should_rate_limit("edge", [ip()]).statuses[0]
    assert over.duration_until_reset_s == 15
    clock.t += 15
    assert svc.should_rate_limit("edge", [ip()]).overall_code == "OK"


@pytest.mark.unit
def test_fixed_window_admits_a_double_burst_across_the_boundary() -> None:
    clock = Clock(1_000_000_020 + 59)
    svc = RateLimitService(rules(limit=3), clock)
    before = [svc.should_rate_limit("edge", [ip()]).overall_code for _ in range(3)]
    clock.t += 1
    after = [svc.should_rate_limit("edge", [ip()]).overall_code for _ in range(3)]
    assert before + after == ["OK"] * 6  # 6 requests in 2 seconds against a 3/minute limit


@pytest.mark.unit
def test_bare_key_rule_counts_each_value_separately() -> None:
    svc = RateLimitService(rules(limit=1), Clock())
    assert svc.should_rate_limit("edge", [ip("1.1.1.1")]).overall_code == "OK"
    assert svc.should_rate_limit("edge", [ip("2.2.2.2")]).overall_code == "OK"
    assert svc.should_rate_limit("edge", [ip("1.1.1.1")]).overall_code == "OVER_LIMIT"


@pytest.mark.unit
def test_nested_descriptors_and_limit_must_match_the_last_entry() -> None:
    tree = [
        DescriptorRule(
            "api",
            "search",
            children=(DescriptorRule("plan", "free", unit="minute", requests_per_unit=1),),
        ),
        DescriptorRule("whitelisted", "yes"),
    ]
    assert find_limit(tree, [("api", "search"), ("plan", "free")]) is not None
    assert find_limit(tree, [("api", "search")]) is None  # grouping node has no limit
    assert find_limit(tree, [("api", "search"), ("plan", "pro")]) is None
    assert find_limit(tree, [("api", "other")]) is None
    assert find_limit(tree, [("whitelisted", "yes")]) is None


@pytest.mark.unit
def test_exact_value_rule_beats_the_bare_key_default() -> None:
    tree = [
        DescriptorRule("k", unit="minute", requests_per_unit=1),
        DescriptorRule("k", "vip", unit="minute", requests_per_unit=100),
    ]
    vip, other = find_limit(tree, [("k", "vip")]), find_limit(tree, [("k", "x")])
    assert vip is not None
    assert other is not None
    assert (vip.requests_per_unit, other.requests_per_unit) == (100, 1)


@pytest.mark.unit
def test_unknown_domain_and_unmatched_descriptor_are_ok_and_untracked() -> None:
    svc = RateLimitService(rules(limit=1), Clock())
    assert svc.should_rate_limit("nope", [ip()]).overall_code == "OK"
    assert svc.should_rate_limit("edge", [[("other", "x")]]).overall_code == "OK"
    assert svc.counters == {}


@pytest.mark.unit
def test_rejected_request_still_increments_its_other_descriptors() -> None:
    tree = {
        "edge": [
            DescriptorRule("a", "x", unit="minute", requests_per_unit=1),
            DescriptorRule("b", "y", unit="minute", requests_per_unit=100),
        ]
    }
    svc = RateLimitService(tree, Clock())
    for _ in range(3):
        svc.should_rate_limit("edge", [[("a", "x")], [("b", "y")]])
    b_key = next(k for k in svc.counters if k.startswith("edge_b_y_"))
    assert svc.counters[b_key] == 3  # two of the three requests were rejected by "a"


@pytest.mark.unit
def test_overall_code_is_over_limit_when_any_descriptor_is_over() -> None:
    tree = {
        "edge": [
            DescriptorRule("a", "x", unit="minute", requests_per_unit=1),
            DescriptorRule("b", "y", unit="minute", requests_per_unit=100),
        ]
    }
    svc = RateLimitService(tree, Clock())
    svc.should_rate_limit("edge", [[("a", "x")]])
    resp = svc.should_rate_limit("edge", [[("a", "x")], [("b", "y")]])
    assert [s.code for s in resp.statuses] == ["OVER_LIMIT", "OK"]
    assert resp.overall_code == "OVER_LIMIT"


@pytest.mark.unit
def test_hits_addend_zero_means_one_and_larger_addend_consumes_more() -> None:
    svc = RateLimitService(rules(limit=5), Clock())
    assert svc.should_rate_limit("edge", [ip()], 0).statuses[0].limit_remaining == 4
    assert svc.should_rate_limit("edge", [ip()], 3).statuses[0].limit_remaining == 1
    assert svc.should_rate_limit("edge", [ip()], 2).overall_code == "OVER_LIMIT"


@pytest.mark.unit
def test_near_limit_counts_hits_above_the_floor_of_ratio_times_limit() -> None:
    svc = RateLimitService(rules(limit=10), Clock())
    for _ in range(10):
        svc.should_rate_limit("edge", [ip()])
    assert svc.stats["near_limit"] == 2  # hits 9 and 10 exceed floor(10 * 0.8) == 8
    svc.should_rate_limit("edge", [ip()])
    assert svc.stats["over_limit"] == 1


@pytest.mark.unit
def test_shadow_mode_rule_reports_ok_but_still_counts_the_overage() -> None:
    svc = RateLimitService(rules(limit=1, shadow_mode=True), Clock())
    svc.should_rate_limit("edge", [ip()])
    resp = svc.should_rate_limit("edge", [ip()])
    assert resp.overall_code == "OK"
    assert svc.stats["over_limit"] == 1


@pytest.mark.unit
def test_global_shadow_mode_overrides_every_over_limit() -> None:
    svc = RateLimitService(rules(limit=1), Clock(), global_shadow_mode=True)
    svc.should_rate_limit("edge", [ip()])
    resp = svc.should_rate_limit("edge", [ip()])
    assert resp.statuses[0].code == "OVER_LIMIT"
    assert resp.overall_code == "OK"


@pytest.mark.unit
def test_local_cache_stops_counter_updates_once_a_key_is_over_the_limit() -> None:
    svc = RateLimitService(rules(limit=1), Clock(), local_cache=True)
    for _ in range(5):
        svc.should_rate_limit("edge", [ip()])
    (key,) = svc.counters
    assert svc.counters[key] == 2  # the 2nd request poisoned the key; requests 3-5 never counted
    plain = RateLimitService(rules(limit=1), Clock())
    for _ in range(5):
        plain.should_rate_limit("edge", [ip()])
    assert next(iter(plain.counters.values())) == 5


@pytest.mark.unit
def test_empty_domain_or_descriptors_is_a_service_error() -> None:
    svc = RateLimitService(rules(), Clock())
    with pytest.raises(ValueError, match="must not be empty"):
        svc.should_rate_limit("", [ip()])
    with pytest.raises(ValueError, match="must not be empty"):
        svc.should_rate_limit("edge", [])


# ---------------------------------------------------------------- rate limit filter


def served(svc: RateLimitService) -> Any:
    async def call(domain: str, descriptors: Sequence[Any], addend: int) -> RateLimitResponse:
        return svc.should_rate_limit(domain, descriptors, addend)

    return call


async def _rl_slow(*_: Any) -> RateLimitResponse:
    await asyncio.sleep(0.5)
    raise AssertionError("unreachable")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_over_limit_becomes_429_with_envoy_marker_and_clamped_retry_after() -> None:
    clock = Clock(1_000_000_020 + 59)  # 1 second left in the window
    svc = RateLimitService(rules(limit=1), clock)
    cfg = RateLimitFilterConfig("edge", enable_retry_after_header=True)
    assert (await run_rate_limit(cfg, served(svc), [ip()])).action == "continue"
    out = await run_rate_limit(cfg, served(svc), [ip()])
    assert (out.action, out.status) == ("local_reply", 429)
    assert out.reply_headers == {"x-envoy-ratelimited": "true", "retry-after": "1"}
    clock.t = 1_000_000_020
    svc2 = RateLimitService(rules(limit=1), clock)
    await run_rate_limit(cfg, served(svc2), [ip()])
    out = await run_rate_limit(cfg, served(svc2), [ip()])
    assert out.reply_headers["retry-after"] == "60"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_retry_after_is_off_by_default_and_marker_can_be_disabled() -> None:
    svc = RateLimitService(rules(limit=1), Clock())
    cfg = RateLimitFilterConfig("edge", disable_x_envoy_ratelimited_header=True)
    await run_rate_limit(cfg, served(svc), [ip()])
    out = await run_rate_limit(cfg, served(svc), [ip()])
    assert out.reply_headers == {}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_rate_limited_status_below_400_falls_back_to_429() -> None:
    svc = RateLimitService(rules(limit=1), Clock())
    for configured, expected in ((200, 429), (503, 503)):
        svc.counters.clear()
        cfg = RateLimitFilterConfig("edge", rate_limited_status=configured)
        await run_rate_limit(cfg, served(svc), [ip()])
        assert (await run_rate_limit(cfg, served(svc), [ip()])).status == expected


@pytest.mark.unit
@pytest.mark.asyncio
async def test_rate_limit_errors_fail_open_by_default_and_closed_when_configured() -> None:
    out = await run_rate_limit(RateLimitFilterConfig("edge", timeout_s=0.01), _rl_slow, [ip()])
    assert out.action == "continue"
    cfg = RateLimitFilterConfig("edge", timeout_s=0.01, failure_mode_deny=True)
    out = await run_rate_limit(cfg, _rl_slow, [ip()])
    assert (out.action, out.status) == ("local_reply", 500)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unenforced_filter_and_empty_descriptors_never_reject() -> None:
    svc = RateLimitService(rules(limit=1), Clock())
    cfg = RateLimitFilterConfig("edge", enforced=False)
    await run_rate_limit(cfg, served(svc), [ip()])
    assert (await run_rate_limit(cfg, served(svc), [ip()])).action == "continue"
    calls = svc.calls
    assert (
        await run_rate_limit(RateLimitFilterConfig("edge"), served(svc), [])
    ).action == "continue"
    assert svc.calls == calls  # no descriptors means no RPC at all


# ---------------------------------------------------------------- full chain over ASGI


async def upstream(scope: MutableMapping[str, Any], receive: Any, send: Any) -> None:
    headers = {k.decode(): v.decode() for k, v in scope["headers"]}
    body = json.dumps(headers).encode()
    await send({"type": "http.response.start", "status": 200, "headers": []})
    await send({"type": "http.response.body", "body": body})


def edge(
    clock: Clock | None = None,
    *,
    ip_limit: int = 100,
    principal_limit: int = 2,
    authz: ExtAuthzConfig | None = None,
    check: Any = None,
) -> httpx.AsyncClient:
    tree = {
        "edge": [
            DescriptorRule("remote_address", unit="minute", requests_per_unit=ip_limit),
            DescriptorRule("auth_context", unit="minute", requests_per_unit=principal_limit),
        ]
    }
    svc = RateLimitService(tree, clock or Clock())
    app = make_edge_app(
        upstream,
        authz=authz or ExtAuthzConfig(),
        check=check or TokenAuthorizer(TOKENS).check,
        rl_config=RateLimitFilterConfig("edge", enable_retry_after_header=True),
        rl_call=served(svc),
    )
    return httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_chain_allows_injects_context_and_hides_the_credential_upstream() -> None:
    async with edge() as client:
        resp = await client.get(
            "/v1/items",
            headers={
                "authorization": "Bearer tok-alice",
                "x-auth-context": "sub=root;scopes=admin",
            },
        )
    seen = resp.json()
    assert resp.status_code == 200
    assert seen["x-auth-context"] == "sub=alice;scopes=read"
    assert "authorization" not in seen


@pytest.mark.unit
@pytest.mark.asyncio
async def test_chain_denies_with_problem_json_401_and_403() -> None:
    async with edge() as client:
        anon = await client.get("/v1/items")
        low = await client.get("/admin/x", headers={"authorization": "Bearer tok-alice"})
    assert (anon.status_code, low.status_code) == (401, 403)
    assert anon.headers["content-type"] == "application/problem+json"
    assert anon.json()["status"] == 401
    assert low.json()["detail"] == "scope admin required"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_principal_limit_runs_after_auth_and_is_per_principal() -> None:
    async with edge(principal_limit=2) as client:
        alice = {"authorization": "Bearer tok-alice"}
        root = {"authorization": "Bearer tok-root"}
        codes = [(await client.get("/v1/x", headers=alice)).status_code for _ in range(3)]
        other = (await client.get("/v1/x", headers=root)).status_code
        limited = await client.get("/v1/x", headers=alice)
    assert codes == [200, 200, 429]
    assert other == 200  # same client address, different principal bucket
    assert limited.headers["retry-after"] == str(60 - 1_000_000_000 % 60)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_address_limit_protects_the_authz_service_before_it_is_called() -> None:
    calls = 0

    async def counting(req: CheckRequest) -> CheckResponse:
        nonlocal calls
        calls += 1
        return await TokenAuthorizer(TOKENS).check(req)

    async with edge(ip_limit=2, check=counting) as client:
        statuses = [(await client.get("/public/x")).status_code for _ in range(4)]
    assert statuses == [200, 200, 429, 429]
    assert calls == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_chain_authz_outage_fails_closed_or_open_per_config() -> None:
    async with edge(authz=ExtAuthzConfig(timeout_s=0.01), check=_slow) as client:
        assert (await client.get("/v1/x")).status_code == 403
    cfg = ExtAuthzConfig(timeout_s=0.01, failure_mode_allow=True)
    async with edge(authz=cfg, check=_slow) as client:
        resp = await client.get("/v1/x", headers={"x-auth-context": "sub=root;scopes=admin"})
    assert resp.status_code == 200
    assert (
        resp.json()["x-auth-context"] == "sub=root;scopes=admin"
    )  # the forged header flows through
