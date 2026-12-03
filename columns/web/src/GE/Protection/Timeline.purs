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
  , toCome
  , Instant
  , instants
  , formatTime
  , endingText
  , machineFor
  ) where

import Prelude

import Data.Array (find, foldl, groupBy, last, length, mapMaybe, mapWithIndex, slice, (!!))
import Data.Array.NonEmpty as NonEmpty
import Data.Int (toNumber)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Number.Format (fixed, toStringWith)
import Data.Set (Set)
import Data.Set as Set
import Data.String (Pattern(..), joinWith)
import Data.String as String
import Glassbox.Spec (EventId(..), Spec, StateId(..), labelOfEvent, labelOfState)
import Grid.Api (DeviceLayout, ProtectionReport, ProtectionRequest, machineIdOf)
import Grid.Devices.Types (BranchId(..), BusId(..), Cause(..), DeviceId(..), Entry(..), Frame, Milliseconds(..), PendingAlarm, Termination(..), Timeline, entryTime)

-- | A run as the page holds it: what was asked, and the answer
-- | (`Grid.Api.ProtectionReport`, decoded with the API's own codec).
type Run =
  { request :: ProtectionRequest
  , answer :: ProtectionReport
  }

runOf :: ProtectionRequest -> ProtectionReport -> Run
runOf request answer = { request, answer }

entryCount :: Run -> Int
entryCount run = length run.answer.timeline.entries

-- | The artifact a device runs, from the answer's `machines`.
machineFor :: Run -> DeviceLayout -> Maybe Spec
machineFor run device = find (\spec -> machineIdOf spec == device.machine) run.answer.machines

-- | A device at the cursor: its state, since when, and the alarm it is
-- | waiting on, as the run reports it.
type DeviceNow =
  { device :: DeviceLayout
  , state :: StateId
  , stateLabel :: String
  , since :: Milliseconds
  , initial :: Boolean
  , timer :: Maybe Timer
  }

-- | A running deadline: when it falls due, and what it will do. `fires` is
-- | the event's label, which the artifacts write in the past tense, for
-- | when it has happened ("The dead time ran out"); `toCome` says the same
-- | of a deadline still ahead ("the dead time runs out").
type Timer = { dueAt :: Milliseconds, fires :: String, toCome :: String }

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
  , time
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

  -- Each device's last move so far, with the alarm that move set, as the
  -- simulation reports it (`DeviceMoved.alarm`). The page computes no
  -- deadline of its own.
  moves :: Map DeviceId { state :: StateId, since :: Milliseconds, alarm :: Maybe PendingAlarm }
  moves = foldl
    ( \m -> case _ of
        DeviceMoved r -> Map.insert r.device { state: r.to, since: r.time, alarm: r.alarm } m
        _ -> m
    )
    Map.empty
    upTo

  time = maybe (Milliseconds 0) entryTime (last upTo)

  deviceNow device =
    let
      machine = machineFor run device
      initialState = maybe (StateId "?") _.initial machine
      now = fromMaybe { state: initialState, since: Milliseconds 0, alarm: Nothing } (Map.lookup device.id moves)
    in
      { device
      , state: now.state
      , stateLabel: maybe (unwrapState now.state) (\spec -> labelOfState spec now.state) machine
      , since: now.since
      , initial: now.state == initialState
      -- An alarm is running until it falls due; one already past has fired.
      , timer: case now.alarm of
          Just alarm | alarm.due >= time ->
            let
              fires = maybe (unwrapEvent alarm.fires) (\spec -> labelOfEvent spec alarm.fires) machine
            in
              Just { dueAt: alarm.due, fires, toCome: toCome fires }
          _ -> Nothing
      }

  unwrapEvent (EventId e) = e

-- | A deadline's event, said of a deadline still to come. Every runtime
-- | event the two artifacts declare is a deadline running out, labelled
-- | "The trip delay ran out", "The dead time ran out", "The reclaim time
-- | ran out", "The shed delay ran out": the same words in the present tense
-- | say it is to come. A label of another shape (an artifact this page has
-- | not met) is quoted, with "is due", rather than put in a wrong tense.
-- | Glassbox's format has no tense of its own for an event's label
-- | (`upstream/glassbox-format-gaps.md` is where that would be raised).
toCome :: String -> String
toCome label = case String.stripSuffix (Pattern " ran out") label of
  Just subject -> lowerFirst subject <> " runs out"
  Nothing -> "“" <> label <> "” is due"
  where
  lowerFirst s = String.toLower (String.take 1 s) <> String.drop 1 s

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

-- | How the run ends, said plainly, as a statement about its end and not
-- | about the moment the scrubber is on. Only `Settled` means the protection
-- | came to rest.
endingText :: Timeline -> String
endingText timeline = case timeline.termination of
  Settled -> "At " <> at <> " every device is at rest and nothing more happens."
  HorizonReached -> "Its last event is at " <> at <> ". A deadline is still running, due after the ten-minute horizon, so the run stops there without coming to rest."
  StepBudgetExhausted -> "It stops at " <> at <> " because the step budget ran out: the devices had not come to rest."
  InstantUnstable -> "It stops at " <> at <> ": too many waves at one instant."
  SolverFailed detail -> "It stops at " <> at <> ": the power flow did not solve (" <> detail <> ")."
  where
  at = formatTime timeline.final.time
