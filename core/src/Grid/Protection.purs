-- | The protection simulation (`devices/`) wired to the exhibit: which
-- | devices sit where, what network they see, and the solver they ask.
-- |
-- | FFI-free. `Grid.Devices.Simulation` is handed a solver over a topology;
-- | this module builds that solver from the analysis's own (`Grid.Solver`),
-- | so the simulation runs against pandapower on Python and against a
-- | recorded transcript on JavaScript, as the rest of the analysis does.
-- |
-- | What the devices do is in their artifacts (`devices/machines/*.json`).
-- | What is decided here is the layout: an overcurrent relay on every
-- | branch, and, unless the request says otherwise, an under-voltage relay on
-- | every bus with load, each with the artifact's defaults overridden by the
-- | request's settings.
module Grid.Protection
  ( Machines
  , machineFile
  , machinesFrom
  , configOrders
  , SettingKind(..)
  , SettingRule
  , settingRules
  , ruleFor
  , maximumDurationMs
  , maximumCount
  , maximumPercent
  , orderProblems
  , ProtectionParameters
  , DeviceSlot
  , deviceSlots
  , protectionNetwork
  , protectionSolver
  , apiLimits
  , protect
  , ready
  , describeProblem
  , showNumber
  , withinBounds
  ) where

import Prelude

import Control.Monad.Rec.Class (class MonadRec)
import Data.Array as Array
import Data.Either (Either(..))
import Data.Foldable (foldl)
import Data.Int (toNumber)
import Data.Int as Int
import Data.Map as Map
import Data.Maybe (Maybe(..), maybe)
import Data.Newtype (unwrap)
import Data.Number (abs, isFinite)
import Data.String (joinWith)
import Data.Tuple (Tuple(..))
import Glassbox.Codec.JSON (parseSpec)
import Glassbox.Spec (ConfigId(..), Spec, Value(..))
import Grid.Api (DeviceLayout, MachineId, ProtectionReport, Setting, SettingScope(..), machineIdOf, overcurrentRelay, underVoltageShedding)
import Grid.Devices.Simulation (checkDisturbance, configOrderProblems, prepareWith, simulate)
import Grid.Devices.Types (Attachment(..), ConfigOrder, DeviceDecl, DeviceId(..), Limits, Milliseconds(..), Network, Problem(..), SolveResult(..), defaultLimits)
import Grid.Devices.Types as Devices
import Grid.Dispatch (operatingPoint, withBranchesOut, withBusesShed)
import Grid.Network (loadAtBuses)
import Grid.Solver (CaseData, Solver, SolveSpec, branchElements, branchIdOf)
import Grid.Types (BranchId, BranchKind(..), LoadFactor)

-- | The two artifacts the layout uses, decoded.
type Machines = { overcurrent :: Spec, underVoltage :: Spec }

-- | The file a machine is read from: `<id>.json` in the machines directory.
machineFile :: MachineId -> String
machineFile id = unwrap id <> ".json"

-- | Decode the two artifacts from their text, and check each is the machine
-- | it is filed as. A failure here stops the server: a relay that does not
-- | decode is not a relay with default behaviour.
machinesFrom :: { overcurrent :: String, underVoltage :: String } -> Either String Machines
machinesFrom texts = do
  overcurrent <- decoded overcurrentRelay texts.overcurrent
  underVoltage <- decoded underVoltageShedding texts.underVoltage
  pure { overcurrent, underVoltage }
  where
  decoded expected text = case parseSpec text of
    Left why -> Left (machineFile expected <> " does not decode: " <> why)
    Right spec
      | machineIdOf spec == expected -> Right spec
      | otherwise -> Left (machineFile expected <> " holds the machine " <> show spec.id)

