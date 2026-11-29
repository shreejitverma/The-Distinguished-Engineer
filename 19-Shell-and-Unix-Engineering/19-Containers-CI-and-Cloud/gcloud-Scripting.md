---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-darwin-arm.tar.gz"
  - "https://cloud.google.com/sdk/docs/scripting-gcloud"
  - "https://cloud.google.com/sdk/docs/properties"
  - "https://cloud.google.com/sdk/docs/authorizing"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-594.0.1-darwin-arm.tar.gz"
  - "https://cloud.google.com/sdk/gcloud/reference/topic/filters"
  - "https://cloud.google.com/sdk/gcloud/reference/topic/command-conventions"
  - "https://cloud.google.com/sdk/gcloud/reference"
  - "https://cloud.google.com/sdk/gcloud/reference/compute/instances/list"
  - "https://cloud.google.com/sdk/gcloud/reference/compute/operations/describe"
  - "https://cloud.google.com/compute/docs/api/how-tos/api-requests-responses"
  - "https://cloud.google.com/compute/docs/reference/rest/v1/instances/insert"
  - "https://cloud.google.com/docs/quotas/quota-project"
  - "https://cloud.google.com/docs/authentication/provide-credentials-adc"
  - "https://google.aip.dev/158"
---

# gcloud Scripting

> [!summary] Claim
> A reliable `gcloud` script fixes the output shape with `--format`, checks the exit status before consuming stdout, chooses the target and identity explicitly, and isolates the CLI's local state.

