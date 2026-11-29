---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://api.github.com/repos/envoyproxy/envoy/releases/latest"
  - "https://api.github.com/repos/envoyproxy/envoy/security-advisories"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/intro/threading_model.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/listeners/listeners.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/listeners/listener_filters.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/http/http_filters.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/circuit_breaking.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/cluster_manager.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/connection_pooling.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/operations/draining.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/operations/dynamic_configuration.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/operations/init.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/security/threat_model.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/best_practices/edge.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/best_practices/_include/edge.yaml"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/faq/configuration/timeouts.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_filters/router_filter.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/listeners/stats.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/operations/admin.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/listener/v3/listener.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/listener/v3/listener_components.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/cluster/v3/cluster.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/cluster/v3/circuit_breaker.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/core/v3/protocol.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route_components.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/bootstrap/v3/bootstrap.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/upstreams/http/v3/http_protocol_options.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/envoy/http/filter.h"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/listener_manager/filter_chain_manager_impl.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/listener_manager/active_stream_listener_base.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/listener_manager/active_tcp_socket.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/listener_manager/listener_impl.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/listener_manager/listener_manager_impl.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/config/utility.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/conn_manager_impl.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/conn_manager_utility.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/conn_manager_config.h"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/filter_manager.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/filter_chain_helper.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/utility.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/filters/network/http_connection_manager/config.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/router/router.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/router/config_impl.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/conn_pool/conn_pool_base.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/stream_info/utility.h"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-2w8w-rfw7-8gg4"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-m745-gh6x-349x"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-77x5-xqjg-hprq"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-22m2-hvr2-xqc8"
  - "https://github.com/envoyproxy/envoy/security/advisories/GHSA-ffhv-fvxq-r6mf"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/.bazelrc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/bazel/envoy_internal.bzl"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/ci/do_ci.sh"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/router/router.h"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/common/http/filter_chain_helper.h"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.18.0/api/envoy/config/core/v3/protocol.proto"
  - "https://api.github.com/repos/envoyproxy/envoy/security-advisories/GHSA-ffhv-fvxq-r6mf"
  - "https://www.rfc-editor.org/rfc/rfc9113.txt"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc3986.html"
  - "https://www.rfc-editor.org/rfc/rfc6066.html"
  - "https://www.rfc-editor.org/rfc/rfc7301.html"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
---

# Envoy Proxy (v1.40.2) Internals for API Engineers: Listeners, HTTP Connection Manager (HCM), L7 HTTP Filters, Routes, and Upstream Clusters

> [!summary] Claim
> Envoy turns a connection into a response through five independent, ordered decisions - which filter chain (a no-backtracking descent over port, IP, SNI, transport, and ALPN), which codec and header sanitation in the HTTP Connection Manager (HCM), which virtual host and route, which HTTP filters (decoders in order, encoders in reverse, router last), and which cluster, host, and pooled connection under per-cluster circuit-breaker limits - and every default on that path (15 s route timeout, 5 min stream idle timeout, 1 MiB buffers, 1024-wide breakers) is tuned for a service mesh, so an edge deployment is safe only after you override them.

