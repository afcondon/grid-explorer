-- | The vocabulary of the protection simulation.
-- |
-- | FFI-free. Nothing here knows what pandapower is, and nothing here knows
-- | what a relay is: a device is a Glassbox `Spec` attached to a branch or a
-- | bus, and what it does is in the artifact.
-- |
-- | `BranchId` and `BusId` are defined here, the lowest layer, and the
-- | exhibit's contract (`Grid.Types`) re-exports them, so one branch has one
-- | type everywhere. A branch is the exhibit's line id, transformers at
-- | their +1000 offset; a bus is pandapower's bus index.
module Grid.Devices.Types
  ( BranchId(..)
  , BusId(..)
  , DeviceId(..)
  , Milliseconds(..)
  , BusDecl
  , BranchDecl
  , Network
  , Attachment(..)
  , DeviceDecl
  , ConfigOrder
  , Topology
  , BranchResult
  , BusResult
  , Solution
  , SolveResult(..)
  , Solver
  , Disturbance
  , Limits
  , defaultLimits
  , Cause(..)
  , Entry(..)
  , PendingAlarm
  , entryTime
  , BranchFrame
  , BusFrame
  , Frame
  , DeviceFinal
  , FinalState
  , Termination(..)
  , Timeline
  , Problem(..)
  ) where

import Prelude

import Data.Maybe (Maybe)
import Data.Newtype (class Newtype)
import Data.Tuple (Tuple)
import Glassbox.Spec (CommandId, ConfigId, EventId, RefusalId, Spec, StateId, Value)

-- =============================================================================
-- Identifiers
-- =============================================================================

newtype BranchId = BranchId Int

derive instance newtypeBranchId :: Newtype BranchId _
derive newtype instance eqBranchId :: Eq BranchId
derive newtype instance ordBranchId :: Ord BranchId
derive newtype instance showBranchId :: Show BranchId

newtype BusId = BusId Int

derive instance newtypeBusId :: Newtype BusId _
derive newtype instance eqBusId :: Eq BusId
derive newtype instance ordBusId :: Ord BusId
derive newtype instance showBusId :: Show BusId

-- | A device's name, chosen by whoever lays the devices out ("oc-12",
-- | "uv-7"). Opaque here.
newtype DeviceId = DeviceId String

derive instance newtypeDeviceId :: Newtype DeviceId _
derive newtype instance showDeviceId :: Show DeviceId
derive newtype instance eqDeviceId :: Eq DeviceId
derive newtype instance ordDeviceId :: Ord DeviceId

-- | Simulated time since the disturbance. Not wall-clock: the simulation
-- | jumps from one deadline to the next.
newtype Milliseconds = Milliseconds Int

derive instance newtypeMilliseconds :: Newtype Milliseconds _
derive newtype instance eqMilliseconds :: Eq Milliseconds
derive newtype instance ordMilliseconds :: Ord Milliseconds

-- =============================================================================
-- The network, as the simulation needs to know it
-- =============================================================================

-- | `slack` marks a bus that holds a source of voltage (pandapower's
-- | `ext_grid`). A bus is energised when a path of closed branches joins it to
-- | a slack bus, and in no other case. See README, "Islands".
-- |
-- | `sheddableMw` is the part of `demandMw` an under-voltage relay on this bus
-- | disconnects. It is a fact about the bus, not the relay, so the relay's
-- | artifact only asks for "shed-load" and the host knows how much.
type BusDecl =
  { id :: BusId
  , slack :: Boolean
  , demandMw :: Number
  , sheddableMw :: Number
  }

type BranchDecl =
  { id :: BranchId
  , fromBus :: BusId
  , toBus :: BusId
  }

type Network =
  { buses :: Array BusDecl
  , branches :: Array BranchDecl
  }

-- =============================================================================
-- Devices
-- =============================================================================

-- | What a device watches and acts on. The attachment fixes the host's
-- | vocabulary for that device: a branch device is told its branch's loading
-- | and may open and close its breaker; a bus device is told its bus's voltage
-- | and may shed its load. `Grid.Devices.Host` holds the two vocabularies.
data Attachment
  = OnBranch BranchId
  | OnBus BusId

