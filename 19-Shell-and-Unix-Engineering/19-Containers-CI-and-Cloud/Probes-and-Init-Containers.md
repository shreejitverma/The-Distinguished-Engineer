---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/kubelet/prober/worker.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/kubelet/prober/probe_result.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/kubelet/prober/prober.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/kubelet/prober/prober_manager.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/probe/exec/exec.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/probe/http/http.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/probe/tcp/tcp.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/probe/grpc/grpc.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/probe/dialer_others.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/apis/core/v1/defaults.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/kubelet/container/helpers.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/third_party/forked/golang/expansion/expand.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/kubelet/kuberuntime/kuberuntime_container.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/kubelet/kuberuntime/kuberuntime_manager.go"
  - "https://raw.githubusercontent.com/kubernetes/api/master/core/v1/types.go"
  - "https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/concepts/workloads/pods/probes.md"
  - "https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes.md"
  - "https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/concepts/workloads/pods/init-containers.md"
  - "https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/concepts/workloads/pods/sidecar-containers.md"
  - "https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/concepts/workloads/pods/pod-lifecycle.md"
  - "https://api.github.com/repos/kubernetes/kubernetes/issues/26895"
  - "https://api.github.com/repos/kubernetes/kubernetes/issues/82440"
  - "https://api.github.com/repos/kubernetes/kubernetes/issues/89898"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mv.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://magicant.github.io/yash/doc/expand.html"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/probe/http/request.go"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://api.github.com/repos/kubernetes/kubernetes/releases"
  - "https://github.com/kubernetes/kubernetes/releases/tag/v1.37.3"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/v1.37.3/pkg/kubelet/prober/worker.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/kubelet/kubelet.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/kubelet/prober/results/results_manager.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/pkg/kubelet/status/generate.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/cri-client/pkg/remote_runtime.go"
  - "https://raw.githubusercontent.com/containerd/containerd/main/internal/cri/server/container_execsync.go"
  - "https://raw.githubusercontent.com/opencontainers/runc/main/libcontainer/setns_init_linux.go"
  - "https://github.com/containerd/containerd/issues/8972"
  - "https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/"
  - "https://kubernetes.io/docs/concepts/containers/container-lifecycle-hooks/"
  - "https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/"
  - "https://kubernetes.io/docs/concepts/security/pod-security-standards/"
  - "https://kubernetes.io/docs/reference/command-line-tools-reference/feature-gates/"
  - "https://kubernetes.io/docs/reference/kubectl/generated/kubectl_logs/"
  - "https://kubernetes.io/docs/reference/kubectl/generated/kubectl_describe/"
  - "https://man7.org/linux/man-pages/man2/fsync.2.html"
---

# Probes and Init Containers

> [!summary] Claim
> The kubelet uses serial probes to decide when a container can start serving, stay in service, or be killed, and uses ordered init containers to prepare the Pod before the app starts.

## TL;DR

- Mechanism: the kubelet runs one worker per probe, ticks it every `periodSeconds`, reduces each result to Success or Failure, and commits a state change only after `failureThreshold` or `successThreshold` consecutive results (kubernetes master `pkg/kubelet/prober/probe_result.go`, `recordResult`).
- Rule: liveness answers "will a restart help", readiness answers "can this Pod serve right now", startup answers "has it finished booting"; never let liveness depend on anything outside the container, and make every init step safe to run twice.
- Trap: an `exec` probe `command` is an argv that the kubelet first rewrites for `$(VAR)` references and then execs with no shell, so `|`, `&&`, `$$` and `$(cmd)` do not mean what a shell script author expects.
- Portability fact: the shell inside the image is whatever the image ships (BusyBox ash in `busybox` images), and the Kubernetes docs one-liner `for i in {1..100}` needs brace ranges that POSIX does not define and that dash, BusyBox ash and mksh do not perform.
- When not to use it: do not use an exec probe where an `httpGet`, `tcpSocket` or `grpc` probe works, do not use a liveness probe for a process that already exits when it is broken, and do not use an init container to wait for a dependency that the app must tolerate losing anyway.

## Mental model

```mermaid
flowchart LR
  spec["Pod spec<br/>probe fields"] --> mgr["prober manager<br/>one worker per probe"]
  mgr --> tick["worker tick<br/>every periodSeconds"]
  tick --> gate{"doProbe gates<br/>running, delay, started"}
  gate -->|exec| cri["CRI exec in container<br/>argv, no shell, timeout"]
  gate -->|httpGet tcpSocket grpc| net["kubelet dials the Pod IP<br/>from the node"]
  cri --> raw["Success, Failure<br/>or error (discarded)"]
  net --> raw
  raw --> run["consecutive-run counter<br/>against the thresholds"]
  run --> store["results managers<br/>startup, liveness, readiness"]
  store --> sync["SyncPod and status<br/>kill and restart, Ready, Started"]
  sync --> eps["EndpointSlice controller<br/>updates endpoint conditions"]
```

A Pod spec with probes makes the prober manager start one worker per container and probe type, and each worker wakes every `periodSeconds` and passes through the `doProbe` gates (container running, `initialDelaySeconds` elapsed, startup finished).
The probe then runs through the handler for its mechanism: `exec` goes through the container runtime into the container, while the other three are issued by the kubelet itself from the node against the Pod IP.
The raw outcome is Success, Failure, or an error that the worker throws away, and the survivors feed a counter that only commits a new state after a threshold of consecutive identical results.
The committed state lands in one of three results managers, and the kubelet sync loop uses change notifications to schedule a Pod sync and update container `Ready` and `Started` status.
The EndpointSlice controller uses the resulting Pod condition to update Service endpoints.
The kubelet starts regular init containers in spec order, requiring each to finish successfully before it advances, and runs probe workers for app containers and restartable init containers.
Each retry of a regular init container starts a fresh process with access to any changes the previous attempt made to shared volumes.

## How it works

Implementation references use the Kubernetes master snapshot reviewed in November 2026 and the reference pages in `sources`.
The latest patch at that review was v1.37.3, published 2026-11-25 (as of 2026-11).

### Workers and ticks

`SyncPod` in `pkg/kubelet/prober/prober_manager.go` walks `spec.containers` and the restartable init containers, and for each of `startup`, `readiness`, `liveness` that has a probe it creates a `worker` keyed by pod UID, container name and probe type, then runs it in its own goroutine (kubernetes master `prober_manager.go`, `SyncPod`).
Regular (non-restartable) init containers are skipped in that loop, which is the code-level reason they cannot be probed.
`worker.run` sleeps a random time in `[0, periodSeconds)` if the kubelet started less than one period ago, so that a kubelet restart does not make every probe fire in the same second (kubernetes master `worker.go`, `run`, the block commented "Jitter after kubelet restart").
It then loops: `doProbe`, wait for the next tick, repeat.
For a started container without a cached readiness success, `UpdatePodStatus` tries to send the readiness worker a non-blocking manual trigger (`prober_manager.go`, `UpdatePodStatus`, `manualTriggerCh`).

