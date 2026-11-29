-- | The seam, as an interface.
-- |
-- | The analysis does not import a solver. It is handed one: a record of three
-- | operations, which the Python column builds over pandapower
-- | (`Grid.Pandapower`) and the JavaScript test builds over a recorded
-- | transcript (`Grid.Transcript`). So this package has no foreign import and
-- | compiles under the stock JavaScript backend, where the same analysis can
-- | be run and its answers diffed against Python's.
-- |
-- | What crosses is described here, with a codec for each. Descriptions go
-- | across (`SolveSpec`, `SweepSpec`); results come back as plain values
-- | (`CaseData`, `SolveResult`, `SweepResult`). The results are pandapower's
-- | own numbers in pandapower's own table order, with one rule: a quantity
-- | the solver could not compute (a bus with no source has no voltage) is
-- | `Nothing`, never NaN. What any of it means is decided on this side.
module Grid.Solver
  ( Solver
  , BranchElement
  , branchElementCodec
  , branchIdOf
  , BusData
  , LineData
  , TransformerData
  , LoadData
  , GeneratorData
  , ExternalGridData
  , CaseData
  , caseDataCodec
  , LoadSetting
  , GeneratorSetting
  , SolveSpec
  , solveSpecCodec
  , BusResult
  , BranchFlow
  , PowerResult
  , SolveResult
  , solveResultCodec
  , SweepSpec
  , sweepSpecCodec
  , Flows
  , flowsCodec
  , Extreme
  , SweepResult
  , sweepResultCodec
  , branchElements
  ) where

import Prelude

import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Compat as CAC
import Data.Codec.Argonaut.Record as CAR
import Data.Maybe (Maybe)
import Grid.Types (BranchId(..), BranchKind(..), BusId, CaseName, branchKindCodec, busIdCodec, caseNameCodec)

-- | What the analysis needs from a power-flow engine.
-- |
-- | - `describe`: the elements of a reference case, as the case defines them.
-- | - `solve`: one AC power flow at a described operating point.
-- | - `flows`: the same solve, answered narrowly: bus voltages and branch
-- |   loadings only, the three quantities the N-1 verdict and the protection
-- |   relays read. The protection simulation solves once per wave and reads
-- |   nothing else, so this is what it asks for.
-- | - `sweep`: N-1 over a described set of outages, in one call. The Python
-- |   column answers it with pandapower's `run_contingency`.
-- |
-- | Each call is self-contained: no mutable network handle crosses, so calls
-- | are independent and can be issued in any order.
type Solver m =
  { describe :: CaseName -> m CaseData
  , solve :: SolveSpec -> m SolveResult
  , flows :: SolveSpec -> m Flows
  , sweep :: SweepSpec -> m SweepResult
  }

-- | A branch as pandapower knows it: a row of its `line` or its `trafo`
-- | table.
type BranchElement = { kind :: BranchKind, index :: Int }

branchElementCodec :: CA.JsonCodec BranchElement
branchElementCodec = CAR.object "BranchElement" { kind: branchKindCodec, index: CA.int }

