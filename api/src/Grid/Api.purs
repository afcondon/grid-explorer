-- | The HTTP contract of the Grid Explorer: where each question is asked, and
-- | the type of each answer.
-- |
-- | Both columns compile this module. `columns/python` builds its responses at
-- | these types and `columns/web` decodes at them, so the two cannot drift
-- | apart without one of them failing to build.
-- |
-- | What this does not yet give: a single codec *value*. The Python column
-- | writes a record as the JSON object with the same field names (records are
-- | dicts there), and the web column derives its decoder from the same record
-- | type. The shape is stated once; the two writers of it are not yet one
-- | function. That needs `Data.Argonaut.Core` on Pythia.
module Grid.Api
  ( Envelope
  , ok
  , Failure
  , failure
  , networkPath
  , contingencyPath
  , metricsPath
  , simulatePath
  , loadFactorParam
  , NetworkResponse
  , ContingencyResponse
  , MetricsResponse
  , SimulateResponse
  , SimulateRequest
  , ContingencyCase
  , ContingencyReport
  , CascadeStep
  , CascadeReport
  , TopologyMetrics
  , LoadingMetrics
  , NetworkMetrics
  ) where

import Grid.Types (SolveOutcome)

-- | Every answer is wrapped the same way.
type Envelope a =
  { success :: Boolean
  , data :: a
  , error :: String
  }

ok :: forall a. a -> Envelope a
ok a = { success: true, data: a, error: "" }

-- | A refusal or a fault. It has no `data`: read `success` first.
type Failure =
  { success :: Boolean
  , error :: String
  }

failure :: String -> Failure
failure why = { success: false, error: why }

networkPath :: String
networkPath = "/api/network"

contingencyPath :: String
contingencyPath = "/api/contingency"

metricsPath :: String
metricsPath = "/api/metrics"

simulatePath :: String
simulatePath = "/api/simulate"

-- | The query parameter (and request-body field) carrying the load factor.
loadFactorParam :: String
loadFactorParam = "loadFactor"

type NetworkResponse = Envelope SolveOutcome
type ContingencyResponse = Envelope ContingencyReport
type MetricsResponse = Envelope NetworkMetrics
type SimulateResponse = Envelope CascadeReport

-- | Body of `POST /api/simulate`.
type SimulateRequest =
  { initialFailures :: Array Int
  , loadFactor :: Number
  }

-- | One outage and what it does to the network. `severity` is the wire form
-- | of `Grid.Types.Severity` (`severityLabel`).
type ContingencyCase =
  { lineId :: Int
  , isTransformer :: Boolean
  , converged :: Boolean
  , maxLoading :: Number
  , worstOverloadLine :: Int
  , minVoltage :: Number
  , worstVoltageBus :: Int
  , severity :: String
  }

type ContingencyReport =
  { caseName :: String
  , loadFactor :: Number
  , totalBranches :: Int
  , criticalCount :: Int
  , warningCount :: Int
  , safeCount :: Int
  , cases :: Array ContingencyCase
  }

-- | One round of a cascade: what was over its rating, what tripped, which
-- | buses lost their last path to a source, and the load that went with them.
type CascadeStep =
  { round :: Int
  , overloadedLines :: Array Int
  , trippedLines :: Array Int
  , islandedBuses :: Array Int
  , loadShedMw :: Number
  , cumulativeLoadLostMw :: Number
  }

type CascadeReport =
  { caseName :: String
  , loadFactor :: Number
  , converged :: Boolean
  , initialFailures :: Array Int
  , steps :: Array CascadeStep
  , totalLoadLostMw :: Number
  , totalLinesLost :: Int
  , cascadeDepth :: Int
  , finalNetwork :: SolveOutcome
  }

type TopologyMetrics =
  { busCount :: Int
  , branchCount :: Int
  , generatorCount :: Int
  , averageDegree :: Number
  , maxDegree :: Int
  , diameter :: Int
  , componentCount :: Int
  , isConnected :: Boolean
  }

type LoadingMetrics =
  { maxLoadingPercent :: Number
  , meanLoadingPercent :: Number
  , medianLoadingPercent :: Number
  , overloadedCount :: Int
  , totalLoadMw :: Number
  , totalGenMw :: Number
  , totalLossMw :: Number
  , lossPercent :: Number
  }

type NetworkMetrics =
  { caseName :: String
  , topology :: TopologyMetrics
  , loading :: LoadingMetrics
  }
