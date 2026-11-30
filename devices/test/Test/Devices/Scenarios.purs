-- | The scenarios, and the `TEST name: value` lines they print.
-- |
-- | FFI-free. `Main` reads the machines and prints these lines on whichever
-- | runtime it was compiled for; `check-differential.sh` diffs Node's lines
-- | against Python's, byte for byte.
module Test.Devices.Scenarios
  ( Machines
  , report
  ) where

import Prelude

import Data.Argonaut.Core (stringify)
import Data.Array as Array
import Data.Either (Either(..))
import Data.Identity (Identity(..))
import Data.Int (round)
import Data.Map as Map
import Data.Maybe (Maybe(..), maybe)
import Data.String (joinWith)
import Data.String as String
import Data.Tuple (Tuple(..))
import Glassbox.Lint (explain, lint)
import Glassbox.Spec (CommandId(..), ConfigId(..), EventId(..), RefusalId(..), Spec, StateId(..), Value(..))
import Grid.Devices.Codec (decodeTimeline, encodeTimeline)
import Grid.Devices.Simulation (checkDisturbance, prepare, prepareWith, simulate)
import Grid.Devices.Types (Attachment(..), BranchDecl, BranchId(..), BusId(..), Cause(..), DeviceDecl, DeviceId(..), Disturbance, Entry(..), Limits, Milliseconds(..), Network, Problem(..), Solver, Termination(..), Timeline, defaultLimits)
import Test.Devices.ToySolver (Ratings, failingWhen, toySolver)

type Machines = { overcurrent :: Spec, underVoltage :: Spec }

-- =============================================================================
-- Building networks and devices
-- =============================================================================

-- | Bus 0 is the slack. Each load bus gets a corridor of parallel branches
-- | from bus 0.
type Corridor = { bus :: Int, demandMw :: Number, sheddableMw :: Number, branches :: Array Int }

starNetwork :: Array Corridor -> Network
starNetwork corridors =
  { buses: [ { id: BusId 0, slack: true, demandMw: 0.0, sheddableMw: 0.0 } ]
      <> map (\c -> { id: BusId c.bus, slack: false, demandMw: c.demandMw, sheddableMw: c.sheddableMw }) corridors
  , branches: Array.concatMap branchesOf corridors
  }
  where
  branchesOf :: Corridor -> Array BranchDecl
  branchesOf c = map (\i -> { id: BranchId i, fromBus: BusId 0, toBus: BusId c.bus }) c.branches

-- | Every branch rated 100 MW.
ratedAt100 :: Network -> Ratings
ratedAt100 network = Map.fromFoldable (map (\b -> Tuple b.id 100.0) network.branches)

setting :: String -> Number -> Tuple ConfigId Value
setting k v = Tuple (ConfigId k) (VNumber v)

overcurrentOn :: Machines -> Int -> Array (Tuple ConfigId Value) -> DeviceDecl
overcurrentOn machines branch settings =
  { id: DeviceId ("oc-" <> show branch), machine: machines.overcurrent, attachment: OnBranch (BranchId branch), settings }

underVoltageOn :: Machines -> Int -> Array (Tuple ConfigId Value) -> DeviceDecl
underVoltageOn machines bus settings =
  { id: DeviceId ("uv-" <> show bus), machine: machines.underVoltage, attachment: OnBus (BusId bus), settings }

type Scenario =
  { name :: String
  , network :: Network
  , devices :: Array DeviceDecl
  , disturbance :: Disturbance
  , limits :: Limits
  , solver :: Network -> Solver Identity
  }

scenario :: String -> Network -> Array DeviceDecl -> Array Int -> Scenario
scenario name network devices forced =
  { name
  , network
  , devices
  , disturbance: { forcedOut: map BranchId forced }
  , limits: defaultLimits
  , solver: \n -> toySolver n (ratedAt100 n)
  }

-- =============================================================================
-- The scenarios
-- =============================================================================

