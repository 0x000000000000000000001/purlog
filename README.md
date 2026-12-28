# purlog

Zero-FFI, semi-naive stratified Datalog engine in pure PureScript (Datafrog-inspired) for portable whole-program compiler static analysis across JS, Go (`gopurs`), and Rust (`purust`).

## Design principles

* **100 % pure PureScript, zero FFI in `Purlog.*`:** preserves bit-exact parity (`check:identity`) across JS (Node V8), Go (`gopurs`, `CGO_ENABLED=0`), and Rust (`purust -O3`) hosts.
* **Structure-of-Arrays (SoA) on contiguous `Array Int` columns:** `Rel1`, `Rel2`, and `Rel3` store one unboxed integer array per column (`Vec<i32>` in Rust, `[]int` in Go, `PACKED_SMI` in V8), eliminating heap allocations and pointer chasing during joins and galloping binary searches.
* **Adaptive O(N) LSD radix sort & zero-closure relational joins:** sorts all signed 32-bit `Int` columns in linear time (1 to 3 passes with automatic range detection and insertion sort for `n <= 64`), combined with LSM doubling runs, galloping merge-joins with column-index projections (zero closures), stratified antijoins, and sound widening (`Top`) for monovariant 0-CFA funnels.
* **Built for compilers (`Purlog.Compiler`):** 5-stratum whole-program analysis covering 0-CFA closure flow, fine-grained reachability, interprocedural escape/borrowing/ownership without fixed iteration caps or mutual-exclusion lists, transitive effect purity, thread confinement (`Rc` vs `Arc`), and cross-module demand-driven companion elimination.

## Step A Benchmarks (median of 3 quiet runs, full 5-stratum `analyzeCompiler`)

| Real CoreFn corpus | EDB facts | JS (Node V8) | Go (`gopurs`) | Rust (`purust -O3`) | Parity JS = Go = Rust |
| :--- | ---: | ---: | ---: | ---: | :---: |
| **`mu`** (220 modules, 10 832 decls) | 310 405 | 920 ms | 196 ms | **50 ms** | Exact |
| **`purust`** (916 modules, 80 861 decls) | 3 292 873 | 10 321 ms | 4 702 ms | **626 ms** | Exact |

Run unit tests and cross-target parity benchmarks via `./bench/run-step-a.sh`.

## Roadmap & Go/No-Go gates

See [todo.md](todo.md) for the empirical validation plan (Step A validated -> Step B isolated pilot -> Stage 2 -> optional Stage 3).
