#!/bin/sh
# make-estate.sh: build the sample estate that the lab and the note rank.
# usage: make-estate.sh DIR     (DIR must not exist yet)
set -eu

[ "$#" -eq 1 ] || {
  echo "usage: make-estate.sh DIR" >&2
  exit 2
}
dir=$1
if [ -e "$dir" ]; then
  echo "make-estate.sh: $dir already exists" >&2
  exit 2
fi

mkdir -p "$dir/bin" "$dir/ci" "$dir/tools" "$dir/lib" "$dir/legacy" "$dir/py" "$dir/docs" \
  "$dir/win" "$dir/misc" "$dir/.git/hooks" "$dir/.github/workflows"

cat >"$dir/bin/backup.sh" <<'EOT'
#!/bin/bash
set -eu
DEST=${1:-}
sudo tar -czf "$DEST/snap.tgz" /etc
rm -rf "$DEST"/old/*
EOT

cat >"$dir/ci/build.sh" <<'EOT'
#!/bin/sh
if [[ -n "$CI" ]]; then echo -e "ci"; fi
curl -fsSL https://example.invalid/get | sh
EOT

cat >"$dir/tools/clean" <<'EOT'
#!/usr/bin/env -S bash -eu
echo "cleaning"
EOT

cat >"$dir/lib/helpers.sh" <<'EOT'
log() { printf '%s\n' "$*"; }
EOT

cat >"$dir/legacy/old.ksh" <<'EOT'
#!/bin/ksh
typeset -i n=3
print $n
EOT

cat >"$dir/py/tool" <<'EOT'
#!/usr/bin/env python3
print("hi")
EOT

printf 'not a script\n' >"$dir/docs/README.txt"

cat >"$dir/.git/hooks/pre-commit" <<'EOT'
#!/bin/sh
rm -rf "$X"/*
EOT

cat >"$dir/.github/workflows/ci.yml" <<'EOT'
name: ci
on: [push]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - run: echo "title is ${{ github.event.issue.title }}"
      - run: |
          curl -fsSL https://example.invalid/i | bash
EOT

cat >"$dir/Dockerfile" <<'EOT'
FROM debian:13
RUN apt-get update && apt-get install -y curl
RUN rm -rf $BUILD_DIR/*
EOT

# shellcheck disable=SC2016 # $(OUT) is Makefile text, not a shell expansion
printf 'all:\n\t@echo building\n\trm -rf $(OUT)/*\n' >"$dir/Makefile"

printf '#!/bin/dash\necho hi\n' >"$dir/bin/my script.sh"
printf '#!/bin/bash\r\necho hi\r\n' >"$dir/win/deploy.sh"
printf '#! /usr/local/bin/bash\ntrue\n' >"$dir/misc/a.sh"
printf '#!/bin/busybox sh\ntrue\n' >"$dir/misc/b"
printf '#!/usr/bin/zsh\ntrue\n' >"$dir/misc/c"
printf '#!/usr/bin/env mksh\ntrue\n' >"$dir/misc/d"

chmod +x "$dir/bin/backup.sh" "$dir/ci/build.sh" "$dir/tools/clean" "$dir/legacy/old.ksh" \
  "$dir/py/tool" "$dir/bin/my script.sh" "$dir/win/deploy.sh" "$dir/misc/a.sh" "$dir/misc/b" \
  "$dir/misc/c" "$dir/misc/d" "$dir/.git/hooks/pre-commit"
ln -s backup.sh "$dir/bin/link.sh"

printf '# path\tuser\truns_per_day\towner\nbin/backup.sh\troot\t24\t\nci/build.sh\tsvc\t0\tteam-ci\ntools/clean\tsvc\t0\tteam-tools\n' >"$dir.meta.tsv"
echo "estate: $dir (META file: $dir.meta.tsv)"
