-- | The host's half of the seam with the device machines.
-- |
-- | Glassbox's rule is that the artifact owns the behaviour and the host owns
-- | the vocabulary: which commands it can carry out, which facts it can
-- | report, which events it sends, which clock it keeps. This module declares
-- | that vocabulary as rows, one per attachment, and checks each device's
-- | machine against it before anything runs (`Glassbox.Host.report*`).
-- |
-- | The rows are the only place a command name becomes a `HostCommand`
-- | (`Glassbox.Host.dispatch`), and the only place a fact name is spelled
-- | (`Glassbox.Host.supplyDeclaredFacts`). A fact field of the wrong type does
-- | not compile.
module Grid.Devices.Host
  ( HostCommand(..)
  , BranchCommands
  , BusCommands
  , BranchFacts
  , BusFacts
  , BranchEvents
  , BusEvents
  , branchCommands
  , busCommands
  , commandFor
  , branchFacts
  , busFacts
  , refreshEvent
  , forcedOpenEvent
  , check
  , checkMachine
  ) where

import Prelude

import Data.Array (difference, nub)
import Data.Map (Map)
import Data.Maybe (Maybe(..))
import Glassbox.Host (dispatch, reportCommands, reportEvents, reportFacts, reportClock, supplyDeclaredFacts)
import Glassbox.Host as Host
import Glassbox.Lint (explain, lint, rejections)
import Glassbox.Spec (Clock(..), CommandId, EventId(..), FactId, Spec, Value)
import Grid.Devices.Types (Attachment(..), DeviceDecl, DeviceId, Problem(..))
import Type.Proxy (Proxy(..))

-- | What the host can do when a machine asks. Closed, because the host is.
data HostCommand
  = OpenBreaker
  | CloseBreaker
  | CountRecloseAttempt
  | ResetRecloseCount
  | ShedLoad

derive instance eqHostCommand :: Eq HostCommand

-- =============================================================================
-- The two vocabularies
-- =============================================================================

type BranchCommands :: Type -> Row Type
type BranchCommands v =
  ( "open-breaker" :: v
  , "close-breaker" :: v
  , "count-reclose-attempt" :: v
  , "reset-reclose-count" :: v
  )

type BusCommands :: Type -> Row Type
type BusCommands v =
  ( "shed-load" :: v )

-- | The facts a branch device is told, at the types the host supplies them.
type BranchFacts =
  ( "loading-percent" :: Number
  , "reclose-attempts-used" :: Int
  )

type BusFacts =
  ( "voltage-percent" :: Number
  , "energised" :: Boolean
  )

-- | The events the host itself sends. A machine's other events must be fired
-- | by its own deadlines.
type BranchEvents :: Type -> Row Type
type BranchEvents v =
  ( "current-changed" :: v
  , "forced-open" :: v
  )

type BusEvents :: Type -> Row Type
type BusEvents v =
  ( "voltage-changed" :: v )

branchCommands :: Record (BranchCommands HostCommand)
branchCommands =
  { "open-breaker": OpenBreaker
  , "close-breaker": CloseBreaker
  , "count-reclose-attempt": CountRecloseAttempt
  , "reset-reclose-count": ResetRecloseCount
  }

busCommands :: Record (BusCommands HostCommand)
busCommands = { "shed-load": ShedLoad }

-- | The host command a machine's command means, for a device at this
-- | attachment. `Nothing` only for a command `check` would have refused.
commandFor :: Attachment -> CommandId -> Maybe HostCommand
commandFor = case _ of
  OnBranch _ -> dispatch branchCommands
  OnBus _ -> dispatch busCommands

branchFacts :: Record BranchFacts -> Map FactId Value
branchFacts = supplyDeclaredFacts (Proxy :: Proxy BranchFacts)

busFacts :: Record BusFacts -> Map FactId Value
busFacts = supplyDeclaredFacts (Proxy :: Proxy BusFacts)

-- | The event that tells a device the power flow was solved again.
refreshEvent :: Attachment -> EventId
refreshEvent = case _ of
  OnBranch _ -> Host.event @"current-changed" (Proxy :: Proxy (BranchEvents Unit))
  OnBus _ -> Host.event @"voltage-changed" (Proxy :: Proxy (BusEvents Unit))

-- | The event that tells a branch device its line was taken out.
forcedOpenEvent :: EventId
forcedOpenEvent = Host.event @"forced-open" (Proxy :: Proxy (BranchEvents Unit))

-- =============================================================================
-- The load-time check
-- =============================================================================

-- | Everything that would make this device's machine unrunnable here, or
-- | nothing. Run once per device, before the simulation starts.
-- |
-- |   * Glassbox's own lints, rejections only (warnings do not gate);
-- |   * every command the machine declares is one the host carries out at
-- |     this attachment;
-- |   * every fact the machine declares is one the host supplies;
-- |   * every event the machine declares is sent by the host or fired by one
-- |     of the machine's deadlines;
-- |   * its deadlines are in a clock the host keeps (wall-clock units only:
-- |     the simulation has no tempo and no frame rate).
check :: DeviceDecl -> Array Problem
check device = map (\problem -> problem device.id) (checkMachine device.attachment device.machine)

-- | `check` before a device is named: what is wrong with this machine at
-- | this kind of attachment. It depends on nothing else, so a caller with
-- | many devices running one machine (a relay on every branch) can ask once
-- | per machine and attachment kind rather than once per device
-- | (`Grid.Devices.Simulation.prepare` does).
checkMachine :: Attachment -> Spec -> Array (DeviceId -> Problem)
checkMachine attachment spec =
  lintProblems
    <> nonEmpty CommandsNotHonoured commandsReport.missing
    <> nonEmpty FactsNotSupplied factsReport.missing
    <> nonEmpty EventsNotSent unsentEvents
    <> clockProblems
  where
  rejected = rejections (lint spec)
  lintProblems = case rejected of
    [] -> []
    _ -> [ \device -> MachineRejected device (explain rejected) ]

  commandsReport = case attachment of
    OnBranch _ -> reportCommands (Proxy :: Proxy (BranchCommands Unit)) spec
    OnBus _ -> reportCommands (Proxy :: Proxy (BusCommands Unit)) spec

  factsReport = case attachment of
    OnBranch _ -> reportFacts (Proxy :: Proxy BranchFacts) spec
    OnBus _ -> reportFacts (Proxy :: Proxy BusFacts) spec

  eventsReport = case attachment of
    OnBranch _ -> reportEvents (Proxy :: Proxy (BranchEvents Unit)) spec
    OnBus _ -> reportEvents (Proxy :: Proxy (BusEvents Unit)) spec

  firedByDeadlines = nub (map (\d -> unEvent d.fires) spec.deadlines)
  unsentEvents = difference eventsReport.missing firedByDeadlines

  clockProblems = case reportClock [ Milliseconds, Seconds, Minutes ] spec of
    Nothing -> []
    Just why -> [ \device -> ClockNotKept device why ]

  nonEmpty :: (DeviceId -> Array String -> Problem) -> Array String -> Array (DeviceId -> Problem)
  nonEmpty make = case _ of
    [] -> []
    names -> [ \device -> make device names ]

  unEvent (EventId e) = e
