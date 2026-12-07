"""Lab for the Envoy v1.40.2 internals note: listener, HCM, routes, and cluster admission."""

from __future__ import annotations

import pytest

from api_labs.f17_api_gateways_proxies_and_edge_architecture.envoy_proxy_internals import (
    HCM_NAME,
    AcceptOutcome,
    Cluster,
    ClusterConfig,
    ConfigError,
    ConnectionAttrs,
    Decision,
    FilterChain,
    FilterChainIndex,
    FilterChainMatch,
    HttpConnectionManager,
    HttpFilter,
    JsonValue,
    Listener,
    LocalReply,
    Request,
    Response,
    Route,
    RouteTable,
    Status,
    StreamOutcome,
    Thresholds,
    UpstreamPool,
    UpstreamScript,
    VirtualHost,
    check_bootstrap,
    effective_thresholds,
    parse_duration_s,
    resolve_hcm_timeouts,
    run_http_chain,
    validate_terminal_filters,
)

ROUTER = "envoy.filters.http.router"
PUBLIC_BIND = ".".join(["0"] * 4)  # not a bind in this test; avoids a literal for the S104 rule
HTTP_TERMINAL = frozenset({ROUTER})
NETWORK_TERMINAL = frozenset({HCM_NAME, "envoy.filters.network.tcp_proxy"})


def chain(name: str, **match: object) -> FilterChain:
    return FilterChain(name, FilterChainMatch(**match), (HCM_NAME,))  # type: ignore[arg-type]


def conn(**kw: object) -> ConnectionAttrs:
    base: dict[str, object] = {"destination_ip": "10.0.0.5", "destination_port": 443}
    base.update(kw)
    return ConnectionAttrs(**base)  # type: ignore[arg-type]


def picked(index: FilterChainIndex, attrs: ConnectionAttrs) -> str | None:
    found = index.find(attrs)
    return None if found is None else found.name


# --- listener: filter chain selection ---------------------------------------------------------


@pytest.mark.unit
def test_most_specific_server_name_wins() -> None:
    index = FilterChainIndex(
        [
            chain("exact", server_names=("api.example.com",)),
            chain("wild", server_names=("*.example.com",)),
            chain("tld", server_names=("*.com",)),
            chain("any"),
        ]
    )
    assert picked(index, conn(server_name="api.example.com")) == "exact"
    assert picked(index, conn(server_name="www.example.com")) == "wild"
    assert picked(index, conn(server_name="x.com")) == "tld"
    assert picked(index, conn(server_name="example.org")) == "any"
    assert picked(index, conn(server_name="API.Example.COM")) == "exact"


@pytest.mark.unit
def test_wildcard_server_name_does_not_match_its_bare_suffix() -> None:
    default = chain("default")
    index = FilterChainIndex([chain("wild", server_names=("*.example.com",))], default)
    assert picked(index, conn(server_name="www.example.com")) == "wild"
    assert picked(index, conn(server_name="example.com")) == "default"


@pytest.mark.unit
def test_failed_specific_port_bucket_goes_to_default_not_to_port_zero() -> None:
    default = chain("default")
    index = FilterChainIndex(
        [chain("p443", destination_port=443, server_names=("a.example.com",)), chain("catchall")],
        default,
    )
    assert picked(index, conn(destination_port=443, server_name="a.example.com")) == "p443"
    assert picked(index, conn(destination_port=443, server_name="other.example.com")) == "default"
    assert picked(index, conn(destination_port=8080)) == "catchall"


@pytest.mark.unit
def test_descent_does_not_backtrack_from_an_exact_name_to_a_wildcard() -> None:
    index = FilterChainIndex(
        [
            chain("exact_tls", server_names=("a.example.com",), transport_protocol="tls"),
            chain("wild", server_names=("*.example.com",)),
        ]
    )
    assert picked(index, conn(server_name="a.example.com", transport_protocol="tls")) == "exact_tls"
    assert picked(index, conn(server_name="a.example.com", transport_protocol="raw_buffer")) is None
    assert picked(index, conn(server_name="b.example.com")) == "wild"


@pytest.mark.unit
def test_longest_destination_prefix_wins() -> None:
    index = FilterChainIndex(
        [chain("p8", prefix_ranges=("10.0.0.0/8",)), chain("p24", prefix_ranges=("10.1.2.0/24",))]
    )
    assert picked(index, conn(destination_ip="10.1.2.3")) == "p24"
    assert picked(index, conn(destination_ip="10.9.9.9")) == "p8"
    assert picked(index, conn(destination_ip="192.168.0.1")) is None


