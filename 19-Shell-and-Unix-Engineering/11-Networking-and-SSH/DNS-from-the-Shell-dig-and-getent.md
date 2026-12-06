---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/getaddrinfo.html"
  - "https://man7.org/linux/man-pages/man1/getent.1.html"
  - "https://man7.org/linux/man-pages/man5/nsswitch.conf.5.html"
  - "https://man7.org/linux/man-pages/man5/resolv.conf.5.html"
  - "https://man7.org/linux/man-pages/man3/getaddrinfo.3.html"
  - "https://man.freebsd.org/cgi/man.cgi?query=getent&sektion=1&format=ascii"
  - "https://keith.github.io/xcode-man-pages/resolver.5.html"
  - "https://keith.github.io/xcode-man-pages/dscacheutil.1.html"
  - "https://bind9.readthedocs.io/en/latest/manpages.html"
  - "https://gitlab.isc.org/isc-projects/bind9/-/raw/main/bin/dig/dig.c"
  - "https://gitlab.isc.org/isc-projects/bind9/-/raw/main/bin/dig/dighost.c"
  - "https://gitlab.isc.org/isc-projects/bind9/-/raw/main/bin/dig/dighost.h"
  - "https://gitlab.isc.org/isc-projects/bind9/-/raw/main/lib/dns/resconf.c"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=resolv/resolv_conf.c;hb=refs/tags/glibc-2.42"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=nss/getent.c;hb=refs/tags/glibc-2.42"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=nss/getaddrinfo.c;hb=refs/tags/glibc-2.42"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=resolv/res_send.c;hb=refs/tags/glibc-2.42"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=resolv/resolv.h;hb=refs/tags/glibc-2.42"
  - "https://git.musl-libc.org/cgit/musl/plain/src/network/lookup_name.c"
  - "https://git.musl-libc.org/cgit/musl/plain/src/network/res_msend.c"
  - "https://git.musl-libc.org/cgit/musl/plain/src/network/resolvconf.c"
  - "https://git.musl-libc.org/cgit/musl/plain/src/network/lookup.h"
  - "https://git.alpinelinux.org/aports/plain/main/musl/getent.c"
  - "https://www.rfc-editor.org/rfc/rfc1035.txt"
  - "https://www.rfc-editor.org/rfc/rfc2308.txt"
  - "https://www.rfc-editor.org/rfc/rfc6724.txt"
  - "https://www.rfc-editor.org/rfc/rfc6761.txt"
  - "https://www.rfc-editor.org/rfc/rfc6762.txt"
  - "https://www.rfc-editor.org/rfc/rfc6891.txt"
  - "https://www.rfc-editor.org/rfc/rfc7873.txt"
  - "https://www.rfc-editor.org/rfc/rfc8482.txt"
  - "https://www.rfc-editor.org/rfc/rfc8767.txt"
  - "https://www.rfc-editor.org/rfc/rfc8914.txt"
  - "https://www.rfc-editor.org/rfc/rfc9210.txt"
  - "https://www.rfc-editor.org/rfc/rfc9715.txt"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd-resolved.service.html"
  - "https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2015-7547"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2008-1447"
  - "https://security.googleblog.com/2016/02/cve-2015-7547-glibc-getaddrinfo-stack.html"
  - "https://engineering.fb.com/2021/10/05/networking-infrastructure/outage-details/"
---

# DNS from the Shell: dig and getent

> [!summary] Claim
> `dig` sends a DNS query to the server you name and ignores `/etc/hosts`, the search list policy of your libc, and the name-service switch, while `getent` and every program that calls `getaddrinfo` go through that machinery, so "dig works" and "my program cannot resolve it" are two different facts and debugging DNS means first knowing which of the two paths the failing program takes.

## TL;DR

