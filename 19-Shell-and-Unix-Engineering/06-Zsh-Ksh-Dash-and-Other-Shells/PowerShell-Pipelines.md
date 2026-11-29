---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Pipelines.md"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Redirection.md"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Pipeline_Chain_Operators.md"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Parsing.md"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Preference_Variables.md"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Automatic_Variables.md"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Character_Encoding.md"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/ForEach-Object.md"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Utility/Select-Object.md"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Utility/ConvertFrom-Json.md"
  - "https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/docs-conceptual/install/PowerShell-Support-Lifecycle.md"
  - "https://api.github.com/repos/PowerShell/PowerShell/releases"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/pipeline.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/Pipe.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/CommandProcessorBase.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/CmdletParameterBinderController.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/NativeCommandProcessor.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/NativeCommand.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/CommandBase.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/MshCommandRuntime.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/ExecutionContext.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/SpecialVariables.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/Microsoft.PowerShell.Commands.Utility/commands/utility/Select-Object.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/Microsoft.PowerShell.Commands.Utility/commands/utility/Sort-Object.cs"
  - "https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/Microsoft.PowerShell.Commands.Utility/commands/utility/OrderObjectBase.cs"
  - "https://raw.githubusercontent.com/dotnet/runtime/main/src/coreclr/pal/src/exception/signal.cpp"
  - "https://raw.githubusercontent.com/dotnet/runtime/main/src/native/libs/System.Native/pal_process.c"
  - "https://raw.githubusercontent.com/dotnet/runtime/main/src/native/libs/System.Native/pal_signal.c"
  - "https://github.com/PowerShell/PowerShell/releases/download/v7.6.10/powershell-7.6.10-linux-arm64.tar.gz"
---

# PowerShell Pipelines

> [!summary] Claim
> A PowerShell pipeline moves .NET objects, not bytes, between commands that run in one process on one thread, and that single design choice removes the text-parsing layer of a Unix pipeline at the price of OS-level concurrency, kernel backpressure, and byte transparency, which exist only at the native-command boundary.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: one `PipelineProcessor` links the commands with `Pipe` objects, and each object a command writes is pushed by a direct, depth-first call into the next command's `ProcessRecord`, so no buffer and no thread hand-off sit between cmdlets unless you ask for one (`-OutBuffer`, `-Parallel`).
- Rule: write each stage as a streaming `process` block, bind the next stage by property name or by type instead of parsing text, and expect any stage that needs all of its input (`Sort-Object`) to hold everything in memory until `end`.
- Trap: `Select-Object -First n` stops the upstream command as soon as it has `n` objects, so an upstream stage with side effects silently stops too unless you add `-Wait`.
- Portability: the object pipeline needs PowerShell 7 for `&&`, `||`, `ForEach-Object -Parallel`, and (7.4) byte-preserving native pipes, while a POSIX pipeline moves raw bytes through concurrent processes in every shell in this folder.
- When not to use it: bulk byte streams, producers that need kernel backpressure, and long graphs of truly concurrent stages belong to POSIX pipes or a real program, not to the object pipeline.

## Mental model

```mermaid
flowchart LR
  subgraph PS["One pwsh process, one pipeline thread"]
    A["Get-Content<br/>ProcessRecord"] -->|"WriteObject then Pipe.Add<br/>direct call, depth first"| B["Where-Object<br/>ProcessRecord"]
    B -->|"same object, no copy"| C["Sort-Object<br/>queues all, emits in EndProcessing"]
    C -->|"objects"| D["Select-Object -First 1<br/>throws StopUpstreamCommandsException"]
  end
  D -->|"Out-String -Stream then<br/>encode with OutputEncoding"| N1["native stdin<br/>bytes"]
  N2["native stdout<br/>bytes"] -->|"line reader, decode,<br/>unbounded queue of strings"| A
  N2 -.->|"7.4 and later: raw bytes<br/>only to a native stage or a file"| N3["next native stdin"]
```

Inside the box the arrows are ordinary method calls: when `Get-Content` writes a line, `Pipe.Add` invokes `Where-Object` before `Get-Content` produces its next line, and the same happens down the chain, so a single object travels to the end of the pipeline before the next one starts.
The one stage that breaks this rhythm is `Sort-Object`, which absorbs every object in `ProcessRecord` and releases them in `EndProcessing`, and `Select-Object -First` ends the rhythm early by throwing an exception that the pipeline processor catches and treats as a request to stop everything upstream.
The arrows that leave the box are the only places where bytes exist: an object going to a native command is rendered to text and encoded (a `byte` or `byte[]` object is written raw), a native command's stdout comes back as decoded lines, and since 7.4 the dotted arrow carries raw bytes when a native stage feeds another native stage or a file.

## How it works

### The model, and what POSIX says about the other model

