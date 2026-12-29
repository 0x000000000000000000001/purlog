-- | Suite de tests déterministes pour `purlog` (introsort SoA, relations, itération
-- | semi-naïve, widening, anti-jointures, et scénario multi-modules de compilateur).
module Test.Main where

import Prelude

import Data.Array as Array
import Data.Foldable (foldl)
import Data.Map as Map
import Data.Maybe (Maybe(..))
import Data.Set as Set
import Data.Tuple (Tuple(..))
import Effect (Effect)
import Effect.Console (log)
import Purlog.Compiler (CompilerEdb, analyzeCompiler, defaultConfig, emptyEdb)
import Purlog.Demand (defaultPolicy, solveDemand)
import Purlog.Relation
  ( Rel1
  , Rel2(..)
  , Rel3(..)
  , antijoin1_1
  , antijoin2_1_col0
  , rel1FromArray
  , rel1Member
  , rel1Size
  , rel2FromArray
  , rel2Member
  , rel2MultiCol0
  , rel2Size
  , rel3FromArray
  , rel3Member
  , rel3Size
  )
import Purlog.Types (Pair(..), SymTable, Triple(..), emptySymTable, intern, lookupSym)

type EdbBuilder =
  { tbl :: SymTable
  , entry :: Array Int
  , impureRoot :: Array Int
  , consumeRoot :: Array Int
  , adtDef :: Array Int
  , threadBoundaryAdt :: Array Int
  , directCall :: Array Pair
  , indirectCall :: Array Pair
  , siteInFn :: Array Pair
  , makesClosure :: Array Pair
  , returnVar :: Array Pair
  , adtContainsAdt :: Array Pair
  , emittedCompanion :: Array Pair
  , formalParam :: Array Triple
  , directPassArg :: Array Triple
  , callerPassArg :: Array Triple
  , storeField :: Array Triple
  , loadField :: Array Triple
  , callNeedsAbi :: Array Triple
  }

emptyB :: EdbBuilder
emptyB =
  { tbl: emptySymTable
  , entry: []
  , impureRoot: []
  , consumeRoot: []
  , adtDef: []
  , threadBoundaryAdt: []
  , directCall: []
  , indirectCall: []
  , siteInFn: []
  , makesClosure: []
  , returnVar: []
  , adtContainsAdt: []
  , emittedCompanion: []
  , formalParam: []
  , directPassArg: []
  , callerPassArg: []
  , storeField: []
  , loadField: []
  , callNeedsAbi: []
  }

add1 :: (EdbBuilder -> Array Int) -> (Array Int -> EdbBuilder -> EdbBuilder) -> String -> EdbBuilder -> EdbBuilder
add1 get set a b =
  let Tuple sa t1 = intern a b.tbl
  in set (Array.snoc (get b) sa) (b { tbl = t1 })

add2 :: (EdbBuilder -> Array Pair) -> (Array Pair -> EdbBuilder -> EdbBuilder) -> String -> String -> EdbBuilder -> EdbBuilder
add2 get set a x b =
  let
    Tuple sa t1 = intern a b.tbl
    Tuple sx t2 = intern x t1
  in
    set (Array.snoc (get b) (Pair sa sx)) (b { tbl = t2 })

add3 :: (EdbBuilder -> Array Triple) -> (Array Triple -> EdbBuilder -> EdbBuilder) -> String -> String -> String -> EdbBuilder -> EdbBuilder
add3 get set a x y b =
  let
    Tuple sa t1 = intern a b.tbl
    Tuple sx t2 = intern x t1
    Tuple sy t3 = intern y t2
  in
    set (Array.snoc (get b) (Triple sa sx sy)) (b { tbl = t3 })

buildEdb :: EdbBuilder -> { tbl :: SymTable, edb :: CompilerEdb }
buildEdb b =
  { tbl: b.tbl
  , edb: emptyEdb
      { entry = rel1FromArray b.entry
      , impureRoot = rel1FromArray b.impureRoot
      , consumeRoot = rel1FromArray b.consumeRoot
      , adtDef = rel1FromArray b.adtDef
      , threadBoundaryAdt = rel1FromArray b.threadBoundaryAdt
      , directCall = rel2FromArray b.directCall
      , indirectCall = rel2FromArray b.indirectCall
      , siteInFn = rel2FromArray b.siteInFn
      , makesClosure = rel2FromArray b.makesClosure
      , returnVar = rel2FromArray b.returnVar
      , adtContainsAdt = rel2FromArray b.adtContainsAdt
      , emittedCompanion = rel2FromArray b.emittedCompanion
      , formalParam = rel3FromArray b.formalParam
      , directPassArg = rel3FromArray b.directPassArg
      , callerPassArg = rel3FromArray b.callerPassArg
      , storeField = rel3FromArray b.storeField
      , loadField = rel3FromArray b.loadField
      , callNeedsAbi = rel3FromArray b.callNeedsAbi
      }
  }

