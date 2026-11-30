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
  , machines
  , protection
  , encodeNetwork
  , encodeContingency
  , encodeMetrics
  , encodeProtection
  , transcriptText
  , stepperLoadFactorNames
  , stepperRecording
  , decodesSolve
  , decodesFlows
  ) where

import Prelude

import Data.Argonaut.Core (Json, stringify)
import Data.Array (find, mapMaybe)
import Data.Maybe (Maybe(..))
import Data.Codec.Argonaut as CA
import Data.Either (Either(..))
import Data.String (joinWith)
import Effect (Effect)
import Effect.Exception (throw)
import Grid.Api (overcurrentRelay, underVoltageShedding, ContingencyReport, NetworkMetrics, ProtectionReport, contingencyReportCodec, networkMetricsCodec, protectionReportCodec)
import Grid.Contingency as Contingency
import Grid.Protection (Machines, describeProblem, machineFile, machinesFrom, protect)
import Grid.Request (protectionRequestIn)
import Server.Files (readTextFile)
import Grid.Metrics as Metrics
import Grid.Pandapower (solver)
import Grid.Scenarios (answers, demoCase, demoLoadFactor)
import Grid.Scenarios as Scenarios
import Grid.Severity (defaultLimits)
import Grid.Dispatch (operatingPoint, withBranchesOut, withBusesShed)
import Grid.Solver (CaseData, branchElements, branchIdOf, flowsCodec, solveResultCodec, solveSpecCodec, sweepSpecCodec)
import Grid.Stepper (expectedCodec, loadFactorName, recordAt, recordingCodec, recordingFile, stepperLoadFactors)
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
protection :: Machines -> CaseData -> String -> Effect ProtectionReport
protection decoded described requestBody =
  case protectionRequestIn decoded described demoLoadFactor requestBody of
    Left why -> throw ("refused: " <> why)
    Right parameters -> protect solver decoded described parameters >>= case _ of
      Left problems -> throw (joinWith "; " (map describeProblem problems))
      Right report -> pure report

encodeNetwork :: NetworkState -> String
encodeNetwork = stringify <<< CA.encode networkStateCodec

encodeContingency :: ContingencyReport -> String
encodeContingency = stringify <<< CA.encode contingencyReportCodec

encodeMetrics :: NetworkMetrics -> String
encodeMetrics = stringify <<< CA.encode networkMetricsCodec

encodeProtection :: ProtectionReport -> String
encodeProtection = stringify <<< CA.encode protectionReportCodec

-- | The scenarios run against pandapower, with the solver's side written
-- | down: the transcript the JavaScript test replays (`columns/node`).
transcriptText :: String -> Effect String
transcriptText machinesDirectory = do
  decoded <- machines machinesDirectory
  recorder <- recording solver
  result <- answers decoded recorder.solver
  calls <- recorder.calls
  pure (stringify (CA.encode transcriptCodec { calls, answers: result }))

-- | Decode a `solve` answer as the analysis does, for `native/seam.py`'s
-- | timing; true if it decoded.
decodesSolve :: Json -> Boolean
decodesSolve json = case CA.decode solveResultCodec json of
  Left _ -> false
  Right result -> result.converged || not result.converged

-- | The same for a `flows` answer.
decodesFlows :: Json -> Boolean
decodesFlows json = case CA.decode flowsCodec json of
  Left _ -> false
  Right result -> result.converged || not result.converged

-- | The stepper's load factors, as `check/record_stepper.py` names them.
stepperLoadFactorNames :: Array String
stepperLoadFactorNames = map loadFactorName stepperLoadFactors

-- | Record the stepper's scenarios at one load factor (named as
-- | `stepperLoadFactorNames` names it) against pandapower: the recording the
-- | page loads, its file name, and every scenario's answer for the check
-- | that replays them in JavaScript (`check/stepper-replay.mjs`).
stepperRecording :: String -> String -> Effect { file :: String, recording :: String, expected :: String }
stepperRecording machinesDirectory name =
  case find (\lf -> loadFactorName lf == name) stepperLoadFactors of
    Nothing -> throw ("not a stepper load factor: " <> name)
    Just loadFactor -> do
      decoded <- machines machinesDirectory
      recorded <- recordAt solver decoded loadFactor
      pure
        { file: recordingFile loadFactor
        , recording: stringify (CA.encode recordingCodec recorded.recording)
        , expected: stringify (CA.encode expectedCodec recorded.expected)
        }
