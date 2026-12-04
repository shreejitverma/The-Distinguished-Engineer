# Shell matrix image 2 of 2: GNU userland, dash as /bin/sh, ksh93u+m, posh, mksh, zsh, and BusyBox,
# plus three awks (mawk as the default awk, gawk, and original-awk, the one true awk) for awk portability labs,
# gcc so system-call labs can compile their C probes, procps because bats needs ps or pkill to enforce BATS_TEST_TIMEOUT,
# and the text and data tools that labs study (curl, direnv, GNU parallel, iproute2, make, Miller, OpenSSH, ripgrep, shellcheck, sqlite3, xz, zstd).
# direnv is the pinned upstream release rather than trixie's 2.32.1, so the matrix covers current direnv (Alpine 3.22 has 2.36).
# Built and run by labs/run-matrix.sh --containers; the base tag is pinned so a run is reproducible.
FROM debian:trixie-slim
RUN apt-get update -qq \
  && apt-get install -y -qq --no-install-recommends bash bats busybox ca-certificates curl dash gawk gcc iproute2 ksh93u+m libc6-dev make mawk miller mksh openssh-client original-awk parallel posh procps ripgrep shellcheck sqlite3 xz-utils zsh zstd >/dev/null \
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
# Labs run unprivileged so permission and ownership behavior matches a normal user.
RUN useradd --create-home lab
USER lab
WORKDIR /home/lab
