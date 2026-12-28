-- | Moteur d'itération semi-naïf style Datafrog (`Var1`, `Var2`, `Var3`) en SoA pur.
-- |
-- | Chaque variable conserve :
-- |   - `stable` : runs triés de tailles doublantes (fusion LSM O(log N) amorti)
-- |   - `recent` : strictement les nouveaux tuples de l'itération précédente
-- |   - `toAdd*` : colonnes `STArray r Int` contiguës recevant les tuples de l'itération
module Purlog.Iteration
  ( Var1
  , Var2
  , Var3
  , newVar1
  , newVar2
  , newVar3
  , insert1
  , insert2
  , insert3
  , push1
  , push2
  , push3
  , recent1
  , recent2
  , recent3
  , advance1
  , advance2
  , advance3
  , advance2Widened
  , advance3Widened
  , complete1
  , complete2
  , complete3
  , var1Member
  , fromJoin1_2StaticTo1
  , fromJoin1_3StaticTo1
  , fromJoin2_2StaticTo2
  , fromJoin2_3K1StaticTo3
  , fromJoin3_3K12StaticTo2
  , fromJoin1_2VarTo1
  , fromJoin2_2VarTo2
  , fromJoin2_3K1VarTo3
  , fromJoin2_3K1StaticLeftTo3
  ) where

import Prelude

import Control.Monad.ST (ST)
import Control.Monad.ST as ST
import Control.Monad.ST.Ref (STRef)
import Control.Monad.ST.Ref as STRef
import Data.Array as Array
import Data.Array.ST (STArray)
import Data.Array.ST as STArray
import Data.Foldable (foldl)
import Partial.Unsafe (unsafePartial)
import Purlog.Relation
  ( Rel1(..)
  , Rel2(..)
  , Rel3(..)
  , diffSorted1
  , diffSorted2
  , diffSorted3
  , emptyRel2
  , emptyRel3
  , join1_2To1
  , join1_3To1
  , join2_2To2
  , join2_3K1To3
  , join3_3K12To2
  , mergeSorted1
  , mergeSorted2
  , mergeSorted3
  , rel1Member
  , rel2CountCol0
  , rel2Size
  , rel3CountCol0
  , rel3Size
  , sortDedup1
  , sortDedup2
  , sortDedup3
  )

atAny :: forall a. Array a -> Int -> a
atAny arr i = unsafePartial (Array.unsafeIndex arr i)

atInt :: Array Int -> Int -> Int
atInt arr i = unsafePartial (Array.unsafeIndex arr i)

type Var1 r =
  { stable :: STRef r (Array (Array Int))
  , recent :: STRef r (Array Int)
  , toAdd :: STRef r (STArray r Int)
  }

type Var2 r =
  { stable :: STRef r (Array Rel2)
  , recent :: STRef r Rel2
  , toAdd0 :: STRef r (STArray r Int)
  , toAdd1 :: STRef r (STArray r Int)
  }

type Var3 r =
  { stable :: STRef r (Array Rel3)
  , recent :: STRef r Rel3
  , toAdd0 :: STRef r (STArray r Int)
  , toAdd1 :: STRef r (STArray r Int)
  , toAdd2 :: STRef r (STArray r Int)
  }

newVar1 :: forall r. ST r (Var1 r)
newVar1 = do
  stable <- STRef.new []
  recent <- STRef.new []
  buf <- STArray.new
  toAdd <- STRef.new buf
  pure { stable, recent, toAdd }

newVar2 :: forall r. ST r (Var2 r)
newVar2 = do
  stable <- STRef.new []
  recent <- STRef.new emptyRel2
  b0 <- STArray.new
  b1 <- STArray.new
  toAdd0 <- STRef.new b0
  toAdd1 <- STRef.new b1
  pure { stable, recent, toAdd0, toAdd1 }