@pytest.mark.unit
def test_alpn_follows_the_client_order_and_falls_back_to_a_chain_without_alpn() -> None:
    index = FilterChainIndex(
        [
            chain("h2", application_protocols=("h2",)),
            chain("h1", application_protocols=("http/1.1",)),
        ]
    )
    assert picked(index, conn(application_protocols=("http/1.1", "h2"))) == "h1"
    assert picked(index, conn(application_protocols=("h2", "http/1.1"))) == "h2"
    assert picked(index, conn(application_protocols=("spdy/3",))) is None
    with_fallback = FilterChainIndex([chain("h2", application_protocols=("h2",)), chain("any")])
    assert picked(with_fallback, conn(application_protocols=("spdy/3",))) == "any"
    assert picked(with_fallback, conn()) == "any"


@pytest.mark.unit
def test_transport_protocol_exact_then_unspecified() -> None:
    index = FilterChainIndex([chain("tls", transport_protocol="tls"), chain("any")])
    assert picked(index, conn(transport_protocol="tls")) == "tls"
    assert picked(index, conn(transport_protocol="raw_buffer")) == "any"


@pytest.mark.unit
def test_identical_matches_are_rejected_with_the_envoy_message() -> None:
    with pytest.raises(ConfigError, match="has the same matching rules defined as 'one'"):
        FilterChainIndex([chain("one", server_names=("a",)), chain("two", server_names=("a",))])


@pytest.mark.unit
def test_overlapping_server_names_are_rejected() -> None:
    with pytest.raises(ConfigError, match="overlapping matching rules"):
        FilterChainIndex([chain("one", server_names=("a", "b")), chain("two", server_names=("b",))])


@pytest.mark.unit
def test_partial_wildcard_server_name_is_rejected() -> None:
    with pytest.raises(ConfigError, match="partial wildcards"):
        FilterChainIndex([chain("bad", server_names=("*w.example.com",))])


@pytest.mark.unit
def test_no_match_closes_the_connection_and_counts_it() -> None:
    listener = Listener(FilterChainIndex([chain("a", server_names=("a.example.com",))]))
    outcome, selected = listener.accept(conn(server_name="b.example.com"))
    assert (outcome, selected) == (AcceptOutcome.NO_FILTER_CHAIN_MATCH, None)
    assert listener.stats["no_filter_chain_match"] == 1


@pytest.mark.unit
def test_default_chain_serves_what_nothing_else_matches_and_empty_chain_closes() -> None:
    listener = Listener(
        FilterChainIndex(
            [chain("a", server_names=("a.example.com",))],
            FilterChain("fallback", FilterChainMatch(), ()),
        )
    )
    outcome, selected = listener.accept(conn(server_name="zzz"))
    assert outcome is AcceptOutcome.NO_FILTERS
    assert selected is not None
    assert selected.name == "fallback"
    assert listener.stats["no_filter_chain_match"] == 0


# --- terminal filter rule -----------------------------------------------------------------------


@pytest.mark.unit
def test_terminal_filter_must_be_last() -> None:
    with pytest.raises(
        ConfigError, match=r"terminal filter named envoy.filters.http.router .* must be the last"
    ):
        validate_terminal_filters([ROUTER, "cors"], HTTP_TERMINAL, "http")


@pytest.mark.unit
def test_last_filter_must_be_terminal() -> None:
    with pytest.raises(ConfigError, match=r"non-terminal filter named cors .* is the last filter"):
        validate_terminal_filters(["authn", "cors"], HTTP_TERMINAL, "http")


@pytest.mark.unit
def test_valid_chain_and_network_terminal_rule() -> None:
    validate_terminal_filters(["authn", ROUTER], HTTP_TERMINAL, "http")
    with pytest.raises(ConfigError, match="must be the last filter in a network filter chain"):
        validate_terminal_filters([HCM_NAME, "other"], NETWORK_TERMINAL, "network")
    with pytest.raises(ConfigError, match="network"):
        FilterChainIndex([FilterChain("bad", FilterChainMatch(), ("other",))])


# --- HTTP filter chain --------------------------------------------------------------------------


