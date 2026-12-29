-- | Target-independent whole-program declaration reachability, cross-module
-- | export demand, and single-caller multiplicity analysis powered by `Purlog`
-- | (100 % pure PureScript, zero FFI, unboxed SoA semi-naive Datalog).
-- |
-- | Reusable across AOT backends (`purust`, `gopurs`, `phpurs`, `pypurs`,
-- | `purjs`, `purescript-backend-optimizer`) via `DemandPolicy` hooks.
module Purlog.Demand
  ( DeclRef
  , ModuleFacts
  , DemandPolicy
  , DemandStats
  , DemandResult
  , emptyDemand
  , defaultPolicy
  , solveDemand
  ) where

import Prelude

import Control.Monad.ST as ST
import Control.Monad.ST.Ref as STRef
import Data.Array as Array
import Data.Array.ST as STArray
import Data.Array.ST.Partial as STArrayP
import Data.Foldable (foldl)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Set (Set)
import Data.Set as Set
import Data.Tuple (Tuple(..))
import Partial.Unsafe (unsafePartial)
import Purlog.Iteration
  ( advance1
  , complete1
  , fromJoin1_2StaticTo1
  , insert1
  , newVar1
  )
import Purlog.Relation
  ( Rel2(..)
  , join1_2To1
  , rel1FromST
  , rel1Rows
  , rel1Size
  , rel2FromST
  )

type DeclRef =
  { mod :: String
  , ident :: String
  }

type ModuleFacts =
  { name :: String
  , exports :: Array String
  , foreignNames :: Array String
  , declRefs :: Map String (Array DeclRef)
  }

type DemandPolicy =
  { mainModule :: String
  , extraRootDecls :: Array DeclRef
  , rootWholeMods :: Array String
  , wholeOnReachMods :: Set String
  , modWholeTargets :: Array { fromMod :: String, toMod :: String }
  , modHelperRefs :: Array { fromMod :: String, target :: DeclRef }
  }

type DemandStats =
  { totalDecls :: Int
  , liveDecls :: Int
  , deadDecls :: Int
  , liveExtDemanded :: Int
  , wholeMods :: Int
  , liveSingleCallerDecls :: Int
  }

type DemandResult =
  { enabled :: Boolean
  , reachableDeclsByMod :: Map String (Set String)
  , extDemandedByMod :: Map String (Set String)
  , wholeReachableMods :: Set String
  , singleCallerDeclsByMod :: Map String (Set String)
  , stats :: DemandStats
  }

emptyDemand :: DemandResult
emptyDemand =
  { enabled: false
  , reachableDeclsByMod: Map.empty
  , extDemandedByMod: Map.empty
  , wholeReachableMods: Set.empty
  , singleCallerDeclsByMod: Map.empty
  , stats:
      { totalDecls: 0
      , liveDecls: 0
      , deadDecls: 0
      , liveExtDemanded: 0
      , wholeMods: 0
      , liveSingleCallerDecls: 0
      }
  }

defaultPolicy :: String -> DemandPolicy
defaultPolicy mainModule =
  { mainModule
  , extraRootDecls: []
  , rootWholeMods: []
  , wholeOnReachMods: Set.empty
  , modWholeTargets: []
  , modHelperRefs: []
  }

atStr :: Array String -> Int -> String
atStr arr i = unsafePartial (Array.unsafeIndex arr i)

atInt :: Array Int -> Int -> Int
atInt arr i = unsafePartial (Array.unsafeIndex arr i)