addDeepChain :: Int -> EdbBuilder -> EdbBuilder
addDeepChain n bInit =
  let
    step acc i =
      let
        cur = "Deep.fn" <> show i
        nxt = "Deep.fn" <> show (i + 1)
        pCur = "deep_p_" <> show i
      in
        acc
          # add3 _.formalParam (\v r -> r { formalParam = v }) cur "0" pCur
          # add2 _.directCall (\v r -> r { directCall = v }) cur nxt
          # add3 _.directPassArg (\v r -> r { directPassArg = v }) nxt "0" pCur
    bChain = foldl step bInit (Array.range 0 (n - 1))
    lastFn = "Deep.fn" <> show n
    lastP = "deep_p_" <> show n
  in
    bChain
      # add3 _.formalParam (\v r -> r { formalParam = v }) lastFn "0" lastP
      # add2 _.returnVar (\v r -> r { returnVar = v }) lastFn lastP

assert :: String -> Boolean -> Effect Boolean
assert label ok = do
  log ("  [" <> (if ok then "PASS" else "FAIL") <> "] " <> label)
  pure ok

has1 :: String -> SymTable -> Rel1 -> Boolean
has1 a tbl rel = case lookupSym a tbl of
  Just sa -> rel1Member sa rel
  Nothing -> false

has2 :: String -> String -> SymTable -> Rel2 -> Boolean
has2 a x tbl rel = case lookupSym a tbl, lookupSym x tbl of
  Just sa, Just sx -> rel2Member (Pair sa sx) rel
  _, _ -> false

isStrictlySorted2 :: Rel2 -> Boolean
isStrictlySorted2 (Rel2 a0 a1) = go 1
  where
  n = Array.length a0
  go i
    | i >= n = true
    | otherwise =
        case Array.index a0 (i - 1), Array.index a1 (i - 1), Array.index a0 i, Array.index a1 i of
          Just p0, Just p1, Just c0, Just c1 ->
            (p0 < c0 || (p0 == c0 && p1 < c1)) && go (i + 1)
          _, _, _, _ -> false

isStrictlySorted3 :: Rel3 -> Boolean
isStrictlySorted3 (Rel3 a0 a1 a2) = go 1
  where
  n = Array.length a0
  go i
    | i >= n = true
    | otherwise =
        case Array.index a0 (i - 1), Array.index a1 (i - 1), Array.index a2 (i - 1), Array.index a0 i, Array.index a1 i, Array.index a2 i of
          Just p0, Just p1, Just p2, Just c0, Just c1, Just c2 ->
            (p0 < c0 || (p0 == c0 && (p1 < c1 || (p1 == c1 && p2 < c2)))) && go (i + 1)
          _, _, _, _, _, _ -> false

