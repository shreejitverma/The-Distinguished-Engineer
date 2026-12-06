#!/bin/sh
# tlslab.sh - build a throwaway PKI and local TLS servers, then probe them with openssl s_client.
# Everything lives under the directory given as DIR; nothing outside it is touched.
#
#   tlslab.sh openssl-path                 print the OpenSSL 3.x or 4.x binary the lab uses
#   tlslab.sh openssl-version              print its version number, for example 3.5.9
#   tlslab.sh errstr CODE...               print the library's text for packed error codes (openssl errstr)
#   tlslab.sh build DIR                    compile labtool.c into DIR/labtool
#   tlslab.sh pki DIR                      create ca, int, leaf, other, leaf2 and client credentials
#   tlslab.sh serve DIR NAME [S_SERVER...] start an s_server on 127.0.0.1, print its port
#                                          (CERT=leaf2 serves that credential instead of leaf)
#   tlslab.sh serve-tcp DIR NAME MODE      start a plain-text banner server (smtp or plain), print its port
#   tlslab.sh stop DIR NAME                stop a server started by serve or serve-tcp
#   tlslab.sh probe DIR PORT [S_CLIENT...] run a bounded s_client and print stdout and stderr together
#                                          (HOLD=N keeps stdin open N seconds, INPUT=text is sent first,
#                                          TLS_PROBE_HOST=name connects to a name instead of 127.0.0.1)
#   tlslab.sh expires-within DIR PORT SECS exit 0 if the served leaf outlives SECS, 1 if not, 3 if no cert
#   tlslab.sh split-chain DIR PORT OUTDIR  write the certificates the server sent as OUTDIR/cert-N.pem
#
# Written for POSIX sh: no local, no arrays, no [[ ]], no process substitution.

here=$(cd "$(dirname "$0")" && pwd)

# find_openssl: print the first OpenSSL 3.x or 4.x binary; LibreSSL's s_server cannot listen on port 0.
find_openssl() {
  if [ -n "${OPENSSL-}" ]; then
    set -- "$OPENSSL"
  else
    set -- openssl /opt/homebrew/opt/openssl@4/bin/openssl /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl
  fi
  # The variable is bin, not path: in zsh, path is the array tied to PATH, so assigning it rewrites PATH.
  for cand in "$@"; do
    bin=$(command -v "$cand") || continue
    ver=$("$bin" version 2>/dev/null) || continue
    case $ver in
      "OpenSSL 3."* | "OpenSSL 4."*)
        printf '%s\n' "$bin"
        return 0
        ;;
      *) ;;
    esac
  done
  printf 'tlslab: no OpenSSL 3.x or 4.x found; set OPENSSL to one\n' >&2
  return 1
}

OSSL=$(find_openssl) || exit 1

# quiet LOG CMD...: run CMD with output captured in LOG; show the log only when CMD fails.
quiet() {
  log=$1
  shift
  if "$@" >>"$log" 2>&1; then
    return 0
  fi
  cat "$log" >&2
  return 1
}

# issue DIR NAME CN EXTENSIONS ISSUER: key, request, and a 10-day certificate signed by ISSUER.
issue() {
  dir=$1 name=$2 cn=$3 ext=$4 issuer=$5
  quiet "$dir/pki.log" "$OSSL" ecparam -genkey -name prime256v1 -noout -out "$dir/$name.key" || return 1
  printf '[req]\ndistinguished_name=dn\nprompt=no\n[dn]\nCN=%s\n' "$cn" >"$dir/$name.cnf"
  printf '%b\n' "$ext" >"$dir/$name.ext"
  quiet "$dir/pki.log" "$OSSL" req -new -key "$dir/$name.key" -config "$dir/$name.cnf" -out "$dir/$name.csr" || return 1
  quiet "$dir/pki.log" "$OSSL" x509 -req -in "$dir/$name.csr" -CA "$dir/$issuer.pem" -CAkey "$dir/$issuer.key" \
    -CAcreateserial -days 10 -extfile "$dir/$name.ext" -out "$dir/$name.pem"
}

