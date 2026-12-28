-- | Banc d'essai portable (compile à l'identique vers JS, Go `gopurs` et Rust `purust`).
-- | Découpe le fichier `.facts` en lignes courtes (`split "\n"`) pour garantir un accès
-- | O(1) en JS, Go (`gopurs`) et Rust (`purust`), remplit directement les colonnes SoA
-- | `STArray r Int`, puis chronomètre `analyzeCompiler` et affiche l'empreinte ORACLE.
module Bench.Main where

import Prelude

import Control.Monad.ST (ST)
import Control.Monad.ST as ST
import Data.Array as Array
import Data.Array.ST (STArray)
import Data.Array.ST as STArray
import Data.Char (toCharCode)
import Data.DateTime.Instant (unInstant)
import Data.Int (round)
import Data.Maybe (Maybe(..))
import Data.String (Pattern(..))
import Data.String.CodeUnits as SCU
import Data.String.Common as SCommon
import Data.Time.Duration (Milliseconds(..))
import Effect (Effect)
import Effect.Console (log)
import Effect.Now as Now
import Node.Encoding (Encoding(..))
import Node.FS.Sync as FS
import Node.Process as Process
import Partial.Unsafe (unsafePartial)
import Purlog.Compiler (CompilerEdb, analyzeCompiler, defaultConfig)
import Purlog.Relation (rel1FromST, rel1Size, rel2FromST, rel2Size, rel3FromST, rel3Size)

nowMs :: Effect Number
nowMs = do
  inst <- Now.now
  let Milliseconds ms = unInstant inst
  pure ms

atStr :: Array String -> Int -> String
atStr arr i = unsafePartial (Array.unsafeIndex arr i)

type ParsedFacts =
  { modCount :: Int
  , declCount :: Int
  , symCount :: Int
  , factCount :: Int
  , edb :: CompilerEdb
  }

type Builders r =
  { bDecl :: STArray r Int
  , bExported :: STArray r Int
  , bForeignFn :: STArray r Int
  , bEntry :: STArray r Int
  , bImpureRoot :: STArray r Int
  , bEscapeRoot :: STArray r Int
  , bConsumeRoot :: STArray r Int
  , bUnknownTarget :: STArray r Int
  , bIsIdentityFn :: STArray r Int
  , bAdtDef :: STArray r Int
  , bThreadBoundary :: STArray r Int
  , bFnModule0 :: STArray r Int
  , bFnModule1 :: STArray r Int
  , bDirectCall0 :: STArray r Int
  , bDirectCall1 :: STArray r Int
  , bIndirectCall0 :: STArray r Int
  , bIndirectCall1 :: STArray r Int
  , bSiteInFn0 :: STArray r Int
  , bSiteInFn1 :: STArray r Int
  , bMakesClosure0 :: STArray r Int
  , bMakesClosure1 :: STArray r Int
  , bAssign0 :: STArray r Int
  , bAssign1 :: STArray r Int
  , bReturnVar0 :: STArray r Int
  , bReturnVar1 :: STArray r Int
  , bDirectCallRes0 :: STArray r Int
  , bDirectCallRes1 :: STArray r Int
  , bIndirectCallRes0 :: STArray r Int
  , bIndirectCallRes1 :: STArray r Int
  , bEscapesInto0 :: STArray r Int
  , bEscapesInto1 :: STArray r Int
  , bCaptures0 :: STArray r Int
  , bCaptures1 :: STArray r Int
  , bForeignCbArg0 :: STArray r Int
  , bForeignCbArg1 :: STArray r Int
  , bAdtContainsAdt0 :: STArray r Int
  , bAdtContainsAdt1 :: STArray r Int
  , bEmittedComp0 :: STArray r Int
  , bEmittedComp1 :: STArray r Int
  , bFormalParam0 :: STArray r Int
  , bFormalParam1 :: STArray r Int
  , bFormalParam2 :: STArray r Int
  , bDirectPassArg0 :: STArray r Int
  , bDirectPassArg1 :: STArray r Int
  , bDirectPassArg2 :: STArray r Int
  , bCallerPassArg0 :: STArray r Int
  , bCallerPassArg1 :: STArray r Int
  , bCallerPassArg2 :: STArray r Int
  , bPassArg0 :: STArray r Int
  , bPassArg1 :: STArray r Int
  , bPassArg2 :: STArray r Int
  , bStoreField0 :: STArray r Int
  , bStoreField1 :: STArray r Int
  , bStoreField2 :: STArray r Int
  , bLoadField0 :: STArray r Int
  , bLoadField1 :: STArray r Int
  , bLoadField2 :: STArray r Int
  , bCallNeedsAbi0 :: STArray r Int
  , bCallNeedsAbi1 :: STArray r Int
  , bCallNeedsAbi2 :: STArray r Int
  }