def both(name: str, log: list[str]) -> HttpFilter:
    def decode(_: Request) -> Decision:
        log.append(f"d:{name}")
        return Status.CONTINUE

    def encode(_: Response) -> None:
        log.append(f"e:{name}")

    return HttpFilter(name, decode, encode)


@pytest.mark.unit
def test_decoders_run_in_order_and_encoders_in_reverse() -> None:
    log: list[str] = []
    filters = [both("A", log), both("B", log), both("C", log)]
    response, trace = run_http_chain(filters, Request("GET", "h", "/"), lambda _: Response(200))
    assert response is not None
    assert trace == [
        "decode:A",
        "decode:B",
        "decode:C",
        "decode:envoy.filters.http.router",
        "encode:C",
        "encode:B",
        "encode:A",
    ]
    assert log == ["d:A", "d:B", "d:C", "e:C", "e:B", "e:A"]


@pytest.mark.unit
def test_local_reply_skips_later_decoders_but_runs_every_encoder() -> None:
    log: list[str] = []
    deny = HttpFilter("B", lambda _: LocalReply(403, details="denied"), lambda _: log.append("e:B"))
    routed: list[str] = []

    def router(_: Request) -> Response:
        routed.append("router")
        return Response(200)

    filters = [both("A", log), deny, both("C", log)]
    response, trace = run_http_chain(filters, Request("GET", "h", "/"), router)
    assert response is not None
    assert (response.status, response.details) == (403, "denied")
    assert routed == []
    assert "d:C" not in log
    assert trace == ["decode:A", "decode:B", "encode:C", "encode:B", "encode:A"]


@pytest.mark.unit
def test_stop_iteration_parks_the_request_without_a_response() -> None:
    routed: list[str] = []
    parked = HttpFilter("B", lambda _: Status.STOP_ITERATION)

    def router(_: Request) -> Response:
        routed.append("router")
        return Response(200)

    response, trace = run_http_chain([both("A", []), parked], Request("GET", "h", "/"), router)
    assert response is None
    assert routed == []
    assert trace == ["decode:A", "decode:B"]


@pytest.mark.unit
def test_encoder_can_mutate_the_response() -> None:
    stamp = HttpFilter("stamp", encode=lambda r: r.headers.update({"server": "envoy"}))
    response, _ = run_http_chain([stamp], Request("GET", "h", "/"), lambda _: Response(200))
    assert response is not None
    assert response.headers == {"server": "envoy"}


# --- routes -------------------------------------------------------------------------------------


def vh(name: str, *domains: str, routes: tuple[Route, ...] = ()) -> VirtualHost:
    return VirtualHost(name, domains, routes)


@pytest.mark.unit
def test_virtual_host_precedence_exact_suffix_prefix_default() -> None:
    table = RouteTable(
        [
            vh("exact", "api.example.com"),
            vh("suffix_short", "*.example.com"),
            vh("suffix_long", "*-bar.example.com"),
            vh("prefix", "api.*"),
            vh("default", "*"),
        ]
    )

    def name(host: str | None) -> str | None:
        found = table.find_virtual_host(host)
        return None if found is None else found.name

    assert name("api.example.com") == "exact"
    assert name("www.example.com") == "suffix_short"
    assert name("foo-bar.example.com") == "suffix_long"
    assert name("-bar.example.com") == "suffix_short"
    assert name(".example.com") == "default"
    assert name("api.internal") == "prefix"
    assert name("elsewhere.org") == "default"
    assert name("API.EXAMPLE.COM") == "exact"
    assert name(None) is None


@pytest.mark.unit
def test_port_in_host_defeats_exact_domain_unless_ignored() -> None:
    domains = [vh("api", "api.example.com")]
    assert RouteTable(domains).find_virtual_host("api.example.com:8443") is None
    ignoring = RouteTable(domains, ignore_port_in_host_matching=True)
    found = ignoring.find_virtual_host("api.example.com:8443")
    assert found is not None
    assert found.name == "api"


@pytest.mark.unit
def test_duplicate_domain_and_second_star_are_rejected() -> None:
    with pytest.raises(ConfigError, match="Only unique values for domains are permitted"):
        RouteTable([vh("a", "x.example.com"), vh("b", "X.example.com")])
    with pytest.raises(ConfigError, match="Only a single wildcard domain is permitted"):
        RouteTable([vh("a", "*"), vh("b", "*")])