derive instance eqAttachment :: Eq Attachment

-- | One device: a machine, where it sits, and its settings.
-- |
-- | `settings` override the artifact's config defaults for this device only
-- | (a longer trip delay on one line, no reclose on another). They are config
-- | in Glassbox's sense: they reshape the machine and do not change during a
-- | run.
type DeviceDecl =
  { id :: DeviceId
  , machine :: Spec
  , attachment :: Attachment
  , settings :: Array (Tuple ConfigId Value)
  }

-- | Two of a machine's configs that must stay in order, for every device
-- | that runs it: `smaller` below `larger`, after the device's settings are
-- | applied over the artifact's defaults. A relay with hysteresis needs one
-- | (it picks up at one threshold and drops out at another, and the two must
-- | not cross), and Glassbox's format has no way to say so in the artifact.
-- | So whoever lays the devices out says it here, as data, and `prepare`
-- | refuses a layout that breaks it; this package still knows nothing of
-- | what the configs mean.
type ConfigOrder =
  { machine :: String
  , smaller :: ConfigId
  , larger :: ConfigId
  }

-- =============================================================================
-- The solver interface
-- =============================================================================

-- | What the simulation asks the solver to solve. Both arrays are sorted and
-- | hold no duplicates.
type Topology =
  { openBranches :: Array BranchId
  , shedBuses :: Array BusId
  }

type BranchResult = { branch :: BranchId, loadingPercent :: Number }

type BusResult = { bus :: BusId, voltagePu :: Number }

-- | What the solver answers. It must give a result for every **energised**
-- | branch and bus; results for de-energised ones are ignored, so a solver
-- | may report anything there, NaN included. The simulation decides
-- | energisation itself, from the topology (see README, "Islands").
type Solution =
  { branches :: Array BranchResult
  , buses :: Array BusResult
  }

-- | A power flow can fail to converge, and after a cascade it often does.
-- | That is an answer, not an exception: the simulation stops and says so.
data SolveResult
  = Solved Solution
  | NotSolved String

-- | The solver, passed in as a value. `m` is whatever the caller runs in:
-- | `Identity` for the toy solver in the tests, `Effect` for pandapower.
type Solver m = Topology -> m SolveResult

-- =============================================================================
-- A run
-- =============================================================================

-- | What starts a cascade: branches taken out at time zero, by something other
-- | than their own protection.
type Disturbance = { forcedOut :: Array BranchId }

-- | Every run stops. `maxSteps` bounds the number of waves (see README,
-- | "Termination"), which is what guarantees it; `horizon` and
-- | `maxWavesPerInstant` stop runs that would otherwise use the whole budget,
-- | and say why.
type Limits =
  { horizon :: Milliseconds
  , maxSteps :: Int
  , maxWavesPerInstant :: Int
  }

defaultLimits :: Limits
defaultLimits =
  { horizon: Milliseconds 600000
  , maxSteps: 10000
  , maxWavesPerInstant: 100
  }

-- | Who opened or closed a branch.
data Cause
  = ByDevice DeviceId
  | ByDisturbance

derive instance eqCause :: Eq Cause

