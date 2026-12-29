<p align="center">
  <img src="assets/purlog-logo-badge.png" alt="purlog logo" width="160" />
</p>

<h1 align="center">📝<br>purlog</h1>

<p align="center">
  A <strong>zero-FFI, semi-naive stratified Datalog engine written in pure PureScript</strong> (inspired by Rust's <a href="https://github.com/rust-lang/datafrog">Datafrog</a>). Embed it in <a href="https://github.com/aristanetworks/purescript-backend-optimizer">PBO</a> or any PureScript compiler backend for portable, bit-exact whole-program static analysis across <strong>JS</strong>, <strong>Go</strong> (<a href="https://github.com/0x000000000000000000001/gopurs"><code>gopurs</code></a>), and <strong>Rust</strong> (<a href="https://github.com/0x000000000000000000001/purust"><code>purust</code></a>).
</p>

---

## Performance

Because `purlog` is **100% pure PureScript with zero FFI**, the exact same code compiles natively into your compiler binary (e.g. via [`purust`](https://github.com/0x000000000000000000001/purust) or [`gopurs`](https://github.com/0x000000000000000000001/gopurs)) while preserving bit-exact `check:identity` parity with Node.js.

Lower is better in the charts below (median of 3 quiet sequential runs of the full 5-stratum compiler analysis `Purlog.Compiler.analyzeCompiler`).

### Real CoreFn corpora (`mu` and `purust`)

![5-stratum Datalog solve time on mu (220 modules, 310k EDB facts): purlog Rust vs Go vs JS (lower is better)](docs/assets/bench-mu.svg?v=f2195467)

![5-stratum Datalog solve time on purust (916 modules, 3.29M EDB facts): purlog Rust vs Go vs JS (lower is better)](docs/assets/bench-purust.svg?v=958d58b6)

![Solve time ratio vs Data.Map baseline on purust (3.29M EDB facts): purlog Rust, Go, and JS (lower is better)](docs/assets/bench-ratio-datamap.svg?v=fc467d4a)

| Real CoreFn corpus | EDB facts | `Data.Map` POC (JS) | `purlog` JS (Node V8) | `purlog` Go (`gopurs`) | `purlog` Rust (`purust -O3`) | Speedup vs POC | Parity JS = Go = Rust |
| --- | ---: | ---: | ---: | ---: | ---: | :---: | :---: |
| **[`mu`](https://github.com/0x000000000000000000001/mu)** *(220 modules, 10,832 decls)* | 310,405 | 2,763 ms | 920 ms | 196 ms | **50 ms** | **55.3×** | **Exact** |
| **[`purust`](https://github.com/0x000000000000000000001/purust)** *(916 modules TAST v3, 80,861 decls)* | 3,292,873 | 67,874 ms | 10,321 ms | 4,702 ms | **626 ms** | **108.4×** | **Exact** |

### Whole-program facts derived on both corpora

A single 5-stratum solve (`Purlog.Compiler.analyzeCompiler`) derives all interprocedural analyses jointly, with **0 fixed iteration caps** and **0 mutual-exclusion lists (`blockedNames`)**:

| Corpus | Reachable decls | Monomorphic 0-CFA devirt | Non-escaping params (`&dyn Fn` closures) | Dead `pub` companions detected |
| --- | ---: | ---: | ---: | ---: |
| **`mu`** *(62 + 22 iters)* | 4,113 / 10,832 | 10,370 / 16,009 | 8,018 / 12,890 *(341 closures)* | **1,259 / 1,348 (93%)** |
| **`purust`** *(75 + 50 iters)* | 10,860 / 80,861 | 211,764 / 249,254 | 36,496 / 70,839 *(681 closures)* | **3,348 / 3,608 (92%)** |

---

## How it fits into a compiler pipeline

`purlog` is a standalone, target-agnostic PureScript library (just like [`purwgsl-kernel`](https://github.com/0x000000000000000000001/purwgsl)). It sits **after** the frontend ([`mu`](https://github.com/0x000000000000000000001/mu) stays strictly a fast, analysis-free frontend) and plugs cleanly into both **PBO** and individual **AOT backends**:

```text
  mu (frontend: parse + typecheck -> typed CoreFn, untouched)
    │
    ▼
  PBO (shared middle-end, optional --release pass via purlog)
    ├── 0-CFA closure flow & devirtualization
    ├── Fine-grained reachability & dead bindings/fields
    ├── Interprocedural escape, aliasing & purity summaries
    └── Global uncurrying (shouldUncurryAbs)
    │
    ▼
  AOT Backends (target-specific rules via purlog, composing with PBO facts)
    ├── purust   : demand-driven ABI companions, cross-module arenas, Rc vs Arc thread confinement
    ├── gopurs   : unified linearity / Int32 / escape fixpoints across modules
    ├── purwgsl  : ST.run scratchpad aliasing, MutFixedArray, WGSL uniformity
    └── octopurs : cross-target FFI reachability, polymorphic On t, Browser <-> Server taint
```

To preserve sub-second `--dev` incremental builds, `purlog` is designed for **cached per-module EDB summaries** resolved globally in `--release` builds (avoiding full-workspace invalidation on leaf edits).

---

## Why `purlog`?

Mature PureScript AOT backends accumulate dozens of hand-rolled, intra-module fixpoint loops (escape, borrow, read-only, aliasing, purity, closure defunctionalization) with arbitrary iteration caps (`fixpoint 6`) and cascading mutual-exclusion lists (`blockedNames`).

Why write a dedicated Datalog engine in pure PureScript instead of binding a Rust crate like `datafrog` or C++ `souffle`?

- **Multi-host bit-exact parity (`check:identity`)**: compilers like `purust` and `gopurs` run on JS, Rust, and Go hosts with byte-for-byte emission identity. A Rust-only FFI crate breaks JS parity and Go's `CGO_ENABLED=0` static builds; a pure PureScript engine runs identically everywhere.
- **Native speed through dogfooding**: once compiled by `purust -O3` or `gopurs`, unboxed SoA integer arrays run at native speed (`50 ms` on `mu`, `626 ms` on 3.29M facts from `purust`), with zero external crates or C toolchains.
- **Composable analyses, not silos**: 0-CFA, escape, consumption, purity, thread confinement, and companion demand reinforce one another inside one stratified solve instead of blocking each other.

---

## Architecture and design

The library is intentionally small, self-contained, and split into four pure PureScript modules under [`src/Purlog/`](src/Purlog/):

| Module | Responsibility |
| --- | --- |
| [`Purlog.Types`](src/Purlog/Types.purs) | Interned symbol table (`Sym = Int`), `Pair`, `Triple`, and column permutation helpers. |
| [`Purlog.Relation`](src/Purlog/Relation.purs) | Unboxed **Structure-of-Arrays (SoA)** sorted relations (`Rel1`, `Rel2`, `Rel3`), adaptive LSD radix sort, galloping binary search, merge-joins, and stratified antijoins. |
| [`Purlog.Iteration`](src/Purlog/Iteration.purs) | Datafrog-style semi-naive fixpoint variables (`Var1`, `Var2`, `Var3`), LSM doubling `stable` runs, `recent` deltas, and sound widening (`advance2Widened`, `advance3Widened`). |
| [`Purlog.Compiler`](src/Purlog/Compiler.purs) | Reference 5-stratum whole-program compiler analysis (`analyzeCompiler`) covering 0-CFA, reachability, escape/borrowing, purity, `--threaded` `Rc`/`Arc`, and demand-driven companions. |

### Key performance techniques (zero FFI)

- **Structure-of-Arrays (`Array Int`) columns**: `Rel1`, `Rel2`, and `Rel3` store one contiguous unboxed integer array per column (`Vec<i32>` in Rust, `[]int` in Go, `PACKED_SMI` in V8), eliminating per-tuple heap objects and pointer chasing.
- **Adaptive O(N) LSD radix sort**: sorts all signed 32-bit `Int` columns in 1 to 3 linear passes with automatic range detection and an insertion-sort cutoff for `n <= 64`.
- **LSM doubling runs + galloping search**: `stable` relations maintain logarithmically sized sorted runs (amortized O(log N) merges) and skip mismatches exponentially with `gallop*`.
- **Zero-closure projections & stack-safe loops**: every join (`join*To1/2/3`) uses direct column-index projections instead of callback closures, and every loop uses `ST.for` / `ST.while` (zero JS stack overflow on multi-million-fact workloads).
- **Stratified negation & sound `Top` widening**: antijoins run cleanly across strata, and polymorphic monovariant funnels (e.g. `Either.either`, `compose`) widen soundly to `Top` (`wideFlow` -> `unknownTarget`) to guarantee linear-time convergence.

---

## Quick start

### Embed `purlog` in a PureScript project

Add `purlog` to your `spago.yaml`:

```yaml
package:
  dependencies:
    - purlog

workspace:
  extraPackages:
    purlog:
      git: https://github.com/0x000000000000000000001/purlog.git
      ref: main # pin a commit SHA for reproducible builds
```

### Example 1: Custom semi-naive fixpoint (`Purlog.Iteration`)

Compute whole-program reachability (`reachable(y) :- reachable(x), edge(x, y)`) in pure `ST`:

```purescript
module Example where

import Prelude
import Control.Monad.ST as ST
import Control.Monad.ST.Ref as STRef
import Purlog.Iteration (advance1, complete1, fromJoin1_2StaticTo1, insert1, newVar1)
import Purlog.Relation (Rel1, Rel2, rel1FromArray, rel2FromArray)
import Purlog.Types (Pair(..))

computeReachable :: Array Int -> Array Pair -> Rel1
computeReachable entries callEdges = ST.run do
  let edges = rel2FromArray callEdges
  reach <- newVar1
  insert1 reach (rel1FromArray entries)
  changed <- STRef.new true
  ST.while (STRef.read changed) do
    c <- advance1 reach
    STRef.write c changed
    when c do
      fromJoin1_2StaticTo1 reach edges reach
  complete1 reach
```

### Example 2: 5-stratum compiler analysis (`Purlog.Compiler`)

```purescript
import Purlog.Compiler (analyzeCompiler, defaultConfig, emptyEdb)
import Purlog.Relation (rel1FromArray, rel2FromArray)
import Purlog.Types (Pair(..))

result = analyzeCompiler defaultConfig
  ( emptyEdb
      { entry = rel1FromArray [ mainSym ]
      , directCall = rel2FromArray [ Pair mainSym helperSym ]
      }
  )
```

### Run tests and cross-target parity benchmarks

The Step A script compiles and runs the deterministic unit test suite (**22/22 assertions**), builds native Go (`gopurs`) and Rust (`purust -O3`) benchmark binaries, and verifies bit-exact parity (`JS == Go == Rust`) on real CoreFn corpora:

```bash
./bench/run-step-a.sh
```

Verify that README benchmark SVGs and cache-busting hashes are up to date:

```bash
node tools/gen-readme-charts.mjs --check
```

---

## Roadmap and status

`purlog` follows a strict empirical **Go / No-Go** roadmap documented in [todo.md](todo.md):

- **Step A (Validated: GO)**: zero-FFI SoA core (`Purlog.Relation`, `Purlog.Iteration`, `Purlog.Compiler`), 22/22 tests, bit-exact JS = Go = Rust parity, `50 ms` on `mu` and `626 ms` on `purust`.
- **Step B (In progress)**: isolated `--release` pilot in `purust` for demand-driven `pub` companion elimination and unified borrow analysis, gated against official `b8x` / `polypurs` baselines with 0% `--dev` regression.
- **Stage 2**: lift shared target-agnostic analyses (0-CFA, reachability, escape, purity, uncurrying) into PBO, and roll out target-specific rules across `purust`, `gopurs`, `purwgsl`, and `octopurs`.
- **Stage 3 (Optional, deferred)**: targeted first-order e-graphs only if concrete pipeline fusion walls appear in `purwgsl` or `octopurs`.

Explicit non-goals: never inject `purlog` into `mu`, no textual Datalog DSL parser (rules stay typed PureScript), and no replacement of PBO's NbE optimizer (`Semantics.purs`).

---

## Contributing

Issues, bug reports, and pull requests are welcome (**AI-assisted contributions are accepted** as long as changes are tested and verified).

Before opening a PR, run `./bench/run-step-a.sh` and `node tools/gen-readme-charts.mjs --check` to verify all unit tests, cross-host parity, and README charts.

---

## Credits and license

Inspired by Rust's [`datafrog`](https://github.com/rust-lang/datafrog) / Polonius, built to pair with [`mu`](https://github.com/0x000000000000000000001/mu), Arista's [`purescript-backend-optimizer`](https://github.com/aristanetworks/purescript-backend-optimizer), [`gopurs`](https://github.com/0x000000000000000000001/gopurs), and [`purust`](https://github.com/0x000000000000000000001/purust).

MIT License