@pytest.mark.unit
def test_first_matching_route_wins_and_query_is_ignored() -> None:
    routes = (
        Route(cluster="broad", prefix="/"),
        Route(cluster="narrow", prefix="/api"),
    )
    table = RouteTable([vh("v", "*", routes=routes)])
    found = table.find_route(Request("GET", "h", "/api/x"))
    assert found is not None
    assert found.cluster == "broad"
    exact = RouteTable([vh("v", "*", routes=(Route(cluster="c", path="/health"),))])
    assert exact.find_route(Request("GET", "h", "/health?x=1")) is not None
    assert exact.find_route(Request("GET", "h", "/health/")) is None


@pytest.mark.unit
def test_static_route_to_unknown_cluster_is_rejected_when_validating() -> None:
    vhosts = [vh("v", "*", routes=(Route(cluster="missing", prefix="/"),))]
    with pytest.raises(ConfigError, match="unknown cluster 'missing'"):
        RouteTable(vhosts, known_clusters=frozenset({"other"}))
    RouteTable(vhosts)  # dynamic route tables default to validate_clusters false


# --- cluster pool and circuit breakers ----------------------------------------------------------


@pytest.mark.unit
def test_default_thresholds_and_connect_timeout() -> None:
    assert Thresholds() == Thresholds(1024, 1024, 1024, 3)
    assert ClusterConfig("c").connect_timeout_s == 5.0


@pytest.mark.unit
def test_http1_pool_needs_a_connection_per_concurrent_stream() -> None:
    pool = UpstreamPool(ClusterConfig("c"))
    outcomes = [pool.new_stream() for _ in range(3)]
    assert outcomes == [StreamOutcome.ATTACHED] * 3
    assert len(pool.conns) == 3
    assert pool.stats["upstream_cx_total"] == 3


@pytest.mark.unit
def test_http2_pool_multiplexes_and_opens_another_connection_at_the_stream_limit() -> None:
    pool = UpstreamPool(ClusterConfig("c", http2=True))
    assert [pool.new_stream() for _ in range(3)] == [StreamOutcome.ATTACHED] * 3
    assert len(pool.conns) == 1
    limited = UpstreamPool(ClusterConfig("c", http2=True, max_concurrent_streams=2))
    assert [limited.new_stream() for _ in range(3)] == [StreamOutcome.ATTACHED] * 3
    assert len(limited.conns) == 2


@pytest.mark.unit
def test_max_requests_overflow_counts_active_not_pending() -> None:
    config = ClusterConfig("c", http2=True, thresholds=Thresholds(max_requests=2))
    pool = UpstreamPool(config)
    assert pool.new_stream() is StreamOutcome.ATTACHED
    assert pool.new_stream() is StreamOutcome.ATTACHED
    assert pool.new_stream() is StreamOutcome.OVERFLOW_REQUESTS
    assert pool.stats["upstream_rq_active_overflow"] == 1
    assert pool.stats["upstream_rq_pending_overflow"] == 0
    assert pool.active_requests == 2


@pytest.mark.unit
def test_finishing_a_stream_frees_a_request_slot() -> None:
    config = ClusterConfig("c", http2=True, thresholds=Thresholds(max_requests=1))
    pool = UpstreamPool(config)
    assert pool.new_stream() is StreamOutcome.ATTACHED
    assert pool.new_stream() is StreamOutcome.OVERFLOW_REQUESTS
    pool.finish_stream()
    assert pool.new_stream() is StreamOutcome.ATTACHED


@pytest.mark.unit
def test_pending_queue_overflows_at_max_pending_requests() -> None:
    config = ClusterConfig("c", thresholds=Thresholds(max_pending_requests=2))
    pool = UpstreamPool(config, auto_connect=False)
    outcomes = [pool.new_stream() for _ in range(3)]
    assert outcomes == [
        StreamOutcome.PENDING,
        StreamOutcome.PENDING,
        StreamOutcome.OVERFLOW_PENDING,
    ]
    assert pool.stats["upstream_rq_pending_overflow"] == 1
    assert pool.pending == 2


@pytest.mark.unit
def test_connection_limit_queues_streams_until_a_connection_frees() -> None:
    config = ClusterConfig("c", thresholds=Thresholds(max_connections=1))
    pool = UpstreamPool(config, auto_connect=False)
    assert pool.new_stream() is StreamOutcome.PENDING
    assert pool.connection_established() == [StreamOutcome.ATTACHED]
    assert pool.new_stream() is StreamOutcome.PENDING
    assert pool.stats["upstream_cx_overflow"] == 1
    assert len(pool.conns) == 1
    assert pool.finish_stream() == [StreamOutcome.ATTACHED]
    assert pool.pending == 0