- Mechanism: a program calls `getaddrinfo`, which asks the name-service switch (`hosts:` line of `/etc/nsswitch.conf` on glibc) for sources in order, and the `dns` source runs the stub resolver (`/etc/resolv.conf`: up to 3 servers, `search`, `ndots`, `timeout`, `attempts`), while `dig` uses its own resolver code, reads `/etc/resolv.conf` only for its defaults (servers, search list, `ndots`, `timeout`, `attempts`; `setup_system` in BIND `bin/dig/dighost.c`), and prints the raw reply.
- Rule: reproduce a lookup problem with the tool that takes the same path as the failing program (`getent ahosts NAME` for a libc client, `dig @SERVER NAME TYPE` for one server's view), and read the reply header (`status:`, `flags:`), not the exit status.
- Trap: `dig` exits 0 for NXDOMAIN, NODATA, SERVFAIL, and REFUSED (it only exits 9 when no reply arrives), and with `+short` its timeout message still goes to standard output, so `if dig +short NAME` and `ip=$(dig +short NAME)` both treat failures as success.
- Portability fact: `getent` exists on glibc, musl (Alpine), and FreeBSD but not on macOS, `getent -s` and `--no-addrconfig` are glibc only, and the same `/etc/resolv.conf` keys mean different things on glibc (sequential, 5 s per try), musl (all servers in parallel, a retry interval of timeout divided by attempts), and macOS (per-domain resolvers outside `/etc/resolv.conf`).
- When not to use it: do not parse `dig` text in production code (use a resolver library or `getaddrinfo`), do not use `dig` to learn what an application resolves, and do not use `getent hosts` to list all addresses of a dual-stack name because it asks for IPv6 first and stops at the first family that answers.

## Mental model

```mermaid
flowchart TD
  APP["Program<br/>connect to NAME"] --> GAI["getaddrinfo<br/>libc"]
  SH["Shell<br/>getent ahosts NAME"] --> GAI
  SH2["Shell<br/>dig @SRV NAME TYPE"] --> DIGLIB["dig own resolver<br/>BIND libraries"]
  GAI --> NSS["Name service switch<br/>nsswitch.conf hosts line"]
  NSS -->|"files"| HOSTS["/etc/hosts"]
  NSS -->|"dns"| STUB["Stub resolver<br/>resolv.conf: servers, search,<br/>ndots, timeout, attempts"]
  NSS -->|"other source"| OTHER["resolved, mdns, ldap, ..."]
  STUB --> UDP["UDP port 53<br/>EDNS0 payload size"]
  DIGLIB --> UDP
  UDP -->|"TC bit set"| TCP["TCP port 53<br/>2 byte length prefix"]
  UDP --> SRV["Recursive or<br/>authoritative server"]
  TCP --> SRV
  DIGLIB -.->|"reads only for defaults:<br/>servers, search, ndots,<br/>timeout, attempts"| RC["/etc/resolv.conf"]
  STUB -.-> RC
```

The solid path from the application and from `getent` goes through `getaddrinfo` and the switch, which may answer from `/etc/hosts` without any packet leaving the machine, or hand the name to the stub resolver, which builds queries from the search list and `ndots` rule and sends them over UDP.
`dig` skips the switch entirely and talks to one server (the one after `@`, else the first reachable one in `/etc/resolv.conf`), so it cannot see the hosts file or any non-DNS source.
Both ends share the transport rules: UDP first, a truncated reply (TC bit) means retry over TCP, and the EDNS0 payload size the client advertises decides how large a UDP reply may be.
The dotted lines show that `/etc/resolv.conf` is read by both, but for different purposes, and that on systems with a local stub such as systemd-resolved the file points at a loopback address that is itself a resolver with its own policy.

## How it works

### Two lookup paths

POSIX defines the library entry point and not the tools: `getaddrinfo` takes a node name, a service name, and a `hints` structure, and a null `hints` behaves as if `ai_flags`, `ai_socktype`, and `ai_protocol` were zero and `ai_family` were `AF_UNSPEC` (POSIX.1-2024 `getaddrinfo`).
glibc differs on purpose: a null `hints` is treated as `AI_V4MAPPED | AI_ADDRCONFIG` (getaddrinfo(3) VERSIONS; `default_hints` uses `AI_DEFAULT` in glibc-2.42 `nss/getaddrinfo.c`).
`AI_NUMERICHOST` makes the call fail with `EAI_NONAME` unless the string is a numeric address, and POSIX states it prevents any type of name resolution service, which is why it is the flag to use when a string must never trigger DNS (POSIX.1-2024 `getaddrinfo`; the lab proves it).

`dig` is a BIND utility, not a libc client.
It builds the question itself, sets the header flags you ask for (`+norecurse`, `+cd`, `+dnssec`), adds an OPT record unless told `+noedns`, and sends it to the server list it was given.
When no `@server` is given it uses the servers in `/etc/resolv.conf`, and if it finds none it queries the local host (dig(1), Simple Usage).
The names it resolves for `@hostname` and for the query itself are not looked up in `/etc/hosts`: the lab queries `localhost` through `dig` and the toy server logs a real `localhost.` query, while `getaddrinfo("localhost")` answers `127.0.0.1` without any packet.
On glibc that answer can repeat: for an `AF_INET` lookup the files backend rewrites an `::1` line to `127.0.0.1` (`nss/nss_files/files-hosts.c`), so a `/etc/hosts` that names `localhost` on both `127.0.0.1` and `::1`, as Docker writes it, yields `127.0.0.1` twice, while musl and macOS skip the `::1` line and answer once (measured in the matrix images and on macOS; the lab computes the expected count from `/etc/hosts`).

### The name-service switch (glibc)

`/etc/nsswitch.conf` has one line per database, for example `hosts: files dns`, and each source can carry actions of the form `[STATUS=ACTION]` where STATUS is `success`, `notfound`, `unavail`, or `tryagain` and ACTION is `return`, `continue`, or `merge` (nsswitch.conf(5)).
Defaults are `success=return`, `notfound=continue`, `unavail=continue`, `tryagain=continue`, so by default a `hosts: files dns` lookup that finds nothing in `/etc/hosts` falls through to DNS, and a `tryagain` from DNS ends the lookup with a temporary failure (`EAI_AGAIN` to the caller) because DNS is the last source.
The `dns` source is `libnss_dns.so.2`, a shared object loaded on demand, and the file is reread automatically if it changes since glibc 2.33; before that each process read it once (nsswitch.conf(5) NOTES).
Other sources replace or wrap it: `nss-resolve` from systemd "replaces nss-files in addition to nss-dns" and reads `/etc/hosts` itself, `systemd-resolved` also offers a stub on `127.0.0.53` that `/etc/resolv.conf` can point at, and the resolver itself does not implement `ndots` at all: for lookups it constructs (through `nss-resolve`), a name with at least one dot is resolved only as a fully qualified name, and single-label names are not sent to unicast DNS unless `ResolveUnicastSingleLabel=` allows it (systemd-resolved(8), "Compatibility with the traditional glibc stub resolver").
A glibc client that reaches the `127.0.0.53` stub through `nss-dns` still builds its own search-list and `ndots` queries before sending them, because "the details of how a query is constructed are under the control of the client library" (same section).
`getent` is the shell face of this switch: its first argument is a database name from the same list (`hosts`, `ahosts`, `passwd`, `group`, `services`, ...), and `-s service` or `-s database:service` overrides the sources for one run (getent(1), since glibc 2.2.5 and 2.4).

musl has no switch.
Its `__lookup_name` tries, in order, the null name, a numeric literal, `/etc/hosts` (`name_from_hosts`), and DNS with the search list (`name_from_dns_search`), and `AI_NUMERICHOST` skips the last two (musl `src/network/lookup_name.c`).
macOS has a third design: the DNS client is a set of resolvers, each configured by a file or a system-configuration property list, and a "Super" client picks the resolver whose domain best matches the query name, falling back to the default client that `/etc/resolv.conf` describes (resolver(5), Search Strategy).
That file "is maintained automatically by macOS and should not be edited manually" (resolver(5)), and `dig` reads only it, so on macOS `dig NAME` can query a different server than the one your applications use for `NAME`.
`scutil --dns` shows the real resolver set.

### The stub resolver and `/etc/resolv.conf`

glibc reads `/etc/resolv.conf` the first time a process needs it and rereads it when it changes unless `options no-reload` is set (resolv.conf(5), since glibc 2.26).
The relevant keys, with their source:

- `nameserver`: at most `MAXNS` entries, currently 3 (resolv.conf(5)); extra lines are parsed but not used, because `update_from_conf` copies at most `MAXNS` of them into the resolver state (glibc-2.42 `resolv/resolv_conf.c`).
- `search` or `domain`: the last such line wins; unlimited since glibc 2.26, six domains and 256 characters before (resolv.conf(5)).
- `options ndots:n`: names with fewer than `n` dots are tried with each search suffix first; default 1, silently capped at 15 (resolv.conf(5); `RES_MAXNDOTS` 15 in glibc-2.42 `resolv/resolv.h`).
- `options timeout:n`: seconds before moving to the next server; default `RES_TIMEOUT` 5, capped at 30 (`RES_MAXRETRANS` 30).
- `options attempts:n`: default `RES_DFLRETRY` 2, capped at 5 (`RES_MAXRETRY` 5).
- `options rotate`, `single-request`, `single-request-reopen`, `use-vc`, `no-aaaa` (glibc 2.36), `edns0`, `trust-ad` (glibc 2.31), `no-tld-query` (resolv.conf(5)).
- Environment overrides: `LOCALDOMAIN` replaces the search list and `RES_OPTIONS` amends `options` for one process (resolv.conf(5)).

The retry loop in `__res_context_send` (glibc-2.42 `resolv/res_send.c`) is: for each of `retry` tries, for each server in order starting at an offset that `RES_ROTATE` randomizes, call `send_dg` for UDP.
A query longer than 512 bytes, or `RES_USEVC`, goes straight to `send_vc` and makes at most one attempt per server.
`send_dg` computes the wait as `seconds = retrans << ns`, then divides by the server count when `ns > 0`, with a floor of 1, where `ns` is the server's index in the `nameserver` list, which is also its position in the order tried unless `rotate` shifts the starting server (glibc-2.42 `resolv/res_send.c`, `nameserver_offset`).
For one server that is 5 s per try and, with 2 attempts, 10 s before the error, which is a derived worst case and not a measured number.
For three servers it is 5, then (5 << 1) / 3 = 3, then (5 << 2) / 3 = 6 seconds per pass, 14 s, repeated twice, derived from the same code.

The same query also runs once per search suffix and, for `AF_UNSPEC`, once per address type: `getaddrinfo` asks the `gethostbyname4_r` entry point of the `dns` module, which "sends out parallel A and AAAA queries" (glibc-2.42 `nss/getaddrinfo.c`, comment before `fct4`).
That parallel pair on one socket is why appliances that answer only one of two same-port queries stall clients, and why `single-request` and `single-request-reopen` exist (resolv.conf(5)).
CVE-2015-7547 was a stack buffer overflow in exactly this code: `send_dg` and `send_vc` in glibc before 2.23, reached through `getaddrinfo` with `AF_UNSPEC` or `AF_INET6` when it issues the dual A and AAAA queries (NVD CVE-2015-7547, published 2016-02-18).

musl differs in every parameter:
- `__get_resolv_conf` defaults to `ndots` 1, `timeout` 5, `attempts` 2 and caps them at 15, 60, and 10, and it matches `options` by substring search (musl `resolvconf.c`).
- `__res_msend_rc` sets `retry_interval = timeout / attempts` and, every interval until `timeout` expires, sends each unanswered query to all configured servers in parallel, accepting the first valid reply (musl `res_msend.c`).
- `MAXNS` is 3 (musl `lookup.h`).
- musl ignores `rotate` and `single-request`, because it does not read them (musl `resolvconf.c` reads only `ndots`, `attempts`, `timeout`, `nameserver`, `search`, and `domain`).

macOS documents a search list limit of six domains and 256 characters, a per-client port, and `nameserver 10.0.0.17.55` as the syntax for a non-default port (resolver(5)), none of which glibc accepts.

### `getaddrinfo` after the lookup

Results are sorted by the destination-address-selection rules of RFC 6724 (the glibc man page still says RFC 3484), and `/etc/gai.conf` tunes the precedence table (getaddrinfo(3); RFC 6724 Section 2.1 default policy table, where `::1/128` has precedence 50 and `::ffff:0:0/96` has 35).
With `AI_ADDRCONFIG` glibc calls `__check_pf` on every call (the source comment says the result cannot be cached because interfaces can appear at any time) and, when only one family has an address on a non-loopback interface, narrows an `AF_UNSPEC` request to that family before querying (glibc-2.42 `nss/getaddrinfo.c`, `getaddrinfo`).
The consequence is that on an IPv4-only host the AAAA query is not sent at all, which is a frequent cause of "dig +short AAAA shows an answer but the program never tries it".
Error codes that matter in scripts: `EAI_NONAME` (name does not exist or `AI_NUMERICHOST` on a name), `EAI_AGAIN` (temporary failure, retry later), `EAI_NODATA` (name exists, no addresses; glibc only, not POSIX), and `EAI_FAIL` (permanent server failure) (getaddrinfo(3)).

### What `getent` does for hosts

`getent hosts KEY` is not a getaddrinfo call.
For each key it runs `inet_pton` for IPv6 then IPv4 and calls `gethostbyaddr` on a numeric key, else calls `gethostbyname2(key, AF_INET6)` and only if that returns nothing calls `gethostbyname2(key, AF_INET)` (glibc-2.42 `nss/getent.c`, `hosts_keys`).
So a dual-stack name prints only its AAAA addresses and a numeric key is a reverse lookup (PTR through the same switch).
Each output line is `printf("%-15s %s", ip, h_name)` followed by aliases separated by spaces, and with no key it enumerates `/etc/hosts` through `sethostent` and `gethostent` (`print_hosts`).
`getent ahosts`, `ahostsv4`, and `ahostsv6` call `getaddrinfo` with `AI_V4MAPPED`, `AI_ADDRCONFIG`, `AI_CANONNAME`, and the two IDN flags set, and only the address family differs between them, which is the call a real client makes, and print one line per result as address, socket type (`STREAM`, `DGRAM`, `RAW`), and canonical name with the format `%s%-*s %-6s %s` (`ahosts_keys_int`).
glibc 2.42's `getent.c` also defines `--no-addrconfig` (`-A`), which clears `AI_ADDRCONFIG`; the getent(1) page of man-pages 6.19 does not list it.
Exit status: 0 success, 1 missing arguments or unknown database, 2 a key was not found, 3 enumeration not supported (getent(1)).
glibc keeps going after a failed key and sets 2 at the end; on Alpine, whose `getent` is a separate program packaged with musl (musl itself ships none), the `hosts` loop `break`s at the first failing key and `ahosts_ex` returns at the first failure, so later keys print nothing (Alpine aports `main/musl/getent.c`, `hosts`, `ahosts_ex`).
FreeBSD's `getent` documents the same 0, 1, 2, 3 and adds `shells` and `utmpx` databases (FreeBSD getent(1)); macOS ships no `getent` (measured: the lab asserts that `command -v getent` fails there), and `dscacheutil -q host -a name NAME` is its closest front end (dscacheutil(1)).

### What `dig` puts on the wire

A DNS message has a 12 byte header (ID, flags, four counts), then question, answer, authority, and additional sections; labels are at most 63 octets, names at most 255, and "messages carried by UDP are restricted to 512 bytes", longer ones are truncated and the TC bit is set (RFC 1035 Sections 2.3.4, 4.1.1, 4.2.1).
Over TCP the same message is prefixed by a two byte length (RFC 1035 Section 4.2.2), and since RFC 9210 "DNS clients MUST support TCP for sending queries so that they can retry truncated UDP responses" (RFC 9210 Section 3).
EDNS0 adds an OPT pseudo-record whose class field carries the requestor's UDP payload size; "values lower than 512 MUST be treated as equal to 512" (RFC 6891 Section 6.2.3), and the DO bit in its flags requests DNSSEC records.
RFC 9715 explains why the practical default is 1232: the size is based on an MTU of 1280, the IPv6 minimum (Appendix A).
BIND 9 uses 1232 as its default `edns-buf-size` and as the default UDP response limit (RFC 9715 Appendix C.1); the default EDNS size in dig itself is `DEFAULT_EDNS_BUFSIZE`, defined as 1232 in `bin/dig/dighost.h` and applied in `setup_lookup` when no `+bufsize` is given (BIND main, as of 2026-11), while the macOS dig 9.10.6 used for the lab advertises 4096 (measured on 2026-11-28 with `dig +qr`, which prints the outgoing OPT record as `udp: 4096`; the lab itself asserts only that an explicit `+bufsize=4096` reaches the wire).

Option semantics worth knowing, all from the BIND 9 documentation (as of 2026-11) and checked against `dighost.c`:
- `+short` always has a global effect and prints only rdata; `+noall +answer` keeps full records without comments; `+nocmd` removes the banner.
- `+tcp` forces TCP; the default is UDP, and ANY and IXFR queries use TCP unless overridden; `+ignore` suppresses the TCP retry on TC.
- `+timeout` defaults to 5 s (`UDP_TIMEOUT` in `dighost.h`) and values below 1 become 1; `+tries` defaults to 3 including the first try, `+retry` to 2 not counting it; in code, `setup_system` takes the default timeout, tries, and `ndots` from `options timeout`, `attempts`, and `ndots` in `/etc/resolv.conf` (`irs_resconf_gettimeout`, `irs_resconf_getattempts`, `irs_resconf_getndots` in `dighost.c`), and BIND's parser defaults attempts to 3 and ndots to 1 when the file is silent (`lib/dns/resconf.c`), so a resolv.conf with `options timeout:1 attempts:2` changes dig's defaults too.
- `+search` is off by default; `+domain=NAME` sets a one-entry search list and turns search on; `+ndots=D` sets the threshold, default from `resolv.conf` or 1.
  In `setup_lookup` a name with `count_dots >= ndots` is sent as given first, otherwise the first search entry is used; `recv_done` advances to the next origin only when the rcode is NXDOMAIN (`next_origin`), so a REFUSED or NODATA answer ends the search.
- `-x ADDR` builds `d.c.b.a.in-addr.arpa` or the 32-nibble `ip6.arpa` name and sets type PTR; `-f FILE` runs one query per line.
- `+trace` iterates from the root and sets `+dnssec` and `+cookie` to imitate a resolver; `+nsid` asks for an EDNS name server identifier; `+subnet=0` signals "do not use my address" (dig(1) options).
- `${HOME}/.digrc` is read before the arguments; `-r` disables it (dig(1)), but `-r` is "Invalid option" in dig 9.10.6 (measured), so the lab sets `HOME` to its own directory instead.
- Return codes: 0 "DNS response received, including NXDOMAIN status", 1 usage error, 8 batch file, 9 no reply, 10 internal error (dig(1) Return Codes); dig 9.10.6 exited 10 for a missing batch file (measured, the lab accepts 8 or 10).
- `dig_error` in `bin/dig/dig.c` writes `;; ...` messages with `printf`, so "no servers could be reached" appears on standard output and not on standard error, and `+short` does not suppress it.
  The wording changed in BIND 9.18.6 (CHANGES entry 5930, GL #3407, which rewrote the UDP retry logic): before it a UDP timeout prints one line, `;; connection timed out; no servers could be reached`, and from it on two, `;; communications error to 127.0.0.1#PORT: timed out` and then `;; no servers could be reached`, both still on standard output (measured with dig 9.10.6 on macOS and 9.20.30 in both matrix images; the lab asserts each form by the version `dig -v` reports).

### Negative answers and caching

A name error is rcode 3 (NXDOMAIN, the name does not exist); a name with no records of the asked type is rcode 0 with an empty answer (NODATA), and both carry the zone's SOA in the authority section so resolvers can cache the negative result for "the minimum of the MINIMUM field of the SOA record and the TTL of the SOA itself" (RFC 2308 Sections 3 and 5).
`dig` prints both as exit 0.
A server that cannot answer sets SERVFAIL (rcode 2) or REFUSED (rcode 5), and RFC 8914 adds an Extended DNS Error option that `dig` prints when present, with codes such as 3 (Stale Answer), 6 (DNSSEC Bogus), 15 (Blocked), and 23 (Network Error) (RFC 8914 Section 4); RFC 8767 allows a resolver to serve stale data when it cannot refresh.
An ANY query may be answered with a single synthesized HINFO record, "RFC8482", or with one RRset (RFC 8482 Section 4), so `dig ANY` is no longer a way to list a name's records.

### Names that never reach DNS

`.test` is reserved for testing (RFC 6761 Section 6.2), `.invalid` is reserved for names that are meant to be invalid (Section 6.4), and `.localhost` names should be answered by the resolver library with the loopback address and "SHOULD NOT" be sent to the configured caching server (Section 6.3).
`.local` is multicast DNS: "any DNS query for a name ending with `.local.` MUST be sent to the mDNS IPv4 link-local multicast address 224.0.0.251" (RFC 6762 Section 3), which is a libc or mDNSResponder behavior that `dig NAME.local` bypasses by sending the query to a unicast server.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| DNS label length, name length | 63 octets, 255 octets | RFC 1035 Section 2.3.4 |
| UDP message without EDNS | 512 octets | RFC 1035 Section 2.3.4, 4.2.1 |
| EDNS payload size values below 512 | treated as 512 | RFC 6891 Section 6.2.3 |
| Recommended EDNS buffer | 1232 octets, from the 1280 byte IPv6 minimum MTU | RFC 9715 |
| TCP framing | 2 byte big-endian length prefix | RFC 1035 Section 4.2.2 |
| glibc name servers used | 3 (`MAXNS`) | resolv.conf(5) |
| glibc `timeout`, `attempts`, `ndots` defaults and caps | 5 s cap 30; 2 cap 5; 1 cap 15 | resolv.conf(5); glibc-2.42 `resolv.h` |
| musl `timeout`, `attempts`, `ndots` defaults and caps | 5 s cap 60; 2 cap 10; 1 cap 15 | musl `resolvconf.c` |
| macOS search list | 6 domains, 256 characters | resolver(5) |
| glibc per-server UDP wait | `retrans << ns`, divided by server count when `ns > 0`, minimum 1 s | glibc-2.42 `res_send.c`, `send_dg` |
| dig `+timeout`, `+tries`, `+retry` defaults | 5 s, 3, 2, unless `/etc/resolv.conf` sets `timeout` or `attempts` | BIND 9 dig(1) `(as of 2026-11)`; `dighost.c` `setup_system` |
| dig return codes | 0, 1, 8, 9, 10 | BIND 9 dig(1) `(as of 2026-11)` |
| getent exit codes | 0, 1, 2, 3 | getent(1); FreeBSD getent(1); Alpine aports `main/musl/getent.c` (`RV_OK` to `RV_NOENUM`) |
| Negative-cache TTL in the lab's NXDOMAIN reply | 60 s, the minimum of SOA TTL 300 and MINIMUM 60 | lab test "NODATA and NXDOMAIN..." |
| Truncated reply size for `big.lab.test.` TXT | 30 bytes (12 header, 18 question) | lab server log |
| Full reply size for `big.lab.test.` TXT | 1271 bytes with OPT, 1260 without (above 1232) | lab server log |
| Default EDNS buffer of dig | 1232 in current BIND; 4096 in macOS dig 9.10.6 | BIND `bin/dig/dighost.h` `DEFAULT_EDNS_BUFSIZE` `(as of 2026-11)`; `dig +qr` on macOS, measured on 2026-11-28 |
| CVE-2015-7547 | glibc before 2.23, `send_dg` and `send_vc`, published 2016-02-18 | NVD |

## Portability

The shell-dependent behavior is how the output of `dig +short` becomes words, because DNS itself does not care which shell asks.
The lab runs `answers.sh split` (`set -- $out` over three `dig +short` lines) and `answers.sh read` (a `read -r` loop) under each shell it supports; the Status column says what I ran on macOS arm64 on 2026-11-28.

| Shell or tool | Unquoted `$out` splits the 3 answer lines | `read -r` loop count | Status |
|---|---|---|---|
| POSIX sh | yes, per XCU 2.6.5 when `IFS` is unset or default | 3 | spec (POSIX.1-2024 XCU 2.6.5); lab test 22 asserts 3 for every other shell family it supports |
| macOS bash 3.2 (`/bin/sh`) | 3 | 3 | measured here |
| current bash (5.3.15 locally) | 3 | 3 | measured here |
| zsh native | 1 (no splitting of unquoted parameter expansions) | 3 | measured here |
| zsh `--emulate sh` | 3 | 3 | measured here |
| dash (Homebrew) | 3 | 3 | measured here |
| ksh93 (macOS `/bin/ksh`, 93u+ 2012) | 3 | 3 | measured here |

The tool-side differences, each either measured in the lab or taken from the cited source:

| Tool | Behavior | Status |
|---|---|---|
| dig 9.10.6 (macOS) | no `-r`; default EDNS size 4096; missing batch file exits 10; `+search`, `+domain`, `+ndots`, `+short`, `+nsid`, `+bufsize`, `+ignore`, `+tcp` behave as the lab asserts | measured here |
| current BIND dig | `-r`; batch file exit 8; default EDNS size 1232; ANY over TCP by default; `+tls`, `+https`, `+yaml` | BIND 9 dig(1) and `dighost.h` `(as of 2026-11)` |
| dig 9.20.30 (Alpine 3.22 and Debian 13 images) | a UDP timeout prints `;; communications error to ADDR#PORT: timed out` and `;; no servers could be reached` on standard output, exit 9 | measured in the matrix |
| getent on glibc | `-s`, `-i`, `--no-addrconfig`; `hosts` asks IPv6 first | glibc-2.42 `getent.c`; the lab's Linux arm passed in the Debian 13 image (glibc 2.41) |
| getent on musl (Alpine) | no `-s` (`-s` is taken as an unknown database, exit 1); stops at the first failing key; databases `ethers group hosts ahosts ahostsv4 ahostsv6 networks passwd protocols services shadow shells` | Alpine aports `main/musl/getent.c` (`main`, `RV_USAGE` 1); the lab's Linux arm passed in the Alpine 3.22 image |
| getent on FreeBSD | `shells`, `utmpx`; exit codes 0 to 3 | FreeBSD getent(1) |
| getent on macOS | absent; use `dscacheutil -q host -a name NAME` and `scutil --dns` | measured here (`command -v getent` fails) |

## Worked example

The lab ([lab](../labs/11-dns-from-the-shell-dig-and-getent/)) compiles a toy authoritative server, `dnsd.c`, that binds UDP and TCP on `127.0.0.1` with one kernel-chosen port, serves the zone `lab.test.` (RFC 6761 reserves `.test`), and appends one line per query it receives to a log.
The tests run `dig` against it through the shell under test, so each assertion checks what `dig` printed and what it actually sent.

Simplified excerpt of `dnslab.sh` (the `dig` subcommand and the log accessor):

```sh
dig)
  dir=$1
  shift
  port=$(cat "$dir/port") || exit 1
  HOME=$dir exec dig @127.0.0.1 -p "$port" "$@"
  ;;
field)
  awk -v key="$2" '{ for (i = 1; i <= NF; i++) { split($i, kv, "="); if (kv[1] == key) print kv[2] } }' "$1/queries.log"
  ;;
```

Simplified excerpt of two tests in `dns.bats` (assertions as in the file, helper calls shortened):

```sh
@test "without EDNS a UDP answer over 512 bytes is truncated and dig retries over TCP" {
  start_server
  lab_dig +noedns +noall +comments big.lab.test TXT
  [ "$status" -eq 0 ]
  logged proto
  [ "$output" = "$(printf 'udp\ntcp')" ]
  logged tc
  [ "$output" = "$(printf '1\n0')" ]
}

@test "a query nobody answers makes dig exit 9 and print the timeout message on stdout, even with +short" {
  start_server
  run_lab_c 'HOME="$1" dig @127.0.0.1 -p "$2" +short +tries=1 +timeout=1 drop.lab.test >"$1/out" 2>"$1/err"; echo "$?"' sh "$DIR" "$PORT"
  [ "$output" = "9" ]
  # BIND 9.18.6 (change 5930, GL #3407) split the one-line message into a per-server warning and a final error
  if dig_at_least 9 18 6; then
    expected=";; communications error to 127.0.0.1#$PORT: timed out
;; no servers could be reached"
    [ "$(<"$DIR/out")" = "$expected" ]
  else
    grep -q '^;; connection timed out; no servers could be reached$' "$DIR/out"
  fi
  [ ! -s "$DIR/err" ]
}
```

What the server logged for a truncated query followed by its TCP retry, captured on macOS with dig 9.10.6 (the log is `key=value` pairs; fields shortened here to those that matter):

```text
proto=udp qname=big.lab.test. qtype=16 rd=1 edns=0 resp=NOERROR tc=1 an=0 len=30
proto=tcp qname=big.lab.test. qtype=16 rd=1 edns=0 resp=NOERROR tc=0 an=1 len=1260
```

Results of `bats --tap dns.bats` on macOS 27.3 (arm64), default `LAB_SHELL` (`sh`, bash 3.2.57 in POSIX mode), 2026-11-28:

```text
1..24
ok 1 dig +noall +answer prints one resource record per line: owner, TTL, class, type, data
ok 2 NODATA and NXDOMAIN are different answers, and the SOA TTL bounds the negative cache (RFC 2308)
ok 3 dig exits 0 for NXDOMAIN, so an exit-status test cannot detect a missing name
ok 4 dig exits 0 for REFUSED and SERVFAIL; the failure is only in the header
ok 5 a query nobody answers makes dig exit 9 and print the timeout message on stdout, even with +short
ok 6 command substitution around dig +short captures the timeout message as if it were an answer
ok 7 -f with a missing batch file is an error, and a bad query option exits 1
ok 8 batch mode (-f) sends the file's queries in order
ok 9 without EDNS a UDP answer over 512 bytes is truncated and dig retries over TCP
ok 10 +ignore keeps the truncated UDP answer: TC set, no records, no TCP retry
ok 11 an EDNS buffer that fits the answer avoids TCP, one that does not still falls back
ok 12 +tcp sends the query over TCP only
ok 13 query flags and EDNS options reach the wire as asked: RD, DO, NSID, no OPT
ok 14 an ANY query gets one synthesized HINFO, not the records (RFC 8482)
ok 15 +short on a CNAME prints the chain: the target name first, the address last
ok 16 an RRset is returned in rotating order, so the first answer is not a stable choice
ok 17 -x builds the in-addr.arpa name and, for IPv6, the 32-nibble ip6.arpa name
ok 18 with +search a relative name tries the search list first, advances only on NXDOMAIN, then tries the name as given
ok 19 ndots decides whether the name is tried as given first: dots >= ndots means yes, and REFUSED stops the search
ok 20 dig never reads /etc/hosts, while getaddrinfo does
ok 21 AI_NUMERICHOST makes getaddrinfo parse the string and never ask DNS
ok 22 word splitting of dig +short output: native zsh keeps one word, the other shells split into three
ok 23 getent: macOS has none and offers dscacheutil; Linux getent reports a missing key with status 2
ok 24 getent hosts reads /etc/hosts through NSS; glibc -s files restricts the lookup to it, musl has no -s
```

Tests 23 and 24 took their macOS arm here.
Their Linux arms (glibc and musl `getent`) ran in the matrix images on 2026-12-05, where all 24 tests passed under every shell of Alpine 3.22 (musl, dig 9.20.30) and Debian 13 (glibc 2.41, dig 9.20.30).

## Pitfalls

> [!warning] Exit status does not mean the name resolved
> Trigger: `if dig +short NAME >/dev/null; then ...` or `set -e` around `dig`.
> Symptom: the branch is taken for NXDOMAIN, NODATA, SERVFAIL, and REFUSED, because dig exits 0 whenever "a DNS response was received" (dig(1) Return Codes); the lab's test 3 and 4 run exactly this and see "found" for a missing name.
> Fix: test the output (`[ -n "$(dig +short NAME)" ]`, assigned first so the status is visible) or parse `status:` from the header, and use `getent` or `getaddrinfo` when you need an exit status that means "resolved".

> [!warning] The timeout message is data
> Trigger: `ip=$(dig +short @server NAME)` against a dead or filtered server.
> Symptom: `ip` holds `;; connection timed out; no servers could be reached` (dig before 9.18.6) or `;; communications error to ADDR#PORT: timed out` followed by `;; no servers could be reached` (9.18.6 and later), because `dig_error` prints with `printf` to standard output and `+short` does not suppress it (`bin/dig/dig.c`); the lab's test 5 shows standard error is empty and test 6 shows the capture, with `$?` equal to 9.
> Fix: check the status first (`ip=$(dig ...) || return`) and validate the value as an address, or send dig's output to a file.

> [!warning] The first line of +short is not the address
> Trigger: `dig +short alias.example | head -n 1` on a CNAME.
> Symptom: you get the CNAME target; the address is the last line, and RRset order rotates between queries, so even `head -n 1` on an A set is not stable (lab tests 15 and 16).
> Fix: filter by shape (an address pattern) or use `+short NAME A | tail -n 1` knowing the rotation, and never depend on order.

> [!warning] dig is not your program
> Trigger: "dig resolves it, curl does not".
> Symptom: the hosts file, the switch order, the search list and `ndots` of libc, systemd-resolved's per-link DNS, macOS scoped resolvers, or `AI_ADDRCONFIG` explain the difference; the lab's test 20 shows `dig localhost` reaching the DNS server while `getaddrinfo` answers from `/etc/hosts`.
> Fix: use `getent ahosts NAME` on Linux (the `getaddrinfo` path), `dscacheutil -q host -a name NAME` on macOS, and run `dig @SERVER` only to ask what that server says.

> [!warning] getent hosts hides the IPv4 addresses of a dual-stack name
> Trigger: `getent hosts www.example.com` for a name with both A and AAAA.
> Symptom: only IPv6 addresses print, because `hosts_keys` calls `gethostbyname2(AF_INET6)` first and uses `AF_INET` only when that returns nothing (glibc-2.42 `getent.c`); Alpine's `getent` has the same order (aports `main/musl/getent.c`, `hosts`).
> Fix: use `getent ahosts` or `ahostsv4` and `ahostsv6` to see what `getaddrinfo` returns.

> [!warning] Truncation and EDNS size
> Trigger: a large TXT or DNSKEY reply, or a firewall that drops fragments or TCP port 53.
> Symptom: `dig` prints `Truncated, retrying in TCP mode` and works, but a client that never retries over TCP, or a network that blocks TCP, sees an empty answer with the `tc` flag; with `+bufsize=1232` the lab's 1271 byte reply still truncates while `+bufsize=4096` fits (lab test 11).
> Fix: allow TCP port 53, keep the advertised size at or below 1232 (RFC 9715), and test with `dig +ignore +noedns` and `dig +tcp` to see each leg.

> [!warning] Search lists and ndots multiply queries
> Trigger: Kubernetes pods, whose generated `/etc/resolv.conf` has `search <namespace>.svc.cluster.local svc.cluster.local cluster.local` and `options ndots:5` (Kubernetes DNS documentation).
> Symptom: a name with fewer than 5 dots, such as `api.example.com`, is first tried with each search suffix, so one lookup sends several queries before the absolute one, each doubled for A and AAAA; this is derived from the rule in resolv.conf(5), not a measured count.
> Fix: write fully qualified names with a trailing dot in hot paths, or lower `ndots` through `dnsConfig`; `dig +search +ndots=5 NAME` reproduces the sequence, and the lab's tests 18 and 19 show the order and the NXDOMAIN-only advance on a toy zone.

> [!warning] A wrong resolv.conf looks like a slow network
> Trigger: three `nameserver` lines, the first dead.
> Symptom: every lookup waits 5 s on the first server before trying the second (glibc), or sends to all three at once (musl), so the same file gives 5 s stalls on Debian and none on Alpine.
> Fix: put the healthy server first or set `options timeout:1 attempts:2`, and measure with `time getent ahosts NAME`.

> [!warning] DNS was not the only dependency in the 2021 Facebook outage
> Trigger: authoritative DNS servers that withdraw their own BGP advertisements when they cannot reach the data centers.
> Symptom: in the outage Facebook described on 2021-10-05, "our DNS servers became unreachable even though they were still operational" (engineering.fb.com).
> Fix: a resolver-side debugging session looks like `dig @authoritative NAME` timing out with exit 9 while the servers are healthy; check reachability of the server address (see [[ip-and-ss]]) before blaming zone data.

## Security and robustness

- Treat every DNS reply as untrusted input.
  CVE-2015-7547 (glibc `send_dg` and `send_vc`, fixed in 2.23) let a crafted reply to the dual A and AAAA queries overflow a stack buffer in any program calling `getaddrinfo` (NVD; Google Security Blog, 2016-02).
  The mitigation was a libc update, and the lesson is that parsing "just a hostname" runs network-controlled data through your process.
- DNS over plain UDP is spoofable.
  CVE-2008-1447 (the "Kaminsky bug", NVD published 2008-07-08) was cache poisoning through "insufficient randomness of DNS transaction IDs and source ports"; source port randomization and DNS cookies (RFC 7873) raise the cost, and DNSSEC validation with `trust-ad` only helps if the path to the validating resolver is trusted (resolv.conf(5) `trust-ad`).
- `dig +dnssec` shows RRSIG records but does not validate; `delv` validates (BIND 9 delv(1)).
  The AD bit in a `dig` reply is trustworthy only when you trust the server and the network path to it.
- Never put a TSIG secret on the command line with `-y`: the dig manual warns it "may be visible in the output from ps"; use `-k keyfile` (dig(1)).
- Scripts must bound every lookup: `dig +timeout=2 +tries=1` and `timeout 5 getent ...` stop a dead server from stalling a pipeline, and glibc's own worst case is derived above at 10 s for one server.
- A missing answer is not a negative answer: NXDOMAIN, NODATA, SERVFAIL, REFUSED, and a timeout are five different states and a robust script distinguishes them, using `+noall +comments` for the header or a resolver library.
- Do not feed attacker-chosen names to shell code through `$(dig ...)` without quoting, and do not run `eval` on dig output; TXT records are arbitrary bytes.
- IDN: dig converts input names unless `+noidn` or `IDN_DISABLE` is set; glibc `getent` applies `AI_IDN` unless `-i` is given (getent(1)), so the same Unicode name can take different forms in the two tools.

## The principal's view

The decision is which layer owns name resolution in a system and how it is observed.
For anything an operator touches at 3 a.m., standardize two commands and teach the difference: `getent ahosts NAME` (what my libc will do, including `/etc/hosts`, the switch, and search) and `dig @SERVER NAME TYPE +noall +comments +answer` (what that server says, with the header).
The first answers "why does my service fail to connect"; the second answers "is this server correct", and confusing them is the commonest source of wasted incident time.

The trade-off of the libc path is opacity and policy you do not control: `AI_ADDRCONFIG` narrowing, address sorting by RFC 6724 and `gai.conf`, a switch that may include `mdns`, `resolve`, or `ldap`, and a resolver (glibc, musl, macOS) with different timeouts and parallelism.
The trade-off of the dig path is that it is faithful to the server and unfaithful to the application.

Move away from shell tooling when you need correctness under load: a service that must resolve names should use a real resolver library with explicit timeouts, caching with TTL respect (and serve-stale policy per RFC 8767 if availability matters), and metrics, not `popen("dig +short")`.
For fleet-wide questions use the monitoring path of your DNS platform, not a loop of `dig`, and when a lookup problem is really about whether a port is reachable or a certificate matches, switch to [[openssl-s_client-and-TLS-Debugging]] and [[ip-and-ss]].
Containers deserve a policy decision of their own: the `ndots` and search list that Kubernetes injects change both latency and query volume, and musl-based images resolve differently from glibc ones with the same file.

## Interview questions

> [!question] L5: `dig +short example.test` printed nothing and your script's `if dig ...` took the success branch. Why?
>
> > [!success]- Answer
> > `dig` exits 0 whenever it received a DNS response, and NXDOMAIN and NODATA are responses, so the exit status says nothing about whether the name exists.
> > The script must test whether the output is empty, or read the `status:` field, or use `getent` which exits 2 for a missing key.
> >
> > Follow-up: what exit status does `dig` give when nothing answers, and where does the message go?

> [!question] L5: What is the difference between `getent hosts NAME` and `dig NAME`?
>
> > [!success]- Answer
> > `getent hosts` calls libc (`gethostbyname2`) and so honors `/etc/nsswitch.conf`, `/etc/hosts`, and the stub resolver settings, while `dig` builds its own query and asks a DNS server directly.
> > A name in `/etc/hosts` resolves with `getent` and gives nothing with `dig`; a name with an `ndots` or search-list surprise can behave differently in each.
> >
> > Follow-up: which `getent` database follows the same path as `getaddrinfo`?

> [!question] L6: Predict the output of three consecutive runs of `dig +short multi.lab.test A | head -n 1` against a fresh lab server.
> The zone holds 192.0.2.1, 192.0.2.2, and 192.0.2.3 for that name, and the server rotates the order by one position per query, starting from the first.
>
> > [!success]- Answer
> > They print `192.0.2.1`, then `192.0.2.2`, then `192.0.2.3`, which is what lab test 16 asserts.
> > The point is that the first record of an RRset is not stable, so "take the first line" is a bug when the set has more than one member.
> >
> > Follow-up: how does a client such as `getaddrinfo` change the order after receiving it?

> [!question] L6: Debug this script, which must set `ip` to the address of its first argument and exit non-zero on failure.
> ```sh
> #!/bin/sh
> set -e
> ip=$(dig +short "$1" | tail -n 1)
> [ -n "$ip" ] || exit 1
> echo "$ip"
> ```
>
> > [!success]- Answer
> > There are two faults.
> > The pipeline's status is `tail`'s, so a `dig` timeout (exit 9) is invisible even under `set -e`.
> > On a timeout `dig +short` still prints `;; connection timed out; no servers could be reached` to standard output, so `ip` is that message and the `-n` test passes.
> > Fix: run `dig` to a file, check its status, then select only lines that match an address pattern.
> >
> > Follow-up: how would you tell NXDOMAIN from NODATA from SERVFAIL in the same script?

> [!question] L6: With the same `/etc/resolv.conf` whose first nameserver is dead, why is a glibc image slow and an Alpine image not?
>
> > [!success]- Answer
> > musl sends each unanswered query to all configured servers in parallel and retries every `timeout / attempts` seconds, accepting the first valid reply, while glibc tries servers one at a time with a growing wait (`retrans << ns`, divided by the server count after the first).
> > So one dead server costs glibc 5 s per attempt and musl almost nothing, and musl ignores `rotate` and `single-request`.
> >
> > Follow-up: what do `ndots:5` and the Kubernetes search list do to the query count?

> [!question] L6: Why can a reply to `dig big.example TXT` succeed with `Truncated, retrying in TCP mode` while a client library gets nothing?
>
> > [!success]- Answer
> > Over UDP the answer exceeded the size the client advertised (512 without EDNS, the EDNS payload size otherwise), so the server set TC and returned no records, and `dig` retries over TCP on its own.
> > A client that does not implement the TCP fallback, or a network that blocks TCP/53, sees the empty truncated reply.
> > RFC 9210 requires clients to support TCP for this retry.
> >
> > Follow-up: which `dig` flags let you inspect each leg separately?

> [!question] L7+: Design a resolver-debugging runbook for a fleet of mixed Debian, Alpine, and macOS hosts.
>
> > [!success]- Answer
> > Step 1: observe what the application path does with `getent ahosts NAME` on Linux and `dscacheutil -q host -a name NAME` on macOS, with a timeout, and record the time.
> > Step 2: inspect the configuration that path uses: `nsswitch.conf`, `resolv.conf`, `resolvectl status` or `scutil --dns`, and the container's injected search list and `ndots`.
> > Step 3: ask the server directly with `dig @SERVER NAME TYPE +noall +comments +answer` and again with `+tcp` and `+bufsize=1232` to separate truncation, MTU, and server faults.
> > Step 4: capture packets only when the two disagree, see [[tcpdump-and-tshark]].
> > The runbook states explicitly that `dig` and `getent` can legitimately disagree.
> >
> > Follow-up: how do you make the runbook safe for scripts, with timeouts and exit statuses?

> [!question] L7+: Name three reasons `getaddrinfo` returns only IPv4 addresses although `dig` shows an AAAA record.
>
> > [!success]- Answer
> > `AI_ADDRCONFIG` (the default for glibc with null hints) drops IPv6 results when the host has no non-loopback IPv6 address, and glibc narrows the query to `AF_INET` in that case before it asks.
> > The `options no-aaaa` setting (glibc 2.36) suppresses AAAA queries, and `RES_OPTIONS` can set it per process.
> > The nsswitch order may answer from `/etc/hosts` first, with only an IPv4 line, and `dig` never looks there.
> >
> > Follow-up: which `getent` option bypasses the first cause on glibc 2.42?

> [!question] L7+: Why is parsing `dig` text in production a mistake, and what replaces it?
>
> > [!success]- Answer
> > The output format is a diagnostic display that changed across BIND versions (flags, banners, `+short` details, exit codes such as 8 versus 10 for a missing batch file), and failures arrive on standard output, so parsers silently accept error text as data.
> > Use `getaddrinfo` or a resolver library with explicit timeouts for application lookups, and `dig` only for human diagnosis or with `+noall +answer` and a validating parser in tooling.
> >
> > Follow-up: what does `+yaml` offer and why is it still a diagnostic format?

## Related

Prerequisites: [[ip-and-ss]]

Next: [[openssl-s_client-and-TLS-Debugging]]

See also: [[netcat-and-socat]], [[tcpdump-and-tshark]], [[SSH-Config-and-ProxyJump]]

Across the vault: [[DNS-and-CDN]].

## Further reading

- BIND 9 manual pages (dig, delv, nslookup): https://bind9.readthedocs.io/en/latest/manpages.html - the authoritative option, query default, and return-code reference for `dig`.
- BIND 9 `bin/dig/dighost.c` and `bin/dig/dig.c`: https://gitlab.isc.org/isc-projects/bind9/-/raw/main/bin/dig/dighost.c - `setup_lookup`, `next_origin`, `recv_done`, and `dig_error` define search, retry, and message routing.
- glibc `nss/getent.c`, `nss/getaddrinfo.c`, `resolv/res_send.c` (tag glibc-2.42): https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=nss/getent.c;hb=refs/tags/glibc-2.42 - the implementation of `getent hosts`, `ahosts`, address-family narrowing, and the UDP retry schedule.
- musl `src/network/lookup_name.c`, `res_msend.c`, `resolvconf.c`: https://git.musl-libc.org/cgit/musl/plain/src/network/res_msend.c - the parallel, interval-based resolver Alpine uses.
- getent(1), nsswitch.conf(5), resolv.conf(5), getaddrinfo(3) (Linux man-pages 6.19): https://man7.org/linux/man-pages/man5/resolv.conf.5.html - option names, defaults, caps, and the glibc version each appeared in.
- resolver(5) on macOS: https://keith.github.io/xcode-man-pages/resolver.5.html - why `/etc/resolv.conf` is not the macOS resolver configuration.
- POSIX.1-2024 `getaddrinfo`: https://pubs.opengroup.org/onlinepubs/9799919799/functions/getaddrinfo.html - the specified flags, defaults, and `EAI_*` errors.
- RFC 1035 (https://www.rfc-editor.org/rfc/rfc1035.txt), RFC 6891, RFC 9210, RFC 9715 - the wire format, EDNS0, mandatory TCP, and the 1232 byte buffer rationale.
- RFC 2308 (https://www.rfc-editor.org/rfc/rfc2308.txt) and RFC 8482 - negative caching and the end of useful ANY queries.
- RFC 6761 and RFC 6762 - reserved names and why `.local` bypasses unicast DNS.
- Google Security Blog on CVE-2015-7547: https://security.googleblog.com/2016/02/cve-2015-7547-glibc-getaddrinfo-stack.html - the resolver bug in the `getaddrinfo` path.
- Facebook outage details (2021-10-05): https://engineering.fb.com/2021/10/05/networking-infrastructure/outage-details/ - DNS servers unreachable through their own health-driven BGP withdrawal.
- Kubernetes DNS for Services and Pods: https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/ - the injected search list and `ndots:5`.