-- | The orders the two relays' configs must keep, which their artifacts
-- | cannot state (Glassbox has no invariant between configs:
-- | `upstream/glassbox-format-gaps.md`). Each relay has hysteresis: it picks
-- | up at one threshold and drops out at another. If the two cross, a relay
-- | can pick up on one solve, drop out on the next, and rest closed with its
-- | loading past its pick-up in a run that says it settled
-- | (`reviews/2026-11-30-opus-rework.md`, R1).
-- |
-- | - The overcurrent relay picks up at or above `pickup-percent` and drops
-- |   out below `dropout-percent`: drop-out below pick-up.
-- | - The under-voltage relay picks up below `pickup-percent` and drops out
-- |   at or above `dropout-percent`: pick-up below drop-out.
configOrders :: Array ConfigOrder
configOrders =
  [ { machine: unwrap overcurrentRelay, smaller: ConfigId "dropout-percent", larger: ConfigId "pickup-percent" }
  , { machine: unwrap underVoltageShedding, smaller: ConfigId "pickup-percent", larger: ConfigId "dropout-percent" }
  ]

-- | What a config's number means, which fixes the range a request may set
-- | it to. A closed set: every config of both machines has a rule
-- | (`settingRules`), and `ready` refuses to start if one does not.
data SettingKind
  = Duration -- milliseconds, from 0 to `maximumDurationMs`
  | Count -- a whole number, from 0 to `maximumCount`
  | Percent -- a threshold, from 0 to `maximumPercent`
  | Switch -- true or false

derive instance eqSettingKind :: Eq SettingKind

type SettingRule = { machine :: MachineId, config :: ConfigId, kind :: SettingKind }

settingRules :: Array SettingRule
settingRules =
  [ rule overcurrentRelay "pickup-percent" Percent
  , rule overcurrentRelay "dropout-percent" Percent
  , rule overcurrentRelay "trip-delay-ms" Duration
  , rule overcurrentRelay "dead-time-ms" Duration
  , rule overcurrentRelay "reclaim-ms" Duration
  , rule overcurrentRelay "reclose-attempts" Count
  , rule underVoltageShedding "pickup-percent" Percent
  , rule underVoltageShedding "dropout-percent" Percent
  , rule underVoltageShedding "shed-delay-ms" Duration
  , rule underVoltageShedding "shed-on-dead-bus" Switch
  ]
  where
  rule machine config kind = { machine, config: ConfigId config, kind }

ruleFor :: MachineId -> ConfigId -> Maybe SettingRule
ruleFor machine config = Array.find (\r -> r.machine == machine && r.config == config) settingRules

-- | The bounds, chosen so that no sum the simulation computes in `Int` can
-- | reach 2^31, where JavaScript's `Int` wraps and Python's does not
-- | (`upstream/pythia-int32-wrap-case.md`). The arithmetic:
-- |
-- | - An alarm falls due at `now + round (after × 1 ms)`
-- |   (`Grid.Devices.Simulation.arm`). Simulated time only moves to a due
-- |   time at or before the horizon, so `now` ≤ 600 000 ms (ten minutes,
-- |   `apiLimits.horizon`), and `after` ≤ `maximumDurationMs`, an hour. So a
-- |   due time is at most 600 000 + 3 600 000 = 4 200 000 ms.
-- | - The reclose count and the frame index each grow by at most one a step,
-- |   and a run has at most `apiLimits.maxSteps` = 200 steps.
-- | - 2^31 − 1 = 2 147 483 647, five hundred times the largest of these.
-- |   The horizon could rise to 2 147 483 647 − 3 600 000 = 2 143 883 647 ms
-- |   before a due time could wrap; `ready` checks that it has not.
maximumDurationMs :: Number
maximumDurationMs = 3600000.0

-- | Ten reclose attempts: more than any scheme uses (one to three is
-- | usual), and enough to show a relay that never gives up.
maximumCount :: Number
maximumCount = 10.0

-- | A threshold in percent of rating or of nominal voltage.
maximumPercent :: Number
maximumPercent = 1000.0

