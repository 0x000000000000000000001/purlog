-- | Analyses interprocédurales de compilateur exprimées sur `Purlog.Iteration` (SoA).
-- |
-- | 5 strates exactes (100 % PureScript, zéro FFI, zéro `Data.Map`, zéro `for_`) :
-- |   Strate 0 : 0-CFA (closures via locaux, HOF, retours, champs, lambdas identité)
-- |              + graphe d'appels + atteignabilité fine depuis `entry`
-- |   Strate 1 : échappement interprocédural + consommation + pureté transitive + threads (Rc/Arc)
-- |   Strate 2 : ABI compositionnelle par paramètre (zéro `blockedNames`), dévirtualisation
-- |              monomorphe, pureté atteignable, Rc sûr en --threaded, demande de companions
-- |   Strate 3 : demande cross-module depuis `main`
-- |   Strate 4 : élimination des companions morts et exports morts
module Purlog.Compiler
  ( CompilerEdb
  , CompilerConfig
  , CompilerStats
  , CompilerResult
  , emptyEdb
  , defaultConfig
  , analyzeCompiler
  ) where

import Prelude

import Control.Monad.ST (ST)
import Control.Monad.ST as ST
import Control.Monad.ST.Ref as STRef
import Data.Array as Array
import Data.Array.ST as STArray
import Partial.Unsafe (unsafePartial)
import Purlog.Iteration
  ( advance1
  , advance2
  , advance2Widened
  , advance3
  , advance3Widened
  , complete1
  , complete2
  , fromJoin1_2StaticTo1
  , fromJoin1_2VarTo1
  , fromJoin1_3StaticTo1
  , fromJoin2_2StaticTo2
  , fromJoin2_2VarTo2
  , fromJoin2_3K1StaticLeftTo3
  , fromJoin2_3K1StaticTo3
  , fromJoin2_3K1VarTo3
  , fromJoin3_3K12StaticTo2
  , insert1
  , insert2
  , newVar1
  , newVar2
  , newVar3
  , recent1
  , recent2
  )
import Purlog.Relation
  ( Rel1
  , Rel2(..)
  , Rel3(..)
  , antijoin1_1
  , antijoin2_1_col0
  , antijoin2_2
  , antijoin3_1_col2
  , emptyRel1
  , emptyRel2
  , emptyRel3
  , join1_2To2
  , join1_3To1
  , join1_3To2
  , join2_2To2
  , join2_3K1To2
  , join2_3K1To3
  , join3_3K12To2
  , rel1FromST
  , rel1Member
  , rel1Rows
  , rel2FromST
  , rel2MultiCol0
  , rel2Size
  , rel2Swap
  , rel3RotLeft
  , rel3RotRight
  , rel3Swap01
  )

atInt :: Array Int -> Int -> Int
atInt arr i = unsafePartial (Array.unsafeIndex arr i)

pushAllInt :: forall r. Array Int -> STArray.STArray r Int -> ST r Unit
pushAllInt xs buf =
  ST.for 0 (Array.length xs) \i ->
    void (STArray.push (atInt xs i) buf)

