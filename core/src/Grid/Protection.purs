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
  , overcurrentMachine
  , underVoltageMachine
  , machinesFrom
  , ProtectionParameters
  , DeviceSlot
  , deviceSlots
  , protectionNetwork
  , protectionSolver
  , apiLimits
  , protect
  , ready
  , describeProblem
  ) where

import Prelude

import Control.Monad.Rec.Class (class MonadRec)
import Data.Array as Array
import Data.Either (Either(..))
import Data.Foldable (foldl)
import Data.Map as Map
import Data.Newtype (unwrap)
import Data.String (joinWith)
import Data.Tuple (Tuple(..))
import Glassbox.Codec.JSON (parseSpec)
import Glassbox.Spec (ConfigId, Spec, Value)
import Grid.Api (DeviceLayout, ProtectionReport, Setting, SettingScope(..))
import Grid.Devices.Simulation (checkDisturbance, prepare, simulate)
import Grid.Devices.Types (Attachment(..), DeviceDecl, DeviceId(..), Limits, Network, Problem(..), SolveResult(..), defaultLimits)
import Grid.Devices.Types as Devices
import Grid.Dispatch (operatingPoint, withBranchesOut, withBusesShed)
import Grid.Network (loadAtBuses)
import Grid.Solver (CaseData, Solver, SolveSpec, branchElements, branchIdOf)
import Grid.Types (BranchId, BranchKind(..), LoadFactor)

-- | The two artifacts the layout uses, decoded.
type Machines = { overcurrent :: Spec, underVoltage :: Spec }

-- | The artifacts' `id`s. The API reads `<id>.json` from the machines
-- | directory.
overcurrentMachine :: String
overcurrentMachine = "overcurrent-relay"

underVoltageMachine :: String
underVoltageMachine = "under-voltage-shedding"

-- | Decode the two artifacts from their text, and check each is the machine
-- | it is filed as. A failure here stops the server: a relay that does not
-- | decode is not a relay with default behaviour.
machinesFrom :: { overcurrent :: String, underVoltage :: String } -> Either String Machines
machinesFrom texts = do
  overcurrent <- decoded overcurrentMachine texts.overcurrent
  underVoltage <- decoded underVoltageMachine texts.underVoltage
  pure { overcurrent, underVoltage }
  where
  decoded expected text = case parseSpec text of
    Left why -> Left (expected <> ".json does not decode: " <> why)
    Right spec
      | spec.id == expected -> Right spec
      | otherwise -> Left (expected <> ".json holds the machine " <> show spec.id)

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
  machineWide = Array.filter (\s -> s.scope == EveryDeviceOf slot.machine.id) settings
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
  case prepare network decls of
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
  placed = map (\slot -> Tuple slot (settingsFor parameters.settings slot)) (deviceSlots machines caseData parameters.underVoltage)

  decls :: Array DeviceDecl
  decls = map (\(Tuple slot settings) -> { id: slot.id, machine: slot.machine, attachment: slot.attachment, settings }) placed

  layouts :: Array DeviceLayout
  layouts = map
    ( \(Tuple slot settings) ->
        { id: slot.id
        , machine: slot.machine.id
        , attachment: slot.attachment
        , settings: map (\(Tuple config value) -> { config, value }) settings
        }
    )
    placed

-- | The default layout on the case, checked once at start-up: every device
-- | where it should be, every machine runnable by this host. The server does
-- | not start on `Left`.
ready :: Machines -> CaseData -> LoadFactor -> Either String Unit
ready machines caseData loadFactor =
  case prepare (protectionNetwork caseData (operatingPoint caseData loadFactor)) decls of
    Left problems -> Left (joinWith "; " (map describeProblem problems))
    Right _ -> Right unit
  where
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
  NoSlackBus -> "the network has no slack bus"
  ForcedOutUnknown branch -> "no such branch: " <> show (unwrap branch)