newVar3 :: forall r. ST r (Var3 r)
newVar3 = do
  stable <- STRef.new []
  recent <- STRef.new emptyRel3
  b0 <- STArray.new
  b1 <- STArray.new
  b2 <- STArray.new
  toAdd0 <- STRef.new b0
  toAdd1 <- STRef.new b1
  toAdd2 <- STRef.new b2
  pure { stable, recent, toAdd0, toAdd1, toAdd2 }

pushAllInt :: forall r. Array Int -> STArray r Int -> ST r Unit
pushAllInt xs buf =
  ST.for 0 (Array.length xs) \i ->
    void (STArray.push (atInt xs i) buf)

insert1 :: forall r. Rel1 -> Var1 r -> ST r Unit
insert1 (Rel1 xs) v = do
  buf <- STRef.read v.toAdd
  pushAllInt xs buf

insert2 :: forall r. Rel2 -> Var2 r -> ST r Unit
insert2 (Rel2 a0 a1) v = do
  b0 <- STRef.read v.toAdd0
  b1 <- STRef.read v.toAdd1
  pushAllInt a0 b0
  pushAllInt a1 b1

insert3 :: forall r. Rel3 -> Var3 r -> ST r Unit
insert3 (Rel3 a0 a1 a2) v = do
  b0 <- STRef.read v.toAdd0
  b1 <- STRef.read v.toAdd1
  b2 <- STRef.read v.toAdd2
  pushAllInt a0 b0
  pushAllInt a1 b1
  pushAllInt a2 b2

push1 :: forall r. Int -> Var1 r -> ST r Unit
push1 x v = do
  buf <- STRef.read v.toAdd
  void (STArray.push x buf)

push2 :: forall r. Int -> Int -> Var2 r -> ST r Unit
push2 x0 x1 v = do
  b0 <- STRef.read v.toAdd0
  b1 <- STRef.read v.toAdd1
  _ <- STArray.push x0 b0
  void (STArray.push x1 b1)

push3 :: forall r. Int -> Int -> Int -> Var3 r -> ST r Unit
push3 x0 x1 x2 v = do
  b0 <- STRef.read v.toAdd0
  b1 <- STRef.read v.toAdd1
  b2 <- STRef.read v.toAdd2
  _ <- STArray.push x0 b0
  _ <- STArray.push x1 b1
  void (STArray.push x2 b2)

recent1 :: forall r. Var1 r -> ST r (Array Int)
recent1 v = STRef.read v.recent

recent2 :: forall r. Var2 r -> ST r Rel2
recent2 v = STRef.read v.recent

recent3 :: forall r. Var3 r -> ST r Rel3
recent3 v = STRef.read v.recent

-- | Fusion LSM doublante générique : maintient <= log2(N) runs triés.
pushLsmRun :: forall a. (a -> Int) -> (a -> a -> a) -> a -> Array a -> Array a
pushLsmRun sizeFn mergeFn run runs =
  if sizeFn run == 0 then
    runs
  else
    collapse (Array.snoc runs run)
  where
  collapse rs =
    let
      n = Array.length rs
    in
      if n < 2 then
        rs
      else
        let
          rPrev = atAny rs (n - 2)
          rLast = atAny rs (n - 1)
        in
          if sizeFn rPrev <= 2 * sizeFn rLast then
            let
              merged = mergeFn rPrev rLast
              prefix = Array.slice 0 (n - 2) rs
            in
              collapse (Array.snoc prefix merged)
          else
            rs

-- | Vérifie en O(log^2 N) si `x` est déjà dans `stable` ou `recent` de `Var1`.
var1Member :: forall r. Int -> Var1 r -> ST r Boolean
var1Member x v = do
  rec <- STRef.read v.recent
  if rel1Member x (Rel1 rec) then
    pure true
  else do
    runs <- STRef.read v.stable
    let
      n = Array.length runs
      go i
        | i >= n = pure false
        | rel1Member x (Rel1 (atAny runs i)) = pure true
        | otherwise = go (i + 1)
    go 0

