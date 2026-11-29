---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://peps.python.org/pep-0380/"
  - "https://peps.python.org/pep-3156/"
  - "https://peps.python.org/pep-0492/"
  - "https://peps.python.org/pep-0525/"
  - "https://peps.python.org/pep-0567/"
  - "https://peps.python.org/pep-0654/"
  - "https://peps.python.org/pep-0594/"
  - "https://peps.python.org/pep-0789/"
  - "https://peps.python.org/pep-0703/"
  - "https://docs.python.org/3.15/library/asyncio-task.html"
  - "https://docs.python.org/3.15/whatsnew/3.15.html"
  - "https://github.com/python/cpython/issues/116720"
  - "https://github.com/python/cpython/issues/128550"
  - "https://github.com/python/cpython/issues/128552"
  - "https://vorpus.org/blog/notes-on-structured-concurrency-or-go-statement-considered-harmful/"
  - "https://twisted.org/documents/current/core/howto/defer.html"
  - "https://www.tornadoweb.org/en/stable/guide/coroutines.html"
  - "https://www.gevent.org/intro.html"
  - "https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption"
  - "https://peps.python.org/pep-0255/"
  - "https://peps.python.org/pep-0342/"
  - "https://peps.python.org/pep-0530/"
  - "https://peps.python.org/pep-0779/"
  - "https://docs.python.org/3.11/whatsnew/3.11.html"
  - "https://docs.python.org/3.12/whatsnew/3.12.html"
  - "https://docs.python.org/3.13/whatsnew/3.13.html"
  - "https://docs.python.org/3.14/whatsnew/3.14.html"
  - "https://docs.python.org/3/library/asyncio-exceptions.html"
  - "https://docs.python.org/3/library/contextvars.html"
  - "https://github.com/python/cpython/issues/108951"
  - "https://github.com/python/cpython/issues/128307"
  - "https://github.com/python/cpython/issues/155418"
  - "https://github.com/python/cpython/issues/155433"
  - "https://github.com/python/cpython/blob/v3.4.0/Lib/asyncio/tasks.py"
  - "https://github.com/python/cpython/blob/v3.14.6/Objects/genobject.c"
  - "https://github.com/python/cpython/blob/v3.12.16/Lib/asyncio/taskgroups.py"
  - "https://github.com/twisted/twisted/blob/twisted-26.10.0/src/twisted/internet/defer.py"
  - "https://github.com/twisted/twisted/blob/twisted-15.0.0/twisted/topfiles/NEWS"
  - "https://www.tornadoweb.org/en/stable/releases/v3.0.0.html"
  - "https://pypi.org/project/gevent/#history"
  - "https://doc.pypy.org/en/latest/index-of-release-notes.html"
  - "https://github.com/pypy/pypy/blob/release-pypy3.11-v7.3.23/lib-python/3/asyncio/taskgroups.py"
---

# The Road to Modern Async Python: asyncore, Twisted Deferreds, gevent Greenlets, PEP 380 (yield from), PEP 3156 (asyncio), PEP 492 (async/await), and Structured Concurrency (TaskGroup)

> [!summary] Claim
> The thirty-year evolution of asynchronous Python moved from inverted control flow over raw OS file descriptor sets (`asyncore`) through explicit callback promise chains (`Twisted Deferreds`) and implicit C-stack swapping (`gevent`), to formal generator delegation (`PEP 380`), standardized event loop futures (`PEP 3156`), first-class language coroutines (`PEP 492`), and finally lexically bounded lifetime supervision (`asyncio.TaskGroup` and `PEP 654`), transforming asynchronous concurrency from an unmanaged, error-leaking `goto` into a deterministic, structured runtime contract.

Part of [History and Primary Sources](README.md) in [API Engineering](../README.md).

## TL;DR

Mechanism: asynchronous Python evolved from manual non-blocking polling loops dispatching to object lifecycle hooks into cooperative coroutines driven by `Task._step` via bidirectional generator protocols, culminating in `asyncio.TaskGroup` which enforces lexical task boundaries, automatically cancels sibling tasks on failure, awaits full cleanup, and aggregates unhandled errors into an `ExceptionGroup`.
Contract rule: every concurrent task must have a bounded lexical lifetime; fire-and-forget background execution via unstructured primitives (`asyncio.create_task`, `asyncio.gather`) breaks cancellation propagation, can leak memory and open file descriptors, and abandons exception trees.
Trap: `asyncio.gather(..., return_exceptions=False)` propagates the first exception immediately and, per the asyncio documentation, the other awaitables "won't be cancelled and will continue to run", whereas `asyncio.TaskGroup` cancels all surviving siblings and awaits their cleanup before raising.
Portability: `asyncore` and `asynchat` were deprecated in Python 3.6 and removed in Python 3.12 (PEP 594); `asyncio.TaskGroup` arrived in Python 3.11 (gh-90908) alongside PEP 654 exception groups, gained cancel-count preservation in 3.13 (gh-116720), `create_task(coro, **kwargs)` and call-graph tracking in 3.14 (gh-128307), and `TaskGroup.cancel()` plus `GeneratorExit` passthrough in 3.15; the gh-128550 and gh-128552 fixes were backported and are already in 3.12.13 and 3.13.18 (as of 2026-11).
When not to use this: do not use event-loop cooperative concurrency for CPU-bound numerical or cryptographic workloads (which block the single OS thread), and do not spawn unmanaged long-lived tasks inside request lifecycles without a process-level background worker or durable queue.

## Mental model

```mermaid
flowchart TD
    subgraph S1["1996/1999 - Inverted Callback Loop (asyncore)"]
        A1["OS Socket Readiness (select/poll)"] --> B1["Global socket_map Lookup"]
        B1 --> C1["dispatcher.handle_read() / handle_write()"]
        C1 --> D1["Manual State Machine Mutation"]
    end

    subgraph S2["2000s - Explicit Callback Graph (Twisted)"]
        A2["Reactor Event Loop"] --> B2["Deferred Promise Created"]
        B2 --> C2["callback / errback Pairs"]
        C2 --> D2["Pause and Chain on Inner Deferred"]
    end

    subgraph S3["2009 - Implicit C-Stack Switching (gevent)"]
        A3["Hub Event Loop (libevent, later libev / libuv)"] --> B3["greenlet.switch() (C-level Stack Swap)"]
        B3 --> C3["Synchronous-looking I/O Block"]
        C3 --> D3["Hub Resumes Suspended Greenlet Stack"]
    end

    subgraph S4["2012 - Delegating Generators (PEP 380)"]
        A4["Caller.send() / throw()"] --> B4["yield from Expression Trampoline"]
        B4 --> C4["Subgenerator Processing"]
        C4 --> D4["StopIteration(value) Extraction"]
    end

    subgraph S5["2015 - Native Coroutines (PEP 492)"]
        A5["async def Function Call"] --> B5["PyCoroObject Created (frame state FRAME_CREATED)"]
        B5 --> C5["await Expression Protocol (__await__)"]
        C5 --> D5["Event Loop Task._step Drives Coroutine"]
    end

    subgraph S6["2022+ - Structured Concurrency (TaskGroup & PEP 654)"]
        A6["async with asyncio.TaskGroup() as tg"] --> B6["tg.create_task() Child Spawn"]
        B6 --> C6{"Child Fails?"}
        C6 -- Yes --> D6["Cancel Surviving Siblings + Parent"]
        D6 --> E6["Await Cleanup of All Children"]
        E6 --> F6["Raise ExceptionGroup to Caller"]
        C6 -- No --> G6["Await All Children to Natural Completion"]
    end

    S1 --> S2 --> S3 --> S4 --> S5 --> S6
```

The evolution traces a continuous shift of responsibility from developer-managed state machines to the language compiler and runtime.
In `asyncore`, the developer registered sockets in a dictionary and manually buffered bytes across non-blocking chunk events.
Twisted abstracted asynchronous operations into `Deferred` chains, routing successes and failures through explicit callback and errback ladders.
Gevent sidestepped function signature modification by using `greenlet` to save callee-saved CPU registers and copy C stack slices underneath unmodified synchronous code, at the expense of implicit context switches and C-extension incompatibilities.
PEP 380 formalized bidirectional generator delegation, enabling coroutine trampolines to pass values, inject exceptions, and capture return values through `StopIteration.value`.
PEP 492 codified native coroutines as distinct runtime entities (`PyCoroObject`), separating asynchronous scheduling from sequence iteration and turning silent coroutine abandonment into a visible `RuntimeWarning`.
Finally, structured concurrency via `asyncio.TaskGroup` enclosed concurrent execution within strict lexical blocks, guaranteeing that no background child task can outlive its supervising scope.

## How it works

### 1. The OS Multiplexing Baseline and Inverted Control Flow (1996 - 2002)

High-performance network services must handle thousands of concurrent TCP connections without dedicating an operating system thread to each socket.
In POSIX environments, synchronous blocking I/O halts the calling thread until data arrives in the kernel socket receive buffer.
Multi-threaded servers reserve a stack per thread and pay kernel context switches under high connection counts.
The reservation is virtual address space, not resident memory: glibc NPTL sizes new thread stacks from the `RLIMIT_STACK` soft limit when it is not unlimited (`pthread_create(3)`; commonly 8 MiB), and a CPython 3.14.6 `threading.Thread` on macOS 27.3 arm64 reports 16789504 bytes (about 16 MiB) from `pthread_get_stacksize_np` (measured), while `select` loops pay no per-connection stack at all.