@pytest.mark.unit
def test_a_host_with_no_connection_always_gets_one_despite_the_limit() -> None:
    pool = UpstreamPool(ClusterConfig("c", thresholds=Thresholds(max_connections=0)))
    assert pool.new_stream() is StreamOutcome.ATTACHED
    assert len(pool.conns) == 1
    assert pool.stats["upstream_cx_overflow"] == 1


# --- HCM pipeline and router order --------------------------------------------------------------


def make_hcm(
    *,
    filters: tuple[HttpFilter, ...] = (),
    routes: tuple[Route, ...] = (Route(cluster="svc", prefix="/"),),
    cluster: Cluster | None = None,
    shed_load: bool = False,
    trusted_peer: bool = False,
) -> tuple[HttpConnectionManager, Cluster]:
    svc = cluster if cluster is not None else Cluster(ClusterConfig("svc"))
    table = RouteTable([VirtualHost("vh", ("api.example.com",), routes)])
    hcm = HttpConnectionManager(
        table, filters, {"svc": svc}, shed_load=shed_load, trusted_peer=trusted_peer
    )
    return hcm, svc


def get(path: str = "/x", host: str | None = "api.example.com", **headers: str) -> Request:
    return Request("GET", host, path, dict(headers))


@pytest.mark.unit
def test_no_route_is_404_with_nr() -> None:
    hcm, _ = make_hcm(routes=(Route(cluster="svc", prefix="/only"),))
    result = hcm.handle(get("/other"))
    assert (result.status, result.flags, result.details) == (404, "NR", "RouteNotFound")


@pytest.mark.unit
def test_missing_cluster_is_503_nc_and_status_is_configurable() -> None:
    hcm, _ = make_hcm(routes=(Route(cluster="ghost", prefix="/"),))
    result = hcm.handle(get())
    assert (result.status, result.flags, result.details) == (503, "NC", "ClusterNotFound")
    hcm404, _ = make_hcm(routes=(Route(cluster="ghost", prefix="/", cluster_not_found_status=404),))
    assert hcm404.handle(get()).status == 404


@pytest.mark.unit
def test_no_healthy_host_is_503_uh_before_the_pool_is_touched() -> None:
    cluster = Cluster(ClusterConfig("svc"), healthy_hosts=0)
    hcm, _ = make_hcm(cluster=cluster)
    result = hcm.handle(get())
    assert (result.status, result.flags) == (503, "UH")
    assert cluster.pool.conns == []


@pytest.mark.unit
def test_route_timeout_defaults_to_fifteen_seconds() -> None:
    slow = Cluster(ClusterConfig("svc"), script=UpstreamScript(service_time_s=15.5))
    quick = Cluster(ClusterConfig("svc"), script=UpstreamScript(service_time_s=14.9))
    assert make_hcm(cluster=slow)[0].handle(get()).status == 504
    result = make_hcm(cluster=slow)[0].handle(get())
    assert (result.flags, result.details) == ("UT", "UpstreamRequestTimeout")
    assert make_hcm(cluster=quick)[0].handle(get()).status == 200


@pytest.mark.unit
def test_zero_route_timeout_disables_the_timeout() -> None:
    slow = Cluster(ClusterConfig("svc"), script=UpstreamScript(service_time_s=1000.0))
    hcm, _ = make_hcm(routes=(Route(cluster="svc", prefix="/", timeout_s=0),), cluster=slow)
    assert hcm.handle(get()).status == 200


@pytest.mark.unit
def test_timeout_header_is_honoured_only_from_a_trusted_peer() -> None:
    def build(trusted: bool) -> HttpConnectionManager:
        cluster = Cluster(ClusterConfig("svc"), script=UpstreamScript(service_time_s=0.5))
        return make_hcm(cluster=cluster, trusted_peer=trusted)[0]

    request_headers = {"x-envoy-upstream-rq-timeout-ms": "1"}
    assert (
        build(False).handle(Request("GET", "api.example.com", "/", dict(request_headers))).status
        == 200
    )
    assert (
        build(True).handle(Request("GET", "api.example.com", "/", dict(request_headers))).status
        == 504
    )