Each worker executes one probe at a time, and an execution that spans a tick can delay the next probe.
A readiness probe can also run sooner via the manual trigger, which resets the ticker (`worker.go`, `run`).

### The gates in `doProbe`

`doProbe` (kubernetes master `worker.go`) decides, in order:

1. If the Pod phase is `Failed` or `Succeeded`, the worker exits.
2. If the container has no ID yet, wait.
3. If the container ID differs from the last one seen, drop the old result, store the worker's initial value (readiness `Failure`, liveness `Success`, startup `Unknown`, set in `newWorker`) and clear `onHold`; with the `ChangeContainerStatusOnKubeletRestart` gate off, a container that survived a kubelet restart is not reset to that initial value (`worker.go`, `doProbe`; `prober_manager.go`, `canInheritProbeState`).
4. If `onHold`, do nothing until a new container ID shows up.
5. If the container is not running, record `Failure` for the old ID and stop probing only when the container will not be restarted.
6. If the Pod has a deletion timestamp and this is a liveness or startup worker, store `Success` and stop, so that graceful shutdown is not interrupted by a restart.
7. If less than `initialDelaySeconds` has passed since `State.Running.StartedAt`, skip.
8. Skip startup work once `Started` is true for this container instance, and skip readiness and liveness work until `Started` is true.
9. Otherwise run the probe, feed the result to `recordResult`, and publish only if the threshold was met.

Step 8 is how "liveness and readiness do not run until startup succeeds" is implemented: `Started` comes from `isContainerStarted`, which is false while a startup worker exists and has no `Success` (`prober_manager.go`, `isContainerStarted`).
Step 7 compares `time.Since(c.State.Running.StartedAt.Time)` with `InitialDelaySeconds` before the `Started` gate (`worker.go`, `doProbe`, including in v1.37.3).
A startup that outlasts the delay can therefore allow a liveness or readiness probe at the next opportunity, even though `probes.md` describes the delay as beginning after startup succeeds.

An error from the prober is not a Failure: `prober.probe` returns `results.Failure, err` and `doProbe` answers "Prober error, throw away the result" and returns without touching the counter.
Errors arise from a bad named port, a missing handler, or a runtime failure to launch an exec command (`prober.go`, `runProbe`; `exec.go`).
`runProbeWithRetries` allows three attempts total within one probe cycle, and a Success or Failure without an error ends the loop (`prober.go`, `maxProbeRetries`).
An exhausted probe error leaves the previous status and run count intact, and kubelet logs and Warning events with reason `Unhealthy` record the error (`prober.go`, `probe`; `worker.go`, `doProbe`).
In the lab, `FEFF` reaches a failure threshold of 3 on the fourth step because the error leaves the first failure in the run.

### The result algebra

`recordResult` (kubernetes master `probe_result.go`) keeps `lastResult` and `resultRun`.
In v1.37.3 the same threshold logic lives directly in `worker.go` (as of 2026-11).
An identical result increments the run, a different one resets it to 1.
It returns "commit" only if the result is Failure with `resultRun >= failureThreshold` or Success with `resultRun >= successThreshold`; otherwise the published state is left alone.
The lab's `probe-sim.sh` is a port of exactly this plus the hold rule, so every transition line in the worked example below is reproducible.

After a commit, `doProbe` puts the worker `onHold` when the probe is a liveness probe that just committed Failure, or when it is any startup probe (success included), and clears the run (`worker.go`, last block of `doProbe`).
The comment explains why: probing a container that is being killed risks corrupting runtime state (issue 21751 in the comment) and extra probes after the threshold were wasteful (issue 117153).
Readiness never holds, which is what lets a Pod go unready and ready again without a restart.

The results cache is keyed by container ID and emits an update when a value is first stored or changes (`results/results_manager.go`, `Set`).
`syncLoopIteration` consumes these updates, applies readiness and startup changes to container status, and requests a Pod sync when liveness changes to `Failure` or when readiness or startup changes (`kubelet.go`, `handleProbeSync`).
During that reconciliation `computePodActions` reads the cache for the current container ID and acts on a liveness or startup `Failure` (`kuberuntime_manager.go`).
A configured startup probe with a missing result keeps the startup gate closed while the container continues to run.
When a container has no startup probe, a running container can be marked `Started`, and `UpdatePodStatus` treats a started, running container without a readiness probe as ready (`prober_manager.go`).

Container readiness feeds `ContainersReady`, and any configured `readinessGates` must also be `True` for the Pod's `Ready` condition (`status/generate.go`, `GeneratePodReadyCondition`).
The EndpointSlice `serving` condition reflects the Pod's `Ready` condition, and endpoint `ready` normally requires `serving` and an unset Pod deletion timestamp.
`publishNotReadyAddresses: true` makes endpoint `ready` true regardless of the Pod's readiness, which matters for Services used for discovery (Kubernetes "EndpointSlices", "Conditions").
Status and EndpointSlice propagation take time, and a readiness transition by itself leaves existing connections in the application's hands.

### The four handlers

`exec`:
The kubelet passes the argv and `timeoutSeconds` to the CRI `ExecSync` request (`prober.go`, `newExecInContainer`; `remote_runtime.go`, `ExecSync`).
The CRI client allows extra time on the RPC for runtime cleanup, so the command timeout and the time to receive a probe result can differ.
Exit status 0 is Success, any other exit status is Failure, and `remote.ErrCommandTimedOut` is Failure; stdout and stderr share one writer capped at 10 KiB, and that text becomes the event message of a failure (`pkg/probe/exec/exec.go`).
`ExecAction` specifies direct argv execution without a shell and documents `/` as the working directory (k8s.io/api `core/v1/types.go`).
Containerd's `execInternal` retains `Cwd` from the OCI process spec when replacing the argv, so use absolute paths when the working directory matters (`container_execsync.go`).
Before the exec, `ExpandContainerCommandOnlyStatic` rewrites `$(VAR)` references from the container's static `env` only: `v1EnvVarsToMap` copies each entry's `value`, so a `$(NAME)` naming a `valueFrom` entry becomes the empty string rather than the secret or downward API value, and an unbound `$(MISSING)` is left as the literal text (`pkg/kubelet/container/helpers.go`; `expand.go`, `MappingFuncFor`).
The expansion grammar is the one in `third_party/forked/golang/expansion/expand.go`: `$$` becomes `$`, `$(NAME)` is replaced when `NAME` is bound, and every other `$` sequence, including `$NAME` and `${NAME}`, passes through untouched for the container's shell to see.
Issue 26895 documents ignored exec timeouts in 2016, and `ExecProbeTimeout` has been stable and enabled by default since v1.20 (as of 2026-11).
The native gRPC probe has its own deadline and the docs separately describe `ExecProbeTimeout` for an exec probe that runs `grpc-health-probe`.