Part of [API Gateways Proxies and Edge Architecture](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: a worker thread accepts the socket, runs listener filters, selects one filter chain, and builds its network filters; the HCM codec produces streams, each stream resolves a route and runs the HTTP filter chain, and the router filter picks a cluster, a host, and a pooled connection (as of 2026-11, Envoy v1.40.2).
- Contract rule: the last filter of every chain must be terminal and a terminal filter must be last (each filter factory declares its own terminal-ness; for example `envoy.filters.network.http_connection_manager` and `envoy.filters.network.tcp_proxy` for network chains, `envoy.filters.http.router` for HTTP chains); decoders run in configured order, encoders in reverse, and a local reply still runs through the whole encoder chain.
- Trap: nothing about Envoy's defaults is edge-safe - the upstream says so in its threat model - so `request_timeout` is disabled, the route timeout is a hard 15 s that kills long streaming responses, listener buffers are 1 MiB, `use_remote_address` is false, and `x-envoy-upstream-rq-timeout-ms` from a client is honored whenever the peer is considered internal.
- Portability: the model in the lab is stdlib Python verified here on CPython 3.14.6 only; the Envoy facts come from reading v1.40.2 source and protos, not from running Envoy, and defaults differ across Envoy releases (for example the HTTP/2 `max_concurrent_streams` default is 1024 at v1.40.2 but 2147483647 in the v1.18.0 `protocol.proto`).
- When not to use it: do not put Envoy where a managed L7 load balancer or plain `nginx` already meets the need and nobody can own xDS, filter ordering, and per-release default drift; do not use its circuit breakers as a substitute for retry budgets or outlier detection.

## Mental model

```mermaid
flowchart TD
    A["Accepted socket<br/>(worker thread)"] --> LF["Listener filters<br/>tls_inspector, proxy_protocol<br/>15 s listener_filters_timeout"]
    LF --> FC{"Filter chain match<br/>port, IP, SNI, transport, ALPN<br/>no backtracking"}
    FC -->|"no match, no default"| X1["Close<br/>no_filter_chain_match++"]
    FC -->|"chain found"| NF["Network filters<br/>last one is terminal"]
    NF --> HCM["HCM codec<br/>AUTO: ALPN or h2 preface"]
    HCM --> PRE["Pre-filter checks<br/>overload, Host, path, normalize<br/>XFF and x-envoy-* sanitation"]
    PRE --> RT["Route resolve<br/>virtual host, first matching route"]
    RT --> DEC["Decoder filters<br/>configured order"]
    DEC --> RTR["Router filter<br/>cluster, timeout, host choice"]
    RTR --> POOL["Cluster pool<br/>breakers: cx, pending, requests"]
    POOL --> UP["Upstream host"]
    UP --> ENC["Encoder filters<br/>reverse order"]
    DEC -->|"local reply"| ENC
    RTR -->|"NR, NC, UH, UO, UT"| ENC
    ENC --> OUT["Response to client"]
```

A connection never leaves the worker thread that accepted it, so the left half of the diagram runs without locks; the cluster manager is thread-local, and the circuit-breaker counters, which all workers share, are the notable exception.
The filter chain is chosen once per connection and fixed for its life, whereas the route, the filter chain of HTTP filters, and the upstream host are chosen again for every stream.
The HCM does its own checks and header sanitation before any HTTP filter exists, which is why an overloaded Envoy answers `503` without building a filter chain at all.
The outcomes labelled at the router are local replies: the router never calls upstream for `NR` (no route), `NC` (no cluster), `UH` (no healthy upstream), or `UO` (breaker overflow), yet the encoder chain, access log, and stats still see them.
The lab model in [implementation](../labs/src/api_labs/f17_api_gateways_proxies_and_edge_architecture/envoy_proxy_internals.py) reproduces each box except sockets, threads, TLS, xDS, and load balancing.

## How it works

### Process, threads, and where state lives

Envoy is one process with a main thread, `--concurrency` worker threads, and a file-flusher thread (Envoy docs, threading_model.rst, "High-Level Overview").
The main thread does xDS, stats flushing, the admin listener, and signals; it does not carry traffic.
A connection is bound to one worker for its whole lifetime, and each worker runs its own `Event::Dispatcher` loop (threading_model.rst, "Listener connection balancing", "Dispatcher").
Shared configuration reaches workers by "posting" closures; each worker keeps a thread-local copy reached by slot index, which is how the cluster manager stays lock-free on the data path (threading_model.rst, "Thread Local Storage (TLS)").
By default workers do not coordinate accepts; `enable_reuse_port` defaults to true, giving one socket per worker on Linux, while on macOS and Windows TCP `SO_REUSEPORT` is force-disabled and the workers share one socket (envoy v1.40.2 api/envoy/config/listener/v3/listener.proto, `Listener.enable_reuse_port`).
`connection_balance_config` with `ExactBalance` holds a lock on every accept to balance a few long-lived connections, such as mesh gRPC egress, at the price of accept throughput (listener.proto, `ConnectionBalanceConfig.ExactBalance`).
Circuit-breaker limits are the exception to thread-locality: workers share them, and the doc warns the implementation is eventually consistent, so races can briefly exceed a limit (circuit_breaking.rst).

### Configuration lifecycle: static, xDS, warming, draining

A fully static bootstrap needs hot restart to change; xDS layers on `LDS`, `RDS`, `CDS`, `EDS`, `VHDS`, `SRDS`, `SDS`, `RTDS`, and `ECDS` (dynamic_configuration.rst).
Startup order is fixed: static and DNS clusters, predefined `EDS` clusters, `CDS` (waiting one response or failure for a bounded `initial_fetch_timeout`), then `RDS` and `LDS`, and only then do listeners accept (init.rst).
Adding a listener through LDS repeats this as listener warming (init.rst).
A new cluster does not exist for routing until warmed by its first service-discovery result and, if configured, an active health-check round, so a route to a cold cluster returns `404` or `503` depending on configuration (cluster_manager.rst, "Cluster warming").
An updated cluster keeps serving until the new one is warm and then swaps atomically, but a `CDS` update drains and reconnects every connection pool of that cluster, which `EDS` host changes do not (dynamic_configuration.rst, "CDS").
A listener update that changes only filter chains is a filter-chain-only update: removed chains drain their connections, a protobuf-equal chain survives with open connections, and a metadata change forces a full listener drain (listener_filters.rst, "Filter chain only update").
Drain triggers are hot restart, `drain_listeners?graceful`, `healthcheck/fail`, and LDS modification or removal; the HCM adds `Connection: close` on HTTP/1, sends `GOAWAY` on HTTP/2, and closes after the delayed-close period (draining.rst).
RFC 9113 Section 6.8 describes the graceful two-`GOAWAY` shutdown that `drain_timeout` paces: first a `GOAWAY` with last stream id 2^31-1, then a final one after the grace period.

### Listener: accept, listener filters, buffers

A TCP listener accepts sockets and runs its ordered listener filters before any connection object exists (listener.proto, `Listener.listener_filters`).
Listener filters such as `envoy.filters.listener.tls_inspector` and the PROXY protocol filter fill the metadata that filter-chain matching reads: SNI, ALPN, transport protocol, and the recovered source address (listener_components.proto, `FilterChainMatch`).
If no listener filter sets a transport protocol, the socket is labelled `raw_buffer` (envoy v1.40.2 source/common/listener_manager/active_tcp_socket.cc, `ActiveTcpSocket::newConnection`).
`listener_filters_timeout` defaults to 15 s (listener_impl.cc, `PROTOBUF_GET_MS_OR_DEFAULT(config, listener_filters_timeout, 15000)`); on expiry the socket is closed and `downstream_pre_cx_timeout` increments, unless `continue_on_listener_filters_timeout` creates the connection anyway (active_tcp_socket.cc, `ActiveTcpSocket::onTimeout`).
`per_connection_buffer_limit_bytes` defaults to 1 MiB and is a soft limit applied to the new connection's read and write buffers (listener_impl.cc; listener.proto); `per_connection_buffer_high_watermark_timeout` optionally closes a connection that stays above the high watermark.
`tcp_backlog_size` defaults to `net.core.somaxconn` on Linux and 128 elsewhere, and `max_connections_to_accept_per_socket_event`, when unset, accepts everything pending per event; the proto recommends lowering it for overload management (listener.proto).
The accept-path counters are `downstream_cx_overflow` (listener limit), `downstream_global_cx_overflow` (global limit), `downstream_cx_overload_reject`, and `no_filter_chain_match` (listeners stats.rst).

### Filter chain selection

`FilterChainMatch` has nine criteria in a fixed order: destination port, destination IP, server name, transport protocol, application protocols, directly connected source IP, source type, source IP, and source port (listener_components.proto).
Within each criterion the most specific value wins, and a chain that does not specify the criterion matches last.
The implementation is a nested-map descent built once per listener in `FilterChainManagerImpl`, and the descent never backtracks (filter_chain_manager_impl.cc, `findFilterChain`, `findFilterChainForServerName`, `findFilterChainForApplicationProtocols`).
Two consequences are easy to miss and are tested in the lab.
First, if a specific destination-port bucket exists but nothing inside it matches, `findFilterChain` returns the default chain and never tries the catch-all port-0 bucket (source comment: "Instead of matching catch-all port 0, the fallback filter chain is returned").
Second, an exact `server_names` hit commits to that bucket: if its transport or ALPN level then fails, a wildcard chain that would have matched is not consulted.

Server-name resolution expects an already lowercased SNI (it asserts this, and configured `server_names` are lowercased at load), tries the exact name, then `.example.com` and `.com` for `www.example.com`, then the chains with no `server_names` (filter_chain_manager_impl.cc, `findFilterChainForServerName`).
So `*.example.com` does not match `example.com`, and a partial wildcard such as `*w.example.com` is rejected at load with `partial wildcards are not supported in "server_names"` (filter_chain_manager_impl.cc, `setupFilterChainMatcher`).
ALPN is tried in the client's offered order, and the first offered protocol that has a bucket wins, so `h2` versus `http/1.1` is decided by client preference, not by configuration order (`findFilterChainForApplicationProtocols`).
SNI and ALPN are only known if a listener filter such as `tls_inspector` read the ClientHello (RFC 6066 Section 3 for SNI, RFC 7301 Section 3.1 for ALPN); without it `server_names` never matches.
The proto itself warns that matching ALPN values other than `h2` "is going to lead to a lot of false negatives" (listener_components.proto).

Load-time validation rejects an ambiguous table with two distinct messages: identical `FilterChainMatch` messages fail with `filter chain '<a>' has the same matching rules defined as '<b>'`, and chains that collide on an expanded leaf fail with `multiple filter chains with overlapping matching rules are defined` (filter_chain_manager_impl.cc, `verifyNoDuplicateMatchers`, `addFilterChainForSourcePorts`).
A listener can instead use the `filter_chain_matcher` (Matcher API), which requires every chain to have a unique non-empty `name`, ignores `filter_chain_match`, and permanently binds each connection to the chain it first matched (listener.proto, `Listener.filter_chain_matcher`; filter_chain_manager_impl.cc, `setupFilterChainMatcher`).
When nothing matches and there is no `default_filter_chain`, `ActiveStreamListenerBase::newConnection` increments `no_filter_chain_match`, sets the `NR` response flag with the `FilterChainNotFound` detail, logs, and closes the socket; when the chosen chain builds zero network filters the connection is closed with reason `no_filters` (active_stream_listener_base.cc).
`transport_socket_connect_timeout` on the chain bounds the TLS handshake (listener_components.proto, `FilterChain.transport_socket_connect_timeout`).

### Network filters and the terminal rule

Network filters are read, write, or read/write, and an ordered list per chain processes bytes and connection events (listener_filters.rst, "Network (L3/L4) filters").
`Config::Utility::validateTerminalFilters` enforces both directions at load: a terminal filter that is not last fails with `terminal filter named <n> of type <t> must be the last filter in a <chain-type> filter chain`, and a non-terminal last filter fails with `non-terminal filter named <n> of type <t> is the last filter in a <chain-type> filter chain` (source/common/config/utility.cc).
It is called for the network chain (listener_manager_impl.cc) and for the HTTP chain (source/common/http/filter_chain_helper.h), with terminal-ness taken from each factory's `isTerminalFilterByProto`, so the HCM or `tcp_proxy` ends a network chain and `envoy.filters.http.router` ends the HTTP chain; the lab model hard-codes those three names.
The validator reports only the first violation it meets.
`tcp_proxy` is another terminal network filter and respects each cluster's `max_connections` through the cluster's resource manager (listener_filters.rst, "TCP proxy filter").

### HCM: codec, stream lifecycle, and pre-filter checks

`codec_type` is `AUTO`, `HTTP1`, `HTTP2`, or `HTTP3`; `HTTP1` and `HTTP2` assume that protocol with no negotiation, and prior knowledge h2c is allowed (http_connection_manager.proto, `CodecType`).
`AUTO` creates an HTTP/2 codec if the connection's ALPN result is `h2`, or, only when no ALPN protocol was negotiated, if the first bytes begin with the HTTP/2 client preface, and otherwise HTTP/1; it never creates HTTP/3 (conn_manager_utility.cc, `determineNextProtocol`, `autoCreateCodec`).
The preface is the 24 octets `PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n` (RFC 9113 Section 3.4); a source comment says a partial preface in the first read is ignored because public traffic uses ALPN.
`HTTP3` fails at load with `HTTP/3 codec configured on non-QUIC listener.` off a QUIC listener or `HTTP3 configured but not enabled in the build.` without QUIC, and a QUIC listener rejects any other codec with `Non-HTTP/3 codec configured on QUIC listener.` (config.cc, `HttpConnectionManagerConfig`).

`ActiveStream::decodeHeaders` runs a fixed sequence before any HTTP filter sees the request (envoy v1.40.2 source/common/http/conn_manager_impl.cc, `ActiveStream::decodeHeaders`):

1. The request-header timer is disarmed and `validateHeaders` runs.
2. The route-config snapshot is taken, and if the overload manager is shedding (`envoy.overload_actions.stop_accepting_requests`) the stream gets `503` with body `envoy overloaded`, the filter chain is not even created, and `downstream_rq_overload_close` increments.
3. `Expect: 100-continue` is answered by the HCM itself unless `proxy_100_continue` is set, and the header is removed.
4. A missing `Host` gives `400`, invalid headers give `400`, an empty `:path` gives `404`, and a `:path` that does not start with `/` gives `404` (`downstream_rq_non_relative_path`).
5. In builds without the universal header validator, path normalization runs: a rejected path is `400`, and `UNESCAPE_AND_REDIRECT` answers `307` with `Location`, except for gRPC, which is rejected because gRPC clients do not follow redirects.
6. `mutateRequestHeaders` applies XFF, scheme, internal/external classification, and sanitation (below).
7. `refreshCachedRoute` resolves the route, then the downstream filter chain is created; an upgrade request on a route that does not allow it gets `403` and the connection is drained after the response.
8. Only then does `FilterManager::decodeHeaders` start the decoder filters.

A source TODO in the same function notes that with no filters at all the HCM "returns no response if there is no router filter", which is why the terminal-filter rule exists.

Header sanitation in `ConnectionManagerUtility::mutateRequestHeaders` is where trust is decided.
With `use_remote_address: true` the HCM appends the immediate peer to `x-forwarded-for` (unless `skip_xff_append`), takes the client address from the `xff_num_trusted_hops` entry from the right of XFF if configured, and overwrites an untrusted `x-forwarded-proto`; a request that arrives already carrying `x-forwarded-for` is then never classified as internal, because trusted-address checks are allowed only when the incoming XFF is absent.
With it false the HCM trusts the incoming XFF and any `original_ip_detection_extensions`, and a request with no usable address is never classified as internal.
A request is `internal` only if the final address is in `internal_address_config`; in v1.40.2 an absent config is `DefaultInternalAddressConfig`, whose `isInternalAddress` returns false (conn_manager_config.h), and the proto warns that since Envoy 1.33.0 no IP is trusted by default.
For a non-internal request `cleanInternalHeaders` strips, among others, the retry and timeout controls `x-envoy-upstream-rq-timeout-ms`, `x-envoy-upstream-rq-per-try-timeout-ms`, `x-envoy-max-retries`, `x-envoy-retry-on`, `x-envoy-retry-grpc-on`, and `x-envoy-expected-rq-timeout-ms`; for an edge request it also strips the downstream-service-cluster and original-path headers (conn_manager_utility.cc).
An internal request keeps all of them, so a client that can reach Envoy from an address you declared internal can set its own timeout and retry policy; this is the shape of GHSA-ffhv-fvxq-r6mf (CVE-2024-45806), where RFC 1918 ranges were internal by default; its patched releases 1.31.2, 1.30.6, 1.29.9, and 1.28.7 only added the runtime guard `envoy.reloadable_features.explicit_internal_address_config`, false by default, so they still trusted RFC 1918 until the default changed (1.33.0 per the proto warning).
See [[Forwarded-Header-RFC-7239-and-X-Forwarded-For-Spoofing]] for the general XFF threat and [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]] for cross-tier normalization.

