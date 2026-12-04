# Shell matrix image 1 of 2: BusyBox userland, five bash releases, the small POSIX shells, and gcc for C probes,
# plus the non-BusyBox tools that labs study (curl, direnv, iproute2, make, Miller, OpenSSH, perl, ripgrep, ShellCheck, sqlite, xz, zstd); coreutils stays out so the userland is BusyBox.
# Each bash comes from the official `bash` image for that release, copied next to Alpine's own shells.
# Built and run by labs/run-matrix.sh --containers; tags are pinned so a run is reproducible.
FROM bash:3.2 AS bash32
FROM bash:4.4 AS bash44
FROM bash:5.1 AS bash51
FROM bash:5.2 AS bash52
FROM bash:5.3 AS bash53

FROM alpine:3.22
RUN apk add --no-cache bash bats curl dash direnv gcc iproute2 make miller mksh musl-dev ncurses-libs openssh-client openssh-keygen perl readline ripgrep shellcheck sqlite xz yash zsh zstd \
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
# Labs run unprivileged so permission and ownership behavior matches a normal user.
RUN adduser -D lab
USER lab
WORKDIR /home/lab
