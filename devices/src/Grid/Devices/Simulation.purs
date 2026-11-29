-- | A discrete-event simulation of protection devices around a power-flow
-- | solver.
-- |
-- | FFI-free, and in any `MonadRec`: the solver is a value passed in, so the
-- | same code runs over the toy solver in the tests (in `Identity`) and over
-- | pandapower in the API (in `Effect`).
-- |
-- | The devices are Glassbox machines, and every decision a device makes is
-- | `Glassbox.Run.step` on its artifact. This module never asks what state a
-- | device is in; it delivers events, carries out the commands the artifact
-- | names, sets the timers the artifact asks for, and re-solves the network
-- | when a breaker moves. README.md, "Semantics", is the specification this
-- | module implements; read it first.
module Grid.Devices.Simulation
  ( Prepared
  , prepare
  , prepareWith
  , configOrderProblems
  , checkDisturbance
  , simulate
  , energisedFrom
  ) where

import Prelude

import Control.Monad.Rec.Class (class MonadRec, Step(..), tailRecM)
import Data.Array as Array
import Data.Either (Either(..))
import Data.Foldable (foldl, sum)
import Data.Int (round)
import Data.List (List(..), (:))
import Data.List as List
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Set (Set)
import Data.Set as Set
import Data.Traversable (traverse)
import Data.Tuple (Tuple(..))
import Glassbox.Run (World, alarmFor, setConfig, startCommands, step, worldFrom)
import Glassbox.Spec (CommandId, EventId, Outcome(..), Spec, StateId, Value(..), eventIds, millisecondsPer)
import Grid.Devices.Host (HostCommand(..), branchFacts, busFacts, checkMachine, commandFor, forcedOpenEvent, refreshEvent)
import Grid.Devices.Types (Attachment(..), BranchId(..), BusDecl, BusId(..), Cause(..), ConfigOrder, DeviceDecl, DeviceId, Disturbance, Entry(..), Frame, Limits, Milliseconds(..), Network, PendingAlarm, Problem(..), SolveResult(..), Solution, Solver, Termination(..), Timeline)

-- =============================================================================
-- Preparing a run
-- =============================================================================

-- | A device as the simulation holds it. `state` is a plain `StateId` kept
-- | here, in the host, as Glassbox intends; so is the reclose count, which the
-- | machine reads back as a fact.
type Device =
  { id :: DeviceId
  , spec :: Spec
  , attachment :: Attachment
  , configured :: World
  , listensForRefresh :: Boolean
  , listensForForcedOpen :: Boolean
  , state :: StateId
  , alarm :: Maybe PendingAlarm
  , recloseAttemptsUsed :: Int
  }

-- | A network and its devices, checked and ready to run.
newtype Prepared = Prepared
  { network :: Network
  , buses :: Map BusId BusDecl
  , branchIds :: Set BranchId
  , devices :: Array Device
  }

-- | Check every device against the network and against the host's
-- | vocabulary (`Grid.Devices.Host.check`), and refuse the lot with every
-- | problem found, or none.
prepare :: Network -> Array DeviceDecl -> Either (Array Problem) Prepared
prepare = prepareWith []