-- | The one number a branch goes by on the page and in a request. Lines keep
-- | their index; transformers are offset by 1000. (The offset used to be
-- | decided in the solver's foreign file.)
branchIdOf :: BranchElement -> BranchId
branchIdOf element = case element.kind of
  Line -> BranchId element.index
  Transformer -> BranchId (1000 + element.index)

type BusData = { index :: BusId, name :: Maybe String, nominalKv :: Number }

type LineData =
  { index :: Int
  , fromBus :: BusId
  , toBus :: BusId
  , maxCurrentKa :: Maybe Number
  , inService :: Boolean
  }

type TransformerData =
  { index :: Int
  , hvBus :: BusId
  , lvBus :: BusId
  , ratedMva :: Maybe Number
  , inService :: Boolean
  }

type LoadData =
  { index :: Int
  , bus :: BusId
  , pMw :: Number
  , qMvar :: Number
  , inService :: Boolean
  }

-- | A generator with a set-point. `minPMw` and `maxPMw` are the case's
-- | limits, where it has them.
type GeneratorData =
  { index :: Int
  , bus :: BusId
  , pMw :: Number
  , minPMw :: Maybe Number
  , maxPMw :: Maybe Number
  , inService :: Boolean
  }

-- | The slack: pandapower's external grid. It has no set-point; it supplies
-- | whatever the rest of the network does not balance.
type ExternalGridData = { index :: Int, bus :: BusId, inService :: Boolean }

-- | A reference case as it is defined, before any solve. Each array is in
-- | the order of pandapower's table, and every result array below is in the
-- | same order.
type CaseData =
  { name :: CaseName
  , baseMva :: Number
  , buses :: Array BusData
  , lines :: Array LineData
  , transformers :: Array TransformerData
  , loads :: Array LoadData
  , generators :: Array GeneratorData
  , externalGrids :: Array ExternalGridData
  }

caseDataCodec :: CA.JsonCodec CaseData
caseDataCodec = CAR.object "CaseData"
  { name: caseNameCodec
  , baseMva: CA.number
  , buses: CA.array (CAR.object "BusData" { index: busIdCodec, name: CAC.maybe CA.string, nominalKv: CA.number })
  , lines: CA.array
      ( CAR.object "LineData"
          { index: CA.int
          , fromBus: busIdCodec
          , toBus: busIdCodec
          , maxCurrentKa: CAC.maybe CA.number
          , inService: CA.boolean
          }
      )
  , transformers: CA.array
      ( CAR.object "TransformerData"
          { index: CA.int
          , hvBus: busIdCodec
          , lvBus: busIdCodec
          , ratedMva: CAC.maybe CA.number
          , inService: CA.boolean
          }
      )
  , loads: CA.array
      ( CAR.object "LoadData"
          { index: CA.int, bus: busIdCodec, pMw: CA.number, qMvar: CA.number, inService: CA.boolean }
      )
  , generators: CA.array
      ( CAR.object "GeneratorData"
          { index: CA.int
          , bus: busIdCodec
          , pMw: CA.number
          , minPMw: CAC.maybe CA.number
          , maxPMw: CAC.maybe CA.number
          , inService: CA.boolean
          }
      )
  , externalGrids: CA.array
      (CAR.object "ExternalGridData" { index: CA.int, bus: busIdCodec, inService: CA.boolean })
  }

-- | What one load is set to. `bus` is carried so the analysis can shed by
-- | bus; the solver ignores it.
type LoadSetting =
  { index :: Int
  , bus :: BusId
  , pMw :: Number
  , qMvar :: Number
  , inService :: Boolean
  }

type GeneratorSetting = { index :: Int, pMw :: Number }

-- | One operating point, described in full: every load and every
-- | generator set-point is stated, so the solver decides nothing about what
-- | a load factor means (`Grid.Dispatch` does).
type SolveSpec =
  { caseName :: CaseName
  , loads :: Array LoadSetting
  , generators :: Array GeneratorSetting
  , branchesOut :: Array BranchElement
  }

solveSpecCodec :: CA.JsonCodec SolveSpec
solveSpecCodec = CAR.object "SolveSpec"
  { caseName: caseNameCodec
  , loads: CA.array
      ( CAR.object "LoadSetting"
          { index: CA.int, bus: busIdCodec, pMw: CA.number, qMvar: CA.number, inService: CA.boolean }
      )
  , generators: CA.array (CAR.object "GeneratorSetting" { index: CA.int, pMw: CA.number })
  , branchesOut: CA.array branchElementCodec
  }

type BusResult = { voltagePu :: Number, angleDegrees :: Number }

type BranchFlow =
  { loadingPercent :: Number
  , pFromMw :: Number
  , qFromMvar :: Number
  , lossMw :: Number
  }

type PowerResult = { pMw :: Number, qMvar :: Number }

-- | One solve's results, element by element in table order. An element
-- | with no result is `Nothing`; when the power flow did not converge every
-- | array is empty.
type SolveResult =
  { converged :: Boolean
  , buses :: Array (Maybe BusResult)
  , lines :: Array (Maybe BranchFlow)
  , transformers :: Array (Maybe BranchFlow)
  , loads :: Array (Maybe Number)
  , generators :: Array (Maybe PowerResult)
  , externalGrids :: Array (Maybe PowerResult)
  }

solveResultCodec :: CA.JsonCodec SolveResult
solveResultCodec = CAR.object "SolveResult"
  { converged: CA.boolean
  , buses: CA.array (CAC.maybe (CAR.object "BusResult" { voltagePu: CA.number, angleDegrees: CA.number }))
  , lines: CA.array (CAC.maybe branchFlowCodec)
  , transformers: CA.array (CAC.maybe branchFlowCodec)
  , loads: CA.array (CAC.maybe CA.number)
  , generators: CA.array (CAC.maybe powerCodec)
  , externalGrids: CA.array (CAC.maybe powerCodec)
  }
  where
  branchFlowCodec = CAR.object "BranchFlow"
    { loadingPercent: CA.number, pFromMw: CA.number, qFromMvar: CA.number, lossMw: CA.number }
  powerCodec = CAR.object "PowerResult" { pMw: CA.number, qMvar: CA.number }

-- | N-1, described: an operating point and the branches to take out of it,
-- | one at a time.
type SweepSpec =
  { base :: SolveSpec
  , outages :: Array BranchElement
  }

sweepSpecCodec :: CA.JsonCodec SweepSpec
sweepSpecCodec = CAR.object "SweepSpec"
  { base: solveSpecCodec
  , outages: CA.array branchElementCodec
  }

-- | What one solve left, narrowed to the three quantities the N-1 verdict and
-- | the protection relays read, in table order. Narrower than a
-- | `SolveResult` on purpose: forty-two of these cross at once in a sweep, and
-- | one per wave in a protection run. When the power flow did not converge
-- | every array is empty.
type Flows =
  { converged :: Boolean
  , busVoltagePu :: Array (Maybe Number)
  , lineLoadingPercent :: Array (Maybe Number)
  , transformerLoadingPercent :: Array (Maybe Number)
  }

flowsCodec :: CA.JsonCodec Flows
flowsCodec = CAR.object "Flows"
  { converged: CA.boolean
  , busVoltagePu: CA.array (CAC.maybe CA.number)
  , lineLoadingPercent: CA.array (CAC.maybe CA.number)
  , transformerLoadingPercent: CA.array (CAC.maybe CA.number)
  }

-- | `run_contingency`'s own summary of one branch over the whole sweep: the
-- | highest loading it reached under any outage, and the outage that gave it.
type Extreme =
  { maxLoadingPercent :: Maybe Number
  , cause :: Maybe BranchElement
  }

-- | The sweep's answer. `intact` is the network with nothing out; `outages`
-- | has one row per outage asked for, in the order asked; the extremes are
-- | pandapower's, one per line and one per transformer, in table order.
type SweepResult =
  { intact :: Flows
  , outages :: Array { outage :: BranchElement, row :: Flows }
  , lineExtremes :: Array Extreme
  , transformerExtremes :: Array Extreme
  }

sweepResultCodec :: CA.JsonCodec SweepResult
sweepResultCodec = CAR.object "SweepResult"
  { intact: flowsCodec
  , outages: CA.array (CAR.object "SweptOutage" { outage: branchElementCodec, row: flowsCodec })
  , lineExtremes: CA.array extremeCodec
  , transformerExtremes: CA.array extremeCodec
  }
  where
  extremeCodec = CAR.object "Extreme"
    { maxLoadingPercent: CAC.maybe CA.number
    , cause: CAC.maybe branchElementCodec
    }

-- | Every branch of a case, lines then transformers, in table order.
branchElements :: CaseData -> Array BranchElement
branchElements caseData =
  map (\l -> { kind: Line, index: l.index }) caseData.lines
    <> map (\t -> { kind: Transformer, index: t.index }) caseData.transformers