`httpGet`:
A GET to the Pod IP (or `host`), with `User-Agent: kube-probe/<major>.<minor>` of the kubelet version and `Accept: */*` unless overridden (`pkg/probe/http/request.go`, `newProbeRequest`, `userAgent`), no keep-alive, no proxy, and TLS verification off (`http.go`, `NewWithTLSConfig`; `probes.md`).
For virtual hosting set `Host` in `httpHeaders`, which preserves the Pod IP as the dial target (`request.go`; `probes.md`).
HTTP uses HTTP/1.1 by default and `protocol: HTTP2` selects cleartext HTTP/2 behind `H2CContainerProbe`, alpha and disabled by default in v1.37 (as of 2026-11).
Status `>= 200` and `< 300` is Success, `>= 300` and `< 400` is a Warning that counts as Success and emits a `ProbeWarning` event, anything else is Failure with the message `HTTP probe failed with statuscode: N` (`http.go`, `DoHTTPProbe`).
The kubelet caps its body read at 10 KiB, which can close the connection before the server finishes writing and show up as `connection reset by peer` in application logs (`probes.md`).
HTTP transport errors from `client.Do` count as Failure, while a body read error other than the size cap returns an error that the worker discards (`DoHTTPProbe`).
The redirect policy is `RedirectChecker(false)`: a redirect to a different hostname returns the 3xx response itself (so Warning, so Success), and `len(via) >= 10` returns an error, which `DoHTTPProbe` maps to Failure.

`tcpSocket`:
`DoTCPProbe` dials `host:port` with a deadline and closes the connection immediately; a completed handshake is Success, whatever the application does afterwards (`tcp.go`).
The dial happens from the node and defaults to the Pod IP, so a `host` override uses the node's DNS and routing (`prober.go`, `runProbe`; `probes.md`).

`grpc`:
The kubelet calls `grpc.health.v1.Health/Check` on the Pod IP and a numeric port under `context.WithTimeout(timeoutSeconds)`, and only `SERVING` counts as Success (`grpc.go`).
The `service` field selects the health service name in the request, so a server can expose distinct readiness and liveness answers on the same port (`configure-liveness-readiness-startup-probes.md`).
Native gRPC probes have been stable since v1.27, with plaintext by default and `mode: TLS` behind the alpha `GRPCContainerProbeTLS` gate in v1.37 (as of 2026-11).
TLS mode uses `InsecureSkipVerify` (`grpc.go`).

All three network handlers dial through `ProbeDialer`, which sets `SO_LINGER` with `l_onoff=1, l_linger=1` so probe sockets do not pile up in `TIME_WAIT` for the OS default of 60 seconds; the comment ties this to issue 89898, where readiness probes failed with `request canceled while waiting for connection (Client.Timeout exceeded while awaiting headers)` in a cluster with many short-lived pods (issue opened 2020-04-06) (`pkg/probe/dialer_others.go`).

### What a liveness failure does

`computePodActions` marks the container for kill with reason `LivenessProbe` or `StartupProbe`, and appends it to `ContainersToStart` only if the restart policy allows (`kuberuntime_manager.go`, `computePodActions`).
With `ContainerRestartRules` enabled, the container-level policy can override the Pod policy for this decision, and exit-code rules apply after an exit status is available.
`setTerminationGracePeriod` chooses the grace period: a pod deletion grace first, then the probe-level `terminationGracePeriodSeconds` for that reason if set, otherwise the pod-level value (default 30 s per `probes.md`); a `preStop` hook spends part of that budget, and a result below `minimumGracePeriodInSeconds = 2` is raised to 2 seconds (`kuberuntime_container.go`, `setTerminationGracePeriod`, `killContainer`).
Probe-level grace is available for startup and liveness, with a field minimum of 1 s and a separate runtime minimum of 2 s in this path (`probes.md`; `killContainer`).
`killContainer` emits the `Killing` event, runs `preStop` when time is available, subtracts the time spent, and passes the remainder with the minimum applied to CRI `StopContainer`.
Lifecycle hooks run before the runtime sends the stop signal, usually SIGTERM, so a slow hook leaves the application less time to drain (Kubernetes "Container Lifecycle Hooks").
The container then restarts under the exponential backoff described in the docs: 10 s, 20 s, 40 s and so on, capped at 300 s, reset after 10 minutes of healthy running (`pod-lifecycle.md`, as of 2026-11; the feature gates `ReduceDefaultCrashLoopBackOffDecay` and `KubeletCrashLoopBackOffMax` change those numbers).

### Timing algebra

On uninterrupted periodic ticks spaced `periodSeconds` apart, the last of `failureThreshold` failing checks starts `(failureThreshold - 1) * periodSeconds` after the first starts.
At the defaults the nominal spacing is 20 s, followed by the final check's runtime, which can be about 1 s when it times out.
An outage between ticks also waits for the first failing check, and slow probes or discarded errors can increase the time to a committed failure.
The threshold update wakes the kubelet sync loop and queues work for the Pod, so time to `StopContainer` still depends on sync dispatch, runtime work, and any `preStop` hook (`kubelet.go`, `syncLoopIteration`, `handleProbeSync`, `HandlePodSyncs`).
Adding a full default 30 s termination grace to the nominal probe spacing yields 50 s as a configuration illustration for a process that ignores the stop signal.
The docs size a startup window with `failureThreshold * periodSeconds`, for example `30 * 10 = 300` seconds, and first probe scheduling and handler duration determine the actual threshold time (`configure-liveness-readiness-startup-probes.md`; `worker.go`).
With `successThreshold: 2` and `periodSeconds: 10`, a second readiness success is nominally 10 s after the first on periodic ticks, and a manual trigger can advance it.
The Service observes recovery after the separate Pod status and EndpointSlice updates.

### Init containers