Path-handling defaults matter for authorization.
`normalize_path` is a `BoolValue` whose absent value falls back to the runtime key `http_connection_manager.normalize_path` with a default of 100% only in builds compiled with `ENVOY_NORMALIZE_PATH_BY_DEFAULT` and 0% otherwise, `merge_slashes` defaults to false, and `path_with_escaped_slashes_action` defaults to `KEEP_UNCHANGED` (config.cc; http_connection_manager.proto).
The macro comes from `--define=path_normalization_by_default=true` (bazel/envoy_internal.bzl, `_envoy_select_path_normalization_by_default`), which v1.40.2 sets only under `build:compile-time-options` in `.bazelrc`, a target that `ci/do_ci.sh` says "doesn't go into CI but is available for developer convenience", so release builds leave `normalize_path` off unless you set it.

### HCM timeouts and limits

| Timeout | Scope and default | What fires |
| --- | --- | --- |
| `request_headers_timeout` | headers only, disabled | stream cancelled; `408` or `504` by `maybeRequestTimeoutCode` |
| `request_timeout` | whole request until last byte sent upstream or response starts, disabled | same |
| `stream_idle_timeout` | no event on the stream, 5 min | local reply or reset |
| `common_http_protocol_options.idle_timeout` | connection with no streams, 1 h | close, or h2 drain |
| `max_connection_duration` | connection age, unlimited | drain sequence |
| `drain_timeout` | gap between the two h2 `GOAWAY`s, 5 s | final `GOAWAY` |
| `delayed_close_timeout` | wait for the peer's FIN after a local close, 1 s | socket close |
| `max_stream_duration` | stream lifetime, unset | `408` or `504`, gRPC `DeadlineExceeded` |

The `HCM idle_timeout` field is reserved and removed; the connection idle timeout lives in `common_http_protocol_options` (http_connection_manager.proto, `reserved "idle_timeout"`; protocol.proto, `HttpProtocolOptions.idle_timeout`).
The status chosen for a stream-level timeout is `Utility::maybeRequestTimeoutCode(remote_decode_complete)`: `504` if the downstream request was fully received, otherwise `408` (source/common/http/utility.cc), even though the proto comment for `stream_idle_timeout` mentions only `408`.
`delayed_close_timeout` exists to avoid a race in which a client fails to read the final response after a `write()` error; setting it to 0 disables delayed close (http_connection_manager.proto).
Header limits: `max_request_headers_kb` defaults to 60 KiB with a 8192 KiB ceiling and yields `431`; `max_headers_count` defaults to 100 and yields `431` on HTTP/1.x or a stream reset on HTTP/2 (http_connection_manager.proto; protocol.proto).
The HTTP/2 flood defenses default to `max_outbound_frames` 10000, `max_outbound_control_frames` 1000, `max_consecutive_inbound_frames_with_empty_payload` 1, `max_inbound_priority_frames_per_stream` 100, and `max_inbound_window_update_frames_per_data_frame_sent` 10, and nghttp2 servers rate-limit `RST_STREAM` with a burst of 1000 and a refill of 33 per second as protection against CVE-2023-44487 (protocol.proto, `Http2ProtocolOptions`).
The v1.40.2 HTTP/2 defaults are `max_concurrent_streams` 1024, `initial_stream_window_size` 16 MiB, `initial_connection_window_size` 24 MiB, and `hpack_table_size` 4096 (protocol.proto), versus the edge guidance of 100, 64 KiB, and 1 MiB (edge.rst).
See [[HTTP-2-Binary-Framing-and-Stream-State-Machine]], [[HTTP-2-Flow-Control-and-Window-Update-Mechanics]], and [[HPACK-Header-Compression-and-Dynamic-Table-Security]] for what those fields control on the wire.

