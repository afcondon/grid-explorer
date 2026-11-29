-- | The fixture generator's PureScript half: the devices package's own
-- | simulation (`Grid.Devices.Simulation.simulate`), run on case30 with the
-- | device layout `devices/INTEGRATION.md` recommends, against power flows
-- | that pandapower computed and `fixtures/solve.py` wrote down.
-- |
-- | Not part of the page: `GE.Main` does not reach this module, so the
-- | bundle does not contain it. `fixtures/generate.mjs` calls `generate`.
-- |
-- | The solver here answers from a table. A topology the table does not
-- | hold makes the run stop with `SolverFailed`, its detail naming the
-- | topology; the driver has pandapower solve those and runs again, until
-- | no run asks for anything new. The simulation is deterministic, so the
-- | runs that come out are the ones a live solver would give, solve for
-- | solve. The answers are wrapped exactly as the proposed
-- | `POST /api/protection` would wrap them (`GE.Protection.Wire`), so the
-- | page reads a fixture and the endpoint with the same code.
module GE.Fixture.Generate
  ( generate
  ) where

import Prelude

import Data.Argonaut.Core (Json, stringify)
import Data.Argonaut.Core as J
import Data.Argonaut.Parser (jsonParser)
import Data.Array (filter, find, mapMaybe, nub)
import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Record as CAR
import Data.Either (Either(..), either)
import Data.Identity (Identity(..))
import Data.Int as Int
import Data.Traversable (traverse)
import Foreign.Object as Object1
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..))
import Data.Newtype (unwrap)
import Data.Number.Format (fixed, toStringWith)
import Data.String (joinWith)
import Data.String as String
import Data.Tuple (Tuple(..))
import GE.Protection.Wire (Attachment(..), DeviceInfo, ProtectionAnswer, ProtectionRequest, fixtureName, protectionAnswerCodec, protectionRequestCodec)
import Glassbox.Codec.JSON (parseSpec)
import Glassbox.Spec (Spec)
import Grid.Api (envelopeCodec, ok)
import Grid.Devices.Codec (topologyCodec)
import Grid.Devices.Simulation (prepare, simulate)
import Grid.Devices.Types (BranchId(..), BusId(..), DeviceDecl, DeviceId(..), Network, SolveResult(..), Solver, Termination(..), Topology, defaultLimits)
import Grid.Devices.Types as Devices
import Grid.Types (BusType(..), LoadFactor, NetworkState, loadFactorCodec, networkStateCodec)

type Input =
  { networks :: Array { loadFactor :: LoadFactor, network :: NetworkState }
  , solutions :: Array { key :: String, result :: SolutionRow }
  , requests :: Array ProtectionRequest
  }

type SolutionRow =
  { converged :: Boolean
  , branches :: Maybe (Array { branch :: BranchId, loadingPercent :: Number })
  , buses :: Maybe (Array { bus :: BusId, voltagePu :: Number })
  }

inputCodec :: CA.JsonCodec Input
inputCodec = CAR.object "Input"
  { networks: CA.array (CAR.object "NetworkAt" { loadFactor: loadFactorCodec, network: networkStateCodec })
  , solutions: CA.array (CAR.object "Solution" { key: CA.string, result: solutionRowCodec })
  , requests: CA.array protectionRequestCodec
  }
  where
  solutionRowCodec = CAR.object "SolutionRow"
    { converged: CA.boolean
    , branches: CAR.optional (CA.array (CAR.object "BranchResult" { branch: devicesBranchId, loadingPercent: CA.number }))
    , buses: CAR.optional (CA.array (CAR.object "BusResult" { bus: devicesBusId, voltagePu: CA.number }))
    }
  devicesBranchId = CA.prismaticCodec "BranchId" (Just <<< BranchId) (\(BranchId i) -> i) CA.int
  devicesBusId = CA.prismaticCodec "BusId" (Just <<< BusId) (\(BusId i) -> i) CA.int

-- | The solver's question, as the table's key and as the driver sees it.
keyOf :: LoadFactor -> Topology -> String
keyOf loadFactor topology =
  toStringWith (fixed 2) (unwrap loadFactor) <> " " <> stringify (CA.encode topologyCodec topology)

missingPrefix :: String
missingPrefix = "not in the table: "

-- | `generate overcurrent underVoltage input` gives
-- | `{ "fixtures": [{name, answer}], "missing": [{key, loadFactor, openBranches, shedBuses}] }`
-- | as text, or `{ "error": ... }`.
generate :: String -> String -> String -> String
generate overcurrentText underVoltageText inputText = stringify case run of
  Left why -> J.fromObject (Object1.singleton "error" (J.fromString why))
  Right out -> out
  where
  run = do
    overcurrent <- parseSpec overcurrentText
    underVoltage <- parseSpec underVoltageText
    json <- either (const (Left "input is not JSON")) Right (jsonParser inputText)
    input <- either (Left <<< CA.printJsonDecodeError) Right (CA.decode inputCodec json)
    let table = Map.fromFoldable (map (\s -> Tuple s.key s.result) input.solutions)
    results <- traverse (runOne { overcurrent, underVoltage } input table) input.requests
    let missing = nub (mapMaybe _.missing results)
    pure $ J.fromObject $ Object1.fromFoldable
      [ Tuple "fixtures" (J.fromArray (mapMaybe _.fixture results))
      , Tuple "missing" (J.fromArray (map missingJson missing))
      ]

  missingJson { loadFactor, topology } = J.fromObject $ Object1.fromFoldable
    [ Tuple "key" (J.fromString (keyOf loadFactor topology))
    , Tuple "loadFactor" (CA.encode loadFactorCodec loadFactor)
    , Tuple "openBranches" (J.fromArray (map (\(BranchId i) -> J.fromNumber (Int.toNumber i)) topology.openBranches))
    , Tuple "shedBuses" (J.fromArray (map (\(BusId i) -> J.fromNumber (Int.toNumber i)) topology.shedBuses))
    ]