type CompilerEdb =
  { decl :: Rel1
  , exported :: Rel1
  , foreignFn :: Rel1
  , entry :: Rel1
  , impureRoot :: Rel1
  , escapeRoot :: Rel1
  , consumeRoot :: Rel1
  , unknownTarget :: Rel1
  , isIdentityFn :: Rel1
  , adtDef :: Rel1
  , threadBoundaryAdt :: Rel1
  , fnModule :: Rel2          -- (fn, mod)
  , directCall :: Rel2        -- (caller, callee)
  , indirectCall :: Rel2      -- (site, var)
  , siteInFn :: Rel2          -- (site, caller)
  , makesClosure :: Rel2      -- (var, fn)
  , assign :: Rel2            -- (dst, src)
  , returnVar :: Rel2         -- (fn, var)
  , directCallRes :: Rel2     -- (dst, callee)
  , indirectCallRes :: Rel2   -- (dst, site)
  , escapesInto :: Rel2       -- (container, elem)
  , captures :: Rel2          -- (closVar, capturedVar)
  , foreignCbArg :: Rel2      -- (caller, var)
  , adtContainsAdt :: Rel2    -- (adtA, adtB)
  , emittedCompanion :: Rel2  -- (fn, mode)
  , formalParam :: Rel3       -- (fn, idx, paramVar)
  , directPassArg :: Rel3     -- (callee, idx, argVar)
  , callerPassArg :: Rel3     -- (caller, callee, argVar)
  , passArg :: Rel3           -- (site, idx, argVar)
  , storeField :: Rel3        -- (obj, field, srcVar)
  , loadField :: Rel3         -- (dstVar, obj, field)
  , callNeedsAbi :: Rel3      -- (caller, fn, mode)
  }

emptyEdb :: CompilerEdb
emptyEdb =
  { decl: emptyRel1
  , exported: emptyRel1
  , foreignFn: emptyRel1
  , entry: emptyRel1
  , impureRoot: emptyRel1
  , escapeRoot: emptyRel1
  , consumeRoot: emptyRel1
  , unknownTarget: emptyRel1
  , isIdentityFn: emptyRel1
  , adtDef: emptyRel1
  , threadBoundaryAdt: emptyRel1
  , fnModule: emptyRel2
  , directCall: emptyRel2
  , indirectCall: emptyRel2
  , siteInFn: emptyRel2
  , makesClosure: emptyRel2
  , assign: emptyRel2
  , returnVar: emptyRel2
  , directCallRes: emptyRel2
  , indirectCallRes: emptyRel2
  , escapesInto: emptyRel2
  , captures: emptyRel2
  , foreignCbArg: emptyRel2
  , adtContainsAdt: emptyRel2
  , emittedCompanion: emptyRel2
  , formalParam: emptyRel3
  , directPassArg: emptyRel3
  , callerPassArg: emptyRel3
  , passArg: emptyRel3
  , storeField: emptyRel3
  , loadField: emptyRel3
  , callNeedsAbi: emptyRel3
  }

type CompilerConfig =
  { flowWidenLimit :: Int
  , fieldFlowWidenLimit :: Int
  }

defaultConfig :: CompilerConfig
defaultConfig =
  { flowWidenLimit: 4
  , fieldFlowWidenLimit: 8
  }

type CompilerStats =
  { stratum0Iters :: Int
  , stratum1Iters :: Int
  }

type CompilerResult =
  { stats :: CompilerStats
  , reachable :: Rel1
  , deadExport :: Rel1
  , callTarget :: Rel2
  , devirtMono :: Rel2
  , multiTarget :: Rel1
  , unknownTarget :: Rel1
  , wideFlow :: Rel1
  , mayCall :: Rel2
  , impure :: Rel1
  , pureReachable :: Rel1
  , escapes :: Rel1
  , consumed :: Rel1
  , canBorrowParam :: Rel2
  , canBorrowClosureParam :: Rel2
  , safeRcInThreaded :: Rel1
  , demandedCompanion :: Rel2
  , deadCompanion :: Rel2
  , bottomUpPubCompanion :: Rel1
  , externallyDemandedCompanion :: Rel1
  , deadPubCompanion :: Rel1
  }

-- | Exécute les 5 strates d'analyse de compilateur jusqu'au point fixe exact.
analyzeCompiler :: CompilerConfig -> CompilerEdb -> CompilerResult
analyzeCompiler cfg edb = ST.run (analyzeST cfg edb)