### HTTP filters: ordering, statuses, and local replies

Given `http_filters: [A, B, C]`, decoders run A, B, C and encoders run C, B, A (http_filters.rst, "Filter ordering").
Every decoder callback returns a status: for headers `Continue`, `StopIteration`, `ContinueAndDontEndStream`, `StopAllIterationAndBuffer`, or `StopAllIterationAndWatermark`, and for data `Continue`, `StopIterationAndBuffer`, `StopIterationAndWatermark`, or `StopIterationNoBuffer` (envoy v1.40.2 envoy/http/filter.h).
`StopAllIterationAndBuffer` buffers body for later; if the buffer limit is exceeded the request path answers `413` and the response path `500` (filter.h).
The `FilterManager` loop stops at the first filter that does not continue, unless it is the last filter (filter_manager.cc, `FilterManager::decodeHeaders`).

A local reply (`sendLocalReply`) has three paths depending on how far the response has progressed (filter_manager.cc, `DownstreamFilterManager::sendLocalReply`):

- If no response has started, the reply is built and sent through the encoder filter chain from its beginning, so encoders configured after the replying filter still see it.
- If only the start of a response has been processed but no non-1xx headers were encoded, the reply goes straight to the codec to avoid corrupting filter state machines.
- If response headers were already sent, the only option left is to reset the stream.

The lab test `test_local_reply_skips_later_decoders_but_runs_every_encoder` pins the first path.
A downstream filter can mutate the cached route with `setRoute` or `clearRouteCache`, and the docs warn that clearing the cache recomputes route matching after earlier route-dependent authorization filters (RBAC, `ext_authz`, JWT) have already run, which is a security-relevant ordering hazard (http_filters.rst, "Security Considerations").
The upstream-side HTTP filter chain, if configured, must end with the `UpstreamCodec` filter (filter_chain_helper.cc, `checkUpstreamHttpFiltersList`).
Authorization and rate-limit filters are covered in [[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]].

### Virtual hosts and routes

Virtual host selection uses the `Host` (or `:authority`) value, lowercased, in the order exact name, longest suffix wildcard (`*.foo.com`, `*-bar.foo.com`), longest prefix wildcard (`foo.*`), then `*` (route_components.proto, `VirtualHost.domains`; config_impl.cc, `RouteMatcher::findVirtualHost`, `findWildcardVirtualHost`).
A wildcard never matches the empty string, so `*.foo.com` does not match `.foo.com`, and a duplicate domain or a second `*` fails at load with `Only unique values for domains are permitted` or `Only a single wildcard domain is permitted` (config_impl.cc, `RouteMatcher::create`).
By default the port in `Host` is part of the match, so `api.example.com:8443` does not match a vhost listing `api.example.com`; set `ignore_port_in_host_matching` on the route configuration to ignore it (route.proto; config_impl.cc).
Within a virtual host the first matching route wins, so order is semantics; `RouteMatch` takes one path form (`prefix`, `path`, `safe_regex`, `path_separated_prefix`, `connect_matcher`, or a `path_match_policy`) plus optional `case_sensitive`, `headers`, `query_parameters`, `runtime_fraction`, `grpc`, and `tls_context` predicates, all of which must hold (route_components.proto, `RouteMatch`).
A `RouteConfiguration` has `validate_clusters`, which defaults to true for a static `route_config` and false for `rds`, and a route to an unknown cluster is then caught at runtime by the router (route.proto, `validate_clusters`).
`RouteAction.timeout` defaults to 15 s, covers the span from the end of the downstream request to the end of the upstream response including retries, and 0 disables it; the FAQ stresses that it starts only once the request is complete, so it does not bound streaming requests (route_components.proto; faq timeouts.rst, "Route timeouts").
Route-level `retry_policy.num_retries` defaults to 1, per-try timeouts are ignored if they are at least the global timeout, and the default back-off is jittered exponential with base 25 ms and cap 250 ms (route_components.proto, `RetryPolicy`; router_filter.rst; router.cc, `FilterUtility::finalTimeout`).
Retry and timeout interaction across hops is the subject of [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]], and mirroring is covered in [[Shadow-Traffic-Dark-Launches-and-Request-Mirroring-at-the-Gateway]].

### The router filter's decision order

`Filter::decodeHeaders` in `router.cc` is the last decoder and decides in this order (envoy v1.40.2 source/common/router/router.cc, `Filter::decodeHeaders`):

1. No route: `404`, response flag `NR`, detail `RouteNotFound`, and `no_route` increments.
2. A direct-response route: respond with the configured status and body, add `Location` for `201` or 3xx, and never touch a cluster.
3. Cluster lookup in the thread-local cluster manager: absent gives `NC` and the route's `cluster_not_found_response_code`, which is `503 Service Unavailable` unless set to `404` or `500` (route_components.proto, `RouteAction.ClusterNotFoundResponseCode`).
4. Cluster maintenance mode: `503` `maintenance mode` with `x-envoy-overloaded` and flag `UO`.
5. The final timeout is computed by `FilterUtility::finalTimeout`: the route timeout, or for gRPC the `grpc-timeout` capped by `max_grpc_timeout`, then overridden by `x-envoy-upstream-rq-timeout-ms` if still present, and a per-try timeout at or above the global one is dropped.
6. `finalizeRequestHeaders` applies host and path rewrites and `request_headers_to_add` before host selection, so those headers can influence load balancing.
7. Host selection (`cluster->chooseHost`) and pool creation: no host gives `503`, flag `UH`, body `no healthy upstream`.
8. The stream is handed to the pool; a pool `Overflow` reset becomes `503` with flag `UO` and `x-envoy-overloaded`, and a router-level timeout becomes `504` with flag `UT` (`timeout_response_code_` defaults to `Http::Code::GatewayTimeout` in router.h).

Resets from pool overflow are deliberately not reported to outlier detection, because a cluster-wide resource limit says nothing about one host (router.cc, `Filter::onUpstreamReset` comment citing envoy issue 25487); see [[Envoy-Outlier-Detection-Passive-Health-Checking-and-Panic-Thresholds]] for the host-level side.
Which host is chosen is the load-balancing policy's job: [[Load-Balancing-Algorithms-Round-Robin-Least-Request-P2C-and-Consistent-Hashing]].

### Clusters, connection pools, and circuit breakers

A `Cluster` has a discovery type (`STATIC`, `STRICT_DNS`, `LOGICAL_DNS`, `EDS`, `ORIGINAL_DST`), a `connect_timeout` (default 5 s, and for upstream TLS it includes the handshake), `per_connection_buffer_limit_bytes` (default 1 MiB), an `lb_policy`, `circuit_breakers`, health checking, and outlier detection (cluster.proto; faq timeouts.rst).
The DNS cluster fields `dns_refresh_rate` and friends are deprecated in favor of the `cluster_type` extension with `DnsCluster` at v1.40.2 (cluster.proto).
Upstream HTTP/2 is never used by default: the deprecated cluster field `http2_protocol_options` says that "Envoy only supports prior knowledge for upstream connections" and must be set even with TLS and ALPN, and its replacement is `typed_extension_protocol_options` keyed by `envoy.extensions.upstreams.http.v3.HttpProtocolOptions` with `explicit_http_config` (prior knowledge), `use_downstream_protocol_config`, or `auto_config`, which negotiates `h2,http/1.1` by ALPN and needs an ALPN-capable transport socket (cluster.proto; http_protocol_options.proto, `AutoHttpConfig`).
A gRPC upstream therefore needs `explicit_http_config` with HTTP/2 or `auto_config` over TLS; see [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]].