charCodeAtLine :: String -> Int -> Int
charCodeAtLine line i = case SCU.charAt i line of
  Just c -> toCharCode c
  Nothing -> -1

skipSpacesLine :: String -> Int -> Int -> Int
skipSpacesLine line len i
  | i >= len = i
  | otherwise =
      let c = charCodeAtLine line i
      in if c == 32 || c == 13 then skipSpacesLine line len (i + 1) else i

readIntLine :: String -> Int -> Int -> { val :: Int, next :: Int }
readIntLine line len start = go (skipSpacesLine line len start) 0
  where
  go i acc
    | i >= len = { val: acc, next: i }
    | otherwise =
        let c = charCodeAtLine line i
        in if c >= 48 && c <= 57 then
             go (i + 1) (acc * 10 + (c - 48))
           else
             { val: acc, next: i }

push1 :: forall r. Int -> STArray r Int -> ST r Unit
push1 x a = void (STArray.push x a)

push2 :: forall r. Int -> Int -> STArray r Int -> STArray r Int -> ST r Unit
push2 x0 x1 a0 a1 = do
  _ <- STArray.push x0 a0
  void (STArray.push x1 a1)

push3 :: forall r. Int -> Int -> Int -> STArray r Int -> STArray r Int -> STArray r Int -> ST r Unit
push3 x0 x1 x2 a0 a1 a2 = do
  _ <- STArray.push x0 a0
  _ <- STArray.push x1 a1
  void (STArray.push x2 a2)

parseFactLine :: forall r. Builders r -> String -> ST r Unit
parseFactLine b line = do
  let len = SCU.length line
  when (len > 0) do
    let rTag = readIntLine line len 0
    let tag = rTag.val
    if tag <= 10 then do
      let r0 = readIntLine line len rTag.next
      case tag of
        0 -> push1 r0.val b.bDecl
        1 -> push1 r0.val b.bExported
        2 -> push1 r0.val b.bForeignFn
        3 -> push1 r0.val b.bEntry
        4 -> push1 r0.val b.bImpureRoot
        5 -> push1 r0.val b.bEscapeRoot
        6 -> push1 r0.val b.bConsumeRoot
        7 -> push1 r0.val b.bUnknownTarget
        8 -> push1 r0.val b.bIsIdentityFn
        9 -> push1 r0.val b.bAdtDef
        10 -> push1 r0.val b.bThreadBoundary
        _ -> pure unit
    else if tag <= 24 then do
      let r0 = readIntLine line len rTag.next
      let r1 = readIntLine line len r0.next
      let x0 = r0.val
      let x1 = r1.val
      case tag of
        11 -> push2 x0 x1 b.bFnModule0 b.bFnModule1
        12 -> push2 x0 x1 b.bDirectCall0 b.bDirectCall1
        13 -> push2 x0 x1 b.bIndirectCall0 b.bIndirectCall1
        14 -> push2 x0 x1 b.bSiteInFn0 b.bSiteInFn1
        15 -> push2 x0 x1 b.bMakesClosure0 b.bMakesClosure1
        16 -> push2 x0 x1 b.bAssign0 b.bAssign1
        17 -> push2 x0 x1 b.bReturnVar0 b.bReturnVar1
        18 -> push2 x0 x1 b.bDirectCallRes0 b.bDirectCallRes1
        19 -> push2 x0 x1 b.bIndirectCallRes0 b.bIndirectCallRes1
        20 -> push2 x0 x1 b.bEscapesInto0 b.bEscapesInto1
        21 -> push2 x0 x1 b.bCaptures0 b.bCaptures1
        22 -> push2 x0 x1 b.bForeignCbArg0 b.bForeignCbArg1
        23 -> push2 x0 x1 b.bAdtContainsAdt0 b.bAdtContainsAdt1
        24 -> push2 x0 x1 b.bEmittedComp0 b.bEmittedComp1
        _ -> pure unit
    else do
      let r0 = readIntLine line len rTag.next
      let r1 = readIntLine line len r0.next
      let r2 = readIntLine line len r1.next
      let x0 = r0.val
      let x1 = r1.val
      let x2 = r2.val
      case tag of
        25 -> push3 x0 x1 x2 b.bFormalParam0 b.bFormalParam1 b.bFormalParam2
        26 -> push3 x0 x1 x2 b.bDirectPassArg0 b.bDirectPassArg1 b.bDirectPassArg2
        27 -> push3 x0 x1 x2 b.bCallerPassArg0 b.bCallerPassArg1 b.bCallerPassArg2
        28 -> push3 x0 x1 x2 b.bPassArg0 b.bPassArg1 b.bPassArg2
        29 -> push3 x0 x1 x2 b.bStoreField0 b.bStoreField1 b.bStoreField2
        30 -> push3 x0 x1 x2 b.bLoadField0 b.bLoadField1 b.bLoadField2
        31 -> push3 x0 x1 x2 b.bCallNeedsAbi0 b.bCallNeedsAbi1 b.bCallNeedsAbi2
        _ -> pure unit

