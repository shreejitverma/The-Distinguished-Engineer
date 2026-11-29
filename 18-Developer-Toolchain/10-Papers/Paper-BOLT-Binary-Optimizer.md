---
type: paper
track: [sde, distinguished, low-latency, quant-dev]
level:
status: solid
last_reviewed:
sources:
  - "Maksim Panchenko, Rafael Auler, Bill Nell, Guilherme Ottoni, BOLT: A Practical Binary Optimizer for Data Centers and Beyond, IEEE/ACM CGO 2019, arXiv:1807.06735v2, 2018, https://arxiv.org/abs/1807.06735"
  - "Guilherme Ottoni, Bertrand Maher, Optimizing Function Placement for Large-Scale Data-Center Applications, IEEE/ACM CGO 2017, https://research.fb.com/wp-content/uploads/2017/01/cgo2017-hfsort-final1.pdf"
  - "Andy Newell, Sergey Pupyrev, Improved Basic Block Reordering, IEEE Transactions on Computers, 2020, arXiv:1809.04676, https://arxiv.org/abs/1809.04676"
  - "Han Shen, Krzysztof Pszeniczny, Rahman Lavaee, Snehasish Kumar, Sriraman Tallam, Xinliang David Li, Propeller: A Profile Guided, Relinking Optimizer for Warehouse-Scale Applications, ASPLOS 2023 (Proceedings of the 28th ACM ASPLOS, Volume 2), pp. 617-631, DOI 10.1145/3575693.3575727, https://research.google/pubs/propeller-a-profile-guided-relinking-optimizer-for-warehouse-scale-applications/"
  - "LLVM Project, BOLT README, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/README.md"
  - "LLVM Project, BOLT command line argument reference, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/docs/CommandLineArgumentReference.md"
  - "LLVM Project, Optimizing Clang: A Practical Example of Applying BOLT, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/docs/OptimizingClang.md"
  - "LLVM Project, Optimizing Linux Kernel with BOLT, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/docs/OptimizingLinux.md"
  - "LLVM Project, BOLT Address Translation (BAT), llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/docs/BAT.md"
  - "LLVM Project, Code Heatmaps, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/docs/Heatmaps.md"
  - "LLVM Project, bolt/lib/Rewrite/RewriteInstance.cpp and BinaryPassManager.cpp, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/lib/Rewrite/BinaryPassManager.cpp"
  - "LLVM Project, bolt/lib/Profile/DataAggregator.cpp and bolt/include/bolt/Profile/DataAggregator.h, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/lib/Profile/DataAggregator.cpp"
  - "LLVM Project, bolt/lib/Profile/StaleProfileMatching.cpp, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/lib/Profile/StaleProfileMatching.cpp"
  - "LLVM Project, bolt/lib/Passes/HFSort.cpp, bolt/include/bolt/Passes/HFSort.h, and ReorderFunctions.cpp, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/lib/Passes/HFSort.cpp"
  - "LLVM Project, bolt/lib/Passes/BinaryPasses.cpp (ReorderBasicBlocks) and ReorderAlgorithm.cpp, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/lib/Passes/BinaryPasses.cpp"
  - "LLVM Project, bolt/lib/Passes/SplitFunctions.cpp and bolt/lib/Utils/CommandLineOpts.cpp, llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/lib/Passes/SplitFunctions.cpp"
  - "LLVM Project, llvm/lib/Transforms/Utils/CodeLayout.cpp and llvm/include/llvm/Transforms/Utils/CodeLayout.h (ExtTSP and CDSort), llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/llvm/lib/Transforms/Utils/CodeLayout.cpp"
  - "LLVM Project, LLVM 14.0.0 Release Notes (Changes to BOLT), 2022, https://releases.llvm.org/14.0.0/docs/ReleaseNotes.html"
  - "Python Software Foundation, What's New In Python 3.12 (Optimizations), 2023, https://docs.python.org/3.12/whatsnew/3.12.html"
  - "Linux kernel contributors, arch/x86/events/intel/lbr.c at v6.12 (lbr_nr per microarchitecture), 2024, https://github.com/torvalds/linux/blob/v6.12/arch/x86/events/intel/lbr.c"
  - "Linux kernel contributors, arch/x86/events/amd/brs.c and arch/x86/events/amd/lbr.c at v6.12 (AMD branch sampling and LBR v2), 2024, https://github.com/torvalds/linux/blob/v6.12/arch/x86/events/amd/brs.c"
  - "Crossref record for the BOLT paper (pages 2-14, DOI 10.1109/CGO.2019.8661201), https://api.crossref.org/works/10.1109/CGO.2019.8661201"
  - "Crossref record for the Propeller paper (ASPLOS 2023, pp. 617-631), https://api.crossref.org/works/10.1145/3575693.3575727"
  - "LLVM Project, bolt/lib/Passes/IdenticalCodeFolding.cpp (-icf default none), llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/bolt/lib/Passes/IdenticalCodeFolding.cpp"
  - "LLVM Project, clang/lib/Driver/ToolChains/Clang.cpp and CommonArgs.cpp (no ext-tsp flag passed), llvm-project tag llvmorg-23.1.6, 2026, https://github.com/llvm/llvm-project/blob/llvmorg-23.1.6/clang/lib/Driver/ToolChains/Clang.cpp"
---

# Paper: BOLT: A Practical Binary Optimizer for Data Centers and Beyond (Panchenko et al. 2019)

> [!summary] Claim:
> BOLT is a static post-link optimizer: it disassembles a finished x86-64 ELF executable, rebuilds a control flow graph per function, attaches an LBR-based sample profile to that CFG, and rewrites the binary with a new code layout (basic block order, hot/cold splitting, function order) plus a handful of low-level cleanups.
> Its key insight is that profile data injected at the last stage maps onto the machine code with no loss, while a compiler must project binary-level samples back through inlining and other transformations; for code layout that precision outweighs the late stage.
> The paper reports up to 8.0% on Facebook data-center binaries already using function reordering (and LTO for HHVM), and up to 20.4% on Clang and GCC on top of FDO and LTO, and concludes that compile-time, link-time, and post-link FDO are complementary.
> The mechanism that pays is not clever local optimization but locality: hot code packed into a few megabytes of a 148.2 MB text segment, which cuts taken branches, L1 I-cache misses, and iTLB misses.

```mermaid
flowchart TD
    subgraph BUILD["Normal build (any compiler, any linker)"]
        SRC["Source"] --> CC["Compile + optional PGO / ThinLTO"]
        CC --> LD["Link with --emit-relocs"]
        LD --> BIN["Final ELF executable<br/>symbol table + .rela.text kept"]
    end
    subgraph PROF["Profile collection on unmodified binary"]
        RUN["Run on production or representative load"] --> PERF["perf record -e cycles:u -j any,u<br/>LBR taken-branch stacks"]
        PERF --> P2B["perf2bolt<br/>traces: branch, target, next branch<br/>fall-through ranges, mispredict bits"]
        P2B --> FDATA["Profile (.fdata or YAML)"]
    end
    subgraph BOLT["llvm-bolt"]
        D1["Function discovery<br/>symtab + EH frame"] --> D2["Disassemble (LLVM MC)<br/>build CFG per function"]
        D2 --> D3["Attach profile<br/>block and edge counts"]
        D3 --> D4["Pass pipeline<br/>ICF, ICP, peepholes, reorder-bbs,<br/>split-functions, reorder-functions"]
        D4 --> D5["Emit + link functions<br/>fix CFI, LSDA, DWARF"]
        D5 --> D6["Rewrite ELF<br/>new text, .note.bolt_info"]
    end
    BIN --> RUN
    BIN --> D1
    FDATA --> D3
    D6 --> OUT["Optimized executable<br/>hot code packed together"]
```

## 1. Bibliographic Metadata