The sync loop calls `computeInitContainerActions` (`kuberuntime_container.go`), which iterates the init containers in reverse to find the last one that has a status, because completed init containers may already be garbage-collected, and starts the next one in spec order only after the previous one exited with status 0.
If a regular init container exited non-zero and the restart policy forbids restarting, the code sets `KillPod` and returns "not initialized"; otherwise it queues a restart, and the kubelet applies back-off to those restarts like any other container.
At Pod level, `Always` and `OnFailure` retry failures from regular init containers, and `Never` makes an init failure terminal (`init-containers.md`, "Detailed behavior").
With `ContainerRestartRules` enabled, an explicit container policy and exit-code rules can override the Pod policy (`computeInitContainerActions`; `pod-lifecycle.md`, "Individual container restart policy and rules").
The local `podHasInitialized` in that function is true as soon as any regular container of the current sandbox is active (`kubecontainer.HasAnyActiveRegularContainerStarted`), which stops a garbage-collected init container from being re-run on a Pod whose app is already up.
The Pod condition `Initialized` becomes `True` when every regular init container has completed and every restartable init container has started, which can happen before any app container runs (`status/generate.go`, `GeneratePodInitializedCondition`).
`kubectl get pods` can show `Init:N/M`, while `kubectl describe pod POD` shows events and init container state, including the exit code and restart count.
Use `kubectl logs POD -c INIT --previous` to read a previous failed attempt while its logs are still available (Kubernetes `kubectl logs` reference).
Re-execution still happens when the Pod infrastructure container is restarted (the first restart reason the docs list), and the docs say init containers "can be restarted, retried, or re-executed", so init code has to be idempotent; they name `emptyDir` writes explicitly.
For a Pod with only regular init containers, each resource's effective container request is `max(largest init request, sum of app requests)` and scheduling uses it for the Pod's lifetime (`init-containers.md`, "Resource requests and limits").
Pod-level requests for supported resources, if supplied, replace that aggregate before adding Pod overhead (Kubernetes "Resource Management for Pods and Containers").
`activeDeadlineSeconds` bounds init containers too, but it also kills a healthy running Pod, so the docs recommend it only for Jobs.

### Restartable init containers (sidecars)

An init container with `restartPolicy: Always` gets probe workers (`SyncPod` keeps restartable ones), and the kubelet starts the next init container only after this one is `Started`, meaning running with no startup probe, or its startup probe succeeded (`sidecar-containers.md`; `computeInitContainerActions`, the `Running` branch).
When a sidecar reaches its startup or liveness failure threshold, the kubelet restarts that container.
The sidecar's readiness contributes to Pod readiness and `Started` controls init ordering (`sidecar-containers.md`; `computeInitContainerActions`).
Once the app has started, a sidecar restart can make the Pod unready while `Initialized` stays `True` (`status/generate.go`).
Each init step's resource request includes preceding sidecars that are still running, and each steady-state request sums the app containers and all sidecars.
For each resource take the maximum of the init steps and the steady state, so moving a sidecar with a 100 MiB request before a regular init container with a 500 MiB request raises that init phase's memory request to 600 MiB (`sidecar-containers.md`, "Resource requests and limits").
When a Pod shuts down, the kubelet stops the app containers before the sidecars, then stops the sidecars in reverse spec order within the shutdown grace.
A native sidecar allows a Job to complete when its main containers finish (`sidecar-containers.md`, "Jobs with sidecar containers").
Native sidecars have been enabled by default since v1.29 and stable since v1.33 (as of 2026-11).

### The shell layer

Three places put a shell, or a shell-shaped assumption, around these mechanisms.

1. The argv.
   `["cat", "/tmp/healthy"]` runs `cat` with an argument, and `["test -f /tmp/healthy"]` asks the runtime to launch a program named by the entire string.
   For containerd with runc, a missing binary is a launch error from `exec.LookPath` that `ExecSync` returns as an RPC error, which the kubelet reports as an errored probe (runc `setns_init_linux.go`, containerd `container_execsync.go` and issue 8972, Kubernetes `remote_runtime.go` and `exec.go`).
   If a running POSIX shell cannot find a command, it returns status 127, which the CRI client handles as a normal nonzero command exit (POSIX.1-2024 XCU 2.8.2, `remote_runtime.go`).
   Supply separate argv words for an executable and its arguments, or use `["sh", "-c", "..."]` when the image includes a shell and the check needs shell syntax.
2. The script's status.
   The exit status of a script is that of the last command it ran (POSIX.1-2024 `sh`, EXIT STATUS, which defers to `exit` with no operand), so a probe script that ends in `echo checked` always passes; end with the check, or test it with `if` and `exit 1` explicitly.
3. The init script.
   Write to a temp file in the destination directory and publish it with `mv -f` after the write succeeds, so a reader opening the destination sees either the previous complete file or the replacement (POSIX.1-2024 `mv` and `rename()`).
   The lab's `init-render.sh` uses a fixed temp name so a leftover from a killed run is overwritten rather than accumulated.
   The fixed name assumes a private directory and one writer, and a different filesystem can make `mv` fall back to copying (POSIX.1-2024 `mv`).
   On Linux, persisting a replacement across power loss requires syncing the file contents and then syncing the directory entry after the rename (`fsync(2)`).

## Numbers and limits

| Quantity | Value | Source (as of 2026-11) |
| --- | --- | --- |
| `timeoutSeconds` default, minimum | 1 s, 1 s | `SetDefaults_Probe` in `pkg/apis/core/v1/defaults.go`; `probes.md` |
| `periodSeconds` default, minimum | 10 s, 1 s | same |
| `successThreshold` default, minimum | 1, 1 (liveness and startup require 1) | same; `probes.md` |
| `failureThreshold` default, minimum | 3, 1 | same |
| `initialDelaySeconds` default, minimum | 0 s, 0 s | `probes.md` |
| Exec probe output kept | 10 KiB (`10 * 1 << 10` = 10240 bytes) | `pkg/probe/exec/exec.go`, `maxReadLength` |
| HTTP probe body read | 10 KiB (10240 bytes) | `pkg/probe/http/http.go`, `maxRespBodyLength` |
| Attempts per probe cycle | up to 3 when the handler returns errors | `pkg/kubelet/prober/prober.go`, `maxProbeRetries` |
| HTTP redirect cap | error at `len(via) >= 10`; the docs say 11 or more | `http.go`, `RedirectChecker`; `probes.md` |
| Probe socket linger | 1 s | `pkg/probe/dialer_others.go`, `ProbeDialer` |
| Minimum kill grace | 2 s | `kuberuntime_manager.go`, `minimumGracePeriodInSeconds` |
| Default pod grace period | 30 s | `probes.md` |
| Restart backoff | 10 s doubling to 300 s; reset after 10 min of running | `pod-lifecycle.md` |
| Nominal spacing from first to last failed check at defaults | 20 s plus final check duration to reach threshold | `recordResult`, `worker.go`, default probe parameters |
| Startup budget at `failureThreshold: 30`, `periodSeconds: 10` | 300 s | `configure-liveness-readiness-startup-probes.md` |
| Lab model and shell checks | 28 tests in `probes.bats`, including 8 for `probe-sim.sh` | 28 passed in one macOS run with `LAB_SHELL=bash` (bash 5.3.15) |