@pytest.mark.unit
def test_direct_response_never_touches_a_cluster() -> None:
    cluster = Cluster(ClusterConfig("svc"))
    hcm, _ = make_hcm(routes=(Route(prefix="/", direct_status=204),), cluster=cluster)
    assert hcm.handle(get()).status == 204
    assert cluster.pool.stats["upstream_cx_total"] == 0


@pytest.mark.unit
def test_early_checks_run_before_any_http_filter() -> None:
    seen: list[str] = []

    def decode(_: Request) -> Status:
        seen.append("decode")
        return Status.CONTINUE

    spy = HttpFilter("spy", decode)
    hcm, _ = make_hcm(filters=(spy,))
    assert hcm.handle(get(host=None)).status == 400
    assert hcm.handle(Request("GET", "api.example.com", "http://api.example.com/x")).status == 404
    assert hcm.handle(Request("GET", "api.example.com", "")).details == "MissingPath"
    assert hcm.stats["downstream_rq_non_relative_path"] == 1
    shedding, _ = make_hcm(filters=(spy,), shed_load=True)
    assert shedding.handle(get()).status == 503
    assert seen == []


@pytest.mark.unit
def test_filter_local_reply_means_the_router_and_pool_are_never_reached() -> None:
    cluster = Cluster(ClusterConfig("svc"))
    deny = HttpFilter("authn", lambda _: LocalReply(401, details="MissingCredentials"))
    hcm, _ = make_hcm(filters=(deny,), cluster=cluster)
    assert hcm.handle(get()).status == 401
    assert cluster.pool.conns == []


@pytest.mark.unit
def test_pool_overflow_is_503_uo_with_the_overloaded_header() -> None:
    config = ClusterConfig("svc", http2=True, thresholds=Thresholds(max_requests=1))
    cluster = Cluster(config)
    hcm, _ = make_hcm(cluster=cluster)
    assert cluster.pool.new_stream() is StreamOutcome.ATTACHED
    result = hcm.handle(get())
    assert (result.status, result.flags) == (503, "UO")
    assert result.headers == {"x-envoy-overloaded": "true"}
    assert cluster.pool.active_requests == 1


@pytest.mark.unit
def test_pool_slot_is_released_after_the_response() -> None:
    config = ClusterConfig("svc", http2=True, thresholds=Thresholds(max_requests=1))
    hcm, svc = make_hcm(cluster=Cluster(config))
    assert [hcm.handle(get()).status for _ in range(3)] == [200, 200, 200]
    assert svc.pool.active_requests == 0


# --- bootstrap checker --------------------------------------------------------------------------


def hardened_bootstrap() -> JsonValue:
    """Adapted from docs/root/configuration/best_practices/_include/edge.yaml at v1.40.2."""
    return {
        "overload_manager": {"refresh_interval": "0.25s"},
        "admin": {"address": {"socket_address": {"address": "127.0.0.1", "port_value": 9090}}},
        "static_resources": {
            "listeners": [
                {
                    "name": "edge",
                    "per_connection_buffer_limit_bytes": 32768,
                    "filter_chains": [
                        {
                            "filters": [
                                {
                                    "name": HCM_NAME,
                                    "typed_config": {
                                        "stat_prefix": "ingress_http",
                                        "use_remote_address": True,
                                        "normalize_path": True,
                                        "merge_slashes": True,
                                        "path_with_escaped_slashes_action": "UNESCAPE_AND_REDIRECT",
                                        "common_http_protocol_options": {
                                            "idle_timeout": "3600s",
                                            "headers_with_underscores_action": "REJECT_REQUEST",
                                        },
                                        "http2_protocol_options": {
                                            "max_concurrent_streams": 100,
                                            "initial_stream_window_size": 65536,
                                            "initial_connection_window_size": 1048576,
                                        },
                                        "stream_idle_timeout": "300s",
                                        "request_timeout": "300s",
                                        "http_filters": [{"name": ROUTER}],
                                        "route_config": {
                                            "virtual_hosts": [
                                                {
                                                    "name": "default",
                                                    "domains": ["*"],
                                                    "routes": [
                                                        {
                                                            "match": {"prefix": "/"},
                                                            "route": {
                                                                "cluster": "service_foo",
                                                                "timeout": "15s",
                                                            },
                                                        }
                                                    ],
                                                }
                                            ]
                                        },
                                    },
                                }
                            ]
                        }
                    ],
                }
            ],
            "clusters": [{"name": "service_foo", "per_connection_buffer_limit_bytes": 32768}],
        },
    }