main :: Effect Unit
main = do
  log "=== Tests unitaires Purlog.Relation + Tri radix LSD SoA ==="
  let
    r1a = rel1FromArray [ 5, 1, 3, 1, 5, 2 ]
    r1b = rel1FromArray [ 2, 5, 9 ]
    diff1 = antijoin1_1 r1a r1b
    r2a = rel2FromArray [ Pair 1 10, Pair 1 20, Pair 2 30, Pair 3 40, Pair 3 40, Pair 3 50 ]
    multi = rel2MultiCol0 r2a
    anti2 = antijoin2_1_col0 r2a multi

    -- Couverture des 4 branches du tri SoA : <= 64 (insertion), 1 passe (< 2048), 2 passes (< 4M), 3 passes (Int32 signe)
    smallPairs = rel2FromArray [ Pair 9 (-3), Pair (-1) 5, Pair 9 (-3), Pair 0 0, Pair (-1) (-8), Pair 4 2 ]
    onePassPairs = rel2FromArray (map (\i -> Pair ((500 - i) * 3) (i `mod` 17)) (Array.range 0 200))
    twoPassPairs = rel2FromArray (map (\i -> Pair ((500 - i) * 4097) ((i * 2503) `mod` 100000)) (Array.range 0 200))
    revPairs = map (\i -> Pair (500 - i) ((i * 37) `mod` 19 - 9)) (Array.range 0 500)
    r2Rev = rel2FromArray revPairs
    allEqPairs = map (\_ -> Pair (-42) (-7)) (Array.range 0 200)
    r2Eq = rel2FromArray allEqPairs
    pseudoTriples = map (\i -> Triple (((i * 1103515245 + 12345) / 65536) `mod` 31 - 15) (((i * 214013 + 2531011) / 65536) `mod` 17 - 8) ((i * 73) `mod` 13 - 6)) (Array.range 0 2000)
    r3Rand = rel3FromArray pseudoTriples
    sampleT = Triple 0 0 0
    r3WithNeg = rel3FromArray (Array.snoc pseudoTriples (Triple (-2147483648) 0 2147483647))

  u1 <- assert "rel1 dedup + size" (rel1Size r1a == 4)
  u2 <- assert "antijoin1_1 exact" (rel1Size diff1 == 2 && rel1Member 1 diff1 && rel1Member 3 diff1)
  u3 <- assert "rel2MultiCol0 exact" (rel1Size multi == 2 && rel1Member 1 multi && rel1Member 3 multi && not (rel1Member 2 multi))
  u4 <- assert "antijoin2_1_col0 exact" (rel2Member (Pair 2 30) anti2 && not (rel2Member (Pair 1 10) anti2))
  u5 <- assert "tri SoA Rel2 <= 64 (insertion + negatifs)" (rel2Size smallPairs == 5 && isStrictlySorted2 smallPairs && rel2Member (Pair (-1) (-8)) smallPairs)
  u6 <- assert "tri SoA Rel2 1 passe (< 2048)" (rel2Size onePassPairs == 201 && isStrictlySorted2 onePassPairs)
  u7 <- assert "tri SoA Rel2 2 passes (< 4M)" (rel2Size twoPassPairs == 201 && isStrictlySorted2 twoPassPairs)
  u8 <- assert "tri SoA Rel2 3 passes (inverse + negatifs)" (rel2Size r2Rev == 501 && isStrictlySorted2 r2Rev)
  u9 <- assert "tri SoA Rel2 201 doublons identiques" (rel2Size r2Eq == 1 && rel2Member (Pair (-42) (-7)) r2Eq)
  u10 <- assert "tri SoA Rel3 2000 tuples + bornes Int32"
    (isStrictlySorted3 r3Rand && isStrictlySorted3 r3WithNeg && rel3Member (Triple (-2147483648) 0 2147483647) r3WithNeg && (rel3Size r3Rand > 0 || rel3Member sampleT r3Rand))

  log "\n=== Tests Purlog.Compiler (scenario multi-modules + widening) ==="
  let
    built = buildEdb $ emptyB
      # add1 _.entry (\v r -> r { entry = v }) "Main.main"
      # add2 _.directCall (\v r -> r { directCall = v }) "Main.main" "ModA.wireHelper"
      # add2 _.directCall (\v r -> r { directCall = v }) "Main.main" "ModB.process"
      # add2 _.directCall (\v r -> r { directCall = v }) "Main.main" "Deep.fn0"
      # add2 _.makesClosure (\v r -> r { makesClosure = v }) "v_hash" "ModA.fastHash"
      # add3 _.directPassArg (\v r -> r { directPassArg = v }) "ModA.wireHelper" "0" "v_hash"
      # add3 _.formalParam (\v r -> r { formalParam = v }) "ModA.wireHelper" "0" "p_h1"
      # add2 _.directCall (\v r -> r { directCall = v }) "ModA.wireHelper" "ModC.wrapCfg"
      # add3 _.directPassArg (\v r -> r { directPassArg = v }) "ModC.wrapCfg" "0" "p_h1"
      # add3 _.formalParam (\v r -> r { formalParam = v }) "ModC.wrapCfg" "0" "p_h2"
      # add3 _.storeField (\v r -> r { storeField = v }) "v_cfg" "hasher" "p_h2"
      # add2 _.directCall (\v r -> r { directCall = v }) "ModC.wrapCfg" "ModD.runCfg"
      # add3 _.directPassArg (\v r -> r { directPassArg = v }) "ModD.runCfg" "0" "v_cfg"
      # add3 _.formalParam (\v r -> r { formalParam = v }) "ModD.runCfg" "0" "p_cfg"
      # add3 _.loadField (\v r -> r { loadField = v }) "v_fn" "p_cfg" "hasher"
      # add2 _.indirectCall (\v r -> r { indirectCall = v }) "ModD.runCfg@site1" "v_fn"
      # add2 _.siteInFn (\v r -> r { siteInFn = v }) "ModD.runCfg@site1" "ModD.runCfg"
      # add3 _.formalParam (\v r -> r { formalParam = v }) "ModB.process" "0" "p_str"
      # add3 _.formalParam (\v r -> r { formalParam = v }) "ModB.process" "1" "p_onToken"
      # add3 _.formalParam (\v r -> r { formalParam = v }) "ModB.process" "2" "p_ast"
      # add2 _.indirectCall (\v r -> r { indirectCall = v }) "ModB.process@site_cb" "p_onToken"
      # add2 _.siteInFn (\v r -> r { siteInFn = v }) "ModB.process@site_cb" "ModB.process"
      # add2 _.makesClosure (\v r -> r { makesClosure = v }) "v_cb" "Main.pureCallback"
      # add3 _.directPassArg (\v r -> r { directPassArg = v }) "ModB.process" "1" "v_cb"
      # add1 _.consumeRoot (\v r -> r { consumeRoot = v }) "p_ast"
      # add2 _.returnVar (\v r -> r { returnVar = v }) "ModB.process" "p_ast"
      # addDeepChain 10
      # add1 _.adtDef (\v r -> r { adtDef = v }) "LocalAst"
      # add1 _.adtDef (\v r -> r { adtDef = v }) "LocalExpr"
      # add2 _.adtContainsAdt (\v r -> r { adtContainsAdt = v }) "LocalAst" "LocalExpr"
      # add1 _.adtDef (\v r -> r { adtDef = v }) "SharedMsg"
      # add1 _.adtDef (\v r -> r { adtDef = v }) "SharedPayload"
      # add2 _.adtContainsAdt (\v r -> r { adtContainsAdt = v }) "SharedMsg" "SharedPayload"
      # add1 _.threadBoundaryAdt (\v r -> r { threadBoundaryAdt = v }) "SharedMsg"
      # add2 _.emittedCompanion (\v r -> r { emittedCompanion = v }) "ModB.process" "borrow0_ho1"
      # add2 _.emittedCompanion (\v r -> r { emittedCompanion = v }) "ModA.fastHash" "sborrow"
      # add2 _.emittedCompanion (\v r -> r { emittedCompanion = v }) "Unused.f1" "flatrec"
      # add3 _.callNeedsAbi (\v r -> r { callNeedsAbi = v }) "Main.main" "ModB.process" "borrow0_ho1"
      # add3 _.callNeedsAbi (\v r -> r { callNeedsAbi = v }) "ModD.runCfg" "ModA.fastHash" "sborrow"
      # add1 _.impureRoot (\v r -> r { impureRoot = v }) "Effect.Console.log"
      # add2 _.directCall (\v r -> r { directCall = v }) "Main.main" "Effect.Console.log"
      # add2 _.makesClosure (\v r -> r { makesClosure = v }) "v_poly" "Poly.f1"
      # add2 _.makesClosure (\v r -> r { makesClosure = v }) "v_poly" "Poly.f2"
      # add2 _.makesClosure (\v r -> r { makesClosure = v }) "v_poly" "Poly.f3"
      # add2 _.makesClosure (\v r -> r { makesClosure = v }) "v_poly" "Poly.f4"
      # add2 _.makesClosure (\v r -> r { makesClosure = v }) "v_poly" "Poly.f5"
      # add2 _.makesClosure (\v r -> r { makesClosure = v }) "v_poly" "Poly.f6"
      # add2 _.indirectCall (\v r -> r { indirectCall = v }) "Poly.site" "v_poly"

    res = analyzeCompiler defaultConfig built.edb
    t = built.tbl

  c1 <- assert "0-CFA devirtualise ModD.runCfg@site1 -> ModA.fastHash" (has2 "ModD.runCfg@site1" "ModA.fastHash" t res.devirtMono)
  c2 <- assert "ModA.fastHash atteignable via 0-CFA" (has1 "ModA.fastHash" t res.reachable)
  c3 <- assert "ABI compositionnelle : ModB.process param 0 borrowable" (has2 "ModB.process" "0" t res.canBorrowParam)
  c4 <- assert "ABI compositionnelle : ModB.process param 1 (&dyn Fn) borrowable" (has2 "ModB.process" "1" t res.canBorrowClosureParam)
  c5 <- assert "ABI compositionnelle : ModB.process param 2 owned" (not (has2 "ModB.process" "2" t res.canBorrowParam))
  c6 <- assert "Profondeur 10 (> fixpoint 6) : Deep.fn0 param 0 escaping" (not (has2 "Deep.fn0" "0" t res.canBorrowParam))
  c7 <- assert "--threaded : LocalAst + LocalExpr surs pour Rc" (has1 "LocalAst" t res.safeRcInThreaded && has1 "LocalExpr" t res.safeRcInThreaded)
  c8 <- assert "--threaded : SharedPayload bascule en Arc" (not (has1 "SharedPayload" t res.safeRcInThreaded))
  c9 <- assert "Demand-driven : ModA.fastHash::sborrow conserve" (not (has2 "ModA.fastHash" "sborrow" t res.deadCompanion))
  c10 <- assert "Demand-driven : Unused.f1::flatrec detecte mort" (has2 "Unused.f1" "flatrec" t res.deadCompanion)
  c11 <- assert "Purete 0-CFA : ModB.process pur, Main.main impur" (has1 "ModB.process" t res.pureReachable && not (has1 "Main.main" t res.pureReachable))
  c12 <- assert "Widening soundness : v_poly -> wideFlow + unknownTarget + NOT devirtMono" (has1 "v_poly" t res.wideFlow && has1 "Poly.site" t res.unknownTarget && not (has2 "Poly.site" "Poly.f1" t res.devirtMono))

  -- Suite 3 : Purlog.Demand (whole-program reachability, export demand & single-caller)
  let
    demandMods =
      [ { name: "Main"
        , exports: [ "main" ]
        , foreignNames: []
        , declRefs: Map.fromFoldable
            [ Tuple "main" [ { mod: "ModA", ident: "entry" } ]
            , Tuple "deadMain" [ { mod: "DeadMod", ident: "x" } ]
            ]
        }
      , { name: "ModA"
        , exports: [ "entry", "internalOnly", "shared", "deadExport", "selfRec" ]
        , foreignNames: []
        , declRefs: Map.fromFoldable
            [ Tuple "entry" [ { mod: "ModA", ident: "internalOnly" }, { mod: "ModA", ident: "shared" }, { mod: "ModA", ident: "selfRec" } ]
            , Tuple "internalOnly" [ { mod: "ModA", ident: "shared" } ]
            , Tuple "shared" []
            , Tuple "selfRec" [ { mod: "ModA", ident: "selfRec" } ]
            , Tuple "deadExport" [ { mod: "DeadMod", ident: "x" } ]
            ]
        }
      , { name: "DeadMod"
        , exports: [ "x" ]
        , foreignNames: []
        , declRefs: Map.fromFoldable [ Tuple "x" [] ]
        }
      , { name: "HookTarget"
        , exports: [ "synth", "unused" ]
        , foreignNames: []
        , declRefs: Map.fromFoldable [ Tuple "synth" [], Tuple "unused" [] ]
        }
      ]
    dPol = (defaultPolicy "Main")
      { modHelperRefs = [ { fromMod: "ModA", target: { mod: "HookTarget", ident: "synth" } } ] }
    dRes = solveDemand dPol demandMods
    hasIn m nm mp = case Map.lookup m mp of
      Just s -> Set.member nm s
      Nothing -> false

  d1 <- assert "Demand: dead decls & DeadMod pruned" (hasIn "ModA" "entry" dRes.reachableDeclsByMod && hasIn "ModA" "internalOnly" dRes.reachableDeclsByMod && not (hasIn "ModA" "deadExport" dRes.reachableDeclsByMod) && not (hasIn "DeadMod" "x" dRes.reachableDeclsByMod))
  d2 <- assert "Demand: export narrowing drops internalOnly from extDemanded" (hasIn "ModA" "entry" dRes.extDemandedByMod && not (hasIn "ModA" "internalOnly" dRes.extDemandedByMod) && not (hasIn "ModA" "shared" dRes.extDemandedByMod))
  d3 <- assert "Demand: modHelperRefs keeps HookTarget.synth only (not unused)" (hasIn "HookTarget" "synth" dRes.reachableDeclsByMod && hasIn "HookTarget" "synth" dRes.extDemandedByMod && not (hasIn "HookTarget" "unused" dRes.reachableDeclsByMod))
  d4 <- assert "Demand: singleCaller detects internalOnly & entry, excludes shared & selfRec & synth" (hasIn "ModA" "internalOnly" dRes.singleCallerDeclsByMod && hasIn "ModA" "entry" dRes.singleCallerDeclsByMod && not (hasIn "ModA" "shared" dRes.singleCallerDeclsByMod) && not (hasIn "ModA" "selfRec" dRes.singleCallerDeclsByMod) && not (hasIn "HookTarget" "synth" dRes.singleCallerDeclsByMod))

  let allOk = u1 && u2 && u3 && u4 && u5 && u6 && u7 && u8 && u9 && u10 && c1 && c2 && c3 && c4 && c5 && c6 && c7 && c8 && c9 && c10 && c11 && c12 && d1 && d2 && d3 && d4
  if allOk then
    log "\nALL 26/26 TESTS PASSED."
  else
    log "\nERROR: SOME TESTS FAILED!"