-- | Devices whose settings break `configOrders`, with the run's settings
-- | applied over the defaults, as the simulation will configure them.
orderProblems :: Machines -> CaseData -> ProtectionParameters -> Array Problem
orderProblems machines caseData parameters = configOrderProblems configOrders (declsFor machines caseData parameters)

-- | A request, checked (`Grid.Request.protectionRequestIn`): the branches
-- | taken out at time zero, each once, all of them branches of the case.
type ProtectionParameters =
  { forcedOut :: Array BranchId
  , loadFactor :: LoadFactor
  , underVoltage :: Boolean
  , settings :: Array Setting
  }

-- | Where a device sits, before any settings: its id, its machine, what it
-- | is attached to. The same at every load factor, so a request's settings
-- | can be checked against it before anything is solved.
type DeviceSlot = { id :: DeviceId, machine :: Spec, attachment :: Attachment }

-- | An overcurrent relay on every in-service branch (`oc-<branch>`), in
-- | branch order; then, with `underVoltage`, an under-voltage relay on every
-- | bus whose loads in service draw power (`uv-<bus>`), in bus order.
deviceSlots :: Machines -> CaseData -> Boolean -> Array DeviceSlot
deviceSlots machines caseData underVoltage = relays <> (if underVoltage then sheds else [])
  where
  relays = map
    (\branch -> { id: DeviceId ("oc-" <> show (unwrap branch)), machine: machines.overcurrent, attachment: OnBranch branch })
    (map _.id (branchesOf caseData))
  sheds = map
    (\bus -> { id: DeviceId ("uv-" <> show (unwrap bus)), machine: machines.underVoltage, attachment: OnBus bus })
    (Array.filter hasLoad (map _.index caseData.buses))
  hasLoad bus = Array.any (\l -> l.inService && l.bus == bus && l.pMw > 0.0) caseData.loads

-- | In-service branches as the simulation knows them: lines, then
-- | transformers, in table order.
branchesOf :: CaseData -> Array Devices.BranchDecl
branchesOf caseData =
  map (\l -> { id: branchIdOf { kind: Line, index: l.index }, fromBus: l.fromBus, toBus: l.toBus })
    (Array.filter _.inService caseData.lines)
    <> map (\t -> { id: branchIdOf { kind: Transformer, index: t.index }, fromBus: t.hvBus, toBus: t.lvBus })
      (Array.filter _.inService caseData.transformers)

-- | The network the devices see at an operating point. A slack bus holds an
-- | in-service external grid, as pandapower's references are; its demand is
-- | the load set there; all of it is sheddable, because the seam takes a
-- | bus's loads out whole (`Grid.Dispatch.withBusesShed`).
protectionNetwork :: CaseData -> SolveSpec -> Network
protectionNetwork caseData spec =
  { buses: map
      ( \b ->
          let
            demand = loadAtBuses spec [ b.index ]
          in
            { id: b.index, slack: Array.elem b.index slackBuses, demandMw: demand, sheddableMw: demand }
      )
      caseData.buses
  , branches: branchesOf caseData
  }
  where
  slackBuses = map _.bus (Array.filter _.inService caseData.externalGrids)

-- | The simulation's solver, over the analysis's: from the operating point,
-- | open the branches and shed the buses the topology names, and ask for the
-- | narrow answer (`flows`). A result that is not a number (a dead island)
-- | is left out; the simulation decides energisation itself and asks only
-- | about what is energised.
protectionSolver :: forall m. Functor m => Solver m -> CaseData -> SolveSpec -> Devices.Solver m
protectionSolver solver caseData base topology = map answer (solver.flows spec)
  where
  spec = withBusesShed topology.shedBuses
    (withBranchesOut (Array.filter (\e -> Array.elem (branchIdOf e) topology.openBranches) (branchElements caseData)) base)
  lineIds = map (\l -> branchIdOf { kind: Line, index: l.index }) caseData.lines
  transformerIds = map (\t -> branchIdOf { kind: Transformer, index: t.index }) caseData.transformers
  answer flows
    | not flows.converged = NotSolved "the power flow did not converge"
    | otherwise = Solved
        { branches: loadings lineIds flows.lineLoadingPercent <> loadings transformerIds flows.transformerLoadingPercent
        , buses: Array.catMaybes
            (Array.zipWith (\b v -> map (\voltagePu -> { bus: b.index, voltagePu }) v) caseData.buses flows.busVoltagePu)
        }
  loadings ids values = Array.catMaybes
    (Array.zipWith (\branch v -> map (\loadingPercent -> { branch, loadingPercent }) v) ids values)