No latency or CPU figure for exec probes is given here because none was measured; issue 82440 ("High system load/CPU utilization with trivial liveness and readiness exec probes", opened 2019-09-06, open as of 2026-11) reports the effect and the docs caution that exec probes fork processes on each run.

## Portability

Probes are Kubernetes behavior and do not vary by shell; the portability surface is the shell in the image that runs the probe command and the init script.

| Shell or tool | `for i in {1..3}` iterations | Not-found status for an argv word | Status of a signal-killed command |
| --- | --- | --- | --- |
| POSIX sh | not defined: XCU 2.6 lists no brace expansion | 127 (XCU 2.8.2) | greater than 128, may exceed 255 (XCU 2.8.2) |
| macOS bash 3.2.57 | 3, measured here (`/bin/bash`) | 127 per XCU 2.8.2; lab asserts | 128+N (shell matrix) |
| bash 5.3.15 | 3, confirmed by the lab | same | 143 for `SIGTERM`, confirmed by the lab |
| zsh 5.9.2 native | 3, measured here | same | 128+N (shell matrix) |
| zsh `--emulate sh` | 1, measured here (literal `{1..3}`) | same | same |
| dash | 1, measured here and in the Debian and Alpine images (`i` is the literal `{1..3}`) | same | 128+N (shell matrix) |
| ksh93 | 3, measured on ksh93u+ 2012-08-01 here and on ksh93u+m 1.0.10 in the Debian image | same | 256+N (shell matrix; 271 for `SIGTERM` measured on ksh93u+m) |
| mksh | 1, measured in the Debian and Alpine images; `mksh.1` requires an unquoted comma for brace expansion | same | 128+N (shell matrix) |
| yash | 1, measured on yash 2.58.1 in the Alpine image: the `braceexpand` option is off by default (`set -o`), as the yash docs gate brace expansion on it | same | 384+N (shell matrix; 399 for `SIGTERM` measured) |
| posh | 1, measured on posh 0.14.1 in the Debian image | same; also aborts on empty `"$@"` under `set -u` (shell matrix) | 128+N (shell matrix) |
| BusyBox ash | 1, measured on BusyBox 1.37.0 ash in the Debian and Alpine images; `shell/ash.c` leaves braces literal in `argstr` | same | 128+N (shell matrix) |
| awk (gawk, mawk, one true awk, BusyBox awk) | not applicable | not applicable | `kexpand.sh` output identical on every awk the lab finds (test asserts each) |

`exec-probe.sh` captures the shell's status 127 for a missing program, including a command line passed as one argv word.
The brace test in `probes.bats` asserts the first word and iteration count per shell family, and `the shell reports its own SIGTERM status for a signal-killed command` asserts the exact `SIGTERM` status per family.
The signal test prints the shell's `$?` directly because returning that number from a wrapper can truncate values above 255.

## Worked example

The lab ([lab](../labs/19-probes-and-init-containers/)) models the part of the kubelet that is pure logic and proves the shell-side rules.

`probe-sim.sh` processes one simulated attempt per iteration, as shown in this excerpt from the lab file.

```sh
while [ -n "$results" ]; do
  letter=${results%"${results#?}"}
  results=${results#?}
  step=$((step + 1))
  if [ "$held" = yes ]; then
    printf '%d %s held\n' "$step" "$letter"
    continue
  fi
  case $letter in
    S) need=$success_threshold value=success ;;
    F) need=$failure_threshold value=failure ;;
    *)
      # doProbe discards an error before recordResult sees it.
      printf '%d %s discarded\n' "$step" "$letter"
      continue
      ;;
  esac
  if [ "$letter" = "$last" ]; then
    run=$((run + 1))
  else
    last=$letter
    run=1
  fi
  if [ "$run" -lt "$need" ]; then
    printf '%d %s run=%d below-threshold\n' "$step" "$letter" "$run"
    continue
  fi
  published=$value
  last_commit=$step
  printf '%d %s run=%d committed=%s\n' "$step" "$letter" "$run" "$published"
  # A failed liveness probe and any committed startup result stop the worker until a new container appears.
  if { [ "$kind" = liveness ] && [ "$value" = failure ]; } || [ "$kind" = startup ]; then
    held=yes
  fi
done
```

Output for a liveness probe (`success_threshold=1`, `failure_threshold=3`) that sees `SFFFSS`:

```
$ probe-sim.sh liveness 1 3 SFFFSS
kind=liveness success_threshold=1 failure_threshold=3 initial=success
1 S run=1 committed=success
2 F run=1 below-threshold
3 F run=2 below-threshold
4 F run=3 committed=failure
5 S held
6 S held
published=failure held=yes last_commit=4
```

The same model for a readiness probe with `successThreshold: 2` and results `SS` stays failed after one success:

```
$ probe-sim.sh readiness 2 3 SS
kind=readiness success_threshold=2 failure_threshold=3 initial=failure
1 S run=1 below-threshold
2 S run=2 committed=success
published=success held=no last_commit=2
```

An errored attempt between failures leaves the run intact.

```
$ probe-sim.sh liveness 1 3 FEFF
kind=liveness success_threshold=1 failure_threshold=3 initial=success
1 F run=1 below-threshold
2 E discarded
3 F run=2 below-threshold
4 F run=3 committed=failure
published=failure held=yes last_commit=4
```

`kexpand.sh` is an awk port of the kubelet's `$(VAR)` expansion (the lab file is about 50 lines; it reads the container env from `KX_*` variables).
With `KX_FOO=bar` and `KX_EMPTY=` exported, the lab asserts this exact output for the nine arguments `a$(FOO)b`, `echo $$`, `echo $(MISSING)`, `echo $(cat /x)`, `$$(FOO)`, `$FOO ${FOO}`, `cost$`, `x$(FOO` and `a$(EMPTY)b`:

```
<abarb>
<echo $>
<echo $(MISSING)>
<echo $(cat /x)>
<$(FOO)>
<$FOO ${FOO}>
<cost$>
<x$(FOO>
<ab>
```

The second line is the trap: a probe written as `sh -c 'echo $$'` reaches the shell as `echo $`.
A separate test in `probes.bats` runs both forms and checks that the expanded one prints a literal dollar while the original prints a numeric pid.

