-- | The timeline on the wire: one codec value per type, `codec-argonaut`,
-- | no type class instances.
-- |
-- | FFI-free, so the API (purepy) encodes with exactly the code the page (JS)
-- | decodes with. A sum is an object with a `"type"` tag and the
-- | constructor's fields beside it; the tags are kebab-case and are this
-- | module's decision, not a consequence of how a backend lays out a
-- | constructor. `INTEGRATION.md` shows the shapes.
module Grid.Devices.Codec
  ( branchIdCodec
  , busIdCodec
  , deviceIdCodec
  , millisecondsCodec
  , causeCodec
  , attachmentCodec
  , pendingAlarmCodec
  , entryCodec
  , frameCodec
  , terminationCodec
  , finalStateCodec
  , timelineCodec
  , topologyCodec
  , disturbanceCodec
  , encodeTimeline
  , decodeTimeline
  ) where

import Prelude

import Data.Argonaut.Core (Json)
import Data.Argonaut.Core as J
import Data.Codec as Codec
import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Record as CAR
import Data.Either (Either(..), note)
import Data.Maybe (Maybe(..))
import Foreign.Object as Object
import Glassbox.Spec (CommandId(..), EventId(..), RefusalId(..), StateId(..))
import Grid.Devices.Types (Attachment(..), BranchId(..), BusId(..), Cause(..), DeviceId(..), Entry(..), Disturbance, PendingAlarm, FinalState, Frame, Milliseconds(..), Termination(..), Timeline, Topology)

branchIdCodec :: CA.JsonCodec BranchId
branchIdCodec = CA.prismaticCodec "BranchId" (Just <<< BranchId) (\(BranchId i) -> i) CA.int

busIdCodec :: CA.JsonCodec BusId
busIdCodec = CA.prismaticCodec "BusId" (Just <<< BusId) (\(BusId i) -> i) CA.int

deviceIdCodec :: CA.JsonCodec DeviceId
deviceIdCodec = CA.prismaticCodec "DeviceId" (Just <<< DeviceId) (\(DeviceId s) -> s) CA.string

millisecondsCodec :: CA.JsonCodec Milliseconds
millisecondsCodec = CA.prismaticCodec "Milliseconds" (Just <<< Milliseconds) (\(Milliseconds i) -> i) CA.int

-- | Glassbox's identifiers, as the bare strings its artifacts spell them.
-- | (`Glassbox.Codec.JSON` has these but does not export them.)
stateIdCodec :: CA.JsonCodec StateId
stateIdCodec = CA.prismaticCodec "StateId" (Just <<< StateId) (\(StateId s) -> s) CA.string

eventIdCodec :: CA.JsonCodec EventId
eventIdCodec = CA.prismaticCodec "EventId" (Just <<< EventId) (\(EventId s) -> s) CA.string

commandIdCodec :: CA.JsonCodec CommandId
commandIdCodec = CA.prismaticCodec "CommandId" (Just <<< CommandId) (\(CommandId s) -> s) CA.string

refusalIdCodec :: CA.JsonCodec RefusalId
refusalIdCodec = CA.prismaticCodec "RefusalId" (Just <<< RefusalId) (\(RefusalId s) -> s) CA.string

-- =============================================================================
-- Tagged sums
-- =============================================================================

-- | An object carrying a `"type"` tag beside the constructor's own fields.
tagged :: String -> Json -> Json
tagged tag fields = case J.toObject fields of
  Just o -> J.fromObject (Object.union (Object.singleton "type" (J.fromString tag)) o)
  Nothing -> J.fromObject (Object.singleton "type" (J.fromString tag))

tagOf :: String -> Json -> Either CA.JsonDecodeError String
tagOf name json = do
  o <- note (CA.TypeMismatch name) (J.toObject json)
  t <- note (CA.AtKey "type" CA.MissingValue) (Object.lookup "type" o)
  note (CA.AtKey "type" (CA.TypeMismatch "String")) (J.toString t)