Operating systems address this through multiplexed I/O system calls: `select(2)`, `poll(2)`, `epoll(7)` (Linux), and `kqueue(2)` (BSD and macOS).
The classical `select(2)` system call checks bitmasks of file descriptors for readability, writability, and exceptional conditions.
However, `select(2)` suffers from two fatal scalability bottlenecks:
First, file descriptor values are bounded by `FD_SETSIZE` (1024 in glibc and in the macOS SDK `sys/_types/_fd_def.h`, `__DARWIN_FD_SETSIZE`); CPython enforces it, and `select.select([5000], [], [], 0)` raises `ValueError: filedescriptor out of range in select()` on CPython 3.14.6, macOS 27.3 arm64 (measured).
Second, the kernel and user space must linearly scan the entire bitmask on every iteration, producing `O(N)` algorithmic complexity where `N` is the highest file descriptor passed in.

```text
Traditional select() / asyncore architecture:

+-------------------------------------------------------------------------+
|                              asyncore.loop()                            |
|                                                                         |
|  1. Inspect socket_map: collect readable() and writable() fds           |
|  2. select.select(r_list, w_list, e_list, timeout)                      |
|  3. Iterate over returned ready descriptors                             |
|  4. Invoke dispatcher.handle_read_event() -> obj.handle_read()          |
|  5. Invoke dispatcher.handle_write_event() -> obj.handle_write()        |
+-------------------------------------------------------------------------+
            |                                         |
            v                                         v
   +------------------+                      +------------------+
   |  Client Socket   |                      |  Server Socket   |
   | (handle_read:    |                      | (handle_accept:  |
   |  buffer chunks)  |                      |  accept new fd)  |
   +------------------+                      +------------------+
```

Sam Rushing wrote `asyncore` (its source header reads "Copyright 1996 by Sam Rushing") as the core of his Medusa asynchronous server, and the module entered the standard library in 1999 (PEP 594 module table, "Added in 1999").
`asyncore` structured asynchronous programming around a module-level dictionary mapping file descriptors to `dispatcher` instances: `socket_map = {}` (CPython 3.11.15 `Lib/asyncore.py`, `socket_map`).
The core loop (`asyncore.loop` calling `asyncore.poll`) called `select.select()` against every registered dispatcher, invoking lifecycle hooks: `handle_read()`, `handle_write()`, `handle_connect()`, `handle_accept()`, and `handle_close()`.
Higher-level streaming was provided by `asynchat`, which buffered raw socket reads and scanned for terminators (such as `\r\n` or fixed byte counts).

The fatal design flaw of `asyncore` was inverted control flow.
Developers could not write sequential logic.
Reading a 100 KB payload required breaking business operations into fragmented callback methods and manually tracking state in object attributes across dozens of select loop iterations.
Furthermore, exception handling was lossy: an exception inside `handle_read()` other than `ExitNow`, `KeyboardInterrupt`, and `SystemExit` was routed to `dispatcher.handle_error()`, which logs a one-line `compact_traceback()` ("uncaptured python exception, closing channel ...") and calls `handle_close()`, so the loop survives but the connection and the stack context are gone (CPython 3.11.15 `Lib/asyncore.py`, `dispatcher.handle_error`).
Due to these limitations, `asyncore` and `asynchat` were deprecated in Python 3.6 and removed entirely in Python 3.12 under PEP 594, with `asyncio` named as the replacement.

### 2. The Reactor Pattern and Twisted Deferreds (2000s)

