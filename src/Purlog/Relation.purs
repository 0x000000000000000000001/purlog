-- | Relations triées en Structure-of-Arrays (`Array Int` par colonne) et primitives
-- | Datafrog : recherche par galop, tri radix LSD adaptatif O(N) unboxé (tous Int32),
-- | fusion linéaire, différence par galop, merge-joins à projections relationnelles
-- | (0 closure) et anti-jointures stratifiées.
-- |
-- | 100 % PureScript, zéro FFI, zéro récursion ST (toutes les boucles en `ST.for`
-- | et `ST.while` pour une parité bit-à-bit JS / Go `gopurs` / Rust `purust`).
module Purlog.Relation
  ( Rel1(..)
  , Rel2(..)
  , Rel3(..)
  , emptyRel1
  , emptyRel2
  , emptyRel3
  , rel1Rows
  , rel2Rows
  , rel3Rows
  , rel1Size
  , rel2Size
  , rel3Size
  , rel1FromArray
  , rel2FromArray
  , rel3FromArray
  , rel1FromST
  , rel2FromST
  , rel3FromST
  , rel2Swap
  , rel3RotLeft
  , rel3RotRight
  , rel3Swap01
  , rel1Member
  , rel2Member
  , rel3Member
  , rel2CountCol0
  , rel3CountCol0
  , rel2MultiCol0
  , sortDedup1
  , sortDedup2
  , sortDedup3
  , mergeSorted1
  , mergeSorted2
  , mergeSorted3
  , diffSorted1
  , diffSorted2
  , diffSorted3
  , gallop1
  , gallop2Exact
  , gallop3Exact
  , gallop3Key12
  , join1_2To1
  , join1_2To2
  , join1_3To1
  , join1_3To2
  , join2_2To2
  , join2_3K1To2
  , join2_3K1To3
  , join2_3K12To2
  , join3_3K12To2
  , join3_3K12To3
  , antijoin1_1
  , antijoin2_1_col0
  , antijoin2_1_col1
  , antijoin2_2
  , antijoin3_1_col2
  ) where

import Prelude

import Control.Monad.ST (ST)
import Control.Monad.ST as ST
import Control.Monad.ST.Ref as STRef
import Data.Array as Array
import Data.Array.ST (STArray)
import Data.Array.ST as STArray
import Data.Array.ST.Partial as STPartial
import Data.Int.Bits (and, xor, zshr)
import Partial.Unsafe (unsafePartial)
import Purlog.Types (Pair(..), Triple(..))

newtype Rel1 = Rel1 (Array Int)
data Rel2 = Rel2 (Array Int) (Array Int)
data Rel3 = Rel3 (Array Int) (Array Int) (Array Int)

emptyRel1 :: Rel1
emptyRel1 = Rel1 []

emptyRel2 :: Rel2
emptyRel2 = Rel2 [] []

emptyRel3 :: Rel3
emptyRel3 = Rel3 [] [] []

rel1Rows :: Rel1 -> Array Int
rel1Rows (Rel1 xs) = xs

rel2Rows :: Rel2 -> Array Pair
rel2Rows (Rel2 a0 a1) = STArray.run do
  let n = Array.length a0
  out <- STArray.new
  ST.for 0 n \i ->
    void (STArray.push (Pair (at a0 i) (at a1 i)) out)
  pure out

rel3Rows :: Rel3 -> Array Triple
rel3Rows (Rel3 a0 a1 a2) = STArray.run do
  let n = Array.length a0
  out <- STArray.new
  ST.for 0 n \i ->
    void (STArray.push (Triple (at a0 i) (at a1 i) (at a2 i)) out)
  pure out

rel1Size :: Rel1 -> Int
rel1Size (Rel1 xs) = Array.length xs

rel2Size :: Rel2 -> Int
rel2Size (Rel2 a0 _) = Array.length a0

rel3Size :: Rel3 -> Int
rel3Size (Rel3 a0 _ _) = Array.length a0

at :: Array Int -> Int -> Int
at arr i = unsafePartial (Array.unsafeIndex arr i)

atAny :: forall a. Array a -> Int -> a
atAny arr i = unsafePartial (Array.unsafeIndex arr i)

lt2 :: Int -> Int -> Int -> Int -> Boolean
lt2 a0 a1 b0 b1 = a0 < b0 || (a0 == b0 && a1 < b1)

lt3 :: Int -> Int -> Int -> Int -> Int -> Int -> Boolean
lt3 a0 a1 a2 b0 b1 b2 =
  a0 < b0 || (a0 == b0 && (a1 < b1 || (a1 == b1 && a2 < b2)))

pick2 :: Int -> Int -> Int -> Int
pick2 sel x0 x1 = if sel == 0 then x0 else x1

pick3 :: Int -> Int -> Int -> Int -> Int
pick3 sel x0 x1 x2 =
  if sel == 0 then x0
  else if sel == 1 then x1
  else x2

pick4 :: Int -> Int -> Int -> Int -> Int -> Int
pick4 sel x0 x1 x2 x3 =
  if sel == 0 then x0
  else if sel == 1 then x1
  else if sel == 2 then x2
  else x3

-- =============================================================================
-- Recherche par galop sur tableaux d'entiers contigus (TCO natif O(log N))
-- Toutes les gardes de bornes utilisent des `if` imbriqués pour empêcher tout
-- hoisting d'accès `unsafeIndex` avant la vérification de borne.
-- =============================================================================

gallop1 :: Array Int -> Int -> Int -> Int
gallop1 arr lo target =
  if lo >= n then
    lo
  else if at arr lo >= target then
    lo
  else
    findRange lo 1
  where
  n = Array.length arr
  findRange prev step =
    let
      next = prev + step
    in
      if next >= n then
        bsearch prev n
      else if at arr next < target then
        findRange next (step * 2)
      else
        bsearch prev next
  bsearch l r
    | l + 1 >= r = r
    | otherwise =
        let m = l + ((r - l) / 2)
        in if at arr m < target then bsearch m r else bsearch l m

gallop2Exact :: Array Int -> Array Int -> Int -> Int -> Int -> Int
gallop2Exact a0 a1 lo t0 t1 =
  if lo >= n then
    lo
  else if not (lt2 (at a0 lo) (at a1 lo) t0 t1) then
    lo
  else
    findRange lo 1
  where
  n = Array.length a0
  findRange prev step =
    let
      next = prev + step
    in
      if next >= n then
        bsearch prev n
      else if lt2 (at a0 next) (at a1 next) t0 t1 then
        findRange next (step * 2)
      else
        bsearch prev next
  bsearch l r
    | l + 1 >= r = r
    | otherwise =
        let m = l + ((r - l) / 2)
        in if lt2 (at a0 m) (at a1 m) t0 t1 then bsearch m r else bsearch l m