-- | Solve whole-program declaration reachability, external export demand, and
-- | live single-caller multiplicity over `ModuleFacts` using `Purlog`'s SoA
-- | semi-naive Datalog engine.
solveDemand :: DemandPolicy -> Array ModuleFacts -> DemandResult
solveDemand policy summaries =
  let
    byName = Map.fromFoldable (map (\s -> Tuple s.name s) summaries)
  in
    case Map.lookup policy.mainModule byName of
      Nothing -> emptyDemand
      Just mainSum -> ST.run do
        let numMods = Array.length summaries
        let modNameArr = map _.name summaries
        let modIdByName = Map.fromFoldable (Array.mapWithIndex (\i s -> Tuple s.name i) summaries)

        declIdMapRef <- STRef.new (Map.empty :: Map String Int)
        declModBuf <- STArray.new
        declNameBuf <- STArray.new
        declCountRef <- STRef.new 0

        let
          internDecl modNm identNm = do
            let key = modNm <> "\x00" <> identNm
            m <- STRef.read declIdMapRef
            case Map.lookup key m of
              Just i -> pure i
              Nothing -> do
                i <- STRef.read declCountRef
                _ <- STRef.write (i + 1) declCountRef
                _ <- STRef.write (Map.insert key i m) declIdMapRef
                let mid = fromMaybe (-1) (Map.lookup modNm modIdByName)
                _ <- STArray.push mid declModBuf
                _ <- STArray.push identNm declNameBuf
                pure i

        rootDeclBuf <- STArray.new
        rootWholeModBuf <- STArray.new
        declRef0 <- STArray.new
        declRef1 <- STArray.new
        crossRef0 <- STArray.new
        crossRef1 <- STArray.new
        declMod0 <- STArray.new
        declMod1 <- STArray.new
        modDecls0 <- STArray.new
        modDecls1 <- STArray.new
        modWholeTarget0 <- STArray.new
        modWholeTarget1 <- STArray.new
        modHelperRef0 <- STArray.new
        modHelperRef1 <- STArray.new

        -- 1. Seed entry roots from `mainModule`.
        if Map.member "main" mainSum.declRefs || Array.elem "main" mainSum.foreignNames then do
          dId <- internDecl policy.mainModule "main"
          void (STArray.push dId rootDeclBuf)
        else do
          let roots =
                if Array.null mainSum.exports then
                  Array.fromFoldable (Map.keys mainSum.declRefs) <> mainSum.foreignNames
                else
                  mainSum.exports
          ST.for 0 (Array.length roots) \i -> do
            dId <- internDecl policy.mainModule (atStr roots i)
            void (STArray.push dId rootDeclBuf)

        -- Extra explicit declaration roots.
        ST.for 0 (Array.length policy.extraRootDecls) \i -> do
          let r = unsafePartial (Array.unsafeIndex policy.extraRootDecls i)
          dId <- internDecl r.mod r.ident
          void (STArray.push dId rootDeclBuf)

        -- Unconditional whole-module roots (e.g., unsplittable FFI targets).
        ST.for 0 (Array.length policy.rootWholeMods) \i ->
          case Map.lookup (atStr policy.rootWholeMods i) modIdByName of
            Just mid -> void (STArray.push mid rootWholeModBuf)
            Nothing -> pure unit

        -- 2. Populate EDB facts from all module summaries.
        ST.for 0 numMods \mid -> do
          let s = unsafePartial (Array.unsafeIndex summaries mid)
          let declEntries = Map.toUnfoldable s.declRefs :: Array (Tuple String (Array DeclRef))
          ST.for 0 (Array.length declEntries) \di -> do
            let Tuple callerNm refs = unsafePartial (Array.unsafeIndex declEntries di)
            callerId <- internDecl s.name callerNm
            _ <- STArray.push callerId declMod0
            _ <- STArray.push mid declMod1
            _ <- STArray.push mid modDecls0
            _ <- STArray.push callerId modDecls1
            ST.for 0 (Array.length refs) \ri -> do
              let r = unsafePartial (Array.unsafeIndex refs ri)
              calleeId <- internDecl r.mod r.ident
              _ <- STArray.push callerId declRef0
              _ <- STArray.push calleeId declRef1
              when (r.mod /= s.name) do
                _ <- STArray.push callerId crossRef0
                void (STArray.push calleeId crossRef1)

          ST.for 0 (Array.length s.foreignNames) \fi -> do
            fId <- internDecl s.name (atStr s.foreignNames fi)
            _ <- STArray.push fId declMod0
            _ <- STArray.push mid declMod1
            _ <- STArray.push mid modDecls0
            _ <- STArray.push fId modDecls1
            pure unit

          when (Set.member s.name policy.wholeOnReachMods) do
            _ <- STArray.push mid modWholeTarget0
            void (STArray.push mid modWholeTarget1)

        -- Policy conditional whole-module edges.
        ST.for 0 (Array.length policy.modWholeTargets) \i -> do
          let edge = unsafePartial (Array.unsafeIndex policy.modWholeTargets i)
          case Map.lookup edge.fromMod modIdByName, Map.lookup edge.toMod modIdByName of
            Just fromMid, Just toMid -> do
              _ <- STArray.push fromMid modWholeTarget0
              void (STArray.push toMid modWholeTarget1)
            _, _ -> pure unit

        -- Policy conditional helper declaration edges.
        ST.for 0 (Array.length policy.modHelperRefs) \i -> do
          let edge = unsafePartial (Array.unsafeIndex policy.modHelperRefs i)
          case Map.lookup edge.fromMod modIdByName of
            Just fromMid -> do
              hId <- internDecl edge.target.mod edge.target.ident
              _ <- STArray.push fromMid modHelperRef0
              void (STArray.push hId modHelperRef1)
            Nothing -> pure unit

        -- Freeze EDB relations into sorted SoA `Rel1`/`Rel2`.
        rRootDecl <- rel1FromST rootDeclBuf
        rRootWholeMod <- rel1FromST rootWholeModBuf
        rDeclRef <- rel2FromST declRef0 declRef1
        rCrossRef <- rel2FromST crossRef0 crossRef1
        rDeclMod <- rel2FromST declMod0 declMod1
        rModDecls <- rel2FromST modDecls0 modDecls1
        rModWholeTarget <- rel2FromST modWholeTarget0 modWholeTarget1
        rModHelperRef <- rel2FromST modHelperRef0 modHelperRef1

        -- 3. Stratum 0: semi-naive reachability fixpoint in `Purlog.Iteration`.
        vReachDecl <- newVar1
        vReachMod <- newVar1
        vWholeMod <- newVar1
        insert1 rRootDecl vReachDecl
        insert1 rRootWholeMod vWholeMod

        runningRef <- STRef.new true
        ST.while (STRef.read runningRef) do
          c1 <- advance1 vReachDecl
          c2 <- advance1 vReachMod
          c3 <- advance1 vWholeMod
          if not (c1 || c2 || c3) then
            void (STRef.write false runningRef)
          else do
            fromJoin1_2StaticTo1 vReachDecl rDeclRef 1 vReachDecl
            fromJoin1_2StaticTo1 vReachDecl rDeclMod 1 vReachMod
            fromJoin1_2StaticTo1 vReachMod rModWholeTarget 1 vWholeMod
            fromJoin1_2StaticTo1 vReachMod rModHelperRef 1 vReachDecl
            fromJoin1_2StaticTo1 vWholeMod rModDecls 1 vReachDecl

        reachDeclRel <- complete1 vReachDecl
        reachModRel <- complete1 vReachMod
        wholeModRel <- complete1 vWholeMod

        -- 4. Stratum 1: externally demanded live declarations.
        extBuf <- STArray.new
        let rootArr = rel1Rows rRootDecl
        ST.for 0 (Array.length rootArr) \i -> void (STArray.push (atInt rootArr i) extBuf)
        join1_2To1 (rel1Rows reachDeclRel) rCrossRef 1 extBuf
        join1_2To1 (rel1Rows reachModRel) rModHelperRef 1 extBuf
        join1_2To1 (rel1Rows wholeModRel) rModDecls 1 extBuf
        extDemRel <- rel1FromST extBuf

        -- 5. Stratum 2: live single-caller multiplicity (non-root, non-whole, non-self-rec).
        totalDecls <- STRef.read declCountRef
        declMods <- STArray.unsafeFreeze declModBuf
        declNames <- STArray.unsafeFreeze declNameBuf

        -- Count how many distinct live callers reference each declaration (and mark roots/helpers/whole).
        callerCounts <- STArray.unsafeThaw (Array.replicate totalDecls 0)
        selfRecFlags <- STArray.unsafeThaw (Array.replicate totalDecls 0)
        let
          bumpDecl dId delta =
            when (dId >= 0 && dId < totalDecls) do
              cur <- unsafePartial (STArrayP.peek dId callerCounts)
              void (STArray.poke dId (cur + delta) callerCounts)
          markPinned dId = bumpDecl dId 2

        -- Roots, modHelperRefs, and whole-module decls are externally pinned (>= 2).
        ST.for 0 (Array.length rootArr) \i -> markPinned (atInt rootArr i)
        pinnedHelperBuf <- STArray.new
        join1_2To1 (rel1Rows reachModRel) rModHelperRef 1 pinnedHelperBuf
        pinnedWholeBuf <- STArray.new
        join1_2To1 (rel1Rows wholeModRel) rModDecls 1 pinnedWholeBuf
        pinnedHelpers <- STArray.unsafeFreeze pinnedHelperBuf
        pinnedWhole <- STArray.unsafeFreeze pinnedWholeBuf
        ST.for 0 (Array.length pinnedHelpers) \i -> markPinned (atInt pinnedHelpers i)
        ST.for 0 (Array.length pinnedWhole) \i -> markPinned (atInt pinnedWhole i)

        -- Mark live caller -> callee edges (each pair in rDeclRef is deduplicated).
        let liveDeclSet = Set.fromFoldable (rel1Rows reachDeclRel)
        let Rel2 refC0 refC1 = rDeclRef
        ST.for 0 (Array.length refC0) \i -> do
          let caller = atInt refC0 i
          let callee = atInt refC1 i
          when (Set.member caller liveDeclSet) do
            if caller == callee then
              when (callee >= 0 && callee < totalDecls) (void (STArray.poke callee 1 selfRecFlags))
            else
              bumpDecl callee 1

        frozenCounts <- STArray.unsafeFreeze callerCounts
        frozenSelfRec <- STArray.unsafeFreeze selfRecFlags
        singleBuf <- STArray.new
        let liveIds = rel1Rows reachDeclRel
        ST.for 0 (Array.length liveIds) \i -> do
          let dId = atInt liveIds i
          when (dId >= 0 && dId < totalDecls) do
            when (atInt frozenCounts dId == 1 && atInt frozenSelfRec dId == 0) do
              void (STArray.push dId singleBuf)
        singleArr <- STArray.unsafeFreeze singleBuf

        let
          decodeIds ids =
            let
              addOne acc dId =
                let
                  mid = atInt declMods dId
                  nm = atStr declNames dId
                in
                  if mid < 0 || mid >= numMods then acc
                  else
                    let mName = atStr modNameArr mid
                    in Map.alter (\prev -> Just (Set.insert nm (fromMaybe Set.empty prev))) mName acc
            in foldl addOne Map.empty ids

          wholeModSet =
            foldl (\acc mid ->
              if mid < 0 || mid >= numMods then acc
              else Set.insert (atStr modNameArr mid) acc
            ) Set.empty (rel1Rows wholeModRel)

          liveDecls = rel1Size reachDeclRel
          liveExtDemanded = rel1Size extDemRel

        pure
          { enabled: true
          , reachableDeclsByMod: decodeIds liveIds
          , extDemandedByMod: decodeIds (rel1Rows extDemRel)
          , wholeReachableMods: wholeModSet
          , singleCallerDeclsByMod: decodeIds singleArr
          , stats:
              { totalDecls
              , liveDecls
              , deadDecls: max 0 (totalDecls - liveDecls)
              , liveExtDemanded
              , wholeMods: Set.size wholeModSet
              , liveSingleCallerDecls: Array.length singleArr
              }
          }