-- =============================================================================
-- Avancement semi-naïf (`advance`) : recent -> stable, toAdd \ stable -> recent
-- =============================================================================

advance1 :: forall r. Var1 r -> ST r Boolean
advance1 v = do
  prevRec <- STRef.read v.recent
  runs0 <- STRef.read v.stable
  let runs1 = pushLsmRun Array.length mergeSorted1 prevRec runs0
  _ <- STRef.write runs1 v.stable

  buf <- STRef.read v.toAdd
  freshBuf <- STArray.new
  _ <- STRef.write freshBuf v.toAdd

  sorted <- sortDedup1 buf
  let
    filtered = foldl (\acc run -> diffSorted1 acc run) sorted runs1
  _ <- STRef.write filtered v.recent
  pure (Array.length filtered > 0)

advance2 :: forall r. Var2 r -> ST r Boolean
advance2 v = do
  prevRec <- STRef.read v.recent
  runs0 <- STRef.read v.stable
  let runs1 = pushLsmRun rel2Size mergeSorted2 prevRec runs0
  _ <- STRef.write runs1 v.stable

  b0 <- STRef.read v.toAdd0
  b1 <- STRef.read v.toAdd1
  f0 <- STArray.new
  f1 <- STArray.new
  _ <- STRef.write f0 v.toAdd0
  _ <- STRef.write f1 v.toAdd1

  sorted <- sortDedup2 b0 b1
  let
    filtered = foldl (\acc run -> diffSorted2 acc run) sorted runs1
  _ <- STRef.write filtered v.recent
  pure (rel2Size filtered > 0)

advance3 :: forall r. Var3 r -> ST r Boolean
advance3 v = do
  prevRec <- STRef.read v.recent
  runs0 <- STRef.read v.stable
  let runs1 = pushLsmRun rel3Size mergeSorted3 prevRec runs0
  _ <- STRef.write runs1 v.stable

  b0 <- STRef.read v.toAdd0
  b1 <- STRef.read v.toAdd1
  b2 <- STRef.read v.toAdd2
  f0 <- STArray.new
  f1 <- STArray.new
  f2 <- STArray.new
  _ <- STRef.write f0 v.toAdd0
  _ <- STRef.write f1 v.toAdd1
  _ <- STRef.write f2 v.toAdd2

  sorted <- sortDedup3 b0 b1 b2
  let
    filtered = foldl (\acc run -> diffSorted3 acc run) sorted runs1
  _ <- STRef.write filtered v.recent
  pure (rel3Size filtered > 0)