Each host in each cluster has one or more connection pools, with separate pools per routing priority, socket options, transport-socket options, and hashable downstream filter-state objects (connection_pooling.rst, "Number of connection pools").
The HTTP/1.1 pool uses one stream per connection and no pipelining, so a severed connection resets exactly one request; the HTTP/2 pool multiplexes up to `max_concurrent_streams` and `max_requests_per_connection`, opens more connections only when needed, drains a connection on `GOAWAY`, and marks a saturated connection busy (connection_pooling.rst).
Happy Eyeballs (RFC 8305) opens a backup connection after 300 ms (connection_pooling.rst).

The four circuit breakers are per cluster and per routing priority, with defaults of 1024 connections, 1024 pending requests, 1024 requests, and 3 retries, plus an optional unlimited `max_connection_pools` and an optional `retry_budget` (default 20% of active requests, minimum 3) that overrides `max_retries` when set (circuit_breaker.proto; circuit_breaking.rst).
They are enforced at three points in `conn_pool_base.cc` (`ConnPoolImplBase::newStreamImpl`, `attachStreamToClient`, `tryCreateNewConnections`):

- `max_requests` is checked when a stream attaches to a ready connection; overflow fails the stream and increments `upstream_rq_active_overflow`, and at v1.40.2 the legacy `upstream_rq_pending_overflow` is no longer also incremented unless `envoy.reloadable_features.skip_pending_overflow_count_on_active_rq` is set to false (circuit_breaking.rst).
- `max_pending_requests` is checked only when no connection can take the stream immediately, so with HTTP/2 and no stream limit it matters only before the first connection exists; overflow increments `upstream_rq_pending_overflow`.
- `max_connections` is checked when a pending stream needs a new connection; overflow increments `upstream_cx_overflow` but does not fail the stream, and a host with no connection at all always gets one so queued streams can drain.

The documented consequence is that `upstream_cx_active` can exceed `max_connections` by up to the number of endpoints times the number of pools (circuit_breaking.rst).
The lab's `UpstreamPool` implements exactly these three checks for one host, which is enough to reproduce each counter and each overflow outcome.
The upstream failure matrix a router turns into HTTP is: pool overflow `503 UO`, no host `503 UH`, connect failure or reset `503 UF`, `UR`, or `UC`, timeout `504 UT`, and protocol error `502 UPE` (router.cc, `streamResetReasonToResponseFlag`, `onUpstreamReset`).

### Observability: response flags, stats, and admin

The access-log `%RESPONSE_FLAGS%` short names read in `source/common/stream_info/utility.h` include `UH` (no healthy upstream), `UT` (upstream request timeout), `UF` (upstream connection failure), `UC` (upstream connection termination), `UR` (upstream remote reset), `UO` (upstream overflow), `NR` (no route found), `NC` (no cluster found), `URX` (retry limit exceeded), `SI` (stream idle timeout), `DC` (downstream connection termination), `IH` (invalid Envoy request headers), `DPE` and `UPE` (downstream and upstream protocol error), `OM` (overload manager), and `RL` (rate limited).
The first thing to check on a failing request is the flag, because flag plus status identifies the layer: `503 UH` is host selection, `503 UO` is a breaker, `503 NC` is a missing cluster, `404 NR` is a route or filter-chain miss, and `504 UT` is the route timeout.
The admin interface exposes `/clusters`, `/config_dump`, `/listeners`, `/server_info`, `/ready`, `/stats`, and mutating `POST` endpoints such as `/healthcheck/fail`, `/drain_listeners`, `/logging`, `/runtime_modify`, and `/quitquitquit`; the docs say access must be limited to a secure network or to localhost, and `allow_paths` can restrict reachable paths (admin.rst).

## Numbers and limits

All values are Envoy v1.40.2 defaults read in the cited file unless marked as measured (as of 2026-11).

| Quantity | Value | Source |
| --- | --- | --- |
| Current release | v1.40.2, published 2026-10-27, patched in parallel with 1.39.6, 1.38.9, 1.37.11 | GitHub releases API |
| `listener_filters_timeout` | 15 s | listener_impl.cc |
| Listener and cluster `per_connection_buffer_limit_bytes` | 1 MiB (edge guidance: 32 KiB) | listener_impl.cc; edge.rst |
| `tcp_backlog_size` | `net.core.somaxconn` on Linux, 128 elsewhere | listener.proto |
| `enable_reuse_port` | true; TCP forced off on macOS and Windows | listener.proto |
| HCM `stream_idle_timeout` | 5 min | http_connection_manager.proto |
| HCM `request_timeout`, `request_headers_timeout` | disabled (0) | http_connection_manager.proto |
| Connection `idle_timeout` | 1 h | protocol.proto |
| `drain_timeout`, `delayed_close_timeout` | 5 s, 1 s | http_connection_manager.proto |
| `max_request_headers_kb`, `max_headers_count` | 60 KiB (max 8192), 100 | http_connection_manager.proto; protocol.proto |
| HTTP/2 `max_concurrent_streams` | 1024 (edge: 100) | protocol.proto; edge.rst |
| HTTP/2 stream and connection windows | 16 MiB and 24 MiB (edge: 64 KiB and 1 MiB) | protocol.proto; edge.rst |
| HTTP/2 flood limits | 10000 outbound, 1000 control, 1 empty, 100 priority, 10 window-update | protocol.proto |
| `RST_STREAM` limiter (nghttp2 server) | burst 1000, 33 per second | protocol.proto |
| Route `timeout`, `num_retries` | 15 s, 1 | route_components.proto |
| Default retry back-off | base 25 ms, cap 250 ms | router_filter.rst |
| Cluster `connect_timeout` | 5 s | cluster.proto |
| Breakers: connections, pending, requests, retries | 1024, 1024, 1024, 3 | circuit_breaker.proto |
| Retry budget | 20% of active requests, minimum 3 retries | circuit_breaker.proto |
| Happy Eyeballs backup attempt | 300 ms | connection_pooling.rst |
| Lab suite | 52 tests, 0.24 s | `uv run --frozen pytest ... -q -rP`, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0), 2026-11-26, rerun by the verifier |

The 52 tests and 0.24 s are measured here on a single run; they prove the model, not Envoy.

## Portability

| Axis | Cell | Evidence |
| --- | --- | --- |
| CPython 3.14.6 (lab model) | 52 tests pass | ran here, `uv run --frozen pytest ... -q -rP`, macOS 27.3 arm64 |
| CPython 3.12.16, 3.13.18, 3.15.2, 3.15.2t | not run | lab checks were paused by the user's instruction of 2026-11-11; the model uses PEP 695 `type` aliases, which need CPython 3.12 or later, but that is not proven by a run |
| Debian Trixie and Alpine containers | not run | paused by the same instruction |
| ASGI libraries and servers (Starlette, Uvicorn, Hypercorn, Granian) | not used | the lab imports only the standard library |
| Envoy v1.40.2 | behavior described here | source and protos read at that tag; no Envoy binary was run |
| Envoy before 1.33.0 | RFC 1918 addresses internal by default | v1.40.2 proto warning and GHSA-ffhv-fvxq-r6mf (its patched 1.31.2, 1.30.6, 1.29.9, 1.28.7 added an opt-in runtime guard, default unchanged); older code not read |
| Envoy before 1.40.0 | path-normalization and path-parameter advisories apply | GHSA-2w8w-rfw7-8gg4, GHSA-m745-gh6x-349x, GHSA-77x5-xqjg-hprq list `<1.40.0` as vulnerable, fixed in 1.39.1, 1.38.4, 1.37.6, 1.36.10 |
| Linux versus macOS and Windows | `SO_REUSEPORT` balancing is Linux only | listener.proto, `enable_reuse_port`; threading_model.rst (Windows enforces balancing) |
| HTTP/1.1 and HTTP/2 downstream | `codec_type: AUTO` picks by ALPN or the 24-octet preface | conn_manager_utility.cc, `autoCreateCodec` |
| HTTP/3 downstream | needs `codec_type: HTTP3` on a QUIC listener | config.cc; HTTP/3 single header limit about 1024 KB per protocol.proto |
| Upstream HTTP version | HTTP/1.1 unless set; HTTP/2 by prior knowledge (`explicit_http_config`) or ALPN (`auto_config`) | cluster.proto; http_protocol_options.proto |
| gRPC | `grpc-timeout` honored when `max_grpc_timeout` is set | router.cc, `FilterUtility::finalTimeout` |
| Control planes such as Istio | out of scope: the Envoy defaults above apply only to a config that does not override them | this note reads Envoy source only; for the mesh view see [[Service-Mesh-Architecture-Sidecar-vs-Ambient-Mesh-and-East-West-Policy]] |

