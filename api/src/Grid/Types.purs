-- | The vocabulary of the grid analysis, and its JSON form.
-- |
-- | FFI-free: this module compiles under the JavaScript backend (the page, and
-- | the JS test of the analysis) and under purepy (the API). Nothing here
-- | knows that pandapower exists.
-- |
-- | Every type that crosses the wire has ONE codec value here. The API
-- | encodes with it and the page decodes with it, so the JSON shape is
-- | written once. Closed sets are ADTs with an explicit wire label; the
-- | label is a decision, not a consequence of how a backend happens to
-- | represent a constructor.
module Grid.Types
  ( CaseName(..)
  , caseNameCodec
  , BusId(..)
  , busIdCodec
  , BranchId(..)
  , branchIdCodec
  , GeneratorId(..)
  , generatorIdCodec
  , LoadFactor(..)
  , loadFactorCodec
  , BusType(..)
  , busTypeCodec
  , BranchKind(..)
  , branchKindCodec
  , Severity(..)
  , severityCodec
  , severityRank
  , BusState
  , busStateCodec
  , BranchState
  , branchStateCodec
  , GeneratorState
  , generatorStateCodec
  , NetworkState
  , networkStateCodec
  , carryingFlow
  , inServiceEdges
  ) where

import Prelude

import Data.Array (filter)
import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Record as CAR
import Data.Maybe (Maybe(..))
import Data.Newtype (class Newtype)

-- | Name of a pandapower reference network.
newtype CaseName = CaseName String

derive instance newtypeCaseName :: Newtype CaseName _
derive newtype instance eqCaseName :: Eq CaseName
derive newtype instance ordCaseName :: Ord CaseName
derive newtype instance showCaseName :: Show CaseName

caseNameCodec :: CA.JsonCodec CaseName
caseNameCodec = CA.coercible "CaseName" CA.string

-- | A bus: pandapower's bus index.
newtype BusId = BusId Int

derive instance newtypeBusId :: Newtype BusId _
derive newtype instance eqBusId :: Eq BusId
derive newtype instance ordBusId :: Ord BusId
derive newtype instance showBusId :: Show BusId

busIdCodec :: CA.JsonCodec BusId
busIdCodec = CA.coercible "BusId" CA.int

-- | A branch: a line or a transformer. Lines keep their pandapower index;
-- | transformers are numbered from 1000 (`Grid.Solver.branchIdOf`), so one
-- | number names one branch on the page and in a request.
newtype BranchId = BranchId Int

derive instance newtypeBranchId :: Newtype BranchId _
derive newtype instance eqBranchId :: Eq BranchId
derive newtype instance ordBranchId :: Ord BranchId
derive newtype instance showBranchId :: Show BranchId

branchIdCodec :: CA.JsonCodec BranchId
branchIdCodec = CA.coercible "BranchId" CA.int

-- | A source of power: a generator keeps its pandapower index; the external
-- | grid (the slack) is numbered from 1000.
newtype GeneratorId = GeneratorId Int

derive instance newtypeGeneratorId :: Newtype GeneratorId _
derive newtype instance eqGeneratorId :: Eq GeneratorId
derive newtype instance ordGeneratorId :: Ord GeneratorId
derive newtype instance showGeneratorId :: Show GeneratorId

generatorIdCodec :: CA.JsonCodec GeneratorId
generatorIdCodec = CA.coercible "GeneratorId" CA.int

-- | The operating point's one knob: every load is multiplied by it, and so is
-- | every generator's set-point except the slack's, within the generator's
-- | limits (`Grid.Dispatch`).
newtype LoadFactor = LoadFactor Number

derive instance newtypeLoadFactor :: Newtype LoadFactor _
derive newtype instance eqLoadFactor :: Eq LoadFactor
derive newtype instance ordLoadFactor :: Ord LoadFactor
derive newtype instance showLoadFactor :: Show LoadFactor

loadFactorCodec :: CA.JsonCodec LoadFactor
loadFactorCodec = CA.coercible "LoadFactor" CA.number

-- | What a bus is in the power flow: the slack (the external grid, which
-- | takes up whatever the rest does not balance), a bus with a generator
-- | holding its voltage, or a load bus.
data BusType = Slack | GeneratorBus | LoadBus

derive instance eqBusType :: Eq BusType

busTypeCodec :: CA.JsonCodec BusType
busTypeCodec = CA.prismaticCodec "BusType" fromLabel toLabel CA.string
  where
  toLabel = case _ of
    Slack -> "slack"
    GeneratorBus -> "pv"
    LoadBus -> "pq"
  fromLabel = case _ of
    "slack" -> Just Slack
    "pv" -> Just GeneratorBus
    "pq" -> Just LoadBus
    _ -> Nothing

data BranchKind = Line | Transformer

derive instance eqBranchKind :: Eq BranchKind
derive instance ordBranchKind :: Ord BranchKind

branchKindCodec :: CA.JsonCodec BranchKind
branchKindCodec = CA.prismaticCodec "BranchKind" fromLabel toLabel CA.string
  where
  toLabel = case _ of
    Line -> "line"
    Transformer -> "transformer"
  fromLabel = case _ of
    "line" -> Just Line
    "transformer" -> Just Transformer
    _ -> Nothing

-- | How bad an outage is (`Grid.Severity`). The classification is ours to
-- | make, not the solver's.
data Severity = Safe | Warning | Critical

derive instance eqSeverity :: Eq Severity

-- | Worst first: the order an operator reads a list of outages in.
severityRank :: Severity -> Int
severityRank = case _ of
  Critical -> 0
  Warning -> 1
  Safe -> 2