gallop3Key12 :: Array Int -> Array Int -> Int -> Int -> Int -> Int
gallop3Key12 = gallop2Exact

gallop3Exact :: Array Int -> Array Int -> Array Int -> Int -> Int -> Int -> Int -> Int
gallop3Exact a0 a1 a2 lo t0 t1 t2 =
  if lo >= n then
    lo
  else if not (lt3 (at a0 lo) (at a1 lo) (at a2 lo) t0 t1 t2) then
    lo
  else
    findRange lo 1
  where
  n = Array.length a0
  findRange prev step =
    let
      next = prev + step
    in
      if next >= n then
        bsearch prev n
      else if lt3 (at a0 next) (at a1 next) (at a2 next) t0 t1 t2 then
        findRange next (step * 2)
      else
        bsearch prev next
  bsearch l r
    | l + 1 >= r = r
    | otherwise =
        let m = l + ((r - l) / 2)
        in if lt3 (at a0 m) (at a1 m) (at a2 m) t0 t1 t2 then bsearch m r else bsearch l m

runEnd1 :: Array Int -> Int -> Int -> Int
runEnd1 arr i k =
  if i >= Array.length arr then i
  else if at arr i == k then runEnd1 arr (i + 1) k
  else i

runEnd2 :: Array Int -> Array Int -> Int -> Int -> Int -> Int
runEnd2 a0 a1 i k0 k1 =
  if i >= Array.length a0 then i
  else if at a0 i == k0 && at a1 i == k1 then runEnd2 a0 a1 (i + 1) k0 k1
  else i

-- =============================================================================
-- Appartenance et comptage O(log N) / O(N) sur colonnes `Array Int`
-- =============================================================================

rel1Member :: Int -> Rel1 -> Boolean
rel1Member x (Rel1 xs) =
  let i = gallop1 xs 0 x
  in if i >= Array.length xs then false else at xs i == x

rel2Member :: Pair -> Rel2 -> Boolean
rel2Member (Pair k0 k1) (Rel2 a0 a1) =
  let i = gallop2Exact a0 a1 0 k0 k1
  in if i >= Array.length a0 then false else at a0 i == k0 && at a1 i == k1

rel3Member :: Triple -> Rel3 -> Boolean
rel3Member (Triple k0 k1 k2) (Rel3 a0 a1 a2) =
  let i = gallop3Exact a0 a1 a2 0 k0 k1 k2
  in if i >= Array.length a0 then false else at a0 i == k0 && at a1 i == k1 && at a2 i == k2

countCol0 :: Int -> Array Int -> Int
countCol0 key a0 =
  let
    lo = gallop1 a0 0 key
    n = Array.length a0
  in
    if lo >= n then
      0
    else if at a0 lo /= key then
      0
    else
      gallop1 a0 (lo + 1) (key + 1) - lo

rel2CountCol0 :: Int -> Rel2 -> Int
rel2CountCol0 key (Rel2 a0 _) = countCol0 key a0

rel3CountCol0 :: Int -> Rel3 -> Int
rel3CountCol0 key (Rel3 a0 _ _) = countCol0 key a0

rel2MultiCol0 :: Rel2 -> Rel1
rel2MultiCol0 (Rel2 a0 _) =
  let n = Array.length a0
  in if n < 2 then emptyRel1
     else Rel1 $ STArray.run do
       out <- STArray.new
       lastRef <- STRef.new 0
       hasLastRef <- STRef.new false
       ST.for 0 (n - 1) \i -> do
         let k0 = at a0 i
         let k1 = at a0 (i + 1)
         when (k0 == k1) do
           hasLast <- STRef.read hasLastRef
           lastEmitted <- STRef.read lastRef
           when (not hasLast || k0 /= lastEmitted) do
             _ <- STArray.push k0 out
             _ <- STRef.write k0 lastRef
             void (STRef.write true hasLastRef)
       pure out

-- =============================================================================
-- Tri radix LSD adaptatif O(N) sur SoA `Array Int` (0 closure, 0 boxing,
-- exact pour tout Int32 signé [-2^31, 2^31 - 1], repli insertion <= 64)
-- =============================================================================

isNonDec2 :: Array Int -> Array Int -> Boolean
isNonDec2 a0 a1 = go 1
  where
  n = Array.length a0
  go i
    | i >= n = true
    | lt2 (at a0 i) (at a1 i) (at a0 (i - 1)) (at a1 (i - 1)) = false
    | otherwise = go (i + 1)

isNonDec3 :: Array Int -> Array Int -> Array Int -> Boolean
isNonDec3 a0 a1 a2 = go 1
  where
  n = Array.length a0
  go i
    | i >= n = true
    | lt3 (at a0 i) (at a1 i) (at a2 i) (at a0 (i - 1)) (at a1 (i - 1)) (at a2 (i - 1)) = false
    | otherwise = go (i + 1)

colMinMax :: Array Int -> { lo :: Int, hi :: Int }
colMinMax arr = ST.run do
  let n = Array.length arr
  let first = at arr 0
  loRef <- STRef.new first
  hiRef <- STRef.new first
  ST.for 1 n \i -> do
    let x = at arr i
    lo <- STRef.read loRef
    hi <- STRef.read hiRef
    when (x < lo) (void (STRef.write x loRef))
    when (x > hi) (void (STRef.write x hiRef))
  lo <- STRef.read loRef
  hi <- STRef.read hiRef
  pure { lo, hi }

-- | Calcule la permutation destination `dest[i]` pour une passe radix stable.
-- | Ne touche qu'un seul `STArray` par boucle de comptage/préfixe et 2 dans la dispersion.
radixDest :: forall r. Array Int -> Int -> Int -> Int -> Int -> ST r (Array Int)
radixDest key shift mask flipBit numBuckets = do
  let n = Array.length key
  counts <- STArray.new
  ST.for 0 numBuckets \_ -> void (STArray.push 0 counts)
  ST.for 0 n \i -> do
    let b = ((at key i `zshr` shift) `and` mask) `xor` flipBit
    c <- unsafePartial (STPartial.peek b counts)
    void (unsafePartial (STPartial.poke b (c + 1) counts))
  sumRef <- STRef.new 0
  ST.for 0 numBuckets \b -> do
    c <- unsafePartial (STPartial.peek b counts)
    s <- STRef.read sumRef
    void (unsafePartial (STPartial.poke b s counts))
    void (STRef.write (s + c) sumRef)
  dest <- STArray.new
  ST.for 0 n \i -> do
    let b = ((at key i `zshr` shift) `and` mask) `xor` flipBit
    p <- unsafePartial (STPartial.peek b counts)
    void (unsafePartial (STPartial.poke b (p + 1) counts))
    void (STArray.push p dest)
  STArray.unsafeFreeze dest

