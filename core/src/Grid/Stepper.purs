-- | The stepper: protection runs replayed from recorded solver answers.
-- |
-- | The hosted page has no pandapower behind it. What it runs is this
-- | module, compiled to JavaScript: the same layout, the same device
-- | artifacts and the same simulation (`Grid.Protection.protect`) that the
-- | API runs under purepy, handed a solver that answers from a recording
-- | (`Grid.Transcript.replaying`). Only the power flows were recorded.
-- |
-- | The recorded space is fixed here, so the recorders (Python against
-- | pandapower, Julia against PowerModels: one replay each), the page, and
-- | the check that holds a replay to its demo's answers all read one list:
-- |
-- | - every single first outage of the case (41 branches);
-- | - at each of `stepperLoadFactors`;
-- | - with under-voltage shedding off and on;
-- | - under each of the `Preset`s.
-- |
-- | One recording per load factor (`recordingFile`), so the page loads only
-- | the operating point it shows. A recording keeps each question once
-- | (`Grid.Transcript.distinctCalls`): the intact network is asked by every
-- | run at a load factor and answered once.
-- |
-- | FFI-free, like the rest of the core.
module Grid.Stepper
  ( Preset(..)
  , presets
  , presetName
  , presetFromName
  , presetTitle
  , presetSettings
  , Scenario
  , scenarioKey
  , stepperLoadFactors
  , loadFactorName
  , loadFactorFromName
  , recordingFile
  , scenariosAt
  , parametersOf
  , Recording
  , recordingFormat
  , recordingCodec
  , recordingFromText
  , RunOutcome(..)
  , runFrom
  , networkFrom
  , answerText
  , outcomeText
  , Expected
  , expectedCodec
  , recordAt
  , Replayed
  , replayAll
  ) where

import Prelude

import Control.Monad.Rec.Class (class MonadRec)
import Data.Argonaut.Core (stringify)
import Data.Argonaut.Parser (jsonParser)
import Data.Array as Array
import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Record as CAR
import Data.Either (Either(..))
import Data.Int as Int
import Data.Maybe (Maybe(..))
import Data.Newtype (unwrap)
import Data.String (joinWith)
import Data.Traversable (traverse)
import Effect (Effect)
import Glassbox.Spec (ConfigId(..), Value(..))
import Grid.Api (ProtectionReport, Setting, SettingScope(..), overcurrentRelay, protectionReportCodec)
import Grid.Devices.Types (Problem)
import Grid.Protection (Machines, ProtectionParameters, describeProblem, machinesFrom, protect)
import Grid.Scenarios (demoCase, network)
import Grid.Solver (CaseData, Solver, branchElements, branchIdOf)
import Grid.Transcript (Call, ReplayFailure, callCodec, describeReplayFailure, distinctCalls, recording, replaying)
import Grid.Types (BranchId, CaseName, LoadFactor(..), NetworkState, caseNameCodec, loadFactorCodec)

-- =============================================================================
-- The recorded space
-- =============================================================================

-- | A named set of relay settings, for the stepper. A closed set: the page
-- | offers exactly these, because only these were recorded.
data Preset
  = Defaults
  | NoReclose
  | ThreeRecloses
  | SlowTrip

derive instance eqPreset :: Eq Preset
derive instance ordPreset :: Ord Preset

presets :: Array Preset
presets = [ Defaults, NoReclose, ThreeRecloses, SlowTrip ]

-- | The preset's name in a URL and in the recording's scenario keys.
presetName :: Preset -> String
presetName = case _ of
  Defaults -> "defaults"
  NoReclose -> "no-reclose"
  ThreeRecloses -> "three-recloses"
  SlowTrip -> "slow-trip"

presetFromName :: String -> Maybe Preset
presetFromName name = Array.find (\p -> presetName p == name) presets

-- | The preset as the page names it.
presetTitle :: Preset -> String
presetTitle = case _ of
  Defaults -> "Defaults"
  NoReclose -> "No reclose"
  ThreeRecloses -> "Three recloses"
  SlowTrip -> "4 s trip delay"

-- | What the preset changes, for every overcurrent relay. The shedding relay
-- | keeps its defaults in every preset.
presetSettings :: Preset -> Array Setting
presetSettings = case _ of
  Defaults -> []
  NoReclose -> [ everyRelay "reclose-attempts" (VNumber 0.0) ]
  ThreeRecloses -> [ everyRelay "reclose-attempts" (VNumber 3.0) ]
  SlowTrip -> [ everyRelay "trip-delay-ms" (VNumber 4000.0) ]
  where
  everyRelay config value = { scope: EveryDeviceOf overcurrentRelay, config: ConfigId config, value }