scenarios :: Machines -> Array Scenario
scenarios m =
  [ -- Three lines share 150 MW. One goes; the other two carry 75 % each.
    let
      net = starNetwork [ { bus: 1, demandMw: 150.0, sheddableMw: 0.0, branches: [ 1, 2, 3 ] } ]
    in
      scenario "no-cascade" net (map (\b -> overcurrentOn m b []) [ 1, 2, 3 ]) [ 1 ]

  , -- Two corridors. Corridor 1 loses a line, its other two go to 120 %,
    -- pick up together and trip together at 2000 ms: one wave, one solve.
    -- No reclose. Bus 1 is lost; corridor 2 never notices.
    let
      net = starNetwork
        [ { bus: 1, demandMw: 240.0, sheddableMw: 0.0, branches: [ 1, 2, 3 ] }
        , { bus: 2, demandMw: 100.0, sheddableMw: 0.0, branches: [ 4, 5 ] }
        ]
      noReclose = [ setting "reclose-attempts" 0.0 ]
    in
      scenario "cascade-contained" net (map (\b -> overcurrentOn m b noReclose) [ 1, 2, 3, 4, 5 ]) [ 1 ]

  , -- The same, with the devices declared in reverse. The timeline must say
    -- the same things at the same times.
    let
      net = starNetwork
        [ { bus: 1, demandMw: 240.0, sheddableMw: 0.0, branches: [ 1, 2, 3 ] }
        , { bus: 2, demandMw: 100.0, sheddableMw: 0.0, branches: [ 4, 5 ] }
        ]
      noReclose = [ setting "reclose-attempts" 0.0 ]
    in
      scenario "cascade-contained-reversed" net (map (\b -> overcurrentOn m b noReclose) [ 5, 4, 3, 2, 1 ]) [ 1 ]

  , -- One line left carries 180 %. It trips, recloses onto the same 180 %,
    -- picks up again and, with its one attempt used, locks out.
    let
      net = starNetwork [ { bus: 1, demandMw: 180.0, sheddableMw: 0.0, branches: [ 1, 2 ] } ]
    in
      scenario "reclose-fails-to-lockout" net (map (\b -> overcurrentOn m b []) [ 1, 2 ]) [ 1 ]

  , -- Lines 2 and 3 pick up at 120 %. Line 2 trips first (2000 ms); line 3
    -- alone is at 240 % and the bus sags to 0.88, so the under-voltage relay
    -- sheds 160 MW at 3000 ms. Line 3 drops out before its own 4000 ms trip;
    -- line 2 recloses at 7000 ms onto 40 % and holds through its reclaim time.
    let
      net = starNetwork [ { bus: 1, demandMw: 240.0, sheddableMw: 160.0, branches: [ 1, 2, 3 ] } ]
    in
      scenario "reclose-succeeds" net
        [ overcurrentOn m 1 []
        , overcurrentOn m 2 []
        , overcurrentOn m 3 [ setting "trip-delay-ms" 4000.0 ]
        , underVoltageOn m 1 []
        ]
        [ 1 ]

  , -- One line left at 180 %, bus at 0.91. The under-voltage relay sheds
    -- 100 MW at 1000 ms, before the line's 2000 ms trip; the line drops out.
    let
      net = starNetwork [ { bus: 1, demandMw: 180.0, sheddableMw: 100.0, branches: [ 1, 2 ] } ]
    in
      scenario "shedding-arrests-cascade" net
        [ overcurrentOn m 1 [], overcurrentOn m 2 [], underVoltageOn m 1 [] ]
        [ 1 ]

  , -- Nothing is taken out, but the intact network already runs both lines
    -- at 110 %. Both trip at 2000 ms and both reclose at 7000 ms, in one wave.
    let
      net = starNetwork [ { bus: 1, demandMw: 220.0, sheddableMw: 0.0, branches: [ 1, 2 ] } ]
    in
      scenario "base-case-overload" net (map (\b -> overcurrentOn m b []) [ 1, 2 ]) []

  , -- A thousand reclose attempts: trip, reclose, trip, ... The horizon stops it.
    let
      net = starNetwork [ { bus: 1, demandMw: 180.0, sheddableMw: 0.0, branches: [ 1, 2 ] } ]
    in
      (scenario "horizon" net [ overcurrentOn m 1 [], overcurrentOn m 2 [ setting "reclose-attempts" 1000.0 ] ] [ 1 ])
        { limits = defaultLimits { horizon = Milliseconds 30000 } }

  , -- The same with a budget of six waves.
    let
      net = starNetwork [ { bus: 1, demandMw: 180.0, sheddableMw: 0.0, branches: [ 1, 2 ] } ]
    in
      (scenario "step-budget" net [ overcurrentOn m 1 [], overcurrentOn m 2 [ setting "reclose-attempts" 1000.0 ] ] [ 1 ])
        { limits = defaultLimits { maxSteps = 6 } }

  , -- A long run, to the full default budget of 10000 waves: what a stack
    -- or a recursion limit would break first. Printed as counts only.
    let
      net = starNetwork [ { bus: 1, demandMw: 180.0, sheddableMw: 0.0, branches: [ 1, 2 ] } ]
    in
      (scenario "long-run" net [ overcurrentOn m 1 [], overcurrentOn m 2 [ setting "reclose-attempts" 1000000.0 ] ] [ 1 ])
        { limits = defaultLimits { horizon = Milliseconds 1000000000 } }

  , -- Zero delays everywhere: trip, reclose, pick up and trip again all at
    -- one instant, for ever. The per-instant limit stops it at time zero.
    let
      net = starNetwork [ { bus: 1, demandMw: 180.0, sheddableMw: 0.0, branches: [ 1, 2 ] } ]
      instant = [ setting "trip-delay-ms" 0.0, setting "dead-time-ms" 0.0, setting "reclose-attempts" 1000.0 ]
    in
      (scenario "instant-unstable" net [ overcurrentOn m 1 [], overcurrentOn m 2 instant ] [ 1 ])
        { limits = defaultLimits { maxWavesPerInstant = 10 } }

  , -- The solver does not converge once both lines of the corridor are open.
    let
      net = starNetwork [ { bus: 1, demandMw: 180.0, sheddableMw: 0.0, branches: [ 1, 2 ] } ]
    in
      (scenario "solver-fails" net (map (\b -> overcurrentOn m b []) [ 1, 2 ]) [ 1 ])
        { solver = \n -> failingWhen (\t -> Array.length t.openBranches >= 2) "did not converge" (toySolver n (ratedAt100 n)) }

  , -- Devices that cannot run here: an under-voltage relay put on a branch,
    -- a setting the machine does not declare, a bus that does not exist.
    let
      net = starNetwork [ { bus: 1, demandMw: 100.0, sheddableMw: 0.0, branches: [ 1, 2 ] } ]
    in
      scenario "refused-at-load" net
        [ { id: DeviceId "uv-on-a-branch", machine: m.underVoltage, attachment: OnBranch (BranchId 1), settings: [] }
        , overcurrentOn m 2 [ setting "pickup-amps" 400.0 ]
        , underVoltageOn m 9 []
        ]
        [ 1 ]
  ]

