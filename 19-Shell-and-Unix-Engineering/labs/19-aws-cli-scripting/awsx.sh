#!/bin/sh
# awsx.sh: shell patterns for scripting the AWS CLI, exercised against the fake bin/aws.
# Usage: awsx.sh MODE [ARG...]
#   rc-name RC                  name an AWS CLI exit status
#   backoff-cap ATTEMPT         the botocore standard-mode backoff cap for a 1-based attempt, in seconds
#   retry MAX CMD [ARG...]      rerun CMD on selected throttling codes with capped integer-second jitter
#   list-keys BUCKET            manual pagination with --max-items and --starting-token
#   first-key BUCKET            first object key, treating the text-output sentinel None as "no result"
#   first-key-naive BUCKET      the same without the sentinel check (the trap)
#   users-read                  naive IFS=tab read of text output (empty fields collapse)
#   users-awk [AWK [ARG...]]    awk -F tab of the same output (empty fields survive)
#   users-query                 text output with a --query so absent values print as None
#   hermetic REGION CMD...      run CMD with a pinned region and no inherited profile or endpoint
#   creds-env                   export-credentials with the status checked before eval
#   creds-env-naive             eval "$(...)" with the status masked (the trap)
#   pipe-status                 exit status of `aws ... | cat` without and with pipefail
#   guard VALUE                 refuse values the CLI would load from a local file
#   json-quote VALUE            quote a string as a JSON string, refusing control characters
#   ec2-filter VALUE            call the CLI with VALUE inside --filters and --key-name=
set -u

tab=$(printf '\t')
nl=$(printf '\nx')
nl=${nl%x}
rc_name() {
  case $1 in
    0) echo ok ;;
    1) echo s3-transfer-failed ;;
    2) echo usage-error-or-s3-skipped ;;
    130) echo interrupted ;;
    252) echo invalid-parameter ;;
    253) echo bad-configuration ;;
    254) echo service-error ;;
    255) echo general-error ;;
    *) echo other ;;
  esac
}

backoff_cap() {
  cap=1
  i=1
  while [ "$i" -lt "$1" ] && [ "$cap" -lt 20 ]; do
    cap=$((cap * 2))
    i=$((i + 1))
  done
  if [ "$cap" -gt 20 ]; then cap=20; fi
  echo "$cap"
}

retry() (
  max=$1
  shift
  attempt=1
  export AWS_CLI_ERROR_FORMAT=legacy
  err=$(mktemp "${TMPDIR:-/tmp}/awsx-err.XXXXXX") || return 1
  trap 'rm -f "$err"' EXIT
  while :; do
    "$@" 2>"$err"
    rc=$?
    cat "$err" >&2
    [ "$rc" -ne 0 ] || break
    [ "$rc" -eq 254 ] || break
    code=$(sed -n -e '/^$/d' -e 's/^aws: \[ERROR\]: //' \
      -e 's/^An error occurred (\([^)]*\)) when calling .*/\1/p' -e q "$err") || break
    case $code in
      Throttling | ThrottlingException | RequestLimitExceeded | TooManyRequestsException | SlowDown) ;;
      *) break ;;
    esac
    [ "$attempt" -lt "$max" ] || break
    cap=$(backoff_cap "$attempt")
    delay=$(awk -v cap="$cap" -v seed="$$$attempt" 'BEGIN { srand(seed); printf "%d\n", rand() * cap }')
    printf 'awsx: retry in %ss (cap %ss)\n' "$delay" "$cap" >&2
    if [ -z "${AWSX_NO_SLEEP-}" ]; then sleep "$delay"; fi
    attempt=$((attempt + 1))
  done
  printf 'awsx: attempts=%d rc=%d\n' "$attempt" "$rc" >&2
  return "$rc"
)

list_keys() {
  token=''
  pages=0
  while :; do
    pages=$((pages + 1))
    if [ -n "$token" ]; then
      page=$(aws s3api list-objects-v2 --bucket "$1" --max-items 2 --starting-token "$token" --output json) || return
    else
      page=$(aws s3api list-objects-v2 --bucket "$1" --max-items 2 --output json) || return
    fi
    printf '%s\n' "$page" | sed -n 's/^ *"Key": "\(.*\)"$/\1/p'
    token=$(printf '%s\n' "$page" | sed -n 's/^ *"NextToken": "\(.*\)",$/\1/p')
    [ -n "$token" ] || break
  done
  printf 'pages=%d\n' "$pages"
}

first_key() {
  key=$(aws s3api list-objects-v2 --bucket "$1" --max-items 1 --query 'Contents[0].Key' --output text) || return
  case $key in
    None | '')
      printf 'awsx: no objects in %s\n' "$1" >&2
      return 1
      ;;
    *) ;;
  esac
  printf 's3://%s/%s\n' "$1" "$key"
}