Twisted, founded by Glyph Lefkowitz and the Twisted Matrix Laboratories team, was a mature multi-protocol framework by its 1.3.0 release (2004-05-14, the oldest entry in Twisted's NEWS file).
Twisted separated the networking mechanism into a Reactor (an event loop implementing `IReactorCore` supporting `epoll`, `kqueue`, and `select`) and protocol logic (`Protocol` and `Transport`).

To eliminate ad-hoc callback spaghetti, Twisted introduced the `Deferred` abstraction (`twisted.internet.defer.Deferred`).
A `Deferred` represents a promise of a future computation result.
Unlike an ECMAScript Promise, where every `.then(onFulfilled, onRejected)` returns a new immutable promise and one promise can fan out to many independent branches, a Twisted `Deferred` is a single mutable object holding one ordered chain of callback-errback pairs:

```text
Twisted Deferred Callback/Errback Processing Chain:

                 Initial Operation Completed
                             |
             +---------------+---------------+
             |                               |
       Result Value                   Failure Object
             |                               |
             v                               v
       [ Callback 1 ]                 [ Errback 1 ]
             |                               |
      Returns Value                   Catches Error
             |                               |
             +---------------+---------------+
                             |
                      Resulting Value
                             |
             +---------------+---------------+
             |                               |
       [ Callback 2 ]                 [ Errback 2 ]
             |                               |
      Raises Exception                 Passes Value
             |                               |
             +---------------+---------------+
                             |
                      Failure Object
                             |
             +---------------+---------------+
             |                               |
       [ Callback 3 ]                 [ Errback 3 ]
             |                               |
        (Skipped)                     Recovers Value
```

A `Deferred` maintains an internal list `self._callbacks: list[_CallbackChain]`, where each `_CallbackChain` is a pair `((callback, args, kwargs), (errback, args, kwargs))` (Twisted 26.10.0 src/twisted/internet/defer.py, `Deferred.__init__` and `_CallbackChain`).
When an asynchronous operation finishes, it invokes `d.callback(result)` or `d.errback(failure)`.
The execution rules govern error propagation and recovery:
1. If the current state is a success value, the next pair's callback (`cb_n`) is executed with that value.
2. If `cb_n` executes successfully, its return value becomes the input for `cb_{n+1}`.
3. If `cb_n` raises an exception, the exception is wrapped in a `twisted.python.failure.Failure` object, and the execution chain immediately skips forward to `eb_{n+1}`.
4. If an errback returns a normal value (recovering from the error), the chain transitions back to the callback track for stage `n+2`.
5. If a callback returns another `Deferred` instance (`inner_d`) that has not fired yet, the outer Deferred calls `pause()`, records `_chainedTo = inner_d`, and appends a single continuation entry (`_continuation()`) to `inner_d._callbacks`; the outer's remaining callbacks stay on the outer and resume when `inner_d` fires; if `inner_d` already has a result, the outer steals that result and keeps running (Twisted 26.10.0 src/twisted/internet/defer.py, `Deferred._runCallbacks`).

Twisted solved callback composition, but sequential control flow remained cumbersome.
Twisted 2.5.0 (2006-12-29, Twisted NEWS) added `twisted.internet.defer.inlineCallbacks`, utilizing the generator enhancements of Python 2.5 (PEP 342).
With `inlineCallbacks`, developers could write sequential code by yielding `Deferred` objects:
When a generator yielded a `Deferred`, the decorator attached `gen.send` and `gen.throw` callbacks to that `Deferred`, resuming the generator when the operation finished.
This established the architectural bridge between promises and generator coroutines.

### 3. Stackful Coroutines via Greenlets and gevent (2009 - 2012)

While Twisted formalized explicit asynchronous callback graphs, an alternative architectural school emerged: stackful coroutines.
Created by Denis Bilenko (first PyPI release `0.9.2` on 2009-07-20), `gevent` built upon the `greenlet` C-extension and `libevent`; current gevent defaults to `libev` on POSIX and `libuv` on Windows (gevent 26.9.0 gevent/_config.py, `Loop`).

A greenlet is a stackful, cooperative micro-thread.
Unlike standard Python threads scheduled preemptively by the operating system kernel, greenlets execute cooperatively inside a single OS thread.
The core mechanism operates at the C CPU architecture level:
When `greenlet.switch()` is called, per-architecture assembly in `slp_switch` spills the callee-saved registers (on arm64: `x19` to `x28`, the frame pointer `x29`, and the link register `x30`) and adjusts the stack pointer, while the part of the current C stack that the target will overwrite is copied into heap memory (greenlet 3.5.6 src/greenlet/platform/switch_aarch64_gcc.h, `slp_switch`; src/greenlet/TStackState.cpp, `StackState::copy_stack_to_heap`).
It then restores the target greenlet's saved stack slice and registers, and the return from `slp_switch` resumes execution in the target greenlet's context.

```text
gevent Cooperative Stack Switching:

User Greenlet (Execution Context A)          gevent Hub Greenlet (libev loop)
+------------------------------------+      +------------------------------------+
| def api_request():                 |      | while True:                        |
|     data = socket.recv(4096)       |      |     libev.ev_run()                 |
|     # Non-blocking socket returns  |      |     # Polls epoll/kqueue           |
|     # EAGAIN / EWOULDBLOCK         |      |     # File descriptor ready!       |
|     hub.wait(socket.read_watcher)  |      |     watcher.callback()             |
|     # C-level stack switch ------> | ---> |     # C-level stack switch ------> |
|                                    |      |                                    |
|     # Resumes here after switch <- | <--- | <----------------------------------+
|     return parse_json(data)        |      +------------------------------------+
+------------------------------------+
```

`gevent` introduced `gevent.monkey.patch_all()`, a runtime metaprogramming function that patches Python's standard library.
At application startup, `patch_all()` calls `patch_socket()` (replacing the `socket` module's items with gevent's cooperative versions), `patch_thread()` ("Replace the standard thread module to make it greenlet-based", so `threading.Thread` starts greenlets rather than OS threads), and `patch_time()` ("Replace `time.sleep` with `gevent.sleep`") among others (gevent 26.9.0 gevent/monkey/__init__.py, `patch_all`, `patch_socket`, `patch_thread`, `patch_time`).
A gevent socket puts the underlying file descriptor in non-blocking mode when it is created (`_socket.socket.setblocking(self._sock, False)`, gevent 26.9.0 gevent/_socket3.py, `socket.__init__`).
If a read cannot be satisfied immediately, the socket waits on a read watcher registered with the gevent Hub, a per-thread greenlet that is the parent of every spawned greenlet, and switches control to the Hub.
The Hub runs its event loop until `epoll` or `kqueue` reports that the descriptor has incoming data, whereupon it switches execution back to the suspended user greenlet.

The operational advantages of gevent were immense: legacy synchronous WSGI applications (such as Django and Flask) could achieve high concurrency without syntax rewrites.
However, gevent introduced severe architectural liabilities:
First, it creates implicit context switches.
Because any function call (such as a database query, logging write, or cache fetch) might internally yield to the Hub, code loses atomicity guarantees.
A developer inspecting a critical section cannot determine whether state invariants will be preserved across two consecutive lines of Python code without knowing whether any sub-call invokes monkey-patched I/O.
Second, C-extensions that execute blocking POSIX calls (such as proprietary database drivers, compression routines, or cryptographic primitives) bypass greenlet monkey-patching and freeze the entire OS thread, starving all other greenlets.
Third, greenlet stack management requires CPU-specific assembly, complicating compilation and debugging across specialized architectures.
Modern API engineering consequently moved away from implicit greenlet switching toward explicit cooperative syntax.

### 4. Generator Trampolines and PEP 380 Delegation (2005 - 2012)

Python generators were introduced in Python 2.2 (PEP 255) as simple iterators yielding sequences of values.
Python 2.5 (PEP 342) expanded generators into coroutines by adding three methods:
1. `gen.send(value)`: passes a value into the generator, which becomes the result of the current `yield` expression.
2. `gen.throw(type, value, traceback)`: raises an exception inside the generator at the current `yield` point (the three-argument form is deprecated since Python 3.12 in favor of `gen.throw(exc)`).
3. `gen.close()`: raises `GeneratorExit` inside the generator to finalize resources.

With PEP 342, frameworks like Tornado (built at FriendFeed and open-sourced by Facebook in 2009) built high-performance asynchronous servers on generator coroutines.
Tornado started with callbacks and the `gen.engine` decorator; Tornado 3.0 (2013-03-29) added `@gen.coroutine`, which "automatically returns a `Future`", made `tornado.gen` "understand Futures", and returned values via `raise gen.Return(value)` because Python 2 generators could not `return` a value (Tornado 3.0 release notes).
In that model a generator yielded a `Future`, and the framework's `Runner` attached a done callback to it; when I/O completed, the runner sent `future.result()` back into the generator.

However, generator coroutines suffered from a crippling syntactic limitation: delegation to subgenerators.
If coroutine `A` needed to call coroutine `B`, it could not simply invoke `B()`.
A naive forwarding loop failed completely:

```python
# The broken naive delegation pattern before PEP 380:
for item in subgenerator():
  yield item
```

This naive loop exhibited four critical defects:
1. It could not forward values passed via `send()` from the outer caller to the inner subgenerator.
2. It could not inject exceptions thrown via `throw()` into the subgenerator.
3. It could not forward `close()` signals to ensure deterministic teardown of the subgenerator.
4. Generators could not return values using `return value`.
In Python 2.x, writing `return value` inside a generator caused a `SyntaxError: 'return' with argument inside generator`.

To solve this, Greg Ewing authored PEP 380 ("Syntax for Delegating to a Subgenerator", created 2009-02-13), introduced in Python 3.3.
PEP 380 introduced the `yield from EXPR` expression and specified its semantics as a 39-line Python expansion in the PEP's Formal Semantics section (reproduced below byte for byte apart from 2-space indentation):

```python
# Formal equivalence of RESULT = yield from EXPR (PEP 380):
_i = iter(EXPR)
try:
  _y = next(_i)
except StopIteration as _e:
  _r = _e.value
else:
  while 1:
    try:
      _s = yield _y
    except GeneratorExit as _e:
      try:
        _m = _i.close
      except AttributeError:
        pass
      else:
        _m()
      raise _e
    except BaseException as _e:
      _x = sys.exc_info()
      try:
        _m = _i.throw
      except AttributeError:
        raise _e
      else:
        try:
          _y = _m(*_x)
        except StopIteration as _e:
          _r = _e.value
          break
    else:
      try:
        if _s is None:
          _y = next(_i)
        else:
          _y = _i.send(_s)
      except StopIteration as _e:
        _r = _e.value
        break
RESULT = _r
```

PEP 380 established two critical architectural invariants:
First, it permitted generators to return values using `return expr`, which PEP 380 defines as "semantically equivalent to `raise StopIteration(value)`" "except that, as currently, the exception cannot be caught by except clauses within the returning generator".
The delegating generator catches `StopIteration` and extracts the return payload from `_e.value`.
Second, it established a direct, bidirectional communication channel between the outer caller and the innermost subgenerator.
Values supplied to `send()` bypass the delegating generator and land directly in the subgenerator; exceptions thrown via `throw()` are injected directly into the subgenerator's active frame.
This provided the foundational substrate for standardized asynchronous coroutines.

### 5. Standardizing Asynchronous I/O: PEP 3156 and asyncio (2012 - 2015)

On 2012-12-12, Guido van Rossum created PEP 3156 ("Asynchronous IO Support Rebooted: the 'asyncio' Module"), code-named Tulip; the PEP header lists `Python-Version: 3.3`, and the `asyncio` package first shipped in the Python 3.4 standard library (provisionally).
PEP 3156 unified the fragmented async ecosystem (Twisted, Tornado, gevent) by establishing a standardized runtime in the standard library.

The architecture rested on four core abstractions:
1. `AbstractEventLoop`: manages scheduling (`call_soon`, `call_later`), I/O watchers (`add_reader`, `add_writer`), and OS signals.
CPython provided two concrete implementations: `SelectorEventLoop` (based on the `selectors` module wrapping `epoll`, `kqueue`, or `select`) and `ProactorEventLoop` (Windows I/O Completion Ports).
2. `Future`: represents an eventual result, maintaining states (`PENDING`, `CANCELLED`, `FINISHED`, still the string constants `_PENDING`, `_CANCELLED`, `_FINISHED` in CPython 3.14.6 `Lib/asyncio/base_futures.py`) and a list of done callbacks.
3. `Task`: a concrete subclass of `Future` that wraps and drives a coroutine.
4. `@asyncio.coroutine`: a decorator that designated a generator as an asyncio-compatible coroutine.

```text
CPython 3.4.0 asyncio.Task._step Driving a Generator Coroutine:

     Task._step(value=None, exc=None)
               |
               v
      next(coro) / coro.send(value) / coro.throw(exc)  -- (runs until yield)
               |
               v
     Yields Future Object
               |
               v
     Future.add_done_callback(self._wakeup)
               |
    [Parks in Event Loop]
               |
               v
     I/O Finishes: Future.set_result(data)
               |
               v
     Loop runs done callback: self._wakeup(future)
               |
               v
     _wakeup calls self._step(data, None) directly
               |
               +-------------------> Loops until StopIteration(result)
```

Inside `asyncio.tasks.Task`, the execution engine was the private `_step(self, value=None, exc=None)` method (CPython 3.4.0 `Lib/asyncio/tasks.py`, `Task._step`; CPython 3.14.6 has `Task.__step(self, exc=None)` and `Task.__wakeup` in the pure-Python fallback, and the default `asyncio.Task` is the C accelerator `_asyncio.Task`).
When initialized, a `Task` scheduled its initial execution: `self._loop.call_soon(self._step)`.
Upon execution, `_step` called `coro.throw(exc)` if an exception was pending, `coro.send(value)` if a value was pending, and `next(coro)` otherwise.
If the coroutine yielded a `Future` (with `_blocking` set by `Future.__iter__`), the task attached a completion callback: `result.add_done_callback(self._wakeup)`.
When the future completed, the event loop ran its done callbacks, and `_wakeup` read `future.result()` and called `self._step(value, None)`, or `self._step(None, exc)` if the result raised.
When the coroutine completed, the generator raised `StopIteration(return_value)`, which `_step` caught, transitioning the `Task` future to `FINISHED` with `self.set_result(exc.value)`.

Despite its success, PEP 3156 exposed three major architectural problems:
1. Syntactic confusion: coroutines and data generators shared identical syntax (`def` and `yield from`).
A function yielding a sequence of numbers and a function performing non-blocking network I/O were indistinguishable by static inspection.
2. Silent failure: if a developer called an `@asyncio.coroutine` function without `yield from`, the function call silently created a generator object without executing its body.
Outside asyncio debug mode, the generator was silently garbage-collected, and the network operation never ran; only with `PYTHONASYNCIODEBUG` set did the `CoroWrapper` debug shim log "Coroutine %r defined at %s:%s was never yielded from" (CPython 3.4.0 `Lib/asyncio/tasks.py`, `CoroWrapper`).
3. Refactoring friction: converting a synchronous function into an asynchronous one required introducing `yield from`, altering generator iteration semantics.

### 6. First-Class Language Coroutines: PEP 492 and Beyond (2015 - 2021)

To permanently separate coroutines from generator iteration, Yury Selivanov authored PEP 492 ("Coroutines with async and await syntax"), introduced in Python 3.5.
PEP 492 elevated coroutines into a first-class language concept with dedicated grammar: `async def` and `await`.

At the CPython runtime level, calling an `async def` function produces a `PyCoroObject` of type `PyCoro_Type` rather than a `PyGenObject`; both types are implemented in `Objects/genobject.c` (there is no `Objects/coroutineobject.c`), and in 3.14 their structs share the `_PyGenObject_HEAD` macro (CPython 3.14.6 `Include/internal/pycore_interpframe_structs.h`, `struct _PyCoroObject`).
The CPython compiler flags the code object with `CO_COROUTINE` (`#define CO_COROUTINE 0x0080` in CPython 3.14.6 `Include/cpython/code.h`).
The runtime enforces strict boundaries:
- `await` expressions are syntactically invalid outside of `async def` functions.
- `yield from` expressions inside an `async def` function raise a `SyntaxError`.
- Only an "awaitable" object can be evaluated by `await`.

An awaitable is an object that implements the `__await__()` magic method returning an iterator (or at the C API level, an object whose type specifies `tp_as_async->am_await`).
Native coroutines, `asyncio.Future`, and `asyncio.Task` are all awaitables.

```text
CPython 3.14.6 PyCoroObject Layout (_PyGenObject_HEAD(cr)) and Awaitable Pipeline:

+-------------------------------------------------------------+
|                 struct _PyCoroObject                        |
|                                                             |
|  PyObject_HEAD                                              |
|  cr_weakreflist          -> weak reference list             |
|  cr_name, cr_qualname    -> coroutine names                 |
|  cr_exc_state            -> _PyErr_StackItem                |
|  cr_origin_or_finalizer  -> creation origin (debug)         |
|  cr_hooks_inited, cr_closed, cr_running_async  (char flags) |
|  cr_frame_state          -> int8_t, FRAME_CREATED at birth  |
|  cr_iframe               -> embedded _PyInterpreterFrame    |
+-------------------------------------------------------------+
  (cr_frame and cr_code are computed attributes, not fields)
               |
               v
      await awaitable_expr
               |
               v
  1. GET_AWAITABLE: a native coroutine is used as is;
     otherwise type(o)->tp_as_async->am_await(o) (__await__)
     must return an iterator
  2. LOAD_CONST None; SEND -> YIELD_VALUE hands the yielded
     value (for asyncio, a Future) up to Task.__step
  3. END_SEND when the awaited iterator raises StopIteration
```

The opcode sequence is measured: `dis.get_instructions` on `async def awaiter(x): return await x` under CPython 3.14.6 yields `RETURN_GENERATOR, POP_TOP, RESUME, LOAD_FAST_BORROW, GET_AWAITABLE, LOAD_CONST, SEND, YIELD_VALUE, RESUME, JUMP_BACKWARD_NO_INTERRUPT, END_SEND, RETURN_VALUE, CLEANUP_THROW, JUMP_BACKWARD_NO_INTERRUPT, CALL_INTRINSIC_1, RERAISE`.

PEP 492 made the silent abandonment bug visible.
In `Objects/genobject.c`, the finalizer `_PyGen_Finalize` checks whether the object's code has `CO_COROUTINE` and its `gi_frame_state == FRAME_CREATED`, meaning the coroutine was created but never started, and if so calls `_PyErr_WarnUnawaitedCoroutine` (CPython 3.14.6 Objects/genobject.c, `_PyGen_Finalize`).
That calls `warnings._warn_unawaited_coroutine`, which formats `f"coroutine '{coro.__qualname__}' was never awaited\n"` (CPython 3.14.6 Lib/_py_warnings.py, `_warn_unawaited_coroutine`), so the visible warning is:
`RuntimeWarning: coroutine 'api_call' was never awaited`.
A coroutine that started and was then abandoned while suspended does not get this warning; the finalizer calls `gen_close` instead, raising `GeneratorExit` at its suspension point.

Subsequent PEPs completed the asynchronous language substrate:
- PEP 525 (Python 3.6): Asynchronous Generators (`async def` containing `yield`), which implement the `__aiter__()` and `__anext__()` asynchronous iteration protocol that PEP 492 had defined, backed by `PyAsyncGenObject`.
- PEP 530 (Python 3.6): Asynchronous Comprehensions, permitting `[await f(x) async for x in async_iter()]`.
- PEP 567 (Python 3.7): Context Variables (`contextvars.ContextVar`).
Standard thread-local storage (`threading.local`) breaks down in asynchronous event loops because hundreds of concurrent tasks share a single OS thread.
PEP 567 introduced `contextvars.Context`, an immutable mapping that is copied (cheaply, as a persistent hash array mapped trie) when a task is created, so context changes (such as request IDs, authentication tokens, and OpenTelemetry trace spans) propagate from parent to child task without bleeding into concurrent sibling coroutines.

### 7. Structured Concurrency and asyncio.TaskGroup (2018 - 2026)

Even with `async`/`await`, asynchronous Python suffered from severe reliability failures rooted in unstructured concurrency.
On 2018-04-25, Nathaniel J. Smith published the essay "Notes on structured concurrency, or: Go statement considered harmful", built around the nursery construct of his Trio library.

Smith argued that unstructured spawn primitives - his examples are `go myfunc()` in Go, `pthread_create` in C, `spawn` in Erlang, `threading.Thread(target=myfunc).start()` in Python, and `asyncio.create_task(myfunc())` in asyncio - are the concurrent equivalent of the obsolete `goto` statement.
In classical programming, structured control flow (`if`, `while`, `function call`) guarantees a single entry point and a single exit point.
When function `foo()` calls function `bar()`, the developer is guaranteed that when `foo()` resumes, `bar()` has completed all its work and released its resources.

Unstructured concurrency destroys this contract.
When a coroutine executes `asyncio.create_task(background_work())`, it launches a background task that escapes the calling lexical scope.
This architecture produces three catastrophic failure modes:
1. Orphan task leakage: if the parent coroutine encounters an error or is cancelled, the background task continues executing invisibly.
It consumes memory, holds database connections, and executes network I/O against invalid state.
2. Lost exceptions: if an unawaited background task raises an exception, the exception cannot propagate to the parent.
It surfaces only when the `Task` is garbage-collected, as a "Task exception was never retrieved" report to the loop exception handler (logged to stderr by default), while the application proceeds as if the operation succeeded.
3. Broken cancellation graphs: teardown becomes non-deterministic.
A request handler cannot reliably release temporary disk files, flush buffers, or close sockets because background tasks may still be accessing them.

The classic standard library mitigation was `asyncio.gather(*tasks, return_exceptions=False)`.
However, `asyncio.gather` exhibits an asymmetric failure trap:
If task `A` raises an exception, `asyncio.gather` immediately wakes up and re-raises that exception to the caller.
Crucially, `gather` does NOT cancel surviving tasks `B` and `C`: the documentation states that "Other awaitables in the aws sequence won't be cancelled and will continue to run".
Tasks `B` and `C` remain executing in the background as orphans, leaking resources while the caller handles task `A`'s failure.

```text
Unstructured gather vs Structured TaskGroup Failure Behavior:

asyncio.gather(task_a, task_b)                  async with asyncio.TaskGroup() as tg:
                                                    tg.create_task(task_a)
                                                    tg.create_task(task_b)

  task_a: FAILS (raises ValueError)               task_a: FAILS (raises ValueError)
    |                                               |
    v                                               v
  gather immediately raises ValueError to caller  TaskGroup catches error, enters _abort()
    |                                               |
    v                                               v
  task_b CONTINUES RUNNING AS AN ORPHAN!          TaskGroup CANCELS task_b
  (Leaking memory, sockets, DB connections)        |
                                                    v
                                                  TaskGroup AWAITS task_b cleanup
                                                    |
                                                    v
                                                  Raises ExceptionGroup([ValueError])
```

To resolve this, Python 3.11 shipped two complementary pieces:
1. PEP 654 ("Exception Groups and except*", Irit Katriel, Yury Selivanov, Guido van Rossum): introduced `ExceptionGroup` and `BaseExceptionGroup`, enabling Python to represent multiple concurrent exceptions in a hierarchical tree.
It introduced the `except* ExceptionType` syntax, allowing exception handlers to catch and split matching subsets of errors while propagating unhandled exceptions.
2. `asyncio.TaskGroup`: a structured concurrency context manager, which has no PEP of its own ("Added the TaskGroup class ... Contributed by Yury Selivanov and others in gh-90908", What's New in Python 3.11).

Inside CPython (CPython 3.14.6 `Lib/asyncio/taskgroups.py`, `TaskGroup`), `TaskGroup` enforces four invariants:
1. Lexical encapsulation: no child task spawned via `tg.create_task()` outlives the `async with TaskGroup()` block, as long as the body only spawns through `tg` (a bare `asyncio.create_task()` inside the block is not tracked).
2. Sibling cancellation on failure: if a child task raises, `TaskGroup._on_task_done` records the error and, unless the group is already aborting, calls `self._abort()`, sets `self._parent_cancel_requested = True`, and calls `self._parent_task.cancel()` so the block body stops at its next `await`.
`_abort()` sets `self._aborting = True` and calls `t.cancel()` on every task in `self._tasks` that is not done.
3. Mandatory cleanup barrier: upon exiting the block, `_aexit` loops `while self._tasks:` awaiting an internal completion future (`self._on_completed_fut`) until every child task has exited and executed its `finally` blocks.
4. Error aggregation: non-cancellation exceptions from child tasks, plus a non-`CancelledError` exception from the block body, are collected in `self._errors` and raised as `BaseExceptionGroup('unhandled errors in a TaskGroup', self._errors)`, whose constructor returns an `ExceptionGroup` when every member is an `Exception`; `KeyboardInterrupt` and `SystemExit` are re-raised bare instead (`_is_base_error`).

### 8. The Modern CPython TaskGroup Runtime Evolution (3.12 - 3.15)

Between Python 3.12 and Python 3.15, CPython maintainers refined `asyncio.TaskGroup` to resolve edge-case bugs and race conditions; every statement below was checked by diffing `Lib/asyncio/taskgroups.py` across the installed CPython 3.12.13, 3.13.18, 3.14.6, 3.14.10, and 3.15.2 (and 3.12.16 at its GitHub tag) (as of 2026-11):

#### Python 3.12: Removal of asyncore and Eager Task Execution
Python 3.12 finalized PEP 594, permanently removing `asyncore` and `asynchat` from the standard library.
Concurrently, Python 3.12 introduced eager task execution via `asyncio.eager_task_factory` and `asyncio.create_eager_task_factory()` ("making some use-cases 2x to 5x faster", gh-102853, gh-104140, gh-104138, What's New in Python 3.12).
Traditional `create_task()` always schedules the coroutine onto the event loop's ready queue via `call_soon`, requiring an extra loop tick even if the coroutine could complete immediately (such as reading an in-memory cache).
Eager task execution executes the coroutine's first step immediately inside `create_task()`.
If the coroutine finishes synchronously without awaiting pending I/O, it returns a completed task without scheduling loop overhead.

#### Python 3.13: Cancel-Count Preservation (gh-116720)
gh-116720 is titled "Nested TaskGroup can silently swallow cancellation request from parent TaskGroup".
If a child task failed, `TaskGroup` cancelled the parent task and flagged `self._parent_cancel_requested = True`.
In 3.12 (3.12.13 and 3.12.16 sources are identical), `_aexit` called `self._parent_task.uncancel()` near its top, before entering `while self._tasks:` to await child task completion.
When two nested task groups both had a failing child at the same time, the inner group's early `uncancel()` consumed the outer group's cancellation request, and the outer group could hang.
CPython 3.13 moved the `uncancel()` call after the wait loop and, when the group must raise an exception group while the parent is being cancelled from outside, re-issues the cancellation (What's New in Python 3.13: "it will now call the parent task's cancel() method ... so the cancellation is not lost", "task groups now preserve the cancellation count"):
```python
# Simplified excerpt (2-space indent) of CPython 3.13.18 Lib/asyncio/taskgroups.py, TaskGroup._aexit
if self._parent_task.cancelling():
  self._parent_task.uncancel()
  self._parent_task.cancel()
```
The fix was not backported to 3.12.

#### Python 3.14: Task Parameter Forwarding and Introspection Trees
Python 3.14 changed the signature from `create_task(self, coro, *, name=None, context=None)` to `create_task(self, coro, **kwargs)`, forwarding every keyword to `self._loop.create_task` and thus to custom task factories (gh-128307; the change briefly appeared in 3.13.3 and was reverted in 3.13, per What's New in Python 3.13).
To support the new `python -m asyncio ps` and `pstree` call-graph tools, 3.14 records the parent-child edge with `futures.future_add_to_awaited_by(task, self._parent_task)` in `create_task` and removes it with `futures.future_discard_from_awaited_by` in `_on_task_done`.
Two neighbouring fixes are often misattributed to 3.14: gh-128550 ("TaskGroup fails to cancel tasks pending creation, if that task starts a failing task", fixed by always adding the done callback even for eagerly completed tasks) and gh-128552 (a reference cycle `task.exception().__traceback__ -> TaskGroup.create_task -> task`, broken by `del task` in a `finally` inside `create_task`) were both closed on 2025-01-21 and are present in the 3.12.13 and 3.13.18 sources as well.

#### Python 3.15: Explicit Group Cancellation and GeneratorExit Handling
Python 3.15 introduced `TaskGroup.cancel()` (gh-108951, "Contributed by John Belmonte in gh-127214", What's New in Python 3.15) (as of 2026-11).
Previously, ending a task group early required boilerplate such as an extra task raising a custom exception that was then suppressed outside the group.
If called before `__aenter__`, `cancel()` only sets `self._cancel_on_enter = True`, and `__aenter__` then calls `self.cancel()`; after entry it calls `_abort()` on the children and, unless already requested, sets `_parent_cancel_requested` and cancels the parent (body) task; it is a no-op once the group has exited.
Because `_parent_cancel_requested` makes `_aexit` call `uncancel()`, and `_aexit` in 3.15 ends with `return True`, the context manager exits "*without* `asyncio.CancelledError` being raised" (docstring of CPython 3.15.2 `TaskGroup.cancel`).
Python 3.15 also special-cases `GeneratorExit`: when the *only* error is a `GeneratorExit` from the group's body, as when an async generator holding a `TaskGroup` is closed with `aclose()`, `_aexit` re-raises that `GeneratorExit` instead of wrapping it in a `BaseExceptionGroup`, so the generator's finalization completes while child errors are still never swallowed.
3.15.2 additionally carries two fixes marked in the source: gh-155418 ("`asyncio.TaskGroup` hangs on cancel with eager task factory", `create_task` now cancels the new task when its eager first step already put the group into the aborting state, "an eager task can cancel the group before joining _tasks") and gh-155433 ("`asyncio.TaskGroup` swallows cancellations coming from outside of it", `_aexit` keeps a `pending_cancellation_error` and re-raises it when the remaining cancellation is not the group's own).

## Numbers and limits

The performance and scalability bounds of Python asynchronous runtimes are dictated by operating system limits, frame memory allocations, and scheduling latency.

| Architectural Metric | asyncore / select (1999) | Twisted Deferred | gevent Greenlet (gevent 26.9.0, greenlet 3.5.6) | asyncio Tasks (CPython 3.14.6) | asyncio + uvloop 0.23.0 | Primary Source / Measurement Reference |
|---|---|---|---|---|---|---|
| Max file descriptors per loop | `FD_SETSIZE` = 1024; CPython raises `ValueError: filedescriptor out of range in select()` for fd 5000 (measured) | Reactor-dependent: the `select` reactor inherits `FD_SETSIZE`, `epoll` and `kqueue` reactors are bounded by `RLIMIT_NOFILE` | `RLIMIT_NOFILE` (libev on POSIX, libuv on Windows) | `RLIMIT_NOFILE` (`selectors.DefaultSelector` is `KqueueSelector` on macOS, measured) | `RLIMIT_NOFILE` (libuv) | macOS SDK `sys/_types/_fd_def.h`; `select(2)`; gevent 26.9.0 gevent/_config.py, `Loop` |
| Readiness cost per wait | `O(highest fd)` bitmap scan | Reactor-dependent | `O(ready events)` | `O(ready events)` | `O(ready events)` | `select(2)`, `epoll(7)`, `kqueue(2)` |
| Per-unit object size (`sys.getsizeof`, shallow) | Not measured (module removed in 3.12) | Not measured (Twisted not installed in the lab venv) | `greenlet.greenlet` 56 B, `gevent.Greenlet` 160 B, excluding the heap copy of the saved C stack slice | coroutine 184 B, `_asyncio.Task` 200 B | 200 B (uvloop's `create_task` returns the same `_asyncio.Task`) | Measured, see below |
| Thread baseline | 1 OS thread | 1 OS thread per reactor | 1 OS thread per Hub | 1 OS thread per loop | 1 OS thread per loop | Design of each runtime |
| Resume latency, 100 tasks x 1000 yields, 5 runs | Not measured | Not measured | 860 to 1312 ns per `gevent.sleep(0)` resume (median 1066) | 623 to 633 ns per `asyncio.sleep(0)` resume (median 624) | 455 to 815 ns per `asyncio.sleep(0)` resume (median 479) | Measured, see below |
| Sibling failure behavior | `handle_error()` logs and closes that channel; loop continues | Failure routed to the next errback | Hub `handle_error` prints the traceback; siblings keep running | Orphans keep running (`gather`) / siblings cancelled (`TaskGroup`) | Same as asyncio (same `TaskGroup`) | CPython 3.11.15 `Lib/asyncore.py`; gevent 26.9.0 gevent/hub.py, `Hub.handle_error`; CPython 3.14.6 `Lib/asyncio/taskgroups.py` |
| Exception representation | Single exception | `twisted.python.failure.Failure` | Single exception | `ExceptionGroup` (PEP 654) | `ExceptionGroup` (PEP 654) | PEP 654 |
| Async-safe context tracking | None (module state) | `twisted.python.context` | `gevent.local.local` | `contextvars.ContextVar` | `contextvars.ContextVar` | PEP 567 |

Measurements: macOS 27.3 (Darwin 27.3.0) arm64, CPython 3.14.6 from uv (`labs/.venv/bin/python -I`), gevent 26.9.0, greenlet 3.5.6, uvloop 0.23.0, measured 2026-11-26 with a throwaway probe script that is not part of the lab.
Sizes are `sys.getsizeof()` of a fresh object and do not include referenced objects.
Latency is wall time from `time.perf_counter_ns()` around 100 concurrent tasks (or greenlets) each yielding 1000 times through `asyncio.sleep(0)` (or `gevent.sleep(0)`) inside one `TaskGroup` (or `gevent.joinall`), divided by 100000; it includes scheduling and the sleep call, not just the raw switch, and the gevent and uvloop spreads show the run-to-run noise of an unpinned laptop.
`FD_SETSIZE` is a compile-time constant of 1024 in glibc and in the macOS SDK, bounding classical `select()` loops.

## Portability

The portability matrix traces feature availability, deprecations, and behavior shifts across the supported CPython releases, server implementations, and threading runtimes.

| Runtime / Platform Environment | asyncore / asynchat Support | PEP 380 (yield from) | PEP 492 (async / await) | asyncio.TaskGroup Support | TaskGroup Cancel-Count Stabilization | Free-Threaded Safe (PEP 703) |
|---|---|---|---|---|---|---|
| CPython 3.12.13 (3.12.16 `taskgroups.py` identical at its tag) | Removed (PEP 594) | Available | Available | Available since 3.11; gh-128550 and gh-128552 fixes present | Pre-fix ordering: `uncancel()` before the wait loop (gh-116720 not backported) | No free-threaded build (PEP 703 starts in 3.13) |
| CPython 3.13.18 | Removed (PEP 594) | Available | Available | Available; `create_task(coro, *, name=None, context=None)` | Fixed (gh-116720) | Experimental free-threaded build (`python3.13t`, PEP 703) |
| CPython 3.14.6 (workspace) and 3.14.10 (`taskgroups.py` identical) | Removed (PEP 594) | Available | Available | `create_task(coro, **kwargs)` (gh-128307), `awaited_by` call-graph edges | Fixed | Supported free-threaded build (`python3.14t`, PEP 779) |
| CPython 3.15.2 | Removed (PEP 594) | Available | Available | Adds `TaskGroup.cancel()` (gh-108951) and `GeneratorExit` passthrough | Fixed, plus gh-155418 and gh-155433 | Free-threaded `python3.15t` not run here (only 3.15.0b3t is installed) |
| PyPy 3.11 (v7.3.20 or later; v7.3.23 released 2026-05-26) | Present but deprecated (3.11 stdlib; removal came in 3.12) | Available | Available | Available (3.11 stdlib `TaskGroup`); gh-128550 and gh-128552 fixes absent from `lib-python/3/asyncio/taskgroups.py` at `release-pypy3.11-v7.3.23` | Pre-fix ordering, as in CPython 3.12 | GIL (no free-threaded PyPy) |
| Uvicorn 0.54.0 | N/A | N/A | ASGI apps are `async def` callables driven by asyncio or uvloop | Uses the interpreter's `TaskGroup` unchanged | Interpreter-dependent | Not run here |
| Granian 2.8.7 | N/A | N/A | Rust HTTP server driving a Python event loop (`Loops`: `auto`, `asyncio`, `rloop`, `uvloop`, `winloop`) | Uses the interpreter's `TaskGroup` unchanged | Interpreter-dependent | Not run here |

Rows are proven by reading each interpreter's `Lib/asyncio/taskgroups.py` (installed copies, or the GitHub tag for 3.12.16 and PyPy) and the What's New pages; the lab itself was run only on the CPython 3.14.6 workspace interpreter, because lab matrix runs are paused (2026-11-11).
HTTP/1.1, HTTP/2, and HTTP/3 do not change any behavior in this note: task-group semantics live entirely inside the interpreter, above the server's protocol layer.

Under free-threaded CPython builds (PEP 703, `python3.13t`, `python3.14t`, `python3.15t`), event loops remain strictly per-thread abstractions.
While the Global Interpreter Lock is disabled for CPU concurrency, an `asyncio.AbstractEventLoop` instance is NOT thread-safe: scheduling coroutines across OS threads requires explicit dispatch through `loop.call_soon_threadsafe()`.

## Worked example

The worked example demonstrates the evolutionary stages in runnable code:
1. `SelectDispatcher`: a manual non-blocking read/write dispatcher using an explicit socket map.
2. `SimpleDeferred`: an explicit callback/errback chain supporting dynamic error recovery and chained inner deferreds.
3. `YieldFromFuture` and `run_generator_coroutine`: a generator coroutine trampoline driving subgenerators and bidirectional exception injection via PEP 380 and PEP 3156.
4. `unstructured_worker_leak` vs `structured_worker_nursery`: a side-by-side comparison proving that `asyncio.gather` abandons failed siblings while `asyncio.TaskGroup` cancels siblings, awaits cleanup, and raises `ExceptionGroup`.

The implementation is defined in [implementation](../labs/src/api_labs/f23_history_and_primary_sources/async_evolution.py) and verified by [test](../labs/tests/f23_history_and_primary_sources/test_history_of_async_python_select_twisted_tornado_gevent_yield_from_and_asyncio.py).

```python
# Verbatim excerpt: SimpleDeferred._run_callbacks, lines 132-182 of
# labs/src/api_labs/f23_history_and_primary_sources/async_evolution.py
    def _run_callbacks(self) -> None:
        while self._callbacks:
            cb, eb = self._callbacks.pop(0)
            try:
                if self._is_error:
                    if not isinstance(self._result, Exception):
                        raise TypeError("Expected exception in error branch")
                    self._result = eb(self._result)
                    self._is_error = False
                else:
                    self._result = cb(self._result)

                # Chaining: if callback returns a Deferred, pause until it fires
                if isinstance(self._result, SimpleDeferred):
                    inner_d = self._result

                    def make_success_handler(
                        remaining_cb: list[tuple[Callable[[Any], Any], Callable[[Exception], Any]]],
                    ) -> Callable[[Any], Any]:
                        def on_inner_success(val: Any) -> Any:
                            self._result = val
                            self._is_error = False
                            self._callbacks = remaining_cb
                            self._run_callbacks()
                            return val

                        return on_inner_success

                    def make_error_handler(
                        remaining_cb: list[tuple[Callable[[Any], Any], Callable[[Exception], Any]]],
                    ) -> Callable[[Exception], Any]:
                        def on_inner_error(err: Exception) -> Any:
                            self._result = err
                            self._is_error = True
                            self._callbacks = remaining_cb
                            self._run_callbacks()
                            return err

                        return on_inner_error

                    remaining = self._callbacks
                    self._callbacks = []
                    inner_d.add_callbacks(
                        make_success_handler(remaining),
                        make_error_handler(remaining),
                    )
                    break

            except Exception as e:
                self._result = e
                self._is_error = True
```

```python
# Verbatim excerpt: run_generator_coroutine, lines 227-255 of the same file
def run_generator_coroutine[T](
    gen: Generator[YieldFromFuture, Any, T],
) -> YieldFromFuture:
    """Drive a generator-based coroutine using PEP 342 / PEP 380 bi-directional protocol.

    Emulates CPython asyncio.Task._step mechanics from Python 3.4.
    """
    final_future = YieldFromFuture()

    def step(next_value: Any = None, exc: Exception | None = None) -> None:
        try:
            yielded_fut = gen.throw(exc) if exc is not None else gen.send(next_value)

            def on_done(fut: YieldFromFuture) -> None:
                try:
                    res = fut.result()
                    step(next_value=res)
                except Exception as ex:
                    step(exc=ex)

            yielded_fut.add_done_callback(on_done)

        except StopIteration as stop:
            final_future.set_result(stop.value)
        except Exception as ex:
            final_future.set_exception(ex)

    step()
    return final_future
```

Execution output captured on 2026-11-26 under CPython 3.14.6 (uv) on macOS 27.3 (Darwin 27.3.0) arm64, run once from `labs/` (absolute paths shortened to `...`):

```text
$ uv run --frozen pytest tests/f23_history_and_primary_sources/test_history_of_async_python_select_twisted_tornado_gevent_yield_from_and_asyncio.py -v -p no:cacheprovider
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- .../labs/.venv/bin/python
hypothesis profile 'default'
rootdir: .../labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 7 items

tests/f23_history_and_primary_sources/test_history_of_async_python_select_twisted_tornado_gevent_yield_from_and_asyncio.py::test_select_dispatcher_lifecycle PASSED [ 14%]
tests/f23_history_and_primary_sources/test_history_of_async_python_select_twisted_tornado_gevent_yield_from_and_asyncio.py::test_deferred_callbacks_and_errback_recovery PASSED [ 28%]
tests/f23_history_and_primary_sources/test_history_of_async_python_select_twisted_tornado_gevent_yield_from_and_asyncio.py::test_pep380_yield_from_trampoline_and_stopiteration PASSED [ 42%]
tests/f23_history_and_primary_sources/test_history_of_async_python_select_twisted_tornado_gevent_yield_from_and_asyncio.py::test_pep380_exception_throw_propagation PASSED [ 57%]
tests/f23_history_and_primary_sources/test_history_of_async_python_select_twisted_tornado_gevent_yield_from_and_asyncio.py::test_unstructured_gather_leaks_orphans PASSED [ 71%]
tests/f23_history_and_primary_sources/test_history_of_async_python_select_twisted_tornado_gevent_yield_from_and_asyncio.py::test_structured_taskgroup_cancels_siblings_and_gathers_errors PASSED [ 85%]
tests/f23_history_and_primary_sources/test_history_of_async_python_select_twisted_tornado_gevent_yield_from_and_asyncio.py::test_structured_taskgroup_cancellation_preservation PASSED [100%]

============================== 7 passed in 0.27s ===============================
```

## Pitfalls

> [!warning] Pitfall 1: Unstructured Concurrency Orphan Leakage via `asyncio.gather`
>
> Trigger: invoking `await asyncio.gather(t1, t2, return_exceptions=False)` when `t1` and `t2` are independent network requests and `t1` fails with an unhandled exception.
> Symptom: `gather` immediately unblocks and raises `t1`'s exception to the caller, while `t2` continues running unmonitored in the background, consuming socket descriptors and executing state-modifying database transactions against an aborted workflow.
> Fix: replace `asyncio.gather` with `async with asyncio.TaskGroup() as tg:` and create both tasks with `tg.create_task()`; if `t1` fails, `TaskGroup` immediately cancels `t2` and awaits its teardown before raising `ExceptionGroup` (tasks created with a bare `asyncio.create_task()` are not tracked by the group).

> [!warning] Pitfall 2: Discarding Background Tasks to Garbage Collection
>
> Trigger: calling `asyncio.create_task(background_work())` without storing a persistent reference in a running set or data structure.
> Symptom: the asyncio documentation warns that "The event loop only keeps weak references to tasks. A task that isn't referenced elsewhere may get garbage collected at any time, even before it's done"; when that happens mid-execution, the work stops partway and the only trace is a "Task was destroyed but it is pending!" report to the loop exception handler (CPython 3.14.6 `Lib/asyncio/tasks.py`, `Task.__del__`).
> Fix: maintain a strong reference set (`background_tasks = set()`), add the task upon creation (`background_tasks.add(task)`), and discard it in a done callback (`task.add_done_callback(background_tasks.discard)`), or manage it via a lifespan-scoped `TaskGroup`.

> [!warning] Pitfall 3: Inadvertent Event Loop Starvation via CPU-Bound or Blocking Calls
>
> Trigger: executing a synchronous blocking operation (such as `requests.get()`, `time.sleep()`, heavy JSON deserialization via standard `json`, or cryptographic hashing) directly inside an `async def` route handler.
> Symptom: the entire OS thread freezes for the duration of the call, preventing the event loop from servicing network timers, ping frames, or concurrent client I/O, leading to severe latency spikes and connection timeouts across all tenants.
> Fix: offload blocking operations to worker thread pools via `await asyncio.to_thread(blocking_func, *args)` or dedicated multiprocessing queues.

> [!warning] Pitfall 4: Swallowing `asyncio.CancelledError` inside Try/Except Blocks
>
> Trigger: wrapping an asynchronous operation in a broad exception handler (`except BaseException:`, bare `except:`, or `except asyncio.CancelledError:`) without re-raising `CancelledError`.
> Symptom: structured concurrency cancellation signals are intercepted and swallowed, causing `TaskGroup` or task cancellation timeouts to hang indefinitely as the coroutine refuses to terminate.
> Fix: never catch `BaseException` without re-raising, and never catch `asyncio.CancelledError` without re-raising it (or calling `uncancel()` deliberately); since Python 3.8, `CancelledError` subclasses `BaseException` rather than `Exception` (asyncio exceptions documentation, "Changed in version 3.8"), so plain `except Exception:` no longer swallows it, but code written for 3.7 or earlier, or `except BaseException:` and bare `except:` clauses, still does.

> [!warning] Pitfall 5: Catching `ExceptionGroup` with Classical `except` Syntax
>
> Trigger: using a traditional `try: ... except ValueError as e:` block around a code section governed by `asyncio.TaskGroup`.
> Symptom: the `except ValueError` clause fails to match because the runtime wraps all child task failures in an `ExceptionGroup` (or `BaseExceptionGroup`), allowing unhandled errors to escape up the call stack uncaught.
> Fix: use PEP 654 `except* ValueError as eg:` syntax to unwrap and handle specific exception types from the exception group hierarchy.

## Security and robustness

Asynchronous runtimes present distinct security attack vectors governed by event loop scheduling characteristics and resource lifecycles (OWASP API Security Top 10 2023: `API4:2023 Unrestricted Resource Consumption`).

### Event Loop Starvation as Denial of Service (DoS)
In multi-threaded architectures, an expensive request freezes at most one worker thread, leaving remaining threads available to service traffic.
In single-threaded asynchronous architectures (such as Uvicorn or Hypercorn single workers), a single request executing synchronous blocking work starves the entire worker process.
An attacker can trigger denial of service by submitting inputs that induce algorithmic complexity spikes:
- Quadratic regex evaluation (ReDoS).
- Large compressed payloads triggering synchronous `zlib` decompression bombs.
- Deeply nested JSON payloads parsed with non-streaming deserializers.
To defend against starvation, API gateways must enforce strict request body byte limits, offload parsing to fast native parsers (such as `orjson` or `msgspec`) or to threads, and monitor loop lag; asyncio's own debug mode logs any callback that runs longer than `loop.slow_callback_duration`, which defaults to `0.1` seconds (CPython 3.14.6 `Lib/asyncio/base_events.py`, `BaseEventLoop.__init__`), and a production watchdog threshold should be set from the service's latency budget.

### Cancellation Token Propagation and Resource Drainage
When an HTTP client aborts a request (e.g. closing the browser tab or timing out), Uvicorn does not cancel the application task: `connection_lost` sets `self.cycle.disconnected = True` and wakes `message_event`, and the next `receive()` call returns `{"type": "http.disconnect"}` (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, `H11Protocol.connection_lost` and `RequestResponseCycle.receive`).
A handler that never calls `receive()` again (or `Request.is_disconnected()` in Starlette) keeps performing expensive downstream database queries and RPC calls for a client that has already disconnected, and a handler that does cancel itself but catches `CancelledError` defeats the cancellation.
API services must ensure cancellation propagates through all internal RPC clients (such as `httpx.AsyncClient` or `grpc.aio`) using bounded timeout deadlines.

### ContextVar Bleed in Pooled Connections
Under asynchronous runtimes, database connections and HTTP keep-alive connections are shared across multiple multiplexed tasks.
If tenant authentication identity, authorization scopes, or customer identifiers are attached to connection objects or global state rather than `contextvars.ContextVar`, concurrent requests multiplexed across the same thread can read or overwrite another tenant's security context (OWASP `API1:2023 Broken Object Level Authorization`).
Declare each `ContextVar` once at module level (the `contextvars` documentation: "Context Variables should be created at the top module level and never in closures"), `set()` it per request inside the request's task, and rely on each task running in its own copy of the context, so values never leak to sibling requests; reset or never reuse values across pooled connection objects.

## The principal's view

From the staff-plus and principal engineering perspective, the thirty-year trajectory of asynchronous Python delivers three fundamental architectural lessons:

First, syntax is subordinate to runtime contracts.
The community spent over a decade debating syntax: callback conventions (`Deferred`), monkey-patched C-stack manipulation (`gevent`), and delegating generators (`yield from`).
While `async`/`await` provided an ergonomic developer interface, it did not solve the fundamental reliability problem of concurrent software: task lifecycle management.
True production reliability arrived only with structured concurrency (`TaskGroup`), which bound concurrent execution to lexical call trees.
When evaluating concurrent systems, architects must evaluate lifecycle invariants (teardown guarantees, cancellation determinism, error aggregation) before evaluating syntactic ergonomics.

Second, the function color problem is a deliberate design trade-off, not an oversight.
Architects frequently criticize `async`/`await` for dividing functions into two colors: synchronous functions cannot easily call asynchronous functions without blocking the loop, forcing async semantics to infect call hierarchies.
Frameworks like `gevent` attempted to eliminate function coloring by making all I/O implicitly non-blocking.
However, industry experience proved that implicit context switching destroys local reasoning about state atomicity.
Explicit function coloring forced by `async def` and `await` makes every context switch visible in source code.
For mission-critical API platforms managing transactional state, visible context switches are essential to prevent race conditions and audit concurrency safety.

Third, choosing the asynchronous paradigm requires explicit workload alignment.
Asynchronous Python excels at high-connection, I/O-bound workloads (such as API gateways, proxy layers, WebSocket brokers, and real-time streaming endpoints).
However, for CPU-intensive microservices (machine learning inference, image processing, complex document generation), asynchronous event loops add architectural complexity without increasing throughput.
In those environments, multi-process workers, Go/Rust microservices, or hybrid architectures offloading CPU work to distributed queues represent the superior architectural choice.

## Interview questions

> [!question] L5: Explain the fundamental difference between preemptive multithreading and cooperative asynchronous multitasking in Python.
>
> > [!success]- Answer
> > In preemptive multithreading, the operating system kernel schedules threads, and on GIL builds CPython additionally asks the running thread to drop the GIL every `sys.getswitchinterval()` seconds (`0.005` by default, measured on CPython 3.14.6), so a switch can land between almost any two bytecodes.
> > In cooperative asynchronous multitasking, a single operating system thread runs an event loop, and coroutines yield execution explicitly at defined `await` checkpoints.
> > Threading requires locking primitives to protect shared memory from concurrent mutation across preemptive context switches.
> > Code between two `await` expressions executes atomically with respect to other coroutines on that event loop thread; note that `async with` and `async for` contain implicit awaits, and that an `await` only switches if the awaited object actually yields to the loop.
> >
> > Follow-up: If asynchronous code is single-threaded, how does `asyncio.to_thread` execute blocking calls without freezing the loop?

> [!question] L5: What occurs inside the CPython runtime when an asynchronous coroutine is created but never awaited?
>
> > [!success]- Answer
> > Calling an `async def` function instantiates a `PyCoroObject` with an embedded, not-yet-started interpreter frame (`cr_frame_state == FRAME_CREATED`) but does not execute any function bytecode.
> > When the object is finalized, `_PyGen_Finalize` in `Objects/genobject.c` sees `CO_COROUTINE` plus `FRAME_CREATED` and calls `_PyErr_WarnUnawaitedCoroutine`, which emits `RuntimeWarning: coroutine '...' was never awaited`.
> > The operation never runs, so nothing in the coroutine body (including resource acquisition) executes.
> > A coroutine that did start and was abandoned while suspended gets no such warning; the finalizer closes it, raising `GeneratorExit` at its `await`.
> >
> > Follow-up: How does PEP 492's native coroutine finalization differ from Python 3.4's `@asyncio.coroutine` generator finalization?

> [!question] L6 (Predict the output): What does the following generator trampoline print when executed under PEP 380 semantics?
>
> ```python
> def subgen():
>   try:
>     yield "init"
>   except ValueError:
>     yield "caught"
>   return "done"
>
>
> def delegator():
>   res = yield from subgen()
>   print(f"return:{res}")
>
>
> g = delegator()
> print(next(g))
> print(g.throw(ValueError))
> try:
>   next(g)
> except StopIteration:
>   print("finished")
> ```
>
> > [!success]- Answer
> > The code outputs (verified by running it under CPython 3.14.6):
> > `init`
> > `caught`
> > `return:done`
> > `finished`
> > The first `next(g)` starts the subgenerator via `yield from`, yielding `"init"`.
> > `g.throw(ValueError)` injects the exception directly into `subgen()`, which catches it and yields `"caught"`.
> > The final `next(g)` resumes `subgen()`, which terminates with `return "done"`, raising `StopIteration("done")`.
> > The `yield from` expression catches `StopIteration`, extracts `"done"` into `res`, prints `return:done`, and finishes `delegator()`, raising `StopIteration` caught by the outer block.
> >
> > Follow-up: What would occur if `subgen()` did not catch `ValueError`?

> [!question] L6 (Debug this API): Identify the critical bug in the following FastAPI route handler under upstream service failure:
>
> ```python
> @app.get("/checkout")
> async def checkout():
>   task_inventory = asyncio.create_task(reserve_inventory())
>   task_payment = asyncio.create_task(charge_payment())
>   results = await asyncio.gather(
>       task_inventory, task_payment, return_exceptions=False
>   )
>   return {"status": "ok"}
> ```
>
> > [!success]- Answer
> > If `reserve_inventory()` raises an exception, `asyncio.gather` immediately re-raises that exception to the caller.
> > However, `task_payment` is NOT cancelled by `gather` and continues running in the background as an orphaned task.
> > The user receives an HTTP 500 failure response, but `charge_payment()` can still complete in the background, charging the user for an unreserved order.
> > The structural fix is `async with asyncio.TaskGroup() as tg:` with both tasks created by `tg.create_task()`, which cancels `task_payment` if `task_inventory` fails and waits for its cleanup.
> > Cancellation alone is not a business fix: a payment request already sent to the provider may still succeed, so the charge also needs an idempotency key and a compensating refund path, or the two steps should run sequentially (reserve, then charge).
> >
> > Follow-up: How would you handle partial recovery if you intentionally wanted payment failure to not cancel inventory reservation?

> [!question] L6: How did Twisted's Deferred architecture solve the callback inversion problem, and how did it handle error recovery?
>
> > [!success]- Answer
> > Twisted Deferreds replaced fragmented callback signatures with a deterministic pipeline of callback and errback pairs.
> > When an operation succeeded, the callback chain executed sequentially; when an error occurred, execution skipped to the next errback.
> > If an errback handled the error and returned a standard value, the Deferred transitioned back to the callback track for subsequent steps.
> > If a callback returned another Deferred, the outer Deferred paused execution until the inner Deferred resolved, enabling asynchronous promise composition.
> >
> > Follow-up: What is the primary difference between a Twisted Deferred and an ECMAScript Promise?

> [!question] L6: Why did gevent's monkey-patched stackful coroutines lose favor in high-reliability modern API backends despite their cleaner syntax?
>
> > [!success]- Answer
> > Gevent monkey-patched the standard library to execute implicit C-stack switches via `greenlet` whenever an I/O operation blocked.
> > This introduced implicit switching, meaning any function call that reaches patched I/O could yield execution, destroying local reasoning about atomicity and invariant safety.
> > Furthermore, third-party C-extensions performing blocking POSIX operations bypassed greenlet monkey-patching and froze the entire operating system thread.
> > Debugging cross-greenlet stack traces proved exceptionally difficult compared to explicit asynchronous call graphs.
> >
> > Follow-up: How does SQLAlchemy 2.0 utilize greenlets internally in its modern asynchronous engine without monkey-patching standard library sockets?

> [!question] L7+: Explain how `asyncio.TaskGroup` handles external parent task cancellation when child tasks are concurrently running, and why Python 3.13 required a fix for gh-116720.
>
> > [!success]- Answer
> > When a child task fails inside a `TaskGroup`, `_on_task_done` aborts the group, sets `_parent_cancel_requested`, and cancels the parent task so the `async with` body stops at its next `await`; `_aexit` must later `uncancel()` exactly that one request.
> > If the parent is also cancelled from outside, `_aexit` keeps waiting for children in its `while self._tasks:` loop and, when no other errors exist, re-raises the external `CancelledError`.
> > In Python 3.12, `_aexit` called `self._parent_task.uncancel()` before that wait loop, so with two nested groups whose children failed at the same time, the inner group's `uncancel()` consumed the outer group's cancellation request and the outer group could hang (gh-116720, "Nested TaskGroup can silently swallow cancellation request from parent TaskGroup").
> > CPython 3.13 moved `uncancel()` after the wait loop and, when it must raise an exception group while `self._parent_task.cancelling()` is nonzero, calls `uncancel()` then `cancel()` so the outside cancellation is re-delivered at the next `await` and the cancel count is preserved.
> >
> > Follow-up: What does `TaskGroup.cancel()` introduced in Python 3.15 do differently from cancelling the parent task?

> [!question] L7+: Can multiple OS threads safely share a single `asyncio.AbstractEventLoop` instance concurrently in free-threaded CPython (PEP 703)?
>
> > [!success]- Answer
> > No, multiple operating system threads cannot safely share or manipulate a single `asyncio.AbstractEventLoop` instance without external synchronization.
> > The `asyncio` event loop was architected as an internal single-threaded state machine whose ready queue, timer heap, and selector maps are not protected by locks; the asyncio development guide states "Almost all asyncio objects are not thread safe".
> > Disabling the GIL allows multiple threads to run Python bytecode in parallel, which induces data races on internal loop queues if touched concurrently.
> > Cross-thread communication in free-threaded Python still requires explicit scheduling via `loop.call_soon_threadsafe()`.
> >
> > Follow-up: How does the free-threaded build impact CPU-bound worker tasks executing within an asynchronous API service?

## Related

Prerequisites: [[History-of-Python-Web-Interfaces-CGI-Mod-Python-WSGI-PEP-333-3333-and-ASGI]]

Next: [[The-Origin-and-Architecture-of-Pydantic-Starlette-and-FastAPI]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/16-Asyncio-Deep-Dive]]

Sibling primary sources:
- [[Annotated-Primary-Source-Reading-Canon-for-Distinguished-API-Engineers]]
- [[Evolution-of-API-Identity-From-HTTP-Basic-and-OAuth-1-0a-to-OAuth-2-1-OIDC-and-DPoP]]
- [[History-of-HTTP-From-HTTP-0-9-and-RFC-2616-to-RFC-9110-9114-and-RFC-10008]]
- [[History-of-JSON-JSON-Schema-and-the-OpenAPI-Specification-Swagger-to-3-2]]
- [[Reading-Fieldings-2000-Dissertation-Why-REST-Was-Written-for-the-Web-and-Where-JSON-APIs-Diverged]]
- [[The-Enterprise-RPC-Cycle-CORBA-XML-RPC-SOAP-WSDL-and-What-gRPC-Learned]]
- [[The-Evolution-of-SQLAlchemy-From-0-1-to-1-4-Future-and-the-2-0-2-1-Typed-Async-Era]]

- Lab: `labs/tests/f23_history_and_primary_sources/test_history_of_async_python_select_twisted_tornado_gevent_yield_from_and_asyncio.py`

## Further reading

- PEP 380: Syntax for Delegating to a Subgenerator (Greg Ewing, 2009) - official specification establishing bidirectional generator delegation and `StopIteration.value` return semantics.
- PEP 3156: Asynchronous IO Support Rebooted: the "asyncio" Module (Guido van Rossum, 2012) - foundational specification introducing pluggable event loops, futures, and task runners to the Python standard library.
- PEP 492: Coroutines with async and await syntax (Yury Selivanov, 2015) - specification defining first-class language coroutines, `PyCoroObject`, and separation from sequence iteration.
- PEP 567: Context Variables (Yury Selivanov, 2017) - language specification establishing asynchronous-safe copy-on-write execution context propagation across multiplexed event loops.
- PEP 654: Exception Groups and except* (Irit Katriel, Yury Selivanov, Guido van Rossum, 2021) - foundation for multi-exception handling and structured concurrency unwrapping in Python 3.11+.
- Nathaniel J. Smith: "Notes on structured concurrency, or: Go statement considered harmful" (2018) - seminal architectural manifesto establishing the lexical scoping principles of nurseries and task groups.
- CPython issue gh-116720: "Nested TaskGroup can silently swallow cancellation request from parent TaskGroup" (closed 2024-04-09) - the bug report behind the Python 3.13 reordering of `uncancel()` and cancel-count preservation in `TaskGroup._aexit`.
- PEP 594: Removing dead batteries from the standard library (Christian Heimes, Brett Cannon, 2019) - the standard library cleanup that formally retired `asyncore` and `asynchat` in Python 3.12.
- CPython 3.4.0 `Lib/asyncio/tasks.py` (tag `v3.4.0`) - the original `Task._step` and `Task._wakeup` trampoline that drove `yield from` coroutines.
- CPython `Objects/genobject.c` (tag `v3.14.6`), `_PyGen_Finalize` - where the "was never awaited" warning is raised for coroutines still in `FRAME_CREATED`.
- CPython issue gh-108951: "Add an `asyncio.TaskGroup.cancel` method" - the design discussion for the 3.15 `TaskGroup.cancel()` API.