-- =============================================================================
-- Printing
-- =============================================================================

line :: String -> String -> String
line name value = "TEST " <> name <> ": " <> value

report :: Machines -> Array String
report machines =
  lintLines
    <> Array.concatMap (run machines) (scenarios machines)
    <> unknownForcedOut
    <> configOrder
    <> orderIndependence
    <> wire
  where
  lintLines =
    [ -- The alarm arithmetic rounds with Data.Int.round (JavaScript's
      -- Math.round: half towards +infinity). Python's own round is banker's.
      line "rounding" (joinWith " " (map (show <<< round) [ 0.5, 1.5, 2.5, -0.5, -1.5, -2.5, 1999.5 ]))
    , line "lint.overcurrent-relay" (findings machines.overcurrent)
    , line "lint.under-voltage-shedding" (findings machines.underVoltage)
    ]
  findings spec = case lint spec of
    [] -> "no findings"
    fs -> String.replaceAll (String.Pattern "\n") (String.Replacement " |") (explain fs)

  unknownForcedOut =
    let
      net = starNetwork [ { bus: 1, demandMw: 100.0, sheddableMw: 0.0, branches: [ 1, 2 ] } ]
    in
      case prepare net [] of
        Left _ -> [ line "disturbance.unknown-branch" "NOT RUN: refused" ]
        Right prepared -> [ line "disturbance.unknown-branch" (joinWith "; " (map renderProblem (checkDisturbance prepared { forcedOut: [ BranchId 2, BranchId 7 ] }))) ]

  -- A relay whose drop-out is not below its pick-up can rest closed above
  -- its pick-up. The order is the layout's to state (`prepareWith`); the
  -- first layout keeps it, the second breaks it on one device and is
  -- refused with both values.
  configOrder =
    let
      net = starNetwork [ { bus: 1, demandMw: 100.0, sheddableMw: 0.0, branches: [ 1, 2 ] } ]
      orders = [ { machine: machines.overcurrent.id, smaller: ConfigId "dropout-percent", larger: ConfigId "pickup-percent" } ]
      kept = [ overcurrentOn machines 1 [ setting "pickup-percent" 90.0, setting "dropout-percent" 85.0 ], overcurrentOn machines 2 [] ]
      broken = [ overcurrentOn machines 1 [ setting "pickup-percent" 90.0 ], overcurrentOn machines 2 [] ]
      said = case _ of
        Left problems -> "refused: " <> joinWith "; " (map renderProblem problems)
        Right _ -> "accepted"
    in
      [ line "config-order.kept" (said (prepareWith orders net kept))
      , line "config-order.broken" (said (prepareWith orders net broken))
      ]

  orderIndependence =
    case timelineOf machines "cascade-contained", timelineOf machines "cascade-contained-reversed" of
      Just a, Just b ->
        [ line "order-independence.entries" (show (sortedEntries a == sortedEntries b))
        , line "order-independence.final" (show (sortedFinal a == sortedFinal b))
        ]
      _, _ -> [ line "order-independence" "NOT RUN: a scenario was refused" ]

  sortedEntries t = Array.sort (map renderEntry t.entries)
  sortedFinal t = Array.sort (map (\d -> unDevice d.device <> " " <> unState d.state) t.final.devices)

  wire = case timelineOf machines "reclose-succeeds" of
    Nothing -> [ line "wire" "NOT RUN: reclose-succeeds was refused" ]
    Just t ->
      let
        text = stringify (encodeTimeline t)
        again = map (stringify <<< encodeTimeline) (decodeTimeline (encodeTimeline t))
      in
        [ line "wire.reclose-succeeds.json" text
        , line "wire.reclose-succeeds.round-trip" (show (again == Right text))
        ]

