-- | Entry points for the checks, which call the generated Python directly
-- | rather than over HTTP: `native/compare.py` (the analysis against a
-- | second implementation in plain Python) and `check/record.py` (the
-- | transcript the JavaScript test replays).
-- |
-- | Each analysis is specialised to `Effect` and the pandapower solver, and
-- | each answer has an encoder to JSON text with its `Grid.Api` codec, so a
-- | caller in Python never reads a PureScript value.
module Check.Entry
  ( caseData
  , describe
  , solveSpecJson
  , sweepSpecJson
  , network
  , contingency
  , metrics
  , cascade
  , encodeNetwork
  , encodeContingency
  , encodeMetrics
  , encodeCascade
  , transcriptText
  ) where

import Prelude

import Data.Argonaut.Core (Json, stringify)
import Data.Array (find, mapMaybe)
import Data.Codec.Argonaut as CA
import Effect (Effect)
import Grid.Api (CascadeReport, ContingencyReport, NetworkMetrics, cascadeReportCodec, contingencyReportCodec, networkMetricsCodec)
import Grid.Cascade as Cascade
import Grid.Contingency as Contingency
import Grid.Metrics as Metrics
import Grid.Pandapower (solver)
import Grid.Scenarios (answers, demoCase)
import Grid.Scenarios as Scenarios
import Grid.Severity (defaultLimits)
import Grid.Dispatch (operatingPoint, withBranchesOut, withBusesShed)
import Grid.Solver (CaseData, branchElements, branchIdOf, solveSpecCodec, sweepSpecCodec)
import Grid.Transcript (recording, transcriptCodec)
import Grid.Types (BranchId(..), BusId(..), CaseName(..), LoadFactor(..), NetworkState, networkStateCodec)

-- | The demo case's elements.
caseData :: Effect CaseData
caseData = solver.describe demoCase

-- | Any case's elements.
describe :: String -> Effect CaseData
describe name = solver.describe (CaseName name)

-- | The solver's request for an operating point with branches out and
-- | buses shed, as the analysis would build it: what the independence
-- | checks hand the seam directly.
solveSpecJson :: CaseData -> Number -> Array Int -> Array Int -> Json
solveSpecJson described lf out shed =
  CA.encode solveSpecCodec
    ( withBusesShed (map BusId shed)
        (withBranchesOut (mapMaybe element out) (operatingPoint described (LoadFactor lf)))
    )
  where
  element i = find (\e -> branchIdOf e == BranchId i) (branchElements described)

-- | The N-1 sweep's request at a load factor.
sweepSpecJson :: CaseData -> Number -> Json
sweepSpecJson described lf =
  CA.encode sweepSpecCodec
    { base: operatingPoint described (LoadFactor lf), outages: Contingency.candidateOutages described }

network :: CaseData -> Number -> Effect NetworkState
network described lf = Scenarios.network solver described (LoadFactor lf)

contingency :: CaseData -> Number -> Effect ContingencyReport
contingency described lf = Contingency.analyse solver defaultLimits described (LoadFactor lf)

metrics :: CaseData -> Number -> Effect NetworkMetrics
metrics described lf = Metrics.metrics <$> network described lf

cascade :: CaseData -> Number -> Array Int -> Effect CascadeReport
cascade described lf initial =
  Cascade.simulate solver Cascade.defaultConfig described (LoadFactor lf) (map BranchId initial)

encodeNetwork :: NetworkState -> String
encodeNetwork = stringify <<< CA.encode networkStateCodec

encodeContingency :: ContingencyReport -> String
encodeContingency = stringify <<< CA.encode contingencyReportCodec

encodeMetrics :: NetworkMetrics -> String
encodeMetrics = stringify <<< CA.encode networkMetricsCodec

encodeCascade :: CascadeReport -> String
encodeCascade = stringify <<< CA.encode cascadeReportCodec

-- | The scenarios run against pandapower, with the solver's side written
-- | down: the transcript the JavaScript test replays (`columns/node`).
transcriptText :: Effect String
transcriptText = do
  recorder <- recording solver
  result <- answers recorder.solver
  calls <- recorder.calls
  pure (stringify (CA.encode transcriptCodec { calls, answers: result }))
