-- | Reading a protection run at a cursor.
-- |
-- | The cursor is an **entry index**, not a time: several things happen at
-- | one instant (a trip, the solve after it, the pick-ups that follow), and
-- | their order is the story (`devices/INTEGRATION.md`, section 5). The time
-- | is the label. Everything here is a fold over the entries up to the
-- | cursor; nothing is stored that the timeline does not say.
module GE.Protection.Timeline
  ( Run
  , runOf
  , entryCount
  , DeviceNow
  , Moment
  , momentAt
  , Timer
  , describeEntry
  , Instant
  , instants
  , formatTime
  , terminationText
  , machineFor
  ) where

import Prelude

import Data.Array (find, foldl, groupBy, last, length, mapMaybe, mapWithIndex, slice, (!!))
import Data.Array.NonEmpty as NonEmpty
import Data.Int (round, toNumber)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Number.Format (fixed, toStringWith)
import Data.Set (Set)
import Data.Set as Set
import Data.String (joinWith)
import Data.Foldable (lookup)
import GE.Protection.Wire (DeviceInfo, ProtectionAnswer, ProtectionRequest)
import Glassbox.Run (alarmFor, worldFrom)
import Glassbox.Spec (Spec, StateId(..), labelOfEvent, labelOfState, millisecondsPer)
import Grid.Devices.Types (BranchId(..), BusId(..), Cause(..), DeviceId(..), Entry(..), Frame, Milliseconds(..), Termination(..), entryTime)

-- | A run as the page holds it: what was asked, and the answer.
type Run =
  { request :: ProtectionRequest
  , answer :: ProtectionAnswer
  }

runOf :: ProtectionRequest -> ProtectionAnswer -> Run
runOf request answer = { request, answer }

entryCount :: Run -> Int
entryCount run = length run.answer.timeline.entries

machineFor :: Run -> DeviceInfo -> Maybe Spec
machineFor run device = lookup device.machine run.answer.machines

-- | A device at the cursor: its state, since when, and the alarm it is
-- | waiting on, if its state has one.
type DeviceNow =
  { device :: DeviceInfo
  , state :: StateId
  , stateLabel :: String
  , since :: Milliseconds
  , initial :: Boolean
  , timer :: Maybe Timer
  }

-- | A running deadline: when it falls due, and what it will do.
type Timer = { dueAt :: Milliseconds, fires :: String }

-- | The network and its devices just after entry `cursor`.
type Moment =
  { cursor :: Int
  , time :: Milliseconds
  , frame :: Maybe Frame
  , openBranches :: Set BranchId
  , shedBuses :: Set BusId
  , devices :: Array DeviceNow
  , entry :: Maybe Entry
  }

momentAt :: Run -> Int -> Moment
momentAt run cursor =
  { cursor
  , time: maybe (Milliseconds 0) entryTime (last upTo)
  , frame: frameIndex >>= \i -> find (\f -> f.index == i) run.answer.timeline.frames
  , openBranches: foldl switch Set.empty upTo
  , shedBuses: Set.fromFoldable (mapMaybe shedBus upTo)
  , devices: map deviceNow run.answer.devices
  , entry: run.answer.timeline.entries !! cursor
  }
  where
  upTo = slice 0 (cursor + 1) run.answer.timeline.entries

  frameIndex = last (mapMaybe solved upTo)
  solved = case _ of
    PowerFlowSolved r -> Just r.frame
    _ -> Nothing

  switch open = case _ of
    BranchOpened r -> Set.insert r.branch open
    BranchClosed r -> Set.delete r.branch open
    _ -> open

  shedBus = case _ of
    LoadShed r -> Just r.bus
    _ -> Nothing

  moves :: Map DeviceId { state :: StateId, since :: Milliseconds }
  moves = foldl
    ( \m -> case _ of
        DeviceMoved r -> Map.insert r.device { state: r.to, since: r.time } m
        _ -> m
    )
    Map.empty
    upTo

  deviceNow device =
    let
      machine = machineFor run device
      initialState = maybe (StateId "?") _.initial machine
      now = fromMaybe { state: initialState, since: Milliseconds 0 } (Map.lookup device.id moves)
    in
      { device
      , state: now.state
      , stateLabel: maybe (unwrapState now.state) (\spec -> labelOfState spec now.state) machine
      , since: now.since
      , initial: now.state == initialState
      , timer: machine >>= \spec -> timerOf spec now.state now.since
      }

  -- The settings are the artifact's defaults: the answer carries no
  -- per-device settings yet (NEEDS.md).
  timerOf spec state (Milliseconds since) = do
    alarm <- alarmFor spec (worldFrom spec) state
    perUnit <- alarm.clock >>= millisecondsPer
    pure
      { dueAt: Milliseconds (since + round (alarm.after * perUnit))
      , fires: labelOfEvent spec alarm.fires
      }