`exec-probe.sh` executes the supplied argv directly from a shell wrapper and classifies the command status.
The wrapper reports a pasted command line as a missing executable and demonstrates shell status 127.

```
$ exec-probe.sh true
success
$ exec-probe.sh sh -c 'exit 3'
failure status=3
$ exec-probe.sh 'echo a && echo b' 2>/dev/null
failure status=127
```

The example suppresses the shell-specific diagnostic, and `probes.bats` checks the final status line and that the command line was never evaluated as a shell list.

`init-render.sh` writes through a fixed temp name and `mv -f`; the crash mode exits 70 between the two steps.
After a good run, then a crashed update, the directory holds the old config and the unfinished temp (captured output):

```
$ init-render.sh "$d" db 5432
$ init-render.sh "$d" db2 6543 crash; echo "rc=$?"
rc=70
$ ls -A "$d"
.app.conf.tmp
app.conf
$ cat "$d/app.conf"; cat "$d/.app.conf.tmp"
host=db
port=5432
host=db2
port=6543
```

A rerun with the update arguments replaces `app.conf` and removes the temp, and the replacement test checks the new inode.
The brace-range test prints the first word and iteration count.

```
$ bash -c 'n=0; first=; for i in {1..3}; do if [ "$n" -eq 0 ]; then first=$i; fi; n=$((n + 1)); done; echo "$first $n"'
1 3
```

Shells with literal brace ranges yield `{1..3} 1` for the same loop.

## Pitfalls

> [!warning] A liveness probe that checks a dependency
> Trigger: a liveness `exec` or `httpGet` endpoint that calls the database, a cache, or another service.
> Symptom: the dependency blips, every replica fails liveness together, the kubelet restarts all of them, and a partial outage becomes a full one plus a thundering herd on recovery; the Kubernetes docs warn that incorrect liveness probes "can lead to cascading failures" (`probes.md`).
> Fix: liveness checks only what a restart can fix (progress, deadlock); put dependency checks in readiness, and prefer a cheap shared endpoint with a higher `failureThreshold` for liveness, as the docs recommend.
> The lab's `health.sh` shows the split: with the dependency down, `ready` exits 1 and `live` exits 0.

> [!warning] A command line passed as one word
> Trigger: `command: ["test -f /tmp/ready && grep ok /tmp/state"]` or a pipeline pasted into `exec.command`.
> Symptom: containerd with runc reports a launch error in an `Unhealthy` event, and the last probe result stays in effect (`ExecAction` in `core/v1/types.go`; containerd issue 8972).
> Fix: `["sh", "-c", "test -f /tmp/ready && grep -q ok /tmp/state"]`, and make sure the image has that shell; a distroless image has none, so use `httpGet` or `grpc` there.

> [!warning] The kubelet eats `$$` and some `$(...)` before the shell sees them
> Trigger: `["sh", "-c", "kill -0 $$"]`, `echo $(date)`, or `$(HOSTNAME)` in a probe argument.
> Symptom: `$$` becomes `$`; `$(date)` survives only because `date` is not a bound `env` name; a `$(NAME)` that matches a container `env` entry is replaced by the kubelet with the spec's static `value` (empty for a `valueFrom` entry), not the shell's (`expand.go`, `helpers.go`; lab `kexpand.sh`).
> Fix: write `$$$$` when you mean the shell pid, avoid `$(NAME)` spellings that collide with `env` names, or put the logic in a script file in the image and exec that.
> To read a runtime environment value in a shell command, use a double-quoted shell expansion such as `"${NAME}"` so the kubelet leaves the reference for the shell to resolve.

> [!warning] A probe script whose status is the status of its last `echo`
> Trigger: a script that runs the check, then prints a message, or a `set -e` script with the check inside an `||` list.
> Symptom: the probe always passes (the exit status is that of the last command, POSIX.1-2024 `sh`, EXIT STATUS, and `exit`) or `set -e` does not fire because it is ignored for every command of an AND-OR list except the last (POSIX.1-2024 XCU 2.15, `set`, option `-e`), and the failure is lost.
> Fix: `if ! check; then echo "why"; exit 1; fi` and finish with a command whose status you mean; `health.sh` returns each probe function's status directly.

> [!warning] No startup probe on a slow starter
> Trigger: a JVM or model-loading container with liveness defaults (`failureThreshold: 3`, `periodSeconds: 10`) and a 90 s boot.
> Symptom: the third failing check can arrive only 20 s after the first begins, so the kubelet can kill the container long before it finishes booting and repeated restarts can lead to `CrashLoopBackOff` (`worker.go`; `pod-lifecycle.md`).
> Fix: add a startup probe on the same endpoint with `failureThreshold * periodSeconds` above the worst boot time; liveness and readiness then wait for it (the gate in `doProbe`).

> [!warning] A 1-second timeout on a probe that forks
> Trigger: the default `timeoutSeconds: 1` on an `exec` probe that starts an interpreter, or on an HTTP endpoint that touches disk.
> Symptom: intermittent failures under CPU pressure; at scale, node CPU spent on probe forks (issue 82440, open as of 2026-11), and, in old versions or with `ExecProbeTimeout` off, probe processes that outlive their timeout and accumulate (the docs caution that incorrect readiness probes can cause "an ever growing number of processes in the container", `probes.md`).
> Fix: measure the probe's p99 on a loaded node, set `timeoutSeconds` above it, prefer `httpGet` or `grpc`, and keep exec probes to a single cheap builtin-style check.

> [!warning] A probe that cannot run is not a probe that failed
> Trigger: a typo in a named port, a missing handler, or an exec the runtime cannot start.
> Symptom: a Warning `Unhealthy` event reports `probe errored and resulted in unknown state`, and the last committed result stays in effect (`prober.go`, `probe`; `worker.go`, `doProbe`).
> Use `kubectl describe pod POD` or your event feed to distinguish an errored attempt from a failed check.
> `prober_probe_total` counts results that reach `recordResult`, so discarded errors can leave the counter flat, and `prober_probe_duration_seconds` in this implementation records successful and unknown results without errors (`prober_manager.go`; `probe_result.go`).

> [!warning] A redirecting health endpoint reads as healthy
> Trigger: `/healthz` answers `302` to a login page or another host, for example behind an auth proxy or a misrouted ingress rule.
> Symptom: a redirect to another hostname counts as Success with a `ProbeWarning` event, and a same-host redirect can lead to an unrelated 2xx response that also counts as Success (`DoHTTPProbe`; `RedirectChecker`).
> Fix: serve health on a dedicated listener that never redirects, and alert on `ProbeWarning` events.
> The docs and the source disagree on the redirect cap (11 or more versus an error at 10); the source is what runs.