parseFactsText :: String -> ParsedFacts
parseFactsText content = ST.run do
  let linesArr = SCommon.split (Pattern "\n") content
  let numLines = Array.length linesArr
  let hdr = if numLines > 0 then atStr linesArr 0 else ""
  let hdrLen = SCU.length hdr
  let h0 = readIntLine hdr hdrLen 0
  let h1 = readIntLine hdr hdrLen h0.next
  let h2 = readIntLine hdr hdrLen h1.next
  let h3 = readIntLine hdr hdrLen h2.next

  bDecl <- STArray.new
  bExported <- STArray.new
  bForeignFn <- STArray.new
  bEntry <- STArray.new
  bImpureRoot <- STArray.new
  bEscapeRoot <- STArray.new
  bConsumeRoot <- STArray.new
  bUnknownTarget <- STArray.new
  bIsIdentityFn <- STArray.new
  bAdtDef <- STArray.new
  bThreadBoundary <- STArray.new
  bFnModule0 <- STArray.new
  bFnModule1 <- STArray.new
  bDirectCall0 <- STArray.new
  bDirectCall1 <- STArray.new
  bIndirectCall0 <- STArray.new
  bIndirectCall1 <- STArray.new
  bSiteInFn0 <- STArray.new
  bSiteInFn1 <- STArray.new
  bMakesClosure0 <- STArray.new
  bMakesClosure1 <- STArray.new
  bAssign0 <- STArray.new
  bAssign1 <- STArray.new
  bReturnVar0 <- STArray.new
  bReturnVar1 <- STArray.new
  bDirectCallRes0 <- STArray.new
  bDirectCallRes1 <- STArray.new
  bIndirectCallRes0 <- STArray.new
  bIndirectCallRes1 <- STArray.new
  bEscapesInto0 <- STArray.new
  bEscapesInto1 <- STArray.new
  bCaptures0 <- STArray.new
  bCaptures1 <- STArray.new
  bForeignCbArg0 <- STArray.new
  bForeignCbArg1 <- STArray.new
  bAdtContainsAdt0 <- STArray.new
  bAdtContainsAdt1 <- STArray.new
  bEmittedComp0 <- STArray.new
  bEmittedComp1 <- STArray.new
  bFormalParam0 <- STArray.new
  bFormalParam1 <- STArray.new
  bFormalParam2 <- STArray.new
  bDirectPassArg0 <- STArray.new
  bDirectPassArg1 <- STArray.new
  bDirectPassArg2 <- STArray.new
  bCallerPassArg0 <- STArray.new
  bCallerPassArg1 <- STArray.new
  bCallerPassArg2 <- STArray.new
  bPassArg0 <- STArray.new
  bPassArg1 <- STArray.new
  bPassArg2 <- STArray.new
  bStoreField0 <- STArray.new
  bStoreField1 <- STArray.new
  bStoreField2 <- STArray.new
  bLoadField0 <- STArray.new
  bLoadField1 <- STArray.new
  bLoadField2 <- STArray.new
  bCallNeedsAbi0 <- STArray.new
  bCallNeedsAbi1 <- STArray.new
  bCallNeedsAbi2 <- STArray.new

  let
    b =
      { bDecl, bExported, bForeignFn, bEntry, bImpureRoot, bEscapeRoot, bConsumeRoot
      , bUnknownTarget, bIsIdentityFn, bAdtDef, bThreadBoundary
      , bFnModule0, bFnModule1, bDirectCall0, bDirectCall1, bIndirectCall0, bIndirectCall1
      , bSiteInFn0, bSiteInFn1, bMakesClosure0, bMakesClosure1, bAssign0, bAssign1
      , bReturnVar0, bReturnVar1, bDirectCallRes0, bDirectCallRes1
      , bIndirectCallRes0, bIndirectCallRes1, bEscapesInto0, bEscapesInto1
      , bCaptures0, bCaptures1, bForeignCbArg0, bForeignCbArg1
      , bAdtContainsAdt0, bAdtContainsAdt1, bEmittedComp0, bEmittedComp1
      , bFormalParam0, bFormalParam1, bFormalParam2
      , bDirectPassArg0, bDirectPassArg1, bDirectPassArg2
      , bCallerPassArg0, bCallerPassArg1, bCallerPassArg2
      , bPassArg0, bPassArg1, bPassArg2
      , bStoreField0, bStoreField1, bStoreField2
      , bLoadField0, bLoadField1, bLoadField2
      , bCallNeedsAbi0, bCallNeedsAbi1, bCallNeedsAbi2
      }

  ST.for 1 numLines \i ->
    parseFactLine b (atStr linesArr i)

  rDecl <- rel1FromST bDecl
  rExported <- rel1FromST bExported
  rForeignFn <- rel1FromST bForeignFn
  rEntry <- rel1FromST bEntry
  rImpureRoot <- rel1FromST bImpureRoot
  rEscapeRoot <- rel1FromST bEscapeRoot
  rConsumeRoot <- rel1FromST bConsumeRoot
  rUnknownTarget <- rel1FromST bUnknownTarget
  rIsIdentityFn <- rel1FromST bIsIdentityFn
  rAdtDef <- rel1FromST bAdtDef
  rThreadBoundary <- rel1FromST bThreadBoundary
  rFnModule <- rel2FromST bFnModule0 bFnModule1
  rDirectCall <- rel2FromST bDirectCall0 bDirectCall1
  rIndirectCall <- rel2FromST bIndirectCall0 bIndirectCall1
  rSiteInFn <- rel2FromST bSiteInFn0 bSiteInFn1
  rMakesClosure <- rel2FromST bMakesClosure0 bMakesClosure1
  rAssign <- rel2FromST bAssign0 bAssign1
  rReturnVar <- rel2FromST bReturnVar0 bReturnVar1
  rDirectCallRes <- rel2FromST bDirectCallRes0 bDirectCallRes1
  rIndirectCallRes <- rel2FromST bIndirectCallRes0 bIndirectCallRes1
  rEscapesInto <- rel2FromST bEscapesInto0 bEscapesInto1
  rCaptures <- rel2FromST bCaptures0 bCaptures1
  rForeignCbArg <- rel2FromST bForeignCbArg0 bForeignCbArg1
  rAdtContainsAdt <- rel2FromST bAdtContainsAdt0 bAdtContainsAdt1
  rEmittedComp <- rel2FromST bEmittedComp0 bEmittedComp1
  rFormalParam <- rel3FromST bFormalParam0 bFormalParam1 bFormalParam2
  rDirectPassArg <- rel3FromST bDirectPassArg0 bDirectPassArg1 bDirectPassArg2
  rCallerPassArg <- rel3FromST bCallerPassArg0 bCallerPassArg1 bCallerPassArg2
  rPassArg <- rel3FromST bPassArg0 bPassArg1 bPassArg2
  rStoreField <- rel3FromST bStoreField0 bStoreField1 bStoreField2
  rLoadField <- rel3FromST bLoadField0 bLoadField1 bLoadField2
  rCallNeedsAbi <- rel3FromST bCallNeedsAbi0 bCallNeedsAbi1 bCallNeedsAbi2

  pure
    { modCount: h0.val
    , declCount: h1.val
    , symCount: h2.val
    , factCount: h3.val
    , edb:
        { decl: rDecl
        , exported: rExported
        , foreignFn: rForeignFn
        , entry: rEntry
        , impureRoot: rImpureRoot
        , escapeRoot: rEscapeRoot
        , consumeRoot: rConsumeRoot
        , unknownTarget: rUnknownTarget
        , isIdentityFn: rIsIdentityFn
        , adtDef: rAdtDef
        , threadBoundaryAdt: rThreadBoundary
        , fnModule: rFnModule
        , directCall: rDirectCall
        , indirectCall: rIndirectCall
        , siteInFn: rSiteInFn
        , makesClosure: rMakesClosure
        , assign: rAssign
        , returnVar: rReturnVar
        , directCallRes: rDirectCallRes
        , indirectCallRes: rIndirectCallRes
        , escapesInto: rEscapesInto
        , captures: rCaptures
        , foreignCbArg: rForeignCbArg
        , adtContainsAdt: rAdtContainsAdt
        , emittedCompanion: rEmittedComp
        , formalParam: rFormalParam
        , directPassArg: rDirectPassArg
        , callerPassArg: rCallerPassArg
        , passArg: rPassArg
        , storeField: rStoreField
        , loadField: rLoadField
        , callNeedsAbi: rCallNeedsAbi
        }
    }