-- | Applique la permutation `dest` à une colonne `Array Int` (1 seul `STArray` muté).
permuteCol :: forall r. Array Int -> Array Int -> ST r (Array Int)
permuteCol src dest = do
  let n = Array.length src
  out <- STArray.thaw src
  ST.for 0 n \i ->
    void (unsafePartial (STPartial.poke (at dest i) (at src i) out))
  STArray.unsafeFreeze out

radixPass2 :: forall r. Boolean -> Int -> Int -> Int -> Int -> Rel2 -> ST r Rel2
radixPass2 onCol0 shift mask flipBit numBuckets (Rel2 a0 a1) = do
  let key = if onCol0 then a0 else a1
  dest <- radixDest key shift mask flipBit numBuckets
  b0 <- permuteCol a0 dest
  b1 <- permuteCol a1 dest
  pure (Rel2 b0 b1)

radixCol2 :: forall r. Boolean -> Rel2 -> ST r Rel2
radixCol2 onCol0 r@(Rel2 a0 a1) = do
  let mm = colMinMax (if onCol0 then a0 else a1)
  if mm.lo == mm.hi then
    pure r
  else if mm.lo >= 0 && mm.hi < 2048 then
    radixPass2 onCol0 0 2047 0 2048 r
  else if mm.lo >= 0 && mm.hi < 4194304 then do
    r1 <- radixPass2 onCol0 0 2047 0 2048 r
    radixPass2 onCol0 11 2047 0 2048 r1
  else do
    r1 <- radixPass2 onCol0 0 2047 0 2048 r
    r2 <- radixPass2 onCol0 11 2047 0 2048 r1
    radixPass2 onCol0 22 1023 512 1024 r2

radixPass3 :: forall r. Int -> Int -> Int -> Int -> Int -> Rel3 -> ST r Rel3
radixPass3 colIdx shift mask flipBit numBuckets (Rel3 a0 a1 a2) = do
  let key = if colIdx == 0 then a0 else if colIdx == 1 then a1 else a2
  dest <- radixDest key shift mask flipBit numBuckets
  b0 <- permuteCol a0 dest
  b1 <- permuteCol a1 dest
  b2 <- permuteCol a2 dest
  pure (Rel3 b0 b1 b2)

radixCol3 :: forall r. Int -> Rel3 -> ST r Rel3
radixCol3 colIdx r@(Rel3 a0 a1 a2) = do
  let mm = colMinMax (if colIdx == 0 then a0 else if colIdx == 1 then a1 else a2)
  if mm.lo == mm.hi then
    pure r
  else if mm.lo >= 0 && mm.hi < 2048 then
    radixPass3 colIdx 0 2047 0 2048 r
  else if mm.lo >= 0 && mm.hi < 4194304 then do
    r1 <- radixPass3 colIdx 0 2047 0 2048 r
    radixPass3 colIdx 11 2047 0 2048 r1
  else do
    r1 <- radixPass3 colIdx 0 2047 0 2048 r
    r2 <- radixPass3 colIdx 11 2047 0 2048 r1
    radixPass3 colIdx 22 1023 512 1024 r2