-- | One run the stepper can show: the branches out at time zero, the
-- | operating point, shedding on or off, and the settings.
type Scenario =
  { forcedOut :: Array BranchId
  , loadFactor :: LoadFactor
  , shedding :: Boolean
  , preset :: Preset
  }

-- | A scenario as text, the same on every backend: the key of its expected
-- | answer, and the shape of the page's URL.
scenarioKey :: Scenario -> String
scenarioKey scenario =
  "out=" <> joinWith "," (map (show <<< unwrap) scenario.forcedOut)
    <> "&lf=" <> loadFactorName scenario.loadFactor
    <> "&shedding=" <> (if scenario.shedding then "on" else "off")
    <> "&preset=" <> presetName scenario.preset

-- | The operating points recorded: the default, 0.7, where the network is
-- | quiet and line 9 out is the one outage that moves a relay; 0.8; 0.9, where
-- | about half the single outages set the relays going; 0.95; 1.0, where line
-- | 9 trips with nothing out; 1.05 and 1.1; and 1.2, where line 40 out drives
-- | the power flow to non-convergence. Closer together where the relays act.
stepperLoadFactors :: Array LoadFactor
stepperLoadFactors = map LoadFactor [ 0.7, 0.8, 0.9, 0.95, 1.0, 1.05, 1.1, 1.2 ]

-- | A load factor in hundredths, as names and files spell it: 0.7 is "070".
-- | Integer arithmetic, so it is the same text on every backend.
loadFactorName :: LoadFactor -> String
loadFactorName (LoadFactor factor) =
  let
    hundredths = Int.round (factor * 100.0)
    digits = show hundredths
  in
    (if hundredths < 100 then "0" else "") <> digits

loadFactorFromName :: String -> Maybe LoadFactor
loadFactorFromName name = Array.find (\lf -> loadFactorName lf == name) stepperLoadFactors

-- | Where a load factor's recording is, relative to the page's data
-- | directory.
recordingFile :: LoadFactor -> String
recordingFile loadFactor = "lf-" <> loadFactorName loadFactor <> ".json"

-- | Every scenario recorded at a load factor: each branch of the case out
-- | alone, shedding off then on, under each preset.
scenariosAt :: CaseData -> LoadFactor -> Array Scenario
scenariosAt caseData loadFactor = do
  preset <- presets
  shedding <- [ false, true ]
  branch <- map branchIdOf (branchElements caseData)
  pure { forcedOut: [ branch ], loadFactor, shedding, preset }

parametersOf :: Scenario -> ProtectionParameters
parametersOf scenario =
  { forcedOut: scenario.forcedOut
  , loadFactor: scenario.loadFactor
  , underVoltage: scenario.shedding
  , settings: presetSettings scenario.preset
  }

-- =============================================================================
-- A recording
-- =============================================================================

-- | Bumped when the shape changes, so a page never reads an old recording
-- | as a new one.
recordingFormat :: Int
recordingFormat = 1

-- | One load factor's solver answers: the case, the intact network, and
-- | every power flow its scenarios ask for, each question once.
type Recording =
  { format :: Int
  , caseName :: CaseName
  , loadFactor :: LoadFactor
  , calls :: Array Call
  }

recordingCodec :: CA.JsonCodec Recording
recordingCodec = CAR.object "Recording"
  { format: CA.int
  , caseName: caseNameCodec
  , loadFactor: loadFactorCodec
  , calls: CA.array callCodec
  }

-- | A recording from the text of its file, as the page reads it.
recordingFromText :: String -> Either String Recording
recordingFromText text = case jsonParser text of
  Left why -> Left ("the recording is not JSON: " <> why)
  Right json -> case CA.decode recordingCodec json of
    Left err -> Left ("the recording does not decode: " <> CA.printJsonDecodeError err)
    Right decoded
      | decoded.format /= recordingFormat -> Left ("the recording has format " <> show decoded.format <> "; this page reads format " <> show recordingFormat)
      | otherwise -> Right decoded

-- =============================================================================
-- Running from a recording
-- =============================================================================

-- | What a replayed run comes to.
-- |
-- | - `Ran`: the simulation ran to its end on recorded answers.
-- | - `Unrecorded`: it asked a question the recording does not hold. The
-- |   state was not recorded; only the real solver can answer it.
-- | - `Unrunnable`: the layout was refused before anything ran (the same
-- |   refusal the API gives).
data RunOutcome
  = Ran ProtectionReport
  | Unrecorded ReplayFailure
  | Unrunnable (Array Problem)