causeCodec :: CA.JsonCodec Cause
causeCodec = Codec.codec' decode encode
  where
  deviceFields = CAR.object "Cause" { device: deviceIdCodec }
  encode = case _ of
    ByDevice device -> tagged "device" (CA.encode deviceFields { device })
    ByDisturbance -> tagged "disturbance" (J.fromObject Object.empty)
  decode json = tagOf "Cause" json >>= case _ of
    "device" -> ByDevice <<< _.device <$> CA.decode deviceFields json
    "disturbance" -> Right ByDisturbance
    other -> Left (CA.AtKey "type" (CA.UnexpectedValue (J.fromString other)))

-- | `{"type": "branch", "branch": 35}` or `{"type": "bus", "bus": 7}`.
attachmentCodec :: CA.JsonCodec Attachment
attachmentCodec = Codec.codec' decode encode
  where
  branchFields = CAR.object "OnBranch" { branch: branchIdCodec }
  busFields = CAR.object "OnBus" { bus: busIdCodec }
  encode = case _ of
    OnBranch branch -> tagged "branch" (CA.encode branchFields { branch })
    OnBus bus -> tagged "bus" (CA.encode busFields { bus })
  decode json = tagOf "Attachment" json >>= case _ of
    "branch" -> OnBranch <<< _.branch <$> CA.decode branchFields json
    "bus" -> OnBus <<< _.bus <$> CA.decode busFields json
    other -> Left (CA.AtKey "type" (CA.UnexpectedValue (J.fromString other)))

-- | `{"due": 9000, "fires": "trip-delay-elapsed"}`.
pendingAlarmCodec :: CA.JsonCodec PendingAlarm
pendingAlarmCodec = CAR.object "PendingAlarm" { due: millisecondsCodec, fires: eventIdCodec }

entryCodec :: CA.JsonCodec Entry
entryCodec = Codec.codec' decode encode
  where
  moved = CAR.object "DeviceMoved"
    { time: millisecondsCodec
    , device: deviceIdCodec
    , from: stateIdCodec
    , event: eventIdCodec
    , to: stateIdCodec
    , commands: CA.array commandIdCodec
    , alarm: CAR.optional pendingAlarmCodec
    }
  refused = CAR.object "DeviceRefused"
    { time: millisecondsCodec
    , device: deviceIdCodec
    , from: stateIdCodec
    , event: eventIdCodec
    , refusal: refusalIdCodec
    }
  switched name = CAR.object name { time: millisecondsCodec, branch: branchIdCodec, cause: causeCodec }
  shed = CAR.object "LoadShed" { time: millisecondsCodec, bus: busIdCodec, device: deviceIdCodec, megawatts: CA.number }
  buses name = CAR.object name { time: millisecondsCodec, buses: CA.array busIdCodec, megawatts: CA.number }
  solved = CAR.object "PowerFlowSolved" { time: millisecondsCodec, frame: CA.int }

  encode = case _ of
    DeviceMoved r -> tagged "device-moved" (CA.encode moved r)
    DeviceRefused r -> tagged "device-refused" (CA.encode refused r)
    BranchOpened r -> tagged "branch-opened" (CA.encode (switched "BranchOpened") r)
    BranchClosed r -> tagged "branch-closed" (CA.encode (switched "BranchClosed") r)
    LoadShed r -> tagged "load-shed" (CA.encode shed r)
    BusesDeenergised r -> tagged "buses-deenergised" (CA.encode (buses "BusesDeenergised") r)
    BusesReenergised r -> tagged "buses-reenergised" (CA.encode (buses "BusesReenergised") r)
    PowerFlowSolved r -> tagged "power-flow-solved" (CA.encode solved r)

  decode json = tagOf "Entry" json >>= case _ of
    "device-moved" -> DeviceMoved <$> CA.decode moved json
    "device-refused" -> DeviceRefused <$> CA.decode refused json
    "branch-opened" -> BranchOpened <$> CA.decode (switched "BranchOpened") json
    "branch-closed" -> BranchClosed <$> CA.decode (switched "BranchClosed") json
    "load-shed" -> LoadShed <$> CA.decode shed json
    "buses-deenergised" -> BusesDeenergised <$> CA.decode (buses "BusesDeenergised") json
    "buses-reenergised" -> BusesReenergised <$> CA.decode (buses "BusesReenergised") json
    "power-flow-solved" -> PowerFlowSolved <$> CA.decode solved json
    other -> Left (CA.AtKey "type" (CA.UnexpectedValue (J.fromString other)))