-- | The simulation's own limits, with a step budget an HTTP request can
-- | afford. A step is a wave or a solve; at about 20 ms a solve on case30,
-- | 200 steps is a few seconds at most. A run that would go on longer stops
-- | with `step-budget-exhausted` and says so.
apiLimits :: Limits
apiLimits = defaultLimits { maxSteps = 200 }

-- | Each device's settings: the request's settings for its machine, then
-- | those for the device itself, the later winning; one per config, in
-- | config-id order.
settingsFor :: Array Setting -> DeviceSlot -> Array (Tuple ConfigId Value)
settingsFor settings slot =
  Map.toUnfoldable (foldl (\m s -> Map.insert s.config s.value m) Map.empty (machineWide <> ownOnly))
  where
  machineWide = Array.filter (\s -> s.scope == EveryDeviceOf (machineIdOf slot.machine)) settings
  ownOnly = Array.filter (\s -> s.scope == OneDevice slot.id) settings

-- | Run the protection simulation for a checked request. `Left` means the
-- | layout itself is unrunnable (`Grid.Devices.Simulation.prepare`), which is
-- | the exhibit's fault, not the request's.
protect
  :: forall m
   . MonadRec m
  => Solver m
  -> Machines
  -> CaseData
  -> ProtectionParameters
  -> m (Either (Array Problem) ProtectionReport)
protect solver machines caseData parameters =
  case prepareWith configOrders network decls of
    Left problems -> pure (Left problems)
    Right prepared -> case checkDisturbance prepared disturbance of
      [] -> do
        timeline <- simulate (protectionSolver solver caseData base) apiLimits prepared disturbance
        pure $ Right
          { caseName: caseData.name
          , loadFactor: parameters.loadFactor
          , forcedOut: parameters.forcedOut
          , underVoltage: parameters.underVoltage
          , machines: [ machines.overcurrent, machines.underVoltage ]
          , devices: layouts
          , timeline
          }
      problems -> pure (Left problems)
  where
  base = operatingPoint caseData parameters.loadFactor
  network = protectionNetwork caseData base
  disturbance = { forcedOut: parameters.forcedOut }
  placed = placedFor machines caseData parameters
  decls = declsFor machines caseData parameters

  layouts :: Array DeviceLayout
  layouts = map
    ( \(Tuple slot settings) ->
        { id: slot.id
        , machine: machineIdOf slot.machine
        , attachment: slot.attachment
        , settings: map (\(Tuple config value) -> { config, value }) settings
        }
    )
    placed

-- | Each device with its settings, in layout order.
placedFor :: Machines -> CaseData -> ProtectionParameters -> Array (Tuple DeviceSlot (Array (Tuple ConfigId Value)))
placedFor machines caseData parameters =
  map (\slot -> Tuple slot (settingsFor parameters.settings slot)) (deviceSlots machines caseData parameters.underVoltage)

declsFor :: Machines -> CaseData -> ProtectionParameters -> Array DeviceDecl
declsFor machines caseData parameters =
  map (\(Tuple slot settings) -> { id: slot.id, machine: slot.machine, attachment: slot.attachment, settings })
    (placedFor machines caseData parameters)