type Machines = { overcurrent :: Spec, underVoltage :: Spec }

type Outcome =
  { fixture :: Maybe Json
  , missing :: Maybe { loadFactor :: LoadFactor, topology :: Topology }
  }

runOne :: Machines -> Input -> Map String SolutionRow -> ProtectionRequest -> Either String Outcome
runOne machines input table request = do
  base <- case find (\n -> n.loadFactor == request.loadFactor) input.networks of
    Nothing -> Left ("no base network at load factor " <> show (unwrap request.loadFactor))
    Just n -> Right n.network
  let
    network = networkOf base
    layout = devicesFor machines request.underVoltage base
  prepared <- case prepare network (map _.decl layout) of
    Left problems -> Left ("the device layout was refused: " <> show (map showProblem problems))
    Right prepared -> Right prepared
  let
    Identity timeline = simulate (tableSolver table request.loadFactor) defaultLimits prepared { forcedOut: request.forcedOut }
  pure case timeline.termination of
    SolverFailed detail | Just rest <- String.stripPrefix (String.Pattern missingPrefix) detail ->
      { fixture: Nothing
      , missing: case jsonParser rest >>= (either (Left <<< CA.printJsonDecodeError) Right <<< CA.decode topologyCodec) of
          Right topology -> Just { loadFactor: request.loadFactor, topology }
          Left _ -> Nothing
      }
    _ ->
      let
        answer :: ProtectionAnswer
        answer =
          { machines:
              [ Tuple "overcurrent-relay" machines.overcurrent ]
                <> (if request.underVoltage then [ Tuple "under-voltage-shedding" machines.underVoltage ] else [])
          , devices: map _.info layout
          , timeline
          }
      in
        { fixture: Just $ J.fromObject $ Object1.fromFoldable
            [ Tuple "name" (J.fromString (fixtureName request))
            , Tuple "answer" (CA.encode (envelopeCodec "ProtectionEnvelope" protectionAnswerCodec) (ok answer))
            ]
        , missing: Nothing
        }

tableSolver :: Map String SolutionRow -> LoadFactor -> Solver Identity
tableSolver table loadFactor topology = Identity case Map.lookup (keyOf loadFactor topology) table of
  Nothing -> NotSolved (missingPrefix <> stringify (CA.encode topologyCodec topology))
  Just row
    | row.converged, Just branches <- row.branches, Just buses <- row.buses -> Solved { branches, buses }
    | otherwise -> NotSolved "pandapower did not converge"

-- | The network as the simulation needs it, from one base solve
-- | (INTEGRATION.md, section 3). A shed takes the bus's whole load, because
-- | the seam takes a bus's loads out whole.
networkOf :: NetworkState -> Network
networkOf base =
  { buses: map
      ( \b ->
          { id: BusId (unwrap b.id), slack: b.busType == Slack, demandMw: b.loadMw, sheddableMw: b.loadMw }
      )
      base.buses
  , branches: map
      (\l -> { id: BranchId (unwrap l.id), fromBus: BusId (unwrap l.fromBus), toBus: BusId (unwrap l.toBus) })
      base.branches
  }

-- | INTEGRATION.md's default layout: an overcurrent relay on every branch,
-- | and, when asked for, an under-voltage relay on every bus with load. All
-- | at the artifacts' default settings.
devicesFor :: Machines -> Boolean -> NetworkState -> Array { decl :: DeviceDecl, info :: DeviceInfo }
devicesFor machines underVoltage base = overcurrent <> shedding
  where
  overcurrent = map
    ( \l ->
        let
          branch = BranchId (unwrap l.id)
          id = DeviceId ("oc-" <> show (unwrap l.id))
        in
          { decl: { id, machine: machines.overcurrent, attachment: Devices.OnBranch branch, settings: [] }
          , info: { id, machine: "overcurrent-relay", attachment: OnBranch branch }
          }
    )
    base.branches
  shedding =
    if not underVoltage then []
    else map
      ( \b ->
          let
            bus = BusId (unwrap b.id)
            id = DeviceId ("uv-" <> show (unwrap b.id))
          in
            { decl: { id, machine: machines.underVoltage, attachment: Devices.OnBus bus, settings: [] }
            , info: { id, machine: "under-voltage-shedding", attachment: OnBus bus }
            }
      )
      (filter (\b -> b.loadMw > 0.0) base.buses)

showProblem :: Devices.Problem -> String
showProblem = case _ of
  Devices.UnknownBranch (DeviceId d) (BranchId b) -> d <> ": unknown branch " <> show b
  Devices.UnknownBus (DeviceId d) (BusId b) -> d <> ": unknown bus " <> show b
  Devices.DuplicateDevice (DeviceId d) -> d <> ": duplicate"
  Devices.MachineRejected (DeviceId d) why -> d <> ": " <> why
  Devices.CommandsNotHonoured (DeviceId d) commands -> d <> ": commands " <> joinWith ", " commands
  Devices.FactsNotSupplied (DeviceId d) facts -> d <> ": facts " <> joinWith ", " facts
  Devices.EventsNotSent (DeviceId d) events -> d <> ": events " <> joinWith ", " events
  Devices.ClockNotKept (DeviceId d) clock -> d <> ": clock " <> clock
  Devices.UnknownSetting (DeviceId d) _ -> d <> ": unknown setting"
  Devices.NoSlackBus -> "no slack bus"
  Devices.ForcedOutUnknown (BranchId b) -> "unknown forced-out branch " <> show b