> [!warning] A large response body on an HTTP probe
> Trigger: probing `/` or a JSON status page larger than 10 KiB.
> Symptom: the probe still succeeds on the status line, but the kubelet closes the socket after 10 KiB and the application logs `connection reset by peer` or `broken pipe` (docs caution in `probes.md`).
> Fix: a dedicated endpoint with a body of a few bytes.

> [!warning] Brace ranges in an init container's `sh -c`
> Trigger: pasting the docs loop `for i in {1..100}; do sleep 1; if nslookup myservice; then exit 0; fi; done; exit 1` into an image whose `sh` is BusyBox ash or dash (`init-containers.md` shows it as a shell one-liner).
> Symptom: the loop runs once with `i` equal to the literal `{1..100}`, and one failed lookup makes the init process exit 1, which can lead to `Init:CrashLoopBackOff` under a restart policy that retries it.
> The brace test in `probes.bats` checks the shorter `{1..3}` form with exact output per shell family.
> Fix: `i=0; while [ "$i" -lt 100 ]; do ...; i=$((i + 1)); done` is POSIX; the wait-loop design itself belongs to [[Waiting-for-Dependencies]].

> [!warning] A non-idempotent init container
> Trigger: an init step that appends to a file, runs a migration without a guard, or fails if its output exists.
> Symptom: the Pod restarts the init container after a crash, an OOM kill, or a sandbox recreation, and the second run corrupts or fails on the first run's leftovers; the docs say init containers "can be restarted, retried, or re-executed" and name `emptyDir` writes (`init-containers.md`).
> Fix: write-temp-then-rename for files, `CREATE ... IF NOT EXISTS`-style guards for state, and fixed temp names so debris is overwritten; `init-render.sh` and its crash tests are the pattern.

## Security and robustness

- `httpGet.host` and `tcpSocket.host` can direct a kubelet request away from the Pod IP using the node's network access (`prober.go`).
  Baseline Pod Security Standards allow only an empty or unset probe `host` from v1.34 onward (as of 2026-11).
- `httpGet.httpHeaders` is stored in the Pod spec, which anyone who can read Pods can read; never put a credential there.
  The kubelet does not verify TLS for `scheme: HTTPS` probes, so the check proves liveness, not identity.
- A health endpoint bound to a Pod IP can be reachable from other workloads depending on network policy and routing.
  Return a small health response without version strings, configuration, or secrets.
- An exec probe runs with the container's user and capabilities, so a probe helper that reads files under a world-writable directory inherits those trust problems; read from a directory only the app can write.
- Init containers can use a different image and different volume mounts than app containers, which lets setup tools and secrets stay out of the long-lived image (`init-containers.md`); a privileged init container for `sysctl` or volume ownership is the usual exception, and it should drop the privilege by not being the app container.
- Robustness rule of thumb: every probe must terminate on its own faster than `timeoutSeconds`, hold no lock the application needs, and make no write the application depends on.
- Untrusted input from the environment into init scripts (Service env vars, downward API strings) must be quoted like any shell input; see [[Untrusted-Input-in-CI]] for the injection patterns.

## The principal's view

The decision is how much of the failure handling lives in the platform and how much in the application.
Probes are a platform contract with a lossy, delayed channel: results are quantized to `periodSeconds`, filtered through thresholds, and acted on by a kubelet that may be restarting itself.
That makes them excellent for coarse, local conditions (process responsive, boot finished, sidecar up) and poor for fine-grained dependency health, where the application can retry, back off, and degrade with far better information.

Default posture: a readiness probe on everything that serves traffic and that measures only "can accept a request now"; a startup probe where boot time varies more than the liveness budget; a liveness probe only where a hang is a known failure mode and a restart is a known cure.
Prefer `httpGet`, `grpc` or `tcpSocket` to `exec`, because exec costs a process spawn per tick and drags the image's shell and its quirks into your availability story.
When exec is the only option, ship a statically linked probe binary or a tested script and give it a real test suite, because its exit status is a production control signal.

Init containers are the right tool for one-time, idempotent preparation that needs a different image or privilege (render config, fix ownership, fetch an artifact into an `emptyDir`), and the wrong tool for waiting on a dependency the app must survive losing at runtime, because the dependency can disappear after init finished and the app then has no recovery path.
Native sidecars (restartable init containers) are the right tool when a helper must be up before the app and stay up after it.

Choose a different mechanism when the check needs state across probes (use a metric and an alert), when the decision needs a quorum (use the control plane or an orchestrator operator), or when the shell script grows past a few lines of file and status checks (write it in a compiled language and ship it as a small binary).
Treat the kubelet code read here as the contract for 2026-11 and re-check the gate and threshold paths on a version upgrade, since this area changes release to release (the master `worker.go` already carries kubelet-restart handling behind the `ChangeContainerStatusOnKubeletRestart` gate).

## Interview questions

> [!question] L5: What is the difference between a liveness, a readiness, and a startup probe, and what does the kubelet do on failure for each?
>
> > [!success]- Answer
> > Liveness failure past the threshold makes the kubelet kill the container, and the restart policy decides whether it restarts.
> > Readiness failure sets `Ready` false, and the EndpointSlice controller marks the endpoint unready for normal Service routing while the container keeps running.
> > Startup failure past its threshold is handled like liveness (kill), and while a startup probe has not succeeded, liveness and readiness do not run.
> >
> > Follow-up: Why is it safe for readiness to keep probing after failure when liveness stops?

> [!question] L5: A Pod has `livenessProbe.exec.command: ["test -f /tmp/ok"]`, and its `Unhealthy` event says the probe errored. What happened?
>
> > [!success]- Answer
> > The runtime takes the first argv word as the executable name, so it tries to launch a program named `test -f /tmp/ok`.
> > With containerd and runc, this is a launch error, so the kubelet leaves the failure counter and last result intact.
> > The fix is `["test", "-f", "/tmp/ok"]` or `["sh", "-c", "test -f /tmp/ok"]`.
> >
> > Follow-up: What would you change if the image is distroless?

> [!question] L5: What does it mean that init containers run to completion, and what happens when one fails?
>
> > [!success]- Answer
> > Init containers run one at a time in spec order, each must exit 0 before the next starts, and the app containers start only after the last one.
> > A failed init container is retried with backoff when its effective restart policy permits it, and a terminal init failure causes the Pod to fail.
> > The Pod stays `Pending` with `Initialized` false until they all succeed.
> >
> > Follow-up: Why must init code be idempotent even though it "runs once"?