-- | Avancement semi-naïf avec élargissement (widening) à `Top` sur col0 :
-- | garde au plus `limit` tuples par clé `k`, et pousse `k` dans `overflowVar` au-delà.
advance2Widened :: forall r. Int -> Var1 r -> Var2 r -> ST r Boolean
advance2Widened limit overflowVar v = do
  prevRec <- STRef.read v.recent
  runs0 <- STRef.read v.stable
  let runs1 = pushLsmRun rel2Size mergeSorted2 prevRec runs0
  _ <- STRef.write runs1 v.stable

  b0 <- STRef.read v.toAdd0
  b1 <- STRef.read v.toAdd1
  f0 <- STArray.new
  f1 <- STArray.new
  _ <- STRef.write f0 v.toAdd0
  _ <- STRef.write f1 v.toAdd1

  sorted <- sortDedup2 b0 b1
  let
    candidates@(Rel2 c0 c1) = foldl (\acc run -> diffSorted2 acc run) sorted runs1
    n = rel2Size candidates
  if n == 0 then do
    _ <- STRef.write emptyRel2 v.recent
    pure false
  else do
    k0Buf <- STArray.new
    k1Buf <- STArray.new
    ovBuf <- STRef.read overflowVar.toAdd
    curKRef <- STRef.new 0
    hasCurRef <- STRef.new false
    curCntRef <- STRef.new 0
    wideRef <- STRef.new false
    let countExisting k = foldl (\acc run -> acc + rel2CountCol0 k run) 0 runs1
    ST.for 0 n \i -> do
      let k = atInt c0 i
      let val = atInt c1 i
      hasCur <- STRef.read hasCurRef
      curK <- STRef.read curKRef
      if hasCur && k == curK then do
        alreadyWide <- STRef.read wideRef
        unless alreadyWide do
          curCnt <- STRef.read curCntRef
          if curCnt >= limit then do
            _ <- STArray.push k ovBuf
            void (STRef.write true wideRef)
          else do
            _ <- STArray.push k k0Buf
            _ <- STArray.push val k1Buf
            void (STRef.write (curCnt + 1) curCntRef)
      else do
        _ <- STRef.write true hasCurRef
        _ <- STRef.write k curKRef
        isWide <- var1Member k overflowVar
        if isWide then do
          _ <- STRef.write limit curCntRef
          void (STRef.write true wideRef)
        else do
          let existing = countExisting k
          if existing >= limit then do
            _ <- STArray.push k ovBuf
            _ <- STRef.write existing curCntRef
            void (STRef.write true wideRef)
          else do
            _ <- STArray.push k k0Buf
            _ <- STArray.push val k1Buf
            _ <- STRef.write (existing + 1) curCntRef
            void (STRef.write false wideRef)
    r0 <- STArray.unsafeFreeze k0Buf
    r1 <- STArray.unsafeFreeze k1Buf
    let finalRec = Rel2 r0 r1
    _ <- STRef.write finalRec v.recent
    pure (Array.length r0 > 0)

advance3Widened :: forall r. Int -> Var1 r -> Var3 r -> ST r Boolean
advance3Widened limit overflowVar v = do
  prevRec <- STRef.read v.recent
  runs0 <- STRef.read v.stable
  let runs1 = pushLsmRun rel3Size mergeSorted3 prevRec runs0
  _ <- STRef.write runs1 v.stable

  b0 <- STRef.read v.toAdd0
  b1 <- STRef.read v.toAdd1
  b2 <- STRef.read v.toAdd2
  f0 <- STArray.new
  f1 <- STArray.new
  f2 <- STArray.new
  _ <- STRef.write f0 v.toAdd0
  _ <- STRef.write f1 v.toAdd1
  _ <- STRef.write f2 v.toAdd2

  sorted <- sortDedup3 b0 b1 b2
  let
    candidates@(Rel3 c0 c1 c2) = foldl (\acc run -> diffSorted3 acc run) sorted runs1
    n = rel3Size candidates
  if n == 0 then do
    _ <- STRef.write emptyRel3 v.recent
    pure false
  else do
    k0Buf <- STArray.new
    k1Buf <- STArray.new
    k2Buf <- STArray.new
    ovBuf <- STRef.read overflowVar.toAdd
    curKRef <- STRef.new 0
    hasCurRef <- STRef.new false
    curCntRef <- STRef.new 0
    wideRef <- STRef.new false
    let countExisting k = foldl (\acc run -> acc + rel3CountCol0 k run) 0 runs1
    ST.for 0 n \i -> do
      let k = atInt c0 i
      let v1 = atInt c1 i
      let v2 = atInt c2 i
      hasCur <- STRef.read hasCurRef
      curK <- STRef.read curKRef
      if hasCur && k == curK then do
        alreadyWide <- STRef.read wideRef
        unless alreadyWide do
          curCnt <- STRef.read curCntRef
          if curCnt >= limit then do
            _ <- STArray.push k ovBuf
            void (STRef.write true wideRef)
          else do
            _ <- STArray.push k k0Buf
            _ <- STArray.push v1 k1Buf
            _ <- STArray.push v2 k2Buf
            void (STRef.write (curCnt + 1) curCntRef)
      else do
        _ <- STRef.write true hasCurRef
        _ <- STRef.write k curKRef
        isWide <- var1Member k overflowVar
        if isWide then do
          _ <- STRef.write limit curCntRef
          void (STRef.write true wideRef)
        else do
          let existing = countExisting k
          if existing >= limit then do
            _ <- STArray.push k ovBuf
            _ <- STRef.write existing curCntRef
            void (STRef.write true wideRef)
          else do
            _ <- STArray.push k k0Buf
            _ <- STArray.push v1 k1Buf
            _ <- STArray.push v2 k2Buf
            _ <- STRef.write (existing + 1) curCntRef
            void (STRef.write false wideRef)
    r0 <- STArray.unsafeFreeze k0Buf
    r1 <- STArray.unsafeFreeze k1Buf
    r2 <- STArray.unsafeFreeze k2Buf
    let finalRec = Rel3 r0 r1 r2
    _ <- STRef.write finalRec v.recent
    pure (Array.length r0 > 0)

