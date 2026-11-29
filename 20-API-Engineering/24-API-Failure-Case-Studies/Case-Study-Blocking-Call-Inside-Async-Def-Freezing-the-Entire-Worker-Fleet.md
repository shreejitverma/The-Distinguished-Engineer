---
type: case-study
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://docs.litellm.ai/blog/prisma-reconnect-blocking-incident"
  - "https://kubernetes.io/docs/concepts/configuration/liveness-readiness-startup-probes/"
  - "https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/"
  - "https://sre.google/sre-book/addressing-cascading-failures/"
  - "https://docs.python.org/3/library/asyncio-dev.html"
  - "https://fastapi.tiangolo.com/async/"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://man7.org/linux/man-pages/man2/epoll_ctl.2.html"
  - "https://raw.githubusercontent.com/python/cpython/v3.14.0/Lib/asyncio/base_events.py"
  - "https://raw.githubusercontent.com/python/cpython/v3.14.0/Lib/asyncio/tasks.py"
  - "https://raw.githubusercontent.com/python/cpython/v3.14.0/Lib/asyncio/timeouts.py"
  - "https://raw.githubusercontent.com/python/cpython/v3.14.0/Lib/asyncio/threads.py"
  - "https://raw.githubusercontent.com/python/cpython/v3.14.0/Lib/concurrent/futures/thread.py"
  - "https://raw.githubusercontent.com/Kludex/starlette/1.10.0/starlette/routing.py"
  - "https://raw.githubusercontent.com/Kludex/uvicorn/0.54.0/uvicorn/server.py"
  - "https://raw.githubusercontent.com/Kludex/uvicorn/0.54.0/uvicorn/workers.py"
  - "https://raw.githubusercontent.com/benoitc/gunicorn/26.2.0/gunicorn/arbiter.py"
  - "https://raw.githubusercontent.com/benoitc/gunicorn/26.2.0/gunicorn/workers/base.py"
  - "https://docs.astral.sh/ruff/rules/blocking-http-call-in-async-function/"
  - "https://docs.astral.sh/ruff/rules/blocking-open-call-in-async-function/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://requests.readthedocs.io/en/latest/user/quickstart/"
  - "https://github.com/BerriAI/litellm/pull/26225"
  - "https://raw.githubusercontent.com/Kludex/uvicorn-worker/0.4.0/uvicorn_worker/_workers.py"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/v1.34.0/pkg/kubelet/prober/worker.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/v1.34.0/pkg/kubelet/kubelet.go"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
---

# Case Study: How One Synchronous HTTP or File Call Inside an async def Endpoint Froze Event Loops, Tripped Liveness Probes, and Caused a Fleet-Wide Outage

> [!summary] Claim
> An `async def` endpoint that makes one synchronous call (HTTP, file, subprocess, lock) holds the worker's only event-loop thread for the whole call, so the liveness probe served by that same loop times out, the orchestrator kills a pod that was merely busy, and because the cause is a slow shared dependency every worker crosses the same capacity cliff at once and the fleet restarts itself into an outage.

