-- | Topology and loading metrics of one solved network.
module Grid.Metrics
  ( topology
  , loading
  , metrics
  ) where

import Prelude

import Data.Array (filter, index, length, sort)
import Data.Foldable (maximum, sum)
import Data.Int (toNumber)
import Data.Maybe (fromMaybe)
import Grid.Api (LoadingMetrics, NetworkMetrics, TopologyMetrics)
import Grid.Graph (adjacencyFrom, components, degrees, diameter)
import Grid.Types (NetworkState, carryingFlow, inServiceEdges)

-- | `branchCount` counts closed branches: the same edge set the degree,
-- | diameter and components are taken over.
topology :: NetworkState -> TopologyMetrics
topology network =
  { busCount: length busIds
  , branchCount: length edges
  , generatorCount: length (filter _.inService network.generators)
  , averageDegree: mean (map toNumber ds)
  , maxDegree: fromMaybe 0 (maximum ds)
  , diameter: diameter adjacency busIds
  , componentCount: comps
  , isConnected: comps <= 1
  }
  where
  busIds = map _.id network.buses
  edges = inServiceEdges network.branches
  adjacency = adjacencyFrom busIds edges
  ds = degrees adjacency
  comps = length (components adjacency busIds)

loading :: NetworkState -> LoadingMetrics
loading network =
  { maxLoadingPercent: fromMaybe 0.0 (maximum loadings)
  , meanLoadingPercent: mean loadings
  , medianLoadingPercent: median loadings
  , overloadedCount: length (filter (_ > 100.0) loadings)
  , totalLoadMw: network.totalLoadMw
  , totalGenMw: network.totalGenMw
  , totalLossMw: network.totalLossMw
  , lossPercent:
      if network.totalGenMw > 0.0 then network.totalLossMw / network.totalGenMw * 100.0
      else 0.0
  }
  where
  loadings = map _.loadingPercent (carryingFlow network.branches)

metrics :: NetworkState -> NetworkMetrics
metrics network =
  { caseName: network.name
  , topology: topology network
  , loading: loading network
  }

mean :: Array Number -> Number
mean xs = case length xs of
  0 -> 0.0
  n -> sum xs / toNumber n

-- | Mean of the two middle values on an even count, so the figure is stable
-- | rather than biased low.
median :: Array Number -> Number
median xs = case length xs of
  0 -> 0.0
  n ->
    let
      sorted = sort xs
      mid = n / 2
    in
      if n `mod` 2 == 1 then at sorted mid
      else (at sorted (mid - 1) + at sorted mid) / 2.0
  where
  at arr i = fromMaybe 0.0 (index arr i)