> [!question] L6: With `KX_FOO=bar`, what does `kexpand.sh 'a$(FOO)b' 'echo $$' 'echo $(cat /x)'` print and why?
>
> > [!success]- Answer
> > It prints `<abarb>`, `<echo $>` and `<echo $(cat /x)>`.
> > The kubelet replaces a bound `$(NAME)`, turns `$$` into one `$`, and leaves `$(cat /x)` alone because `cat /x` is not a bound name, so the shell later runs it as a command substitution.
> > The `$$` case changes the meaning: the shell sees `echo $`, not its pid.
> >
> > Follow-up: How would you pass a literal `$(FOO)` to the shell when `FOO` is also an env var name?

> [!question] L6: Why does a database restart bounce the whole Deployment when liveness uses `command: ["sh","-c","curl -sf http://db:5432/ping | grep -q pong"]` with `periodSeconds: 5` and `failureThreshold: 2`, and what would you change?
>
> > [!success]- Answer
> > The liveness probe depends on the database, so a database outage fails liveness on every replica at once and the kubelet restarts them all.
> > It also spawns a pipeline each tick and depends on `curl` and `grep` being in the image.
> > By default the pipeline status comes from `grep`, while a missing `curl` can still produce a diagnostic on stderr that appears in the probe event.
> > Move the dependency check to a readiness probe, make liveness check local progress, and prefer an `httpGet` against an application endpoint.
> >
> > Follow-up: What do you lose by moving the check to readiness?

> [!question] L6: How would you configure probes for a service that takes 90 seconds to boot and needs prompt recovery from a hang after boot?
>
> > [!success]- Answer
> > Add a startup probe on the health endpoint with `failureThreshold * periodSeconds` above 90 seconds, for example 30 failures at 5 s.
> > Keep liveness at a short, modest budget such as `periodSeconds: 10`, `failureThreshold: 3`, which only starts after startup succeeds.
> > Add readiness so traffic arrives only when the app can serve.
> >
> > Follow-up: Where does `initialDelaySeconds` fit, and does the code or the doc say when it starts counting?

> [!question] L6: Why does `init-render.sh` write to a fixed temp name and then `mv -f`, rather than `printf > app.conf`?
>
> > [!success]- Answer
> > A direct write can expose a truncated config if the container exits mid-write.
> > POSIX `mv` tries the equivalent of `rename()` first, so a successful same-filesystem replacement lets readers open either the previous file or the complete new file.
> > A fixed temp name means a leftover from a killed run is overwritten on the next run instead of piling up in the `emptyDir`.
> >
> > Follow-up: What breaks if the temp file is on a different filesystem than the destination?

> [!question] L7+: Which checks belong in the probe configuration for 2,000 Pods that share one cache cluster?
>
> > [!success]- Answer
> > Liveness checks only local progress (event loop heartbeat) so the cache cannot cause restarts.
> > Readiness checks local readiness and, if the app cannot serve without the cache, the cache connection, but with `failureThreshold` and a degraded-mode answer so that a cache blip does not remove every Pod from every Service at once.
> > The cache's own health belongs to its operator and alerts, not to a probe in 2,000 Pods that would also hammer it.
> >
> > Follow-up: How would you detect that a probe is silently erroring and not running at all?

> [!question] L7+: How do you trace a fleet's readiness flapping after a kubelet upgrade changes probe timing?
>
> > [!success]- Answer
> > Start from the invariants in `worker.go` and `probe_result.go`: serial probes, consecutive-run counting, hold after liveness failure, jitter after kubelet restart, and error results discarded.
> > Compare the probe-result and duration metrics before and after, check for `ProbeWarning` and `Unhealthy` events, and replay the observed result sequences through a threshold model like `probe-sim.sh` to see whether the fleet's configuration crosses thresholds at the new timing.
> > Only then look at runtime latency (CRI exec) and node CPU for the exec probes.
> >
> > Follow-up: Which gate changes how a restarted kubelet treats a container that was Ready before?

> [!question] L7+: When would you replace a shell exec probe with something else, and with what?
>
> > [!success]- Answer
> > Replace it when the image has no shell or the check needs more than a status test, a counter, or a file.
> > Use `httpGet` or `grpc` health on the application itself when the app can answer; use a small static binary as the exec target when it cannot.
> > Keep the shell for init steps that glue files and permissions, where its job is orchestration, not computation.
> >
> > Follow-up: What do you give up by moving the check into the application process?

## Related

Prerequisites: [[kubectl-and-jq]]

Next: [[GitHub-Actions-Shells-and-Flags]]

See also: [[Waiting-for-Dependencies]], [[Entrypoint-Script-Patterns]], [[PID-1-and-Signal-Forwarding]], [[Dockerfile-Shell-and-Exec-Form]], [[tini-and-dumb-init]], [[Untrusted-Input-in-CI]]

Across the vault: [[Health-Check-Engineering-Liveness-Readiness-Startup-and-Cascading-Restarts]].

## Further reading

- kubernetes master `pkg/kubelet/prober/worker.go` and `probe_result.go`: the whole threshold, gate and hold logic in about 500 lines.
- kubernetes master `pkg/kubelet/kubelet.go`, `syncLoopIteration` and `handleProbeSync`, for result notifications and Pod sync dispatch.
- kubernetes master `pkg/probe/exec/exec.go`, `http/http.go`, `tcp/tcp.go`, `grpc/grpc.go`: exactly what counts as Success for each mechanism.
- kubernetes master `pkg/kubelet/kuberuntime/kuberuntime_container.go` (`computeInitContainerActions`, `setTerminationGracePeriod`): init ordering and kill grace.
- k8s.io/api `core/v1/types.go`, `ExecAction`: the normative statement that the exec command is not run in a shell.
- kubernetes master `third_party/forked/golang/expansion/expand.go`: the `$(VAR)` grammar that precedes the shell.
- kubernetes.io "Liveness, Readiness, and Startup Probes" (`probes.md`): fields, defaults, redirect and body-size cautions.
- kubernetes.io "Init Containers" and "Sidecar Containers": ordering, restart reasons, resource rules, native sidecars.
- kubernetes.io "Pod Lifecycle" (`pod-lifecycle.md`): conditions and the restart back-off numbers.
- kubernetes.io "EndpointSlices" and "Container Lifecycle Hooks" for readiness propagation and shutdown grace.
- Kubernetes issues 26895, 82440 and 89898: the exec timeout bug, exec probe CPU cost, and the TIME_WAIT and client-timeout failures behind `ProbeDialer`.
- POSIX.1-2024 XCU 2.8.2 and 2.9, `sh` and `exit`, `mv` and `rename()`: exit statuses 126 and 127, list statuses and the last-command rule, and atomic replacement.