-- =============================================================================
-- Finalisation : fusionne `stable` + `recent` en une `Rel*` triée
-- =============================================================================

complete1 :: forall r. Var1 r -> ST r Rel1
complete1 v = do
  rec <- STRef.read v.recent
  runs <- STRef.read v.stable
  pure (Rel1 (foldl mergeSorted1 rec runs))

complete2 :: forall r. Var2 r -> ST r Rel2
complete2 v = do
  rec <- STRef.read v.recent
  runs <- STRef.read v.stable
  pure (foldl mergeSorted2 rec runs)

complete3 :: forall r. Var3 r -> ST r Rel3
complete3 v = do
  rec <- STRef.read v.recent
  runs <- STRef.read v.stable
  pure (foldl mergeSorted3 rec runs)

-- =============================================================================
-- Jointures semi-naïves (0 closure, 0 boxing, projections relationnelles)
-- =============================================================================

fromJoin1_2StaticTo1 :: forall r. Var1 r -> Rel2 -> Int -> Var1 r -> ST r Unit
fromJoin1_2StaticTo1 va sb sel0 outVar = do
  ra <- STRef.read va.recent
  when (Array.length ra > 0 && rel2Size sb > 0) do
    o0 <- STRef.read outVar.toAdd
    join1_2To1 ra sb sel0 o0

fromJoin1_3StaticTo1 :: forall r. Var1 r -> Rel3 -> Int -> Var1 r -> ST r Unit
fromJoin1_3StaticTo1 va sb sel0 outVar = do
  ra <- STRef.read va.recent
  when (Array.length ra > 0 && rel3Size sb > 0) do
    o0 <- STRef.read outVar.toAdd
    join1_3To1 ra sb sel0 o0

fromJoin2_2StaticTo2 :: forall r. Var2 r -> Rel2 -> Int -> Int -> Var2 r -> ST r Unit
fromJoin2_2StaticTo2 va sb sel0 sel1 outVar = do
  ra <- STRef.read va.recent
  when (rel2Size ra > 0 && rel2Size sb > 0) do
    o0 <- STRef.read outVar.toAdd0
    o1 <- STRef.read outVar.toAdd1
    join2_2To2 ra sb sel0 sel1 o0 o1

fromJoin2_3K1StaticTo3 :: forall r. Var2 r -> Rel3 -> Int -> Int -> Int -> Var3 r -> ST r Unit
fromJoin2_3K1StaticTo3 va sb sel0 sel1 sel2 outVar = do
  ra <- STRef.read va.recent
  when (rel2Size ra > 0 && rel3Size sb > 0) do
    o0 <- STRef.read outVar.toAdd0
    o1 <- STRef.read outVar.toAdd1
    o2 <- STRef.read outVar.toAdd2
    join2_3K1To3 ra sb sel0 sel1 sel2 o0 o1 o2

