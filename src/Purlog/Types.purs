-- | Types fondamentaux pour le moteur Datalog `purlog` (100 % PureScript, zéro FFI).
-- | Les relations internes stockent les colonnes en Structure-of-Arrays (`Array Int`)
-- | afin que JS (V8), Go (`gopurs`) et Rust (`purust`) travaillent sur des tableaux
-- | d'entiers contigus unboxés sans aucun pointeur ni allocation par tuple.
module Purlog.Types
  ( Sym
  , Pair(..)
  , Triple(..)
  , pairFst
  , pairSnd
  , pairSwap
  , tripleFst
  , tripleSnd
  , tripleThd
  , tripleSwap01
  , tripleRotLeft
  , tripleRotRight
  , SymTable
  , emptySymTable
  , intern
  , lookupSym
  , symName
  , symCount
  ) where

import Prelude

import Data.Array as Array
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Tuple (Tuple(..))

type Sym = Int

-- | Paire de 2 `Int` (utilisée à la frontière API et dans les tests).
data Pair = Pair Int Int

instance eqPair :: Eq Pair where
  eq (Pair a1 b1) (Pair a2 b2) = a1 == a2 && b1 == b2

instance ordPair :: Ord Pair where
  compare (Pair a1 b1) (Pair a2 b2) =
    if a1 < a2 then LT
    else if a1 > a2 then GT
    else if b1 < b2 then LT
    else if b1 > b2 then GT
    else EQ

pairFst :: Pair -> Int
pairFst (Pair a _) = a

pairSnd :: Pair -> Int
pairSnd (Pair _ b) = b

pairSwap :: Pair -> Pair
pairSwap (Pair a b) = Pair b a

-- | Triplet de 3 `Int` (utilisé à la frontière API et dans les tests).
data Triple = Triple Int Int Int

instance eqTriple :: Eq Triple where
  eq (Triple a1 b1 c1) (Triple a2 b2 c2) = a1 == a2 && b1 == b2 && c1 == c2

instance ordTriple :: Ord Triple where
  compare (Triple a1 b1 c1) (Triple a2 b2 c2) =
    if a1 < a2 then LT
    else if a1 > a2 then GT
    else if b1 < b2 then LT
    else if b1 > b2 then GT
    else if c1 < c2 then LT
    else if c1 > c2 then GT
    else EQ

tripleFst :: Triple -> Int
tripleFst (Triple a _ _) = a

tripleSnd :: Triple -> Int
tripleSnd (Triple _ b _) = b

tripleThd :: Triple -> Int
tripleThd (Triple _ _ c) = c

tripleSwap01 :: Triple -> Triple
tripleSwap01 (Triple a b c) = Triple b a c

-- | (a, b, c) -> (b, c, a)
tripleRotLeft :: Triple -> Triple
tripleRotLeft (Triple a b c) = Triple b c a

-- | (a, b, c) -> (c, a, b)
tripleRotRight :: Triple -> Triple
tripleRotRight (Triple a b c) = Triple c a b

-- | Table d'internement String <-> Int (hors boucle chaude du solveur).
type SymTable =
  { toInt :: Map String Sym
  , toStr :: Array String
  }

emptySymTable :: SymTable
emptySymTable = { toInt: Map.empty, toStr: [] }

intern :: String -> SymTable -> Tuple Sym SymTable
intern s tbl = case Map.lookup s tbl.toInt of
  Just i -> Tuple i tbl
  Nothing ->
    let
      i = Array.length tbl.toStr
    in
      Tuple i
        { toInt: Map.insert s i tbl.toInt
        , toStr: Array.snoc tbl.toStr s
        }

lookupSym :: String -> SymTable -> Maybe Sym
lookupSym s tbl = Map.lookup s tbl.toInt

symName :: Sym -> SymTable -> String
symName i tbl = fromMaybe ("#" <> show i) (Array.index tbl.toStr i)

symCount :: SymTable -> Int
symCount tbl = Array.length tbl.toStr