-- | The default layout on the case, checked once at start-up: every device
-- | where it should be, every machine runnable by this host, every config
-- | of both machines covered by a rule and its default inside that rule's
-- | bounds, the defaults in the orders `configOrders` asks for, and the
-- | horizon low enough that no due time can wrap. The server does not start
-- | on `Left`.
ready :: Machines -> CaseData -> LoadFactor -> Either String Unit
ready machines caseData loadFactor = do
  unless (Array.null uncovered) (Left ("configs with no rule in Grid.Protection.settingRules: " <> joinWith ", " uncovered))
  unless (Array.null outOfBounds) (Left ("defaults outside their rule's bounds: " <> joinWith ", " outOfBounds))
  unless (horizonMs + maximumDurationMs < 2147483647.0) (Left "the horizon plus the longest delay would not fit in a 32-bit Int")
  case prepareWith configOrders (protectionNetwork caseData (operatingPoint caseData loadFactor)) decls of
    Left problems -> Left (joinWith "; " (map describeProblem problems))
    Right _ -> Right unit
  where
  Milliseconds horizonInt = apiLimits.horizon
  horizonMs = toNumber horizonInt
  configs = Array.concatMap (\spec -> map (\c -> { machine: machineIdOf spec, config: c }) spec.config) [ machines.overcurrent, machines.underVoltage ]
  named c = unwrap c.machine <> " " <> unwrapConfig c.config.id
  uncovered = map named (Array.filter (\c -> ruleFor c.machine c.config.id == Nothing) configs)
  outOfBounds = map named (Array.filter (\c -> maybe false (\r -> not (withinBounds r.kind c.config.default)) (ruleFor c.machine c.config.id)) configs)
  unwrapConfig (ConfigId c) = c
  decls = map (\slot -> { id: slot.id, machine: slot.machine, attachment: slot.attachment, settings: [] })
    (deviceSlots machines caseData true)

describeProblem :: Problem -> String
describeProblem = case _ of
  UnknownBranch device branch -> unwrap device <> " is on branch " <> show (unwrap branch) <> ", which the case does not have"
  UnknownBus device bus -> unwrap device <> " is on bus " <> show (unwrap bus) <> ", which the case does not have"
  DuplicateDevice device -> "two devices are called " <> unwrap device
  MachineRejected device why -> unwrap device <> "'s machine is rejected by Glassbox's lints: " <> why
  CommandsNotHonoured device names -> unwrap device <> "'s machine has commands the host cannot carry out: " <> joinWith ", " names
  FactsNotSupplied device names -> unwrap device <> "'s machine reads facts the host does not supply: " <> joinWith ", " names
  EventsNotSent device names -> unwrap device <> "'s machine waits for events nothing sends: " <> joinWith ", " names
  ClockNotKept device why -> unwrap device <> "'s machine keeps a clock the host does not: " <> why
  UnknownSetting device config -> unwrap device <> " has no setting " <> show config
  ConfigOutOfOrder device o -> unwrap device <> ": " <> configText o.smaller <> " " <> valueText o.smallerValue
    <> " is not below " <> configText o.larger <> " " <> valueText o.largerValue
  NoSlackBus -> "the network has no slack bus"
  ForcedOutUnknown branch -> "no such branch: " <> show (unwrap branch)
  where
  configText (ConfigId c) = c
  valueText = case _ of
    VNumber n -> showNumber n
    VBoolean b -> show b
    VString t -> show t

-- | A setting's number as a person would write it: 90, not 90.0.
showNumber :: Number -> String
showNumber n = if abs n < 2147483647.0 && toNumber (Int.round n) == n then show (Int.round n) else show n

-- | Whether a value lies inside its kind's bounds. A number must be finite.
withinBounds :: SettingKind -> Value -> Boolean
withinBounds kind value = case kind, value of
  Duration, VNumber n -> isFinite n && n >= 0.0 && n <= maximumDurationMs
  Count, VNumber n -> isFinite n && n >= 0.0 && n <= maximumCount && toNumber (Int.round n) == n
  Percent, VNumber n -> isFinite n && n >= 0.0 && n <= maximumPercent
  Switch, VBoolean _ -> true
  _, _ -> false