-- | One thing that happened, at a simulated time.
-- |
-- | Device entries carry the artifact's own identifiers (`StateId`,
-- | `EventId`, `CommandId`) and nothing more. The simulation does not know
-- | that "tripped" means tripped; a page that wants a label asks the spec
-- | (`Glassbox.Spec.labelOfState`).
-- |
-- | A `DeviceMoved` carries the alarm the move set (`alarm`, absent when the
-- | new state has no deadline): when it falls due and what it fires. It is
-- | the simulation's own figure, so a reader never recomputes a deadline.
-- | Moving again replaces it; it ends when it fires.
-- |
-- | `PowerFlowSolved` marks the point in the list where a power flow was run; its
-- | `frame` indexes `Timeline.frames`. The network state after entry k is the
-- | frame of the last `PowerFlowSolved` at or before k.
data Entry
  = DeviceMoved
      { time :: Milliseconds
      , device :: DeviceId
      , from :: StateId
      , event :: EventId
      , to :: StateId
      , commands :: Array CommandId
      , alarm :: Maybe PendingAlarm
      }
  | DeviceRefused
      { time :: Milliseconds
      , device :: DeviceId
      , from :: StateId
      , event :: EventId
      , refusal :: RefusalId
      }
  | BranchOpened { time :: Milliseconds, branch :: BranchId, cause :: Cause }
  | BranchClosed { time :: Milliseconds, branch :: BranchId, cause :: Cause }
  | LoadShed { time :: Milliseconds, bus :: BusId, device :: DeviceId, megawatts :: Number }
  | BusesDeenergised { time :: Milliseconds, buses :: Array BusId, megawatts :: Number }
  | BusesReenergised { time :: Milliseconds, buses :: Array BusId, megawatts :: Number }
  | PowerFlowSolved { time :: Milliseconds, frame :: Int }

-- | A deadline that is running: when it falls due, and the event it fires.
type PendingAlarm = { due :: Milliseconds, fires :: EventId }

entryTime :: Entry -> Milliseconds
entryTime = case _ of
  DeviceMoved r -> r.time
  DeviceRefused r -> r.time
  BranchOpened r -> r.time
  BranchClosed r -> r.time
  LoadShed r -> r.time
  BusesDeenergised r -> r.time
  BusesReenergised r -> r.time
  PowerFlowSolved r -> r.time

-- | A branch in one frame. `loadingPercent` is 0 when the branch is open or
-- | de-energised: that is what its relay is told.
type BranchFrame =
  { branch :: BranchId
  , closed :: Boolean
  , energised :: Boolean
  , loadingPercent :: Number
  }

-- | A bus in one frame. `voltagePu` is 0 when de-energised.
type BusFrame =
  { bus :: BusId
  , energised :: Boolean
  , shed :: Boolean
  , voltagePu :: Number
  , servedMw :: Number
  }

-- | The network after one solve. `servedMw + shedMw + lostMw` is the total
-- | demand: shed is what relays disconnected, lost is what de-energisation
-- | took (not counting load already shed).
type Frame =
  { index :: Int
  , time :: Milliseconds
  , branches :: Array BranchFrame
  , buses :: Array BusFrame
  , servedMw :: Number
  , shedMw :: Number
  , lostMw :: Number
  }

type DeviceFinal =
  { device :: DeviceId
  , state :: StateId
  , recloseAttemptsUsed :: Int
  }

type FinalState =
  { time :: Milliseconds
  , devices :: Array DeviceFinal
  , openBranches :: Array BranchId
  , shedBuses :: Array BusId
  , deenergisedBuses :: Array BusId
  }

-- | Why a run stopped. Only `Settled` means the protection came to rest:
-- | nothing was pending. Each of the others stops a run that had not.
data Termination
  = Settled
  | HorizonReached
  | StepBudgetExhausted
  | InstantUnstable
  | SolverFailed String

derive instance eqTermination :: Eq Termination

type Timeline =
  { entries :: Array Entry
  , frames :: Array Frame
  , final :: FinalState
  , termination :: Termination
  }

-- | Why a set of devices cannot be run on a network. Found before anything
-- | runs, so a run never meets one.
data Problem
  = UnknownBranch DeviceId BranchId
  | UnknownBus DeviceId BusId
  | DuplicateDevice DeviceId
  | MachineRejected DeviceId String
  | CommandsNotHonoured DeviceId (Array String)
  | FactsNotSupplied DeviceId (Array String)
  | EventsNotSent DeviceId (Array String)
  | ClockNotKept DeviceId String
  | UnknownSetting DeviceId ConfigId
  | ConfigOutOfOrder DeviceId { smaller :: ConfigId, smallerValue :: Value, larger :: ConfigId, largerValue :: Value }
  | NoSlackBus
  | ForcedOutUnknown BranchId

derive instance eqProblem :: Eq Problem