-- | Petit tri par insertion en place pour n <= 64 (évite d'allouer 2048 compteurs).
smallSort2 :: forall r. STArray r Int -> STArray r Int -> Int -> ST r Unit
smallSort2 a0 a1 n = do
  jRef <- STRef.new 0
  scanRef <- STRef.new false
  ST.for 1 n \idx -> do
    k0 <- unsafePartial (STPartial.peek idx a0)
    k1 <- unsafePartial (STPartial.peek idx a1)
    _ <- STRef.write (idx - 1) jRef
    _ <- STRef.write true scanRef
    ST.while (STRef.read scanRef) do
      jj <- STRef.read jRef
      if jj < 0 then
        void (STRef.write false scanRef)
      else do
        x0 <- unsafePartial (STPartial.peek jj a0)
        x1 <- unsafePartial (STPartial.peek jj a1)
        if lt2 k0 k1 x0 x1 then do
          void (unsafePartial (STPartial.poke (jj + 1) x0 a0))
          void (unsafePartial (STPartial.poke (jj + 1) x1 a1))
          void (STRef.write (jj - 1) jRef)
        else
          void (STRef.write false scanRef)
    pos <- (_ + 1) <$> STRef.read jRef
    void (unsafePartial (STPartial.poke pos k0 a0))
    void (unsafePartial (STPartial.poke pos k1 a1))

smallSort3 :: forall r. STArray r Int -> STArray r Int -> STArray r Int -> Int -> ST r Unit
smallSort3 a0 a1 a2 n = do
  jRef <- STRef.new 0
  scanRef <- STRef.new false
  ST.for 1 n \idx -> do
    k0 <- unsafePartial (STPartial.peek idx a0)
    k1 <- unsafePartial (STPartial.peek idx a1)
    k2 <- unsafePartial (STPartial.peek idx a2)
    _ <- STRef.write (idx - 1) jRef
    _ <- STRef.write true scanRef
    ST.while (STRef.read scanRef) do
      jj <- STRef.read jRef
      if jj < 0 then
        void (STRef.write false scanRef)
      else do
        x0 <- unsafePartial (STPartial.peek jj a0)
        x1 <- unsafePartial (STPartial.peek jj a1)
        x2 <- unsafePartial (STPartial.peek jj a2)
        if lt3 k0 k1 k2 x0 x1 x2 then do
          void (unsafePartial (STPartial.poke (jj + 1) x0 a0))
          void (unsafePartial (STPartial.poke (jj + 1) x1 a1))
          void (unsafePartial (STPartial.poke (jj + 1) x2 a2))
          void (STRef.write (jj - 1) jRef)
        else
          void (STRef.write false scanRef)
    pos <- (_ + 1) <$> STRef.read jRef
    void (unsafePartial (STPartial.poke pos k0 a0))
    void (unsafePartial (STPartial.poke pos k1 a1))
    void (unsafePartial (STPartial.poke pos k2 a2))

-- =============================================================================
-- Tri + déduplication linéaire en ST (tableaux d'entiers contigus)
-- =============================================================================

sortDedup1 :: forall r. STArray r Int -> ST r (Array Int)
sortDedup1 buf = do
  n <- STArray.length buf
  if n <= 1 then
    STArray.unsafeFreeze buf
  else do
    _ <- STArray.sort buf
    sorted <- STArray.unsafeFreeze buf
    out <- STArray.new
    let first = at sorted 0
    _ <- STArray.push first out
    prevRef <- STRef.new first
    ST.for 1 n \i -> do
      let x = at sorted i
      prev <- STRef.read prevRef
      when (x /= prev) do
        _ <- STArray.push x out
        void (STRef.write x prevRef)
    STArray.unsafeFreeze out

dedupSorted2 :: forall r. Array Int -> Array Int -> ST r Rel2
dedupSorted2 s0 s1 = do
  let n = Array.length s0
  o0 <- STArray.new
  o1 <- STArray.new
  let f0 = at s0 0
  let f1 = at s1 0
  _ <- STArray.push f0 o0
  _ <- STArray.push f1 o1
  p0Ref <- STRef.new f0
  p1Ref <- STRef.new f1
  ST.for 1 n \i -> do
    let x0 = at s0 i
    let x1 = at s1 i
    p0 <- STRef.read p0Ref
    p1 <- STRef.read p1Ref
    when (x0 /= p0 || x1 /= p1) do
      _ <- STArray.push x0 o0
      _ <- STArray.push x1 o1
      _ <- STRef.write x0 p0Ref
      void (STRef.write x1 p1Ref)
  r0 <- STArray.unsafeFreeze o0
  r1 <- STArray.unsafeFreeze o1
  pure (Rel2 r0 r1)

dedupSorted3 :: forall r. Array Int -> Array Int -> Array Int -> ST r Rel3
dedupSorted3 s0 s1 s2 = do
  let n = Array.length s0
  o0 <- STArray.new
  o1 <- STArray.new
  o2 <- STArray.new
  let f0 = at s0 0
  let f1 = at s1 0
  let f2 = at s2 0
  _ <- STArray.push f0 o0
  _ <- STArray.push f1 o1
  _ <- STArray.push f2 o2
  p0Ref <- STRef.new f0
  p1Ref <- STRef.new f1
  p2Ref <- STRef.new f2
  ST.for 1 n \i -> do
    let x0 = at s0 i
    let x1 = at s1 i
    let x2 = at s2 i
    p0 <- STRef.read p0Ref
    p1 <- STRef.read p1Ref
    p2 <- STRef.read p2Ref
    when (x0 /= p0 || x1 /= p1 || x2 /= p2) do
      _ <- STArray.push x0 o0
      _ <- STArray.push x1 o1
      _ <- STArray.push x2 o2
      _ <- STRef.write x0 p0Ref
      _ <- STRef.write x1 p1Ref
      void (STRef.write x2 p2Ref)
  r0 <- STArray.unsafeFreeze o0
  r1 <- STArray.unsafeFreeze o1
  r2 <- STArray.unsafeFreeze o2
  pure (Rel3 r0 r1 r2)

sortDedup2 :: forall r. STArray r Int -> STArray r Int -> ST r Rel2
sortDedup2 b0 b1 = do
  n <- STArray.length b0
  if n <= 1 then do
    s0 <- STArray.unsafeFreeze b0
    s1 <- STArray.unsafeFreeze b1
    pure (Rel2 s0 s1)
  else if n <= 64 then do
    smallSort2 b0 b1 n
    s0 <- STArray.unsafeFreeze b0
    s1 <- STArray.unsafeFreeze b1
    dedupSorted2 s0 s1
  else do
    s0 <- STArray.unsafeFreeze b0
    s1 <- STArray.unsafeFreeze b1
    if isNonDec2 s0 s1 then
      dedupSorted2 s0 s1
    else do
      r1 <- radixCol2 false (Rel2 s0 s1)
      Rel2 t0 t1 <- radixCol2 true r1
      dedupSorted2 t0 t1

sortDedup3 :: forall r. STArray r Int -> STArray r Int -> STArray r Int -> ST r Rel3
sortDedup3 b0 b1 b2 = do
  n <- STArray.length b0
  if n <= 1 then do
    s0 <- STArray.unsafeFreeze b0
    s1 <- STArray.unsafeFreeze b1
    s2 <- STArray.unsafeFreeze b2
    pure (Rel3 s0 s1 s2)
  else if n <= 64 then do
    smallSort3 b0 b1 b2 n
    s0 <- STArray.unsafeFreeze b0
    s1 <- STArray.unsafeFreeze b1
    s2 <- STArray.unsafeFreeze b2
    dedupSorted3 s0 s1 s2
  else do
    s0 <- STArray.unsafeFreeze b0
    s1 <- STArray.unsafeFreeze b1
    s2 <- STArray.unsafeFreeze b2
    if isNonDec3 s0 s1 s2 then
      dedupSorted3 s0 s1 s2
    else do
      r1 <- radixCol3 2 (Rel3 s0 s1 s2)
      r2 <- radixCol3 1 r1
      Rel3 t0 t1 t2 <- radixCol3 0 r2
      dedupSorted3 t0 t1 t2

rel1FromArray :: Array Int -> Rel1
rel1FromArray xs = Rel1 (ST.run (STArray.thaw xs >>= sortDedup1))

rel2FromArray :: Array Pair -> Rel2
rel2FromArray xs = ST.run do
  let n = Array.length xs
  b0 <- STArray.new
  b1 <- STArray.new
  ST.for 0 n \i -> do
    let Pair x0 x1 = atAny xs i
    _ <- STArray.push x0 b0
    void (STArray.push x1 b1)
  sortDedup2 b0 b1

rel3FromArray :: Array Triple -> Rel3
rel3FromArray xs = ST.run do
  let n = Array.length xs
  b0 <- STArray.new
  b1 <- STArray.new
  b2 <- STArray.new
  ST.for 0 n \i -> do
    let Triple x0 x1 x2 = atAny xs i
    _ <- STArray.push x0 b0
    _ <- STArray.push x1 b1
    void (STArray.push x2 b2)
  sortDedup3 b0 b1 b2

rel1FromST :: forall r. STArray r Int -> ST r Rel1
rel1FromST buf = Rel1 <$> sortDedup1 buf

rel2FromST :: forall r. STArray r Int -> STArray r Int -> ST r Rel2
rel2FromST = sortDedup2

rel3FromST :: forall r. STArray r Int -> STArray r Int -> STArray r Int -> ST r Rel3
rel3FromST = sortDedup3

-- | Réindexe `Rel2 (a, b)` en `(b, a)`.
rel2Swap :: Rel2 -> Rel2
rel2Swap (Rel2 a0 a1) = ST.run do
  b0 <- STArray.thaw a1
  b1 <- STArray.thaw a0
  sortDedup2 b0 b1

-- | Réindexe `Rel3 (a, b, c)` en `(b, c, a)`.
rel3RotLeft :: Rel3 -> Rel3
rel3RotLeft (Rel3 a0 a1 a2) = ST.run do
  b0 <- STArray.thaw a1
  b1 <- STArray.thaw a2
  b2 <- STArray.thaw a0
  sortDedup3 b0 b1 b2

-- | Réindexe `Rel3 (a, b, c)` en `(c, a, b)`.
rel3RotRight :: Rel3 -> Rel3
rel3RotRight (Rel3 a0 a1 a2) = ST.run do
  b0 <- STArray.thaw a2
  b1 <- STArray.thaw a0
  b2 <- STArray.thaw a1
  sortDedup3 b0 b1 b2

-- | Réindexe `Rel3 (a, b, c)` en `(b, a, c)`.
rel3Swap01 :: Rel3 -> Rel3
rel3Swap01 (Rel3 a0 a1 a2) = ST.run do
  b0 <- STArray.thaw a1
  b1 <- STArray.thaw a0
  b2 <- STArray.thaw a2
  sortDedup3 b0 b1 b2

-- =============================================================================
-- Fusion linéaire et différence par galop sur SoA (100 % `Array Int`)
-- =============================================================================

mergeSorted1 :: Array Int -> Array Int -> Array Int
mergeSorted1 a b =
  let
    na = Array.length a
    nb = Array.length b
  in
    if na == 0 then b
    else if nb == 0 then a
    else STArray.run do
      out <- STArray.new
      iRef <- STRef.new 0
      jRef <- STRef.new 0
      ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
        i <- STRef.read iRef
        j <- STRef.read jRef
        let xa = at a i
        let xb = at b j
        if xa < xb then do
          _ <- STArray.push xa out
          void (STRef.write (i + 1) iRef)
        else if xb < xa then do
          _ <- STArray.push xb out
          void (STRef.write (j + 1) jRef)
        else do
          _ <- STArray.push xa out
          _ <- STRef.write (i + 1) iRef
          void (STRef.write (j + 1) jRef)
      iRem <- STRef.read iRef
      ST.for iRem na \i -> void (STArray.push (at a i) out)
      jRem <- STRef.read jRef
      ST.for jRem nb \j -> void (STArray.push (at b j) out)
      pure out

mergeSorted2 :: Rel2 -> Rel2 -> Rel2
mergeSorted2 ra@(Rel2 a0 a1) rb@(Rel2 b0 b1) =
  let
    na = Array.length a0
    nb = Array.length b0
  in
    if na == 0 then rb
    else if nb == 0 then ra
    else ST.run do
      o0 <- STArray.new
      o1 <- STArray.new
      iRef <- STRef.new 0
      jRef <- STRef.new 0
      ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
        i <- STRef.read iRef
        j <- STRef.read jRef
        let xa0 = at a0 i
        let xa1 = at a1 i
        let xb0 = at b0 j
        let xb1 = at b1 j
        if lt2 xa0 xa1 xb0 xb1 then do
          _ <- STArray.push xa0 o0
          _ <- STArray.push xa1 o1
          void (STRef.write (i + 1) iRef)
        else if lt2 xb0 xb1 xa0 xa1 then do
          _ <- STArray.push xb0 o0
          _ <- STArray.push xb1 o1
          void (STRef.write (j + 1) jRef)
        else do
          _ <- STArray.push xa0 o0
          _ <- STArray.push xa1 o1
          _ <- STRef.write (i + 1) iRef
          void (STRef.write (j + 1) jRef)
      iRem <- STRef.read iRef
      ST.for iRem na \i -> do
        _ <- STArray.push (at a0 i) o0
        void (STArray.push (at a1 i) o1)
      jRem <- STRef.read jRef
      ST.for jRem nb \j -> do
        _ <- STArray.push (at b0 j) o0
        void (STArray.push (at b1 j) o1)
      r0 <- STArray.unsafeFreeze o0
      r1 <- STArray.unsafeFreeze o1
      pure (Rel2 r0 r1)

mergeSorted3 :: Rel3 -> Rel3 -> Rel3
mergeSorted3 ra@(Rel3 a0 a1 a2) rb@(Rel3 b0 b1 b2) =
  let
    na = Array.length a0
    nb = Array.length b0
  in
    if na == 0 then rb
    else if nb == 0 then ra
    else ST.run do
      o0 <- STArray.new
      o1 <- STArray.new
      o2 <- STArray.new
      iRef <- STRef.new 0
      jRef <- STRef.new 0
      ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
        i <- STRef.read iRef
        j <- STRef.read jRef
        let xa0 = at a0 i
        let xa1 = at a1 i
        let xa2 = at a2 i
        let xb0 = at b0 j
        let xb1 = at b1 j
        let xb2 = at b2 j
        if lt3 xa0 xa1 xa2 xb0 xb1 xb2 then do
          _ <- STArray.push xa0 o0
          _ <- STArray.push xa1 o1
          _ <- STArray.push xa2 o2
          void (STRef.write (i + 1) iRef)
        else if lt3 xb0 xb1 xb2 xa0 xa1 xa2 then do
          _ <- STArray.push xb0 o0
          _ <- STArray.push xb1 o1
          _ <- STArray.push xb2 o2
          void (STRef.write (j + 1) jRef)
        else do
          _ <- STArray.push xa0 o0
          _ <- STArray.push xa1 o1
          _ <- STArray.push xa2 o2
          _ <- STRef.write (i + 1) iRef
          void (STRef.write (j + 1) jRef)
      iRem <- STRef.read iRef
      ST.for iRem na \i -> do
        _ <- STArray.push (at a0 i) o0
        _ <- STArray.push (at a1 i) o1
        void (STArray.push (at a2 i) o2)
      jRem <- STRef.read jRef
      ST.for jRem nb \j -> do
        _ <- STArray.push (at b0 j) o0
        _ <- STArray.push (at b1 j) o1
        void (STArray.push (at b2 j) o2)
      r0 <- STArray.unsafeFreeze o0
      r1 <- STArray.unsafeFreeze o1
      r2 <- STArray.unsafeFreeze o2
      pure (Rel3 r0 r1 r2)

diffSorted1 :: Array Int -> Array Int -> Array Int
diffSorted1 a b =
  let
    na = Array.length a
    nb = Array.length b
  in
    if na == 0 || nb == 0 then a
    else STArray.run do
      out <- STArray.new
      jRef <- STRef.new 0
      ST.for 0 na \i -> do
        let xa = at a i
        j <- STRef.read jRef
        if j >= nb then
          void (STArray.push xa out)
        else do
          let j' = gallop1 b j xa
          if j' >= nb then do
            _ <- STArray.push xa out
            void (STRef.write j' jRef)
          else if at b j' == xa then
            void (STRef.write (j' + 1) jRef)
          else do
            _ <- STArray.push xa out
            void (STRef.write j' jRef)
      pure out

diffSorted2 :: Rel2 -> Rel2 -> Rel2
diffSorted2 ra@(Rel2 a0 a1) (Rel2 b0 b1) =
  let
    na = Array.length a0
    nb = Array.length b0
  in
    if na == 0 || nb == 0 then ra
    else ST.run do
      o0 <- STArray.new
      o1 <- STArray.new
      jRef <- STRef.new 0
      ST.for 0 na \i -> do
        let xa0 = at a0 i
        let xa1 = at a1 i
        j <- STRef.read jRef
        if j >= nb then do
          _ <- STArray.push xa0 o0
          void (STArray.push xa1 o1)
        else do
          let j' = gallop2Exact b0 b1 j xa0 xa1
          if j' >= nb then do
            _ <- STArray.push xa0 o0
            _ <- STArray.push xa1 o1
            void (STRef.write j' jRef)
          else if at b0 j' == xa0 && at b1 j' == xa1 then
            void (STRef.write (j' + 1) jRef)
          else do
            _ <- STArray.push xa0 o0
            _ <- STArray.push xa1 o1
            void (STRef.write j' jRef)
      r0 <- STArray.unsafeFreeze o0
      r1 <- STArray.unsafeFreeze o1
      pure (Rel2 r0 r1)

diffSorted3 :: Rel3 -> Rel3 -> Rel3
diffSorted3 ra@(Rel3 a0 a1 a2) (Rel3 b0 b1 b2) =
  let
    na = Array.length a0
    nb = Array.length b0
  in
    if na == 0 || nb == 0 then ra
    else ST.run do
      o0 <- STArray.new
      o1 <- STArray.new
      o2 <- STArray.new
      jRef <- STRef.new 0
      ST.for 0 na \i -> do
        let xa0 = at a0 i
        let xa1 = at a1 i
        let xa2 = at a2 i
        j <- STRef.read jRef
        if j >= nb then do
          _ <- STArray.push xa0 o0
          _ <- STArray.push xa1 o1
          void (STArray.push xa2 o2)
        else do
          let j' = gallop3Exact b0 b1 b2 j xa0 xa1 xa2
          if j' >= nb then do
            _ <- STArray.push xa0 o0
            _ <- STArray.push xa1 o1
            _ <- STArray.push xa2 o2
            void (STRef.write j' jRef)
          else if at b0 j' == xa0 && at b1 j' == xa1 && at b2 j' == xa2 then
            void (STRef.write (j' + 1) jRef)
          else do
            _ <- STArray.push xa0 o0
            _ <- STArray.push xa1 o1
            _ <- STArray.push xa2 o2
            void (STRef.write j' jRef)
      r0 <- STArray.unsafeFreeze o0
      r1 <- STArray.unsafeFreeze o1
      r2 <- STArray.unsafeFreeze o2
      pure (Rel3 r0 r1 r2)

-- =============================================================================
-- Merge-joins par galop avec projections relationnelles (0 closure, 0 boxing)
-- =============================================================================

join1_2To1 :: forall r. Array Int -> Rel2 -> Int -> STArray r Int -> ST r Unit
join1_2To1 a (Rel2 b0 b1) sel0 out0 = do
  let na = Array.length a
  let nb = Array.length b0
  when (na > 0 && nb > 0) do
    iRef <- STRef.new 0
    jRef <- STRef.new 0
    ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
      i <- STRef.read iRef
      j <- STRef.read jRef
      let ka = at a i
      let kb = at b0 j
      if ka < kb then
        void (STRef.write (gallop1 a (i + 1) kb) iRef)
      else if kb < ka then
        void (STRef.write (gallop1 b0 (j + 1) ka) jRef)
      else do
        let jEnd = runEnd1 b0 (j + 1) ka
        ST.for j jEnd \jj ->
          void (STArray.push (pick2 sel0 ka (at b1 jj)) out0)
        _ <- STRef.write (i + 1) iRef
        void (STRef.write jEnd jRef)

join1_2To2 :: forall r. Array Int -> Rel2 -> Int -> Int -> STArray r Int -> STArray r Int -> ST r Unit
join1_2To2 a (Rel2 b0 b1) sel0 sel1 out0 out1 = do
  let na = Array.length a
  let nb = Array.length b0
  when (na > 0 && nb > 0) do
    iRef <- STRef.new 0
    jRef <- STRef.new 0
    ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
      i <- STRef.read iRef
      j <- STRef.read jRef
      let ka = at a i
      let kb = at b0 j
      if ka < kb then
        void (STRef.write (gallop1 a (i + 1) kb) iRef)
      else if kb < ka then
        void (STRef.write (gallop1 b0 (j + 1) ka) jRef)
      else do
        let jEnd = runEnd1 b0 (j + 1) ka
        ST.for j jEnd \jj -> do
          let v = at b1 jj
          _ <- STArray.push (pick2 sel0 ka v) out0
          void (STArray.push (pick2 sel1 ka v) out1)
        _ <- STRef.write (i + 1) iRef
        void (STRef.write jEnd jRef)

join1_3To1 :: forall r. Array Int -> Rel3 -> Int -> STArray r Int -> ST r Unit
join1_3To1 a (Rel3 b0 b1 b2) sel0 out0 = do
  let na = Array.length a
  let nb = Array.length b0
  when (na > 0 && nb > 0) do
    iRef <- STRef.new 0
    jRef <- STRef.new 0
    ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
      i <- STRef.read iRef
      j <- STRef.read jRef
      let ka = at a i
      let kb = at b0 j
      if ka < kb then
        void (STRef.write (gallop1 a (i + 1) kb) iRef)
      else if kb < ka then
        void (STRef.write (gallop1 b0 (j + 1) ka) jRef)
      else do
        let jEnd = runEnd1 b0 (j + 1) ka
        ST.for j jEnd \jj ->
          void (STArray.push (pick3 sel0 ka (at b1 jj) (at b2 jj)) out0)
        _ <- STRef.write (i + 1) iRef
        void (STRef.write jEnd jRef)

join1_3To2 :: forall r. Array Int -> Rel3 -> Int -> Int -> STArray r Int -> STArray r Int -> ST r Unit
join1_3To2 a (Rel3 b0 b1 b2) sel0 sel1 out0 out1 = do
  let na = Array.length a
  let nb = Array.length b0
  when (na > 0 && nb > 0) do
    iRef <- STRef.new 0
    jRef <- STRef.new 0
    ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
      i <- STRef.read iRef
      j <- STRef.read jRef
      let ka = at a i
      let kb = at b0 j
      if ka < kb then
        void (STRef.write (gallop1 a (i + 1) kb) iRef)
      else if kb < ka then
        void (STRef.write (gallop1 b0 (j + 1) ka) jRef)
      else do
        let jEnd = runEnd1 b0 (j + 1) ka
        ST.for j jEnd \jj -> do
          let x = at b1 jj
          let y = at b2 jj
          _ <- STArray.push (pick3 sel0 ka x y) out0
          void (STArray.push (pick3 sel1 ka x y) out1)
        _ <- STRef.write (i + 1) iRef
        void (STRef.write jEnd jRef)

join2_2To2 :: forall r. Rel2 -> Rel2 -> Int -> Int -> STArray r Int -> STArray r Int -> ST r Unit
join2_2To2 (Rel2 a0 a1) (Rel2 b0 b1) sel0 sel1 out0 out1 = do
  let na = Array.length a0
  let nb = Array.length b0
  when (na > 0 && nb > 0) do
    iRef <- STRef.new 0
    jRef <- STRef.new 0
    ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
      i <- STRef.read iRef
      j <- STRef.read jRef
      let ka = at a0 i
      let kb = at b0 j
      if ka < kb then
        void (STRef.write (gallop1 a0 (i + 1) kb) iRef)
      else if kb < ka then
        void (STRef.write (gallop1 b0 (j + 1) ka) jRef)
      else do
        let iEnd = runEnd1 a0 (i + 1) ka
        let jEnd = runEnd1 b0 (j + 1) ka
        ST.for i iEnd \ii -> do
          let v1 = at a1 ii
          ST.for j jEnd \jj -> do
            let v2 = at b1 jj
            _ <- STArray.push (pick3 sel0 ka v1 v2) out0
            void (STArray.push (pick3 sel1 ka v1 v2) out1)
        _ <- STRef.write iEnd iRef
        void (STRef.write jEnd jRef)

join2_3K1To2 :: forall r. Rel2 -> Rel3 -> Int -> Int -> STArray r Int -> STArray r Int -> ST r Unit
join2_3K1To2 (Rel2 a0 a1) (Rel3 b0 b1 b2) sel0 sel1 out0 out1 = do
  let na = Array.length a0
  let nb = Array.length b0
  when (na > 0 && nb > 0) do
    iRef <- STRef.new 0
    jRef <- STRef.new 0
    ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
      i <- STRef.read iRef
      j <- STRef.read jRef
      let ka = at a0 i
      let kb = at b0 j
      if ka < kb then
        void (STRef.write (gallop1 a0 (i + 1) kb) iRef)
      else if kb < ka then
        void (STRef.write (gallop1 b0 (j + 1) ka) jRef)
      else do
        let iEnd = runEnd1 a0 (i + 1) ka
        let jEnd = runEnd1 b0 (j + 1) ka
        ST.for i iEnd \ii -> do
          let v = at a1 ii
          ST.for j jEnd \jj -> do
            let x = at b1 jj
            let y = at b2 jj
            _ <- STArray.push (pick4 sel0 ka v x y) out0
            void (STArray.push (pick4 sel1 ka v x y) out1)
        _ <- STRef.write iEnd iRef
        void (STRef.write jEnd jRef)

join2_3K1To3
  :: forall r
   . Rel2
  -> Rel3
  -> Int
  -> Int
  -> Int
  -> STArray r Int
  -> STArray r Int
  -> STArray r Int
  -> ST r Unit
join2_3K1To3 (Rel2 a0 a1) (Rel3 b0 b1 b2) sel0 sel1 sel2 out0 out1 out2 = do
  let na = Array.length a0
  let nb = Array.length b0
  when (na > 0 && nb > 0) do
    iRef <- STRef.new 0
    jRef <- STRef.new 0
    ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
      i <- STRef.read iRef
      j <- STRef.read jRef
      let ka = at a0 i
      let kb = at b0 j
      if ka < kb then
        void (STRef.write (gallop1 a0 (i + 1) kb) iRef)
      else if kb < ka then
        void (STRef.write (gallop1 b0 (j + 1) ka) jRef)
      else do
        let iEnd = runEnd1 a0 (i + 1) ka
        let jEnd = runEnd1 b0 (j + 1) ka
        ST.for i iEnd \ii -> do
          let v = at a1 ii
          ST.for j jEnd \jj -> do
            let x = at b1 jj
            let y = at b2 jj
            _ <- STArray.push (pick4 sel0 ka v x y) out0
            _ <- STArray.push (pick4 sel1 ka v x y) out1
            void (STArray.push (pick4 sel2 ka v x y) out2)
        _ <- STRef.write iEnd iRef
        void (STRef.write jEnd jRef)

join2_3K12To2 :: forall r. Rel2 -> Rel3 -> Int -> Int -> STArray r Int -> STArray r Int -> ST r Unit
join2_3K12To2 (Rel2 a0 a1) (Rel3 b0 b1 b2) sel0 sel1 out0 out1 = do
  let na = Array.length a0
  let nb = Array.length b0
  when (na > 0 && nb > 0) do
    iRef <- STRef.new 0
    jRef <- STRef.new 0
    ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
      i <- STRef.read iRef
      j <- STRef.read jRef
      let k1a = at a0 i
      let k2a = at a1 i
      let k1b = at b0 j
      let k2b = at b1 j
      if lt2 k1a k2a k1b k2b then
        void (STRef.write (gallop2Exact a0 a1 (i + 1) k1b k2b) iRef)
      else if lt2 k1b k2b k1a k2a then
        void (STRef.write (gallop3Key12 b0 b1 (j + 1) k1a k2a) jRef)
      else do
        let jEnd = runEnd2 b0 b1 (j + 1) k1a k2a
        ST.for j jEnd \jj -> do
          let v = at b2 jj
          _ <- STArray.push (pick3 sel0 k1a k2a v) out0
          void (STArray.push (pick3 sel1 k1a k2a v) out1)
        _ <- STRef.write (i + 1) iRef
        void (STRef.write jEnd jRef)

join3_3K12To2 :: forall r. Rel3 -> Rel3 -> Int -> Int -> STArray r Int -> STArray r Int -> ST r Unit
join3_3K12To2 (Rel3 a0 a1 a2) (Rel3 b0 b1 b2) sel0 sel1 out0 out1 = do
  let na = Array.length a0
  let nb = Array.length b0
  when (na > 0 && nb > 0) do
    iRef <- STRef.new 0
    jRef <- STRef.new 0
    ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
      i <- STRef.read iRef
      j <- STRef.read jRef
      let k1a = at a0 i
      let k2a = at a1 i
      let k1b = at b0 j
      let k2b = at b1 j
      if lt2 k1a k2a k1b k2b then
        void (STRef.write (gallop3Key12 a0 a1 (i + 1) k1b k2b) iRef)
      else if lt2 k1b k2b k1a k2a then
        void (STRef.write (gallop3Key12 b0 b1 (j + 1) k1a k2a) jRef)
      else do
        let iEnd = runEnd2 a0 a1 (i + 1) k1a k2a
        let jEnd = runEnd2 b0 b1 (j + 1) k1a k2a
        ST.for i iEnd \ii -> do
          let v1 = at a2 ii
          ST.for j jEnd \jj -> do
            let v2 = at b2 jj
            _ <- STArray.push (pick4 sel0 k1a k2a v1 v2) out0
            void (STArray.push (pick4 sel1 k1a k2a v1 v2) out1)
        _ <- STRef.write iEnd iRef
        void (STRef.write jEnd jRef)

join3_3K12To3
  :: forall r
   . Rel3
  -> Rel3
  -> Int
  -> Int
  -> Int
  -> STArray r Int
  -> STArray r Int
  -> STArray r Int
  -> ST r Unit
join3_3K12To3 (Rel3 a0 a1 a2) (Rel3 b0 b1 b2) sel0 sel1 sel2 out0 out1 out2 = do
  let na = Array.length a0
  let nb = Array.length b0
  when (na > 0 && nb > 0) do
    iRef <- STRef.new 0
    jRef <- STRef.new 0
    ST.while ((\i j -> i < na && j < nb) <$> STRef.read iRef <*> STRef.read jRef) do
      i <- STRef.read iRef
      j <- STRef.read jRef
      let k1a = at a0 i
      let k2a = at a1 i
      let k1b = at b0 j
      let k2b = at b1 j
      if lt2 k1a k2a k1b k2b then
        void (STRef.write (gallop3Key12 a0 a1 (i + 1) k1b k2b) iRef)
      else if lt2 k1b k2b k1a k2a then
        void (STRef.write (gallop3Key12 b0 b1 (j + 1) k1a k2a) jRef)
      else do
        let iEnd = runEnd2 a0 a1 (i + 1) k1a k2a
        let jEnd = runEnd2 b0 b1 (j + 1) k1a k2a
        ST.for i iEnd \ii -> do
          let v1 = at a2 ii
          ST.for j jEnd \jj -> do
            let v2 = at b2 jj
            _ <- STArray.push (pick4 sel0 k1a k2a v1 v2) out0
            _ <- STArray.push (pick4 sel1 k1a k2a v1 v2) out1
            void (STArray.push (pick4 sel2 k1a k2a v1 v2) out2)
        _ <- STRef.write iEnd iRef
        void (STRef.write jEnd jRef)

-- =============================================================================
-- Anti-jointures stratifiées (`NOT`) sur colonnes unboxées
-- =============================================================================

antijoin1_1 :: Rel1 -> Rel1 -> Rel1
antijoin1_1 (Rel1 a) (Rel1 b) = Rel1 (diffSorted1 a b)

antijoin2_2 :: Rel2 -> Rel2 -> Rel2
antijoin2_2 = diffSorted2

antijoin2_1_col0 :: Rel2 -> Rel1 -> Rel2
antijoin2_1_col0 ra@(Rel2 a0 a1) (Rel1 b) =
  let
    na = Array.length a0
    nb = Array.length b
  in
    if na == 0 || nb == 0 then ra
    else ST.run do
      o0 <- STArray.new
      o1 <- STArray.new
      jRef <- STRef.new 0
      ST.for 0 na \i -> do
        let k = at a0 i
        let v = at a1 i
        j <- STRef.read jRef
        if j >= nb then do
          _ <- STArray.push k o0
          void (STArray.push v o1)
        else do
          let j' = gallop1 b j k
          if j' >= nb then do
            _ <- STArray.push k o0
            _ <- STArray.push v o1
            void (STRef.write j' jRef)
          else if at b j' == k then
            void (STRef.write j' jRef)
          else do
            _ <- STArray.push k o0
            _ <- STArray.push v o1
            void (STRef.write j' jRef)
      r0 <- STArray.unsafeFreeze o0
      r1 <- STArray.unsafeFreeze o1
      pure (Rel2 r0 r1)

antijoin2_1_col1 :: Rel2 -> Rel1 -> Rel2
antijoin2_1_col1 ra@(Rel2 a0 a1) b@(Rel1 bArr) =
  if Array.length bArr == 0 then ra
  else ST.run do
    o0 <- STArray.new
    o1 <- STArray.new
    ST.for 0 (Array.length a0) \i -> do
      let v = at a1 i
      unless (rel1Member v b) do
        _ <- STArray.push (at a0 i) o0
        void (STArray.push v o1)
    r0 <- STArray.unsafeFreeze o0
    r1 <- STArray.unsafeFreeze o1
    pure (Rel2 r0 r1)

antijoin3_1_col2 :: Rel3 -> Rel1 -> Rel3
antijoin3_1_col2 rt@(Rel3 a0 a1 a2) s@(Rel1 sArr) =
  if Array.length sArr == 0 then rt
  else ST.run do
    o0 <- STArray.new
    o1 <- STArray.new
    o2 <- STArray.new
    ST.for 0 (Array.length a0) \i -> do
      let c = at a2 i
      unless (rel1Member c s) do
        _ <- STArray.push (at a0 i) o0
        _ <- STArray.push (at a1 i) o1
        void (STArray.push c o2)
    r0 <- STArray.unsafeFreeze o0
    r1 <- STArray.unsafeFreeze o1
    r2 <- STArray.unsafeFreeze o2
    pure (Rel3 r0 r1 r2)