## Worked example

The [implementation](../labs/src/api_labs/f17_api_gateways_proxies_and_edge_architecture/envoy_proxy_internals.py) is a deterministic model of the decisions above, and the [test](../labs/tests/f17_api_gateways_proxies_and_edge_architecture/test_envoy_proxy_internals_listeners_filter_chains_hcm_and_clusters.py) holds 52 tests.
It models the filter-chain descent for the first five criteria, the terminal-filter rule, HTTP filter ordering and local replies, virtual host and route lookup, the router's decision order, one-host pool admission with the three breakers, and a bootstrap checker.
It omits sockets, threads, TLS, xDS, load balancing, retries, source-address matching, UHV path normalization, and the real response-body formats, and the `details` strings are Envoy source symbol names, not wire strings.
The bootstrap checker reports load-time errors that the source shows Envoy raising, plus warnings that restate the edge best-practices page; it does not claim to load a config the way Envoy does.

Simplified excerpt, the filter-chain descent (the exact lines are in `FilterChainIndex.find` and `_descend`):

```python
def find(self, conn: ConnectionAttrs) -> FilterChain | None:
    ports = {row.port for row in self._rows}
    if conn.destination_port in ports:
        found = self._descend([r for r in self._rows if r.port == conn.destination_port], conn)
        # A specific-port bucket that fails deeper falls to the default chain, never to
        # the catch-all port 0 bucket (findFilterChain comment).
        return found if found is not None else self.default_chain
    if 0 in ports:
        found = self._descend([r for r in self._rows if r.port == 0], conn)
        return found if found is not None else self.default_chain
    return self.default_chain
```

Simplified excerpt, the HTTP chain (decoders in order, a local reply skips the rest, encoders in reverse):

```python
for http_filter in filters:
    if http_filter.decode is None:
        continue
    trace.append(f"decode:{http_filter.name}")
    decision = http_filter.decode(request)
    if isinstance(decision, LocalReply):
        response = Response(decision.status, body=decision.body, details=decision.details)
        break
    if decision is Status.STOP_ITERATION:
        return None, trace
if response is None:
    trace.append("decode:envoy.filters.http.router")
    response = router(request)
for http_filter in reversed(filters):
    if http_filter.encode is not None:
        trace.append(f"encode:{http_filter.name}")
        http_filter.encode(response)
```

Simplified excerpt, the three breaker checks:

```python
def _maybe_create_connection(self) -> None:
    connecting_capacity = sum(self.streams_per_connection for c in self.conns if not c.ready)
    if self.pending <= connecting_capacity:
        return
    can_create = len(self.conns) < self.config.thresholds.max_connections
    if not can_create:
        self.stats["upstream_cx_overflow"] += 1
    # A host with no connection at all always gets one, so queued streams can drain.
    if can_create or not self.conns:
        self.conns.append(_Conn())
        self.stats["upstream_cx_total"] += 1
```

The scenario in `walkthrough()` runs five requests through an HCM with an `authn` decoder and a `headers` encoder in front of an HTTP/2 cluster `orders` limited to `max_requests=2`, after two streams are held open.
Output captured from the pytest run below, CPython 3.14.6, macOS 27.3 arm64:

```text
"GET /orders/1" 200 - -  [decode:authn > decode:envoy.filters.http.router > encode:headers]
"GET /orders/1" 401 - MissingCredentials  [decode:authn > encode:headers]
"GET /unknown" 404 NR RouteNotFound  [decode:authn > decode:envoy.filters.http.router > encode:headers]
"GET /orders/1" 404 NR RouteNotFound  [decode:authn > decode:envoy.filters.http.router > encode:headers]
"GET /orders/1" 503 UO UpstreamOverflow  [decode:authn > decode:envoy.filters.http.router > encode:headers]
```

Reading it: request 2 shows the local reply, where the `headers` encoder still runs but the router does not; requests 3 and 4 both end as `404 NR` even though the second never matched a virtual host, which is why `NR` alone does not tell you whether the route or the `Host` was wrong; request 5 is a `503 UO` produced by a breaker, with the encoder chain still run.
Pytest, run from `labs/` with `uv run --frozen pytest tests/f17_api_gateways_proxies_and_edge_architecture/test_envoy_proxy_internals_listeners_filter_chains_hcm_and_clusters.py -q -rP`, CPython 3.14.6 on macOS 27.3 arm64:

```text
52 passed in 0.24s
```

Mutation checks were not run, so the claim that each test fails when its mechanism is removed is not demonstrated here.
Notable tests: `test_failed_specific_port_bucket_goes_to_default_not_to_port_zero`, `test_descent_does_not_backtrack_from_an_exact_name_to_a_wildcard`, `test_local_reply_skips_later_decoders_but_runs_every_encoder`, `test_port_in_host_defeats_exact_domain_unless_ignored`, `test_timeout_header_is_honoured_only_from_a_trusted_peer`, `test_max_requests_overflow_counts_active_not_pending`, `test_connection_limit_queues_streams_until_a_connection_frees`, and `test_documented_edge_config_has_no_errors_or_warnings`.

## Pitfalls

> [!warning] A 15 s route timeout cuts off streaming and long responses
> Trigger: a route with the default `timeout` (15 s) in front of SSE, a large download, or a long LLM stream.
> Symptom: responses end at 15 s with `504` and flag `UT`, or the stream is reset after headers were sent, and `upstream_rq_timeout` increments.
> Fix: set the route `timeout` to 0 and use `idle_timeout` and `max_stream_duration` instead; the FAQ states the default is "typically a problem for streaming responses" (faq timeouts.rst, "Route timeouts").

> [!warning] Request and header timeouts are off by default
> Trigger: an edge Envoy with `request_timeout` and `request_headers_timeout` unset.
> Symptom: slow-header and slow-body clients hold streams until the 5 min stream idle timeout, and memory grows with idle streams.
> Fix: set `request_headers_timeout`, which the FAQ recommends against mostly-idle streams waiting for headers, and, if no request streams, `request_timeout`, which the edge example sets to `300s` (faq timeouts.rst; edge.yaml); disable `request_timeout` for streaming routes.

> [!warning] The `Host` port defeats virtual host matching
> Trigger: clients, or test tools, send `Host: api.example.com:8443` and the vhost lists `api.example.com`.
> Symptom: `404` with flag `NR` and `no_route` incrementing, only for that client.
> Fix: list both forms or set `ignore_port_in_host_matching` on the `RouteConfiguration` (config_impl.cc, `RouteMatcher::findVirtualHost`; route.proto).

> [!warning] A specific port or exact SNI bucket hides a broader chain
> Trigger: a chain with `destination_port: 443` and `server_names: [a.example.com]` next to a catch-all chain.
> Symptom: traffic to port 443 with another SNI goes to the default chain or is closed with `no_filter_chain_match`, not to the catch-all.
> Fix: add a port-443 chain without `server_names`, or set a `default_filter_chain` deliberately (filter_chain_manager_impl.cc, `findFilterChain`; lab test).

> [!warning] Path-based authorization and path normalization disagree across tiers
> Trigger: RBAC or route matching on `:path` with normalization left at defaults, or with `ignore_path_parameters_in_path_matching`.
> Symptom: `/admin;x` or `/user/..;foo=bar/admin` routes or authorizes differently in Envoy and in the backend, a bypass of path rules.
> Fix: enable `normalize_path` and `merge_slashes`, pick a `path_with_escaped_slashes_action` per the edge guidance, and run a release that includes the fixes (GHSA-2w8w-rfw7-8gg4, GHSA-m745-gh6x-349x, GHSA-77x5-xqjg-hprq: vulnerable `<1.40.0`, fixed in 1.39.1, 1.38.4, 1.37.6, 1.36.10, so v1.40.2 contains them).