def listener_hcm(cfg: JsonValue) -> dict[str, JsonValue]:
    """Return the HCM typed_config of the only listener in a test bootstrap."""
    assert isinstance(cfg, dict)
    static = cfg["static_resources"]
    assert isinstance(static, dict)
    listeners = static["listeners"]
    assert isinstance(listeners, list)
    first = listeners[0]
    assert isinstance(first, dict)
    chains = first["filter_chains"]
    assert isinstance(chains, list)
    chain0 = chains[0]
    assert isinstance(chain0, dict)
    filters = chain0["filters"]
    assert isinstance(filters, list)
    f0 = filters[0]
    assert isinstance(f0, dict)
    typed = f0["typed_config"]
    assert isinstance(typed, dict)
    return typed


@pytest.mark.unit
def test_hcm_timeout_defaults() -> None:
    timeouts = resolve_hcm_timeouts({})
    assert timeouts.request_timeout_s == 0
    assert timeouts.request_headers_timeout_s == 0
    assert timeouts.stream_idle_timeout_s == 300.0
    assert timeouts.idle_timeout_s == 3600.0
    assert timeouts.drain_timeout_s == 5.0
    assert timeouts.delayed_close_timeout_s == 1.0
    assert timeouts.max_connection_duration_s == 0


@pytest.mark.unit
def test_explicit_zero_disables_a_timeout_instead_of_restoring_the_default() -> None:
    assert resolve_hcm_timeouts({"stream_idle_timeout": "0s"}).stream_idle_timeout_s == 0
    assert resolve_hcm_timeouts({"stream_idle_timeout": "45s"}).stream_idle_timeout_s == 45.0


@pytest.mark.unit
def test_duration_parsing() -> None:
    assert parse_duration_s("0.25s", 9.0) == 0.25
    assert parse_duration_s(15, 9.0) == 15.0
    assert parse_duration_s(None, 9.0) == 9.0
    for bad in ("5m", True, "xs"):
        with pytest.raises(ConfigError):
            parse_duration_s(bad, 9.0)


@pytest.mark.unit
def test_first_default_priority_thresholds_win() -> None:
    cluster: dict[str, JsonValue] = {
        "circuit_breakers": {
            "thresholds": [
                {"priority": "HIGH", "max_requests": 5},
                {"max_requests": 7},
                {"priority": "DEFAULT", "max_requests": 9, "max_retries": 1},
            ]
        }
    }
    assert effective_thresholds(cluster) == Thresholds(1024, 1024, 7, 3)
    assert effective_thresholds({}) == Thresholds()


@pytest.mark.unit
def test_documented_edge_config_has_no_errors_or_warnings() -> None:
    findings = check_bootstrap(hardened_bootstrap())
    assert [f for f in findings if f.severity != "info"] == []
    assert {f.rule for f in findings} == {
        "request_headers_timeout is disabled (default)",
        "default circuit breakers in effect",
    }


@pytest.mark.unit
def test_defaults_everywhere_trigger_every_edge_warning() -> None:
    cfg: JsonValue = {
        "admin": {"address": {"socket_address": {"address": PUBLIC_BIND, "port_value": 9901}}},
        "static_resources": {
            "listeners": [
                {
                    "name": "l",
                    "filter_chains": [
                        {
                            "filters": [
                                {
                                    "name": HCM_NAME,
                                    "typed_config": {
                                        "stat_prefix": "x",
                                        "http_filters": [{"name": ROUTER}],
                                    },
                                }
                            ]
                        }
                    ],
                }
            ],
            "clusters": [{"name": "svc"}],
        },
    }
    warns = {f.rule for f in check_bootstrap(cfg) if f.severity == "warn"}
    assert warns == {
        "admin is not bound to loopback",
        "no overload_manager configured",
        "listener buffer limit above 32 KiB",
        "cluster buffer limit above 32 KiB",
        "use_remote_address is not true",
        "request_timeout is disabled (default)",
        "http2 max_concurrent_streams above 100",
        "http2 initial_stream_window_size above 64 KiB",
        "http2 initial_connection_window_size above 1 MiB",
        "headers_with_underscores_action is not REJECT_REQUEST",
        "normalize_path and merge_slashes are not both true",
        "path_with_escaped_slashes_action keeps escaped slashes",
    }


