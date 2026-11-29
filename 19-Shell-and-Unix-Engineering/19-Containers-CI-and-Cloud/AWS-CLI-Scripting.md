---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-returncodes.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-pagination.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-filter.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-output-format.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-envvars.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-chap-authentication.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-retries.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-error-format.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-parameters-file.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-parameters-quoting-strings.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-shorthand.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-sourcing-external.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cliv2-migration-changes.html"
  - "https://docs.aws.amazon.com/cli/latest/reference/configure/export-credentials.html"
  - "https://docs.aws.amazon.com/cli/latest/reference/ec2/wait/instance-running.html"
  - "https://docs.aws.amazon.com/cli/latest/reference/ec2/run-instances.html"
  - "https://docs.aws.amazon.com/cli/latest/reference/s3/cp.html"
  - "https://docs.aws.amazon.com/cli/latest/reference/s3/ls.html"
  - "https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/configuring-instance-metadata-service.html"
  - "https://docs.aws.amazon.com/AmazonECR/latest/userguide/registry_auth.html"
  - "https://aws.amazon.com/message/41926/"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/constants.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/errorhandler.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/clidriver.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/paramfile.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/utils.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/customizations/paginate.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/customizations/waiters.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/customizations/s3/subcommands.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/configprovider.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/args.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/waiter.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/retries/standard.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/retries/quota.py"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://man7.org/linux/man-pages/man5/proc.5.html"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/CHANGELOG.rst"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/customizations/cliinput.py"
  - "https://docs.aws.amazon.com/cli/latest/reference/index.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-endpoints.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-parameters-prompting.html"
  - "https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-skeleton.html"
  - "https://docs.aws.amazon.com/cli/latest/reference/s3api/list-objects-v2.html"
  - "https://docs.aws.amazon.com/cli/latest/reference/sts/get-caller-identity.html"
  - "https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/configuring-instance-metadata-options.html"
  - "https://docs.aws.amazon.com/ec2/latest/devguide/ec2-api-idempotency.html"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/client.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/credentials.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/endpoint.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/exceptions.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/handlers.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/httpsession.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/botocore/paginate.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/errorformat.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/formatter.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/shorthand.py"
  - "https://raw.githubusercontent.com/aws/aws-cli/v2/awscli/text.py"
  - "https://sources.debian.org/src/posh/0.14.1/eval.c/"
  - "https://sources.debian.org/src/posh/0.14.1/io.c/"
---

# AWS CLI Scripting

> [!summary] Claim
> `aws` is a short-lived Python client whose exit status, output format, pagination, retries, and credential chain are five separate contracts, and a script is correct only when it pins each of them instead of inheriting interactive defaults.