> [!warning] Declaring a private range internal lets clients set timeout and retry headers
> Trigger: `internal_address_config` listing ranges that untrusted clients can reach.
> Symptom: a client sends `x-envoy-upstream-rq-timeout-ms` or `x-envoy-max-retries` and the router honors it, so one caller can multiply load or pin connections.
> Fix: keep the list to real internal proxies, set `use_remote_address: true` at the edge, and strip those headers at the first hop (conn_manager_utility.cc, `cleanInternalHeaders`; GHSA-ffhv-fvxq-r6mf).

> [!warning] Breakers shed load without telling outlier detection
> Trigger: a cluster at `max_requests` of 1024 under a traffic spike.
> Symptom: many `503 UO` responses, `upstream_rq_active_overflow` rising, no host ejected, and dashboards keyed on `upstream_rq_pending_overflow` stay flat at v1.40.2.
> Fix: alert on `upstream_rq_active_overflow`, `upstream_rq_pending_overflow`, and `upstream_cx_overflow` separately, and size limits from measured concurrency (circuit_breaking.rst; router.cc, `onUpstreamReset` comment).

> [!warning] CDS churn drains every pool
> Trigger: pushing the whole cluster object through `CDS` on every endpoint change.
> Symptom: connection pools to that cluster are drained and reconnected, causing latency spikes and connect storms.
> Fix: keep clusters stable and move endpoint changes to `EDS` (dynamic_configuration.rst, "CDS").

> [!warning] Cold cluster or missing router returns errors or nothing
> Trigger: a route to a cluster that is still warming, or an HCM without a router filter.
> Symptom: `404` or `503` with flag `NC` or `NR` during rollout; with no router filter the HCM source says it "returns no response".
> Fix: sequence CDS before RDS (ADS enforces order), and always end `http_filters` with `envoy.filters.http.router` (cluster_manager.rst; conn_manager_impl.cc TODO; config/utility.cc).

## Security and robustness

Envoy's threat model treats the core as hardened against untrusted downstreams and upstreams, treats the xDS management server as trusted, and states that it does not "consider the default settings for Envoy to be safe from an availability perspective", so operators must configure watermarks, the overload manager, and circuit breakers (threat_model.rst).
That makes the edge page a security baseline rather than a tuning guide: restrict the admin endpoint, configure the overload manager, set 32 KiB buffers, set `use_remote_address`, set connection and stream timeouts, set HTTP/2 stream and window limits, reject headers with underscores, apply listener and global connection limits, and enable path normalization (edge.rst).
These controls map to OWASP API Security Top 10 2023 risks: API4 Unrestricted Resource Consumption (timeouts, buffers, stream limits, breakers), API5 Broken Function Level Authorization (path normalization before RBAC), and API8 Security Misconfiguration (the mesh-tuned defaults and an exposed admin).
Defense in depth for the data path is layered: the OS accept queue and `max_connections_to_accept_per_socket_event`, the listener connection limit and `global_downstream_max_connections` (edge.yaml `layered_runtime`), the overload manager actions `shrink_heap` and `stop_accepting_requests` on a fixed-heap monitor (edge.yaml), HCM header and timeout limits, HTTP/2 flood limits, and per-cluster breakers.
Header and protocol parsing has real CVE history, each fixed in a patched release you must actually run: GHSA-22m2-hvr2-xqc8 (HTTP/2 memory exhaustion through a cookie-size accounting bypass that avoided `max_request_headers_kb`, vulnerable `<1.39`, patched in 1.35.11, 1.36.7, 1.37.3, 1.38.1), and the path-confusion advisories above.
Envoy's own security release policy covers a resource-exhaustion issue only if a component tagged as hardened is affected and the exhaustion exceeds a 100x amplification threshold, and it will not act on a report about a lack of safe defaults (threat_model.rst), so default-driven exposure is the operator's responsibility.
The admin interface is the highest-impact exposure: it can quit the server and expose configuration, mutations require `POST`, and access must be limited to localhost or a secure network (admin.rst).
Because the control plane is trusted but its content can come from tenants, validate every route regex and header match that a tenant can supply (threat_model.rst, "Data and control plane").
For cross-tier smuggling and header disagreement see [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]], and for TLS and ALPN background see [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]].

## The principal's view

The decision is not Envoy versus another proxy; it is who owns the configuration compiler.
Envoy's power is the ordered, composable chain - filter chains, HTTP filters, routes, clusters - and every one of those orderings is a place where a safe-looking edit changes security semantics, so the real product is the generator and the test harness that produces and validates bootstrap and xDS, not the YAML.
Choose Envoy when you need per-route policy, rich observability, dynamic xDS, or a shared data plane for edge and mesh; choose a managed L7 load balancer or a simpler reverse proxy when requirements are TLS termination, path routing, and basic rate limits and the team cannot staff configuration review and release tracking.
The organizational cost is release cadence: v1.40.2 shipped on 2026-10-27 alongside patch releases of three older branches, which means security fixes arrive continuously and an edge fleet needs an upgrade path measured in days, not quarters.
Keep policy in filters only when it is request-local and cheap; put anything stateful or business-specific in a service reached through `ext_authz` or a rate-limit service, as argued in [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]].
Set the defaults you inherit explicitly in a base template, because the defaults are mesh-tuned and have moved between releases (HTTP/2 limits, internal-address trust), and diff `config_dump` output across upgrades.
Make the edge and the mesh different configurations on purpose; the edge page exists because one set of defaults cannot serve both.
Use outlier detection and retry budgets for failing hosts, breakers for cluster-wide concurrency, and deadline propagation for the end-to-end budget, rather than expecting any one of them to cover the others ([[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]], [[Zero-Downtime-Blue-Green-Canary-and-Cell-Based-API-Deployments]]).
Choose a different paradigm when the traffic is a few services on one host or when a CDN already provides the edge ([[Edge-Caching-and-CDN-Shielding-for-Dynamic-and-Public-APIs]]).

## Interview questions

> [!question] L5: In what order do HTTP filters run on the request and on the response, and where must the router be?
>
> > [!success]- Answer
> > Decoder filters run in the configured order, and encoder filters run in the reverse order.
> > The router (`envoy.filters.http.router`) must be last because Envoy requires the last filter to be terminal and a terminal filter to be last.
> > Violating either direction fails at config load with an error naming the filter and the chain type.
> >
> > Follow-up: what happens to a response generated by a filter in the middle of the chain?

> [!question] L5: What do the response flags `NR`, `NC`, `UH`, and `UO` mean, and what status does each produce by default?
>
> > [!success]- Answer
> > `NR` is no route found and gives `404`, `NC` is no cluster found and gives `503` by default, `UH` is no healthy upstream and gives `503`, and `UO` is upstream overflow from a circuit breaker and gives `503` with `x-envoy-overloaded`.
> > The flag tells you which layer decided, which the status code alone does not.
> >
> > Follow-up: how would you tell a missing virtual host from a missing route when both give `404 NR`?

> [!question] L5: Why does a client sending `Host: api.example.com:8443` get a `404` when `api.example.com` is configured?
>
> > [!success]- Answer
> > Virtual host matching uses the `Host` value including the port by default, so the exact domain does not match and no route is found.
> > Set `ignore_port_in_host_matching` on the route configuration or list the port form as a domain.
> >
> > Follow-up: does that setting change the port stored in the `domains` entries?