cmd_pki() {
  dir=$1
  mkdir -p "$dir"
  : >"$dir/pki.log"
  quiet "$dir/pki.log" "$OSSL" ecparam -genkey -name prime256v1 -noout -out "$dir/ca.key" || return 1
  printf '%s\n' '[req]' 'distinguished_name=dn' 'prompt=no' 'x509_extensions=v3' '[dn]' 'CN=Lab Root CA' '[v3]' \
    'basicConstraints=critical,CA:TRUE' 'keyUsage=critical,keyCertSign,cRLSign' 'subjectKeyIdentifier=hash' >"$dir/ca.cnf"
  quiet "$dir/pki.log" "$OSSL" req -new -x509 -key "$dir/ca.key" -days 30 -config "$dir/ca.cnf" -out "$dir/ca.pem" || return 1
  leaf='basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid'
  issue "$dir" int 'Lab Int CA' \
    'basicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid' ca || return 1
  issue "$dir" leaf app.lab.test "$leaf"'\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:app.lab.test,IP:127.0.0.1' ca || return 1
  issue "$dir" other other.lab.test "$leaf"'\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:other.lab.test' ca || return 1
  issue "$dir" leaf2 chain.lab.test "$leaf"'\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:chain.lab.test' int || return 1
  issue "$dir" client client1 "$leaf"'\nextendedKeyUsage=clientAuth' ca
}

cmd_build() {
  dir=$1
  mkdir -p "$dir"
  quiet "$dir/build.log" "${CC:-cc}" -O1 -Wall -Wextra -Werror -o "$dir/labtool" "$here/labtool.c"
}

# wait_port DIR NAME PID MODE: print the port once the server announces it, fail if the server died.
wait_port() {
  dir=$1 name=$2 pid=$3
  i=0
  while [ "$i" -lt 100 ]; do
    port=$(sed -n 's/^ACCEPT .*:\([0-9][0-9]*\)$/\1/p' "$dir/$name.log" 2>/dev/null)
    if [ -z "$port" ] && [ -s "$dir/$name.port" ]; then
      port=$(sed -n '1p' "$dir/$name.port")
    fi
    if [ -n "$port" ]; then
      printf '%s\n' "$port"
      return 0
    fi
    if ! kill -0 "$pid" 2>/dev/null; then
      printf 'tlslab: server %s exited before listening:\n' "$name" >&2
      cat "$dir/$name.log" >&2
      return 1
    fi
    sleep 0.1
    i=$((i + 1))
  done
  printf 'tlslab: server %s did not announce a port in 10 seconds\n' "$name" >&2
  return 1
}

cmd_serve() {
  dir=$1 name=$2
  shift 2
  cert=${CERT:-leaf}
  : >"$dir/$name.log"
  # Only modes that do not read stdin work here: s_server's default mode exits on stdin EOF.
  # exec makes the background job the server itself: without it yash forks a shell that waits for the
  # server while holding the caller's stdout (saved to restore after the redirection), so a $(...)
  # around `tlslab.sh serve`, which is how bats `run` reads it, never sees end of file.
  { exec "$OSSL" s_server -accept 127.0.0.1:0 -cert "$dir/$cert.pem" -key "$dir/$cert.key" "$@"; } >"$dir/$name.log" 2>&1 </dev/null &
  pid=$!
  printf '%s\n' "$pid" >"$dir/$name.pid"
  wait_port "$dir" "$name" "$pid"
}

cmd_serve_tcp() {
  dir=$1 name=$2 mode=$3
  : >"$dir/$name.log"
  { exec "$dir/labtool" banner "$mode" "$dir/$name.port" "$dir/$name.log"; } >"$dir/$name.out" 2>&1 </dev/null &
  pid=$!
  printf '%s\n' "$pid" >"$dir/$name.pid"
  wait_port "$dir" "$name" "$pid"
}

