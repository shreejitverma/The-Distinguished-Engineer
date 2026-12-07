# Shell matrix image 2 of 2: GNU userland, dash as /bin/sh, ksh93u+m, posh, mksh, zsh, and BusyBox,
# plus three awks (mawk as the default awk, gawk, and original-awk, the one true awk) for awk portability labs,
# gcc so system-call labs can compile their C probes, procps because bats needs ps or pkill to enforce BATS_TEST_TIMEOUT,
# and the text and data tools that labs study (curl, dig, direnv, DuckDB, fish, fzf, git, GNU parallel, iproute2, jq, lsof, make, Miller, OpenBSD netcat, Oils, OpenSSH client and server, OpenSSL, ripgrep, shellcheck, socat, sqlite3, strace, tcpdump, tshark, xmlstarlet, xz, yq, zoxide, zstd).
# direnv is the pinned upstream release rather than trixie's 2.32.1, so the matrix covers current direnv (Alpine 3.22 has 2.36).
# Built and run by labs/run-matrix.sh --containers; the base tag is pinned so a run is reproducible.
# Oils (osh and ysh) is not packaged here, so lab 06-oils-and-ysh gets the release CI builds, from the pinned source tarball.
FROM debian:trixie-slim AS oils
ARG OILS_VERSION=0.38.0
ARG OILS_SHA256=a33453722819b55ee552bfd7f3c2bab8f1940def55d5c8b46af16ce95bdf8803
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends ca-certificates curl g++ libreadline-dev make >/dev/null \
  && cd /tmp \
  && curl -fsSLo oils.tar.gz "https://oils.pub/download/oils-for-unix-${OILS_VERSION}.tar.gz" \
  && echo "${OILS_SHA256}  oils.tar.gz" | sha256sum -c - >/dev/null \
  && tar -xzf oils.tar.gz \
  && cd "oils-for-unix-${OILS_VERSION}" \
  && ./configure --prefix /usr/local >/dev/null \
  && _build/oils.sh >/dev/null \
  && ./install >/dev/null

FROM debian:trixie-slim
RUN apt-get update -qq \
  && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends bash bats bind9-dnsutils busybox ca-certificates curl dash fish fzf gawk gcc git iproute2 jq ksh93u+m libc6-dev libreadline8t64 lsof make mawk miller mksh netcat-openbsd openssh-client openssh-server openssl original-awk parallel posh procps ripgrep shellcheck socat sqlite3 strace tcpdump tshark xmlstarlet xz-utils zoxide zsh zstd >/dev/null \
  && rm -rf /var/lib/apt/lists/* \
  && update-alternatives --quiet --set awk /usr/bin/mawk \
  && dpkg-query -W -f='${Package}-${Version}\n' bash bats busybox coreutils dash gawk ksh93u+m mawk mksh original-awk posh zsh | sort > /etc/shell-matrix-versions
ARG DIRENV_VERSION=2.38.2
RUN arch=$(dpkg --print-architecture) \
  && case $arch in \
    amd64) sum=148820a187930d36ca6a204504e5cdb30d8396cd1a97e64c3b3f10d793c11247 ;; \
    arm64) sum=ec2a32dbe2f19dd085bd9315a1b4ea88b55ec288aa7eabe8723490baf466cb23 ;; \
    *) echo "no pinned direnv checksum for $arch" >&2; exit 1 ;; \
  esac \
  && curl -fsSLo /usr/local/bin/direnv "https://github.com/direnv/direnv/releases/download/v${DIRENV_VERSION}/direnv.linux-${arch}" \
  && echo "$sum  /usr/local/bin/direnv" | sha256sum -c - >/dev/null \
  && chmod 0755 /usr/local/bin/direnv \
  && echo "direnv-$(direnv version)" >> /etc/shell-matrix-versions
# shfmt at the gate's pinned version, so lab 14-shfmt studies the formatter the gate runs.
ARG TARGETARCH
RUN case "$TARGETARCH" in \
    amd64) sum=76e77641faa025814b77f153b29796b8e6fa2fca03e0c76a691608b86c7ea7bf ;; \
    arm64) sum=5f2db09dae91fca848f7adbdd014632e921a383863a2ad7e0450ad3aba0c6489 ;; \
    *) echo "no pinned shfmt checksum for $TARGETARCH" >&2; exit 1 ;; \
  esac \
  && curl -fsSLo /usr/local/bin/shfmt "https://github.com/mvdan/sh/releases/download/v3.14.1/shfmt_v3.14.1_linux_${TARGETARCH}" \
  && echo "$sum  /usr/local/bin/shfmt" | sha256sum -c - >/dev/null \
  && chmod 0755 /usr/local/bin/shfmt
# Pinned upstream tools that labs study and the distribution lacks or ships a different variant of:
# DuckDB 2.0.1 (09-duckdb-from-the-shell needs v2.0 or later) and mikefarah yq v4.54.3 (09-yq-variants-and-yaml-hazards).
ARG DUCKDB_VERSION=2.0.1
ARG YQ_VERSION=4.54.3
RUN case "$TARGETARCH" in \
    amd64) duck=b676268be4d39e4e41a904442c9796c9914e645cc085c7505f048f2c992b5eca; yq=129534601871538efe0ba4c5e62a34fb1d5f469bcb975c4fddeb467d82974973 ;; \
    arm64) duck=84e37891fcc45c887e30220f51a4914995cd8174139e87f8efd311ac83c956a7; yq=89f69310b61b68d1245065a1241d1fc843f7a36cd6103ffd77ad987613bd1b67 ;; \
    *) echo "no pinned duckdb or yq checksum for $TARGETARCH" >&2; exit 1 ;; \
  esac \
  && curl -fsSLo /tmp/duckdb.tar.gz "https://github.com/duckdb/duckdb/releases/download/v${DUCKDB_VERSION}/duckdb-cli-linux-${TARGETARCH}.tar.gz" \
  && echo "$duck  /tmp/duckdb.tar.gz" | sha256sum -c - >/dev/null \
  && tar -xzf /tmp/duckdb.tar.gz -C /usr/local/bin duckdb \
  && rm /tmp/duckdb.tar.gz \
  && curl -fsSLo /usr/local/bin/yq "https://github.com/mikefarah/yq/releases/download/v${YQ_VERSION}/yq_linux_${TARGETARCH}" \
  && echo "$yq  /usr/local/bin/yq" | sha256sum -c - >/dev/null \
  && chmod 0755 /usr/local/bin/duckdb /usr/local/bin/yq
COPY --from=oils /usr/local/bin/ /usr/local/bin/
# Labs run unprivileged so permission and ownership behavior matches a normal user.
RUN useradd --create-home lab
USER lab
WORKDIR /home/lab