Part of [Containers, CI, and Cloud](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `gcloud` is a `/bin/sh` launcher that `exec`s a Python interpreter on `lib/gcloud.py`; resources go to stdout in the `--format` you choose, diagnostics go to stderr, and the exit status is the only error signal the project documents.
- Rule: pin the output with `--format='value(...)'` or `json`, pass `--quiet` or set `CLOUDSDK_CORE_DISABLE_PROMPTS=1`, give each job its own `CLOUDSDK_CONFIG`, and branch only on the exit status.
- Trap: a confirmation can take its default at EOF, so `gcloud config configurations delete X </dev/null` still deletes the named configuration (measured, gcloud 594.0.1).
- Portability fact: a `value()` row is tab separated, and a tab in `IFS` is IFS white space, so `IFS=<tab> read` merges two adjacent tabs and shifts the columns after an empty field in every conforming shell (POSIX.1-2024 XCU 2.6.5).
- When not to use it: fan-out over hundreds of resources, long-lived daemons, or anything that must run in parallel - the vendor documents that parallel `gcloud` commands are unsupported, so call the REST API or a client library instead.

## Mental model

```mermaid
flowchart LR
  S["your script<br/>sh or bash"] -->|"fork + exec"| L["bin/gcloud<br/>POSIX sh launcher"]
  L -->|"exec python -S<br/>lib/gcloud.py"| P["gcloud process<br/>parse + resolve properties"]
  E["flag, then CLOUDSDK_* env,<br/>then config file"] --> P
  C[("CLOUDSDK_CONFIG dir<br/>configurations, credentials,<br/>logs")] <--> P
  P -->|"HTTPS"| A["Google Cloud APIs"]
  P -->|"resources via --format"| O["stdout"]
  P -->|"prompts, notices, errors"| R["stderr"]
  P -->|"exit status"| S
  O --> S
```

The shell starts `bin/gcloud`, a short POSIX shell script that finds its install root by following symlinks and then `exec`s Python, so the launcher process becomes the interpreter and its exit status flows straight back to `$?`.
For properties with a corresponding command-line flag, the CLI resolves a flag override before consulting the `CLOUDSDK_SECTION_NAME` environment variable and the property files under `CLOUDSDK_CONFIG`.
It talks to the APIs over HTTPS and prints only the requested resources to stdout, shaped by `--format`; prompts, progress notices and errors go to stderr.
The script sees exactly two things it can rely on: the stdout bytes it asked for and the exit status.

## How it works

### The launcher and the process

`bin/gcloud` in the 594.0.1 archive starts with `#!/bin/sh` and is 212 lines (as of 2026-11).
It sets `CLOUDSDK_ROOT_DIR` with the function `_cloudsdk_root_dir`, which follows symlinks one hop at a time with plain `readlink` and strips a trailing `bin`.
When started by bare name, it looks itself up with `_cloudsdk_which`, whose body is `which "$1" 2>/dev/null || command -v "$1" 2>/dev/null`.
The lab runs an adapted copy against absolute paths, a two-link relative symlink chain, an absolute symlink and a `PATH` lookup.
The copy reformats `_cloudsdk_root_dir` and quotes its argument to `_cloudsdk_which`, which the shipped function leaves unquoted.
It then picks an interpreter in `setup_cloudsdk_python`: `CLOUDSDK_PYTHON` if set, else `platform/bundledpythonunixmusl/bin/python3` if `/etc/alpine-release` exists and that binary runs, else `platform/bundledpythonunix/bin/python3` if `uname -m` is `x86_64` or `aarch64` and that binary runs (either bundled choice also sets `CLOUDSDK_PYTHON_SITEPACKAGES=1`).
Otherwise it sources `$CLOUDSDK_CONFIG/virtenv/bin/activate` when `virtenv/enabled` exists there, and takes the first of `python3.14 python3.13 python3.12 python3 python3.11 python3.10 python` that `order_python` finds with a version in the range 3.9 to 3.14; if none qualifies, `order_python_no_check python3 python` takes the first that exists with no version check at all (`bin/gcloud`, 594.0.1).
It does `unset PYTHONHOME`, adds `-S` (no `site` import) to `CLOUDSDK_PYTHON_ARGS` unless `CLOUDSDK_PYTHON_SITEPACKAGES` or `VIRTUAL_ENV` is non-empty, exports `PYTHONIOENCODING` (UTF-8 unless you set `CLOUDSDK_ENCODING` or `PYTHONIOENCODING`), and ends with:

```sh
exec "$CLOUDSDK_PYTHON" $CLOUDSDK_PYTHON_ARGS "${CLOUDSDK_ROOT_DIR}/lib/gcloud.py" "$@"
```

The unquoted `$CLOUDSDK_PYTHON_ARGS` is deliberate: it relies on field splitting to turn `-S -u` into two words, which native zsh does not do (known zsh behavior, asserted per family by the lab), so this file must stay under `/bin/sh` and cannot be sourced from a native zsh script.
A line `if [ -n "${CLOUDSDK_USE_GOCLOUD:-}" ]; then exec "${CLOUDSDK_ROOT_DIR}/bin/gocloud" "$@"` appears just before it in 594.0.1, but the darwin-arm archive ships no `bin/gocloud` (checked 2026-11), so that branch is not exercised here.
For a directly backgrounded `gcloud` command, the launcher's `exec` preserves the PID exposed as `$!`, so once startup reaches Python a signal to that PID reaches the interpreter.
For the exit path, `calliope/exceptions.py` ends in `sys.exit(getattr(exc, 'exit_code', 1))` (`_Exit`), so any error without an explicit code exits 1, and `gcloud_main.py` returns through `sys.exit(gcloud_main.main())` in `gcloud.py`.
Exit status 2 comes from the argument parser: measured, an unknown group, an unknown flag and a missing positional all give 2, while a runtime error such as `gcloud config set core/nosuch x` gives 1.
`gcloud topic command-conventions` documents only the split between 0 and non-zero: "Any other exit status indicates an error."
Once its handler is installed, `gcloud` handles `SIGINT` by printing a diagnostic, restoring `SIG_DFL` and sending itself `SIGINT` (`gcloud_main.py` and `core/util/keyboard_interrupt.py`, 594.0.1).
An isolated process using that SDK handler terminated by signal 2 in an offline probe, and the shell encodes signal termination in its own status convention.

### Where output goes

`gcloud topic command-conventions` says the standard output is for explicit information requested by the command, and the standard error is reserved for diagnostics whose format "may change from release to release", so "the only reliable error indicator is the exit status".
Google directs scripts to check the status and select a format for stdout (as of 2026-11). [Scripting guide](https://cloud.google.com/sdk/docs/scripting-gcloud)
It also states that if the status is non-zero "the output may be incomplete", for example a command that created several resources, listed them on stdout, and then failed.
`gcloud config get-value` shows how much information hides in stderr: in `surface/config/get.py` (`Get.Run`, 594.0.1) the command declares `parser.display_info.AddFormat('value(.)')`, writes `Your active configuration is: [NAME]` to `log.status` when the active configuration is not `default`, and when the value is falsy calls `log.err.Print('(unset)')`.
So an unset property is stdout empty, stderr `(unset)`, exit status 0; capturing with `2>&1` turns the marker into data, and the exit status cannot distinguish set from unset.
Measured: stdout was zero bytes for an unset project.
For commands that return an operation with `--async`, capture the operation reference after a successful submission and keep it with the target project and scope (`gcloud topic command-conventions`).
For Compute Engine, read the operation name and its zone or region from the response, then use `gcloud compute operations describe NAME` with `--project` and one of `--zone`, `--region` or `--global`. [Compute operations describe](https://cloud.google.com/sdk/gcloud/reference/compute/operations/describe)
Polling has a deadline and two separate success checks: the operation reaches `DONE` with no `error`, and the target resource satisfies the condition the next step needs, such as a VM reaching `RUNNING`. [Compute Engine response handling](https://cloud.google.com/compute/docs/api/how-tos/api-requests-responses)
Persist the operation reference if the job may be restarted, so a timeout while polling can resume observation of the original submission.

### Properties, environment, configurations

A property has an environment variable `CLOUDSDK_` plus the upper-cased section, an underscore and the upper-cased name (`core/project` -> `CLOUDSDK_CORE_PROJECT`); `properties/types.py` `EnvironmentName` builds exactly that string, and `Property.Get` documents the lookup order as environment, then workspace config, then global config, then callbacks.
Google documents environment overrides for values set with `gcloud config set` (as of 2026-11). [Properties guide](https://cloud.google.com/sdk/docs/properties)
Measured with config `project = from-config`: `CLOUDSDK_CORE_PROJECT=from-env` printed `from-env`, and adding `--project=from-flag` printed `from-flag`, so the order is flag, environment, file.
An environment variable set to the empty string is not "unset": measured, `CLOUDSDK_CORE_PROJECT=` made `config get-value project` fail with status 1 and "The project property is set to the empty string, which is invalid".
The active configuration is chosen by `--configuration`, then `CLOUDSDK_ACTIVE_CONFIG_NAME`, then the `active_config` file in the config directory (`gcloud topic configurations`, 594.0.1; measured, `--configuration=default` beat `CLOUDSDK_ACTIVE_CONFIG_NAME=prod`); names match `^[a-z][-a-z0-9]*$`.
The config directory is `CLOUDSDK_CONFIG`, default `$HOME/.config/gcloud` on Linux and macOS; the topic says to override it when `$HOME` is read only or inside Docker.
Measured, a fresh run populated it with `active_config`, `configurations/config_NAME` (an INI file), `logs/YYYY.MM.DD/`, `config_sentinel`, a hidden universe-descriptor SQLite database, one `NAME_configs.db` SQLite database per configuration, a `gce` cache file, `.last_survey_prompt.yaml` and `.last_update_check.json`.
`gcloud config configurations create NAME` activates the new configuration by default (measured output `Created [prod].` then `Activated [prod].`), and `--no-activate` suppresses that switch (`surface/config/configurations/create.py`, 594.0.1).
`gcloud auth activate-service-account` selects a new active account in that configuration and retains earlier credentials, as its `--help` documents.
Other invocations that share the directory can pick up these changes through their defaults.
`--project` selects the resource project for commands such as Compute Engine instance listing, while `--billing-project` overrides `billing/quota_project` for applicable quota and billing attribution.
The two projects can differ, and the quota project's rules depend on whether the API method uses resource-based or client-based quota (as of 2026-11). [Quota project overview](https://cloud.google.com/docs/quotas/quota-project)

### Output shaping: format, filter, flatten, projections

`gcloud topic formats` (594.0.1) lists the formats `config`, `csv`, `default` (an alias for `yaml`), `diff`, `disable`, `flattened`, `get`, `json`, `list`, `multi`, `none`, `object`, `table`, `text` (alias of `flattened`), `value` and `yaml`.
For scripts the useful three are:

- `json`: whole resources; `gcloud topic command-conventions` guarantees that `yaml`, `json` and `csv` output on successful completion parses as that format (the formats topic itself states no such guarantee).
- `value(KEY,...)`: "CSV with no heading and TAB separator"; list-valued fields are joined with the `delimiter` attribute, default `;`; `quote` quotes values containing the delimiter, separator or terminator; `get(KEY)` is `value[no-transforms]`.
- `csv[no-heading](KEY,...)`: comma separator, `;` list delimiter, an optional `separator`, `delimiter` and `terminator`; unlike `value`, it quotes by default: `CsvPrinter._QuoteField` (`core/resource/csv_printer.py`, 594.0.1) wraps a field in double quotes, doubling any inner quote, when it contains the delimiter, a quote, the separator or the terminator or starts or ends with white space, and only the undocumented `no-quote` attribute turns that off.
  Measured: with `CLOUDSDK_CORE_ACCOUNT='a,b'`, `config list --format='csv[no-heading](core.account,core.account)'` printed `"a,b","a,b"`, while `value(...)` printed `a,b<TAB>a,b` unquoted, so splitting `csv` rows on commas in the shell is wrong.

Measured on `gcloud info`: `--format='value(basic.locale)'` printed `en_US;UTF-8`, `value[delimiter=","](basic.locale)` printed `en_US,UTF-8`, and `--flatten=basic.locale --format='value(basic.locale)'` printed the two items on separate lines, because `--flatten` turns each list element into its own record.
The global flags `--flatten`, `--sort-by`, `--filter` and `--limit` apply in that order (`gcloud config configurations list --help`), so `--limit=1` after `--filter` is "first match", not "filter the first record".
`--page-size` controls how many results a service can put in one page, while `--limit` caps output and paging can occur before or after filtering depending on the service. [Compute instances list](https://cloud.google.com/sdk/gcloud/reference/compute/instances/list)
When implementing pagination against an API that follows AIP-158, follow the next-page token until it is empty, even if a page contains no results. [AIP-158 Pagination](https://google.aip.dev/158)
Filters (`gcloud topic filters`) use `=`, `!=`, `<`, `<=`, `>=`, `>`, `:` (the pattern operator), `~` and `!~` (Python `re`), the logic words `AND`, `OR`, `NOT` which "must be in uppercase", an implicit AND, and parentheses; an expression with both `AND` and `OR` must be parenthesised.
Google gives `--filter="'tags:30e5504145'"` as an example for a tag that resembles scientific notation (as of 2026-11). [Filter reference](https://cloud.google.com/sdk/gcloud/reference/topic/filters)
In the 594.0.1 local parser, quoting the whole expression makes `_Parser._ParseTerm` treat the text as a global restriction, which searches field values for the entire literal `tags:30e5504145` (`resource_filter.py` and `resource_property.py`).
Feeding a synthetic manifest through the `list-tags` manifest transformer and the shipped local evaluator confirmed that `tags:30e5504145` and `tags:'30e5504145'` matched `['30e5504145', '0123']`, while `'tags:30e5504145'` returned false.
The local evaluator's `_ExprOperand` also attempts numeric conversion after tokenization, so both `tags=123` and `tags='123'` matched the string `0123` in that list, and both `number=1e3` and `number='1e3'` matched a numeric value of `1000` (`resource_expr.py`, 594.0.1).
Where exact textual equality matters, compare the returned JSON string explicitly, or use an escaped, anchored regular expression on commands where you have verified that filter behavior.
Projections add transforms to a key: `scope()`, `basename()`, `segment()`, `date(tz=...)`, `list()`, `yesno()`, and a per-transform `undefined=` attribute that supplies a value when the key is absent.
That attribute is the portable cure for empty `value()` fields, and I checked it against the real binary: `value(name,properties.core.project.basename(undefined=-))` printed `prod<TAB>from-config` for a set field and a lone `-` for an unset one, whereas my first guess, `:default=-` as a key attribute, is rejected with `Unknown key attribute`.
Flag values that are lists or dicts are comma separated, and `gcloud topic escaping` gives the way to put a comma inside one: start the value with `^DELIM^`, as in `--metadata=^:^key1=a,b:key2=c`.
`--flags-file=YAML_FILE` splices flags from a YAML or JSON file into the command line, so it preserves structured flag values and takes part in normal argument ordering (`gcloud topic flags-file`).
For scalar flags that can be repeated, the documented rightmost value wins, so place wrapper-enforced flags after trusted defaults and control which flags callers can supply. [Command conventions](https://cloud.google.com/sdk/gcloud/reference/topic/command-conventions)

### Prompts

`console_io.PromptContinue` (`core/console/console_io.py`, 594.0.1) first checks `properties.VALUES.core.disable_prompts.GetBool()` and returns the default without printing anything (or raises `OperationCancelledError` when the default is no and the caller passed `cancel_on_no=True`).
Otherwise it writes the question to stderr and calls `_GetInput()`; an empty answer returns the default; `None` (EOF) returns the default unless the caller passed `throw_if_unattended=True`, in which case it raises `UnattendedPromptError` when stdin is not a terminal.
The configuration deletion command calls it with `default=True` and `cancel_on_no=True` (`surface/config/configurations/delete.py`, 594.0.1).
Measured: `gcloud config configurations delete staging </dev/null` with no flag printed `Do you want to continue (Y/n)?` on stderr, deleted the configuration and exited 0.
`--quiet` (`-q`), `CLOUDSDK_CORE_DISABLE_PROMPTS=1` and `core/disable_prompts` are the same switch; the property text adds that for prompts that need free-form input "an error will be raised".
`PromptResponse` returns `None` when prompts are disabled and otherwise reads stdin, so a script that answers a prompt by piping text depends on the prompt order of one release.

### Authentication in a script

Google recommends service accounts for production automation and gives `gcloud auth activate-service-account --key-file KEY_FILE` for key-based authentication (as of 2026-11). [Scripting guide](https://cloud.google.com/sdk/docs/scripting-gcloud)
Keyless options include attached service accounts on Compute Engine, Workload Identity Federation with a credential configuration file (`CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE` or `gcloud auth login --cred-file=...`), and impersonation (`CLOUDSDK_AUTH_IMPERSONATE_SERVICE_ACCOUNT`, `auth/impersonate_service_account` or `--impersonate-service-account`).
Impersonating a service account to mint an access token requires `iam.serviceAccounts.getAccessToken`, which `roles/iam.serviceAccountTokenCreator` includes (as of 2026-11). [gcloud global flags](https://cloud.google.com/sdk/gcloud/reference)
`--access-token-file` and `auth/access_token_file` authenticate from a file holding only an access token and "the credentials of the active account (if it exists) will be ignored" (`gcloud topic configurations`).
Credential overrides can take priority over the active account shown by `gcloud auth list`, so diagnose the actual identity by checking which authentication inputs the job sets. [gcloud CLI authorization](https://cloud.google.com/sdk/docs/authorizing)
`gcloud auth application-default login` sets up Application Default Credentials for code that uses ADC, while the CLI uses its own authentication settings for its API calls. [Application Default Credentials](https://cloud.google.com/docs/authentication/provide-credentials-adc)
This note stops there: the metadata server and first-boot credentials belong to [[cloud-init-and-User-Data]], and the equivalent for another provider is [[AWS-CLI-Scripting]].

### The shell side: where scripts go wrong

Four POSIX rules decide most `gcloud` script bugs.

- A command substitution that fails inside an assignment gives the assignment its status: POSIX.1-2024 XCU 2.9.1.3 (Commands with no Command Name) says that with no command name, "the command shall complete with the exit status of the command substitution whose exit status was the last to be obtained", otherwise zero.
  `V=$(gcloud ...)` therefore reports `gcloud`'s status, but `export V=$(gcloud ...)` reports the status of `export`, which is 0.
- Without `pipefail`, a pipeline reports the last command's status, so a successful loop in `gcloud ... | while read ...` masks a failed producer.
  With `pipefail`, the pipeline reports its rightmost nonzero status or 0 if all stages succeed (POSIX.1-2024 XCU 2.9.2).
- Field splitting (XCU 2.6.5) treats `<space>`, `<tab>` and `<newline>` found in `IFS` as IFS white space, and a run of IFS white space is one delimiter, so empty tab-separated fields vanish under `read`.
- A pattern that matches no file is left unchanged (XCU 2.14.3), which is why an unquoted `--flatten=tags.items[]` works in bash and dash, yet native zsh stops with `no matches found` before `gcloud` starts.

The patterns that follow from them are the `rows=$(...) || exit` capture, the sentinel for empty fields, quoting every flag that contains `[`, `]`, `(`, `)`, `~`, `*`, spaces or `;`, and the retry wrapper in the lab.
For parsing JSON, `jq` belongs here; see [[kubectl-and-jq]].

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Exit status 0 | command succeeded, which for an asynchronous submission means the service accepted the operation | `gcloud topic command-conventions`, 594.0.1 |
| Exit status 1 | runtime errors, e.g. `config set core/nosuch x`; default of `_Exit` | measured here 2026-11-28; `calliope/exceptions.py` `_Exit` |
| Exit status 2 | unknown group, unknown flag, missing positional (argparse errors) | measured here 2026-11-28 (3 cases: `gcloud nosuchcmd`, `config list --bad-flag`, bare `config set`) |
| Cold-ish startup of `config get-value project` | 0.47, 0.32, 0.36 s; `--version` 0.35 s (4 runs, one machine, macOS arm64, host Python 3.14.10) | measured here 2026-11-28; `sh -c :` took 0.009 s total; an independent rerun on the same SDK gave 0.34, 0.34, 0.33 s |
| Download size | 54,888,757 bytes, about 384 MiB unpacked (`du -sh`) | measured here 2026-11-28, versioned 594.0.1 darwin-arm archive |
| Default `value` separator, list delimiter | tab, `;` | `gcloud topic formats`, 594.0.1 |
| Default `csv` separator, list delimiter | `,`, `;` | `gcloud topic formats`, 594.0.1 |
| Log retention | 30 days by default; 0 disables garbage collection | `core/max_log_days`, `gcloud topic configurations` |
| Supported Python | 3.10 to 3.15 per `gcloud topic startup`; the launcher's `order_python` accepts 3.9 to 3.14 | both from 594.0.1, which disagree within the same release; if no candidate is in range, the launcher runs `python3` or `python` unchecked |
| Flag application order | `--flatten`, `--sort-by`, `--filter`, `--limit` | `gcloud config configurations list --help` |
| Configuration name | `^[a-z][-a-z0-9]*$` | `gcloud topic configurations` |
| Parallel `gcloud` commands | "not supported" | [Google's scripting guide](https://cloud.google.com/sdk/docs/scripting-gcloud), as of 2026-11 |
| Property lookup order | flag, `CLOUDSDK_*`, config file | measured here; `properties/types.py` `Property.Get` docstring |
| Lab | 36 Bats tests, one run with macOS bash 3.2.57 as the shell under test | lab, as of 2026-11 |

The startup row is the number that matters for design: at about 0.35 s per call, a loop of 1,000 `gcloud` invocations costs roughly six minutes of pure interpreter start before any API latency, so batch with `--filter` and `--format` on a single `list` call instead of one `describe` per resource.
That is arithmetic on my own four runs, not a benchmark; other machines and the bundled Python will differ.

## Portability

The lab asserts shell behavior using a stub that replays selected 594.0.1 output shapes.
"Run here" marks earlier shell observations on macOS arm64 on 2026-11-28.
"Measured in the shell matrix" refers to earlier targeted probes in the Debian and Alpine images on 2026-11-28.
The worked example records the run of the current suite.

| Shell | `IFS=<tab> read` merges adjacent tabs | Unquoted `x[]` argument | Unquoted `$VAR` splits (launcher) | `set -o pipefail` |
| --- | --- | --- | --- | --- |
| POSIX sh (spec) | yes, XCU 2.6.5 | left unchanged if no match, XCU 2.14.3 | yes, XCU 2.6.5 | specified, POSIX.1-2024 XCU 2.9.2 |
| macOS bash 3.2.57 | yes (run here) | passed through (run here) | yes (run here) | yes (run here) |
| bash 5.2.37 | yes (measured in the shell matrix) | passed through (measured in the shell matrix) | yes (measured in the shell matrix) | yes (measured in the shell matrix) |
| zsh native 5.9 | yes (run here and in the shell matrix) | error `no matches found`, command not run (run here and in the shell matrix) | no, one word (run here and in the shell matrix) | yes (run here and in the shell matrix) |
| `zsh --emulate sh` | yes (run here) | passed through (run here) | yes (run here) | yes (run here) |
| dash (Homebrew; Debian 0.5.12-12; Alpine 0.5.12-r3) | yes (run here and in the shell matrix) | passed through (run here and in the shell matrix) | yes (run here and in the shell matrix) | yes in the Homebrew and Debian builds, no in Alpine's 0.5.12-r3 (measured in the shell matrix); the lab feature-detects it |
| ksh93 (u+ 2012 run here; u+m 1.0.10 on Debian) | yes (run here, u+; matrix, u+m) | passed through (run here, u+; matrix, u+m) | yes (run here, u+; matrix, u+m) | yes (run here, u+; matrix, u+m) |
| mksh R59c | yes (measured in the shell matrix) | passed through (measured in the shell matrix) | yes (measured in the shell matrix) | yes (measured in the shell matrix) |
| yash 2.58.1 (Alpine) | yes (measured in the shell matrix) | passed through (measured in the shell matrix) | yes (measured in the shell matrix) | yes (measured in the shell matrix) |
| posh 0.14.1 (Debian) | yes (measured in the shell matrix) | passed through (measured in the shell matrix) | yes (measured in the shell matrix) | no (measured in the shell matrix); the lab feature-detects it |
| BusyBox ash 1.37.0 (Alpine) | yes (measured in the shell matrix) | passed through (measured in the shell matrix) | yes (measured in the shell matrix) | yes (measured in the shell matrix) |

| Utility | Behavior |
| --- | --- |
| `awk` (GNU, mawk, one true awk, BusyBox) | `-F` with a literal tab keeps an empty middle field (`NF=3`, `$2` empty, `$3` holds the third value), as asserted in `every installed awk keeps the empty middle field when FS is a literal tab` |
| `readlink` (GNU, BSD and macOS, BusyBox) | Plain `readlink PATH` without `-f` prints one link level (measured with GNU, BusyBox and macOS `readlink` and asserted in `plain readlink prints only the immediate target of a two-link chain`) |
| `tr` | `tr 'a-z/' 'A-Z_'` is used for the property-to-variable mapping in the lab |
| uutils coreutils | not run; no claim |

## Worked example

The [lab](../labs/19-gcloud-scripting/) has a stub `gcloud` on `PATH` that replays shapes measured against the real 594.0.1, including tab-separated `value()` rows, `(unset)` on stderr, status 1 and 2, and a delete prompt that takes its default at EOF.
It also ships `gc-lib.sh` (`gc_init`, `gc_prop_env`, `gc_get_value`, `gc_in_project`, `gc_retry`), `list-instances.sh`, and `root-dir.sh`, the adapted launcher probe.
The excerpt below is the row-processing block from `list-instances.sh`.

```sh
tab=$(printf '\t')
# Capture first: a failing gcloud must stop the script, which a pipeline into the loop would hide.
rows=$(gcloud compute instances list --format="$fmt") || exit
count=0
while IFS=$tab read -r name ip zone; do
  [ -n "$name" ] || continue
  printf '%s %s %s\n' "$name" "$ip" "$zone"
  count=$((count + 1))
done <<EOF2
$rows
EOF2
printf 'count=%d\n' "$count"
```

With `fmt` set to `value(name,networkInterfaces[0].accessConfigs[0].natIP,zone.basename())` the stub returns an empty IP for `db-1`, and the loop shifts its zone into the IP column.
With `natIP.basename(undefined=-)`, the loop receives `-` in that column and preserves the zone.
The lab captures and asserts these blocks for `naive` and `sentinel`, in that order.

```text
web-1 34.1.1.1 us-central1-a
db-1 us-central1-b 
count=2

web-1 34.1.1.1 us-central1-a
db-1 - us-central1-b
count=2
```

The `naive` second line ends in a space because `zone` is empty and `ip` holds the zone.
The here-document keeps the loop in the current shell, so `count` retains its value after the loop.
The test `list-instances.sh counts zero rows for an empty successful listing` exercises `[ -n "$name" ] || continue`, which discards the empty line the here-document produces when `rows` is empty.
The test `list-instances.sh rejects partial rows on a failed listing` checks that the script returns status 1 with the diagnostic and no data rows even when the stub wrote a valid row before failing.
For arbitrary field values or large result sets, use a structured format and stage the output in a file, publishing it only after `gcloud` succeeds.
The worked example buffers a small list in memory and relies on instance names, IPv4 addresses and zones being single-line fields without tabs.
All 36 Bats tests passed with `LAB_SHELL=/bin/bash` on macOS bash 3.2.57 (as of 2026-11).

The retry helper from `gc-lib.sh` bounds the number of command attempts.

```sh
gc_retry() {
  gc_max=$1
  shift
  gc_try=1
  while :; do
    "$@" && return 0
    gc_rc=$?
    [ "$gc_rc" -ne 2 ] || return 2
    [ "$gc_try" -lt "$gc_max" ] || return "$gc_rc"
    gc_try=$((gc_try + 1))
    sleep "${GC_RETRY_DELAY:-1}"
  done
}
```

The helper returns immediately on status 2, the observed status for the usage errors tested here.
Treat that rule as a local policy for these calls, since the public exit-status contract provides no general retry classification.
Use the helper only when replay is safe, and when the wrapped command publishes stdout only on success, since partial output from failed attempts would otherwise be mixed with successful output.
Give the retry loop a total deadline and add jitter per [[Retries-Backoff-and-Jitter]] when many jobs share a quota.
After a timeout on a mutation, reconcile against the original operation or the resource's state before resubmitting.
For example, the Compute Engine `instances.insert` API supports a `requestId` that the caller reuses for retries of the same logical request, so the service can recognise a duplicate submission. [Compute Engine instances.insert](https://cloud.google.com/compute/docs/reference/rest/v1/instances/insert)

## Pitfalls

> [!warning] The prompt that says yes
> Trigger: a script runs `gcloud ... delete NAME` with stdin from `/dev/null`, a closed pipe or a here-document that ends, without `--quiet`.
> Symptom: stderr shows `Do you want to continue (Y/n)?`, the resource is deleted anyway and the status is 0 (measured on `gcloud config configurations delete`; `PromptContinue` returns its default on EOF unless `throw_if_unattended`).
> Fix: decide in the script, validate the name against an allow-list, pass `--quiet` explicitly on the delete you intend, and keep a dry-run step per [[Dry-Run-and-Apply]] and [[Safe-rm-and-Destructive-Operations]].

> [!warning] Reading `(unset)` as data
> Trigger: `project=$(gcloud config get-value project 2>&1)`.
> Symptom: `$project` is the literal `(unset)` (plus `Your active configuration is: [x]` when the active configuration is not `default`), and a later `--project="$project"` fails with an invalid project id; the status was 0 so nothing stopped earlier.
> Fix: capture stdout only, test for non-empty (`gc_get_value` returns 3), and prefer an explicit `--project` or `CLOUDSDK_CORE_PROJECT` over a config lookup.

> [!warning] Empty field shifts every column
> Trigger: `IFS=$(printf '\t') read -r a b c` on a `value(a,b,c)` row where `b` is empty.
> Symptom: `b` receives `c`'s text and `c` is empty; no error, and the wrong IP or zone is acted on.
> Fix: give each nullable key `.basename(undefined=-)` or another sentinel, or split with `awk -F "$tab"`, which keeps empty fields; proven by `list-instances.sh` and the awk test in the lab.

> [!warning] Exit status eaten by `export`, `local`, pipes and `if`
> Trigger: `export ZONE=$(gcloud ...)`, `echo "$(gcloud ...)"`, `gcloud ... | while read ...`, or `set -e` with the call inside an `if` condition or an `&&` list.
> Symptom: the script continues with an empty or partial value after `gcloud` failed; `set -e` does not fire.
> Fix: assign on its own line (`v=$(gcloud ...) || return`), export afterwards, capture before looping, and read [[errexit-Semantics-and-Exceptions]] and [[Pipelines-and-And-Or-Lists]] for the exact exemptions; the lab shows `plain=1 export=0`.

> [!warning] `config configurations create` switches everyone
> Trigger: a script creates a configuration for its own use in the shared `$HOME/.config/gcloud`.
> Symptom: measured output is `Created [prod].` then `Activated [prod].`; every later `gcloud` in any terminal or job that uses that directory now runs against `prod`, and `gcloud auth activate-service-account` likewise changes the active account while retaining old credentials.
> Fix: set `CLOUDSDK_CONFIG` to a per-job directory created with `mktemp -d` and removed in a trap per [[Cleanup-Traps-and-Re-Raising-Signals]].
> To select an existing configuration for a command, use `--configuration` or `CLOUDSDK_ACTIVE_CONFIG_NAME`.

> [!warning] Parallel gcloud against one config directory
> Trigger: `for x in ...; do gcloud ... & done; wait` or two CI steps sharing a home directory.
> Support: Google documents parallel CLI execution as unsupported, and processes that share a config directory can observe changes to its active configuration, credential selection and property files. [Google's scripting guide](https://cloud.google.com/sdk/docs/scripting-gcloud)
> Fix: serialize CLI calls and use a separate `CLOUDSDK_CONFIG` for each job's local state.
> For concurrent resource operations, use the REST API or a client library and bound concurrency against the applicable quotas.

> [!warning] Unquoted brackets and parentheses
> Trigger: leaving `--flatten=tags.items[]`, `--format=value(name)` or a filter with spaces unquoted.
> Symptom: native zsh aborts on the bracketed argument before executing `gcloud`, unquoted parentheses are shell syntax, and an unquoted filter with spaces can reach the CLI as several arguments.
> Fix: quote the whole flag, `"--flatten=tags.items[]"`, and use `--flag=value` so a value starting with `-` cannot be mistaken for a flag, which the conventions page requires.

> [!warning] A filter value that is a number
> Trigger: `--filter="tags:30e5504145"` or any all-digit or `1e9`-shaped value.
> Symptom: in the 594.0.1 local evaluator, quoting the whole expression drops the key comparison, and numeric coercion can make different spellings such as `123` and `0123` compare equal even with a quoted operand.
> Fix: preserve the key and operator outside filter-literal quotes, verify behavior on a known resource, and use exact string comparison on JSON when the spelling is significant.

> [!warning] Scraping default tables and stderr
> Trigger: `gcloud compute instances list | awk '{print $1}'` or `grep`ing an error message.
> Symptom: columns change between releases, a screen-reader setting turns tables into flattened lists (`gcloud topic formats`), and a reworded message breaks the match.
> Fix: always pass `--format`, and branch on the exit status only; both are the vendor's own best-practice list.

> [!warning] An empty variable is an error, not "unset"
> Trigger: `CLOUDSDK_CORE_PROJECT="$PROJECT" gcloud ...` when `PROJECT` is empty.
> Symptom: measured exit 1, "The project property is set to the empty string, which is invalid", from a command that would have worked with the variable absent.
> Fix: add the flag only when the project is non-empty, as in `gc_in_project`, or explicitly unset `CLOUDSDK_CORE_PROJECT` when you intend to use the configured default.

> [!warning] `for x in $(gcloud ...)` on free text
> Trigger: the vendor's own sample loops `for project in $( gcloud projects list --format="value(projectId)" )`.
> Symptom: field splitting and globbing can change values with spaces or glob characters, and a failing `gcloud` can feed the loop partial output or no output while the loop masks the producer's status.
> Fix: capture with `|| exit`, then read line by line from a here-document, as in the lab.

## Security and robustness

- Prefer impersonation or Workload Identity Federation to a downloaded key; the authorization page lists both as the alternatives to service-account key files, and a key file on a shared runner is a long-lived bearer secret.
  If you must use one, hold it on a path outside the repository, `chmod 600`, and delete it in a trap.
- `gcloud auth print-access-token` prints a bearer token on stdout; do not echo it, do not put it on a command line visible in `ps`, and do not run under `set -x`.
  `--access-token-file` keeps the token off the argument list.
- Logs are written under `CLOUDSDK_CONFIG/logs` and kept 30 days by default; resource output you do not want there can use the format attribute `private` ("Disables log file output ... for sensitive resource data", `gcloud topic formats`), or set `core/disable_file_logging`.
  `--log-http` logs requests and responses to stderr, while `--verbosity=debug` increases diagnostic detail, so treat those outputs as sensitive. [gcloud global flags](https://cloud.google.com/sdk/gcloud/reference)
- Untrusted values flowing into `--filter`, `--format` or a flag need the same care as any command injection: a value containing `OR` or a quote changes a filter's meaning, and a value starting with `-` is a flag; pass `--flag=value`, validate against a pattern first, and see [[Untrusted-Input-in-CI]] and [[Command-Injection]].
  Shell quoting preserves the argument boundary, while validation preserves the intended meaning inside the CLI's filter and format languages.
- Isolate state with a per-job `CLOUDSDK_CONFIG`, explicit target and credential settings, and a trap to remove local files.
  Handle any required credential revocation through the identity provider or service account's lifecycle.
- Pin the SDK version in CI images; the formats, `value()` shapes and warnings are release-dependent, and the vendor warns that default output "may change in a future release".

## The principal's view

The decision is whether `gcloud` is the right control surface for the job at all.
Use it for interactive work, one-off administration, bootstrap scripts and glue where each call is rare and a human can read the diff; its virtues are discoverable `--help`, uniform flags across the 133 top-level command groups (plus 8 top-level commands) that `gcloud help` lists in the 594.0.1 darwin-arm archive with its default components, and credentials handling you do not write.
Move to Terraform, Config Connector, Deployment Manager successors or another declarative tool when the goal is a desired state, because a shell script has no plan, no drift detection and no idempotence beyond what you code by hand ([[Idempotent-Scripts]]).
Move to a client library or plain REST when you need concurrency, structured errors, retry classification by gRPC or HTTP code, or sub-second latency.
The measured 0.35 s startup cost and the CLI's coarse exit-status contract make it a poor control surface for those cases.
The trade-off is explicit: the shell script is shortest to write and hardest to make safe, and its safety is entirely your discipline in five places - output shape, prompts, exit status, state isolation, and quoting.
If you keep the script, make the five disciplines a library, pin the SDK, run it under a per-job config directory, test it against a stub like the lab's and a real sandbox project, and gate destructive verbs behind an explicit `--quiet` plus an allow-list.
Provider differences matter less than people think: [[AWS-CLI-Scripting]] has the same shape with different property and prompt rules, so one wrapper discipline can serve both.

## Interview questions

> [!question] L5: What are the three ways to stop gcloud from prompting, and what does a prompt do at end of file?
>
> > [!success]- Answer
> > The global flag `--quiet` (or `-q`), the environment variable `CLOUDSDK_CORE_DISABLE_PROMPTS=1`, and the property `core/disable_prompts`.
> > They are the same switch; with it set, `PromptContinue` returns its default silently.
> > Without it, a prompt reads stdin, and at EOF `PromptContinue` returns the default answer unless the caller asked to throw when unattended.
> > The configuration deletion command defaults to yes and proceeds on EOF.
> >
> > Follow-up: Why is relying on `</dev/null` as an implicit "no" wrong?

> [!question] L5: How do you get a project id, and how do you tell "unset" from "set"?
>
> > [!success]- Answer
> > `gcloud config get-value project` prints the value on stdout.
> > If it is unset, stdout is empty, stderr has `(unset)`, and the status is 0.
> > So capture stdout only and test for non-empty; do not use `2>&1` and do not use the status.
> > An explicit `--project` or `CLOUDSDK_CORE_PROJECT` removes the lookup.
> >
> > Follow-up: What happens if `CLOUDSDK_CORE_PROJECT` is set to the empty string?

> [!question] L5: Which fields of a `gcloud` call can a script safely depend on?
>
> > [!success]- Answer
> > The exit status (0 for success, non-zero for an error), and stdout when it is shaped with `--format`.
> > Not stderr wording, not default tables, not progress messages, because the vendor says these can change in any release.
> > A non-zero status also means stdout may be partial.
> >
> > Follow-up: Which statuses did you observe, and what do 1 and 2 separate?

> [!question] L6: Predict the output. `list-instances.sh naive` reads a row `db-1<TAB><TAB>us-central1-b` with `IFS=<tab> read -r name ip zone`. What is printed, and why?
>
> > [!success]- Answer
> > It prints `db-1 us-central1-b ` with a trailing space: `ip` is `us-central1-b` and `zone` is empty.
> > A tab in `IFS` is IFS white space, and consecutive IFS white space characters count as one delimiter (POSIX.1-2024 XCU 2.6.5).
> > The fix is a sentinel from `natIP.basename(undefined=-)` or `awk -F` with a literal tab.
> >
> > Follow-up: Would setting `IFS=,` with `csv` output avoid this, and what breaks it?

> [!question] L6: Debug this script, which is meant to delete every VM in the project.
>
> ```sh
> #!/bin/bash
> set -e
> export PROJECT=$(gcloud config get-value project)
> for vm in $(gcloud compute instances list --project=$PROJECT --format=value\(name\)); do
>   gcloud compute instances delete $vm </dev/null
> done
> ```
>
> > [!success]- Answer
> > `export PROJECT=$(...)` returns the status of `export`, so a failing `gcloud` does not trip `set -e`.
> > An unset project makes `PROJECT` empty (stdout is empty, status 0), so validate it before listing or deleting instances.
> > `$PROJECT`, the `$(...)` list and `$vm` are unquoted, so names are split and globbed.
> > EOF allows the delete's confirmation default to decide whether it proceeds, so authorize the operation in the script before invoking it.
> > A failed list can produce an empty loop with status 0 or leave partial output that drives deletions.
> > Fix: assign then export, capture the list with `|| exit`, quote, validate against an allow-list, and pass `--quiet` on purpose.
> >
> > Follow-up: Which of these does `set -u` or `set -o pipefail` catch, and which does it not?

> [!question] L6: Why does `gcloud ... | head -1` not die with status 141?
>
> > [!success]- Answer
> > Python ignores `SIGPIPE`, so a write to a closed pipe raises an `EPIPE` error instead of killing the process.
> > `gcloud_main.py` catches `IOError` with `errno.EPIPE` and redirects stdout to `/dev/null`, with a comment explaining it avoids the "Exception ignored" message.
> > Measured: `PIPESTATUS` was `0 0` and stderr was empty.
> > A closed reader can therefore coexist with a successful producer status.
> >
> > Follow-up: What does that mean for `set -o pipefail` as a guard against a failed first stage?

> [!question] L6: You need to run the same gcloud command in 200 projects fast. What do you do?
>
> > [!success]- Answer
> > Google documents parallel CLI execution as unsupported, and each launch took about 0.35 s in these measurements.
> > Use a single `list` command with `--filter` and `--flatten` where the API allows it.
> > For fan-out, use the API or a client library with bounded concurrency and record the result for each project.
> >
> > Follow-up: How would you bound concurrency and make partial success safe to resume?

> [!question] L7+: Design the wrapper library a team shares for all gcloud scripts. What does it enforce, and what does it refuse?
>
> > [!success]- Answer
> > It sets `CLOUDSDK_CONFIG` to a fresh `mktemp -d`, `CLOUDSDK_CORE_DISABLE_PROMPTS=1` and a pinned `CLOUDSDK_CORE_PROJECT`, authenticates by impersonation or federation, and removes the directory in a trap.
> > It offers `capture` (status-checked, stdout only), `retry` that never retries status 2, and a typed `value()` reader with sentinels.
> > It refuses `gcloud config set`, `configurations create` and `activate-service-account` against shared state, refuses delete verbs without an allow-list and an explicit `--quiet`, and forbids stderr parsing.
> > It is tested against a stub of the measured output shapes in CI and against a sandbox project nightly.
> >
> > Follow-up: How do you notice that a new SDK release changed a shape the stub still replays?

> [!question] L7+: A deploy script that worked for a year now fails on `gcloud` start in a new base image. What do you check?
>
> > [!success]- Answer
> > The interpreter first: the launcher uses `CLOUDSDK_PYTHON`, else a bundled Python, else the first acceptable `python3.x` on `PATH`, and a base image that changes the system Python can move it out of the supported range (`gcloud topic startup` says 3.10 to 3.15, and the launcher's own check says 3.9 to 3.14, as of 2026-11).
> > Then `PYTHONHOME` (the launcher unsets it), a `VIRTUAL_ENV` that changes `-S` handling, a read-only `$HOME` that needs `CLOUDSDK_CONFIG`, and the gcloud version via `gcloud version`.
> > Pin the SDK and the Python in the image.
> >
> > Follow-up: Why does a virtualenv in `VIRTUAL_ENV` change how gcloud starts?

> [!question] L7+: When is it right to use `--impersonate-service-account` rather than activating a key, and what does it cost?
>
> > [!success]- Answer
> > Almost always for CI: no key file exists to leak, the grant is auditable, and it is per command or per environment.
> > The cost includes token creation on refresh and permissions to mint the token, typically granted through `roles/iam.serviceAccountTokenCreator` on the target or at each hop in a delegation chain.
> > Use a key only where federation and impersonation are impossible, and then scope, rotate and delete it.
> >
> > Follow-up: How does `--access-token-file` fit, and what is its failure mode?

## Related

Prerequisites: [[AWS-CLI-Scripting]]

Next: [[cloud-init-and-User-Data]]

See also: [[17-Cloud-AI-Engineering/README|Cloud AI Engineering]], [[kubectl-and-jq]], [[Untrusted-Input-in-CI]], [[GitHub-Actions-Shells-and-Flags]], [[Entrypoint-Script-Patterns]], [[Waiting-for-Dependencies]], [[Field-Splitting-and-IFS]], [[The-read-Builtin]], [[Command-Substitution]], [[errexit-Semantics-and-Exceptions]], [[Pipelines-and-And-Or-Lists]], [[Exit-Code-Contracts]], [[Configuration-Precedence]], [[Retries-Backoff-and-Jitter]]

## Further reading

- See Google's scripting guide for output contracts, prompt suppression and parallel execution. [Scripting gcloud CLI commands](https://cloud.google.com/sdk/docs/scripting-gcloud)
- See the properties guide for the configuration and environment lookup rules. [gcloud CLI properties](https://cloud.google.com/sdk/docs/properties)
- See the authorization guide for credentials, impersonation and their overrides. [gcloud CLI authorization](https://cloud.google.com/sdk/docs/authorizing)
- See POSIX.1-2024 XCU 2.6.5 for field splitting, 2.9.1.3 for simple-command status, 2.9.2 for pipelines and `pipefail`, and 2.14.3 for pathname expansion. [Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html)
- `gcloud topic formats`, `filters`, `projections`, `escaping`, `configurations`, `startup` and `command-conventions` (shipped in the SDK you run) - the authoritative per-release grammar for output shaping and the stdout, stderr and exit-status contract.
- `lib/surface/config/get.py`, `lib/googlecloudsdk/core/console/console_io.py`, `lib/googlecloudsdk/core/properties/types.py` and `bin/gcloud` implement the property lookup, diagnostics, prompt defaults and launcher described above. [SDK 594.0.1 archive](https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-594.0.1-darwin-arm.tar.gz)
