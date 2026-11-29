-- | Cascading failure: trip what is overloaded, re-solve, repeat.
-- |
-- | A threshold rule, kept as it was until phase 2 replaces it with
-- | protection devices: every branch over its rating trips at once, an
-- | island with no slack is shed whole, and there is no time in it. Each
-- | round re-solves from scratch with the accumulated outage set, which
-- | keeps every step reproducible on its own.
module Grid.Cascade
  ( CascadeConfig
  , defaultConfig
  , simulate
  ) where

import Prelude

import Data.Array (elem, filter, length, mapMaybe, nub, snoc)
import Data.Array as Array
import Grid.Api (CascadeReport, CascadeStep)
import Grid.Dispatch (operatingPoint, withBranchesOut, withBusesShed)
import Grid.Graph (adjacencyFrom, islandedBuses)
import Grid.Network (loadAtBuses, networkState)
import Grid.Solver (BranchElement, CaseData, Solver, SolveSpec, branchElements, branchIdOf)
import Grid.Types (BranchId, BusId, BusType(..), LoadFactor, NetworkState, carryingFlow, inServiceEdges)

type CascadeConfig =
  { loadingThresholdPercent :: Number
  , maxRounds :: Int
  }

-- | Trip at the thermal rating, and stop after ten rounds: enough for any
-- | cascade on a thirty-bus network to either settle or take the grid down.
defaultConfig :: CascadeConfig
defaultConfig =
  { loadingThresholdPercent: 100.0
  , maxRounds: 10
  }

type Progress =
  { out :: Array BranchId
  , shedBuses :: Array BusId
  , steps :: Array CascadeStep
  , lost :: Number
  , network :: NetworkState
  }

-- | Seed the network with an initial outage set and let it propagate.
-- |
-- | A round trips every branch carrying flow over the threshold, then sheds
-- | the load on any bus the trips have cut off from a slack bus. It stops
-- | when a round changes nothing, the solve stops converging, or `maxRounds`
-- | is hit. The ids must be branches of the case (`Grid.Request.failuresIn`).
simulate
  :: forall m
   . Monad m
  => Solver m
  -> CascadeConfig
  -> CaseData
  -> LoadFactor
  -> Array BranchId
  -> m CascadeReport
simulate solver config caseData loadFactor initial = do
  let
    base = operatingPoint caseData loadFactor
    seeds = nub initial
  first <- solveAt base seeds []
  result <- go base 0 { out: seeds, shedBuses: [], steps: [], lost: 0.0, network: first }
  pure
    { caseName: caseData.name
    , loadFactor
    , converged: result.network.converged
    , initialFailures: seeds
    , steps: result.steps
    , totalLoadLostMw: result.lost
    , totalLinesLost: length result.out - length seeds
    , cascadeDepth: length result.steps
    , finalNetwork: result.network
    }
  where
  elements = branchElements caseData

  elementsOf :: Array BranchId -> Array BranchElement
  elementsOf ids = mapMaybe (\i -> Array.find (\e -> branchIdOf e == i) elements) ids

  solveAt :: SolveSpec -> Array BranchId -> Array BusId -> m NetworkState
  solveAt base out shed = do
    let spec = withBusesShed shed (withBranchesOut (elementsOf out) base)
    result <- solver.solve spec
    pure (networkState caseData loadFactor spec result)

  go :: SolveSpec -> Int -> Progress -> m Progress
  go base round progress
    | round >= config.maxRounds = pure progress
    | not progress.network.converged = pure progress
    | otherwise = do
        let
          overloaded = overloadedIds config progress.network
          tripped = filter (\i -> not (elem i progress.out)) overloaded
          islanded = filter (\b -> not (elem b progress.shedBuses))
            (islandsAfter progress.network (progress.out <> tripped))
          shed = loadAtBuses base islanded
        if length tripped == 0 && length islanded == 0 then pure progress
        else do
          let
            out = progress.out <> tripped
            shedBuses = progress.shedBuses <> islanded
            lost = progress.lost + shed
            step =
              { round
              , overloadedLines: overloaded
              , trippedLines: tripped
              , islandedBuses: islanded
              , loadShedMw: shed
              , cumulativeLoadLostMw: lost
              }
          network <- solveAt base out shedBuses
          go base (round + 1) { out, shedBuses, steps: snoc progress.steps step, lost, network }

-- | Branches carrying a defined flow that is past the trip threshold.
-- |
-- | The `energised` half of that (via `carryingFlow`) is load-bearing, and
-- | its absence was a real and visible bug: inside an island the solver has
-- | no flow, and when that crossed as NaN, `nan > 100.0` came out `true`
-- | through `Ord Number`. Every de-energised branch looked overloaded and
-- | was tripped, turning a three-branch outage into a seven-branch one.
overloadedIds :: CascadeConfig -> NetworkState -> Array BranchId
overloadedIds config network =
  map _.id (filter (\b -> b.loadingPercent > config.loadingThresholdPercent) (carryingFlow network.branches))

-- | Buses left with no path to a slack bus once `out` is open.
islandsAfter :: NetworkState -> Array BranchId -> Array BusId
islandsAfter network out =
  islandedBuses adjacency slackBuses busIds
  where
  busIds = map _.id network.buses
  surviving = filter (\b -> not (elem b.id out)) network.branches
  adjacency = adjacencyFrom busIds (inServiceEdges surviving)
  slackBuses = map _.id (filter (\b -> b.busType == Slack) network.buses)