analyzeST :: forall r. CompilerConfig -> CompilerEdb -> ST r CompilerResult
analyzeST cfg edb = do
  -- =========================================================================
  -- Pré-indexation statique (O(N log N) une seule fois avant les points fixes)
  -- =========================================================================
  -- `assignBySrc`: (src, dst), inclut assign + directPassArg->formalParam + directCallRes<-returnVar
  let Rel2 asDst asSrc = edb.assign
  asb0 <- STArray.thaw asSrc
  asb1 <- STArray.thaw asDst
  -- directPassArg(callee, idx, arg) ⋈ formalParam(callee, idx, param) => (arg, param) [2, 3]
  join3_3K12To2 edb.directPassArg edb.formalParam 2 3 asb0 asb1
  -- directCallResByCallee(callee, dst) ⋈ returnVar(callee, src) => (src, dst) [2, 1]
  let directCallResByCallee = rel2Swap edb.directCallRes
  join2_2To2 directCallResByCallee edb.returnVar 2 1 asb0 asb1
  assignBySrc <- rel2FromST asb0 asb1

  let
    indirectCallByVar = rel2Swap edb.indirectCall           -- (var, site)
    indirectCallResBySite = rel2Swap edb.indirectCallRes    -- (site, dst)
    storeFieldBySrc = rel3RotRight edb.storeField           -- (src, obj, field)
    loadFieldByObj = rel3RotLeft edb.loadField              -- (obj, field, dst)
    foreignCbByVar = rel2Swap edb.foreignCbArg              -- (var, caller)
    callerPassByCallee = rel3Swap01 edb.callerPassArg       -- (callee, caller, arg)
    formalParamByParam = rel3RotRight edb.formalParam       -- (param, fn, idx)
    formalParamByFn = edb.formalParam                       -- (fn, idx, param)
    passArgBySite = edb.passArg                             -- (site, idx, arg)

  -- Arguments passés directement à une FFI (pour Strate 1)
  foreignDirectArgsBuf <- STArray.new
  join1_3To1 (rel1Rows edb.foreignFn) edb.directPassArg 2 foreignDirectArgsBuf
  foreignDirectArgs <- rel1FromST foreignDirectArgsBuf

  -- =========================================================================
  -- STRATE 0 : 0-CFA + graphe d'appels + atteignabilité fine
  -- =========================================================================
  vFlows <- newVar2          -- (var, fn)
  vFieldFlows <- newVar3     -- (obj, field, fn)
  vWideFlow <- newVar1       -- (var)
  vWideFieldFlow <- newVar1  -- (obj)
  vCallTarget <- newVar2     -- (site, callee)
  vUnknownTarget <- newVar1  -- (site)
  vDynArgToParam <- newVar2  -- (arg, param)
  vDynRetToDst <- newVar2    -- (src, dst)
  vDynIdArgToDst <- newVar2  -- (arg, dst)
  vIndCalleeArg <- newVar3   -- (callee, idx, arg)
  vIndSiteFfiArg <- newVar2  -- (var, caller)
  vWideCallerArg <- newVar2  -- (arg, caller)
  vMayCall <- newVar2        -- (caller, callee)
  vReachable <- newVar1      -- (fn)

  insert2 edb.makesClosure vFlows
  insert1 edb.unknownTarget vUnknownTarget
  insert2 edb.directCall vMayCall
  insert1 edb.entry vReachable

  iters0Ref <- STRef.new 0
  running0Ref <- STRef.new true
  ST.while (STRef.read running0Ref) do
    c1 <- advance2Widened cfg.flowWidenLimit vWideFlow vFlows
    c2 <- advance3Widened cfg.fieldFlowWidenLimit vWideFieldFlow vFieldFlows
    c3 <- advance1 vWideFlow
    c4 <- advance1 vWideFieldFlow
    c5 <- advance2 vCallTarget
    c6 <- advance1 vUnknownTarget
    c7 <- advance2 vDynArgToParam
    c8 <- advance2 vDynRetToDst
    c9 <- advance2 vDynIdArgToDst
    c10 <- advance3 vIndCalleeArg
    c11 <- advance2 vIndSiteFfiArg
    c12 <- advance2 vWideCallerArg
    c13 <- advance2 vMayCall
    c14 <- advance1 vReachable

    let anyChanged = c1 || c2 || c3 || c4 || c5 || c6 || c7 || c8 || c9 || c10 || c11 || c12 || c13 || c14
    if not anyChanged then
      void (STRef.write false running0Ref)
    else do
      -- 1. `flows(var, fn) ⋈ assignBySrc(var, dst)` -> `flows(dst, fn)` [2, 1]
      fromJoin2_2StaticTo2 vFlows assignBySrc 2 1 vFlows

      -- 2. `flows` via `vDynArgToParam` et `vDynRetToDst`
      fromJoin2_2VarTo2 vFlows vDynArgToParam 2 1 vFlows
      fromJoin2_2VarTo2 vFlows vDynRetToDst 2 1 vFlows

      -- 3. `flows(src, fn) ⋈ storeFieldBySrc(src, obj, field)` -> `fieldFlows(obj, field, fn)` [2, 3, 1]
      fromJoin2_3K1StaticTo3 vFlows storeFieldBySrc 2 3 1 vFieldFlows

      -- 4. `assignBySrc(obj, dst) ⋈ fieldFlows(obj, field, fn)` -> `fieldFlows(dst, field, fn)` [1, 2, 3]
      fromJoin2_3K1StaticLeftTo3 assignBySrc vFieldFlows 1 2 3 vFieldFlows

      -- 5. `vDynArgToParam(obj, param) ⋈ fieldFlows(obj, field, fn)` -> `fieldFlows(param, field, fn)` [1, 2, 3]
      fromJoin2_3K1VarTo3 vDynArgToParam vFieldFlows 1 2 3 vFieldFlows
      fromJoin2_3K1VarTo3 vDynIdArgToDst vFieldFlows 1 2 3 vFieldFlows

      -- 6. `fieldFlows(obj, field, fn) ⋈ loadFieldByObj(obj, field, dst)` -> `flows(dst, fn)` [3, 2]
      fromJoin3_3K12StaticTo2 vFieldFlows loadFieldByObj 3 2 vFlows

      -- 7. `flows(var, callee) ⋈ indirectCallByVar(var, site)` -> `callTarget(site, callee)` [2, 1]
      fromJoin2_2StaticTo2 vFlows indirectCallByVar 2 1 vCallTarget

      -- 8. `unknownTarget(site)` et propagation `wideFlow` / `wideFieldFlow`
      fromJoin1_2StaticTo1 vWideFlow indirectCallByVar 1 vUnknownTarget
      fromJoin1_2StaticTo1 vWideFlow assignBySrc 1 vWideFlow
      fromJoin1_3StaticTo1 vWideFieldFlow loadFieldByObj 2 vWideFlow

      -- 9. Décomposition des appels indirects résolus (`vCallTarget` récent)
      recCT@(Rel2 ctSites ctCallees) <- recent2 vCallTarget
      let nCT = rel2Size recCT
      when (nCT > 0) do
        -- 9a. `callTarget(site, callee) ⋈ passArg(site, idx, arg)` -> `vIndCalleeArg(callee, idx, arg)` [1, 2, 3]
        ica0 <- STRef.read vIndCalleeArg.toAdd0
        ica1 <- STRef.read vIndCalleeArg.toAdd1
        ica2 <- STRef.read vIndCalleeArg.toAdd2
        join2_3K1To3 recCT passArgBySite 1 2 3 ica0 ica1 ica2

        -- 9b. Retour d'appel indirect : `callTarget(site, callee) ⋈ indirectCallResBySite(site, dst)` -> `(callee, dst)` [1, 2]
        ctRes0 <- STArray.new
        ctRes1 <- STArray.new
        join2_2To2 recCT indirectCallResBySite 1 2 ctRes0 ctRes1
        ctRes <- rel2FromST ctRes0 ctRes1
        -- `ctRes(callee, dst) ⋈ returnVar(callee, src)` -> `vDynRetToDst(src, dst)` [2, 1]
        ret0 <- STRef.read vDynRetToDst.toAdd0
        ret1 <- STRef.read vDynRetToDst.toAdd1
        join2_2To2 ctRes edb.returnVar 2 1 ret0 ret1

        -- 9c. Lambdas identité `\x -> x` (sensible au site)
        idSitesBuf <- STArray.new
        ST.for 0 nCT \i ->
          when (rel1Member (atInt ctCallees i) edb.isIdentityFn) do
            void (STArray.push (atInt ctSites i) idSitesBuf)
        idSites <- rel1FromST idSitesBuf
        when (Array.length (rel1Rows idSites) > 0) do
          idRes0 <- STArray.new
          idRes1 <- STArray.new
          join1_2To2 (rel1Rows idSites) indirectCallResBySite 0 1 idRes0 idRes1
          idRes <- rel2FromST idRes0 idRes1
          -- `idRes(site, dst) ⋈ passArg(site, idx, arg)` -> `(arg, dst)` [3, 1]
          idFlow0 <- STRef.read vDynRetToDst.toAdd0
          idFlow1 <- STRef.read vDynRetToDst.toAdd1
          join2_3K1To2 idRes passArgBySite 3 1 idFlow0 idFlow1
          idFld0 <- STRef.read vDynIdArgToDst.toAdd0
          idFld1 <- STRef.read vDynIdArgToDst.toAdd1
          join2_3K1To2 idRes passArgBySite 3 1 idFld0 idFld1

        -- 9d. `callTarget(site, callee) ⋈ siteInFn(site, caller)` -> `mayCall(caller, callee)` [2, 1]
        mc0 <- STRef.read vMayCall.toAdd0
        mc1 <- STRef.read vMayCall.toAdd1
        join2_2To2 recCT edb.siteInFn 2 1 mc0 mc1

        -- 9e. Callbacks passés à une FFI appelée indirectement
        ffiSitesBuf <- STArray.new
        ST.for 0 nCT \i ->
          when (rel1Member (atInt ctCallees i) edb.foreignFn) do
            void (STArray.push (atInt ctSites i) ffiSitesBuf)
        ffiSites <- rel1FromST ffiSitesBuf
        when (Array.length (rel1Rows ffiSites) > 0) do
          ffiC0 <- STArray.new
          ffiC1 <- STArray.new
          join1_2To2 (rel1Rows ffiSites) edb.siteInFn 0 1 ffiC0 ffiC1
          ffiCallers <- rel2FromST ffiC0 ffiC1
          -- `ffiCallers(site, caller) ⋈ passArg(site, idx, arg)` -> `vIndSiteFfiArg(arg, caller)` [3, 1]
          fa0 <- STRef.read vIndSiteFfiArg.toAdd0
          fa1 <- STRef.read vIndSiteFfiArg.toAdd1
          join2_3K1To2 ffiCallers passArgBySite 3 1 fa0 fa1

      -- 10. `vIndCalleeArg(callee, idx, arg) ⋈ formalParam(callee, idx, param)` -> `vDynArgToParam(arg, param)` [2, 3]
      fromJoin3_3K12StaticTo2 vIndCalleeArg formalParamByFn 2 3 vDynArgToParam

      -- 11. `mayCall` via callbacks FFI (directs et indirects) : `flows(var, target) ⋈ cb(var, caller)` -> `(caller, target)` [2, 1]
      fromJoin2_2StaticTo2 vFlows foreignCbByVar 2 1 vMayCall
      fromJoin2_2VarTo2 vFlows vIndSiteFfiArg 2 1 vMayCall

      -- 12. Soundness reachability pour paramètres élargis (`wideFlow`)
      recWF <- recent1 vWideFlow
      when (Array.length recWF > 0) do
        wfCalleesBuf <- STArray.new
        join1_3To1 recWF formalParamByParam 1 wfCalleesBuf
        wfCallees <- rel1FromST wfCalleesBuf
        when (Array.length (rel1Rows wfCallees) > 0) do
          wca0 <- STRef.read vWideCallerArg.toAdd0
          wca1 <- STRef.read vWideCallerArg.toAdd1
          -- `wfCallees(callee) ⋈ callerPassByCallee(callee, caller, arg)` -> `(arg, caller)` [2, 1]
          join1_3To2 (rel1Rows wfCallees) callerPassByCallee 2 1 wca0 wca1
      fromJoin2_2VarTo2 vFlows vWideCallerArg 2 1 vMayCall

      -- 13. `reachable(caller) ⋈ mayCall(caller, callee)` -> `reachable(callee)` [1]
      fromJoin1_2VarTo1 vReachable vMayCall 1 vReachable

      void (STRef.modify (_ + 1) iters0Ref)

  iters0 <- STRef.read iters0Ref

  callTargetRel <- complete2 vCallTarget
  unknownTargetRel <- complete1 vUnknownTarget
  wideFlowRel <- complete1 vWideFlow
  mayCallRel <- complete2 vMayCall
  reachableRel <- complete1 vReachable
  dynArgToParamRel <- complete2 vDynArgToParam

  -- =========================================================================
  -- STRATE 1 : Escape + Consommation + Pureté + Confinement threads (Rc/Arc)
  -- =========================================================================
  let
    mayCallByCallee = rel2Swap mayCallRel
    Rel2 escC escE = edb.escapesInto
    Rel2 capC capV = edb.captures
    Rel2 dynArg dynParam = dynArgToParamRel

  -- Graphe arrière d'échappement : assign + escapesInto + captures + directPassArg->formalParam + dynArgToParam
  eb0 <- STArray.thaw asDst
  eb1 <- STArray.thaw asSrc
  pushAllInt escC eb0
  pushAllInt escE eb1
  pushAllInt capC eb0
  pushAllInt capV eb1
  join3_3K12To2 edb.directPassArg edb.formalParam 3 2 eb0 eb1
  pushAllInt dynParam eb0
  pushAllInt dynArg eb1
  escapeBackRel <- rel2FromST eb0 eb1

  -- Graphe arrière de consommation : assign + directPassArg->formalParam + dynArgToParam
  cb0 <- STArray.thaw asDst
  cb1 <- STArray.thaw asSrc
  join3_3K12To2 edb.directPassArg edb.formalParam 3 2 cb0 cb1
  pushAllInt dynParam cb0
  pushAllInt dynArg cb1
  consumeBackRel <- rel2FromST cb0 cb1

  -- Arguments d'appels indirects qui s'échappent conservativement (unknownTarget ou FFI)
  indEscArgsBuf <- STArray.new
  join1_3To1 (rel1Rows unknownTargetRel) passArgBySite 2 indEscArgsBuf
  ffiCallSitesBuf <- STArray.new
  let Rel2 allCtSites allCtCallees = callTargetRel
  ST.for 0 (Array.length allCtSites) \i ->
    when (rel1Member (atInt allCtCallees i) edb.foreignFn) do
      void (STArray.push (atInt allCtSites i) ffiCallSitesBuf)
  ffiCallSites <- rel1FromST ffiCallSitesBuf
  join1_3To1 (rel1Rows ffiCallSites) passArgBySite 2 indEscArgsBuf
  indEscArgs <- rel1FromST indEscArgsBuf

  -- Racines d'échappement : returnVar + escapeRoot + foreignDirectArgs + indEscArgs
  let Rel2 _ retVarCol = edb.returnVar
  retVarsBuf <- STArray.thaw retVarCol
  retVars <- rel1FromST retVarsBuf

  vImpure <- newVar1
  vEscapes <- newVar1
  vConsumed <- newVar1
  vCrossesThread <- newVar1

  insert1 edb.impureRoot vImpure
  insert1 retVars vEscapes
  insert1 edb.escapeRoot vEscapes
  insert1 foreignDirectArgs vEscapes
  insert1 indEscArgs vEscapes
  insert1 edb.consumeRoot vConsumed
  insert1 edb.threadBoundaryAdt vCrossesThread

  iters1Ref <- STRef.new 0
  running1Ref <- STRef.new true
  ST.while (STRef.read running1Ref) do
    c1 <- advance1 vImpure
    c2 <- advance1 vEscapes
    c3 <- advance1 vConsumed
    c4 <- advance1 vCrossesThread
    if not (c1 || c2 || c3 || c4) then
      void (STRef.write false running1Ref)
    else do
      fromJoin1_2StaticTo1 vImpure mayCallByCallee 1 vImpure
      fromJoin1_2StaticTo1 vEscapes escapeBackRel 1 vEscapes
      fromJoin1_2StaticTo1 vConsumed consumeBackRel 1 vConsumed
      fromJoin1_2StaticTo1 vCrossesThread edb.adtContainsAdt 1 vCrossesThread
      void (STRef.modify (_ + 1) iters1Ref)

  iters1 <- STRef.read iters1Ref

  impureRel <- complete1 vImpure
  escapesRel <- complete1 vEscapes
  consumedRel <- complete1 vConsumed
  crossesThreadRel <- complete1 vCrossesThread

  -- =========================================================================
  -- STRATES 2, 3, 4 (négations stratifiées & agrégation O(N) en une passe)
  -- =========================================================================
  let multiTargetRel = rel2MultiCol0 callTargetRel

  -- 1. `canBorrowParam(fn, idx)` : formalParam(fn, idx, v), NOT escapes(v), NOT consumed(v)
  let
    fpNonEsc@(Rel3 fpNeFn fpNeIdx fpNeVar) = antijoin3_1_col2 edb.formalParam escapesRel
    Rel3 fpOkFn fpOkIdx _ = antijoin3_1_col2 fpNonEsc consumedRel
  cbFnBuf <- STArray.thaw fpOkFn
  cbIdxBuf <- STArray.thaw fpOkIdx
  canBorrowParamRel <- rel2FromST cbFnBuf cbIdxBuf

  -- 2. `canBorrowClosureParam(fn, idx)` : formalParam(fn, idx, v), indirectCall(_, v), NOT escapes(v)
  let Rel2 indVarCol _ = indirectCallByVar
  indVarsBuf <- STArray.thaw indVarCol
  indVars <- rel1FromST indVarsBuf
  cc0 <- STArray.new
  cc1 <- STArray.new
  ST.for 0 (Array.length fpNeFn) \i ->
    when (rel1Member (atInt fpNeVar i) indVars) do
      _ <- STArray.push (atInt fpNeFn i) cc0
      void (STArray.push (atInt fpNeIdx i) cc1)
  canBorrowClosureParamRel <- rel2FromST cc0 cc1

  -- 3. `devirtMono(site, target)` : callTarget(site, target), NOT multiTarget(site), NOT unknownTarget(site)
  let
    devirtMonoRel =
      antijoin2_1_col0 (antijoin2_1_col0 callTargetRel multiTargetRel) unknownTargetRel

  -- 4. `pureReachable(fn)` : reachable(fn), NOT impure(fn), NOT foreignFn(fn)
  let
    pureReachableRel =
      antijoin1_1 (antijoin1_1 reachableRel impureRel) edb.foreignFn

  -- 5. `safeRcInThreaded(adt)` : adtDef(adt), NOT crossesThread(adt)
  let safeRcInThreadedRel = antijoin1_1 edb.adtDef crossesThreadRel

  -- 6. Demande explicite de companions : reachable(caller) ⋈ callNeedsAbi(caller, fn, mode) -> (fn, mode) [1, 2]
  dc0 <- STArray.new
  dc1 <- STArray.new
  join1_3To2 (rel1Rows reachableRel) edb.callNeedsAbi 1 2 dc0 dc1
  demandedCompanionRel <- rel2FromST dc0 dc1
  let deadCompanionRel = antijoin2_2 edb.emittedCompanion demandedCompanionRel

  -- 7. Demande cross-module réelle sur CoreFn :
  --    bottomUpPubCompanion(fn) = exported(fn) ∧ ∃idx. canBorrowParam(fn, idx)
  let Rel2 borrowFnCol _ = canBorrowParamRel
  borrowFnsBuf <- STArray.thaw borrowFnCol
  borrowFns <- rel1FromST borrowFnsBuf
  let bFnsArr = rel1Rows borrowFns
  bottomUpBuf <- STArray.new
  ST.for 0 (Array.length bFnsArr) \i -> do
    let fn = atInt bFnsArr i
    when (rel1Member fn edb.exported) do
      void (STArray.push fn bottomUpBuf)
  bottomUpPubCompanionRel <- rel1FromST bottomUpBuf

  -- externallyDemandedCompanion(fn) :
  --   fn ∈ bottomUpPubCompanion, caller ∈ reachable, mayCall(caller, fn), mod(caller) /= mod(fn)
  rc0 <- STArray.new
  rc1 <- STArray.new
  join1_2To2 (rel1Rows reachableRel) mayCallRel 1 0 rc0 rc1
  reachCallsByCallee <- rel2FromST rc0 rc1
  ce0 <- STArray.new
  ce1 <- STArray.new
  join1_2To2 (rel1Rows bottomUpPubCompanionRel) reachCallsByCallee 0 1 ce0 ce1
  Rel2 candFns candCallers <- rel2FromST ce0 ce1
  extDemBuf <- STArray.new
  ST.for 0 (Array.length candFns) \i -> do
    let
      fn = atInt candFns i
      caller = atInt candCallers i
      mFn = lookupMod edb.fnModule fn
      mCaller = lookupMod edb.fnModule caller
    when (mFn >= 0 && mCaller >= 0 && mFn /= mCaller) do
      void (STArray.push fn extDemBuf)
  externallyDemandedCompanionRel <- rel1FromST extDemBuf

  let
    deadPubCompanionRel = antijoin1_1 bottomUpPubCompanionRel externallyDemandedCompanionRel
    deadExportRel = antijoin1_1 edb.exported reachableRel

  pure
    { stats: { stratum0Iters: iters0, stratum1Iters: iters1 }
    , reachable: reachableRel
    , deadExport: deadExportRel
    , callTarget: callTargetRel
    , devirtMono: devirtMonoRel
    , multiTarget: multiTargetRel
    , unknownTarget: unknownTargetRel
    , wideFlow: wideFlowRel
    , mayCall: mayCallRel
    , impure: impureRel
    , pureReachable: pureReachableRel
    , escapes: escapesRel
    , consumed: consumedRel
    , canBorrowParam: canBorrowParamRel
    , canBorrowClosureParam: canBorrowClosureParamRel
    , safeRcInThreaded: safeRcInThreadedRel
    , demandedCompanion: demandedCompanionRel
    , deadCompanion: deadCompanionRel
    , bottomUpPubCompanion: bottomUpPubCompanionRel
    , externallyDemandedCompanion: externallyDemandedCompanionRel
    , deadPubCompanion: deadPubCompanionRel
    }

-- | Recherche binaire O(log N) du module d'une fonction dans `fnModule`.
lookupMod :: Rel2 -> Int -> Int
lookupMod (Rel2 ks vs) fn =
  let
    n = Array.length ks
    go l r
      | l >= r = -1
      | otherwise =
          let
            m = l + ((r - l) / 2)
            k = atInt ks m
          in
            if k < fn then go (m + 1) r
            else if k > fn then go l m
            else atInt vs m
  in
    go 0 n