Part of [API Failure Case Studies](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the ASGI server runs every `async def` handler as a task on one thread, so a call that does not `await` stops all other requests, timers, and the `/healthz` handler for its full duration; one worker can start work at most `1 / block_time` times a second (5 requests per second at 200 ms).
- Contract rule: `async def` is a promise to yield, not a guarantee; the framework trusts it (Starlette's `request_response` and FastAPI's `run_endpoint_function` branch only on whether the callable is a coroutine function), and a plain `def` endpoint is the one that gets a thread.
- Trap: the bug is latent while the dependency answers in 20 ms and fires fleet-wide when it slows to 200 ms, because capacity drops tenfold on every worker at the same instant; `asyncio.wait_for` cannot rescue it, and raising the probe timeout only delays the kill.
- Portability: the drafter's matrix run passed the lab on CPython 3.12.13, 3.13.18, 3.14.10, 3.15.2, and a 3.15.0b3 free-threaded build with the GIL off (verification re-ran only 3.14.6); free threading does not help because the loop is still one thread, and Linux `epoll` cannot even register a regular file, so file I/O must go to threads on every platform.
- When not to use the fix: do not offload to a thread when an async client exists; do not widen the thread pool to hide a slow dependency (the queue just moves into the pool); do not make liveness depend on the slow dependency; and do not keep a liveness probe that restarts pods under load without a tolerance longer than the worst expected stall.

## Mental model

```mermaid
flowchart TD
    A["Upstream slows<br/>20 ms to 200 ms"] --> B["async def handler<br/>calls requests.get / open().read()"]
    B --> C["Loop thread blocked<br/>capacity per worker 50 rps to 5 rps"]
    C --> D["Offered load above fleet capacity<br/>backlog grows on every worker"]
    D --> E["GET /healthz queued behind backlog<br/>latency above timeoutSeconds"]
    E --> F["3 consecutive failures<br/>kubelet restarts the container"]
    F --> G["Backlog and in-flight requests lost<br/>load shifts to survivors"]
    G --> D
    F --> H["Restarted pod rejoins<br/>while upstream is still slow"]
    H --> D
```

The upstream slowdown (A) turns a harmless synchronous call (B) into a loop-thread stall (C).
Every worker sees the same slowdown, so the fleet's capacity falls by the same factor everywhere, and once offered load exceeds it (D) each worker's queue grows without bound.
The probe (E) is not special: it is one more request in the same queue, so its latency equals the backlog.
After `failureThreshold` consecutive timeouts the kubelet restarts the container (F), which throws away queued work and moves its share of traffic onto the remaining pods (G), pushing them over the edge sooner.
A restarted pod comes back into a world where the dependency is still slow (H) and the loop closes.

## How it works

### One thread runs every callback

An asyncio loop iteration polls the selector once, moves due timers to the ready queue, then runs every ready handle back to back with `handle._run()` (CPython 3.14.0 `Lib/asyncio/base_events.py`, `BaseEventLoop._run_once`).
Nothing preempts a handle: a callback that does not return keeps the selector unpolled, so no socket is read, no `call_later` timer fires, and no other task advances.
The asyncio developer guide says the same about CPU-bound code: a 1 second computation delays all concurrent tasks and I/O by 1 second, and the fix is an executor (asyncio "Developing with asyncio", Running Blocking Code).
A synchronous HTTP call is the same hazard with the time spent waiting on a socket instead of computing.
The deep loop mechanics, canary tasks, and stack-sampling watchdogs are in [[CPython-Asyncio-Event-Loop-Internals-Selectors-Ready-Queue-and-Timers]] and [[Detecting-Event-Loop-Blocking-Loop-Lag-Monitors-and-Debug-Callbacks]]; this note covers what the stall does to a fleet.

### How a blocking call reaches the loop thread

Starlette decides once, at route construction, where an endpoint runs: `request_response` wraps it as `func if is_async_callable(func) else functools.partial(run_in_threadpool, func)` (starlette 1.10.0 `starlette/routing.py`, `request_response`).
`run_in_threadpool` calls `anyio.to_thread.run_sync` (starlette 1.10.0 `starlette/concurrency.py`, `run_in_threadpool`).
FastAPI repeats the branch: `run_endpoint_function` awaits `dependant.call(**values)` when `is_coroutine` is true and otherwise awaits `run_in_threadpool(...)` (fastapi 0.162.0 `fastapi/routing.py`, `run_endpoint_function`), and dependencies get the same split (fastapi 0.162.0 `fastapi/dependencies/utils.py`, `solve_dependencies`).
The FastAPI documentation states the consequence: a path operation declared with `def` "is run in an external threadpool that is then awaited, instead of being called directly (as it would block the server)" (FastAPI docs, Concurrency and async / await).
So an `async def` handler is called directly on the loop thread; whatever it does synchronously, the loop does.
The framework cannot detect a blocking call inside a coroutine; the check is on the function's color, not its body.

The callers that hurt in practice are ordinary:

- `requests.get`, `urllib3`, `boto3`, and any synchronous SDK, including its DNS lookup (`socket.getaddrinfo` is a blocking C call unless the loop's executor-backed `loop.getaddrinfo` is used).
- `open(...).read()` and `Path.read_bytes()`: Linux `epoll` rejects regular files (`EPERM`, "The target file fd does not support epoll", which can occur "if fd refers to, for example, a regular file or a directory", epoll_ctl(2)), so asyncio has no non-blocking file read and the only correct pattern is a thread.
- `subprocess.Popen(...).wait()` and `subprocess.run`: the LiteLLM incident below was exactly this.
- A synchronous database driver, a synchronous Redis client, a contended `threading.Lock.acquire()`, `time.sleep`, and CPU-bound work (large JSON, regex, hashing).

### Why the probe dies with the work

The kubelet's HTTP probe is one `GET /healthz`; a status in `[200, 400)` is success and anything else, including a timeout, is failure (Kubernetes docs, Define a liveness HTTP request).
Defaults are `periodSeconds` 10, `timeoutSeconds` 1, and `failureThreshold` 3; after that many failures in a row the container is treated as unhealthy and restarted (Kubernetes docs, Liveness, Readiness, and Startup Probes, Configuration fields, as of 2026-11).
The kernel completes the TCP handshake for a listening socket whether or not the process is calling `accept`, so a blocked loop does not refuse the probe's connection: it simply never answers.
Observed here on macOS: a listening socket that never calls `accept` still accepts a client's `connect` and `sendall` and returns no response (one-off script re-run in verification on macOS 27.3 arm64, CPython 3.14.6: `connect` and `sendall` succeeded, `recv` timed out after 0.3 s).
A `tcpSocket` probe would therefore keep passing on a wedged worker, while an `httpGet` probe fails; probe type decides what you detect.

When the loop frees up, the buffered probe request is just the next item behind the accepted requests, so its latency is the backlog.
The lab model makes this exact: one 200 ms handler starts at `t=0` and a probe arrives at `t=50 ms`, so the probe waits 150 ms (`test_probe_latency_equals_the_backlog_ahead_of_it`).
Under sustained overload the backlog grows by `block_time - inter_arrival_time` per request, so probe latency crosses `timeoutSeconds` after a bounded time and then keeps growing.

### From failed probes to a dead pod

A restart lands one probe timeout after the `failureThreshold`-th consecutive failing probe: with defaults that is `2 * 10 s + 1 s = 21 s` after the first failing probe (model arithmetic checked by `test_kubelet_kills_after_failure_threshold_consecutive_probe_timeouts`).
The kubelet source confirms the shape of that arithmetic and names what the model leaves out (Kubernetes v1.34.0 `pkg/kubelet/prober/worker.go`, `run`, `doProbe`, and `pkg/kubelet/kubelet.go`, `syncLoopIteration`).
Each probe has one worker goroutine that probes, then waits for the next `time.NewTicker(periodSeconds)` tick, so probes are sequential and a timed-out probe is followed by the next tick, not by a burst.
`doProbe` counts consecutive identical results in `resultRun` and publishes a `Failure` only when `resultRun >= FailureThreshold`; a single success resets the run.
Publishing wakes the kubelet sync loop through `livenessManager.Updates()`, which restarts the container.
Two delays are therefore not in the 21 s: after a kubelet restart the first probe waits a random fraction of `periodSeconds` (`rand.Float64() * probeTickerPeriod`), and the sync loop and container stop add time after the third failure, so 21 s is a lower bound (as of Kubernetes v1.34.0).
The kubelet then stops the container honoring `terminationGracePeriodSeconds`, which defaults to the Pod-level value of 30 seconds (Kubernetes docs, Liveness, Readiness, and Startup Probes, Configuration fields, as of 2026-11).
A blocked loop cannot run a graceful shutdown: Uvicorn's signal handler only appends the signal and sets `should_exit = True` (or `force_exit = True` on a repeated `SIGINT`), and the flag is read by `main_loop` and `on_tick`, which are coroutines on the same loop (uvicorn 0.54.0 `uvicorn/server.py`, `capture_signals`, `handle_exit`, `main_loop`).
In-flight requests are cut off, the connection pool is gone, and the process is replaced by a cold one.
The related drain choreography is in [[Graceful-Shutdown-SIGTERM-Drain-Windows-and-Kubernetes-PreStop-Hooks]].

### The second killer: the Gunicorn arbiter

Deployments that run `uvicorn.workers.UvicornWorker` under Gunicorn add a heartbeat on the same loop.
The Gunicorn arbiter spawns each worker with `self.timeout / 2.0` (gunicorn 26.2.0 `gunicorn/arbiter.py`, `spawn_worker`), Uvicorn's worker passes that as `timeout_notify` with `callback_notify` bound to `self.notify()` (uvicorn 0.54.0 `uvicorn/workers.py`, `UvicornWorker`), and `Server.on_tick` checks `current_time - self.last_notified > self.config.timeout_notify` only when `counter % 10 == 0`, that is on every tenth 0.1 s `main_loop` tick, once a second, and then awaits `callback_notify` (uvicorn 0.54.0 `uvicorn/server.py`, `main_loop`, `on_tick`).
`murder_workers` sends `SIGABRT` when `time.monotonic() - worker.tmp.last_update() > self.timeout`, logs `WORKER TIMEOUT`, and sends `SIGKILL` on the next pass (gunicorn 26.2.0 `gunicorn/arbiter.py`, `murder_workers`); the default `--timeout` is 30 seconds (gunicorn 26.2.0 `gunicorn/config.py`, `Timeout`).
A loop stalled for more than 30 seconds is therefore killed by the arbiter even with no Kubernetes probe at all.
The `uvicorn.workers` module is deprecated in 0.54.0 in favor of the separate `uvicorn-worker` package (its module-level `DeprecationWarning`); that package's `UvicornWorker` passes the same `timeout_notify` and `callback_notify` (uvicorn-worker 0.4.0 `uvicorn_worker/_workers.py`, `UvicornWorker`), so the cadence is still Uvicorn's `on_tick`.

### Why the whole fleet goes together

Per-worker capacity is `1 / block_time` when each request blocks the loop for its full duration: 50 requests per second at 20 ms and 5 at 200 ms.
The dependency is shared, so every worker's capacity collapses by the same factor at the same moment; this is a correlated failure, not a random one.
The lab fleet has 8 workers and a round-robin balancer.
Healthy it serves 48 rps at utilization 0.12 per worker; with the upstream at 200 ms the fleet's capacity is `8 x 5 = 40 rps`, so 48 rps is utilization 1.2 per worker and every queue grows.
The first kills land about 26 seconds into the incident (86 s, with the upstream degraded from 60 s), all 8 workers are down within 9 seconds of each other, and because the upstream is still slow the restarted pods die again in waves 50 seconds apart (86 s, 136 s, 186 s).
Below the cliff the same fleet is fine: 32 rps (utilization 0.8) triggers no kill and 48 rps does (`test_fleet_survives_below_capacity_and_dies_above_it`); a one-off verification run of the same model shows 40 rps (utilization exactly 1.0) also gives 0 kills while 41 rps gives 48 kills with the first at 114.8 s.

The load-shifting cascade is the second mode.
At 38 rps the 8-worker fleet runs at utilization 0.95 and nothing happens, but losing one pod for any unrelated reason (a deploy, a node drain) raises the survivors to 5.43 rps against a 5 rps capacity, and the lab fleet ends with 47 kills and one pod up (`test_losing_one_pod_tips_a_fleet_that_was_at_95_percent_into_a_cascade`).
This is the failure shape the Google SRE book describes for health checks in general: process health ("is this binary responding at all?") belongs to the cluster scheduler and service health ("is this binary able to respond to this class of requests right now?") belongs to the load balancer, and conflating them lets a scheduler create "a failure mode in which health-checking itself makes the service unhealthy" (SRE book, Addressing Cascading Failures, Stop Health Check Failures/Deaths).
Kubernetes says it more bluntly: incorrect liveness probes "can lead to cascading failures", which show up as "restarting of container under high load" and "increased workload on remaining pods due to some failed pods" (Kubernetes docs, Liveness probe).
The retry amplification layer that usually sits on top of this is in [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]].

### Why a timeout does not save you

`asyncio.wait_for` is implemented as `async with timeouts.timeout(timeout): return await fut` and the timeout is armed with `loop.call_at(when, self._on_timeout)`, whose callback cancels the task (CPython 3.14.0 `Lib/asyncio/tasks.py`, `wait_for`, and `Lib/asyncio/timeouts.py`, `Timeout.reschedule`, `Timeout._on_timeout`).
A timer only fires when the loop gets control, and cancellation only lands at an `await`.
A coroutine that blocks and returns without awaiting finishes normally even if its deadline passed: in the lab `asyncio.wait_for(blocks(), timeout=0.02)` over a 0.2 s `time.sleep` returns `"finished"` without `TimeoutError`, while the same wrapper around `await asyncio.sleep(0.2)` raises `TimeoutError` (`test_wait_for_cannot_time_out_a_call_that_never_awaits`).
LiteLLM hit exactly this in production, below.

### The real incident: LiteLLM, April 2026

The LiteLLM proxy published an incident report on 2026-04-29 (author Yuneng Jiang, Senior SWE at LiteLLM).
When Postgres became unreachable, the proxy's reconnect path called `await self.db.disconnect()`, which in prisma-client-py invokes a synchronous `subprocess.Popen.wait()` (the `self.process.wait()` inside `Engine.aclose()`) on the Rust query-engine subprocess.
With the database unresponsive the engine's own TCP `close()` calls hung, so `wait()` blocked the event loop for what the report calls typically 30 to 120 seconds in production.
No coroutine ran during that time, including `/health/liveliness`, a route that was deliberately cheap and database-free; Kubernetes liveness probes timed out and the pod was killed instead of riding through a transient database outage.
The report states that the `asyncio.wait_for()` safety timeout around the reconnect could not fire because, in the report's words, "There is no await inside subprocess.wait()".
Their reproduction table (local proxy plus Postgres in Docker, `docker pause` on the database, a 5 s slow close injected) shows the worst `/health/liveliness` latency 10006 ms (the probe timeout) with 99.7% 2xx before the fix and 52.7 ms with 100% 2xx after the fix, which sends `SIGTERM` to the engine process, does `await asyncio.sleep(0.5)`, and sends `SIGKILL` only if the process is still alive (PR #26225, merged 2026-04-29).
The operator guidance is the stopgap lesson: raising the liveness timeout above the worst-case `engine.wait()` duration (the report's example is 180 s) "will reduce pod kills but will leave the underlying event-loop freeze in place".
This incident is a subprocess wait rather than an HTTP or file call; the mechanism is identical, and the lab's `sync_slow_call` stands in for all of them.
The report is a vendor postmortem, not an independent audit, and the numbers above are theirs (as of 2026-11).

## Numbers and limits

| Quantity | Value | Source or how measured |
|---|---|---|
| Kubernetes probe defaults | `periodSeconds` 10, `timeoutSeconds` 1, `failureThreshold` 3 | Kubernetes docs, Liveness, Readiness, and Startup Probes, Configuration fields (as of 2026-11) |
| HTTP probe success range | `>= 200` and `< 400` | Kubernetes docs, Define a liveness HTTP request (as of 2026-11) |
| Restart delay with defaults | first failing probe + 2 x 10 s + 1 s = 21 s | lab model, `test_kubelet_kills_after_failure_threshold_consecutive_probe_timeouts` |
| Capacity of one blocking worker | 5 rps at 200 ms, 50 rps at 20 ms | `1 / block_time`, `test_one_blocked_loop_serves_one_request_at_a_time` |
| 8-worker fleet capacity at 200 ms | 40 rps | same test (`8 x 5`) |
| Model fleet, blocking mode | 56 kills, first at 86.0 s, 0 workers up, 78.8 s dark, 23.9% good | `python -m api_labs.f24_api_failure_case_studies.blocking_call_outage`, deterministic model, no clock involved |
| Model fleet, `def` endpoint or async I/O | 0 kills, 100.0% good, probe latency 0.00 s | same command |
| Model fleet at 38 rps, no pod lost | 0 kills, 100.0% good | same command |
| Model fleet at 38 rps, one pod lost | 47 kills, 46.0% good, 1 worker up at minimum | same command |
| Probe latency, real `async def` with sync call | 511.0 ms (the gate's 500 ms wait, never released) | same command, macOS 27.3 arm64 (Darwin 27.3.0), CPython 3.14.6, one verification run |
| Probe latency, `def`, `to_thread`, async wait | 2.5 ms, 8.2 ms, 2.8 ms | same command and run |
| Concurrency cap 2 with 200 ms calls | 0 kills, 2712 shed, max probe latency 0.37 s, 85.9% good | same command |
| Concurrency cap 6 with 200 ms calls | 39 kills, max probe latency 1.19 s, 65.9% good | same command |
| Probe timeout raised to 30 s | first kill moves 86.0 s to 260.0 s, then 9 kills and 0 up | same command |
| AnyIO default thread limiter | 40 tokens | anyio 4.16.0 `anyio/_backends/_asyncio.py`, `current_default_thread_limiter` |
| asyncio default executor size | `min(32, (os.process_cpu_count() or 1) + 4)` | CPython 3.14.0 `Lib/concurrent/futures/thread.py`, `ThreadPoolExecutor.__init__` |
| Gunicorn worker timeout | 30 s default, worker heartbeat every `timeout / 2` | gunicorn 26.2.0 `gunicorn/config.py` and `arbiter.py` |
| Uvicorn tick and listen backlog | 0.1 s tick, `backlog=2048` | uvicorn 0.54.0 `server.py` `main_loop`, `config.py` |
| LiteLLM engine shutdown stall | 30-120 s typical, probe worst case 10006 ms before the fix | LiteLLM incident report 2026-04-29 (vendor figures) |

The model's assumptions are explicit and are the limits of these numbers: uniform arrivals, a FIFO queue per worker, a probe that costs nothing once it reaches the loop, balancer round-robin over pods that are up, a restarted pod rejoining after 20 s with no readiness gate, and one fixed 200 ms service time.
Real arrivals are bursty, so real tail latency crosses the probe timeout at lower average utilization than the model shows.
The 511.0 ms and 2.5 to 8.2 ms values are single-run wall-clock readings of a rendezvous gate; the tests assert only the lower and upper bounds that follow from the gate, never those values.

## Portability

| Axis | Result | Evidence |
|---|---|---|
| CPython 3.12.13 | 21 passed | drafter's run, `uv run --frozen --python 3.12` in a separate environment; not re-run in verification (matrix runs paused 2026-11-11) |
| CPython 3.13.18 | 21 passed | drafter's run, `uv run --frozen --python 3.13.18`; not re-run in verification |
| CPython 3.14.6 (workspace) and 3.14.10 | 21 passed on each | workspace `.venv` re-run in verification (21 passed); 3.14.10 is the drafter's `uv run --frozen --python 3.14.10` |
| CPython 3.15.2 | 21 passed | drafter's run, `uv run --frozen --python 3.15.2`; not re-run in verification |
| CPython 3.15.0b3 free-threaded (GIL off) | 21 passed | drafter's hand-built environment from the pinned versions of `fastapi`, `starlette`, `pydantic`, `httpx`, `anyio`, `pytest`, `pytest-asyncio`, `ruff`; the full lockfile does not install on 3.15t because `psycopg-binary` has no wheel and `aioquic` fails to build; this is a beta, not 3.15.2t |
| Free threading changes the failure? | No: the loop is one thread whatever the GIL does | the passing run above; the lab asserts the blocked probe on that build |
| Uvicorn 0.54.0 | Mechanism proven by source reading; no real server process was started | `uvicorn/server.py`, `workers.py`, `protocols/http/h11_impl.py` |
| Hypercorn 0.18.0 | Same mechanism by source reading; no server process was started | `hypercorn/asyncio/task_group.py`, `spawn_app` and `spawn` call `self._task_group.create_task(func(*args))`, so the app coroutine is a task on the serving loop, and `hypercorn/asyncio/run.py`, `worker_serve`, runs the server and lifespan tasks on that same loop |
| Granian 2.8.7 | Same mechanism by source reading; no server process was started | `granian/server/mt.py` builds one Python loop per worker (`loops.get(loop_impl)`), creates `_new_cbscheduler(loop, ...)`, and ends in `loop.run_until_complete(_main())`, so ASGI coroutines are scheduled onto that loop; `runtime_threads` sizes the Rust I/O runtime, not the Python loop |
| uvloop 0.23.0 | Same order as asyncio: `handler start`, `handler end`, `main awaits`, `probe ran` | one-off script `uvloop.run(main())` with the predict-the-output snippet, `uv run --frozen python`, macOS 27.3 arm64, CPython 3.14.6 (loop type printed as `uvloop Loop`) |
| HTTP/1.1 probe | kubelet sends HTTP/1.1 by default | Kubernetes docs, Configure Liveness, Readiness and Startup Probes, Use HTTP/2 cleartext (h2c) with HTTP probes (as of 2026-11) |
| HTTP/2 and HTTP/3 | Same mechanism by source reading; not run on the wire | Hypercorn: `hypercorn/protocol/h2.py` and `h3.py` both create `HTTPStream` objects, whose `spawn_app` call (`protocol/http_stream.py`) is the loop task above, so every multiplexed stream's handler shares one loop. Uvicorn 0.54.0: the opt-in HTTP/2 path (`http2=True` with `http="zttp"`, `uvicorn/config.py`) runs `self.loop.create_task(cycle.run_asgi(app))` (`uvicorn/protocols/http/zttp_h2_impl.py`). Multiplexing makes it worse, not better: one connection carries many streams (RFC 9113 Section 5) and all of them stall behind the one blocked loop |
| Regular files and the selector | `epoll_ctl` returns `EPERM` for regular files on Linux; on macOS the kqueue selector accepted `add_reader` on a regular file | epoll_ctl(2); one-off script re-run in verification on macOS 27.3 arm64, CPython 3.14.6 (`KqueueSelector`, `add_reader` accepted) |
| OS and containers | macOS 27.3 arm64 only; Debian and Alpine containers not run | no container leg was available |

The ruff test needs the `ruff` binary next to the interpreter, which is why the 3.15t environment installs it.
Two lab tests use real threads and a wait of up to 0.5 s; the assertions use only the lower bound the gate guarantees on the blocked side and a loose upper bound on the free side.

## Worked example

The lab has two parts.
The implementation is [implementation](../labs/src/api_labs/f24_api_failure_case_studies/blocking_call_outage.py) and the test is [test](../labs/tests/f24_api_failure_case_studies/test_case_study_blocking_call_inside_async_def_freezing_the_entire_worker_fleet.py).

### Part 1: the fleet model

`simulate_fleet` is a discrete-event simulation in integer microseconds.
Each worker has `free_at`, the time its loop thread is next idle; a request that arrives at `now` starts at `max(free_at, now)` and holds the loop for `block_us`; a probe that arrives at `now` waits `max(0, free_at - now)`.

Simplified excerpt of the arrival and probe handling:

```python
if s.mode is Mode.BLOCKING:
    while w.pending and w.pending[0] <= now:
        w.pending.popleft()
    if s.limit_concurrency is not None and len(w.pending) >= s.limit_concurrency:
        shed += 1  # the cheap 503 runs on the loop but costs ~0
        continue
    start = max(w.free_at, now)
    finish = start + s.block_us(start)
    w.free_at = finish
    w.pending.append(finish)
elif s.mode is Mode.OFFLOAD:
    start = now if len(w.pool) < s.threads else max(now, heapq.heappop(w.pool))
    finish = start + s.block_us(start)
    heapq.heappush(w.pool, finish)
else:
    finish = now + s.block_us(now)
...
# probe
latency = max(0, w.free_at - now) if s.mode is Mode.BLOCKING else 0
if latency > s.probe.timeout_us:
    w.fails += 1
    if w.fails >= s.probe.failure_threshold:
        push(now + s.probe.timeout_us, _KILL, wi)
else:
    w.fails = 0
```

`Mode.BLOCKING` is the bug, `Mode.OFFLOAD` is a `def` endpoint or `asyncio.to_thread` with a bounded pool, and `Mode.ASYNC` is a truly awaited call.
A killed worker loses every request still in flight (`lost`), and a restarted worker rejoins after `boot_us`.

### Part 2: real endpoints and a rendezvous gate

A stopwatch would make the test depend on machine speed.
Instead the slow call waits on a `threading.Event` that only the liveness handler sets, with a ceiling of 0.5 s.
If the loop is free the handler runs, sets the event, and the call returns `True` in milliseconds; if the loop is blocked nothing can set it, so the call returns `False` after the full 0.5 s.

Simplified excerpt of `build_app`:

```python
@app.get("/healthz")
async def healthz() -> dict[str, str]:  # the shallow liveness probe: no dependencies
    gate.probe_ran.set()
    gate.loop_probe_ran.set()
    return {"status": "ok"}

@app.get("/work/blocking")
async def work_blocking() -> WorkResult:  # the bug: a sync call inside async def
    t0 = time.perf_counter()
    saw = sync_slow_call(gate)  # gate.probe_ran.wait(gate.wait_s)
    return WorkResult(probe_ran_during_call=saw, call_seconds=time.perf_counter() - t0)

@app.get("/work/def")
def work_def() -> WorkResult:  # plain def: FastAPI runs it in the AnyIO thread pool
    ...

@app.get("/work/to-thread")
async def work_to_thread() -> WorkResult:  # async def that offloads the sync call
    saw = await asyncio.to_thread(sync_slow_call, gate)
    ...
```

The `race` helper starts the work request, waits (in a thread, so the wait itself cannot be blocked) until the slow call has begun, and only then sends `GET /healthz`; the probe's latency is measured from the moment the slow call began.
That ordering removes scheduling luck: a `False` can only mean the loop was blocked.

A socket-marked test repeats the experiment with a real blocking HTTP client: `/proxy/sync` is an `async def` that calls `http.client.HTTPConnection(...).getresponse()` against a loopback upstream thread, and `/proxy/async` awaits `httpx.AsyncClient.get` against the same upstream.
The upstream replies `released` only if `/healthz` ran while the request was in flight, so the sync client gets `timeout` and the async client gets `released`.

### Captured output

Environment: macOS 27.3 (Darwin 27.3.0, arm64), CPython 3.14.6, run from `labs/` during verification.

Command: `uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_blocking_call_inside_async_def_freezing_the_entire_worker_fleet.py -q`

```text
.....................                                                    [100%]
21 passed in 7.14s
```

Command: `uv run --frozen python -m api_labs.f24_api_failure_case_studies.blocking_call_outage`

```text
blocking               kills= 56 first_kill=  86.0s min_up=0 dark= 78.8s good= 23.9% lost=4468 shed=0 no_backend=3492 max_probe_latency=26.42s
offload (def endpoint) kills=  0 first_kill=  never min_up=8 dark=  0.0s good=100.0% lost=0 shed=0 no_backend=0 max_probe_latency=0.00s
async I/O              kills=  0 first_kill=  never min_up=8 dark=  0.0s good=100.0% lost=0 shed=0 no_backend=0 max_probe_latency=0.00s
blocking, cap 2        kills=  0 first_kill=  never min_up=8 dark=  0.0s good= 85.9% lost=0 shed=2712 no_backend=0 max_probe_latency=0.37s
blocking, cap 6        kills= 39 first_kill=  86.0s min_up=3 dark=  0.0s good= 65.9% lost=234 shed=6304 no_backend=0 max_probe_latency=1.19s
blocking, timeout 30s  kills=  9 first_kill= 260.0s min_up=0 dark= 11.2s good= 18.4% lost=2056 shed=0 no_backend=540 max_probe_latency=62.39s
38rps, no pod lost     kills=  0 first_kill=  never min_up=8 dark=  0.0s good=100.0% lost=0 shed=0 no_backend=0 max_probe_latency=0.20s
38rps, lose 1 pod      kills= 47 first_kill= 100.0s min_up=1 dark=  0.0s good= 46.0% lost=3628 shed=0 no_backend=0 max_probe_latency=92.77s
38rps, lose 1, offload kills=  1 first_kill= 100.0s min_up=7 dark=  0.0s good=100.0% lost=1 shed=0 no_backend=0 max_probe_latency=0.00s
/work/blocking   probe_ran_during_call=False probe_latency= 511.0 ms (call waits at most 500 ms)
/work/def        probe_ran_during_call=True  probe_latency=   2.5 ms (call waits at most 500 ms)
/work/to-thread  probe_ran_during_call=True  probe_latency=   8.2 ms (call waits at most 500 ms)
/work/async      probe_ran_during_call=True  probe_latency=   2.8 ms (call waits at most 500 ms)
```

Reading the table: the `blocking` row is the outage and the `offload` and `async I/O` rows are the same offered load with the loop kept free.
The `cap 2` row survives because `2 x 200 ms = 400 ms` fits inside the 1 s probe timeout, while `cap 6` (`6 x 200 ms = 1.2 s`) does not; the price of the cap is 2712 shed requests, which a client sees as `503`.
The `timeout 30s` row is the stopgap: the first kill moves from 86.0 s to 260.0 s and the fleet still ends dark.

## Pitfalls

> [!warning] Raising `timeoutSeconds` or `failureThreshold` instead of removing the stall
> Trigger: the probe flaps, so the probe is loosened to 30 s or `failureThreshold` 30.
> Symptom: pods survive longer, but the loop is still frozen, so users still see the same latency and the fleet dies later and all at once (lab: first kill 86.0 s becomes 260.0 s, then `min_up=0`).
> Fix: treat a long loop stall as the bug; keep the probe tolerance as a backstop sized above the worst expected stall, as LiteLLM's report calls its own advice to raise the liveness timeout (for example to 180 s) "a stopgap, not a fix".

> [!warning] Trusting `asyncio.wait_for` or a client timeout to bound a synchronous call
> Trigger: `await asyncio.wait_for(sync_wrapper(), 5)` around `requests.get`, or a library whose `async def` ends in a blocking call.
> Symptom: no `TimeoutError`; the call completes late and normally (lab test) and the loop is frozen the whole time (LiteLLM: `wait_for` can only cancel at await points).
> Fix: set the timeout inside the client (`requests.get(..., timeout=(connect, read))`; Requests documents that "Nearly all production code should use this parameter") and run the call off the loop.

> [!warning] A load test with a fast mock upstream
> Trigger: the benchmark stubs the dependency at 1-5 ms.
> Symptom: the service passes at 3x production load and fails at 1x the day the real dependency slows down, because capacity is `1 / block_time` and the block time is the dependency's p99, not its median.
> Fix: load-test with the upstream injected at the latency you must survive (`200 ms`, paused, black-holed) and assert the probe latency, not just throughput.

> [!warning] Swapping `async def` for `def` and calling it done
> Trigger: the fix is moving the blocking body into a `def` endpoint.
> Symptom: the loop is free and probes pass (lab: 0 kills), but the sync body now runs in AnyIO's 40-token default limiter, so beyond `40 / block_time` requests per second the queue forms in the pool and clients see timeouts instead of the probe (lab: `threads=1` gives 0 kills and `availability < 1.0`).
> Fix: size the limiter on purpose, cap and shed above it, and link the resource holding time to downstream pools as in [[Case-Study-Connection-Pool-Exhaustion-from-Holding-DB-Sessions-Across-Slow-Outbound-HTTP-Calls]].

> [!warning] A concurrency cap larger than the probe timeout allows
> Trigger: `--limit-concurrency` or a semaphore set generously (cap 6 against 200 ms calls).
> Symptom: the 503s are returned but the backlog still reaches `cap x block_time`, above the 1 s timeout (lab: cap 6 gives 39 kills and a 1.19 s probe).
> Fix: require `cap x block_time < timeoutSeconds` with margin, and remember the cap counts queued work, not work in progress.

> [!warning] Liveness that restarts under load
> Trigger: the liveness and readiness probes hit the same endpoint with the same thresholds, so a busy pod is killed rather than drained.
> Symptom: one overloaded minute becomes a rolling restart of the fleet (lab: 47 kills from one lost pod at 95% utilization).
> Fix: follow the Kubernetes guidance that liveness should indicate unrecoverable failure such as a deadlock, give readiness the sensitive threshold, and use a startup probe for slow boots (Kubernetes docs, Liveness probe and Protect slow starting containers with startup probes).

> [!warning] A third-party `async def` that is not asynchronous
> Trigger: an SDK method with an `async` signature whose body does synchronous teardown (prisma-client-py's `Engine.aclose()`, per the LiteLLM report).
> Symptom: only partial failures expose it (a paused database), never the healthy path or a hard-down path.
> Fix: test dependencies under partial failure, and run the loop-lag canary in staging so a library that blocks announces itself (see [[Detecting-Event-Loop-Blocking-Loop-Lag-Monitors-and-Debug-Callbacks]]).

## Security and robustness

Threat model: an attacker who can make any code path in an `async def` handler wait on something they control can hold a worker's whole loop at a cost of one small request.
The classic shape is a user-supplied URL fetched with a blocking client (webhook callbacks, link previews, image fetchers): the attacker points it at a tarpit that answers after the client's timeout.
With `T` seconds of timeout the attacker needs only `1 / T` requests per second per worker to reach utilization 1.0, which is a handful of requests per second for a fleet; this is asymmetric resource consumption, OWASP API4:2023, which lists "Execution timeouts" first among the limits whose absence makes an API vulnerable (OWASP API Security Top 10 2023, API4:2023).
The metadata and callback-URL side of this attack is in [[Case-Study-Webhook-Self-DDoS-and-Cloud-Metadata-SSRF-Exploit]].

Defense in depth, in order:

- Make blocking impossible to merge: Ruff's `ASYNC210` (blocking HTTP call), `ASYNC230` (blocking `open`), `ASYNC251` (blocking `time.sleep`), and `ASYNC222` (waiting for a process) are available in the pinned Ruff 0.17.4; the lab test proves `ASYNC210`, `ASYNC230`, and `ASYNC251` fire on the buggy snippet and that the fixed snippet (`httpx.AsyncClient`, `asyncio.sleep`, `asyncio.to_thread`) is clean.
  The linter sees only direct calls in the function body, not a blocking call hidden in a helper, so it is a floor, not a proof.
- Bound every external wait with a real timeout at every phase, as in [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]], and bound the number of in-flight requests per worker so one slow tenant cannot take the whole worker ([[Bulkhead-Isolation-and-Per-Dependency-Resource-Partitioning]], [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]).
- When shedding, answer `503 Service Unavailable` and add `Retry-After` so well-behaved clients back off: `503` means "unable to handle the request due to a temporary overload", and `Retry-After` is either an HTTP-date or `delay-seconds` (RFC 9110 Section 15.6.4 and Section 10.2.3).
  Uvicorn's `--limit-concurrency` returns a fixed `503` with `Connection: close` when the connection or task count reaches the limit, but it does not add `Retry-After` (uvicorn 0.54.0 `uvicorn/protocols/http/flow_control.py`, `service_unavailable`, and `h11_impl.py`).
- Keep the liveness endpoint free of dependencies and of detail: it should return a constant, and any loop-lag or heartbeat diagnostics belong on an internal port, not the public listener, because they leak load and timing.
- Treat the health design as a security control too: a probe that restarts on load turns a cheap overload attack into a fleet-wide restart loop, which is more damaging than the original load.

A health signal that survives a blocked loop is a heartbeat that the loop stamps and a different thread reads.
In the lab, `Heartbeat.run` stamps `time.monotonic()` every 10 ms on the loop and `classify(age, thresholds)` is called from a plain thread: during a 0.4 s `time.sleep` the thread observed `ready=False` while `live` stayed true, and after the loop resumed `ready` recovered (`test_a_heartbeat_read_from_a_thread_reports_the_stall_while_it_happens`).
The trade-off is explicit: an out-of-loop endpoint answers even when the loop is wedged for good, so its `live` threshold must be generous (the lab default is 30 s, aligned with Gunicorn's `--timeout` default) or it hides the failure liveness exists to catch.

## The principal's view

The architectural decision is who owns the guarantee that no handler blocks the loop.
Relying on every engineer and every SDK to remember is a bet that fails the first time a dependency slows; the platform should make the safe path the default and the unsafe path loud.

- Default endpoint style: FastAPI's own guidance is that `async def` is the better choice "unless your path operation functions use code that performs blocking I/O" (FastAPI docs, Concurrency and async / await).
  A principal sets the organizational rule one notch safer: `def` for any handler whose dependencies are not proven non-blocking, `async def` only with an allowlisted async client set, enforced by the `ASYNC2xx` lint rules and a runtime blocking detector in CI.
  The cost is real: `def` handlers run in a bounded thread pool and need thread-safe code, so the rule trades a catastrophic correlated failure for a graceful, per-worker, observable one.
- Probe philosophy: liveness answers "is this process wedged beyond recovery", readiness answers "should it receive traffic now", and neither depends on a downstream.
  Give readiness the loop-lag signal so overloaded pods drain, give liveness a threshold longer than any stall you can tolerate, and add a startup probe for slow boots.
  The cost is slower recovery from a real deadlock; the benefit is that overload no longer converts into restarts (SRE book: before restarting servers, "make sure that taking this action won't simply shift around load").
- Capacity model: size the fleet from the dependency's p99 under degradation, not its median, with `workers x (1 / block_time_p99)` as the cliff and an N+2 margin so losing a pod or two (deploys, node drains) does not cross it; the lab's 95% case shows how little headroom a single lost pod removes.
- Admission control belongs in the worker: a concurrency cap sized by `cap x block_time < timeoutSeconds` keeps the loop answering and converts overload into clean `503`s with `Retry-After`, at the price of shed traffic you must account for in the SLO.
- Blast radius: put the shared slow dependency behind a bulkhead and a circuit breaker so one dependency cannot drag every route's workers into the cliff; partition workers by criticality so the checkout path does not share a loop with a report endpoint.
- When to choose a different paradigm: if a service is a thin fan-out over many slow synchronous clients, a threaded server (Gunicorn `gthread` or `sync` workers, or a JVM or Go service) has no single-loop cliff and a plain per-request thread cost; free-threaded Python does not change the loop and does not remove the need for these rules.
  The worker-topology trade-offs are in [[Multi-Process-Worker-Topologies-Gunicorn-Uvicorn-Workers-vs-Kubernetes-Replicas]].
- Organizational reality: the blocking call usually arrives in a shared internal library or an SDK upgrade.
  Own an allowlist of approved clients and a golden-path template with the probes, caps, and lint already wired, so a new service gets the safe configuration without a design review.

## Interview questions

> [!question] L5: Why does the same blocking body freeze the worker as `async def` but not as `def` in FastAPI?
>
> > [!success]- Answer
> > FastAPI checks whether the endpoint is a coroutine function and, if not, awaits `run_in_threadpool`, which runs it in an AnyIO worker thread.
> > An `async def` endpoint is awaited directly on the event-loop thread, so a synchronous call inside it stops every other task on that loop.
> > The framework inspects the function's color and cannot see a blocking call in the body.
> >
> > Follow-up: what limits how many `def` endpoints run at once, and what is the default?

> [!question] L5: With default probe settings, how long after a loop freezes does Kubernetes restart the container?
>
> > [!success]- Answer
> > Defaults are `periodSeconds` 10, `timeoutSeconds` 1, and `failureThreshold` 3.
> > The container is restarted after three consecutive failed probes, so about `2 x 10 s + 1 s = 21 s` after the first failing probe.
> > A shorter stall than that passes unnoticed by liveness but still hurts users; a longer one costs the pod.
> >
> > Follow-up: how would a `tcpSocket` probe behave against the same frozen worker?

> [!question] L5: Predict the output.
>
> ```python
> import asyncio, time
>
> async def probe() -> None:
>     print("probe ran")
>
> async def handler() -> None:
>     print("handler start")
>     time.sleep(0.2)
>     print("handler end")
>
> async def main() -> None:
>     task = asyncio.create_task(probe())
>     await handler()
>     print("main awaits")
>     await task
>
> asyncio.run(main())
> ```
>
> > [!success]- Answer
> > It prints `handler start`, `handler end`, `main awaits`, `probe ran`, in that order (re-run in verification on CPython 3.14.6; the drafter reports the same on 3.12, 3.14.10, and 3.15.2).
> > `create_task` only schedules `probe`; `await handler()` runs the coroutine inline without yielding, so the loop never gets a turn during the 0.2 s sleep.
> > `probe` first runs when `main` awaits something that is not already complete, which is `await task`.
> >
> > Follow-up: how does the order change under `asyncio.eager_task_factory`, and does that fix the freeze?

> [!question] L6: Debug this API: latency spikes to seconds, CPU is near idle, `/healthz` times out, and pods restart during a partner outage.
>
> ```python
> @app.get("/quote")
> async def quote(sku: str) -> dict[str, float]:
>     reply = requests.get(f"https://partner.example/price/{sku}", timeout=30)
>     return {"price": reply.json()["price"]}
> ```
>
> > [!success]- Answer
> > `requests.get` is a synchronous call inside `async def`, so each in-flight call holds the loop thread; with the partner slow, capacity falls to `1 / latency` per worker and the probe queues behind the backlog, hence idle CPU and a timed-out probe.
> > The fix is `httpx.AsyncClient` with explicit connect and read timeouts and a shared client, or a `def` endpoint if no async client exists, plus a concurrency cap that sheds with `503` and `Retry-After`.
> > Ruff `ASYNC210` flags this line, so the lint gate should have blocked it.
> >
> > Follow-up: why is `timeout=30` here an outage amplifier rather than a protection?

> [!question] L6: Why can't `asyncio.wait_for(blocking_call(), 5)` cap the damage of a synchronous call?
>
> > [!success]- Answer
> > The timeout is a loop timer whose callback cancels the task, and a blocked loop cannot run timers; cancellation also only takes effect at an `await`.
> > A coroutine that blocks and returns without awaiting completes normally even after its deadline, as the lab shows with a 0.2 s `time.sleep` under a 0.02 s `wait_for`.
> > The timeout has to live inside the blocking client, or the call has to move to a thread where the loop can abandon it.
> >
> > Follow-up: what does `abandon_on_cancel` on `anyio.to_thread.run_sync` actually abandon?

> [!question] L6: The incident keeps recurring and the team proposes raising the liveness timeout to 180 s, what do you say?
>
> > [!success]- Answer
> > It reduces kills but leaves users with a frozen worker for up to that long, so it is a stopgap, as the LiteLLM report itself says.
> > In the lab a 30 s timeout moved the first kill from 86.0 s to 260.0 s and the fleet still ended with nothing up.
> > Remove the blocking call, add a concurrency cap sized below the probe timeout, split liveness from readiness, and keep a generous liveness threshold only as a backstop.
> >
> > Follow-up: how would you prove the fix in CI rather than in production?

> [!question] L6: How do you size a concurrency cap so the probe still answers?
>
> > [!success]- Answer
> > The worst probe wait is about `cap x block_time` because everything admitted can queue ahead of it, so require `cap x block_time` comfortably below `timeoutSeconds`.
> > In the lab cap 2 with 200 ms calls kept probes at 0.37 s and 0 kills, while cap 6 reached 1.19 s and 39 kills.
> > Excess requests get `503` with `Retry-After` (RFC 9110 Section 15.6.4), and the shed rate belongs in the SLO.
> >
> > Follow-up: why does the cap not help if the blocking time is 5 s?

> [!question] L7+: Why did a service that was fine for months fail fleet-wide in minutes, and what would you change in the architecture?
>
> > [!success]- Answer
> > The synchronous call cost 20 ms, so per-worker capacity was 50 rps and utilization 0.12; the dependency slowed to 200 ms, capacity became 5 rps on every worker at once, and offered load exceeded fleet capacity.
> > Probes then failed together, kills removed capacity, and restarted pods rejoined a still-slow dependency, so the queue never drained.
> > The architecture changes are removing the blocking call, per-dependency bulkheads and circuit breakers, worker-level admission control, readiness-driven drain with liveness as a backstop, N+2 capacity computed from the dependency's degraded latency, and a lint plus runtime gate that makes blocking calls unmergeable.
> >
> > Follow-up: how do you size the fleet if the dependency's p99 under degradation is unknown?

> [!question] L7+: Design the health-check system for a fleet of async Python workers so a blocked loop is both detected and survivable.
>
> > [!success]- Answer
> > Run a canary task on the loop that stamps a heartbeat, and read it from a separate thread or process so the signal exists during the stall.
> > Expose readiness from that heartbeat with a sensitive threshold so the balancer drains an overloaded pod, and liveness with a threshold longer than any tolerable stall (aligned with the Gunicorn timeout) so only a wedged process is restarted.
> > Add a startup probe for slow boots, keep all probes dependency-free, and alert on loop lag so engineers see stalls long before the probe does.
> >
> > Follow-up: what failure does the out-of-loop heartbeat hide that an in-loop `/healthz` would catch?

> [!question] L7+: Threads fix the freeze but add their own failure mode, so describe it and say how you would bound it.
>
> > [!success]- Answer
> > Offloading moves the queue from the loop into the thread pool: AnyIO's default limiter admits 40 threads and the asyncio default executor admits `min(32, cpu + 4)`, so beyond `limit / block_time` requests per second latency grows in the pool queue while probes still pass.
> > In the lab one thread per worker gave 0 kills but availability below 100%.
> > Size the limiter deliberately, put a cap and a `503` path in front of it, keep thread-unsafe state out of `def` handlers, and make downstream pools large enough for the held connections.
> >
> > Follow-up: which of the two limits applies to `asyncio.to_thread` and which to a FastAPI `def` endpoint?

## Related

Prerequisites: [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]]

Next: [[Case-Study-Connection-Pool-Exhaustion-from-Holding-DB-Sessions-Across-Slow-Outbound-HTTP-Calls]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/16-Asyncio-Deep-Dive]], [[Detecting-Event-Loop-Blocking-Loop-Lag-Monitors-and-Debug-Callbacks]], [[Async-Def-vs-Def-Endpoints-and-AnyIO-Threadpool-Limiter-Semantics]], [[Health-Check-Engineering-Liveness-Readiness-Startup-and-Cascading-Restarts]], [[CPython-Asyncio-Event-Loop-Internals-Selectors-Ready-Queue-and-Timers]], [[Graceful-Shutdown-SIGTERM-Drain-Windows-and-Kubernetes-PreStop-Hooks]], [[Multi-Process-Worker-Topologies-Gunicorn-Uvicorn-Workers-vs-Kubernetes-Replicas]], [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]], [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]], [[Bulkhead-Isolation-and-Per-Dependency-Resource-Partitioning]], [[Capacity-Planning-with-Littles-Law-and-the-Universal-Scalability-Law]], [[The-Sixty-Second-API-Incident-Triage-Playbook]], [[Case-Study-Webhook-Self-DDoS-and-Cloud-Metadata-SSRF-Exploit]]

- Lab: `labs/tests/f24_api_failure_case_studies/test_case_study_blocking_call_inside_async_def_freezing_the_entire_worker_fleet.py`

## Further reading

- [LiteLLM, Incident Report: Prisma DB Reconnect Blocks the Event Loop and Kills Liveliness](https://docs.litellm.ai/blog/prisma-reconnect-blocking-incident): the primary postmortem for a synchronous wait inside an async path, with the probe latency table and the wait_for lesson.
- [Kubernetes, Liveness, Readiness, and Startup Probes](https://kubernetes.io/docs/concepts/configuration/liveness-readiness-startup-probes/): probe defaults and `terminationGracePeriodSeconds` behavior under Configuration fields, the explicit warning that liveness misconfiguration causes cascading failures, and the readiness versus liveness split.
- [Kubernetes, Configure Liveness, Readiness and Startup Probes](https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/): HTTP success range, startup probes, and the HTTP/1.1 default for HTTP probes.
- [Google SRE Book, Addressing Cascading Failures](https://sre.google/sre-book/addressing-cascading-failures/): process versus service health checking and why restarting overloaded servers can shift load rather than relieve it.
- [Python docs, Developing with asyncio](https://docs.python.org/3/library/asyncio-dev.html): the official statement that blocking code delays all tasks and belongs in an executor, plus debug-mode slow-callback logging.
- [FastAPI docs, Concurrency and async / await](https://fastapi.tiangolo.com/async/): the framework's rule for `def` versus `async def` and the threadpool behavior.
- [RFC 9110, HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html): Section 15.6.4 (`503 Service Unavailable`) and Section 10.2.3 (`Retry-After`) for load shedding.
- [epoll_ctl(2)](https://man7.org/linux/man-pages/man2/epoll_ctl.2.html): `EPERM` for regular files, the reason asyncio has no non-blocking file read on Linux.
- [CPython 3.14 asyncio base_events.py](https://raw.githubusercontent.com/python/cpython/v3.14.0/Lib/asyncio/base_events.py): `_run_once`, the loop iteration that a blocking callback stalls.
- [Starlette 1.10.0 routing.py](https://raw.githubusercontent.com/Kludex/starlette/1.10.0/starlette/routing.py): `request_response`, where an endpoint is sent to the thread pool or run inline.
- [Uvicorn 0.54.0 server.py](https://raw.githubusercontent.com/Kludex/uvicorn/0.54.0/uvicorn/server.py): `main_loop`, `on_tick`, and `handle_exit`, the loop-dependent heartbeat and shutdown.
- [Kubernetes v1.34.0 prober worker.go](https://raw.githubusercontent.com/kubernetes/kubernetes/v1.34.0/pkg/kubelet/prober/worker.go): `run` and `doProbe`, the sequential ticker, the `resultRun` counter against `FailureThreshold`, and the random first-probe delay behind the 21 s arithmetic.
- [RFC 9113, HTTP/2](https://www.rfc-editor.org/rfc/rfc9113.html): Section 5, why many streams on one connection all depend on the one loop that serves them.
- [Gunicorn 26.2.0 arbiter.py](https://raw.githubusercontent.com/benoitc/gunicorn/26.2.0/gunicorn/arbiter.py): `murder_workers`, the second killer of a silent worker.
- [Ruff rule ASYNC210](https://docs.astral.sh/ruff/rules/blocking-http-call-in-async-function/) and [ASYNC230](https://docs.astral.sh/ruff/rules/blocking-open-call-in-async-function/): the lint gates that name the bug at review time.
- [OWASP API Security Top 10 2023, API4 Unrestricted Resource Consumption](https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/): execution timeouts as a required limit.
- [Requests, Quickstart, Timeouts](https://requests.readthedocs.io/en/latest/user/quickstart/): why a missing timeout turns a slow upstream into an unbounded stall.