fromJoin2_3K1StaticLeftTo3 :: forall r. Rel2 -> Var3 r -> Int -> Int -> Int -> Var3 r -> ST r Unit
fromJoin2_3K1StaticLeftTo3 sa vb sel0 sel1 sel2 outVar = do
  rb <- STRef.read vb.recent
  when (rel2Size sa > 0 && rel3Size rb > 0) do
    o0 <- STRef.read outVar.toAdd0
    o1 <- STRef.read outVar.toAdd1
    o2 <- STRef.read outVar.toAdd2
    join2_3K1To3 sa rb sel0 sel1 sel2 o0 o1 o2

fromJoin3_3K12StaticTo2 :: forall r. Var3 r -> Rel3 -> Int -> Int -> Var2 r -> ST r Unit
fromJoin3_3K12StaticTo2 va sb sel0 sel1 outVar = do
  ra <- STRef.read va.recent
  when (rel3Size ra > 0 && rel3Size sb > 0) do
    o0 <- STRef.read outVar.toAdd0
    o1 <- STRef.read outVar.toAdd1
    join3_3K12To2 ra sb sel0 sel1 o0 o1

fromJoin1_2VarTo1 :: forall r. Var1 r -> Var2 r -> Int -> Var1 r -> ST r Unit
fromJoin1_2VarTo1 va vb sel0 outVar = do
  ra <- STRef.read va.recent
  rb <- STRef.read vb.recent
  o0 <- STRef.read outVar.toAdd
  when (Array.length ra > 0) do
    sbs <- STRef.read vb.stable
    ST.for 0 (Array.length sbs) \i ->
      join1_2To1 ra (atAny sbs i) sel0 o0
    when (rel2Size rb > 0) do
      join1_2To1 ra rb sel0 o0
  when (rel2Size rb > 0) do
    sas <- STRef.read va.stable
    ST.for 0 (Array.length sas) \i ->
      join1_2To1 (atAny sas i) rb sel0 o0

fromJoin2_2VarTo2 :: forall r. Var2 r -> Var2 r -> Int -> Int -> Var2 r -> ST r Unit
fromJoin2_2VarTo2 va vb sel0 sel1 outVar = do
  ra <- STRef.read va.recent
  rb <- STRef.read vb.recent
  o0 <- STRef.read outVar.toAdd0
  o1 <- STRef.read outVar.toAdd1
  when (rel2Size ra > 0) do
    sbs <- STRef.read vb.stable
    ST.for 0 (Array.length sbs) \i ->
      join2_2To2 ra (atAny sbs i) sel0 sel1 o0 o1
    when (rel2Size rb > 0) do
      join2_2To2 ra rb sel0 sel1 o0 o1
  when (rel2Size rb > 0) do
    sas <- STRef.read va.stable
    ST.for 0 (Array.length sas) \i ->
      join2_2To2 (atAny sas i) rb sel0 sel1 o0 o1

fromJoin2_3K1VarTo3 :: forall r. Var2 r -> Var3 r -> Int -> Int -> Int -> Var3 r -> ST r Unit
fromJoin2_3K1VarTo3 va vb sel0 sel1 sel2 outVar = do
  ra <- STRef.read va.recent
  rb <- STRef.read vb.recent
  o0 <- STRef.read outVar.toAdd0
  o1 <- STRef.read outVar.toAdd1
  o2 <- STRef.read outVar.toAdd2
  when (rel2Size ra > 0) do
    sbs <- STRef.read vb.stable
    ST.for 0 (Array.length sbs) \i ->
      join2_3K1To3 ra (atAny sbs i) sel0 sel1 sel2 o0 o1 o2
    when (rel3Size rb > 0) do
      join2_3K1To3 ra rb sel0 sel1 sel2 o0 o1 o2
  when (rel3Size rb > 0) do
    sas <- STRef.read va.stable
    ST.for 0 (Array.length sas) \i ->
      join2_3K1To3 (atAny sas i) rb sel0 sel1 sel2 o0 o1 o2