> [!question] L6: Predict the output: which chain serves a connection with SNI `a.example.com` over `raw_buffer`?
>
> The listener has chains `exact` (SNI `a.example.com`, transport `tls`) and `wild` (SNI `*.example.com`), and no default chain.
>
> > [!success]- Answer
> > None: the connection is closed and `no_filter_chain_match` increments.
> > The exact server-name bucket is selected first, and inside it the transport protocol `raw_buffer` matches nothing because the only chain there requires `tls`.
> > The descent does not backtrack to the `*.example.com` bucket, so `wild` is never consulted.
> >
> > Follow-up: how does the answer change if a `default_filter_chain` is configured?

> [!question] L6: Debug this API: a streaming endpoint's responses always die after exactly 15 s with `504`, so where do you look and what do you change?
>
> The upstream logs show it is still writing when the client sees the failure.
>
> > [!success]- Answer
> > The log flag will be `UT` and `upstream_rq_timeout` will increment, which identifies the route timeout.
> > The `RouteAction.timeout` default is 15 s and covers the span until the whole upstream response completes, so a long stream always trips it.
> > Set the route `timeout` to 0 and bound the stream with `idle_timeout` and `max_stream_duration`.
> >
> > Follow-up: why does the route timeout not protect against a slow request upload?

> [!question] L6: Which circuit breaker fails a request and which only delays it, and which counters move?
>
> > [!success]- Answer
> > `max_requests` fails a stream when it attaches (`upstream_rq_active_overflow`), and `max_pending_requests` fails a stream that has to wait for a connection (`upstream_rq_pending_overflow`).
> > `max_connections` does not fail the stream: it increments `upstream_cx_overflow` and leaves the stream queued, except that a host with no connection always gets one.
> > Both failure cases surface as `503` with flag `UO` and are not reported to outlier detection.
> >
> > Follow-up: why can `upstream_cx_active` exceed `max_connections`?

> [!question] L7+: Design the edge `HttpConnectionManager` for a public JSON API plus an SSE endpoint: which settings change from the defaults, and why?
>
> > [!success]- Answer
> > Set `use_remote_address: true`, an explicit `internal_address_config`, `request_headers_timeout`, `request_timeout` for non-streaming routes, and keep `stream_idle_timeout`.
> > Set 100 HTTP/2 streams, a 64 KiB stream window, a 1 MiB connection window, 32 KiB listener and cluster buffers, `REJECT_REQUEST` for underscore headers, and `normalize_path` plus `merge_slashes`.
> > For the SSE route set the route `timeout` to 0 and rely on `idle_timeout`, because the 15 s default and the request timeout both break streams.
> > Add the overload manager and connection limits, and bind the admin interface to loopback.
> >
> > Follow-up: how do you verify the running configuration matches your template after an upgrade?

> [!question] L7+: Explain how `GET /admin;x` reaches the admin backend although RBAC denies `/admin`, and how you fix it.
>
> > [!success]- Answer
> > With `ignore_path_parameters_in_path_matching` the router strips everything from the first `;` before route matching, while the RBAC `url_path` matcher saw the raw path, so the two views differ (GHSA-77x5-xqjg-hprq).
> > Other backends strip `;params` per segment, a third interpretation (GHSA-m745-gh6x-349x).
> > Fix by running a patched release (v1.40.2 includes the fixes), enabling normalization, authorizing on the same normalized path that routing uses, and rejecting ambiguous paths at the edge.
> >
> > Follow-up: why is blocking the pattern in the backend alone insufficient?

> [!question] L7+: Why does pushing an updated cluster via CDS cause latency spikes while EDS endpoint changes do not?
>
> > [!success]- Answer
> > A cluster update is graceful in that the old cluster serves until the new one warms and then swaps atomically, but all existing connection pools are drained and reconnected.
> > EDS changes add and remove hosts while leaving the existing hosts and their pools alone.
> > Keep cluster objects stable and carry churn in EDS.
> >
> > Follow-up: what does warming guarantee for routes that reference a brand-new cluster?

## Related

Prerequisites: [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]]

Next: [[Envoy-Outlier-Detection-Passive-Health-Checking-and-Panic-Thresholds]]

See also: [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]], [[Load-Balancing-Algorithms-Round-Robin-Least-Request-P2C-and-Consistent-Hashing]], [[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]], [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]], [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]], [[Service-Mesh-Architecture-Sidecar-vs-Ambient-Mesh-and-East-West-Policy]], [[Shadow-Traffic-Dark-Launches-and-Request-Mirroring-at-the-Gateway]], [[Zero-Downtime-Blue-Green-Canary-and-Cell-Based-API-Deployments]], [[Edge-Caching-and-CDN-Shielding-for-Dynamic-and-Public-APIs]], [[Backend-for-Frontend-BFF-Aggregation-Fan-Out-and-Partial-Degradation]], [[Forwarded-Header-RFC-7239-and-X-Forwarded-For-Spoofing]], [[HTTP-2-Binary-Framing-and-Stream-State-Machine]], [[HTTP-2-Flow-Control-and-Window-Update-Mechanics]], [[HPACK-Header-Compression-and-Dynamic-Table-Security]], [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]], [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]], [[Outbound-Connection-Pools-Limits-and-DNS-TTL-Staleness]], [[Graceful-Shutdown-SIGTERM-Drain-Windows-and-Kubernetes-PreStop-Hooks]]

- Lab: `labs/tests/f17_api_gateways_proxies_and_edge_architecture/test_envoy_proxy_internals_listeners_filter_chains_hcm_and_clusters.py`

## Further reading

- [Envoy v1.40.2 threading model](https://github.com/envoyproxy/envoy/blob/v1.40.2/docs/root/intro/arch_overview/intro/threading_model.rst): why a connection stays on one worker and what is shared.
- [Envoy v1.40.2 listener_components.proto](https://github.com/envoyproxy/envoy/blob/v1.40.2/api/envoy/config/listener/v3/listener_components.proto): the authoritative filter-chain match order and the SNI wildcard rule.
- [Envoy v1.40.2 filter_chain_manager_impl.cc](https://github.com/envoyproxy/envoy/blob/v1.40.2/source/common/listener_manager/filter_chain_manager_impl.cc): the no-backtracking descent and the load-time errors.
- [Envoy v1.40.2 conn_manager_impl.cc](https://github.com/envoyproxy/envoy/blob/v1.40.2/source/common/http/conn_manager_impl.cc): the exact pre-filter check order in `ActiveStream::decodeHeaders`.
- [Envoy v1.40.2 router.cc](https://github.com/envoyproxy/envoy/blob/v1.40.2/source/common/router/router.cc): the router's decision order and the timeout computation.
- [Envoy v1.40.2 conn_pool_base.cc](https://github.com/envoyproxy/envoy/blob/v1.40.2/source/common/conn_pool/conn_pool_base.cc): where each circuit breaker is enforced.
- [Envoy v1.40.2 edge best practices](https://github.com/envoyproxy/envoy/blob/v1.40.2/docs/root/configuration/best_practices/edge.rst): the upstream list of overrides for an internet-facing deployment.
- [Envoy v1.40.2 timeouts FAQ](https://github.com/envoyproxy/envoy/blob/v1.40.2/docs/root/faq/configuration/timeouts.rst): every timeout, its scope, and its default.
- [Envoy v1.40.2 threat model](https://github.com/envoyproxy/envoy/blob/v1.40.2/docs/root/intro/arch_overview/security/threat_model.rst): what Envoy promises and what it explicitly does not.
- [RFC 9113 HTTP/2](https://www.rfc-editor.org/rfc/rfc9113.html): the client preface (Section 3.4) and graceful `GOAWAY` shutdown (Section 6.8) that the HCM codec and drain logic implement.
- [RFC 3986 URI](https://www.rfc-editor.org/rfc/rfc3986.html): path segments and parameters (Section 3.3) behind the path-confusion advisories.
- [RFC 6066](https://www.rfc-editor.org/rfc/rfc6066.html) and [RFC 7301](https://www.rfc-editor.org/rfc/rfc7301.html): SNI and ALPN, the inputs to filter-chain matching.
- [OWASP API Security Top 10 2023](https://owasp.org/API-Security/editions/2023/en/0x11-t10/): the risk taxonomy used in the security section.