Part of [Containers, CI, and Cloud](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: every `aws` call is a new process that resolves configuration and credentials, makes one or more signed HTTPS calls with built-in retries, formats the result, and exits with one of eight documented statuses (0, 1, 2, 130, 252, 253, 254, 255).
- Rule: in a script, always pass `--output` and `--query` explicitly, pin the region and credential source, disable paging and auto-prompt, check the status of every call, and prefer `--output json` plus `jq` over `--output text` with `read`.
- Trap: text output prints `None` for a missing value and an empty field for an empty string, and `IFS=<tab> read` collapses adjacent tabs, so a missing column silently shifts every later column left.
- Portability fact: the CLI behaves identically under every shell, but the glue does not: `pipefail` is only in POSIX.1-2024 and posh 0.14.1, Alpine's dash 0.5.12, and macOS `/bin/dash` lack it (measured in the shell matrix), `$'\t'` is missing from dash and posh, and zsh needs care with names such as `path` that are tied to special parameters.
- When not to use it: for loops of thousands of calls, concurrency, or structured error handling use an SDK (boto3 and friends); for desired-state infrastructure use CloudFormation or Terraform; a shell script is right for glue of a handful of calls.

## Mental model

```mermaid
flowchart LR
  S["script<br/>sh, bash, zsh"] -->|"fork+exec, argv, env"| P["aws process<br/>(Python, new per call)"]
  P --> C["config chain<br/>flags, env, files,<br/>SSO, IMDS"]
  C --> R["botocore client<br/>sign, send, retry<br/>standard: 3 attempts"]
  R -->|"HTTPS"| A[("AWS service")]
  A -->|"pages + NextToken"| G["paginator<br/>one call per page"]
  G --> Q["--query JMESPath<br/>client side"]
  Q --> F["formatter<br/>json, text, table, yaml"]
  F -->|"stdout, via pager if tty"| S
  R -->|"exception"| H["error handler chain<br/>stderr + status"]
  H -->|"exit 252..255, 130"| S
```

The script forks and execs `aws` with an argument vector and an environment.
Settings such as the region have their own precedence chain, and the credentials are resolved separately through providers such as environment credentials, role assumption, SSO, files, external helpers, and instance metadata.
The resulting client signs each request and sends it over HTTPS, retrying throttling and transient failures itself before it gives up.
Successful responses flow through the paginator (one API request per page before transport retries), the client-side `--query`, and the formatter, and reach stdout directly or through a pager when stdout is a terminal.
An exception goes to a handler chain that classifies it by type and can format its diagnostic separately on stderr.
Streaming output can expose earlier successful pages before a later page fails, so the script must check the exit status before treating the output as complete.

## How it works

### One process per call

Each invocation is an independent process: there is no daemon, no connection reuse across calls, and no in-process state that survives `exit`.
Three consequences follow.
First, standard-mode retry quota belongs to a client instance, so a new invocation creates a fresh quota and a loop gets no shared client-side backpressure.
Second, assume-role and SSO caches can persist across calls on disk.
The CLI does not persist `credential_process` output, so the helper runs again when a subsequent invocation picks that provider unless the helper implements its own cache.
Third, each invocation initializes the Python entry point and a new botocore session, and `create_clidriver` reads the session configuration when loading plugins (`awscli/clidriver.py`).
The `--version` path exits during argument parsing, so timing it measures the version path and excludes the service model, credential resolution, and request work of the command you intend to run.

### Configuration and credential resolution

Command-line options and environment variables override profile settings such as `region` and `output`.
In the usual credential chain, botocore checks environment keys, assume-role, web identity, IAM Identity Center, the shared credentials file, cached `aws login` credentials, `credential_process`, the config file, legacy EC2 and boto files, container credentials, then EC2 instance profiles (`create_credential_resolver` and `ProfileProviderBuilder.providers` in `botocore/credentials.py`, as of 2026-11).

- `AWS_REGION` beats `AWS_DEFAULT_REGION`, which beats the profile `region`, and `--region` beats all of them (user guide, environment variables).
  A runner that exports `AWS_REGION` silently defeats a script that sets only `AWS_DEFAULT_REGION`.
- `--profile` takes precedence over `AWS_PROFILE`, with `AWS_DEFAULT_PROFILE` as the environment fallback in v2 (`awscli/botocore/configprovider.py`).
  An explicit `--profile` skips the top-level environment-key provider, while selecting the profile via `AWS_PROFILE` still lets environment access keys win (`create_credential_resolver`).
  A role profile that specifies `credential_source = Environment` can deliberately use environment keys as its source credentials.
  `AWS_CONFIG_FILE` and `AWS_SHARED_CREDENTIALS_FILE` select the files that supply the named profile and credentials.
  Endpoint selection is independent: `--endpoint-url` takes precedence over configured endpoints, and a per-service `AWS_ENDPOINT_URL_<SERVICE>` takes precedence over `AWS_ENDPOINT_URL` (user guide, endpoints).
- IMDS is the last resort and has tight defaults: `AWS_METADATA_SERVICE_TIMEOUT` defaults to 1 second and `AWS_METADATA_SERVICE_NUM_ATTEMPTS` to 1, and `AWS_EC2_METADATA_DISABLED=true` skips it entirely (user guide, environment variables).
  IMDSv2 requires a PUT to obtain a token with a TTL of up to 21,600 seconds (six hours).
  The effective PUT response hop limit is configurable from 1 to 64, and a container that adds a network hop may not receive the response at a limit of 1 (EC2 user guide, "Configure the Instance Metadata Service options").
  With IMDSv2 required and no other credential provider available, this can surface as `NoCredentialsError`, which maps to 253.

For jobs that mutate resources, check the resolved identity with `aws sts get-caller-identity --query '[Account,Arn]' --output json` and compare it with the job's expected account and role before sending a write request (STS command reference).

For credentials that must reach another tool, two supported bridges exist.
`aws configure export-credentials --format env` prints `export AWS_ACCESS_KEY_ID=...` lines (the default format is `process`, a JSON document in the schema `credential_process` expects), and `credential_process = /path/to/helper args` makes the CLI run your helper and read a JSON document (`Version` 1, `AccessKeyId`, `SecretAccessKey`, optionally `SessionToken` and `Expiration`) from its stdout.
The user guide's `credential_process` rules are strict: no environment variables and no `~` in the command string, double quotes around any element with a space, a non-zero exit signals failure, and the helper must not write secrets to stderr because the CLI can capture and log it.

### Exit status is a contract with eight values

The user guide documents these values, and the CLI v2 source shows how it resolves overlapping cases (as of 2026-11).

| Status | Meaning | Where it comes from |
|---|---|---|
| 0 | success | normal return |
| 1 | one or more S3 transfers failed (S3 commands only) | `CommandArchitecture` in `awscli/customizations/s3/subcommands.py` returns 1 when failed tasks are above 0 |
| 2 | documented for parsing failures and skipped S3 files | `CommandArchitecture` returns 2 for transfer warnings without failures, and the v2 main parser's `ArgParseException` and unknown arguments are mapped to 252 |
| 130 | interrupted by SIGINT | `InterruptExceptionHandler.RC = 128 + signal.SIGINT` in `awscli/errorhandler.py` |
| 252 | invalid syntax, unknown parameter, bad value | `PARAM_VALIDATION_ERROR_RC` in `awscli/constants.py` |
| 253 | invalid environment or configuration, such as no credentials or no region | `CONFIGURATION_ERROR_RC`; `NoRegionError`, `NoCredentialsError`, and pager failures map here |
| 254 | the request was made and the service returned an error | `CLIENT_ERROR_RC`, raised for botocore `ClientError` |
| 255 | everything else, including waiter timeouts | `GENERAL_ERROR_RC`, the catch-all `Exception` handler |

The handler chain in `errorhandler.py` is ordered, and the first matching handler wins, so the classification is by exception class, not by message text.
Three practical readings follow.
A throttling failure that exhausted the CLI's own retries is a `ClientError` and arrives as 254, the same status as `AccessDenied`, so the status alone cannot tell a retryable failure from a permanent one; the error code on stderr can.
An exhausted endpoint connection failure raises `EndpointConnectionError`, a subclass of botocore's `ConnectionError`, and reaches `GeneralExceptionHandler` with status 255 (source trace through `botocore/httpsession.py`, `botocore/endpoint.py`, `botocore/exceptions.py`, and `awscli/errorhandler.py`).
When SIGTERM terminates a child, the waiting shell reports 128 plus 15 in most shells, 256 plus 15 in ksh93, and 384 plus 15 in yash (measured in the shell matrix).
POSIX requires a value above 128 that identifies the signal in an implementation-defined way (POSIX.1-2024 XCU 2.8.2).

Read failure diagnostics from stderr and check the status independently.
Since the enhanced error format became the default, a failure looks like `aws: [ERROR]: An error occurred (Code) when calling the Op operation: message`, optionally followed by an `Additional error details:` block, and `--cli-error-format json` (or `AWS_CLI_ERROR_FORMAT=json`, or `cli_error_format` in the config file) switches stderr to a JSON object with `Code` and `Message` that a script can parse (user guide, error format).
Release 2.34.0 made `enhanced` the default and kept `cli_error_format=legacy` as the way back to the old text (aws-cli `CHANGELOG.rst`, 2.34.0 "feature:Output" entry); pin the format explicitly in scripts.
Even in JSON mode, generic exceptions such as connection failures and waiter failures use plain text, and unknown arguments and interrupts bypass structured formatting (`awscli/errorhandler.py` and the error-format guide).

### Output formats and `--query`

The formats are `json` (default), `text`, `table`, `yaml`, `yaml-stream`, and `off`; `off` suppresses stdout and leaves stderr, which suits CI steps that only care about the status.
`OffFormatter` still consumes a paginated response to completion, so it suppresses bytes without reducing the service-call count (`awscli/formatter.py`).
Text output has rules a parser must know (user guide, output format):

- Each result is one tab-delimited line, with columns sorted alphabetically by the key names of the underlying JSON object, so adding a field to the API response reorders columns; the guide says to always combine `text` with `--query` for that reason.
- An empty string is an empty field (an extra tab), and with a `--query` list a missing or null value prints as the literal word `None`.
  The text formatter joins scalar strings with raw tabs and ends each record with a newline, so use JSON for arbitrary strings that may contain either delimiter (`awscli/text.py`).
- A query that yields a flat list of scalars (`Groups[].GroupName`) prints one tab-separated line; wrapping each scalar in brackets (`Groups[].[GroupName]`) prints one value per line.

`--query` is JMESPath evaluated client side, after the response is received.
`--filters` and similar parameters are evaluated server side and shrink the response, so use them first and `--query` second.
The user guide documents a sharp edge: with `--output text` the output is paginated before `--query` runs and the query runs once per page, so a query such as `Contents[0].Key` returns one value per page, while `json`, `yaml`, and `yaml-stream` build the whole result as one structure and run the query once.
A quoting rule completes the picture: write `--query` expressions in single quotes so the shell leaves backticks and brackets alone, because a backtick inside double quotes starts a command substitution, and JMESPath uses backticks for literals.

### Pagination

Most list calls paginate automatically: the CLI keeps requesting pages until the service stops returning a token, for example four calls for 3,500 S3 objects at the default page size of 1000 (user guide, pagination).
The controls are `--no-paginate` (one call, first page only), `--page-size` (smaller calls, same total output, useful when a page times out), `--max-items` (stop after N items and print a `NextToken`), and `--starting-token` (resume from a token, which may not be empty).
The source adds three rules the guide leaves implicit (`awscli/customizations/paginate.py`):

1. If you pass the operation's own raw pagination argument (for example an API-level marker), the CLI logs at debug level that it is turning pagination off and sets `--no-paginate` for you.
2. Combining `--no-paginate` with `--starting-token`, `--page-size`, or `--max-items` raises a parameter validation error, which exits 252.
3. A non-positive `--max-items` prints `warning: Non-positive values for --max-items may result in undefined behavior.` to stderr and proceeds.

For `s3api list-objects-v2`, distinguish the service's `NextContinuationToken` from the CLI's `NextToken`.
The CLI encodes the service token and, when it cuts a page short, an offset into that page in its resume token (`PageIterator` and `TokenEncoder` in `botocore/paginate.py`).
Keep the pagination arguments and filters stable across a resume, and keep the token in the response by projecting it explicitly if you use `--query`.
The guide also warns that different `--page-size` and `--max-items` values against a service that does not return a stable order can produce missing or duplicated items; use the same number for both or fetch everything and slice locally.
For memory, JSON output is a single native structure before the query, so a million-object listing is held in memory; `yaml-stream` streams only without `--query` (with a query the user guide says it is also processed as one native structure), and text output is processed page by page.

### Retries, timeouts, and waiters

CLI v2 uses `standard` retry mode.
The user guide's retries page says so, and the v2 source agrees: `retry_mode` defaults to `'standard'` in `awscli/botocore/configprovider.py`, and `DEFAULT_MAX_ATTEMPTS = 3` in `awscli/botocore/retries/standard.py`, except that `_SERVICE_MAX_ATTEMPTS` in the same file gives DynamoDB and DynamoDB Streams 4 (as of 2026-11).
The environment variable page of the same guide still says `legacy (default)` for `AWS_RETRY_MODE`, which contradicts both, so treat that sentence as stale documentation.
`AWS_MAX_ATTEMPTS` counts the initial call, so `AWS_MAX_ATTEMPTS=3` is two retries.

The standard mode backoff in `awscli/botocore/retries/standard.py` is truncated binary exponential backoff with full jitter: `t_i = rand(0, 1) * min(base_scale * 2 ** i, 20)`, where `i` is the zero-based attempt, `base_scale` is 1 second for throttling errors and 0.05 seconds for others (0.025 seconds for DynamoDB and DynamoDB Streams), and an `x-amz-retry-after` header, parsed as nonnegative integer milliseconds, can raise the delay to its value, capped at `t_i` plus 5 seconds.
Standard mode creates a 500-unit in-memory retry quota for each client.
A retry costs 14 units, or 5 for throttling.
An initial 2xx response credits 1 unit, a 2xx response after retries refunds the charge for the last retry, and a failed request gets no refund (`RetryQuotaChecker` in `standard.py`).
Retryable errors include the throttling family (`Throttling`, `ThrottlingException`, `RequestLimitExceeded`, `SlowDown`, `EC2ThrottledException`, and others), connection errors, and HTTP 500, 502, 503, 504 (user guide, retries).
Adaptive mode adds client-side rate limiting and is documented as experimental.

Connect and read timeouts default to 60 seconds each, and specifying 0 disables the corresponding socket timeout (command reference, global options, as of 2026-11).
Use a supervisor or a `timeout` command for a wall-clock deadline covering configuration, retries, and pagination.

Waiters poll a read operation against modeled success, retry, and failure conditions.
For `aws ec2 wait instance-running`, the command reference specifies a 15-second interval and at most 40 checks.
The botocore waiter makes the first check immediately and sleeps only between checks, so the full poll sequence includes 585 seconds of sleep plus API call and retry time.
The loop raises `WaiterError` on a matched terminal failure, an unexpected service error, or an exhausted poll budget, and all three reach `GeneralExceptionHandler` with status 255 (`awscli/botocore/waiter.py`, `botocore/exceptions.py`, and `awscli/errorhandler.py`).

### Parameters, files, and binary data

On POSIX shells, quote a literal containing spaces or double-quote a variable expansion to preserve a single argument.
Use the `=` form for a value starting with a hyphen, as in `--key-name=-mykey`, to keep it attached to its option.
Structure parameters take JSON or shorthand such as `Key=value,Key2=value2`.
Shorthand has its own grammar after the shell has finished forming arguments, including a backslash escape for a comma, so use `jq -n --arg` to serialize variable data into JSON (`ShorthandParser._value` in `awscli/shorthand.py`).
The `load-cli-arg` handler in `awscli/paramfile.py` checks eligible argument values for the case-sensitive prefixes `file://` and `fileb://` and expands `~` and environment variables in the path.
CLI v2 treats textual blob input as base64 by default, and `raw-in-base64-out` accepts literal blob input as v1 did.
`fileb://` reads raw bytes for a blob regardless of the binary format setting (migration guide).
With modeled operations, `--cli-input-json` and `--cli-input-yaml` let a job pass a complete parameter document, with explicit command-line parameters overriding the document.
Use `--generate-cli-skeleton` to discover the shape and pin the tested CLI version if you depend on its generated skeleton, since the command reference gives no compatibility guarantee for generated skeletons.

### Pager, prompts, and terminals

CLI v2 sends output through a pager, but only when stdout is a terminal and a pager is configured: `awscli/utils.py` returns the pager stream under `if is_a_tty() and pager`.
The actual v2 provider chain checks `AWS_PAGER`, then `cli_pager`, then `PAGER`, then the platform default (`CLIDriver._construct_cli_pager_chain` in `awscli/clidriver.py`).
On Linux and macOS the default is `less` with `LESS=FRX` if `LESS` is unset.
An empty value in the first selected setting disables the pager, and `--no-cli-pager` disables it for that command.
The flag `F` quits at one screen, so only output longer than a screen blocks, which makes the failure intermittent: a script that works on a short listing hangs on a long one when run under a pseudo-terminal such as `ssh -t`, `docker run -t`, or a CI step that allocates a TTY.
Auto-prompt is a separate input mechanism.
Set `AWS_CLI_AUTO_PROMPT=off` or pass `--no-cli-auto-prompt` to keep scripts non-interactive even when the profile enables full or partial auto-prompt (user guide, auto-prompt).

### S3 high-level commands

`aws s3` orchestrates transfers and listings, whereas each `aws s3api` subcommand maps to a single modeled S3 API operation that the CLI can invoke multiple times through pagination or retries.
`aws s3 ls` ignores `--output` and `--no-paginate`, so use `s3api list-objects-v2` for JSON or explicit page control (`ListCommand` in `subcommands.py`).
`aws s3 cp` and `sync` return 1 on failed transfers and 2 when files were skipped (nonexistent files, special files, unreadable files, and Glacier objects unless warnings are ignored).
`aws s3 ls s3://bucket/prefix` returns 1 when nothing matches a key prefix, but 0 when listing buckets or a whole bucket (`_check_no_objects` in `subcommands.py`), which breaks `set -e` scripts that treat an empty prefix as normal.
`aws s3 cp - s3://bucket/key` reads stdin and `aws s3 cp s3://bucket/key -` writes stdout; a stream larger than 50 GB needs `--expected-size` so the multipart part size can be chosen (command reference), and `--dryrun` exists on `cp` and `rm` (references).

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Standard retry: total attempts | 3 (4 for DynamoDB and DynamoDB Streams) | `DEFAULT_MAX_ATTEMPTS` and `_SERVICE_MAX_ATTEMPTS`, `awscli/botocore/retries/standard.py`; user guide retries page (as of 2026-11) |
| Legacy retry: total attempts | 5 (10 for DynamoDB) | user guide retries page (as of 2026-11) |
| Backoff cap | 20 s, full jitter | `ExponentialBackoff._MAX_BACKOFF`, `standard.py` (as of 2026-11) |
| Backoff base scale | 1 s throttling, 0.05 s other (0.025 s for DynamoDB) | `_DEFAULT_BACKOFF_CONFIG` and `_SERVICE_BACKOFF_CONFIG`, `standard.py` (as of 2026-11) |
| Retry quota | capacity 500, cost 14 per retry or 5 for throttling, credit 1 for first-attempt success, refund last charge on eventual success | `quota.py` and `standard.py`, per client (as of 2026-11) |
| Connect and read timeout | 60 s each, 0 disables the corresponding timeout | command reference global options (as of 2026-11) |
| IMDS timeout and attempts | 1 s, 1 attempt | user guide environment variables |
| IMDSv2 token TTL and hop limit | token TTL up to 21,600 s, PUT response hop limit configurable from 1 to 64 | EC2 user guide (as of 2026-11) |
| S3 list page size | 1000 | user guide pagination; `s3 ls --page-size` reference |
| Streaming upload needing `--expected-size` | larger than 50 GB | `aws s3 cp` reference |
| `ec2 wait instance-running` | 40 checks, up to 39 x 15 s of sleep plus API time, then 255 on exhaustion | `ec2 wait instance-running` reference and `waiter.py` (as of 2026-11) |
| `ec2 run-instances --client-token` | up to 64 ASCII characters, case-sensitive | `ec2 run-instances` reference (as of 2026-11) |
| Exit statuses | 0, 1, 2, 130, 252, 253, 254, 255 | user guide return codes; `constants.py` |
| Default pager flags | `LESS=FRX` when `LESS` is unset | user guide pagination |
| Lab: attempts for two throttles then success | 3 calls, delay caps of 1 s then 2 s | produced by the lab (`retry` test), fake `aws` |
| Lab: pages for 5 keys at `--max-items 2` | 3 calls | produced by the lab (`list-keys` test) |

## Portability

The CLI is the same executable under every shell; what varies is the glue.
Each cell states what the lab asserts, what a cited standard requires, or what the shell matrix measured.
The tab, pipefail, and empty-argument results below were measured directly on macOS and in the Debian 13 and Alpine 3.22 matrix images.
The final lab includes tests for empty argument forwarding and `wait` after a fake `aws` process signals itself after startup.
The shell that waits for the child supplies the numeric signal status.

| Shell | `IFS=<tab> read` collapses adjacent tabs | `set -o pipefail` | Empty `"$@"` under `set -u` | Status of a signal-killed `aws` |
|---|---|---|---|---|
| POSIX sh | required (POSIX.1-2024 XCU 2.6.5 and `read`) | required (XCU 2.9.2, `set`) | exempt (XCU `set -u`) | above 128, signal identified in an implementation-defined way (XCU 2.8.2) |
| macOS bash 3.2 | collapses (measured) | present (measured) | accepted (measured) | 128 + N (matrix) |
| bash 5.3 | collapses (measured) | present (measured) | accepted (measured) | 128 + N (matrix) |
| zsh native | collapses (measured, zsh 5.9); separately, native zsh does not split unquoted expansions, so the lab's split test expects 1 field | present (measured) | accepted (measured) | 128 + N (matrix) |
| zsh `--emulate sh` | collapses (measured) | present (measured) | accepted (measured) | 128 + N (matrix) |
| dash | collapses (measured) | build dependent: present in Debian's 0.5.12-12, absent in Alpine's 0.5.12-r3 and macOS `/bin/dash` (measured); the lab feature-detects and reports `unsupported` | accepted (measured) | 128 + N (matrix) |
| ksh93 | collapses (measured, ksh93u+m 1.0.10 and macOS ksh93u+) | present (measured) | accepted (measured) | 256 + N (matrix) |
| mksh | collapses (measured) | present (measured) | accepted (measured) | 128 + N (matrix) |
| yash | collapses (measured, 2.58.1) | present (measured) | accepted (measured) | 384 + N (matrix) |
| posh | collapses (measured); posh also keeps a leading `IFS` delimiter in `read` remainders (matrix), which the lab's last field avoids | absent in 0.14.1 (measured); the lab reports `unsupported` | aborts with `@: parameter not set`, so pass `${1+"$@"}` (matrix and the posh expansion code) | 128 + N (matrix) |
| BusyBox ash | collapses (measured, 1.37.0) | present (measured) | accepted (measured) | 128 + N (matrix) |

Utility behavior is separate from shell behavior: the lab's `users-awk` test loops over every installed `awk` (macOS one-true-awk, gawk, mawk, original-awk, BusyBox awk as available) and asserts that `-F` with a literal tab byte keeps empty fields in each, which POSIX requires for a single-character `FS` other than space.
Utility assumptions in the lab include the `mktemp` template form and the installed `awk` supporting a literal tab as the field separator.
Two zsh facts shaped the script: lowercase `path` is an array tied to `PATH`, so `read path` would rewrite the search path (zshparam(1), `PARAMETERS USED BY THE SHELL`), and native zsh does not field split an unquoted parameter, so the lab's split test branches on the family.

## Worked example

The [lab](../labs/19-aws-cli-scripting/) puts a fake `aws` on `PATH` and makes zero service calls.
The fake emits fixture pages and IAM rows, models CLI diagnostics and statuses, and logs the argument vector and selected AWS environment variables.
The `list-keys` demonstration reads the fixture's fixed JSON layout with `sed`.
Use a JSON parser on real AWS responses so escaped key characters and field ordering cannot break extraction.

The retry example pins legacy service errors and matches an allowlist against the extracted error code.
The allowlist, integer-second jitter, and captured stderr make the policy visible in the lab.
For CLI versions with structured errors, prefer `--cli-error-format json` and classify the parsed `Code` after checking for status 254.

```sh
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
```

The first reader illustrates the shift caused by IFS whitespace.
The second checks that AWS completed successfully before handing text to an `awk` command with a literal tab separator.

```sh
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
```

Check the status before evaluating trusted shell assignments from `export-credentials`.

```sh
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
```

The suite contains 27 tests.
The capture run under macOS `/bin/sh` (bash 3.2.57) passed 26 tests.
The `users-awk` row comparisons matched, but the command-selection assertion failed because the mode dispatcher dropped its arguments.
The dispatcher now forwards them, and the capture run predates that fix.

The following output was captured from the lab using its fake AWS executable.

```text
$ awsx.sh list-keys b
k1
k2
k3
k4
k5
pages=3
$ awsx.sh users-read
name=<Admin> last=<2016-06-03T18:37:29+00:00> path=</> id=<AIDA1111111111EXAMPLE>
name=<> last=</backup/> path=<AIDA2222222222EXAMPLE> id=<backup-user>
name=<> last=</> path=<AIDA3333333333EXAMPLE> id=<cli-user>
$ awsx.sh users-awk
name=<Admin> last=<2016-06-03T18:37:29+00:00> path=</> id=<AIDA1111111111EXAMPLE>
name=<backup-user> last=<> path=</backup/> id=<AIDA2222222222EXAMPLE>
name=<cli-user> last=<> path=</> id=<AIDA3333333333EXAMPLE>
```

Selected TAP records from the same run.

```text
1..27
ok 3 retry rides out two throttling errors and stops at the first success
ok 5 retry rejects AccessDenied even when the message mentions a throttling code
ok 7 list-keys follows NextToken across three pages and passes each token back
ok 11 IFS=tab read collapses an empty text-output field and shifts every later column
not ok 12 awk with a literal tab separator keeps the empty field under every installed awk
ok 14 checked text readers return the AWS status without emitting rows on failure
ok 27 wait reports the shell's SIGTERM status for the fake AWS process
```

## Pitfalls

> [!warning] The None sentinel
> Trigger: `aws s3api list-objects-v2 --query 'Contents[0].Key' --output text` on an empty bucket, or any text-output `--query` that selects a missing value.
> Symptom: the literal word `None` is printed with status 0, and the script goes on to use `None` as an object key, a file name, or an account ID (the lab's `first-key-naive` builds `s3://b/None`).
> Fix: parse `--output json` with `jq -e '.Contents[0].Key // empty'`, which distinguishes a missing key from the legitimate string `None`.
> A text sentinel is safe only when its value is outside the field's domain.
> Source: user guide, output format ("how the AWS CLI outputs None as the value for keys that don't exist").

> [!warning] A tab is IFS white space
> Trigger: `aws ... --output text | while IFS=$tab read -r a b c`, with a column that can be an empty string.
> Symptom: two adjacent tabs are one separator, so an empty column disappears and every later column moves left; the lab's `users-read` prints the user ID in the `path` variable for two of three users.
> Fix: use `awk -F "$tab"` or `cut -f`, which split on every tab, or use a `--query` that substitutes a sentinel, or parse JSON with `jq`.
> Source: POSIX.1-2024 XCU 2.6.5 (a tab in `IFS` is IFS white space and delimiters coalesce) and `read`; user guide, text format ("an extra tab where there is an empty field").

> [!warning] The pager
> Trigger: a script run with a TTY allocated (`ssh -t`, `docker run -it`, a CI step with a pseudo-terminal) that prints more than one screen.
> Symptom: the script stops at a `:` prompt of `less` and the job hangs until its timeout; short outputs pass, so it is intermittent.
> Fix: `export AWS_PAGER=""` at the top of every script, or `--no-cli-pager` per call (the lab's `hermetic` test asserts the variable is set and empty, not unset).
> Source: user guide, pagination (client-side pager); `awscli/utils.py` (`is_a_tty() and pager`).

> [!warning] Text output paginates before the query
> Trigger: `--output text --query 'Contents[0].Key'` against a listing of more than one page.
> Symptom: one line per page instead of one line total, so a "first item" query returns many items.
> Fix: pass `--max-items 1` to bound the result to one object, or use `--output json` to apply the query once after aggregation.
> Source: user guide, filtering output (the "Important" note on `--output text`).

> [!warning] Masked failures in `eval` and `export`
> Trigger: `eval "$(aws configure export-credentials --format env)"` or `export X=$(aws ...)`.
> Symptom: when `aws` fails, `eval` receives an empty string and returns 0, so the script continues without credentials and fails later with a confusing message (the lab's `creds-env-naive` prints `access-key-length=0` with status 0); ShellCheck reports SC2155 for the `export X=$(...)` form.
> Fix: assign first, test the status, then use the value: `out=$(aws ...) || return`.
> Source: lab tests `creds-env` and `creds-env-naive`; ShellCheck SC2155 (confirmed by running ShellCheck 0.11.0 on a one-line example).

> [!warning] Stacked retries and non-idempotent creates
> Trigger: wrapping `aws ec2 run-instances` in a retry loop.
> Symptom: five wrapper attempts can send up to fifteen requests with the standard three-attempt budget.
> Botocore generates a UUID when building parameters for a call with an omitted client token.
> Transport retries reuse the serialized request, but a new CLI invocation constructs new parameters and can launch a second fleet after an ambiguous failure.
> Fix: persist one `--client-token` per logical create and reuse the same request and region on any retry.
> `RunInstances` scopes the token to an Availability Zone if you supply a zone or subnet, and to the region otherwise.
> Changing parameters within that scope can produce `IdempotentParameterMismatch`.
> Source: EC2 API idempotency guide and `run-instances` reference, plus `generate_idempotent_uuid`, `BaseClient._make_api_call`, and `Endpoint._send_request` in botocore.

> [!warning] A parameter value that starts with `file://`
> Trigger: `aws ssm put-parameter --value "$USER_INPUT"` where the input is `file:///etc/hostname`, or any untrusted string passed as a parameter value.
> Symptom: the CLI replaces the value with the contents of the local file and sends them to AWS, where whoever can read that resource reads the file; `fileb://` does the same for binary.
> Fix: reject values with these prefixes before calling the CLI (the lab's `guard` mode, which is case-sensitive like the CLI's own check), or pass the value in a JSON file that you wrote with `jq -n --arg`; a value inside a `--cli-input-json` document is exempt from the prefix rule, because `CliInputArgument.add_to_call_parameters` merges the document into the call parameters at the `calling-command` event without emitting `load-cli-arg` for each value (only the `--cli-input-json` argument itself goes through `get_paramfile`; read from source, not executed).
> Source: `awscli/paramfile.py` (`LOCAL_PREFIX_MAP`, `get_paramfile`); `awscli/customizations/cliinput.py`; user guide, loading parameters from a file.

> [!warning] A stray `AWS_REGION` or `AWS_ENDPOINT_URL`
> Trigger: a runner or developer shell that exports `AWS_REGION`, `AWS_PROFILE`, or `AWS_ENDPOINT_URL`, running a script that assumes its own `AWS_DEFAULT_REGION`.
> Symptom: resources appear in the wrong region, the wrong account answers, or requests go to an unexpected endpoint; `AWS_REGION` overrides `AWS_DEFAULT_REGION`.
> Fix: select the region and credential source explicitly, verify the caller identity, and use `AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true` when the job should reach standard service endpoints.
> The lab's `hermetic` mode scopes its environment changes to a subshell.
> Source: user guide, environment variables (precedence of `AWS_REGION` over `AWS_DEFAULT_REGION`).

> [!warning] Credentials in arguments
> Trigger: `aws configure set aws_secret_access_key "$SECRET"` or any helper that puts a secret in `argv`.
> Symptom: the expanded secret can be exposed through process inspection or shell tracing, and literal secrets entered at the prompt can also reach shell history.
> On Linux, `hidepid` controls access to other users' process information in `/proc`.
> Fix: use the environment, `credential_process`, `aws configure export-credentials`, or a command that reads secrets from stdin, as the documented ECR login does: `aws ecr get-login-password --region region | docker login --username AWS --password-stdin ...`.
> Source: proc(5) `hidepid` option; ECR user guide, registry authentication.

> [!warning] An input typo removes too much
> Trigger: a destructive command whose input is a typed value or an unbounded selection (`terminate-instances` over a query, `s3 rm --recursive`).
> Symptom: the 2017 S3 us-east-1 outage began when an established playbook command had "one of the inputs to the command was entered incorrectly" and "a larger set of servers was removed than intended".
> Fix: preview with `--dry-run` (EC2) or `--dryrun` (`s3 rm`, `cp`, `mv`, `sync`), assert the count of resources a query selected before acting, and add a ceiling to the loop.
> Source: AWS, "Summary of the Amazon S3 Service Disruption in the Northern Virginia (US-EAST-1) Region" (2017-02-28); `s3 rm` reference.

> [!warning] `s3 ls` returns 1 for an empty prefix
> Trigger: `set -e` and `aws s3 ls s3://bucket/prefix/` on a prefix with no objects.
> Symptom: the script exits at an expected condition, with the same status 1 that the high-level S3 commands use for failed transfers.
> Fix: handle 1 explicitly for this command, or use `s3api list-objects-v2 --max-items 1 --output json` and check whether `Contents` is absent or empty after checking the command status.
> Source: `subcommands.py` (`_check_no_objects`); `s3 ls` reference.

> [!warning] zsh `path` is `PATH`
> Trigger: `read -r name path` or `path=...` in a zsh script.
> Symptom: the lowercase `path` array is tied to `PATH`, so assigning it changes how every later command is found.
> Fix: pick other variable names (the lab uses `dirpath`); zsh scripts that must run under `sh` semantics should be written for `sh` and run with `sh` or `zsh --emulate sh`.
> Source: zshparam(1), "PARAMETERS USED BY THE SHELL".

## Security and robustness

- Credentials: prefer short-lived credentials from IAM Identity Center, an assumed role, an instance or task role, or OIDC federation to long-lived access keys; the user guide ranks long-term keys as not recommended.
  How the CI platform obtains and scopes them is covered in [[Untrusted-Input-in-CI]] and [[GitHub-Actions-Shells-and-Flags]].
- Pin the environment: choose the profile or injected credential source deliberately, clear conflicting inherited configuration, pin `AWS_REGION`, and set `AWS_PAGER=`, `AWS_CLI_AUTO_PROMPT=off`, and `AWS_RETRY_MODE=standard`.
  For tightly managed runners, control the config and credentials file paths and the CA bundle as well.
  Do not use `--no-verify-ssl` or `--no-sign-request` outside a test double.
- Untrusted input: validate values before they become arguments (an allow-list pattern, no leading `-`, no `file://` or `fileb://` prefix), pass them as separate quoted words, and build JSON with `jq -n --arg` (the lab's `json-quote` is a minimal fallback that rejects control characters and is not a replacement).
- Output handling: never `eval` or `source` CLI output you did not produce; `export-credentials --format env` is meant for `eval`, but only from your own authenticated CLI, and only after the status check.
- Logs: `--debug` prints request details and can print secrets, and a `credential_process` helper that writes secrets to stderr gets them captured (user guide); keep both out of shared CI logs.
- Least privilege and blast radius: scope roles to the resources a job touches, use `--dry-run` where the API supports it, and add count guards before destructive loops.
- Idempotency: give create calls a stable client token where the API supports one, and make cleanup tolerate "already gone".
  A separate existence check and create can race across workers, so rely on a service-side uniqueness condition or coordinate concurrent writers when the service has no token.
- Timeouts: give the whole job a deadline and keep finite AWS socket timeouts.
- Concurrency: parallel `aws` processes share nothing except disk caches and the service's rate limits, so fan out with a small, fixed width (`xargs -P`) and rely on the CLI's own jittered retries rather than writing a second layer.

## The principal's view

The decision is how much logic belongs in shell around a CLI whose public contract is a status code, a text stream, and an environment.
For glue of a few calls (assume a role, copy an artifact, wait for a stack, print an identity), a 30-line POSIX script is right: no dependency, easy to audit, and the status contract is documented.
Once a script needs structured error classification, a loop of hundreds of calls, concurrency, partial-failure bookkeeping, or retries with state, move to an SDK, where errors are typed objects, clients are reused, and tests can inject a stub client; the line is roughly "would I want to unit test this branch with a fake service response".
For desired-state resources, use CloudFormation, CDK, or Terraform; a CLI script is an imperative history with no reconciliation, and rerunning it is only safe if you made it idempotent.
Shell keeps short workflows easy to audit but adds parsing and error-propagation work as their branching grows.
Within shell, three rules reduce most incidents: pin the environment in a wrapper, parse with `jq` (or tab-aware `awk`), and treat every pipeline and command substitution as a place where a failure can disappear.
Keep one retry layer, name the status you expect, and make destructive steps print what they will do before they do it.
A fake `aws` on `PATH`, as in the lab, is the cheap way to test the shell side without credentials; it proves your handling, not the service, so keep a small integration test against a sandbox account.

## Interview questions

> [!question] L5: What are the exit statuses of the AWS CLI and how do you use them in a script?
>
> > [!success]- Answer
> > Zero is success, 252 is an invalid command or parameter, 253 is a configuration problem such as missing credentials or region, 254 is a service error, and 255 is any other failure.
> > Status 130 means SIGINT, and the high-level S3 commands also use 1 for transfer failures and 2 for skipped files.
> > A script should branch on the status first and on the error code on stderr second, because 254 covers both `AccessDenied` and exhausted throttling.
> >
> > Follow-up: Why is 254 alone not enough to decide whether to retry?

> [!question] L5: Why does `aws ... --output text` need an explicit `--query` in a script?
>
> > [!success]- Answer
> > Text output orders columns alphabetically by key name, so a new field in the API response reorders the columns.
> > A `--query` list fixes the columns and their order.
> > A missing value then prints as `None`, which the script must treat as "absent".
> >
> > Follow-up: What does a flat query such as `Groups[].GroupName` print compared with `Groups[].[GroupName]`?

> [!question] L5: A script that works in your terminal hangs in CI after printing a long listing; what is the likely cause and fix?
>
> > [!success]- Answer
> > CLI v2 starts a pager when stdout is a TTY, and the CI step has a pseudo-terminal.
> > `less` runs with `FRX`, so short output exits at once and long output waits for a key.
> > Set `AWS_PAGER=""` (empty, not unset) or pass `--no-cli-pager`.
> >
> > Follow-up: Why does piping the output to `cat` also avoid the hang?

> [!question] L6: Predict the output of the pipeline below, where `tab` holds one tab byte.
>
> ```sh
> printf 'USERS\tarn\tcreated\t\t/backup/\tAIDA2\tbackup-user\n' |
>   while IFS=$tab read -r tag arn created last dirpath id name; do
>     printf '<%s><%s><%s>\n' "$last" "$dirpath" "$name"
>   done
> ```
>
> > [!success]- Answer
> > It prints `</backup/><AIDA2><>`.
> > A tab is IFS white space, so the two adjacent tabs form one separator, `last` takes `/backup/`, and `name` is empty.
> > `awk -F "$tab"` would print the empty `last` and `backup-user` correctly.
> >
> > Follow-up: Which `--query` change would make `read` safe?

> [!question] L6: Debug this script: it creates one instance and sometimes two.
>
> ```sh
> for i in 1 2 3 4 5; do
>   aws ec2 run-instances --image-id "$AMI" --instance-type t3.micro && break
>   sleep 5
> done
> ```
>
> > [!success]- Answer
> > It retries after an ambiguous timeout, and each invocation with an omitted token generates a new UUID before building the request.
> > Persist a `--client-token` for the logical launch and reuse it with the same request parameters and region.
> > Let the CLI perform the normal retries, and record the final status if the job must reconcile the launch later.
> >
> > Follow-up: What would you check afterward to prove no duplicate was left?

> [!question] L6: What does `aws s3 ls s3://bucket/prefix/` return for an empty prefix, and why does it matter?
>
> > [!success]- Answer
> > It returns 1 when a key prefix was given and nothing matched, and 0 for a bucket listing or a listing of buckets.
> > With `set -e` the script dies on a condition that is often normal.
> > The 1 also collides with the S3 transfer failure status, so handle it explicitly.
> >
> > Follow-up: How would you distinguish "empty prefix" from "request failed" with `s3api`?

> [!question] L6: How do `--page-size`, `--max-items`, and `--starting-token` differ?
>
> > [!success]- Answer
> > `--page-size` changes how many items each API call requests and does not change the total output.
> > `--max-items` stops after N items and prints a `NextToken`, and `--starting-token` resumes from that token and may not be empty.
> > Using different values for page size and max items against an unstable order can duplicate or skip items.
> >
> > Follow-up: Which pagination option turns auto-pagination off, and what happens if you combine it with `--max-items`?

> [!question] L7+: Design the credential handling for a fleet of CI jobs that call AWS.
>
> > [!success]- Answer
> > Use federation (OIDC) or an instance or task role so no long-lived key exists, and let the CLI's chain resolve it; set the region and profile explicitly in a wrapper.
> > Where another tool needs the credentials, use `aws configure export-credentials` or a `credential_process` helper that caches its own output, because the CLI does not cache it.
> > Never pass secrets in argv, never log `--debug`, and make the IMDS hop limit and `AWS_EC2_METADATA_DISABLED` explicit for containers.
> > Scope each role to the job and add a count guard to destructive steps.
> >
> > Follow-up: What breaks first when the job runs in a container on an instance with an IMDSv2 hop limit of 1?

> [!question] L7+: When would you stop writing a shell script and use an SDK or declarative tool?
>
> > [!success]- Answer
> > Stop when the script needs typed error handling, thousands of calls, concurrency with shared state, retries with memory, or unit tests of branches, or when it manages long-lived resources that need reconciliation.
> > Shell is right for a handful of calls where the exit-status contract is enough.
> > The cost of staying in shell is parsing fragility (text columns, `None`, tab collapse) and every pipeline stage being a place where a status can vanish.
> >
> > Follow-up: What is the cheapest way to test the shell version before you migrate?

> [!question] L7+: Explain why stacking a shell retry loop on the CLI's retries can make an outage worse.
>
> > [!success]- Answer
> > The CLI already makes three attempts with full-jitter backoff capped at 20 seconds, so a wrapper with five attempts multiplies the load to up to fifteen requests per call, and a fleet doing this synchronizes into a retry storm if the wrapper has no jitter.
> > The retry quota belongs to the client, so separate `aws` processes do not share it.
> > Keep one layer, jitter it, and retry only on throttling and transient codes.
> >
> > Follow-up: How would you detect that a fleet is retrying too much?

## Related

Prerequisites: [[Untrusted-Input-in-CI]]

Next: [[gcloud-Scripting]]

See also: [[17-Cloud-AI-Engineering/README|Cloud AI Engineering]]

## Further reading

- AWS CLI user guide, "Command line return codes" (https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-returncodes.html): the status contract a script depends on.
- AWS CLI user guide, "Filtering output" (https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-filter.html): server-side versus client-side filtering and the per-page rule for text output.
- AWS CLI user guide, "Output format" (https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-output-format.html): text column ordering, the `None` sentinel, and the `off` format.
- AWS CLI user guide, "Pagination" (https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-pagination.html): server-side paging options and the client-side pager.
- AWS CLI user guide, "Retries" (https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-retries.html): retry modes and their defaults.
- AWS CLI user guide, "Error output format" (https://docs.aws.amazon.com/cli/latest/userguide/cli-usage-error-format.html): the structured stderr you can parse.
- AWS CLI v2 source, `awscli/errorhandler.py` and `awscli/constants.py` (https://github.com/aws/aws-cli/tree/v2/awscli): where each status is assigned.
- botocore standard retry source (https://github.com/aws/aws-cli/blob/v2/awscli/botocore/retries/standard.py): the backoff formula and the retry quota.
- EC2 user guide, "Instance metadata service" (https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/configuring-instance-metadata-service.html): IMDSv2 tokens and the hop limit that breaks containers.
- POSIX.1-2024, XCU 2.6.5 Field Splitting and the `read` utility (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): why a tab in `IFS` collapses.
- AWS, "Summary of the Amazon S3 Service Disruption in the Northern Virginia (US-EAST-1) Region" (https://aws.amazon.com/message/41926/): a primary postmortem on blast radius of a mistyped command input.