first_key_naive() {
  key=$(aws s3api list-objects-v2 --bucket "$1" --max-items 1 --query 'Contents[0].Key' --output text) || return
  printf 's3://%s/%s\n' "$1" "$key"
}

users_read() {
  # shellcheck disable=SC2034 # tag, arn and created are positional placeholders for the 7 columns
  aws iam list-users --output text | while IFS=$tab read -r tag arn created last dirpath id name; do
    printf 'name=<%s> last=<%s> path=<%s> id=<%s>\n' "$name" "$last" "$dirpath" "$id"
  done
}

users_awk() {
  if [ "$#" -eq 0 ]; then set -- awk; fi
  rows=$(aws iam list-users --output text) || return
  [ -n "$rows" ] || return 0
  # shellcheck disable=SC2016 # the awk program is single-quoted on purpose
  printf '%s\n' "$rows" | "$@" -F "$tab" '{ printf "name=<%s> last=<%s> path=<%s> id=<%s>\n", $7, $4, $5, $6 }'
}

users_query() {
  rows=$(aws iam list-users --output text --query 'Users[].[UserName,PasswordLastUsed]') || return
  [ -n "$rows" ] || return 0
  printf '%s\n' "$rows" | while IFS=$tab read -r name last; do
    case $last in None) last='' ;; *) ;; esac
    printf 'name=<%s> last=<%s>\n' "$name" "$last"
  done
}

hermetic() {
  region=$1
  shift
  (
    unset AWS_PROFILE AWS_DEFAULT_REGION AWS_ENDPOINT_URL
    export AWS_REGION="$region"
    export AWS_PAGER=
    export AWS_CLI_AUTO_PROMPT=off
    export AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true
    "$@"
  )
}

creds_env() {
  out=$(aws configure export-credentials --format env) || {
    rc=$?
    rcname=$(rc_name "$rc")
    printf 'awsx: export-credentials failed (%s)\n' "$rcname" >&2
    return "$rc"
  }
  eval "$out"
  have=${AWS_ACCESS_KEY_ID-}
  printf 'access-key-length=%d\n' "${#have}"
}

creds_env_naive() {
  # shellcheck disable=SC2312 # the masked status is the trap this mode demonstrates
  eval "$(aws configure export-credentials --format env)"
  have=${AWS_ACCESS_KEY_ID-}
  printf 'access-key-length=%d\n' "${#have}"
}

pipe_status() {
  aws s3api list-objects-v2 --bucket b | cat >/dev/null
  plain=$?
  # shellcheck disable=SC3040 # pipefail is in POSIX.1-2024; feature-detected here
  if (set -o pipefail) 2>/dev/null; then
    # shellcheck disable=SC3040 # guarded by the probe above
    set -o pipefail
    aws s3api list-objects-v2 --bucket b | cat >/dev/null
    withpf=$?
  else
    withpf=unsupported
  fi
  printf 'plain=%s pipefail=%s\n' "$plain" "$withpf"
}

guard_value() {
  case $1 in
    file://* | fileb://*)
      printf 'awsx: refusing a value the AWS CLI would load from a local file\n' >&2
      return 2
      ;;
    *) ;;
  esac
  printf '%s\n' "$1"
}

json_quote() {
  case $1 in
    *"$nl"*)
      printf 'awsx: newline in value\n' >&2
      return 2
      ;;
    *) ;;
  esac
  if printf '%s' "$1" | LC_ALL=C grep -q '[[:cntrl:]]'; then
    printf 'awsx: control character in value\n' >&2
    return 2
  fi
  esc=$(printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')
  printf '"%s"\n' "$esc"
}

ec2_filter() {
  aws ec2 describe-instances --filters "Name=tag:Name,Values=$1" --key-name="$1" >/dev/null
}

mode=${1-}
if [ "$#" -gt 0 ]; then shift; fi
case $mode in
  rc-name) rc_name "$1" ;;
  backoff-cap) backoff_cap "$1" ;;
  retry) retry "$@" ;;
  list-keys) list_keys "$1" ;;
  first-key) first_key "$1" ;;
  first-key-naive) first_key_naive "$1" ;;
  users-read) users_read ;;
  users-awk) users_awk ${1+"$@"} ;;
  users-query) users_query ;;
  hermetic) hermetic "$@" ;;
  creds-env) creds_env ;;
  creds-env-naive) creds_env_naive ;;
  pipe-status) pipe_status ;;
  guard) guard_value "$1" ;;
  json-quote) json_quote "$1" ;;
  ec2-filter) ec2_filter "$1" ;;
  *)
    printf 'usage: awsx.sh MODE [ARG...] (see the header)\n' >&2
    exit 64
    ;;
esac