-- | `prepare`, also refusing any device whose configs break one of the
-- | orders given (`ConfigOrder`).
prepareWith :: Array ConfigOrder -> Network -> Array DeviceDecl -> Either (Array Problem) Prepared
prepareWith orders network decls = case problems of
  [] -> Right (Prepared { network, buses, branchIds, devices: map initialise decls })
  _ -> Left problems
  where
  buses = Map.fromFoldable (map (\b -> Tuple b.id b) network.buses)
  branchIds = Set.fromFoldable (map _.id network.branches)

  problems =
    (if Array.any _.slack network.buses then [] else [ NoSlackBus ])
      <> duplicates
      <> Array.concatMap attachmentProblems decls
      <> Array.concatMap settingProblems decls
      <> machineProblems decls
      <> configOrderProblems orders decls

  duplicates =
    map DuplicateDevice
      (Array.nub (Array.mapMaybe (\g -> if Array.length g > 1 then Array.head g else Nothing)
        (map (\d -> Array.filter (\e -> e.id == d.id) decls) decls)
        # map _.id))

  attachmentProblems d = case d.attachment of
    OnBranch b -> if Set.member b branchIds then [] else [ UnknownBranch d.id b ]
    OnBus b -> if Map.member b buses then [] else [ UnknownBus d.id b ]

  settingProblems d =
    Array.mapMaybe
      (\(Tuple k _) -> if Array.any (\c -> c.id == k) d.machine.config then Nothing else Just (UnknownSetting d.id k))
      d.settings

  initialise d =
    { id: d.id
    , spec: d.machine
    , attachment: d.attachment
    , configured: foldl (\w (Tuple k v) -> setConfig k v w) (worldFrom d.machine) d.settings
    , listensForRefresh: Array.elem (refreshEvent d.attachment) (eventIds d.machine)
    , listensForForcedOpen: case d.attachment of
        OnBranch _ -> Array.elem forcedOpenEvent (eventIds d.machine)
        OnBus _ -> false
    , state: d.machine.initial
    , alarm: Nothing
    , recloseAttemptsUsed: 0
    }

-- | Every device whose settings, applied over its machine's defaults, put
-- | two configs out of the order given: `smaller` not below `larger`. Both
-- | must be numbers; a config the machine does not have, or that is not a
-- | number, breaks no order here (the lints and `settingProblems` say what is
-- | wrong with it).
configOrderProblems :: Array ConfigOrder -> Array DeviceDecl -> Array Problem
configOrderProblems orders decls = Array.concatMap forDevice decls
  where
  forDevice d = Array.mapMaybe (broken d) (Array.filter (\o -> o.machine == d.machine.id) orders)
  broken d order = do
    smallerValue <- valueOf d order.smaller
    largerValue <- valueOf d order.larger
    case smallerValue, largerValue of
      VNumber a, VNumber b | not (a < b) ->
        Just (ConfigOutOfOrder d.id { smaller: order.smaller, smallerValue, larger: order.larger, largerValue })
      _, _ -> Nothing
  valueOf d config = case Array.find (\(Tuple k _) -> k == config) (Array.reverse d.settings) of
    Just (Tuple _ v) -> Just v
    Nothing -> _.default <$> Array.find (\c -> c.id == config) d.machine.config

-- | `Grid.Devices.Host.check` for every device, in declaration order, asking
-- | once per distinct machine and kind of attachment. A layout with a relay
-- | on every branch runs one machine sixty times; linting it sixty times
-- | was most of a request's time on Python.
machineProblems :: Array DeviceDecl -> Array Problem
machineProblems decls = (foldl one { seen: [], problems: [] } decls).problems
  where
  one acc d = case Array.find (\c -> sameKind c.attachment d.attachment && c.machine == d.machine) acc.seen of
    Just c -> acc { problems = acc.problems <> map (\problem -> problem d.id) c.found }
    Nothing ->
      let
        found = checkMachine d.attachment d.machine
      in
        { seen: Array.snoc acc.seen { attachment: d.attachment, machine: d.machine, found }
        , problems: acc.problems <> map (\problem -> problem d.id) found
        }
  sameKind a b = case a, b of
    OnBranch _, OnBranch _ -> true
    OnBus _, OnBus _ -> true
    _, _ -> false

-- | Branches the disturbance names that the network does not have. Call it
-- | before `simulate`, which skips such a branch rather than invent one.
checkDisturbance :: Prepared -> Disturbance -> Array Problem
checkDisturbance (Prepared prepared) disturbance =
  map ForcedOutUnknown (Array.filter (\b -> not (Set.member b prepared.branchIds)) disturbance.forcedOut)

-- =============================================================================
-- What the devices are told
-- =============================================================================

-- | The network as the devices see it after a solve. Loading is 0 for an open
-- | or de-energised branch, voltage 0 for a de-energised bus: no NaN, and no
-- | stale value, ever reaches a machine.
type Observed =
  { energisedBuses :: Set BusId
  , loading :: Map BranchId Number
  , voltage :: Map BusId Number
  }

nothingObserved :: Observed
nothingObserved = { energisedBuses: Set.empty, loading: Map.empty, voltage: Map.empty }

-- | The world a device's guards read: its configured world, and the facts
-- | the host supplies at its attachment. Rebuilt for every step.
worldFor :: Observed -> Device -> World
worldFor seen device = device.configured { facts = facts }
  where
  facts = case device.attachment of
    OnBranch b -> branchFacts
      { "loading-percent": fromMaybe 0.0 (Map.lookup b seen.loading)
      , "reclose-attempts-used": device.recloseAttemptsUsed
      }
    OnBus b -> busFacts
      { "voltage-percent": 100.0 * fromMaybe 0.0 (Map.lookup b seen.voltage)
      , "energised": Set.member b seen.energisedBuses
      }

-- =============================================================================
-- One device, one event
-- =============================================================================

-- | What a device's commands ask of the network. Applied after the whole wave
-- | (see README, "Simultaneous events").
data Action
  = OpenBy BranchId DeviceId
  | CloseBy BranchId DeviceId
  | ShedBy BusId DeviceId

type Delivered =
  { device :: Device
  , entries :: Array Entry
  , actions :: Array Action
  }

-- | Deliver one event. The artifact decides the outcome; a `Move` carries out
-- | the commands the artifact names, in order, and sets the new state's alarm.
-- | `Stay` and `Refuse` command nothing and leave the alarm running, exactly
-- | as `Glassbox.Drive` does.
deliver :: Milliseconds -> Observed -> EventId -> Device -> Delivered
deliver now seen event device = case stepped.outcome of
  Stay -> { device, entries: [], actions: [] }
  Refuse refusal ->
    { device
    , entries: [ DeviceRefused { time: now, device: device.id, from: device.state, event, refusal } ]
    , actions: []
    }
  Move _ ->
    let
      -- As `Glassbox.Drive.fire`: the alarm is resolved under the world the
      -- step saw, then the commands are carried out.
      armed = arm now world (device { state = next })
      carried = carryOut stepped.commands armed
      moved = carried.device
    in
      { device: moved
      , entries:
          [ DeviceMoved
              { time: now
              , device: device.id
              , from: device.state
              , event
              , to: next
              , commands: stepped.commands
              , alarm: moved.alarm
              }
          ]
      , actions: carried.actions
      }
  where
  world = worldFor seen device
  Tuple next stepped = step device.spec world device.state event

-- | Carry out commands in the order the artifact lists them. The reclose
-- | count changes at once; breaker and load commands become actions.
carryOut :: Array CommandId -> Device -> { device :: Device, actions :: Array Action }
carryOut commands device0 = foldl one { device: device0, actions: [] } commands
  where
  one acc command = case commandFor acc.device.attachment command, acc.device.attachment of
    Just OpenBreaker, OnBranch b -> acc { actions = Array.snoc acc.actions (OpenBy b acc.device.id) }
    Just CloseBreaker, OnBranch b -> acc { actions = Array.snoc acc.actions (CloseBy b acc.device.id) }
    Just ShedLoad, OnBus b -> acc { actions = Array.snoc acc.actions (ShedBy b acc.device.id) }
    Just CountRecloseAttempt, _ -> acc { device = acc.device { recloseAttemptsUsed = acc.device.recloseAttemptsUsed + 1 } }
    Just ResetRecloseCount, _ -> acc { device = acc.device { recloseAttemptsUsed = 0 } }
    -- Unreachable after `check`: a command the attachment has no word for.
    _, _ -> acc

-- | Set the alarm the device's current state asks for, replacing any other.
-- | Entering a state always cancels the previous state's deadline.
arm :: Milliseconds -> World -> Device -> Device
arm (Milliseconds now) world device = device { alarm = map pending (alarmFor device.spec world device.state) }
  where
  pending alarm =
    { due: Milliseconds (now + max 0 (round (alarm.after * fromMaybe 0.0 (alarm.clock >>= millisecondsPer))))
    , fires: alarm.fires
    }

-- =============================================================================
-- Waves
-- =============================================================================

-- | Deliver at most one event to each device, in declaration order, all
-- | against the same observed network. Which event a device gets is
-- | `chooseEvent`'s answer.
wave :: Milliseconds -> Observed -> (Device -> Maybe EventId) -> Array Device -> WaveResult
wave now seen chooseEvent devices = finish (foldl one { devices: Nil, entries: Nil, actions: Nil } devices)
  where
  one acc device = case chooseEvent device of
    Nothing -> acc { devices = device : acc.devices }
    Just event ->
      let
        delivered = deliver now seen event device
      in
        { devices: delivered.device : acc.devices
        , entries: List.reverse (List.fromFoldable delivered.entries) <> acc.entries
        , actions: List.reverse (List.fromFoldable delivered.actions) <> acc.actions
        }
  finish acc =
    { devices: Array.reverse (Array.fromFoldable acc.devices)
    , entries: Array.reverse (Array.fromFoldable acc.entries)
    , actions: Array.reverse (Array.fromFoldable acc.actions)
    }

type WaveResult =
  { devices :: Array Device
  , entries :: Array Entry
  , actions :: Array Action
  }

-- =============================================================================
-- The run
-- =============================================================================

type Sim =
  { now :: Milliseconds
  , devices :: Array Device
  , open :: Set BranchId
  , shed :: Set BusId
  , dirty :: Boolean
  , disturbance :: Maybe Disturbance
  , seen :: Observed
  , energisedBefore :: Maybe (Set BusId)
  , entries :: List Entry
  , frames :: List Frame
  , frameCount :: Int
  , steps :: Int
  , wavesThisInstant :: Int
  }

-- | Run the devices from the intact network, through the disturbance at
-- | time zero, until nothing is pending or a limit stops it.
-- |
-- | Always terminates: every iteration either uses one step of
-- | `limits.maxSteps`, or moves simulated time forward to a pending alarm,
-- | after which the next iteration uses a step. See README, "Termination".
simulate :: forall m. MonadRec m => Solver m -> Limits -> Prepared -> Disturbance -> m Timeline
simulate solver limits (Prepared prepared) disturbance = tailRecM loop started
  where
  zero = Milliseconds 0

  -- Time zero, before anything is solved: every machine enters its initial
  -- state, so its entry commands are owed (`Glassbox.Run.startCommands`), and
  -- its initial state's alarm is set.
  started =
    let
      -- As `Glassbox.Drive.start`: arm, then carry out the entry commands.
      begun = map (\d -> let c = carryOut (startCommands d.spec) (arm zero (worldFor nothingObserved d) d) in Tuple c.device c.actions) prepared.devices
      base =
        { now: zero
        , devices: map (\(Tuple d _) -> d) begun
        , open: Set.empty
        , shed: Set.empty
        , dirty: true
        , disturbance: Just disturbance
        , seen: nothingObserved
        , energisedBefore: Nothing
        , entries: Nil
        , frames: Nil
        , frameCount: 0
        , steps: 0
        , wavesThisInstant: 0
        }
    in
      applyActions (Array.concatMap (\(Tuple _ a) -> a) begun) base

  loop :: Sim -> m (Step Sim Timeline)
  loop sim
    | sim.steps >= limits.maxSteps = pure (Done (finish StepBudgetExhausted sim))
    | sim.dirty =
        if sim.wavesThisInstant >= limits.maxWavesPerInstant then pure (Done (finish InstantUnstable sim))
        else do
          result <- solver { openBranches: Array.fromFoldable sim.open, shedBuses: Array.fromFoldable sim.shed }
          pure case result of
            NotSolved why -> Done (finish (SolverFailed why) sim)
            Solved solution -> case observe sim solution of
              Left why -> Done (finish (SolverFailed why) sim)
              Right seen -> Loop (refresh (record seen sim))
    | Just d <- sim.disturbance = pure (Loop (disturb d sim))
    | Array.any (isDue sim.now) sim.devices =
        if sim.wavesThisInstant >= limits.maxWavesPerInstant then pure (Done (finish InstantUnstable sim))
        else pure (Loop (alarms sim))
    | otherwise = pure case nextDue sim.devices of
        Nothing -> Done (finish Settled sim)
        Just t
          | t > limits.horizon -> Done (finish HorizonReached sim)
          | otherwise -> Loop (sim { now = t, wavesThisInstant = 0 })

  isDue now device = maybe false (\a -> a.due <= now) device.alarm

  nextDue devices = Array.head (Array.sort (Array.mapMaybe (map _.due <<< _.alarm) devices))

  counted sim = sim { steps = sim.steps + 1, wavesThisInstant = sim.wavesThisInstant + 1 }

  -- A solve: every device that listens is told the new loading or voltage.
  refresh sim =
    applyWave (wave sim.now sim.seen (\d -> if d.listensForRefresh then Just (refreshEvent d.attachment) else Nothing) sim.devices)
      (counted sim { dirty = false })

  -- The disturbance: the host opens the branches, then tells their devices.
  disturb d sim =
    let
      forced = Array.filter (\b -> Set.member b prepared.branchIds) d.forcedOut
      opened = foldl (\s b -> openBranch b ByDisturbance s) (sim { disturbance = Nothing }) forced
      chosen device = case device.attachment of
        OnBranch b | device.listensForForcedOpen && Array.elem b forced -> Just forcedOpenEvent
        _ -> Nothing
    in
      applyWave (wave sim.now sim.seen chosen opened.devices) (counted opened)

  -- Every alarm due now fires, each against the same observed network.
  alarms sim =
    let
      dueNow device = case device.alarm of
        Just a | a.due <= sim.now -> Just a.fires
        _ -> Nothing
      fired = map (\device -> Tuple (dueNow device) (if isDue sim.now device then device { alarm = Nothing } else device)) sim.devices
      cleared = map (\(Tuple _ d) -> d) fired
      events = Map.fromFoldable (Array.mapMaybe (\(Tuple e d) -> map (Tuple d.id) e) fired)
    in
      applyWave (wave sim.now sim.seen (\d -> Map.lookup d.id events) cleared) (counted sim { devices = cleared })

  applyWave w sim = applyActions w.actions (sim { devices = w.devices, entries = prepend w.entries sim.entries })

  record seen sim =
    let
      frame = frameOf sim.now sim.frameCount seen sim
      before = fromMaybe seen.energisedBuses sim.energisedBefore
      died = Set.difference before seen.energisedBuses
      revived = Set.difference seen.energisedBuses before
      changes =
        (if Set.isEmpty died then [] else [ BusesDeenergised { time: sim.now, buses: Array.fromFoldable died, megawatts: unservedBy sim.shed died } ])
          <> (if Set.isEmpty revived then [] else [ BusesReenergised { time: sim.now, buses: Array.fromFoldable revived, megawatts: unservedBy sim.shed revived } ])
    in
      sim
        { seen = seen
        , energisedBefore = Just seen.energisedBuses
        , frames = frame : sim.frames
        , frameCount = sim.frameCount + 1
        , entries = prepend ([ PowerFlowSolved { time: sim.now, frame: sim.frameCount } ] <> changes) sim.entries
        }

  -- Demand at these buses not already shed.
  unservedBy shed buses = sum (map (\b -> maybe 0.0 (\decl -> decl.demandMw - (if Set.member b shed then decl.sheddableMw else 0.0)) (Map.lookup b prepared.buses)) (Array.fromFoldable buses))

  observe sim solution = observeWith prepared.network sim.open solution

  frameOf now index seen sim =
    let
      branches = map
        ( \b ->
            { branch: b.id
            , closed: not (Set.member b.id sim.open)
            , energised: Map.member b.id seen.loading
            , loadingPercent: fromMaybe 0.0 (Map.lookup b.id seen.loading)
            }
        )
        prepared.network.branches
      buses = map
        ( \b ->
            let
              energised = Set.member b.id seen.energisedBuses
              isShed = Set.member b.id sim.shed
            in
              { bus: b.id
              , energised
              , shed: isShed
              , voltagePu: fromMaybe 0.0 (Map.lookup b.id seen.voltage)
              , servedMw: if energised then b.demandMw - (if isShed then b.sheddableMw else 0.0) else 0.0
              }
        )
        prepared.network.buses
      shedMw = sum (map (\b -> if Set.member b.id sim.shed then b.sheddableMw else 0.0) prepared.network.buses)
      servedMw = sum (map _.servedMw buses)
      lostMw = sum (map (\b -> if Set.member b.id seen.energisedBuses then 0.0 else b.demandMw - (if Set.member b.id sim.shed then b.sheddableMw else 0.0)) prepared.network.buses)
    in
      { index, time: now, branches, buses, servedMw, shedMw, lostMw }

  finish termination sim =
    { entries: Array.reverse (Array.fromFoldable sim.entries)
    , frames: Array.reverse (Array.fromFoldable sim.frames)
    , termination
    , final:
        { time: sim.now
        , devices: map (\d -> { device: d.id, state: d.state, recloseAttemptsUsed: d.recloseAttemptsUsed }) sim.devices
        , openBranches: Array.fromFoldable sim.open
        , shedBuses: Array.fromFoldable sim.shed
        , deenergisedBuses: Array.filter (\b -> not (Set.member b sim.seen.energisedBuses)) (map _.id prepared.network.buses)
        }
    }

  applyActions :: Array Action -> Sim -> Sim
  applyActions actions sim0 = foldl one sim0 actions
    where
    one sim = case _ of
      OpenBy b d -> openBranch b (ByDevice d) sim
      CloseBy b d ->
        if Set.member b sim.open then sim
          { open = Set.delete b sim.open
          , dirty = true
          , entries = BranchClosed { time: sim.now, branch: b, cause: ByDevice d } : sim.entries
          }
        else sim
      ShedBy bus d ->
        if Set.member bus sim.shed then sim
        else sim
          { shed = Set.insert bus sim.shed
          , dirty = true
          , entries = LoadShed { time: sim.now, bus, device: d, megawatts: maybe 0.0 _.sheddableMw (Map.lookup bus prepared.buses) } : sim.entries
          }

  -- Opening an open branch changes nothing and records nothing.
  openBranch b cause sim =
    if Set.member b sim.open then sim
    else sim
      { open = Set.insert b sim.open
      , dirty = true
      , entries = BranchOpened { time: sim.now, branch: b, cause } : sim.entries
      }

  prepend :: Array Entry -> List Entry -> List Entry
  prepend new old = List.reverse (List.fromFoldable new) <> old

-- =============================================================================
-- Energisation, and reading a solution
-- =============================================================================

-- | The buses joined to a slack bus by closed branches. This, and not the
-- | solver, decides what is energised (README, "Islands").
energisedFrom :: Network -> Set BranchId -> Set BusId
energisedFrom network open = grow (Set.fromFoldable slack) (List.fromFoldable slack)
  where
  slack = map _.id (Array.filter _.slack network.buses)
  closed = Array.filter (\b -> not (Set.member b.id open)) network.branches
  neighbours :: Map BusId (Array BusId)
  neighbours = foldl
    (\m b -> Map.insertWith (<>) b.fromBus [ b.toBus ] (Map.insertWith (<>) b.toBus [ b.fromBus ] m))
    Map.empty
    closed

  grow :: Set BusId -> List BusId -> Set BusId
  grow reached = case _ of
    Nil -> reached
    bus : rest ->
      let
        fresh = Array.filter (\n -> not (Set.member n reached)) (fromMaybe [] (Map.lookup bus neighbours))
      in
        grow (foldl (flip Set.insert) reached fresh) (List.fromFoldable fresh <> rest)

-- | What the devices are told, from a solution. The solver must answer for
-- | every energised branch and bus; it is not asked about the rest.
observeWith :: Network -> Set BranchId -> Solution -> Either String Observed
observeWith network open solution = do
  loading <- traverse branchLoading energisedBranches
  voltage <- traverse busVoltage (Array.filter (\b -> Set.member b energised) (map _.id network.buses))
  pure
    { energisedBuses: energised
    , loading: Map.fromFoldable loading
    , voltage: Map.fromFoldable voltage
    }
  where
  energised = energisedFrom network open
  energisedBranches = Array.filter (\b -> not (Set.member b.id open) && Set.member b.fromBus energised) network.branches
  loadings = Map.fromFoldable (map (\r -> Tuple r.branch r.loadingPercent) solution.branches)
  voltages = Map.fromFoldable (map (\r -> Tuple r.bus r.voltagePu) solution.buses)

  branchLoading b = case Map.lookup b.id loadings of
    Just l -> Right (Tuple b.id l)
    Nothing -> Left ("the solver gave no loading for energised branch " <> showBranch b.id)

  busVoltage b = case Map.lookup b voltages of
    Just v -> Right (Tuple b v)
    Nothing -> Left ("the solver gave no voltage for energised bus " <> showBus b)

  showBranch (BranchId i) = show i
  showBus (BusId i) = show i
