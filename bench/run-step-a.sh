#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HTDOCS="$(cd "$ROOT/.." && pwd)"
PURUST_SPAGO="$HTDOCS/purust/purust/.spago/p"
PURUST_ROOT="$HTDOCS/purust"
GOPURS_ROOT="$HTDOCS/gopurs"
PURUST_BIN="$PURUST_ROOT/purust/bin/purust"
GOPURS_BIN="$GOPURS_ROOT/gopurs/bin/gopurs"

mkdir -p "$ROOT/bench/data" "$ROOT/bin"

# 1. Extraction lecture seule des faits CoreFn réels (mu + purust) si absents
if [[ ! -f "$ROOT/bench/data/mu.facts" ]]; then
  node "$ROOT/bench/extract-corefn.mjs" "$HTDOCS/mu/output" "Mu.Cli.main" "$ROOT/bench/data/mu.facts"
fi
if [[ ! -f "$ROOT/bench/data/purust.facts" ]]; then
  node "$ROOT/bench/extract-corefn.mjs" "$HTDOCS/purust/purust/output" "Main.main" "$ROOT/bench/data/purust.facts"
fi

# 2. Compilation JS (`purs`) + tests unitaires (16 assertions)
echo ""
echo "==> [1/4] Compilation JS (purs) + Tests unitaires..."
JS_PKGS=(
  aff-8.0.0
  arraybuffer-types-3.0.2
  arrays-7.3.0
  avar-5.0.1
  bifunctors-6.1.0
  console-6.1.0
  const-6.0.0
  contravariant-6.0.0
  control-6.0.0
  datetime-6.1.0
  distributive-6.0.0
  effect-4.0.0
  either-6.1.0
  enums-6.0.1
  exceptions-6.1.0
  exists-6.0.0
  foldable-traversable-6.0.0
  foreign-7.0.0
  foreign-object-4.1.0
  functions-6.0.0
  functors-5.0.0
  gen-4.0.0
  identity-6.0.0
  integers-6.0.0
  invariant-6.0.0
  js-date-8.0.0
  lazy-6.0.0
  lists-7.0.0
  maybe-6.0.0
  newtype-5.0.0
  node-buffer-9.0.0
  node-event-emitter-3.0.0
  node-fs-9.2.0
  node-path-5.0.1
  node-process-11.2.0
  node-streams-9.0.1
  nonempty-7.0.0
  nullable-6.0.0
  numbers-9.0.1
  ordered-collections-3.2.0
  orders-6.0.0
  parallel-7.0.0
  partial-4.0.0
  posix-types-6.0.0
  prelude-6.0.2
  profunctor-6.0.1
  record-4.0.0
  refs-6.0.0
  safe-coerce-2.0.0
  strings-6.0.1
  tailrec-6.1.0
  transformers-6.1.0
  tuples-7.0.0
  type-equality-4.0.1
  typelevel-prelude-7.0.0
  unfoldable-6.0.0
)

JS_GLOBS=()
for p in "${JS_PKGS[@]}"; do
  JS_GLOBS+=("$PURUST_SPAGO/$p/src/**/*.purs")
done
JS_GLOBS+=(
  "$PURUST_ROOT/purust-st/src/**/*.purs"
  "$PURUST_ROOT/purust-unsafe-coerce/src/**/*.purs"
  "$PURUST_ROOT/purust-now/src/**/*.purs"
)

purs compile \
  "${JS_GLOBS[@]}" \
  "$ROOT/src/**/*.purs" \
  "$ROOT/test/**/*.purs" \
  "$ROOT/bench/**/*.purs" \
  -o "$ROOT/output/js"

node --input-type=module -e "import { main } from '$ROOT/output/js/Test.Main/index.js'; main();"

# 3. Compilation native Go (`gopurs`, release)
echo ""
echo "==> [2/4] Compilation native Go (gopurs)..."
GO_GLOBS=()
for d in "$GOPURS_ROOT"/gopurs-*; do
  base="$(basename "$d")"
  case "$base" in
    gopurs-aff|gopurs-arrays|gopurs-avar|gopurs-console|gopurs-datetime|gopurs-effect|gopurs-enums|gopurs-exceptions|gopurs-foldable-traversable|gopurs-foreign|gopurs-foreign-object|gopurs-functions|gopurs-integers|gopurs-js-date|gopurs-lazy|gopurs-node-buffer|gopurs-node-event-emitter|gopurs-node-fs|gopurs-node-path|gopurs-node-process|gopurs-node-streams|gopurs-now|gopurs-nullable|gopurs-numbers|gopurs-ordered-collections|gopurs-partial|gopurs-prelude|gopurs-record|gopurs-refs|gopurs-st|gopurs-strings|gopurs-unfoldable|gopurs-unsafe-coerce)
      [[ -d "$d/src" ]] && GO_GLOBS+=("$d/src/**/*.purs")
      ;;
  esac