timelineOf :: Machines -> String -> Maybe Timeline
timelineOf machines name = case Array.find (\s -> s.name == name) (scenarios machines) of
  Nothing -> Nothing
  Just s -> case prepare s.network s.devices of
    Left _ -> Nothing
    Right prepared -> let Identity t = simulate (s.solver s.network) s.limits prepared s.disturbance in Just t

run :: Machines -> Scenario -> Array String
run machines s = case prepare s.network s.devices of
  Left problems -> map (line (s.name <> ".refused") <<< renderProblem) problems
  Right _ -> case timelineOf machines s.name of
    Nothing -> [ line s.name "NOT RUN" ]
    Just t | s.name == "long-run" ->
      [ line (s.name <> ".termination") (renderTermination t.termination)
      , line (s.name <> ".ended-at") (renderTime t.final.time)
      , line (s.name <> ".entries") (show (Array.length t.entries))
      , line (s.name <> ".frames") (show (Array.length t.frames))
      , line (s.name <> ".last-entry") (maybe "none" renderEntry (Array.last t.entries))
      ]
    Just t ->
      [ line (s.name <> ".termination") (renderTermination t.termination)
      , line (s.name <> ".ended-at") (renderTime t.final.time)
      ]
        <> Array.mapWithIndex (\i e -> line (s.name <> ".entry." <> pad i) (renderEntry e)) t.entries
        <> map (\d -> line (s.name <> ".final." <> unDevice d.device) (unState d.state <> ", reclose attempts used " <> show d.recloseAttemptsUsed)) t.final.devices
        <> [ line (s.name <> ".final.open") (joinWith " " (map unBranch t.final.openBranches))
           , line (s.name <> ".final.de-energised") (joinWith " " (map unBus t.final.deenergisedBuses))
           ]
        <> lastFrame t
  where
  lastFrame t = case Array.last t.frames of
    Nothing -> [ line (s.name <> ".last-frame") "none" ]
    Just f ->
      [ line (s.name <> ".last-frame.load") ("served " <> show f.servedMw <> " MW, shed " <> show f.shedMw <> " MW, lost " <> show f.lostMw <> " MW")
      , line (s.name <> ".last-frame.branches")
          (joinWith "; " (map (\b -> unBranch b.branch <> (if b.closed then " closed " else " open ") <> show b.loadingPercent <> "%") f.branches))
      , line (s.name <> ".last-frame.buses")
          (joinWith "; " (map (\b -> unBus b.bus <> (if b.energised then " live " else " dead ") <> show b.voltagePu <> " pu") f.buses))
      , line (s.name <> ".frames") (show (Array.length t.frames))
      ]

  pad i = if i < 10 then "0" <> show i else show i

