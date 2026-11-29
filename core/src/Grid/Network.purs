-- | The network after a solve: the case's elements joined with the solver's
-- | results, into the record the page draws and the metrics read.
-- |
-- | The decisions here used to be in the solver's foreign file: what kind of
-- | bus each bus is, what a branch's rating is in MVA, which elements count
-- | as energised, what stands in for a result that does not exist, and the
-- | three totals.
module Grid.Network
  ( networkState
  , busTypeOf
  , lineRatingMva
  , transformerRatingMva
  , resultAt
  , loadAtBuses
  ) where

import Prelude

import Data.Array (any, filter, index, mapWithIndex)
import Data.Array as Array
import Data.Foldable (sum)
import Data.Maybe (Maybe(..), fromMaybe, isJust, maybe)
import Data.Newtype (unwrap)
import Data.Number (pi, sqrt)
import Grid.Solver (BranchFlow, CaseData, LineData, SolveResult, SolveSpec, TransformerData, branchIdOf)
import Grid.Types (BranchKind(..), BusId, BusType(..), GeneratorId(..), LoadFactor, NetworkState)

-- | Element `i` of a result array. An array shorter than the case (the
-- | solve did not converge) has no result for anything.
resultAt :: forall a. Array (Maybe a) -> Int -> Maybe a
resultAt results i = join (index results i)

-- | Slack where an external grid stands, a generator bus where a generator
-- | does, a load bus otherwise.
busTypeOf :: CaseData -> BusId -> BusType
busTypeOf caseData bus
  | any (\g -> g.bus == bus) caseData.externalGrids = Slack
  | any (\g -> g.bus == bus) caseData.generators = GeneratorBus
  | otherwise = LoadBus

-- | A line's thermal rating in MVA: its current rating at the nominal
-- | voltage of its from-bus, times root three. Zero where the case gives
-- | none.
lineRatingMva :: CaseData -> LineData -> Number
lineRatingMva caseData line = case line.maxCurrentKa of
  Just ka | ka > 0.0 -> ka * nominalKv * sqrt 3.0
  _ -> 0.0
  where
  nominalKv = maybe 0.0 _.nominalKv (Array.find (\b -> b.index == line.fromBus) caseData.buses)

-- | A transformer's rating is its rated power. Zero where the case gives
-- | none.
transformerRatingMva :: TransformerData -> Number
transformerRatingMva transformer = case transformer.ratedMva of
  Just mva | mva > 0.0 -> mva
  _ -> 0.0

-- | The load set at each of these buses, in service, summed.
loadAtBuses :: SolveSpec -> Array BusId -> Number
loadAtBuses spec buses =
  sum (map _.pMw (filter (\l -> l.inService && Array.elem l.bus buses) spec.loads))

networkState :: CaseData -> LoadFactor -> SolveSpec -> SolveResult -> NetworkState
networkState caseData loadFactor spec result =
  { converged: result.converged
  , name: caseData.name
  , loadFactor
  , baseMva: caseData.baseMva
  , buses: mapWithIndex bus caseData.buses
  , branches: lines <> transformers
  , generators: generators <> externalGrids
  , totalLoadMw: sum (map (fromMaybe 0.0) result.loads)
  , totalGenMw: sum (map (maybe 0.0 _.pMw) result.generators)
      + sum (map (maybe 0.0 _.pMw) result.externalGrids)
  , totalLossMw: sum (map (maybe 0.0 _.lossMw) (result.lines <> result.transformers))
  }
  where
  bus i described =
    let
      solved = resultAt result.buses i
      busType = busTypeOf caseData described.index
      atBus = filter (\l -> l.inService && l.bus == described.index) spec.loads
    in
      { id: described.index
      , name: fromMaybe ("Bus " <> show (unwrap described.index)) described.name
      , busType
      , voltagePu: maybe 1.0 _.voltagePu solved
      , angleRad: maybe 0.0 (\r -> r.angleDegrees * pi / 180.0) solved
      , loadMw: sum (map _.pMw atBus)
      , loadMvar: sum (map _.qMvar atBus)
      , hasGenerator: busType /= LoadBus
      , energised: isJust solved
      }

  out element = Array.elem element spec.branchesOut

  lines = mapWithIndex
    ( \i line ->
        branch { kind: Line, index: line.index } line.fromBus line.toBus
          (lineRatingMva caseData line)
          line.inService
          (resultAt result.lines i)
    )
    caseData.lines

  transformers = mapWithIndex
    ( \i transformer ->
        branch { kind: Transformer, index: transformer.index } transformer.hvBus transformer.lvBus
          (transformerRatingMva transformer)
          transformer.inService
          (resultAt result.transformers i)
    )
    caseData.transformers

  branch element fromBus toBus ratingMva caseInService (flow :: Maybe BranchFlow) =
    let
      inService = caseInService && not (out element)
      energised = inService && isJust flow
      value f = if energised then maybe 0.0 f flow else 0.0
    in
      { id: branchIdOf element
      , kind: element.kind
      , fromBus
      , toBus
      , loadingPercent: value _.loadingPercent
      , ratingMva
      , inService
      , energised
      , pFromMw: value _.pFromMw
      , qFromMvar: value _.qFromMvar
      }

  generators = mapWithIndex
    ( \i generator ->
        let
          solved = resultAt result.generators i
          setPoint = _.pMw <$> Array.find (\s -> s.index == generator.index) spec.generators
        in
          { id: GeneratorId generator.index
          , bus: generator.bus
          , isSlack: false
          , setPointMw: setPoint
          , pMw: maybe 0.0 _.pMw solved
          , qMvar: maybe 0.0 _.qMvar solved
          , minPMw: generator.minPMw
          , maxPMw: generator.maxPMw
          , inService: generator.inService
          }
    )
    caseData.generators

  externalGrids = mapWithIndex
    ( \i grid ->
        let
          solved = resultAt result.externalGrids i
        in
          { id: GeneratorId (1000 + grid.index)
          , bus: grid.bus
          , isSlack: true
          , setPointMw: Nothing
          , pMw: maybe 0.0 _.pMw solved
          , qMvar: maybe 0.0 _.qMvar solved
          , minPMw: Nothing
          , maxPMw: Nothing
          , inService: grid.inService
          }
    )
    caseData.externalGrids