terminationCodec :: CA.JsonCodec Termination
terminationCodec = Codec.codec' decode encode
  where
  failed = CAR.object "SolverFailed" { detail: CA.string }
  empty = J.fromObject Object.empty
  encode = case _ of
    Settled -> tagged "settled" empty
    HorizonReached -> tagged "horizon-reached" empty
    StepBudgetExhausted -> tagged "step-budget-exhausted" empty
    InstantUnstable -> tagged "instant-unstable" empty
    SolverFailed detail -> tagged "solver-failed" (CA.encode failed { detail })
  decode json = tagOf "Termination" json >>= case _ of
    "settled" -> Right Settled
    "horizon-reached" -> Right HorizonReached
    "step-budget-exhausted" -> Right StepBudgetExhausted
    "instant-unstable" -> Right InstantUnstable
    "solver-failed" -> SolverFailed <<< _.detail <$> CA.decode failed json
    other -> Left (CA.AtKey "type" (CA.UnexpectedValue (J.fromString other)))

-- =============================================================================
-- Records
-- =============================================================================

frameCodec :: CA.JsonCodec Frame
frameCodec = CAR.object "Frame"
  { index: CA.int
  , time: millisecondsCodec
  , branches: CA.array
      ( CAR.object "BranchFrame"
          { branch: branchIdCodec
          , closed: CA.boolean
          , energised: CA.boolean
          , loadingPercent: CA.number
          }
      )
  , buses: CA.array
      ( CAR.object "BusFrame"
          { bus: busIdCodec
          , energised: CA.boolean
          , shed: CA.boolean
          , voltagePu: CA.number
          , servedMw: CA.number
          }
      )
  , servedMw: CA.number
  , shedMw: CA.number
  , lostMw: CA.number
  }

finalStateCodec :: CA.JsonCodec FinalState
finalStateCodec = CAR.object "FinalState"
  { time: millisecondsCodec
  , devices: CA.array
      ( CAR.object "DeviceFinal"
          { device: deviceIdCodec
          , state: stateIdCodec
          , recloseAttemptsUsed: CA.int
          }
      )
  , openBranches: CA.array branchIdCodec
  , shedBuses: CA.array busIdCodec
  , deenergisedBuses: CA.array busIdCodec
  }

timelineCodec :: CA.JsonCodec Timeline
timelineCodec = CAR.object "Timeline"
  { entries: CA.array entryCodec
  , frames: CA.array frameCodec
  , final: finalStateCodec
  , termination: terminationCodec
  }

-- | What the solver is asked, for a solver on the far side of a process
-- | boundary.
topologyCodec :: CA.JsonCodec Topology
topologyCodec = CAR.object "Topology"
  { openBranches: CA.array branchIdCodec
  , shedBuses: CA.array busIdCodec
  }

-- | What the page sends to start a run.
disturbanceCodec :: CA.JsonCodec Disturbance
disturbanceCodec = CAR.object "Disturbance" { forcedOut: CA.array branchIdCodec }

encodeTimeline :: Timeline -> Json
encodeTimeline = CA.encode timelineCodec

decodeTimeline :: Json -> Either CA.JsonDecodeError Timeline
decodeTimeline = CA.decode timelineCodec