| Field | Value |
| :--- | :--- |
| Title | BOLT: A Practical Binary Optimizer for Data Centers and Beyond |
| Authors | Maksim Panchenko, Rafael Auler, Bill Nell, Guilherme Ottoni (Facebook, Inc., Menlo Park, CA) |
| Venue | IEEE/ACM International Symposium on Code Generation and Optimization (CGO) 2019, pp. 2-14, DOI 10.1109/CGO.2019.8661201 (page range and DOI per the Crossref record) |
| Primary URL | https://arxiv.org/abs/1807.06735 (the text read for this note is arXiv v2, 12 Oct 2018) |
| Original code home | github.com/facebookincubator/BOLT (paper footnote 1); in the LLVM monorepo since LLVM 14.0.0 |
| Directly builds on | Ottoni and Maher, HFSort (CGO 2017); Pettis and Hansen, Profile Guided Code Positioning (PLDI 1990); Chen et al., AutoFDO (CGO 2016) |
| Companion algorithm paper | Newell and Pupyrev, Improved Basic Block Reordering (IEEE Trans. Computers 2020, arXiv:1809.04676), which supplies the ExtTSP block layout |

The paper is a systems paper with an empirical evaluation, not a theory paper.
Its durable contribution is the argument in its Section 2 plus the open-source tool that realized it.

## 2. The Core Problem

### The front end is the bottleneck for big binaries

Data-center applications carry very large code footprints.
The paper says binaries "may contain over 100 MB of code" (Section 3), and the HFSort study of Facebook servers (Ottoni and Maher, Table 1) lists four applications with 70 to 199 MB of text.
For HHVM in that table the measured numbers are 29.68 L1 I-cache misses and 1.28 iTLB misses per thousand instructions, at 0.53 instructions per cycle.
Those are front-end stall numbers: the core cannot fetch instructions fast enough to keep its out-of-order engine busy, and no loop in the source is hot enough to point at.
The only lever left is layout: put the code that actually runs next to each other.

### Why compile-time FDO does not solve it cheaply

Feedback-directed optimization (FDO, also called PGO) fixes layout using execution counts, but the paper names two obstacles (Sections 1 and 2.1):

- Instrumentation-based profiling needs a special build and "typically incurs very significant CPU and memory overheads", which makes instrumented binaries inappropriate for production traffic.
  The paper gives no multiplier.
- Sample-based profiling (Intel LBR, as used by AutoFDO and HFSort) fixes the overhead, but the samples are addresses in the final binary, and the compiler must map them back to its IR after its own transformations.

The mapping loss is quantified by citing Chen et al. (2013): at a reasonably low-level representation in GCC the profile was 84.1% accurate, improved to 92.9% with extra techniques (Section 2.2).

### The inlining example (paper Figure 2)

Function `foo` has `if (x > 0)`.
`bar` calls `foo` with positive values and `baz` with negative values, and `foo` is inlined into both.
At the binary level there are two copies of the branch, one in each caller, with opposite biases: for the `bar` copy block B1 should fall through, and for the `baz` copy block B2 should fall through.
If the profile is projected back onto the pre-inlining source, both callers execute equally often, so the branch looks 50/50 and the compiler cannot tell which layout is right for either copy.
Injecting profile after inlining mitigates this inside a module, but not when `foo` lives in another module and inlining only happens at link time.
A post-link tool sees the two copies as the two distinct instruction sequences they are.

### The folklore the paper attacks

The paper states that post-link optimizers (Spike, Etch, FDPR, Ispike) "have not attracted much attention in recent years" because of the intuition that injecting profile late is inferior, since fewer optimizations can use it.
The authors argue this is wrong for code layout specifically, and demonstrate it empirically.

## 3. Key Innovation

The paper's thesis has three parts (its contribution list, Section 1):

1. A description of a modern, open-source, retargetable post-link optimizer built on LLVM.
2. Empirical evidence that a post-link optimizer uses sample-based profiles more accurately than a compiler for code layout.
3. Evidence that compile-time, link-time, and post-link FDO are complementary: none supersedes the others.

The trade being made is explicit.
Earlier injection lets more passes benefit (inlining, register allocation, vectorization decisions).
Later injection gives accurate counts, which is what layout needs.
BOLT accepts "fewer optimizations than a compiler" (conclusion) and applies only the passes whose value does not depend on IR-level information.

Two supporting design choices:

- **Static, not dynamic.** Dynamic binary optimizers (Dynamo, DynamoRIO, StarDBT) must recover their own overhead before they win, so they tend to run fast but weak passes (Section 2.3).
  The cost of the static choice is that dynamically generated code (HHVM's JIT output) is out of reach.
- **Sample-based only.** BOLT consumes `perf` profiles from unmodified production binaries.
  The paper's argument for LBR is in its Section 5.

## 4. Mechanism Details

Facts in this section come from the paper unless a different source is named.
Where a fact is from the LLVM tree it is stamped with the pinned tag `llvmorg-23.1.6` (as of 2026-11), because the shipped tool has drifted from the 2018 paper.
The sibling note [[Linkers-LTO-PGO-AutoFDO-and-BOLT]] owns day-to-day tool usage; this note owns the paper and the mechanisms behind it.

### 4.1 Inputs, relocations mode, and why the linker matters

BOLT began by working inside existing function boundaries and later gained a more ambitious mode (Sections 3.1 and 3.2).

**Non-relocation mode** relies on ELF symbol tables only.
It can reorder blocks within each function's allocated space but cannot move functions.
If an optimized function no longer fits, BOLT splits cold code into a newly created segment.
The paper calls this splitting "involuntary" and notes it brought no benefit beyond straightening code.
The cause is an x86 detail: a conditional branch is 2 bytes when its signed offset fits in 8 bits and 6 bytes otherwise, so moving cold code far away tends to grow hot code.

**Relocations mode** changes the position of every function.
It depends on relocations the linker already records (`--emit-relocs` in both BFD and gold, per the paper).
Even with those, information is missing: relative offsets for PIC jump tables are removed by the linker, and some cross-function references to local functions within one compilation unit never reach the linker.
So BOLT must still disassemble everything correctly before moving anything.
The authors chose a standalone tool instead of a linker plugin because there are several open-source Linux linkers and the one in use varies.

Current behavior in the tree (Linux, as of 2026-11, llvmorg-23.1.6):

- BOLT reads x86-64 and AArch64 ELF binaries (README).
  The source also contains RISC-V handling, including a pass that fixes RISC-V calls and a check that rejects RV32 input unless it is a statically linked, non-PIE binary (`RewriteInstance.cpp`, `BinaryPassManager.cpp`).
  The README does not list RISC-V as a target, so treat it as undocumented rather than supported.
- Relocation mode is on when relocations against code are present, and `-relocs` forces it; asking for it without them is the error `relocations against code are missing from the input file` (`RewriteInstance.cpp`).
- `-reorder-functions` without relocations is an error: `function reordering only works when relocations are enabled`.
- A stripped binary is rejected unless `--allow-stripped` is passed.
- Binaries containing `__asan_init...` or `__llvm_coverage_mapping...` symbols are rejected as sanitizer or coverage builds.
- A binary already processed by BOLT is rejected: `input file was processed by BOLT. Cannot re-optimize`.
- On x86, lite mode (skip cold functions) is switched on by default unless `-strict` or `-use-old-text` is given (`RewriteInstance.cpp`).
- The README says BOLT is incompatible with `-freorder-blocks-and-partition`, which GCC 8 and later enable by default, so GCC builds need `-fno-reorder-blocks-and-partition`.

The check for relocation mode is cheap to do by hand (README): look for a `.rela.text` section.
For why the linker keeps this data and what each relocation type means, see [[Symbols-Relocations-and-Static-Linking]] and [[ELF-Mach-O-and-PE-Object-Formats]].

### 4.2 The rewriting pipeline (paper Figure 3)

The pipeline has eight stages: function discovery, reading debug info, reading profile data, disassembly, CFG construction, the optimization pipeline, emit and link functions, and rewrite the binary file.

**Function discovery.**
The paper notes that precise disassembly is undecidable in general.
BOLT uses a hybrid: ELF symbol tables, plus the call frame information that the 64-bit Linux ABI requires, since assembly functions often omit frame information but have symbols.
The tool grew by coverage: it conservatively leaves functions untouched when it cannot build a CFG with full confidence.
BOLT calls the functions it fully understands "simple" and the rest non-simple (Section 6.4).

**Disassembly and CFG.**
BOLT uses LLVM's TableGen-generated disassembler and `MCInst` objects, and reconstructs control flow by analyzing branches.
It adds a generic annotation mechanism to `MCInst` for things like dataflow facts, and a dataflow framework for passes that need register liveness (a technique shared with Ispike).
A prototype ARM port took under a month, which the authors cite as the benefit of building on LLVM.

**Exceptions and debug info (Section 3.4).**
In the CFG each basic block is free to move except the entry block.
Placeholders for DWARF Call Frame Information (CFI) mark where the frame state changes, and BOLT rebuilds all CFI for the new binary from those annotations so the unwinder still works.
The paper's Figure 4 shows a call annotated `handler: .LLP0; action: 1`, which is how an invoke and its landing pad are recorded.
BOLT also updates DWARF debug information; in the shipped tool that is the `-update-debug-sections` option, which adds processing time.
Unwinding mechanics are owned by [[Stack-Unwinding-CFI-and-Exception-ABI]] and DWARF by [[DWARF-Debug-Information-and-Symbol-Bundles]].

**Emit and link.**
The final steps emit functions through LLVM's MC layer and use LLVM's runtime dynamic linker (built for the LLVM JIT) to resolve references among functions and block-level symbols, then rewrite ELF structures.
The shipped tool marks its output: a `.note.bolt_info` note and extra sections with `bolt` in the name, which you can find with `readelf -S` (README).

### 4.3 The profile: LBR, traces, and fall-through reconstruction

#### What the paper argues (Section 5)

Intel's Last Branch Record (LBR) keeps the most recent taken branches.
The paper describes it as a list of the last 32 taken branches "in recent Intel microprocessors"; it is a per-microarchitecture number.
In the Linux kernel at v6.12 (`arch/x86/events/intel/lbr.c`), Nehalem, Sandy Bridge, and Haswell paths set `lbr_nr = 16` and the Skylake path sets 32, and architectural LBR reads its depth from CPUID leaf 0x1C (as of 2026-11, Linux).
The HFSort paper's hardware (Ivy Bridge) had a 16-entry buffer.

Why LBR matters, per the paper:

- It gives accurate counts for critical edges, which cannot be inferred even from perfect basic-block counts.
- It makes block layout resilient to bad sampling.
  In the worst case, where every sample in a function lands in one block, BOLT lays blocks out along the path that leads to that block: "an incomplete layout that misses the ordering of successor blocks, but it is not an invalid nor a cold path".
  Without LBR the same case is a single hot block with no information about how it was reached.
- The event used to trigger sampling hardly matters in LBR mode.
  Across retired instructions, taken branches, and cycles, and several PEBS levels, a workload with a 5.4% BOLT speedup varied by under 1%.
- Without LBR, biased events plus a non-ideal edge-count inference "can cause as much as 5% performance penalty when compared to LBR".
  Tuning can bring non-LBR within 1% on that workload, but if LBR exists one is better off using it.

Even with LBR, profiles contradict flow conservation (a block executes far more often than its sole successor).
The paper contrasts earlier minimum-cost-flow repair (Levin 2007, IBM FDPR) with BOLT's rule: because LBR records only taken branches, BOLT satisfies the flow equation by attributing the surplus flow to the non-taken path, the one naturally missing from the LBR.
It also leans on the compiler's original layout: BOLT puts weight on the fall-through path, so the trace must show a significant number of taken branches that contradict the compiler's layout before BOLT will change it.

Function layout without LBR is degraded more gently: BOLT builds an incomplete call graph from direct calls, weighting edges by samples in the blocks that contain the calls, but this cannot see indirect calls (Section 5.3).

#### What the tool does with a `perf.data` (llvmorg-23.1.6, `DataAggregator.cpp`)

`perf2bolt` (the aggregation mode of `llvm-bolt`) shells out to `perf script -F pid,brstack` and parses each sample.
Each sample is a stack of LBR entries, newest first.
For consecutive entries it builds a `Trace` of three addresses:

| Field | Meaning |
| :--- | :--- |
| `Branch` | source address of the taken branch in this LBR entry |
| `From` | its target, where straight-line execution resumed |
| `To` | source address of the next branch executed, or `BR_ONLY` for the entry at the top of the stack |

The range `[From, To]` is a run of sequential instructions, so every basic-block boundary crossed in that range was a fall-through.
BOLT walks blocks in the original layout from the block holding `From` to the block holding `To`.
If two consecutive blocks have no fall-through successor edge between them, the trace is rejected as a bad LBR.
This is how fall-through counts are recovered from a profile that contains only taken branches.

The top-of-stack entry has no following branch, so its `To` is `BR_ONLY`; `imputeFallThroughs()` fills it from the weighted average fall-through length of other traces with the same branch and target, or 0 bytes for unconditional transfers and 1 byte otherwise.
The mispredict bit from the LBR flags is accumulated per edge (`M` for mispredicted, `P` for predicted).
There is a hardware-bug workaround: on x86 with BAT in use, once any sample has exactly 32 entries, BOLT drops the two newest entries of every later sample (the first two in perf's newest-first order, "last two, in chronological order" per the source comment), because "Intel Skylake (which has 32 LBR entries) sometimes record entry 32 as an exact copy of entry 31".

Profiles without branch stacks use `-ba` (basic samples, `perf script -F pid,event,ip`); the README says the gains are then expected to be lower.
`-nl` is the deprecated spelling of `-ba`.

#### Profile formats and staleness

`perf2bolt` writes a compact `.fdata` profile (or YAML with `-w`/`-profile-format`).
The README says the profile need not come from exactly the same binary, but then some functions become stale, BOLT reports their number, and "the higher the number, the less performance improvement should be expected".
`-infer-stale-profile` enables recovery: per `StaleProfileMatching.cpp`, block content is hashed and stored in the YAML profile, matching guesses counts for blocks that still match, and a network-flow inference (the `profi` algorithm in LLVM's `SampleProfileInference`) reconstructs a realistic profile from the partial one.
The file comment claims that in practice the majority (for example more than 90%) of CFGs get correct counts; treat that as the authors' claim, not a measured guarantee.

`merge-fdata` merges profiles from several workloads (README), and BOLT Address Translation (`--enable-bat`) lets you profile an already-optimized binary and map samples back onto the pre-BOLT binary through a `.note.bolt_bat` section holding translation tables (`BAT.md`).

### 4.4 The optimization passes (paper Table 1)

The 2018 pipeline, in order, from the paper's Table 1:

| # | Pass | What it does |
| :-- | :--- | :--- |
| 1 | strip-rep-ret | Strip `repz` from `repz retq` used for legacy AMD processors |
| 2 | icf | Identical code folding |
| 3 | icp | Indirect call promotion |
| 4 | peepholes | Simple peephole optimizations |
| 5 | inline-small | Inline small functions |
| 6 | simplify-ro-loads | Turn loads of statically known `.rodata` into immediates |
| 7 | icf | Identical code folding, second run |
| 8 | plt | Remove indirection from PLT calls |
| 9 | reorder-bbs | Reorder blocks and split hot/cold (layout) |
| 10 | peepholes | Second run |
| 11 | uce | Eliminate unreachable blocks |
| 12 | fixup-branches | Fix block terminators to match the CFG and layout |
| 13 | reorder-functions | HFSort function ordering (layout) |
| 14 | sctc | Simplify conditional tail calls |
| 15 | frame-opts | Remove unnecessary caller-saved spills |
| 16 | shrink-wrapping | Move callee-saved spills closer to use, if profile says so |

The paper's prose numbers the PLT pass as 7 while its own table lists it as 8; the table is authoritative.

**Design policy: spend I-cache, save I-cache.**
The authors found that for large applications "it is better to aggressively reduce I-cache occupancy, except if the change incurs D-cache overhead".
So BOLT discards all NOPs after reading the input (including compiler alignment NOPs: the space "does not pay off"), strips AMD-friendly REPZ bytes, and uses shorter instruction encodings where possible.
`simplify-ro-loads` aborts when the immediate form would encode larger than the original load.

**ICF** complements the linker's: BOLT can fold functions compiled without `-ffunction-sections` and functions containing jump tables.
It saved about 3% of code size for HHVM on top of the linker's ICF.

**Calls.**
ICP, inlining, and PLT optimization use call frequencies.
BOLT's inlining is "a limited version of what compilers perform", and its remaining opportunities come mostly from more accurate profiles, ICP, and cross-module visibility.
The paper concludes that passes 9 and 13, the two layout passes, "are the most effective ones in BOLT".

#### The pipeline in the shipped tool

The current pass order is registered in `BinaryPassManager.cpp` (as of 2026-11, llvmorg-23.1.6).
The essentials, in registered order:

1. Edge count estimation, program stats, validation.
2. Optional instrumentation (`-instrument`) or hugify.
3. Shorten instructions, remove NOPs (unless `-keep-nops`), normalize CFG, strip rep-ret on x86.
4. ICF (if `-icf` is not `none`), memcpy handling, indirect call promotion, jump-table footprint reduction, rodata load simplification, register reassignment.
5. Inliner, ICF again, PLT calls, three-way branch.
6. Reorder basic blocks, eliminate unreachable blocks, split functions.
7. Loop inversion, tail duplication, CMOV conversion, fix up branches.
8. Reorder functions, populate output functions, and a second run of split functions (needed by the `cdsplit` strategy).
9. Simplify conditional tail calls (placed after function reordering "so that it can tell whether calls are forward/backward accurately"), peepholes, alignment, data reordering, finalize.
10. Frame optimizations, retpoline insertion, instruction lowering.

The source comment explains the ordering constraint for function reordering: it "should come close to last since it uses the estimated hot size of a function to determine the order" and must follow any call-graph change such as inlining.
Most of the paper's optional passes are off by default now (for example `-icf` defaults to `none`, `-reorder-blocks` and `-reorder-functions` default to `none`), so the README recipe passes them explicitly.

### 4.5 Basic block reordering and ExtTSP

#### The progression

The paper's evaluation used `-reorder-blocks=cache+`.
In the tree today `cache+` is a deprecated alias that prints a warning and maps to `ext-tsp` (`BinaryPasses.cpp`).
The algorithm is from Newell and Pupyrev, and the acknowledgments thank Sergey Pupyrev "for his work on improving the basic block layout algorithms used by BOLT".

The traditional goal (Pettis and Hansen) is to maximize fall-through branches.
Newell and Pupyrev show that this can be suboptimal for I-cache and iTLB, and propose a model that combines fall-through and caching effects, with parameters selected using machine learning.

#### The score

ExtTSP ("Extended Traveling Salesman") assigns a layout a score, summed over jumps.
From `CodeLayout.cpp` (llvmorg-23.1.6), for a jump of execution count `C` from the end of block `src` to the start of block `dst`:

- Fall-through (`dst` begins exactly where `src` ends): `weight * C`, with weight 1.0 for conditional and 1.05 for unconditional jumps.
- Forward jump of distance `d` bytes up to 1024: `weight * (1 - d/1024) * C`, with weight 0.1.
- Backward jump of distance `d` up to 640: `weight * (1 - d/640) * C`, with weight 0.1.
- Anything farther scores 0.

The constants are options, but the comment says they are "tuned for the best performance of large-scale front-end bound binaries".
The score is a proxy for I-cache friendliness, not a simulation.

#### The algorithm

It is a greedy chain-merging heuristic (file header of `CodeLayout.cpp`):

- Every block starts as its own chain.
- On each iteration pick the pair of chains whose merge raises the ExtTSP score most.
- Unlike Pettis-Hansen, chain X is first split into X1 and X2, which enlarges the search space.
  The file header lists six gluings (X1-Y-X2, X1-X2-Y, X2-X1-Y, X2-Y-X1, Y-X1-X2, Y-X2-X1), but the implementation's `MergeTypeT` enumerates five: X-Y, Y-X, X1-Y-X2, Y-X2-X1, and X2-X1-Y; X2-Y-X1 is never tried.
- Stop at one chain, or when no merge improves the score; leftover chains are ordered by density.
- Chains are capped at 512 blocks, and splitting is tried only on chains up to 128 blocks (`ext-tsp-max-chain-size`, `ext-tsp-chain-split-threshold`), keeping it tractable on very large functions.

BOLT adds a guard: functions at or below `-tsp-threshold` blocks (default 10, hidden option) use an exact TSP solver instead of the heuristic, and no optimal layout is attempted without a valid profile (`ReorderBasicBlocks::modifyFunctionLayout`).

#### A worked example (hand-computed, not a lab run)

A function with blocks `A` (entry, 16 bytes), `B` (32), `C` (32), `D` (16).
Jumps: A to B conditional count 90, A to C conditional count 10, B to D unconditional count 90, C to D unconditional count 10.
The source order is A, B, C, D, and the hot path is A, B, D.

Source order, addresses A 0-16, B 16-48, C 48-80, D 80-96:

- A to B falls through: 1.0 * 90 = 90.
- A to C is forward by 32 bytes: 0.1 * (1 - 32/1024) * 10 = 0.96875.
- B to D is forward by 32 bytes: 0.1 * (1 - 32/1024) * 90 = 8.71875.
- C to D falls through: 1.05 * 10 = 10.5.
- Total 110.1875.

Layout A, B, D, C, addresses A 0-16, B 16-48, D 48-64, C 64-96:

- A to B falls through: 90.
- B to D falls through: 1.05 * 90 = 94.5.
- A to C forward by 48 bytes: 0.1 * (1 - 48/1024) * 10 = 0.953125.
- C to D is backward by 48 bytes: 0.1 * (1 - 48/640) * 10 = 0.925.
- Total 186.378125.

The hot path becomes a straight line and the cold block is pushed past it, so the score rises from 110.19 to 186.38.
The arithmetic was checked with a one-off script during writing; there is no lab for this note, and no BOLT run produced these numbers.

### 4.6 Function splitting

The paper's pass 9 both reorders and splits blocks into hot and cold clusters, and the cold side goes to a separate region so the hot area stays dense.
Splitting is what makes the heat map in the paper's Figure 9 possible.

Current options (llvmorg-23.1.6, `SplitFunctions.cpp`, `CommandLineOpts.cpp`, `CommandLineArgumentReference.md`):

- `-split-functions` is now a boolean; the paper-era `-split-functions=2` or `=3` is accepted with the warning `specifying non-boolean value ... is deprecated`.
- `-split-strategy` defaults to `profile2` (hot and cold fragment).
  `cdsplit` gives hot, warm, and cold fragments, and runs splitting twice: hot/cold before function reordering and hot/warm/cold after it, so the final function order informs which blocks to keep near their callers.
  Its scoring uses call and jump terms with hidden knobs (`call-scale` 0.95, `call-power` 0.05, `jump-power` 0.15).
  The others are `random2`, `randomN`, and `all`, which are testing strategies.
- `-split-all-cold` outlines as many cold blocks as possible, and `-split-eh` allows splitting C++ exception handling code.
- On x86, a split is reversed if it does not shrink the hot fragment (comparing aligned sizes, `-split-align-threshold` default 2, `-split-threshold` default 0).
- The first block of a function is never outlined.
- Without `-split-eh`, landing pads and blocks containing `invoke` are not outlined.
  For shared objects, a fragment whose landing pads live in several fragments gets trampoline landing pads, because the EH runtime requires an invoke and its landing pad to be reachable within a fragment.

For the profile-driven strategies (`profile2`, `cdsplit`), eligibility requires a valid profile, a full profile (every block has a count), and not all blocks cold.
The paper also notes the incompatibility with GCC's own function splitting: it rebuilt GCC with `-fno-reorder-blocks-and-partition` before running BOLT (Section 6.2.2).

### 4.7 Function reordering: HFSort and C3

#### Pettis-Hansen and the weakness C3 fixes

The Pettis-Hansen function-ordering heuristic works on an undirected weighted call graph: it repeatedly merges the two nodes joined by the heaviest edge, choosing orientations so the heaviest remaining adjacency wins.
Ottoni and Maher identify its weakness: ignoring caller versus callee.
If F calls G and F is laid out before G, the average call distance is `|F|/2`; with G before F it is `|G| + |F|/2`, which can be arbitrarily larger.

#### C3 (call-chain clustering)

C3 uses a directed call graph.
It processes functions in decreasing profile weight; each function's cluster is appended to the cluster of its most likely predecessor (its most common caller).
Merges are blocked only when a cluster exceeds the size threshold, which the HFSort paper sets to the page size.
Final clusters are sorted by density, `time(c) / size(c)`, so most execution time lands in as few pages as possible, and consecutive clusters are placed with no gaps.

The paper's worked example has weights A to B 100, B to C 30, A to C 40, C to D 90, all functions of equal size `|f|` with calls in the middle.
PH yields order B, A, C, D with total call distance `260 |f|`.
C3 yields A, B, C, D with `170 |f|`, a 35% reduction.
Recomputing: 100*1.5+40*0.5+30*1.5+90*0.5 = 260 and 100*0.5+40*1.5+30*0.5+90*0.5 = 170.

#### In BOLT (`HFSort.cpp`, llvmorg-23.1.6)

BOLT's `clusterize()` follows C3 with these constants:

| Constant | Value | Role |
| :--- | :--- | :--- |
| `MinArcProbability` | 0.1 | do not merge a callee into its best caller's cluster unless the arc carries at least this share of the callee's incoming weight |
| `CallerDegradeFactor` | 8 | refuse a merge that would degrade the caller cluster's density by more than 8x |
| `MaxClusterSize` | 1 << 20 (1 MiB) | cap on a merged cluster, in bytes |
| `FrozenPages` | 0 | no pages reserved for the densest functions |
| `HugePageSize` | 2 << 20 (2 MiB) | used by the freeze logic |

The 1 MiB cap differs from the page-size threshold in the HFSort paper; the code comment gives no reason, so treat the paper's value as the design and the code's as the implementation.
Functions with zero samples are not clustered.
The call graph is built from perf data by default (`-cg-from-perf-data` true), ignores recursive calls (`-cg-ignore-recursive-calls` true), and uses hot size (`-reorder-functions-use-hot-size` true).
`-reorder-functions` accepts `none`, `exec-count`, `hfsort`, `hfsort+`, `cdsort`, `pettis-hansen`, `random`, `user`; `hfsort+` is deprecated and becomes `cdsort` with a warning (`ReorderFunctions.cpp`).
Function reordering "works only with relocations".

#### CDSort

CDSort ("cache-directed sort") lives in the same `CodeLayout.cpp` as ExtTSP.
It chains functions by merging pairs of chains while an objective improves, combining a distance term, `count * dist^-0.25`, with a frequency term estimating cache-miss probability, weighted by 0.25 (`CDSortConfig`: `CacheEntries` 16, `CacheSize` 2048, `MaxChainSize` 128, `DistancePower` 0.25, `FrequencyScale` 0.25; as of 2026-11, llvmorg-23.1.6).
The README now recommends `-reorder-functions=cdsort`.

#### Huge pages

The HFSort paper shows that after hot functions are clustered into a small region, mapping just that hot region onto 2 MB pages helps further, while mapping the whole text segment onto huge pages can hurt because there are very few huge iTLB entries (8 on Ivy Bridge).
BOLT exposes this as `-hugify` (puts hot code on 2 MB pages at runtime, no manual call needed) and `-hot-text` (generates hot text symbols for a binary that calls into a hugify helper), per the argument reference.
Page-size interactions with the loader are covered by [[Virtual-Memory-Mmap-and-Process-Address-Space]].

### 4.8 Beyond the paper: instrumentation, heat maps, kernel

- `-instrument` makes BOLT add counters to the binary and write a profile (`/tmp/prof.fdata` per the README) for environments where `perf` is unavailable.
  The CGO paper does not evaluate this mode.
- `llvm-bolt-heatmap -p perf.data <exe>` renders a code heat map in colored ASCII, where each character covers 64 bytes by default (`-block-size`), the layout comparison tool analogous to the paper's Figure 9 (`Heatmaps.md`).
- The kernel guide reports a 2% database TPS gain on a PGO+LTO kernel for a workload spending about 40% of its time in the kernel, and notes BOLT updates DWARF and Linux ORC unwind data (`OptimizingLinux.md`).
  Relocation mode is disabled for the Linux kernel by the tool.

## 5. Evaluation and Limitations

### 5.1 Setup

All measurements are on Linux servers with Intel processors.
The compiler experiments use a dual-node, 20-core (40 threads) Ivy Bridge Xeon E5-2680 v2 at 2.80 GHz with 32 GiB RAM.
Baselines: Facebook binaries built with GCC and function reordering via HFSort (HHVM additionally with LTO); Clang builds from the LLVM "release 60 branch" (the paper's wording), with and without PGO+LTO (PGO from an instrumented bootstrap, LTO as full LTO); GCC 8.2.0 with `make profiledbootstrap` for PGO (no LTO due to build errors).
BOLT options for the compiler experiments: `-reorder-blocks=cache+ -reorder-functions=hfsort+ -split-functions=3 -split-all-cold -split-eh -dyno-stats -icf=1 -use-gnu-stack` (a profile via `perf record -e cycles:u -j any,u` converted by `perf2bolt` to YAML).

### 5.2 Data-center results (Section 6.1)

Five Facebook binaries: HHVM (PHP/Hack VM), TAO (distributed graph cache), Proxygen (load balancer), and two Multifeed services.
BOLT was applied on top of HFSort; the paper states an average speedup of 5.4% and a maximum of 8.0% (HHVM), and all five improved.
HHVM, "despite containing a large amount of dynamically compiled code that is not optimized by BOLT, spends more time in statically compiled code than in the dynamically generated code", and has the largest code size, which makes it the most front-end bound.
A direct FDO or AutoFDO comparison was not possible: instrumentation is impractical in production, and GCC 5.4.1's AutoFDO "caused either internal compiler errors or runtime errors related to C++ exceptions".

For HHVM (Figure 6) the micro-architectural effects the paper reads off the chart include a branch-miss reduction of 11% and an L1 I-cache miss reduction of 18%, with a small 1% D-cache improvement from jump-table reordering and frame optimizations.

### 5.3 Compiler results (Section 6.2)

Profile workload: the paper's training input is "a full build of GCC", and the measurement targets are builds of Clang and three Clang/LLVM source files compiled with `-std=c++11 -O2`.
Stated results:

- On top of GCC with PGO, BOLT gave a 7.45% speedup on a full Clang build.
- On top of Clang with LTO and PGO, BOLT gave a 15.0% speedup on a full Clang build.
- The abstract's headline numbers are up to 20.4% on top of FDO and LTO and up to 52.1% without FDO and LTO; the per-input bars are in Figures 7 and 8, which this note does not transcribe.

Table 2 (BOLT-reported statistics from the input profile, Clang binary), selected rows:

| Metric | Over baseline | Over PGO+LTO |
| :--- | :--- | :--- |
| taken forward branches | -83.9% | -61.1% |
| taken branches | -69.8% | -44.3% |
| executed instructions | -1.2% | -0.7% |
| non-taken conditional branches | +60.0% | +13.7% |
| taken conditional branches | -70.6% | -46.6% |

The shape is the point: instruction count barely moves, while taken branches collapse, which is exactly "straighter code", not "less code".

### 5.4 Why compilers miss it (Sections 6.3 and 6.4)

`-report-bad-layout` over the PGO+LTO Clang found hot functions with cold blocks interleaved; the majority came from inlining as in Figure 2.
The paper's Figure 10 shows a block with execution count 0 sitting between two hot blocks joined by a taken forward branch.
The block's source is not cold in general, only at this inlined call site.

Heat maps (Figure 9) show HHVM's 148.2 MB text.
Each map is 64 by 64 blocks of 36,188 bytes, in log scale.
After BOLT, hot code occupies about 4 MB rather than spreading across the 148.2 MB range.
Residual activity outside the dense area belongs to functions BOLT ignored because they contain an indirect tail call: BOLT cannot tell whether such a jump leaves the function or goes to another block of it, so it marks the function non-simple and leaves it untouched.
A 160 KB cold block inside the hot region is part of one such non-simple function.

### 5.5 Importance of LBR (Section 6.5, Figure 11)

For HHVM, total CPU time improved by about 8%; the paper attributes about 2 points of it to having LBRs.
The effect is larger for basic block reordering than for function reordering, because block layout needs finer-grained profile data than the call graph does.

### 5.6 Limitations, stated and implied

Stated by the paper:

- Only x86-64 Linux ELF is evaluated, on Intel hardware; the conclusions about LBR do not transfer to CPUs without branch records (the README now mentions AArch64 BRBE as the equivalent).
- Dynamically generated code (the HHVM JIT) is not optimized.
- Functions with indirect tail calls, or anything the CFG builder cannot prove, are skipped.
- A post-link optimizer has "fewer optimizations than a compiler".
- Incompatible with GCC's `-freorder-blocks-and-partition`.
- Inlining in BOLT is deliberately limited.

My reading of the evaluation, not stated by the paper:

- The speedups are single reported numbers; I found no variance, confidence interval, or run count in the evaluation text.
- The change under test is code layout, which is itself a source of measurement bias in the sense of [[Paper-Producing-Wrong-Data-Measurement-Bias]]; the Clang timings are builds (many processes) on a fixed machine, which is more robust than a single microbenchmark but does not remove the concern.
- The Facebook workloads are unnamed in their traffic and sizes beyond HHVM's text size, so they cannot be reproduced by an outside reader.
- Figure values for per-input bars are read from charts; this note deliberately quotes only values stated in the text or tables.

## 6. Industry Impact

- **LLVM 14.0.0 (2022):** the release notes list under "Changes to BOLT": "BOLT project is added to the LLVM monorepo", described as "a post-link optimizer developed to speed up large applications".
  Today BOLT builds as one of the LLVM tools (`-DLLVM_ENABLE_PROJECTS="bolt"`), with in-tree tests and out-of-tree test repositories for X86 and AArch64 (README, llvmorg-23.1.6).
- **Algorithms flow back into compilers:** ExtTSP and CDSort live in `llvm/lib/Transforms/Utils/CodeLayout.cpp`, shared with the compiler.
  The compiler's machine-block-placement option for ExtTSP, `enable-ext-tsp-block-placement`, is declared hidden with default false in that file (as of 2026-11, llvmorg-23.1.6).
  The Clang driver sources at the same tag (`clang/lib/Driver/ToolChains/Clang.cpp` and `CommonArgs.cpp`) never mention it, so upstream Clang leaves it off unless you pass `-mllvm -enable-ext-tsp-block-placement`; vendor builds may differ.
- **CPython 3.12:** "Add experimental support for using the BOLT binary optimizer in the build process, which improves performance by 1-5%" (What's New In Python 3.12, Optimizations).
  That is the documentation's claim for CPython's own benchmarks, not a number measured for this note.
- **Clang itself:** the in-tree tutorial applies BOLT after PGO and LTO and reports an end-to-end Clang build going from 202.72 s to 180.11 s on a 48-core Haswell system (12% faster), and a 25% gain when BOLT is applied to a Clang built without PGO and LTO (`OptimizingClang.md`; the tutorial header says "up to 15% faster").
  Its rule of thumb: over 10 L1 I-cache misses per 1000 instructions suggests BOLT will help; its Clang measured about 22.
- **Linux kernel:** the in-tree guide reports 2% database TPS on a kernel built with the highest optimization levels, including PGO and LTO.
- **Propeller (Google):** a direct answer to BOLT's scaling model.
  Its abstract argues that disassembly-driven monolithic post-link optimizers face scaling challenges with large binaries and fit poorly with distributed build systems, and proposes relinking with "basic block sections" instead of rewriting the binary.
  It reports 1.1% to 8% beyond PGO and ThinLTO on internal warehouse-scale applications, 7% for Clang and 1% for MySQL, "comparable performance while lowering memory overheads by 30%-70% on large benchmarks" compared to the state-of-the-art binary optimizer, and production deployment at Google.
  These are the Propeller authors' numbers, not an independent comparison.

The lasting effect is conceptual: post-link layout is a standard stage in the performance pipeline alongside PGO and ThinLTO, and the design question became where in the build the final layout decision should be made, not whether profile-guided layout is worth doing.

## 7. Concept Grounding

- [[Linkers-LTO-PGO-AutoFDO-and-BOLT]] owns daily usage and the build pipeline view; this note is its paper-level companion.
- [[Paper-AutoFDO-Warehouse-Scale-Optimization]] is the compile-time sample-based FDO that BOLT is explicitly compared against and shown to complement; it supplies the profile-mapping problem BOLT sidesteps.
- [[Paper-ThinLTO-Scalable-Incremental-LTO]] is the link-time stage under BOLT; the paper evaluates BOLT on top of LTO builds.
- [[Paper-Google-Wide-Profiling]] and [[Continuous-Profiling-GWP-Parca-Pyroscope-and-OTel-Profiles]] show how fleet-scale sampled profiles are gathered, which is the supply side for a continuous BOLT pipeline.
- [[Linux-perf-in-Depth-and-perf-c2c]] and [[Intel-VTune-AMD-uProf-and-Hardware-Tracing-PT-SPE]] cover the `perf record -j` machinery and hardware branch tracing that BOLT consumes.
- [[Hardware-Performance-Counters-Top-Down-TMA-and-Roofline]] is the measurement vocabulary (front-end bound, MPKI) used to decide whether BOLT will help.
- [[Paper-Producing-Wrong-Data-Measurement-Bias]] is the caution that any layout change needs layout-aware benchmarking.
- [[Hermetic-and-Reproducible-Builds]] and [[Paper-in-toto-Supply-Chain-Guarantees]] matter because BOLT is a post-link step that rewrites the shipped artifact.
  That is my reasoning, not a claim of the paper: an attestation layout must list the BOLT step with its inputs (binary, profile, flags, tool version) as a distinct step, so a verifier can re-run it and compare, and the note makes no claim about whether `llvm-bolt` output is bit-identical for fixed inputs, because neither the paper nor the BOLT docs state it.

## Pitfalls

> [!warning] Pitfall: stripped binary or no relocations, and silent loss of the big win
> `strip --strip-all` removes the symbol table BOLT needs, and omitting `-Wl,--emit-relocs` (or `-Wl,-q`) removes the relocations it needs for relocation mode.
> The tool errors for function reordering without relocations, but block reordering inside existing functions can proceed in non-relocation mode, so a pipeline can "work" and deliver a fraction of the gain.
> Check `readelf -S <bin> | grep rela.text` before profiling, and strip only the BOLT output.

> [!warning] Pitfall: profiling without branch records
> In many VMs and cloud instances LBR is not exposed, so `perf record -j any,u` yields no brstack.
> BOLT still runs with `-ba`, but the paper's non-LBR penalty and the README's warning that gains will be lower both apply: the paper attributes about 2 of HHVM's 8 points to LBR and says block layout depends on it most.
> Collect profiles on bare metal or a hardware-passthrough instance.

> [!warning] Pitfall: a stale profile from a different build
> Every change to the binary changes addresses and block contents, so a profile from yesterday's build is stale for the functions that changed.
> BOLT reports the count of stale functions; the README's advice is to refresh the profile for release branches.
> `-infer-stale-profile` recovers some of it through block hashing and flow inference, at the cost of a partial profile.

> [!warning] Pitfall: GCC's own function splitting
> GCC 8 and later enable `-freorder-blocks-and-partition` by default, and the README says BOLT is incompatible with it.
> The paper had to rebuild GCC with `-fno-reorder-blocks-and-partition` for the GCC experiment.

> [!warning] Pitfall: optimizing an already instrumented or already optimized binary
> BOLT refuses binaries with sanitizer or coverage symbols, and refuses its own output (`Cannot re-optimize`).
> Keep the pre-BOLT artifact in the pipeline: BAT or a fresh profile of the original is how you continue to profile in production.

> [!warning] Pitfall: reading a layout gain as a code gain
> The Table 2 shape (instructions down 0.7%, taken branches down 44.3%) means the win comes from fetch and branch behavior.
> A benchmark that fits in the L1 I-cache will show almost nothing, and a microbenchmark can shift by layout alone, so compare I-cache and iTLB counters and run several times before crediting BOLT.

> [!warning] Pitfall: debuggability and unwinding after the rewrite
> Functions are split into fragments and moved, so symbolization, `perf` attribution, and stack traces must use the updated symbol, DWARF, and CFI data.
> Update DWARF with `-update-debug-sections` if you need line info, and test exception throw and catch paths in a split binary: BOLT's own EH handling (placeholders, trampolines for split landing pads) exists because this is a real hazard.

## At Scale

Decision rules, tied to numbers that are stated in sources:

- **Is it worth trying?**
  Measure L1 I-cache misses per 1000 instructions and iTLB misses.
  The in-tree tutorial's rule of thumb is more than 10 I-cache misses per 1000 instructions; its Clang measured about 22, and the HFSort study's HHVM measured 29.68.
  If the binary is small or the application is not front-end bound, expect little.
- **Is the profile big enough?**
  The README recommends a profile covering about 1 billion instructions as reported by `-dyno-stats`; more samples via a longer run or higher `perf -F` rate.
- **Does your hardware give branch stacks?**
  If not, expect a weaker result and plan to sample on hardware that does.
- **Do you already have a good ThinLTO plus PGO or AutoFDO pipeline?**
  The paper's central claim is that BOLT adds on top of it (8.0% maximum on Facebook services, about 15% for Clang on PGO+LTO), but the claim is measured on those workloads.
  Measure your own, with layout-aware benchmarking (see [[Paper-Producing-Wrong-Data-Measurement-Bias]]).
- **Can your build system carry a post-link step?**
  BOLT is monolithic: it needs the full linked binary and a profile for that binary, which suits one-binary services and fits poorly with distributed build graphs (the argument Propeller makes).
  Plan memory and time for large inputs; the Propeller abstract claims 30% to 70% lower memory than the state-of-the-art binary optimizer, which is evidence that BOLT's footprint on large binaries is nontrivial but not a number for your binary.
- **Return on investment** is simple arithmetic once you have a measured speedup `s` for a service using `N` cores on average: freed capacity is about `N * s / (1 + s)` cores, minus the cost of profile collection, a longer release build, and the operational risk of a rewritten binary.
  Illustration only, not a measurement: a 5% speedup on 10,000 cores is about 476 cores.
- **Release engineering.**
  Link with relocations, keep the unstripped pre-BOLT binary, produce profiles on the exact binary that ran (or use BAT if you profile the optimized one), gate rollout on canary latency and error rates, and keep a one-flag path back to the un-BOLTed artifact.

## Practice Drill

> [!tip] Practice Drill:
> No lab accompanies this note, and `llvm-bolt` was not run while writing it: BOLT operates on Linux ELF binaries and the writing machine is macOS.
> On a Linux x86-64 host with `perf`, `llvm-bolt`, and `perf2bolt` and with hardware branch records available:
>
> 1. Build a multi-megabyte C++ program with `-O2` and link with `-Wl,-q`; confirm `readelf -S prog | grep rela.text` shows the section.
> 2. Baseline: `perf stat -e instructions,L1-icache-misses -- ./prog <workload>` and compute misses per 1000 instructions (the event names are the ones used in the in-tree Clang tutorial; they vary by CPU).
> 3. Profile: `perf record -e cycles:u -j any,u -o perf.data -- ./prog <workload>`, then `perf2bolt -p perf.data -o perf.fdata ./prog`.
> 4. Optimize with the README recipe: `llvm-bolt prog -o prog.bolt -data=perf.fdata -reorder-blocks=ext-tsp -reorder-functions=cdsort -split-functions -split-all-cold -split-eh -dyno-stats`, and read the `-dyno-stats` output for taken branches.
> 5. Re-measure with `perf stat`, repeat each side at least five times, and report the spread.
> 6. Render a heat map before and after with `llvm-bolt-heatmap -p perf.data ./prog`, and check that the BOLT output carries `.note.bolt_info`.
> 7. Repeat step 3 on a VM without branch records using `perf2bolt -ba`, and compare the result.
>
> Success looks like: the taken-branch count falls much more than the instruction count, I-cache MPKI falls, and the no-LBR run gains less.

## Interview Questions

> [!question] L5: Why does BOLT want `--emit-relocs`, and what exactly can it not do without it?
>
> > [!success]- Answer
> > In relocation mode BOLT may change the position of every function, which requires knowing every code reference.
> > The linker's relocation records provide that, since otherwise an address in a data table or an instruction could be a code pointer or an integer.
> > Without relocations BOLT works only from symbols, it can reorder blocks within a function's original space, and any function that outgrows its slot has its cold part split into a new segment.
> > In the shipped tool, `-reorder-functions` without relocations is a hard error ("function reordering only works when relocations are enabled").
> > A quick check is a `.rela.text` section in the input.

> [!question] L5: Why is the claim that post-link profile use is more accurate true for block layout after inlining but not for optimization in general?
>
> > [!success]- Answer
> > It is about code layout after transformations, not optimization in general.
> > Figure 2: `foo` has an `if` and is inlined into `bar` (always positive) and `baz` (always negative).
> > Mapped back to source, the branch looks 50/50 and the compiler cannot place B1 first in one copy and B2 first in the other.
> > In the binary there are two physical branches with 100% and 0% bias, so a post-link tool places each copy correctly.
> > The cost is that late profile injection cannot help earlier decisions such as the inlining itself.

> [!question] L5 predict-the-output: Given the ExtTSP constants, which layout of a 4-block function scores higher, and by how much?
>
> Blocks A (16 B, entry), B (32 B), C (32 B), D (16 B); jumps A to B conditional 90, A to C conditional 10, B to D unconditional 90, C to D unconditional 10.
> Layouts: A,B,C,D and A,B,D,C.
>
> > [!success]- Answer
> > A,B,D,C scores 186.378125 and A,B,C,D scores 110.1875.
> > A,B,C,D gets 90 (A to B fall-through) + 0.96875 (A to C forward 32 B) + 8.71875 (B to D forward 32 B) + 10.5 (C to D fall-through at 1.05 * 10).
> > A,B,D,C gets 90 + 94.5 (B to D fall-through at 1.05 * 90) + 0.953125 (A to C forward 48 B) + 0.925 (C to D backward 48 B with distance limit 640).
> > The difference is 76.19, driven by turning the 90-count B to D jump into a fall-through.
> > These use the constants in `CodeLayout.cpp` at llvmorg-23.1.6: fall-through weights 1.0 and 1.05, forward and backward weights 0.1, forward distance 1024, backward distance 640.

> [!question] L6 debug-this: A BOLT run on a profile from a cloud VM gains 0.5% instead of the expected 5%; what do you check, and in what order?
>
> The team ran `perf record -e cycles:u -- ./svc` in the VM, then `perf2bolt` and `llvm-bolt`.
> They expected about 5% from reading the paper.
>
> > [!success]- Answer
> > First, whether the profile has branch stacks at all: the command has no `-j any,u`, and many VMs do not expose LBR or BRBE.
> > Without brstack the aggregator must run in basic-sample mode (`-ba`), and the README warns that gains will be lower.
> > The paper quantifies the dependence: about 2 of HHVM's 8 points came from LBR, and the effect is larger on block reordering, with up to a 5% penalty from poor non-LBR edge inference on its test case.
> > Second, whether the binary was linked with relocations (`.rela.text`); without them function reordering is impossible.
> > Third, whether the profile covers enough work (README: about 1 billion instructions in `-dyno-stats`) and matches the deployed binary (stale function count in the BOLT log).
> > Fourth, whether the service is front-end bound at all: check I-cache MPKI before blaming BOLT.
> > Fix: profile on bare metal with `-j any,u`, add `-Wl,-q`, re-run with `-reorder-blocks=ext-tsp -reorder-functions=cdsort -split-functions`, and measure repeatedly.

> [!question] L6: Why is ExtTSP better than "maximize fall-throughs", and what are its limits?
>
> > [!success]- Answer
> > Maximizing fall-throughs (Pettis-Hansen style) treats a taken branch as equally bad at any distance.
> > ExtTSP scores fall-throughs highest (1.0 conditional, 1.05 unconditional) but also gives partial credit to short forward jumps (up to 1024 bytes) and backward jumps (up to 640 bytes), scaled linearly by distance, which models that nearby code is likely in the same cache line or the next prefetched one.
> > Its chain merging also splits a chain into two parts before gluing, searching a larger space.
> > Limits: the score is a proxy with tuned constants, not a cache simulation; it is a greedy heuristic with chain-size caps (512, and 128 for splitting); and its quality depends on the profile, which is why the paper puts so much weight on LBR.
> > For tiny functions (at most 10 blocks) BOLT uses an exact TSP solution instead.

> [!question] L6: How does C3 differ from Pettis-Hansen for function ordering, and what does BOLT's implementation add?
>
> > [!success]- Answer
> > PH uses an undirected call graph and merges nodes along the heaviest edges; C3 uses a directed graph and appends each function's cluster to the cluster of its most likely caller, hottest functions first, so a callee sits just after its caller, where the average call distance is about `|F|/2` instead of `|G| + |F|/2`.
> > C3 caps cluster size (the paper uses the page size) and sorts clusters by density, samples per byte.
> > In the HFSort paper's example, C3 cut total call distance from `260 |f|` to `170 |f|`, 35%.
> > BOLT's implementation (`HFSort.cpp`) uses a 1 MiB cluster cap, a minimum arc probability of 0.1, and a density-degradation factor of 8, and recent versions prefer CDSort (`-reorder-functions=cdsort`), which `hfsort+` now aliases.

> [!question] L7: Why can BOLT add gains on top of PGO and ThinLTO, and when would you expect it not to?
>
> > [!success]- Answer
> > Compiler PGO decides layout inside a module or partition using counts mapped back through the compiler's IR, losing accuracy after inlining and with cross-module inlining deferred to link time; the paper cites 84.1% to 92.9% profile accuracy from earlier work and Figure 2 as the mechanism.
> > BOLT sees the final machine code and the actual cross-module order, so it fixes interleaved cold blocks (Figure 10) and ordering across the whole binary.
> > Evidence: 8.0% maximum on Facebook services on top of function reordering and, for HHVM, LTO; 15.0% for Clang on top of PGO+LTO; taken branches down 44.3% over PGO+LTO.
> > Expect little when the code footprint fits in cache, when the binary is not front-end bound, when no branch-record profile is available, when hot code is dominated by JIT output, or when functions are mostly non-simple.
> > The paper's own claim is complementarity, not that BOLT replaces PGO.

> [!question] L7: How would you roll out BOLT across 500 services in a monorepo with a distributed build system, and what fails?
>
> > [!success]- Answer
> > Select candidates by front-end boundness (I-cache MPKI above about 10, large text) rather than rolling out everywhere.
> > Per service, add a post-link stage that takes the linked binary (with relocations), a profile of that binary or its predecessor, and tool version and flags as explicit inputs.
> > Failure modes: stale profiles (the number of stale functions rises with code churn, so refresh on a schedule and track it; consider `-infer-stale-profile`); non-LBR hardware in some pools; monolithic memory and time cost of the post-link step for very large binaries (this is the scaling argument made by Propeller); symbolization, debug info, and exception behavior in split fragments; profiling an already-BOLTed binary (use BAT); layout-induced noise in regression detection, so compare with repeated runs.
> > Gate with canary, hold the un-BOLTed artifact, and record the step in your build provenance (see [[Paper-in-toto-Supply-Chain-Guarantees]] and [[Hermetic-and-Reproducible-Builds]]).

> [!question] L7: List three threats to validity in the BOLT paper's evaluation and how you would address each in a replication.
>
> > [!success]- Answer
> > First, layout is the thing being changed and also a source of measurement bias (see [[Paper-Producing-Wrong-Data-Measurement-Bias]]); replicate with randomized link orders and environment sizes on the baseline to estimate the baseline's spread before crediting a 5% gain.
> > Second, the evaluation reports single numbers without a visible variance; repeat runs and report intervals.
> > Third, workloads and traffic for the Facebook services are not reproducible outside the company, and the Clang/GCC experiments use a training workload (a GCC build) that differs from some measured targets; use public workloads and hold out the test input from the profile.
> > Also relevant: one microarchitecture family (Intel Ivy Bridge for the compiler runs) and no AutoFDO comparison for the data-center binaries because GCC 5.4.1 AutoFDO crashed.

> [!question] L8+: How do you choose between PGO+ThinLTO only, adding BOLT, and adding Propeller for a 300 MB C++ service on mixed Intel and AMD hosts?
>
> > [!success]- Answer
> > Establish the baseline first: ThinLTO plus compiler PGO or AutoFDO ([[Paper-AutoFDO-Warehouse-Scale-Optimization]], [[Paper-ThinLTO-Scalable-Incremental-LTO]]) is the paved road.
> > Then measure the headroom: I-cache and iTLB MPKI and top-down front-end bound share ([[Hardware-Performance-Counters-Top-Down-TMA-and-Roofline]]).
> > Check profile feasibility per host class: BOLT's block layout wants branch stacks (LBR on Intel; BRBE on AArch64 per the README; the README and `bolt/docs` at llvmorg-23.1.6 never mention AMD, but the aggregator has no vendor-specific code and only consumes `perf script -F brstack`, and Linux v6.12 implements AMD branch records in `arch/x86/events/amd/brs.c` (Zen3, Family 19h, 16 entries, `PERF_SAMPLE_BRANCH_ANY` only, so `-j any,u` is accepted) and `arch/x86/events/amd/lbr.c` (LBR v2, depth from CPUID, Zen4 and later); whether BOLT gains match Intel on AMD was not measured), which determines where profiles can be collected.
> > BOLT's cost model is a monolithic post-link step on the final binary with high memory use on very large inputs; Propeller's is relinking with basic-block sections and distributed codegen, claiming comparable performance with 30% to 70% less memory on large benchmarks, but requires toolchain support for basic block sections and an LLVM-based build.
> > Decide with a measured pilot: repeated A/B runs on production-like load, canary error and latency, and the operational cost of the extra stage.
> > Default to the stage whose operational simplicity matches your build system, and revisit when binary size or churn changes.

> [!question] L8+: Where does a post-link rewriter like BOLT sit in a supply-chain integrity story, and what would you require?
>
> > [!success]- Answer
> > It is an additional build step that changes the artifact after linking, so the signed or attested binary must be the BOLT output, and the attestation must name the BOLT version, flags, input binary hash, and profile hash as materials.
> > In an in-toto-style layout this is its own step with its own functionary and expected products ([[Paper-in-toto-Supply-Chain-Guarantees]]).
> > Reproducibility ([[Hermetic-and-Reproducible-Builds]]) requires that for fixed inputs the output is bit-identical; whether `llvm-bolt` guarantees that (threading, random-seed options, profile ordering) was not verified for this note and should be tested with two builds and a diff before depending on it.
> > The profile is an input from production, so it must be treated as untrusted-ish data: a bad profile degrades performance but should not change behavior, which is a property to test, not assume.

## Further Reading

- Panchenko, Auler, Nell, Ottoni, "BOLT: A Practical Binary Optimizer for Data Centers and Beyond" (CGO 2019, arXiv:1807.06735): the primary source; Sections 2 and 5 contain the argument, Section 6 the numbers.
- Ottoni and Maher, "Optimizing Function Placement for Large-Scale Data-Center Applications" (CGO 2017): C3 and the huge-pages technique behind BOLT's function reordering.
- Newell and Pupyrev, "Improved Basic Block Reordering" (IEEE Trans. Computers 2020, arXiv:1809.04676): the ExtTSP model and its parameter tuning.
- `bolt/README.md`, `bolt/docs/OptimizingClang.md`, and `bolt/docs/CommandLineArgumentReference.md` at the LLVM tag you use: the shipped workflow and flags, which have drifted from the paper.
- `bolt/lib/Profile/DataAggregator.cpp` and `bolt/docs/BAT.md`: how LBR samples become fall-through counts, and how to profile an optimized binary.
- `llvm/lib/Transforms/Utils/CodeLayout.cpp`: the ExtTSP and CDSort implementations, with the tuned constants.
- Shen et al., "Propeller: A Profile Guided, Relinking Optimizer for Warehouse-Scale Applications": the main alternative design, and the clearest statement of BOLT's scaling limits.
- Pettis and Hansen, "Profile Guided Code Positioning" (PLDI 1990): the original layout heuristics BOLT's algorithms descend from.

## Related

- Prerequisites: [[Paper-ThinLTO-Scalable-Incremental-LTO]], [[Paper-AutoFDO-Warehouse-Scale-Optimization]]
- Next: [[Paper-in-toto-Supply-Chain-Guarantees]]
- See also: [[Linkers-LTO-PGO-AutoFDO-and-BOLT]], [[Paper-Google-Wide-Profiling]], [[Paper-Producing-Wrong-Data-Measurement-Bias]], [[Linux-perf-in-Depth-and-perf-c2c]], [[Hardware-Performance-Counters-Top-Down-TMA-and-Roofline]], [[Symbols-Relocations-and-Static-Linking]], [[Stack-Unwinding-CFI-and-Exception-ABI]], [[Hermetic-and-Reproducible-Builds]]