pct :: Int -> Int -> String
pct part total =
  if total == 0 then "0%"
  else show ((part * 100) / total) <> "%"

main :: Effect Unit
main = do
  args <- Process.argv
  case Array.last args of
    Nothing -> log "Usage: bench <file.facts>"
    Just factsPath -> do
      t0 <- nowMs
      text <- FS.readTextFile UTF8 factsPath
      t1 <- nowMs
      let parsed = parseFactsText text
      t2 <- nowMs
      let res = analyzeCompiler defaultConfig parsed.edb
      let
        totalDecls = rel1Size parsed.edb.decl
        totalExports = rel1Size parsed.edb.exported
        reachableCount = rel1Size res.reachable
        deadExports = rel1Size res.deadExport
        totalIndirect = rel2Size parsed.edb.indirectCall
        callTargets = rel2Size res.callTarget
        devirtMono = rel2Size res.devirtMono
        multiTarget = rel1Size res.multiTarget
        unknownSites = rel1Size res.unknownTarget
        wideVars = rel1Size res.wideFlow
        pureReachable = rel1Size res.pureReachable
        impureTotal = rel1Size res.impure
        totalParams = rel3Size parsed.edb.formalParam
        borrowParams = rel2Size res.canBorrowParam
        borrowClosures = rel2Size res.canBorrowClosureParam
        bottomUpComp = rel1Size res.bottomUpPubCompanion
        demandedComp = rel1Size res.externallyDemandedCompanion
        deadComp = rel1Size res.deadPubCompanion
      t3 <- nowMs

      log ("FACTS_FILE : " <> factsPath)
      log ("INPUT      : mods=" <> show parsed.modCount <> " decls=" <> show totalDecls <> " facts=" <> show parsed.factCount <> " syms=" <> show parsed.symCount)
      log ("TIMING_MS  : read=" <> show (round (t1 - t0)) <> " parse_sort=" <> show (round (t2 - t1)) <> " solve=" <> show (round (t3 - t2)))
      log ("ITERS      : s0=" <> show res.stats.stratum0Iters <> " s1=" <> show res.stats.stratum1Iters)
      log
        ( "ORACLE     : reach=" <> show reachableCount
            <> " deadExp=" <> show deadExports
            <> "/" <> show totalExports
            <> " ct=" <> show callTargets
            <> " devirt=" <> show devirtMono
            <> "/" <> show totalIndirect
            <> " multi=" <> show multiTarget
            <> " unk=" <> show unknownSites
            <> " wide=" <> show wideVars
            <> " pure=" <> show pureReachable
            <> " imp=" <> show impureTotal
            <> " borrow=" <> show borrowParams
            <> "/" <> show totalParams
            <> " clos=" <> show borrowClosures
            <> " pubComp=" <> show bottomUpComp
            <> " dem=" <> show demandedComp
            <> " deadComp=" <> show deadComp
            <> " (" <> pct deadComp bottomUpComp <> ")"
        )