-- | Run a scenario on a recording, exactly as `POST /api/protection` runs it
-- | on pandapower.
runFrom :: Machines -> Recording -> Scenario -> RunOutcome
runFrom machines recorded scenario =
  case run of
    Left failure -> Unrecorded failure
    Right (Left problems) -> Unrunnable problems
    Right (Right report) -> Ran report
  where
  solver = replaying recorded.calls
  run = do
    caseData <- solver.describe recorded.caseName
    protect solver machines caseData (parametersOf scenario)

-- | The intact network at the recording's load factor, for the diagram.
networkFrom :: Recording -> Either ReplayFailure NetworkState
networkFrom recorded = do
  caseData <- solver.describe recorded.caseName
  network solver caseData recorded.loadFactor
  where
  solver = replaying recorded.calls

-- | A run's answer as text: the report as the API encodes it, or the
-- | refusal. This is what the two backends must agree on, byte for byte.
answerText :: Either (Array Problem) ProtectionReport -> String
answerText = case _ of
  Left problems -> "refused: " <> joinWith "; " (map describeProblem problems)
  Right report -> stringify (CA.encode protectionReportCodec report)

-- | The same text for a replayed run, or `Nothing` if it was not recorded.
outcomeText :: RunOutcome -> Maybe String
outcomeText = case _ of
  Ran report -> Just (answerText (Right report))
  Unrunnable problems -> Just (answerText (Left problems))
  Unrecorded _ -> Nothing

-- =============================================================================
-- Recording, against a real solver
-- =============================================================================

-- | What the recorder writes beside a recording for the check: every
-- | scenario's key and its answer, as the real solver gave it.
type Expected = Array { scenario :: String, answer :: String }

expectedCodec :: CA.JsonCodec Expected
expectedCodec = CA.array (CAR.object "ExpectedAnswer" { scenario: CA.string, answer: CA.string })

-- | Run every scenario at a load factor against a real solver, writing its
-- | calls down. The Python column calls this with pandapower
-- | (`Check.Entry.stepperRecording`), the Julia column with PowerModels
-- | (`Main.recordStepper`).
recordAt :: Solver Effect -> Machines -> LoadFactor -> Effect { recording :: Recording, expected :: Expected }
recordAt inner machines loadFactor = do
  recorder <- recording inner
  caseData <- recorder.solver.describe demoCase
  _ <- network recorder.solver caseData loadFactor
  expected <- traverse (answerFor recorder.solver caseData) (scenariosAt caseData loadFactor)
  calls <- recorder.calls
  pure
    { recording: { format: recordingFormat, caseName: demoCase, loadFactor, calls: distinctCalls calls }
    , expected
    }
  where
  answerFor :: forall m. MonadRec m => Solver m -> CaseData -> Scenario -> m { scenario :: String, answer :: String }
  answerFor solver caseData scenario = do
    answer <- protect solver machines caseData (parametersOf scenario)
    pure { scenario: scenarioKey scenario, answer: answerText answer }

-- =============================================================================
-- Replaying all of it, for the check
-- =============================================================================

-- | Every scenario of a recording, replayed as the page replays one
-- | (`runFrom`), with its answer as text. `problems` is empty unless the
-- | artifacts or the recording could not be read at all; a scenario whose
-- | calls were not all recorded has `recorded: false`.
-- |
-- | Plain records and strings, because the caller is the check
-- | (`check/stepper-replay.mjs`), which runs the page's own compiled
-- | JavaScript under Node and compares each answer with the one the real
-- | solver gave.
type Replayed =
  { problems :: Array String
  , answers :: Array { scenario :: String, answer :: String, recorded :: Boolean }
  }

replayAll :: { overcurrent :: String, underVoltage :: String } -> String -> Replayed
replayAll texts recordingText = case machinesFrom texts, recordingFromText recordingText of
  Left why, _ -> { problems: [ why ], answers: [] }
  _, Left why -> { problems: [ why ], answers: [] }
  Right machines, Right recorded -> case (replaying recorded.calls).describe recorded.caseName of
    Left failure -> { problems: [ describeReplayFailure failure ], answers: [] }
    Right caseData ->
      { problems: []
      , answers: map
          ( \scenario -> case outcomeText (runFrom machines recorded scenario) of
              Just answer -> { scenario: scenarioKey scenario, answer, recorded: true }
              Nothing -> { scenario: scenarioKey scenario, answer: "", recorded: false }
          )
          (scenariosAt caseData recorded.loadFactor)
      }