done
# Packages 100 % purs PureScript (sans FFI) partages depuis le cache spago
for p in arraybuffer-types-3.0.2 bifunctors-6.1.0 const-6.0.0 contravariant-6.0.0 control-6.0.0 distributive-6.0.0 either-6.1.0 exists-6.0.0 functors-5.0.0 gen-4.0.0 identity-6.0.0 invariant-6.0.0 lists-7.0.0 maybe-6.0.0 newtype-5.0.0 nonempty-7.0.0 orders-6.0.0 parallel-7.0.0 posix-types-6.0.0 profunctor-6.0.1 safe-coerce-2.0.0 tailrec-6.1.0 transformers-6.1.0 tuples-7.0.0 type-equality-4.0.1 typelevel-prelude-7.0.0; do
  [[ -d "$PURUST_SPAGO/$p/src" ]] && GO_GLOBS+=("$PURUST_SPAGO/$p/src/**/*.purs")
done
GO_ARGS=()
for g in "${GO_GLOBS[@]}" "$ROOT/src/**/*.purs" "$ROOT/bench/**/*.purs"; do
  GO_ARGS+=(--sources "$g")
done
GOMAXPROCS=2 "$GOPURS_BIN" \
  "${GO_ARGS[@]}" \
  --main Bench.Main \
  --output "$ROOT/output/go" \
  -o "$ROOT/bin/bench-go" || echo "[WARN] gopurs build failed (voir détails ci-dessus)"

echo ""
echo "==> [3/4] Compilation native Rust (purust)..."
RS_GLOBS=()
for d in "$PURUST_ROOT"/purust-*; do
  base="$(basename "$d")"
  case "$base" in
    purust-aff|purust-arraybuffer-types|purust-arrays|purust-avar|purust-console|purust-datetime|purust-effect|purust-enums|purust-exceptions|purust-exists|purust-foldable-traversable|purust-foreign|purust-foreign-object|purust-functions|purust-integers|purust-js-date|purust-lazy|purust-node-buffer|purust-node-event-emitter|purust-node-fs|purust-node-path|purust-node-process|purust-node-streams|purust-now|purust-nullable|purust-numbers|purust-ordered-collections|purust-partial|purust-prelude|purust-record|purust-refs|purust-st|purust-strings|purust-unfoldable|purust-unsafe-coerce)
      [[ -d "$d/src" ]] && RS_GLOBS+=("$d/src/**/*.purs")
      ;;
  esac
done
for p in bifunctors-6.1.0 const-6.0.0 contravariant-6.0.0 control-6.0.0 distributive-6.0.0 either-6.1.0 functors-5.0.0 gen-4.0.0 identity-6.0.0 invariant-6.0.0 lists-7.0.0 maybe-6.0.0 newtype-5.0.0 nonempty-7.0.0 orders-6.0.0 parallel-7.0.0 posix-types-6.0.0 profunctor-6.0.1 safe-coerce-2.0.0 tailrec-6.1.0 transformers-6.1.0 tuples-7.0.0 type-equality-4.0.1 typelevel-prelude-7.0.0; do
  [[ -d "$PURUST_SPAGO/$p/src" ]] && RS_GLOBS+=("$PURUST_SPAGO/$p/src/**/*.purs")
done

RS_ARGS=()
for g in "${RS_GLOBS[@]}" "$ROOT/src/**/*.purs" "$ROOT/bench/**/*.purs"; do
  RS_ARGS+=(--sources "$g")
done
CARGO_BUILD_JOBS=2 "$PURUST_BIN" \
  "${RS_ARGS[@]}" \
  --main Bench.Main \
  --output "$ROOT/output/rust" \
  -o "$ROOT/bin/bench-rust" || echo "[WARN] purust build failed (voir détails ci-dessus)"

echo ""
echo "==> [4/4] Benchmarks sequentiels (mu 220 mods + purust 916 mods) + verification parite JS/Go/Rust"
for target in mu purust; do
  f="$ROOT/bench/data/${target}.facts"
  echo ""
  echo "======================================================================"
  echo "BENCHMARK : $target ($f)"
  echo "======================================================================"
  echo "--- JS (Node V8) ---"
  OUT_JS=$(node --input-type=module -e "import { main } from '$ROOT/output/js/Bench.Main/index.js'; main();" -- "$f")
  echo "$OUT_JS"
  ORACLE_JS=$(echo "$OUT_JS" | grep "^ORACLE")

  if [[ -x "$ROOT/bin/bench-go" ]]; then
    echo "--- Go (gopurs native) ---"
    OUT_GO=$("$ROOT/bin/bench-go" "$f")
    echo "$OUT_GO"
    ORACLE_GO=$(echo "$OUT_GO" | grep "^ORACLE")
    if [[ "$ORACLE_JS" == "$ORACLE_GO" ]]; then
      echo "  [PARITY OK] JS == Go"
    else
      echo "  [PARITY MISMATCH] JS != Go"
      exit 1
    fi
  fi

  if [[ -x "$ROOT/bin/bench-rust" ]]; then
    echo "--- Rust (purust -O3 native) ---"
    OUT_RS=$("$ROOT/bin/bench-rust" "$f")
    echo "$OUT_RS"
    ORACLE_RS=$(echo "$OUT_RS" | grep "^ORACLE")
    if [[ "$ORACLE_JS" == "$ORACLE_RS" ]]; then
      echo "  [PARITY OK] JS == Rust"
    else
      echo "  [PARITY MISMATCH] JS != Rust"
      exit 1
    fi
  fi
done