instance ordSeverity :: Ord Severity where
  compare a b = compare (severityRank a) (severityRank b)

severityCodec :: CA.JsonCodec Severity
severityCodec = CA.prismaticCodec "Severity" fromLabel toLabel CA.string
  where
  toLabel = case _ of
    Safe -> "safe"
    Warning -> "warning"
    Critical -> "critical"
  fromLabel = case _ of
    "safe" -> Just Safe
    "warning" -> Just Warning
    "critical" -> Just Critical
    _ -> Nothing

-- | A bus after a solve.
-- |
-- | `energised` says whether `voltagePu` and `angleRad` are results. A bus
-- | cut off from every source has no voltage; the solver reports none
-- | (`Grid.Solver`), and the join (`Grid.Network`) puts 1.0 pu and 0 rad in
-- | its place with `energised` false, so the wire never carries a NaN and a
-- | reader is told the number is not a result. `loadMw` is the load set at
-- | the bus by the operating point, whether or not it is served.
type BusState =
  { id :: BusId
  , name :: String
  , busType :: BusType
  , voltagePu :: Number
  , angleRad :: Number
  , loadMw :: Number
  , loadMvar :: Number
  , hasGenerator :: Boolean
  , energised :: Boolean
  }

busStateCodec :: CA.JsonCodec BusState
busStateCodec = CAR.object "BusState"
  { id: busIdCodec
  , name: CA.string
  , busType: busTypeCodec
  , voltagePu: CA.number
  , angleRad: CA.number
  , loadMw: CA.number
  , loadMvar: CA.number
  , hasGenerator: CA.boolean
  , energised: CA.boolean
  }

-- | A branch after a solve.
-- |
-- | **`inService` and `energised` are different things, and conflating them
-- | was a real bug.** `inService` is an input: we chose to open this branch.
-- | `energised` is an output: the branch is closed, but it ended up inside an
-- | island with no source, so it carries no defined flow, and its numbers
-- | here are zeros put in by the join.
-- |
-- | The distinction matters because `Ord Number` is not a total order:
-- | through the `Ord` dictionary `nan > 100.0` is `true` on every backend.
-- | When NaN crossed the seam the cascade read every dead branch as
-- | overloaded. See the README.
type BranchState =
  { id :: BranchId
  , kind :: BranchKind
  , fromBus :: BusId
  , toBus :: BusId
  , loadingPercent :: Number
  , ratingMva :: Number
  , inService :: Boolean
  , energised :: Boolean
  , pFromMw :: Number
  , qFromMvar :: Number
  }

branchStateCodec :: CA.JsonCodec BranchState
branchStateCodec = CAR.object "BranchState"
  { id: branchIdCodec
  , kind: branchKindCodec
  , fromBus: busIdCodec
  , toBus: busIdCodec
  , loadingPercent: CA.number
  , ratingMva: CA.number
  , inService: CA.boolean
  , energised: CA.boolean
  , pFromMw: CA.number
  , qFromMvar: CA.number
  }

-- | A generator, or the slack, after a solve. `setPointMw` is what the
-- | operating point asked of it; the slack has none. `pMw` is what it gave.
type GeneratorState =
  { id :: GeneratorId
  , bus :: BusId
  , isSlack :: Boolean
  , setPointMw :: Maybe Number
  , pMw :: Number
  , qMvar :: Number
  , minPMw :: Maybe Number
  , maxPMw :: Maybe Number
  , inService :: Boolean
  }

generatorStateCodec :: CA.JsonCodec GeneratorState
generatorStateCodec = CAR.object "GeneratorState"
  { id: generatorIdCodec
  , bus: busIdCodec
  , isSlack: CA.boolean
  , setPointMw: CAR.optional CA.number
  , pMw: CA.number
  , qMvar: CA.number
  , minPMw: CAR.optional CA.number
  , maxPMw: CAR.optional CA.number
  , inService: CA.boolean
  }

-- | The network after one solve: the case's elements joined with the
-- | solver's results. `converged` false still carries the topology, so a
-- | diverged case is drawable rather than empty.
type NetworkState =
  { converged :: Boolean
  , name :: CaseName
  , loadFactor :: LoadFactor
  , baseMva :: Number
  , buses :: Array BusState
  , branches :: Array BranchState
  , generators :: Array GeneratorState
  , totalLoadMw :: Number
  , totalGenMw :: Number
  , totalLossMw :: Number
  }

networkStateCodec :: CA.JsonCodec NetworkState
networkStateCodec = CAR.object "NetworkState"
  { converged: CA.boolean
  , name: caseNameCodec
  , loadFactor: loadFactorCodec
  , baseMva: CA.number
  , buses: CA.array busStateCodec
  , branches: CA.array branchStateCodec
  , generators: CA.array generatorStateCodec
  , totalLoadMw: CA.number
  , totalGenMw: CA.number
  , totalLossMw: CA.number
  }

-- | Branches carrying a defined flow: closed, and inside an energised island.
-- |
-- | Every loading figure the analysis reads comes through here. A closed
-- | branch in a dead island has no loading, and must not be averaged, ranked
-- | or compared with one that has.
carryingFlow :: Array BranchState -> Array BranchState
carryingFlow = filter \branch -> branch.inService && branch.energised

-- | The closed branches as edges: the input to every connectivity question
-- | (`Grid.Graph`). Closed, not energised: a closed branch in a dead island
-- | still connects its two buses.
inServiceEdges :: Array BranchState -> Array { from :: BusId, to :: BusId }
inServiceEdges = map (\branch -> { from: branch.fromBus, to: branch.toBus })
  <<< filter _.inService