unwrapState :: StateId -> String
unwrapState (StateId s) = s

-- | One line of the event list, in words.
describeEntry :: Run -> Entry -> String
describeEntry run = case _ of
  DeviceMoved r ->
    deviceName r.device <> ": " <> stateLabel r.device r.from <> " → " <> stateLabel r.device r.to
      <> " (" <> eventLabel r.device r.event <> ")"
  DeviceRefused r -> deviceName r.device <> " refused " <> show (unwrapEvent r.event)
  BranchOpened r -> "Line " <> branchName r.branch <> " opened" <> causeText r.cause
  BranchClosed r -> "Line " <> branchName r.branch <> " closed" <> causeText r.cause
  LoadShed r -> deviceName r.device <> " shed " <> megawatts r.megawatts <> " at bus " <> busName r.bus
  BusesDeenergised r -> "De-energised: bus " <> joinWith ", " (map busName r.buses) <> ", " <> megawatts r.megawatts <> " lost"
  BusesReenergised r -> "Re-energised: bus " <> joinWith ", " (map busName r.buses) <> ", " <> megawatts r.megawatts <> " back"
  PowerFlowSolved r -> "Power flow solved (frame " <> show r.frame <> ")"
  where
  deviceName (DeviceId d) = d
  device id = find (\d -> d.id == id) run.answer.devices
  stateLabel id state = maybe (unwrapState state) (\spec -> labelOfState spec state) (device id >>= machineFor run)
  eventLabel id event = maybe (unwrapEvent event) (\spec -> labelOfEvent spec event) (device id >>= machineFor run)
  unwrapEvent e = show e
  causeText = case _ of
    ByDisturbance -> " by the disturbance"
    ByDevice (DeviceId d) -> " by " <> d
  branchName (BranchId b) = show b
  busName (BusId b) = show b

megawatts :: Number -> String
megawatts mw = toStringWith (fixed 2) mw <> " MW"

-- | The entries grouped by instant, for the time marks on the scrubber.
type Instant = { time :: Milliseconds, first :: Int, final :: Int }

instants :: Run -> Array Instant
instants run =
  map
    ( \group ->
        let
          firstEntry = NonEmpty.head group
          finalEntry = NonEmpty.last group
        in
          { time: firstEntry.time, first: firstEntry.index, final: finalEntry.index }
    )
    (groupBy (\a b -> a.time == b.time) indexed)
  where
  indexed = mapWithIndex (\index entry -> { index, time: entryTime entry }) run.answer.timeline.entries

formatTime :: Milliseconds -> String
formatTime (Milliseconds ms) = toStringWith (fixed 3) (toNumber ms / 1000.0) <> " s"

-- | How the run ended, said plainly: only `Settled` means the protection
-- | came to rest.
terminationText :: Termination -> String
terminationText = case _ of
  Settled -> "Settled: every device came to rest."
  HorizonReached -> "Stopped at the ten-minute horizon with a deadline still pending."
  StepBudgetExhausted -> "Stopped by the step budget: the devices had not come to rest."
  InstantUnstable -> "Stopped: too many waves at one instant."
  SolverFailed detail -> "Stopped: the power flow did not solve (" <> detail <> ")."