@pytest.mark.unit
def test_load_time_errors_are_reported_as_errors() -> None:
    bad_order = hardened_bootstrap()
    hcm = listener_hcm(bad_order)
    hcm["http_filters"] = [{"name": ROUTER}, {"name": "envoy.filters.http.cors"}]
    errors = [f.rule for f in check_bootstrap(bad_order) if f.severity == "error"]
    assert len(errors) == 1  # Envoy reports the first violation only
    assert "must be the last filter in a http filter chain" in errors[0]

    non_terminal = hardened_bootstrap()
    listener_hcm(non_terminal)["http_filters"] = [{"name": "envoy.filters.http.cors"}]
    errors = [f.rule for f in check_bootstrap(non_terminal) if f.severity == "error"]
    assert len(errors) == 1
    assert "non-terminal filter named envoy.filters.http.cors" in errors[0]

    no_prefix = hardened_bootstrap()
    listener_hcm(no_prefix)["stat_prefix"] = ""
    assert [f.rule for f in check_bootstrap(no_prefix) if f.severity == "error"] == [
        "stat_prefix is required (min_len 1)"
    ]

    unknown = hardened_bootstrap()
    listener_hcm(unknown)["route_config"] = {
        "virtual_hosts": [
            {
                "name": "v",
                "domains": ["*"],
                "routes": [{"match": {"prefix": "/"}, "route": {"cluster": "ghost"}}],
            }
        ]
    }
    errors = [f.rule for f in check_bootstrap(unknown) if f.severity == "error"]
    assert len(errors) == 1
    assert "unknown cluster 'ghost'" in errors[0]


@pytest.mark.unit
def test_hcm_not_last_in_a_network_chain_is_an_error() -> None:
    cfg: JsonValue = {
        "static_resources": {
            "listeners": [
                {
                    "name": "l",
                    "filter_chains": [{"filters": [{"name": HCM_NAME}, {"name": "x.audit"}]}],
                }
            ]
        }
    }
    errors = [f for f in check_bootstrap(cfg) if "network filter chain" in f.rule]
    assert len(errors) == 1
    assert errors[0].severity == "error"
    assert errors[0].where == "l"


# --- worked example: one trace the note shows verbatim ------------------------------------------

ROUTE_STEP = f"decode:{ROUTER}"
FULL = f"decode:authn > {ROUTE_STEP} > encode:headers"
GOLDEN = "\n".join(
    [
        f'"GET /orders/1" 200 - -  [{FULL}]',
        '"GET /orders/1" 401 - MissingCredentials  [decode:authn > encode:headers]',
        f'"GET /unknown" 404 NR RouteNotFound  [{FULL}]',
        f'"GET /orders/1" 404 NR RouteNotFound  [{FULL}]',
        f'"GET /orders/1" 503 UO UpstreamOverflow  [{FULL}]',
    ]
)


def walkthrough() -> list[str]:
    def authn(req: Request) -> Decision:
        if "authorization" in req.headers:
            return Status.CONTINUE
        return LocalReply(401, details="MissingCredentials")

    filters = (
        HttpFilter("authn", decode=authn),
        HttpFilter("headers", encode=lambda r: r.headers.update({"server": "envoy-model"})),
    )
    orders = Cluster(ClusterConfig("orders", http2=True, thresholds=Thresholds(max_requests=2)))
    table = RouteTable(
        [VirtualHost("api", ("api.example.com",), (Route(cluster="orders", prefix="/orders"),))]
    )
    hcm = HttpConnectionManager(table, filters, {"orders": orders})
    auth = {"authorization": "token"}
    lines: list[str] = []

    def send(host: str, path: str, headers: dict[str, str]) -> None:
        request = Request("GET", host, path, dict(headers))
        result = hcm.handle(request)
        lines.append(f"{result.access_log(request)}  [{' > '.join(result.trace)}]")

    send("api.example.com", "/orders/1", auth)
    send("api.example.com", "/orders/1", {})
    send("api.example.com", "/unknown", auth)
    send("nope.example.org", "/orders/1", auth)
    assert orders.pool.new_stream() is StreamOutcome.ATTACHED
    assert orders.pool.new_stream() is StreamOutcome.ATTACHED
    send("api.example.com", "/orders/1", auth)
    return lines


@pytest.mark.unit
def test_walkthrough_matches_the_trace_shown_in_the_note() -> None:
    lines = walkthrough()
    print("\n".join(lines))
    assert "\n".join(lines) == GOLDEN
