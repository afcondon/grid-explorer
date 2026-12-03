-- | Entry points for the timings (`bench/compare.jl`), which call the
-- | generated Julia directly rather than over HTTP, and for the workload
-- | Julia runs when it precompiles the column.
-- |
-- | Each analysis is specialised to `Effect` and the PowerModels solver, and
-- | each answer has an encoder to JSON text with its `Grid.Api` codec, so a
-- | caller in Julia never reads a PureScript value. The Python column's
-- | `Check.Entry`, cut down to what the timings use.
module Check.Entry
  ( solver
  , caseData
  , contingency
  , metrics
  , machines
  , protection
  , encodeContingency
  , encodeMetrics
  , encodeProtection
  , warmUp
  ) where

import Prelude

import Data.Argonaut.Core (stringify)
import Data.Codec.Argonaut as CA
import Data.Either (Either(..))
import Data.String (joinWith)
import Data.String as String
import Effect (Effect)
import Effect.Exception (throw)
import Grid.Api (overcurrentRelay, underVoltageShedding, ContingencyReport, NetworkMetrics, ProtectionReport, contingencyReportCodec, networkMetricsCodec, protectionReportCodec)
import Grid.Contingency as Contingency
import Grid.Metrics as Metrics
import Grid.PowerModels (makeSolver)
import Grid.Protection (Machines, describeProblem, machineFile, machinesFrom, protect)
import Grid.Request (protectionRequestIn)
import Grid.Scenarios (demoCase, demoLoadFactor)
import Grid.Scenarios as Scenarios
import Grid.Severity (defaultLimits)
import Grid.Solver (CaseData, Solver)
import Grid.Types (LoadFactor(..))
import Server.Files (readTextFile)

-- | The solver over the case files in a directory.
solver :: String -> Effect (Solver Effect)
solver = makeSolver

caseData :: Solver Effect -> Effect CaseData
caseData s = s.describe demoCase

contingency :: Solver Effect -> CaseData -> Number -> Effect ContingencyReport
contingency s described lf = Contingency.analyse s defaultLimits described (LoadFactor lf)

metrics :: Solver Effect -> CaseData -> Number -> Effect NetworkMetrics
metrics s described lf = Metrics.metrics <$> Scenarios.network s described (LoadFactor lf)

-- | The device artifacts, from a machines directory, as the API reads them.
machines :: String -> Effect Machines
machines directory = do
  overcurrent <- readTextFile (directory <> "/" <> machineFile overcurrentRelay)
  underVoltage <- readTextFile (directory <> "/" <> machineFile underVoltageShedding)
  case machinesFrom { overcurrent, underVoltage } of
    Left why -> throw why
    Right decoded -> pure decoded

-- | A protection run for a request body, exactly as `POST /api/protection`
-- | checks and runs it. A refused request, or a layout that will not run,
-- | throws with the reason.
protection :: Solver Effect -> Machines -> CaseData -> String -> Effect ProtectionReport
protection s decoded described requestBody =
  case protectionRequestIn decoded described demoLoadFactor requestBody of
    Left why -> throw ("refused: " <> why)
    Right parameters -> protect s decoded described parameters >>= case _ of
      Left problems -> throw (joinWith "; " (map describeProblem problems))
      Right report -> pure report

encodeContingency :: ContingencyReport -> String
encodeContingency = stringify <<< CA.encode contingencyReportCodec

encodeMetrics :: NetworkMetrics -> String
encodeMetrics = stringify <<< CA.encode networkMetricsCodec

encodeProtection :: ProtectionReport -> String
encodeProtection = stringify <<< CA.encode protectionReportCodec

-- | One answer of each kind, computed and printed, from the repository at
-- | `root`; their total length. The workload Julia runs when it precompiles
-- | the column (src/GridExplorerJulia.jl), so that the code a request needs
-- | is compiled then and cached, not when the first request arrives.
warmUp :: String -> Effect Int
warmUp root = do
  s <- solver (root <> "/columns/julia/case")
  described <- caseData s
  decoded <- machines (root <> "/devices/machines")
  n1 <- contingency s described 0.7
  m <- metrics s described 0.7
  p <- protection s decoded described "{\"forcedOut\": [9], \"underVoltage\": false}"
  pure (String.length (encodeContingency n1) + String.length (encodeMetrics m) + String.length (encodeProtection p))