A POSIX pipeline is a sequence of commands whose standard output is connected to the next command's standard input "as if by creating a pipe" (POSIX.1-2024 XCU 2.9.2).
The shell then waits for the last command, may wait for the others, and takes the pipeline's exit status from the last command unless `pipefail` is enabled (POSIX.1-2024 XCU 2.9.2).
Each command of a multi-command pipeline is in a subshell environment, although an implementation may run any or all commands of a pipeline in the current environment (POSIX.1-2024 XCU 2.13), which is why zsh and ksh93 keep an assignment made by the last stage and bash does not (the lab's `lastpipe` mode).
Nothing in that text says what the bytes mean, and that is the point of the contrast: the consumer must re-parse whatever structure the producer flattened.

PowerShell's documentation states the other model directly: a pipeline is "a series of commands connected by pipeline operators", each operator "sends the results of the preceding command to the next command", and "PowerShell sends the objects to the command one at a time" (about_Pipelines, PowerShell-Docs 7.5, ms.date 12/28/2025).

### Construction and the begin, process, end protocol

The engine builds one `PipelineProcessor` per pipeline, adds a `CommandProcessorBase` per element, and gives each downstream processor the upstream `Pipe` as its `InputPipe` (PowerShell master pipeline.cs, `PipelineProcessor.AddCommand`, fetched 2026-11-28).
`Start` then runs two passes over the commands: `DoPrepare` for every command (which binds command-line parameters), then `DoBegin` for every command, and the source comment explains why the two passes "should NOT be combined in a single for loop": `BeginProcessing` can write objects downstream, and `Pipe.Add` would then call the next command's `DoExecute` before that command had been prepared (pipeline.cs, `PipelineProcessor.Start`).
So every command's `begin` block runs, left to right, before the first `process` block of any command.
`Inject` calls `DoExecute` on the first command only, and the comment there names the design: "In the streamlet model, Execute of the first command will automatically call the downstream command" (pipeline.cs, `PipelineProcessor.Inject`).
When the first command finishes producing, `DoCompleteCore` walks the commands left to right calling `DoComplete`, which calls `ProcessRecord` once more and then `EndProcessing` (pipeline.cs, `PipelineProcessor.DoCompleteCore`; CommandProcessorBase.cs, `Complete`).
That left-to-right order is why a blocking stage such as `Sort-Object` can only emit during its own `DoComplete`, after every upstream command has already completed.

A function or `ForEach-Object` script block exposes the same protocol as `begin`, `process`, and `end` blocks, and the script blocks run in the caller's scope, so they "can create new variables that persist in that scope after the cmdlet completes" (ForEach-Object, PowerShell-Docs 7.5).
That is the PowerShell counterpart of the zsh and ksh93 last-stage behavior, but it holds for every stage, not only the last.

### The streamlet push: no buffer, no thread

The link between two commands is `Pipe`, and the class comment says "The Pipe class is not thread-safe" (Pipe.cs, class `Pipe`).
Its `AddToPipe` method enqueues the object into the downstream command's queue and then makes a recursive call, which the source labels "This is the 'streamlet' recursive call":

```csharp
ObjectQueue.Enqueue(obj);
// This is the "streamlet" recursive call
if (_downstreamCmdlet != null && ObjectQueue.Count > OutBufferCount)
{
    _downstreamCmdlet.DoExecute();
}
```

(PowerShell master Pipe.cs, `Pipe.AddToPipe`, quoted from the file fetched 2026-11-28.)
`OutBufferCount` defaults to 0 (Pipe.cs, property `OutBufferCount`), so the first object already satisfies `Count > 0` and the downstream `ProcessRecord` runs inside the upstream `WriteObject`.
The common parameter `-OutBuffer` sets that threshold (MshCommandRuntime.cs, property `OutBuffer`, whose remark says "This is a common parameter via class CommonParameters").
`SynchronousExecuteEnumerate` documents the consequence: "There is no asynchronous variant; instead, once the pipeline is set up, the caller can spawn a thread and call SynchronousExecute from that thread" (pipeline.cs, comment above `SynchronousExecute`).
Each `DoExecute` calls `ExecutionContext.CheckStackDepth()`, which wraps `RuntimeHelpers.EnsureSufficientExecutionStack()` and converts failure into `ScriptCallDepthException` (CommandProcessorBase.cs, `DoExecute`; ExecutionContext.cs, `CheckStackDepth`), so a pipeline is bounded by pipeline length times the callee depth of each stage, not by data volume.

Two properties follow from the recursion, and both differ sharply from a Unix pipeline.
First, the producer is suspended for as long as any downstream stage runs, which is perfect backpressure and zero overlap: there is never a moment when two stages execute on two CPUs.
Second, a stage that throws a terminating error tears down the whole pipeline by exception, because the exception unwinds through the producers that are still on the stack.

### Automatic enumeration and parameter binding

What enters a `Pipe` is one object at a time because the engine enumerates for you: "PowerShell automatically enumerates any type that implements the `IEnumerable` interface", with exceptions for `IDictionary` types, `System.Xml.XmlNode`, and `System.String` (about_Pipelines).
So `@(1,2,3) | Measure-Object` counts 3 and `@{"One"=1;"Two"=2} | Measure-Object` counts 1 (about_Pipelines).
To send an array as one object, wrap it with the unary comma operator, as about_Pipelines does with `,(Invoke-WebRequest $uri).Content` for a `byte[]`.

Binding the incoming object to a parameter is a four-step cascade.
`BindPipelineParametersPrivate` loops over the enum `CurrentlyBinding` in this order: `ValueFromPipelineNoCoercion`, `ValueFromPipelineByPropertyNameNoCoercion`, `ValueFromPipelineWithCoercion`, `ValueFromPipelineByPropertyNameWithCoercion` (CmdletParameterBinderController.cs, `BindPipelineParametersPrivate` and `enum CurrentlyBinding`).
The method's own remark says that if any step succeeds it returns true immediately, and that when several parameter sets stay valid after the non-coercing passes the binder uses `TypeDistance` to choose where to coerce.
The documented consequence is that you "can't suggest or force the PowerShell to bind to a specific parameter" (about_Pipelines), and a failed cascade raises the error "The input object can't be bound to any parameters for the command" (about_Pipelines).
`Trace-Command -Name ParameterBinding -PSHost` prints the cascade, including lines such as `Parameter [Destination] PIPELINE INPUT ValueFromPipelineByPropertyName NO COERCION` (about_Pipelines).

This is the structural replacement for `awk '{print $3}'`: the consumer names a property, and the producer's type either has it or does not.
A text pipeline discovers a mismatch as wrong output, an object pipeline discovers it as a binding error at the first object.

### Early termination: StopUpstreamCommandsException

POSIX stops a producer by closing the read end of the pipe so that its next write raises `SIGPIPE` or fails with `EPIPE`; the lab's `early` mode shows `yes | head -n 3` finishing with `yyy`.
PowerShell has no kernel object to close, so `Select-Object` stops the upstream by exception.
After enqueuing an input object, `ProcessRecord` checks `_selectObjectQueue.AllRequestedObjectsProcessed && !this.Wait` and then runs `this.EndProcessing(); throw new StopUpstreamCommandsException(this);` (Select-Object.cs, `SelectObjectCommand.ProcessRecord`; the same pair appears in `ProcessIndexed` for `-Index`).
`SynchronousExecuteEnumerate` catches the resulting `PipelineStoppedException`, checks that `_firstTerminatingError?.SourceException is StopUpstreamCommandsException`, clears the error, and records which command asked to stop; `DoCompleteCore` then skips `DoComplete` for that command and for every command upstream of it, while commands downstream of it still complete (pipeline.cs, `SynchronousExecuteEnumerate` and `DoCompleteCore`).
The documentation states the user-visible rule: with `-First` or `-Index`, "PowerShell stops the command that generates the objects as soon as the selected number of objects is reached", and `-Wait` turns that off (Select-Object, PowerShell-Docs 7.5).

Two consequences deserve attention.
The optimization only applies to commands that emit objects as they go: "`Sort-Object` processes all objects and then returns a collection" so there is nothing to stop (Select-Object, Example 3).
And an upstream command that was cut short never runs `EndProcessing`, so cleanup placed in `end` does not run on that path; for a native upstream stage the skipped `Complete` is also the code that records `$LASTEXITCODE` (see below).
Both were measured once under PowerShell 7.6.10 (the official linux-arm64 release in the Debian 13 matrix image, 2026-11-28): a function whose `end` block prints `src-end` printed nothing under `| Select-Object -First 1`, and `sh -c` running a 200000-line loop piped into `Select-Object -First 2` returned the two lines after 171 ms with `$LASTEXITCODE` still unset.
The source shows no step that stops or reaps that child on this path.
`NativeCommandProcessor.CleanUp`, which calls `Kill()` and `Dispose()` on the `Process` object, is reached only from `Prepare`, `ProcessRecord` exception handlers and the `finally` of `Complete`, and `Complete` is the call that `DoCompleteCore` skips for a command upstream of the one that asked to stop.
`StopProcessing`, the other place that kills the child, is reached only through `PipelineProcessor.Stop`, which is the pipeline-cancellation path and is not taken for `StopUpstreamCommandsException`.
`DisposeCommands` then calls `CommandProcessorBase.Dispose`, which disposes `Command` only if it is `IDisposable`, and `NativeCommand` derives from `InternalCommand`, which is not (NativeCommandProcessor.cs, `CleanUp` and `StopProcessing`; pipeline.cs, `Stop` and `DisposeCommands`; CommandProcessorBase.cs, `Dispose`; NativeCommand.cs; CommandBase.cs).
Whether the child process was still alive after the prompt returned was not measured.

### Blocking stages hold everything

`Sort-Object` derives from `OrderObjectBase`, whose `ProcessRecord` does `InputObjects.Add(InputObject)`, and `SortObjectCommand.EndProcessing` is where `FullSort` runs `dataToSort.Sort(comparer)` (OrderObjectBase.cs, `ProcessRecord`; Sort-Object.cs, `FullSort` and `EndProcessing`).
So memory is proportional to input size and the first output appears only after the last input; the lab's `blocking` mode reproduces exactly this shape with the external `sort`, where a consumer never sees line one while the producer is still writing.
A Unix `sort` has the same property for the same reason, so the two models agree here; where they differ is that the Unix stages upstream of `sort` run as separate processes in parallel during the wait, and the PowerShell ones run one at a time on a single thread.

### Native commands: the byte boundary

`NativeCommandProcessor` is the only command type that crosses a process boundary, and it decides what to redirect from its position (NativeCommandProcessor.cs, `CalculateIORedirection`).
It redirects stdin only if the command is expecting pipeline input, and it skips redirecting stdout when it is last in the pipeline, the downstream command is the default outputter `Out-Default`, and no file redirection (`StdOutDestination`) is set, in which case the child runs "standalone" (the source's word) and writes straight to the host's console; stderr is likewise left alone when its pipe is the default outputter and it is not merged by `2>&1`, and otherwise stdout and stderr are redirected.
Its comments name the cases: "If we're first in the pipeline, then we don't redirect input", and "If we're last in the pipeline, we don't redirect output".

Input from the pipeline to a native command goes through `ProcessInputWriter`.
`Start` reads `$OutputEncoding` from the current scope, builds a `StreamWriter` over the child's stdin with `AutoFlush = true`, and for the text format creates a steppable pipeline of `Out-String -Stream` (NativeCommandProcessor.cs, `ProcessInputWriter.Start`).
So a non-string object arriving at a native command is rendered by the formatting engine to display text, and then encoded, with one exception: `ProcessInputWriter.Add` writes a `byte[]` or a single `byte` straight to the child's stdin before any formatting (NativeCommandProcessor.cs, `ProcessInputWriter.Add`), and `,[byte[]](0,255,128,13,10,26) | od -An -v -tx1` printed `00 ff 80 0d 0a 1a` under PowerShell 7.6.10 on Linux (measured once, 2026-11-28).
`about_Preference_Variables` documents the default as a `UTF8Encoding` object and shows the four-character string `caf` plus e-acute (U+00E9) piped into a script that dumps its stdin, producing the bytes `63 61 66 C3 A9 0D 0A`, that is UTF-8 followed by a CRLF terminator in that example, whose platform the page does not state (about_Preference_Variables, `$OutputEncoding`).
On Linux the terminator is LF: piping the same four-character string into `od -An -v -tx1` printed `63 61 66 c3 a9 0a` under PowerShell 7.6.10 (measured once, 2026-11-28).

Output from a native command to a cmdlet goes the other way.
`InitOutputQueue` creates `new BlockingCollection<ProcessOutputObject>()` and a `ProcessOutputHandler` that subscribes `OutputDataReceived` and `ErrorDataReceived` and calls `BeginOutputReadLine` and `BeginErrorReadLine`, so each line becomes a .NET string queued by a reader callback and dequeued by the pipeline thread (NativeCommandProcessor.cs, `InitOutputQueue` and `ProcessOutputHandler`).
The decoding encoding comes from the variable `PSApplicationOutputEncoding` if set, else `Console.OutputEncoding` (NativeCommandProcessor.cs, `GetOutputEncoding`; I found no documentation page for that variable).
The collection is constructed without a capacity, so it is unbounded: a fast native producer feeding a slow cmdlet is not slowed by a full kernel pipe for long, because the reader thread keeps draining the pipe into memory (inferred from the constructor call; not measured here).
Every stderr line is wrapped in an `ErrorRecord` with the id `NativeCommandError` for the first line and `NativeCommandErrorMessage` for the rest (NativeCommandProcessor.cs, `ProcessOutputHandler.ErrorHandler`), which is why stderr text from a native command can trigger `$ErrorActionPreference` behavior.

Native-to-native and native-to-file are special since 7.4.
`InitOutputQueue` asks `StdOutDestination ?? DownStreamNativeCommand?.CreateBytePipe(stdout: false)` for a `BytePipe` and, when it gets one, hands the stream to an `AsyncByteStreamTransfer` instead of the line reader (NativeCommandProcessor.cs, `InitOutputQueue`).
The same method clears that destination when `ErrorMergeTo` is `Output`, that is, under `2>&1`, which matches the documentation: "When you combine the stderr and stdout streams, the combined streams are treated as string data" (about_Pipelines).
The release rule is in the same page: before 7.4, piping or redirecting raw byte output from a native program converted it to .NET strings and corrupted it, and from 7.4 the `PSNativeCommandPreserveBytePipe` feature is mainstream, covering native stdout redirected to a file, native stdout piped to a native stdin, and the byte output of a PowerShell command such as `(Invoke-WebRequest $uri).Content` piped to a native stdin (about_Pipelines).
Under PowerShell 7.6.10 on Linux, `printf '\000\377\200\r\n\032' | cat | od -An -v -tx1` printed `00 ff 80 0d 0a 1a` (measured once, 2026-11-28).

### Exit status and errors

When a native command completes, `Complete` finishes the input writer, drains output with a blocking read, calls `WaitForExit`, and then runs `SetVariable(SpecialVariables.LastExitCodeVarPath, _nativeProcess.ExitCode)` (NativeCommandProcessor.cs, `NativeCommandProcessor.Complete`).
`LastExitCodeVarPath` is `"global:" + LastExitCode` (SpecialVariables.cs), so `$LASTEXITCODE` is global and is overwritten by each native command in completion order, which for a pipeline is left to right, so the rightmost native stage wins.
On a nonzero exit code the same method sets `commandRuntime.PipelineProcessor.ExecutionFailed = true`; and only if `$PSNativeCommandUseErrorActionPreference` is true does it write a `NativeCommandExitException` error record with the id `ProgramExitedWithNonZeroCode`, which `$ErrorActionPreference` then turns into a stop (NativeCommandProcessor.cs, `Complete`; about_Preference_Variables).
The documented contract is that `$?` is "the execution status of the last command", and `&&` and `||` "use the `$?` and `$LASTEXITCODE` variables" (about_Automatic_Variables; about_Pipeline_Chain_Operators).
For a multi-stage pipeline the flag is pipeline-wide, so `$?` behaves like `pipefail` for native stages: under PowerShell 7.6.10 on Linux, `sh -c 'exit 3' | sh -c 'cat >/dev/null; exit 0'` left `$?` False with `$LASTEXITCODE` 0, and `sh -c 'exit 0' | sh -c 'cat >/dev/null; exit 4'` left `$?` False with `$LASTEXITCODE` 4 (measured once, 2026-11-28; the mapping from `ExecutionFailed` to `$?` was observed, not traced in the source).

The pipeline chain operators are PowerShell 7 additions that mirror AND-OR lists (POSIX.1-2024 XCU 2.9.3): `A && B` is the same as `A; if ($?) { B }`, they are left-associative, and they bind tighter than `;` and `=` but looser than `|` and `>` (about_Pipeline_Chain_Operators).

### Redirection and streams

PowerShell has six redirectable streams, numbered 1 Success, 2 Error, 3 Warning, 4 Verbose, 5 Debug, 6 Information, plus `*` for all, and the Progress stream cannot be redirected (about_Redirection).
You can only merge into the Success stream: "Unlike some Unix shells, you can only redirect other streams to the Success stream" (about_Redirection), so there is no `3>&2`.
The note that matters most to a Unix reader is the sentence repeated in both about_Pipelines and about_Redirection: "stdin isn't connected to the PowerShell pipeline for input", and the `<` operator "is reserved for future use" (about_Redirection, Potential confusion with comparison operators).
A related trap sits in the same document: `36 > 42` is not a comparison, it writes the text `36` to a file named `42`.

Redirection operators are `Out-File` with defaults, so they format objects as display text using the console width, and "the output in the file is truncated to 80 characters" for a table on an 80-column console, which `$PSDefaultParameterValues['Out-File:Width'] = 2000` works around at a memory cost (about_Redirection, Width of output when writing to a file).
They write `UTF8NoBOM` in PowerShell 6 and later, whereas Windows PowerShell used a different default (about_Redirection; about_Character_Encoding says "PowerShell (v6 and higher) defaults to `utf8NoBOM`" and "In Windows PowerShell, any Unicode encoding, except `UTF7`, always creates a BOM").

### Parallelism is opt-in and not a pipeline

`ForEach-Object -Parallel` (PowerShell 7.0 and later) runs the script block per input object in runspaces.
`-ThrottleLimit` sets the pool size and its default is 5; from 7.1 runspaces are reused from a pool, where 7.0 created a new one per iteration, and `-UseNewRunspace` restores that; the scope modifier `$Using:` passes variables in (ForEach-Object, PowerShell-Docs 7.5).
The order of output is not defined: "parallel scriptblock execution order is non-deterministic" and the documented error example prints 1, 3, 2 (ForEach-Object, Examples 15 and 16).
A terminating error inside one iteration ends that iteration only, and the other iterations still print (ForEach-Object, Example 16).
This is a fork-join over a collection, not a graph of concurrent stages, so it does not restore Unix pipeline overlap between different commands.

### Continuation, parsing, and arguments

A pipeline may continue on the next line when `|` ends the line, and PowerShell 7 also allows the `|` at the start of the next line (about_Pipelines, Intrinsic line continuation); pasting such code with right-click inserts lines one at a time and executes the first line alone, as the page warns.
Native arguments follow `$PSNativeCommandArgumentPassing` (7.3 and later): `Windows` on Windows and `Standard` elsewhere, with legacy handling in `Windows` mode for `cmd.exe`, `cscript.exe`, `find.exe`, `sqlcmd.exe`, `wscript.exe` and files ending `.bat`, `.cmd`, `.js`, `.vbs`, `.wsf` (about_Preference_Variables; NativeCommandProcessor.cs, `s_legacyCommands` and `s_legacyFileExtensions`).
For batch files the documentation warns that arguments are passed "as raw command-line strings to cmd.exe" and untrusted input "should be passed another way" (about_Preference_Variables).

### What .NET does with SIGPIPE

On Unix the .NET runtime's PAL calls `signal(SIGPIPE, SIG_IGN)` at startup, with the stated reason that "the system call which would had issued a SIGPIPE will, instead, report an error and set errno to EPIPE" (dotnet/runtime signal.cpp, `SEHInitializeSignals`).
When it spawns a child, the process code resets signals that have custom handlers to `SIG_DFL` and, in the posix_spawn path, comments "preserving SIG_IGN and SIG_DFL handlers" (dotnet/runtime pal_process.c, the `sigdefault` loop and the fork-path loop), and `SIGPIPE` is not special-cased in that file or in System.Native's pal_signal.c.
Because an ignored disposition survives `execve(2)`, a native child started by `pwsh` starts with `SIGPIPE` ignored and sees `EPIPE` errors where a child of `sh` would have died of the signal: under PowerShell 7.6.10 on Linux, `sh -c 'grep SigIgn /proc/self/status'` printed `SigIgn: 0000000000001000`, which is bit 12, signal 13, `SIGPIPE` (measured once, 2026-11-28).
That is a practical reason a native producer behind an early-exiting stage can behave differently from `producer | head` in a POSIX shell, and in the same run `yes | head -n 3` printed three lines and then never returned: `head` had exited, while `yes` stayed asleep with `SIGPIPE` ignored and its stdout on a pipe to `pwsh`, until a 120 second `timeout` bound killed `pwsh` (measured in two runs; why the byte transfer stops reading without closing that pipe was not traced).

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Objects buffered before the downstream command runs | 0 by default (`OutBufferCount`), set by `-OutBuffer` | PowerShell master Pipe.cs, fetched 2026-11-28 |
| `ForEach-Object -Parallel` default `-ThrottleLimit` | 5 | ForEach-Object, PowerShell-Docs 7.5 |
| Runspace reuse in `-Parallel` | per-iteration runspace in 7.0, pooled from 7.1 | ForEach-Object, PowerShell-Docs 7.5 |
| `ConvertFrom-Json -Depth` default | 1024 (parameter since 6.2) | ConvertFrom-Json, PowerShell-Docs 7.5 |
| Redirected table width | console width, 80 columns in the documented example | about_Redirection, PowerShell-Docs 7.5 |
| Stream numbers | 1 Success to 6 Information, `*` all | about_Redirection |
| Byte-preserving native pipe | from 7.4 | about_Pipelines, PowerShell-Docs 7.5 |
| `$PSNativeCommandArgumentPassing` modes | `Legacy`, `Standard`, `Windows`; `Windows` on Windows, `Standard` elsewhere | about_Preference_Variables |
| Support windows | 7.6 LTS to 2028-11-14; 7.4 LTS and 7.5 to 2026-11-10 | PowerShell Support Lifecycle page, fetched 2026-11-28 |
| Latest stable release tag | v7.7.0, published 2026-11-10, alongside v7.6.10 (as of 2026-11; the lifecycle page, ms.date 08/13/2026, still calls 7.7 a preview) | GitHub releases API, fetched 2026-11-28 |
| POSIX pipe buffer, macOS | starts at 16 KiB, grows to 64 KiB (65536 bytes measured) | measured in the shell matrix, 2026-10 |
| POSIX pipe buffer, Linux | 64 KiB by default | measured in the shell matrix, 2026-10 |
| `PIPE_BUF` from `getconf PIPE_BUF /` | 512 on macOS, 4096 on Linux | measured in the shell matrix, 2026-10 |
| Lab `stream` test wall time | 146 ms (the consumer was served long before its 10 s bound) | lab, bash 5.3.15, macOS arm64, Darwin 27.3.0, `bats --timing` |
| Lab `blocking` test wall time | 3367 ms (the 3 s the producer waited, plus start-up) | same run |

The lab times are single runs on one machine and show shape, not throughput; no throughput or latency comparison between PowerShell and a POSIX shell is claimed anywhere in this note, because `pwsh` was run only to observe behavior (7.6.10 in the Debian matrix image), never to time it.

## Portability

The first table is about the pipeline itself.
Columns: `sh` is POSIX.1-2024, `b3.2` macOS bash 3.2, `b5.3` current bash, `zsh` native, `zsh-sh` is `zsh --emulate sh`, `ash` is BusyBox ash, and `pwsh` is PowerShell 7.

| Property | sh | b3.2 | b5.3 | zsh | zsh-sh | dash | ksh93 | mksh | yash | posh | ash | pwsh |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| First record reaches the consumer before the producer finishes (lab `stream`) | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes, by recursion on one thread |
| Last stage keeps its assignments (lab `lastpipe`) | unspecified (XCU 2.13) | no | no | yes | no | no | yes | no | no | no | no | yes, every stage runs in-process |
| `pipefail` exists (lab `status`) | yes (XCU 2.9.2) | yes | yes | yes | yes | build-dependent | yes | yes | yes | no | yes | no option, but `$?` is False when any native stage fails (measured, 7.6.10) |
| Pipeline status comes from | last command | last | last | last | last | last | last | last | last | last | last | `$?` and `$LASTEXITCODE` (rightmost native stage) |
| Bytes pass through external stages unchanged (lab `bytes`) | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | native to native, native to file, and `byte[]` into native since 7.4; text for the rest |
| A consumer that exits early stops an endless producer (lab `early`) | yes | yes | yes | yes | yes | yes | yes (ksh93u+m: `yes` reports `Connection reset by peer` on stderr, which the probe discards) | yes | yes | yes | yes | cmdlets: by exception; native into `Select-Object`: returned (measured); `yes \| head`: hung (measured, 7.6.10) |

Evidence for each cell: the `status`, `lastpipe`, `early`, and `bytes` probe modes were run once by hand under every shell in the Debian 13 and Alpine 3.22 matrix images on 2026-11-28 (yash exists only in the Alpine image) and printed the values in the table, and the macOS columns for bash 3.2, bash 5.3, zsh, dash, and ksh93u+ were run while writing it; the `lastpipe` and `pipefail` cells also agree with the matrix-confirmed assertions in the sibling pipelines lab (see [[Pipelines-and-and-or-lists]]).
The `pwsh` cells come from one run of PowerShell 7.6.10 (the linux-arm64 release tarball) in the Debian image on the same day.
`pipefail` in dash depends on the build: Debian patched it in at 0.5.12-7 and upstream released it in 0.5.13, Debian's dash reported it as supported and Alpine's did not, and the Homebrew dash on the macOS host that wrote this note reported it as supported.
In the same runs `zsh --emulate sh` kept no last-stage assignment, unlike native zsh; yash reported an upstream stage killed by `SIGPIPE` as 397 under `pipefail` where most shells report 141; and ksh93u+m, whose stages are sockets, reported 1 because `yes` failed with `ECONNRESET` instead of dying of `SIGPIPE`, which affects any script that reads those statuses under `pipefail` (see [[Pipelines-and-and-or-lists]]).
The `ECONNRESET` message on stderr is why the lab's `early` mode runs `yes 2>/dev/null`: the test compares all of its output with `yyy`, and under ksh93u+m the unredirected message would be merged into it (the probe printed `yyy` under Debian ksh93u+m, bash, dash, and mksh after the change).

The second table is about the utilities the lab uses, because a utility's behavior is a property of the implementation and not of the shell.

| Utility behavior | GNU | BSD and macOS | BusyBox | uutils |
|---|---|---|---|---|
| `find -type f -print0` ends each name with NUL (lab `records`) | yes, measured in the Debian image | measured on macOS while writing | yes, measured in the Alpine image | not covered |
| `yes` writes forever and dies on a closed pipe (lab `early`) | yes, measured in the Debian image | measured on macOS while writing | yes, measured in the Alpine image | not covered |
| `od -An -v -tx1` prints one hex byte per column (lab `bytes`) | yes, measured in the Debian image | measured on macOS while writing | yes, measured in the Alpine image | not covered |
| `tr -cd '\000'` keeps only NUL bytes (lab `records`) | yes, measured in the Debian image | measured on macOS while writing | yes, measured in the Alpine image | not covered |
| `sort` emits nothing before EOF (lab `blocking`) | yes, measured in the Debian image | measured on macOS while writing | yes, measured in the Alpine image | not covered |

The GNU and BusyBox columns come from running the probe modes once by hand on 2026-11-28 with the Debian image's GNU tools and the Alpine image's BusyBox applets (BusyBox applets were also forced first in `PATH` in the Debian image, with the same results).

PowerShell-side portability is about versions, not shells.
Windows PowerShell 5.1 has no `&&` and `||` (added in 7, about_Pipeline_Chain_Operators), no `ForEach-Object -Parallel` (7.0, ForEach-Object), no `$PSNativeCommandArgumentPassing` (7.3, about_Preference_Variables), and no byte-preserving native pipes (7.4, about_Pipelines).
Windows PowerShell also differs in file encodings: any Unicode encoding except `UTF7` creates a BOM there (about_Character_Encoding).
For how PowerShell sits next to WSL, MSYS2, and Cygwin on Windows, see [[Windows-Shells-WSL-MSYS2-and-Cygwin]]; for the other object-oriented shell see [[Nushell]].

## Worked example

The lab is [lab](../labs/06-powershell-pipelines/).
`pwsh` is not required: the lab proves the byte-stream side of every contrast in this note, because the PowerShell side is documented by the sources above and was not executable on the machine that wrote it (it was later run once by hand, see below).
The two probes below are the lab's real code, copied verbatim from `pipeline-probe.sh` (lines 14 to 53).
They use one harness for two experiments, so the only variable is whether `sort` sits in the middle.

```sh
# produce DIR TENTHS: write one line, wait up to TENTHS tenths of a second for DIR/seen, then write a
# second line, and record in DIR/verdict whether the consumer had read line one in time.
produce() {
  printf 'first\n'
  n=0
  while [ ! -e "$1/seen" ] && [ "$n" -lt "$2" ]; do
    /bin/sleep 0.1
    n=$((n + 1))
  done
  if [ -e "$1/seen" ]; then
    echo early >"$1/verdict"
  else
    echo blocked >"$1/verdict"
  fi
  printf 'second\n'
}

# consume DIR: read one line, announce it by creating DIR/seen, then drain the rest.
consume() {
  read -r a
  : >"$1/seen"
  cat >/dev/null
  printf '%s\n' "$a"
}

case $mode in
  stream)
    # Waits up to 10 s for the consumer; a pipeline that buffered its whole input would time out.
    dir=${2:?dir}
    got=$(produce "$dir" 100 | consume "$dir")
    verdict=$(cat "$dir/verdict")
    printf 'first_read=%s verdict=%s\n' "$got" "$verdict"
    ;;
  blocking)
    # sort cannot emit before EOF, so the consumer never sees line one while the producer waits.
    dir=${2:?dir}
    got=$(produce "$dir" 30 | sort | consume "$dir")
    verdict=$(cat "$dir/verdict")
    printf 'first_read=%s verdict=%s\n' "$got" "$verdict"
    ;;
```

The harness is a handshake, not a timing test.
The consumer announces that it has read line one by creating `DIR/seen`, and the producer records in `DIR/verdict` whether that file appeared while it waited.
In `stream` the producer waits up to 10 seconds for a signal that normally arrives in milliseconds; in `blocking` the producer waits 3 seconds for a signal that cannot arrive, because `sort` has not yet emitted anything, so the wait is the experiment.

The output below was captured with `LAB_SHELL=bash` (GNU bash 5.3.15, macOS arm64, Darwin 27.3.0) through `bats --timing`, and each probe was also run by hand under macOS `/bin/bash` 3.2.57, zsh 5.9.2, Homebrew dash, and `/bin/ksh` (ksh93u+ 2012-08-01), which printed the same lines for `stream`, `blocking`, `records`, `bytes`, and `early`:

```text
1..9
ok 1 stream: a downstream stage reads record one before the producer has written record two in 146ms
ok 2 blocking: a sort stage holds every record until EOF, so the consumer is starved in 3367ms
ok 3 records: a newline in a file name splits one record into two, a NUL does not in 40ms
ok 4 bytes: a pipe carries NUL, high bytes, CR LF and Ctrl-Z through two external stages unchanged in 30ms
ok 5 status: the pipeline status is the last stage, a leading ! negates it in 60ms
ok 6 status: pipefail exists in every family but posh, and dash only in builds that carry it in 64ms
ok 7 lastpipe: only zsh and ksh93 keep an assignment made by the last stage in 46ms
ok 8 early: a consumer that exits early stops an endless producer in 31ms
ok 9 an unknown probe mode is rejected with status 2 in 24ms
```

The probes print these lines, which the tests assert:

```text
stream:   first_read=first verdict=early
blocking: first_read=first verdict=blocked
records:  newline_records=2 nul_records=1
bytes:    00ff800d0a1a
status:   last_ok=0 last_fail=1 negated=1 pipefail=1
lastpipe: x=parent        (x=child under zsh and ksh93)
early:    yyy
```

How to read it.
`verdict=early` is the Unix pipeline doing what the PowerShell pipeline also does by recursion: the first record is consumed before the second exists.
`verdict=blocked` is `Sort-Object`'s shape.
`newline_records=2 nul_records=1` is the reason PowerShell moves objects: one file name that contains a newline is one record to `find -print0` and two records to every line-oriented consumer, and a text pipeline cannot tell them apart.
`00ff800d0a1a` is what "bytes preserved" means; PowerShell before 7.4 could not promise it for native stages, and since 7.4 can only for native-to-native, native-to-file, and a `byte[]` sent into a native stdin (about_Pipelines).

The PowerShell counterparts are not part of the lab; they were run once by hand under PowerShell 7.6.10 (linux-arm64 release, Debian 13 matrix image, 2026-11-28):

```powershell
# Streaming interleave: derived from Pipe.AddToPipe with OutBufferCount = 0
1..3 | ForEach-Object { Write-Host "p$_"; $_ } | ForEach-Object { Write-Host "c$_" }
# printed, one per line: p1 c1 p2 c2 p3 c3

# Early stop: the upstream stops after the second object
1..5 | ForEach-Object { Write-Host "p$_"; $_ } | Select-Object -First 2
# printed, one per line: p1 1 p2 2; p3 is never produced
```

## Pitfalls

> [!warning] Select-Object -First stops an upstream that has side effects
> Trigger: `Get-ChildItem *.txt -ReadOnly | Rename-Item -NewName {$_.BaseName + "-ro.txt"} -PassThru | Select-Object -First 5`.
> Symptom: only five files are renamed, because `Select-Object` stops the command that generates the objects after five (Select-Object.cs, `ProcessRecord`).
> The documentation shows this exact case and says that without `-Wait` "only the first five read-only files would be renamed" (Select-Object, Example 9).
> Fix: add `-Wait` when upstream side effects must complete, or select first and act second.

> [!warning] A hashtable or a string is not enumerated
> Trigger: `@{"One"=1;"Two"=2} | Measure-Object`.
> Symptom: `Count : 1`, because `IDictionary` types are sent as one object (about_Pipelines).
> Fix: pipe `$h.GetEnumerator()` for entries, and use `,$array` to send an array as one object.

> [!warning] Piping binary through a native command before 7.4
> Trigger: `curl -s -L $uri | tar -xzvf - -C .` on PowerShell older than 7.4 (and Windows PowerShell 5.1).
> Symptom: corrupted archive, because "piping or redirecting output from a native program that outputs raw byte data converted the output to .NET strings" (about_Pipelines).
> Fix: use 7.4 or later, or let the native tools write and read a file; note that `2>&1` also forces string handling (about_Pipelines).

> [!warning] A comparison operator that is a redirection
> Trigger: `if (36 > 42) { "true" } else { "false" }`.
> Symptom: prints `false` and creates a file named `42` containing `36` (about_Redirection).
> Fix: use `-gt`, `-lt`, and `-eq`; `<` is a parser error, "reserved for future use".

> [!warning] Redirected tables are truncated to the console width
> Trigger: `Get-ChildItem Env:\Path > path.log` on an 80-column console.
> Symptom: the value is cut at 80 characters with an ellipsis in the file (about_Redirection).
> Fix: emit data with `Export-Csv` or `ConvertTo-Json`, or set `$PSDefaultParameterValues['Out-File:Width']`, accepting the memory cost the page names.

> [!warning] A failing native command is silent unless you ask
> Trigger: `$ErrorActionPreference = 'Stop'` followed by a native command that exits 1.
> Symptom: the script continues, because the native exit code only becomes an error record when `$PSNativeCommandUseErrorActionPreference` is `$true` (about_Preference_Variables; NativeCommandProcessor.cs, `Complete`).
> Fix: set that variable in the script scope, and switch it off locally for tools such as `robocopy` whose nonzero codes are not errors, as the documentation shows.

> [!warning] Parallel output order and stray errors
> Trigger: `1..3 | ForEach-Object -Parallel { Write-Error "Error: $_" }`.
> Symptom: the documented output lists 1, 3, 2, and a `throw` for `3` in `1..5` stops only that iteration (ForEach-Object, Examples 15 and 16).
> Fix: tag each result with its input and sort afterward, and do not rely on side-effect order.

> [!warning] Unbounded buffering behind a native producer
> Trigger: a native command that emits gigabytes feeding a slow `ForEach-Object`.
> Symptom: memory growth, because the reader callbacks fill a parameterless `BlockingCollection` while the pipeline thread works (NativeCommandProcessor.cs, `InitOutputQueue`; inferred from the constructor, not measured here).
> Fix: do the filtering in a native stage (`grep`, `jq`) so it is still byte-to-byte, or write to a file and read it back in streaming form.

> [!warning] A text pipeline cannot represent a hostile file name
> Trigger: a name containing a newline fed through a line-oriented consumer.
> Symptom: the lab's `records` mode reports two records for one name.
> Fix: use NUL delimiters (`find -print0`, `xargs -0`) in POSIX shells, or objects in PowerShell; see [[Hostile-Filenames]] and [[Find-Print0-and-Exec-Plus]].

> [!warning] Pasting a leading-pipe pipeline
> Trigger: right-click pasting a multi-line pipeline whose continuation lines begin with `|`.
> Symptom: the first line executes alone (about_Pipelines).
> Fix: paste with `Ctrl+V`, or end each line with `|`.

## Security and robustness

- Objects are a defense against delimiter injection, not a license for string building: the lab's `records` mode shows the failure that typed property access avoids, but a string handed to `Invoke-Expression` or to `cmd.exe` is still code or a raw command line, and the documentation says batch-file arguments are "raw command-line strings" that "untrusted input should be passed another way" (about_Preference_Variables).
- Treat the native boundary as the trust boundary: bytes go out through `$OutputEncoding`, come back as decoded lines, and stderr lines become error records, so a hostile program can inject error records and text that look like cmdlet output.
- Make failure explicit: set `$ErrorActionPreference = 'Stop'` and `$PSNativeCommandUseErrorActionPreference = $true` in the scope of a script, and check `$LASTEXITCODE` for tools whose nonzero codes carry information.
- Cleanup in `end` does not run for a command stopped upstream by `Select-Object`; use `try` and `finally` inside the producing stage when it holds a resource.
- Pin the encoding at the boundary: set `$OutputEncoding` to match `[Console]::InputEncoding` for the consumer, because the documentation says they should align in most scenarios (about_Preference_Variables).
- Bound memory: `Sort-Object` and the unbounded native output queue grow with input; prefer streaming stages and bound the input.

## The principal's view

The decision is where the structure lives.
In a POSIX pipeline the structure is a convention between two programs (a delimiter, a column order, a `--json` flag), which makes the pipeline universal, concurrent, and kernel-backpressured, and makes every consumer a parser.
In a PowerShell pipeline the structure is the .NET type, which makes consumers short and safe against delimiter bugs and makes the pipeline single-threaded, in-process, and tied to PowerShell's type system, so everything outside it is a lossy text or byte boundary.

Choose the object pipeline when the producers are PowerShell cmdlets or .NET APIs (Windows administration, Azure and Microsoft 365 tooling, anything whose data is already objects), when volumes are modest, and when the operators are people who will read the script.
Choose POSIX pipes when the data is a byte stream, when volume or latency matters, when you need stage-level concurrency or `xargs -P` style fan-out (see [[Bounded-Job-Pools]]), or when the script must run on a minimal Linux image where the only shell is dash or BusyBox ash.
Choose a real language (Python, Go, Rust) when the pipeline has branching, retries, or state, because neither model is a good place for a dozen stages and an error policy.

The trade-offs to name in a design review are these.
PowerShell buys safety from text parsing and pays with a runtime dependency (the .NET runtime and a support policy that ended 7.4 and 7.5 on 2026-11-10 and runs 7.6 LTS to 2028-11-14), and with the sharp edges of a 7.x feature matrix (`&&`, `-Parallel`, byte pipes, argument passing) that differ across the Windows PowerShell 5.1 still shipped on Windows hosts.
POSIX buys universality and concurrency and pays with parsing bugs, so any pipeline that carries names, JSON, or user text must say how it delimits records and how it learns of an upstream failure (`pipefail` or `PIPESTATUS`, see [[Pipelines-and-and-or-lists]]).
Bridging the two costs a serialization step (`ConvertTo-Json | jq`, `ConvertFrom-Json`), and `ConvertFrom-Json` enumerates arrays unless you pass `-NoEnumerate`, so a round trip needs a test (ConvertFrom-Json, PowerShell-Docs 7.5).

When PowerShell is the right shell for a Windows estate but the team also owns Linux, standardize on its object features for the Windows side and keep the shared automation in POSIX `sh` with a ShellCheck gate, and put the boundary in a documented JSON contract rather than in a text format.

## Interview questions

> [!question] L5: What flows through a PowerShell pipeline, and what flows through a Unix one?
>
> > [!success]- Answer
> > A Unix pipe carries bytes, and the meaning of those bytes is a convention between the two programs.
> > A PowerShell pipeline carries .NET objects, one at a time, between commands in one process.
> > Bytes appear only at a native command, where objects are rendered to text and encoded on the way in and lines are decoded into strings on the way out.
> >
> > Follow-up: Which flag gave PowerShell byte-safe native pipes, and which pipes does it cover?

> [!question] L5: What is the difference between `ByValue` and `ByPropertyName` pipeline binding?
>
> > [!success]- Answer
> > `ByValue` binds the whole incoming object when its type matches or can be converted to the parameter's type.
> > `ByPropertyName` binds only when the object has a property named like the parameter.
> > The binder tries value without coercion, property name without coercion, value with coercion, and property name with coercion, in that order.
> >
> > Follow-up: How do you see which step failed?
> > Follow-up answer: `Trace-Command -Name ParameterBinding -PSHost`.

> [!question] L5: Predict the output
>
> ```powershell
> 1..3 | ForEach-Object { Write-Host "p$_"; $_ } | ForEach-Object { Write-Host "c$_" }
> ```
>
> > [!success]- Answer
> > `p1 c1 p2 c2 p3 c3`.
> > `Pipe.AddToPipe` calls the downstream `DoExecute` inside the upstream write because `OutBufferCount` is 0, so each object reaches the end before the next is produced.
> > This answer was derived from the source and then confirmed by one run under PowerShell 7.6.10 on Linux (2026-11-28).
> >
> > Follow-up: What changes if the second command is `Sort-Object`?
> > Follow-up answer: All `p` lines first, since it emits in `EndProcessing`.

> [!question] L6: Why does `Get-ChildItem -ReadOnly | Rename-Item -PassThru | Select-Object -First 5` rename only five files, and how do you fix it?
>
> > [!success]- Answer
> > `Select-Object` throws `StopUpstreamCommandsException` once it holds five objects, and the pipeline processor stops every command upstream of it.
> > `Rename-Item` is upstream, so it never sees file six.
> > Add `-Wait` to disable the optimization, or restructure so that the action finishes before you take a sample.
> >
> > Follow-up: Does `Sort-Object | Select-Object -First 5` benefit from the optimization?
> > Follow-up answer: No, `Sort-Object` already consumed everything.

> [!question] L6: Debug this script
>
> ```powershell
> $ErrorActionPreference = 'Stop'
> tar -xzf release.tgz
> Remove-Item ./old -Recurse
> ```
> The script deleted `./old` although `tar` failed with exit code 2.
>
> > [!success]- Answer
> > `$ErrorActionPreference` governs PowerShell error records, and a native exit code only becomes one when `$PSNativeCommandUseErrorActionPreference` is `$true` (about_Preference_Variables, 7.5).
> > Set it in the script scope, or test `$LASTEXITCODE` explicitly and throw before `Remove-Item`.
> > Disable the preference locally for tools whose nonzero codes are informational, as the documentation does for `robocopy`.
> >
> > Follow-up: What is `$LASTEXITCODE` after `native1 | native2`?
> > Follow-up answer: The exit code of the native command that completed last, which is the rightmost one, since the variable is global and set in `Complete`; `$?`, by contrast, is False if either stage failed (both measured under 7.6.10).

> [!question] L6: With a native command in the middle of a pipeline, what exactly do the bytes look like on each side?
>
> > [!success]- Answer
> > Into the child, the engine encodes with `$OutputEncoding` and, for non-string objects, first formats them with `Out-String -Stream`, except that a `byte` or `byte[]` is written raw.
> > Out of the child, the engine reads lines through `BeginOutputReadLine` and decodes them with `$PSApplicationOutputEncoding` or `[Console]::OutputEncoding`.
> > Only native to native and native to file (7.4 and later) keep raw bytes, and `2>&1` turns that off.
> >
> > Follow-up: Why is the queue behind a native producer a memory risk?
> > Follow-up answer: It is an unbounded `BlockingCollection`.

> [!question] L7+: Why can the PowerShell object pipeline not give you Unix-style concurrency, and what does `ForEach-Object -Parallel` change?
>
> > [!success]- Answer
> > Stages are connected by a recursive method call on one thread (`Pipe.AddToPipe` calling `DoExecute`), so only one stage runs at any moment and the producer is suspended while the consumer works.
> > `-Parallel` runs the script block per input object in pooled runspaces (default throttle 5), which parallelizes one stage over a collection and loses ordering.
> > It does not make two different commands run at once, and each runspace has its own scope, so state needs `$Using:` or a thread-safe collection.
> >
> > Follow-up: When is `-Parallel` slower than a plain loop?
> > Follow-up answer: When the work per item is small against runspace creation and marshalling, as the documentation itself warns.

> [!question] L7+: Compare how a consumer stops a producer in POSIX and in PowerShell, including a native producer.
>
> > [!success]- Answer
> > In POSIX the consumer exits, the kernel closes the read end, and the producer's next write raises `SIGPIPE` or returns `EPIPE`; the shell reports it in the pipeline status under `pipefail` (141 in most shells, 397 in yash, and 1 in ksh93u+m, whose socket stages make the write fail with `ECONNRESET`; measured in the shell matrix images, and see the sibling note).
> > In PowerShell `Select-Object` throws `StopUpstreamCommandsException`, upstream commands skip `EndProcessing`, and the engine does not wait for them.
> > A native producer is a separate process, so it still needs the OS to tell it: the engine path for stopping the child was not traced, and .NET's `SIGPIPE` disposition (`SIG_IGN`, preserved across exec, measured as `SigIgn` bit 12 in a child of `pwsh` 7.6.10) means the child sees an `EPIPE` error instead of dying of a signal.
> > Measured under 7.6.10, a native producer piped into `Select-Object -First 2` returned promptly, while native-to-native `yes | head -n 3` printed three lines and never returned.
> >
> > Follow-up: How would you prove the child's `SIGPIPE` disposition on your platform?
> > Follow-up answer: Read `SigIgn` in `/proc/PID/status` of a child spawned by `pwsh`.

> [!question] L7+: You must replace a 200-line bash pipeline that parses `ls -l` and `ps` output with PowerShell for a Windows fleet; what do you decide, and what do you test?
>
> > [!success]- Answer
> > Use cmdlets that emit objects (`Get-ChildItem`, `Get-Process`) so that property access replaces column parsing, and keep native tools only where no cmdlet exists.
> > Pin the PowerShell version in the runbook (7.4 or later for byte-safe native pipes and `$PSNativeCommandUseErrorActionPreference`), set `$ErrorActionPreference = 'Stop'`, and add explicit `$LASTEXITCODE` checks.
> > Test hostile names (newline, leading dash, non-ASCII), early termination with `-First`, large inputs for memory growth in `Sort-Object`, and the encoding round trip through `$OutputEncoding`.
> >
> > Follow-up: What do you keep in POSIX sh?
> > Follow-up answer: Anything that must also run on Linux images without PowerShell and that moves bulk bytes.

## Related

Prerequisites: [[Fish]]

Next: [[Nushell]]

See also: [[Pipelines-and-and-or-lists]], [[Pipes-and-FIFOs]], [[SIGPIPE-and-EPIPE]], [[Hostile-Filenames]], [[Find-Print0-and-Exec-Plus]], [[Windows-Shells-WSL-MSYS2-and-Cygwin]], [[Shell-Landscape-What-Runs-Where]], [[Choosing-a-Shell]], [[Oils-and-YSH]], [[Elvish]]

## Further reading

- POSIX.1-2024 Shell Command Language, 2.9.2 Pipelines and 2.13 Shell Execution Environment: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the byte-pipe contract, the `pipefail` status table, and the "any or all commands in the current environment" extension.
- about_Pipelines (PowerShell-Docs 7.5): https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Pipelines.md - one-at-a-time processing, enumeration exceptions, binding, native byte pipes.
- about_Redirection (PowerShell-Docs 7.5): https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Redirection.md - the six streams, `>&1` only, width truncation, encodings.
- about_Pipeline_Chain_Operators: https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Pipeline_Chain_Operators.md - `&&` and `||` semantics in terms of `$?`.
- about_Preference_Variables: https://raw.githubusercontent.com/MicrosoftDocs/PowerShell-Docs/main/reference/7.5/Microsoft.PowerShell.Core/About/about_Preference_Variables.md - `$OutputEncoding`, `$PSNativeCommandUseErrorActionPreference`, `$PSNativeCommandArgumentPassing`.
- PowerShell `pipeline.cs`: https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/pipeline.cs - `PipelineProcessor`, the `Start`, `Inject`, and `DoCompleteCore` protocol.
- PowerShell `Pipe.cs`: https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/Pipe.cs - the streamlet recursion and `OutBufferCount`.
- PowerShell `NativeCommandProcessor.cs`: https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/System.Management.Automation/engine/NativeCommandProcessor.cs - redirection decisions, byte pipes, `$LASTEXITCODE`.
- PowerShell `Select-Object.cs`: https://raw.githubusercontent.com/PowerShell/PowerShell/master/src/Microsoft.PowerShell.Commands.Utility/commands/utility/Select-Object.cs - `StopUpstreamCommandsException` and the `-Wait` switch.
- .NET runtime `signal.cpp`: https://raw.githubusercontent.com/dotnet/runtime/main/src/coreclr/pal/src/exception/signal.cpp - why `SIGPIPE` is ignored in every .NET process on Unix.