renderTime :: Milliseconds -> String
renderTime (Milliseconds t) = show t <> " ms"

renderEntry :: Entry -> String
renderEntry = case _ of
  DeviceMoved r ->
    at r.time <> unDevice r.device <> " " <> unState r.from <> " --" <> unEvent r.event <> "--> " <> unState r.to
      <> (if Array.null r.commands then "" else " [" <> joinWith ", " (map unCommand r.commands) <> "]")
      <> maybe "" (\a -> " (alarm " <> unEvent a.fires <> " at " <> renderTime a.due <> ")") r.alarm
  DeviceRefused r ->
    at r.time <> unDevice r.device <> " " <> unState r.from <> " --" <> unEvent r.event <> "--> refused " <> unRefusal r.refusal
  BranchOpened r -> at r.time <> "branch " <> unBranch r.branch <> " opened " <> renderCause r.cause
  BranchClosed r -> at r.time <> "branch " <> unBranch r.branch <> " closed " <> renderCause r.cause
  LoadShed r -> at r.time <> "bus " <> unBus r.bus <> " shed " <> show r.megawatts <> " MW by " <> unDevice r.device
  BusesDeenergised r -> at r.time <> "de-energised " <> joinWith " " (map unBus r.buses) <> ", " <> show r.megawatts <> " MW"
  BusesReenergised r -> at r.time <> "re-energised " <> joinWith " " (map unBus r.buses) <> ", " <> show r.megawatts <> " MW"
  PowerFlowSolved r -> at r.time <> "solved, frame " <> show r.frame
  where
  at (Milliseconds t) = "t=" <> show t <> " "

renderCause :: Cause -> String
renderCause = case _ of
  ByDevice d -> "by " <> unDevice d
  ByDisturbance -> "by the disturbance"

renderTermination :: Termination -> String
renderTermination = case _ of
  Settled -> "settled"
  HorizonReached -> "horizon reached"
  StepBudgetExhausted -> "step budget exhausted"
  InstantUnstable -> "instant unstable"
  SolverFailed why -> "solver failed: " <> why

renderProblem :: Problem -> String
renderProblem = case _ of
  UnknownBranch d b -> unDevice d <> ": no branch " <> unBranch b
  UnknownBus d b -> unDevice d <> ": no bus " <> unBus b
  DuplicateDevice d -> unDevice d <> ": declared twice"
  MachineRejected d why -> unDevice d <> ": machine rejected:" <> String.replaceAll (String.Pattern "\n") (String.Replacement " |") why
  CommandsNotHonoured d cs -> unDevice d <> ": commands this attachment cannot carry out: " <> joinWith ", " cs
  FactsNotSupplied d fs -> unDevice d <> ": facts this attachment does not supply: " <> joinWith ", " fs
  EventsNotSent d es -> unDevice d <> ": events nothing sends: " <> joinWith ", " es
  ClockNotKept d why -> unDevice d <> ": " <> why
  UnknownSetting d (ConfigId k) -> unDevice d <> ": the machine has no config " <> k
  ConfigOutOfOrder d o -> unDevice d <> ": " <> unConfig o.smaller <> " " <> renderValue o.smallerValue <> " is not below " <> unConfig o.larger <> " " <> renderValue o.largerValue
  NoSlackBus -> "the network has no slack bus"
  ForcedOutUnknown b -> "no branch " <> unBranch b <> " to take out"

unConfig :: ConfigId -> String
unConfig (ConfigId c) = c

renderValue :: Value -> String
renderValue = case _ of
  VNumber n -> show n
  VBoolean b -> show b
  VString t -> show t

unDevice :: DeviceId -> String
unDevice (DeviceId d) = d

unBranch :: BranchId -> String
unBranch (BranchId b) = show b

unBus :: BusId -> String
unBus (BusId b) = show b

unState :: StateId -> String
unState (StateId s) = s

unEvent :: EventId -> String
unEvent (EventId e) = e

unCommand :: CommandId -> String
unCommand (CommandId c) = c

unRefusal :: RefusalId -> String
unRefusal (RefusalId r) = r
