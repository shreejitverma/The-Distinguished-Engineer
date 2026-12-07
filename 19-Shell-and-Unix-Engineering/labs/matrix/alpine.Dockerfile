# Shell matrix image 1 of 2: BusyBox userland, five bash releases, the small POSIX shells, and gcc for C probes,
# plus the non-BusyBox tools that labs study (curl, dig, direnv, DuckDB, fish, fzf, git, iproute2, jq, Linux headers, lsof, make, Miller, Oils, OpenSSH client and server, OpenSSL, perl, ripgrep, ShellCheck, socat, sqlite, strace, tcpdump, tshark, xmlstarlet, xz, yq, zoxide, zstd); coreutils stays out so the userland is BusyBox.
# Each bash comes from the official `bash` image for that release, copied next to Alpine's own shells.
# Built and run by labs/run-matrix.sh --containers; tags are pinned so a run is reproducible.
# Oils (osh and ysh) is not packaged here, so lab 06-oils-and-ysh gets the release CI builds, from the pinned source tarball.
FROM alpine:3.22 AS oils
ARG OILS_VERSION=0.38.0
ARG OILS_SHA256=a33453722819b55ee552bfd7f3c2bab8f1940def55d5c8b46af16ce95bdf8803
RUN apk add --no-cache curl g++ make readline-dev \
  && cd /tmp \
  && curl -fsSLo oils.tar.gz "https://oils.pub/download/oils-for-unix-${OILS_VERSION}.tar.gz" \
  && echo "${OILS_SHA256}  oils.tar.gz" | sha256sum -c - >/dev/null \
  && tar -xzf oils.tar.gz \
  && cd "oils-for-unix-${OILS_VERSION}" \
  && ./configure --prefix /usr/local >/dev/null \
  && _build/oils.sh >/dev/null \
  && ./install >/dev/null

FROM bash:3.2 AS bash32
FROM bash:4.4 AS bash44
FROM bash:5.1 AS bash51
FROM bash:5.2 AS bash52
FROM bash:5.3 AS bash53

FROM alpine:3.22
RUN apk add --no-cache bash bats bind-tools curl dash direnv fish fzf gcc git iproute2 jq libstdc++ linux-headers lsof make miller mksh musl-dev ncurses-libs openssh-client openssh-keygen openssh-server openssl perl readline ripgrep shellcheck socat sqlite strace tcpdump tshark xmlstarlet xz yash zoxide zsh zstd \
  && apk list --installed bash bats busybox dash mksh yash zsh | cut -d' ' -f1 | sort > /etc/shell-matrix-versions
COPY --from=bash32 /usr/local/bin/bash /opt/shells/bash-3.2
COPY --from=bash44 /usr/local/bin/bash /opt/shells/bash-4.4
COPY --from=bash51 /usr/local/bin/bash /opt/shells/bash-5.1
COPY --from=bash52 /usr/local/bin/bash /opt/shells/bash-5.2
COPY --from=bash53 /usr/local/bin/bash /opt/shells/bash-5.3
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
    amd64) duck=a4b71ca703c143b1ee198a1d2d4c49778fc6660157098782acb94973a3ebcea1; yq=129534601871538efe0ba4c5e62a34fb1d5f469bcb975c4fddeb467d82974973 ;; \
    arm64) duck=70b9c629688ba8a76e15021b4b9e2ee5687e04d835d2d2f14367ea698bcca913; yq=89f69310b61b68d1245065a1241d1fc843f7a36cd6103ffd77ad987613bd1b67 ;; \
    *) echo "no pinned duckdb or yq checksum for $TARGETARCH" >&2; exit 1 ;; \
  esac \
  && curl -fsSLo /tmp/duckdb.tar.gz "https://github.com/duckdb/duckdb/releases/download/v${DUCKDB_VERSION}/duckdb-cli-linux-${TARGETARCH}-musl.tar.gz" \
  && echo "$duck  /tmp/duckdb.tar.gz" | sha256sum -c - >/dev/null \
  && tar -xzf /tmp/duckdb.tar.gz -C /usr/local/bin duckdb \
  && rm /tmp/duckdb.tar.gz \
  && curl -fsSLo /usr/local/bin/yq "https://github.com/mikefarah/yq/releases/download/v${YQ_VERSION}/yq_linux_${TARGETARCH}" \
  && echo "$yq  /usr/local/bin/yq" | sha256sum -c - >/dev/null \
  && chmod 0755 /usr/local/bin/duckdb /usr/local/bin/yq
COPY --from=oils /usr/local/bin/ /usr/local/bin/
# Labs run unprivileged so permission and ownership behavior matches a normal user.
RUN adduser -D lab
USER lab
WORKDIR /home/lab