cmd_stop() {
  dir=$1 name=$2
  if [ -s "$dir/$name.pid" ]; then
    read -r pid <"$dir/$name.pid"
    kill "$pid" 2>/dev/null
  fi
  return 0
}

# probe DIR PORT [ARG...]: s_client under a 20-second alarm; the pipeline's status is s_client's.
cmd_probe() {
  dir=$1 port=$2
  shift 2
  host=${TLS_PROBE_HOST:-127.0.0.1}
  hold=${HOLD:-0}
  if [ "$hold" -gt 0 ]; then
    # shellcheck disable=SC2312 # the feeder's status is irrelevant: the pipeline reports s_client's, as documented above
    {
      printf '%b' "${INPUT-}"
      /bin/sleep "$hold"
    } | "$dir/labtool" bounded 20 "$OSSL" s_client -connect "$host:$port" "$@" 2>&1
  else
    "$dir/labtool" bounded 20 "$OSSL" s_client -connect "$host:$port" "$@" </dev/null 2>&1
  fi
}

# fetch_pem DIR PORT OUT: save the server's leaf as PEM; exit 3 when none was received.
fetch_pem() {
  dir=$1 port=$2 out=$3
  "$dir/labtool" bounded 20 "$OSSL" s_client -connect "127.0.0.1:$port" -showcerts </dev/null >"$out.raw" 2>/dev/null
  if ! grep -q 'BEGIN CERTIFICATE' "$out.raw"; then
    printf 'tlslab: no certificate received from port %s\n' "$port" >&2
    return 3
  fi
  awk '/BEGIN CERTIFICATE/ { on = 1 } on { print } on && /END CERTIFICATE/ { exit }' "$out.raw" >"$out"
}

# expires-within: x509 -checkend exits 1 both for "will expire" and for unreadable input, so the
# certificate is fetched and checked for presence first; an empty pipe would otherwise look like expiry.
cmd_expires_within() {
  dir=$1 port=$2 secs=$3
  fetch_pem "$dir" "$port" "$dir/peer.pem" || return 3
  "$OSSL" x509 -in "$dir/peer.pem" -noout -checkend "$secs"
}

# split-chain: only the "Certificate chain" section of -showcerts carries every certificate the server sent.
cmd_split_chain() {
  dir=$1 port=$2 outdir=$3
  mkdir -p "$outdir"
  "$dir/labtool" bounded 20 "$OSSL" s_client -connect "127.0.0.1:$port" -showcerts </dev/null >"$dir/chain.raw" 2>/dev/null
  awk -v out="$outdir" '
      /^Certificate chain/ { inchain = 1 }
      /^Server certificate/ { inchain = 0 }
      inchain && /-----BEGIN CERTIFICATE-----/ { f = sprintf("%s/cert-%d.pem", out, n++); keep = 1 }
      inchain && keep { print > f }
      inchain && /-----END CERTIFICATE-----/ { keep = 0; close(f) }
      END { printf "%d\n", n }' "$dir/chain.raw"
}

usage() {
  sed -n '2,19p' "$0" >&2
}

sub=${1-}
[ "$#" -gt 0 ] && shift
case $sub in
  openssl-path) printf '%s\n' "$OSSL" ;;
  openssl-version)
    v=$("$OSSL" version) || exit 1
    v=${v#* }
    printf '%s\n' "${v%% *}"
    ;;
  errstr) "$OSSL" errstr "$@" ;;
  build) cmd_build "$@" ;;
  pki) cmd_pki "$@" ;;
  serve) cmd_serve "$@" ;;
  serve-tcp) cmd_serve_tcp "$@" ;;
  stop) cmd_stop "$@" ;;
  probe) cmd_probe "$@" ;;
  expires-within) cmd_expires_within "$@" ;;
  split-chain) cmd_split_chain "$@" ;;
  *)
    usage
    exit 2
    ;;
esac
